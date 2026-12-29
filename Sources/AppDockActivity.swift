import AppKit

// Window counts follow AX events. No screen captures, app activation or
// periodic desktop scans. Only definitively empty apps can leave the strip.
struct AppDockActivity:Equatable {
    var count:Int?
    // AX returns the window in global top-left coordinates. Intersections
    // with an NSPanel require AppKit's origin, including on lower displays.
    var focused:CGRect?
    var fullScreen = false

    // Visibility on a Space change needs one window, not the Window menu
    // and every open document of every other application.
    static func focus(of app:NSRunningApplication) -> Self? {
        guard !app.isTerminated,let id = app.bundleIdentifier,Access.allowed(id) else { return nil }
        let ax = Access.element(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,0.08)
        guard let focus = ax.focused else { return nil }
        let target = focus.role == kAXSheetRole ? focus.child(kAXParentAttribute):focus
        guard let target,let rect = target.rect else { return nil }
        return Self(focused:rect,fullScreen:target.read("AXFullScreen") ?? false)
    }

    // nil means a temporary failure. An unsupported or denied list is a
    // successful unknown reading, and must not trigger repeated AX requests.
    static func read(_ app:NSRunningApplication) -> Self? {
        guard !app.isTerminated,let id = app.bundleIdentifier,Access.allowed(id) else { return Self() }
        let ax = Access.element(app.processIdentifier)
        var result:CFTypeRef?
        let status = AXUIElementCopyAttributeValue(ax,kAXWindowsAttribute as CFString,&result)
        if status == .cannotComplete || status == .failure { return nil }
        let windows:[AXUIElement]
        if status == .success,let values = result as? [AXUIElement] {
            windows = values
        } else if status == .noValue {
            var size = 0
            let sizeStatus = AXUIElementGetAttributeValueCount(ax,kAXWindowsAttribute as CFString,&size)
            if sizeStatus == .cannotComplete { return nil }
            guard sizeStatus == .success,size == 0 else { return Self() }
            windows = []
        } else { return Self() }
        let focus = ax.focused
        let target = focus?.role == kAXSheetRole ? focus?.child(kAXParentAttribute):focus
        var candidates = windows
        if let target,!windows.contains(where:{ $0.matches(target) }) { candidates.append(target) }
        var entries = [AXUIElement]()
        for window in candidates {
            guard window.role == kAXWindowRole,!entries.contains(where:{ window.matches($0) }) else { continue }
            switch window.subrole {
            case kAXStandardWindowSubrole: break
            case kAXDialogSubrole:
                let controls = [kAXCloseButtonAttribute,kAXMinimizeButtonAttribute,kAXZoomButtonAttribute]
                    .contains { window.child($0) != nil }
                guard Catalog.independentDialog(focused:window.matches(target),
                    main:window.read(kAXMainAttribute) ?? false,modal:window.read(kAXModalAttribute) ?? false,
                    controls:controls) else { continue }
            case kAXUnknownSubrole:
                guard (window.rect?.width ?? 0) > 80,!window.name.isEmpty else { continue }
            default: continue
            }
            entries.append(window)
        }
        // On another Space an AppKit document may be present only in Window.
        let menuCount = WindowMenu.items(of:ax).count
        let count = max(entries.count,menuCount)
        return Self(count:count,focused:target?.rect,fullScreen:target?.read("AXFullScreen") ?? false)
    }

    func obscures(_ bar:CGRect,on display:CGRect,primaryTop:CGFloat) -> Bool {
        guard var focused,!focused.isEmpty else { return false }
        focused.origin.y = primaryTop-focused.maxY
        guard focused.intersects(display) else { return false }
        if fullScreen { return display.contains(CGPoint(x:focused.midX,y:focused.midY)) }
        return focused.intersects(bar.insetBy(dx:-4,dy:-4))
    }

    func hides(_ mode:AppDockOptions.Visibility,bar:CGRect,display:CGRect,primaryTop:CGFloat,
               fullScreens:[AppDockFullScreen]) -> Bool {
        if mode == .edge || fullScreens.contains(where:{ $0.display == display }) { return true }
        return (mode == .smart || fullScreen) && obscures(bar,on:display,primaryTop:primaryTop)
    }
}

// Focus belongs to one application, but each display can have its own
// full-screen Space. Keep the screen in AppKit coordinates and compare the
// usable area, AX windows and WindowServer bounds in top-left coordinates.
struct AppDockFullScreen:Equatable {
    typealias Display = (frame:CGRect,area:CGRect)
    let display:CGRect
    let pid:pid_t
    let window:CGWindowID

    static func read(_ displays:[Display],owners:[pid_t:NSRunningApplication],front:pid_t?,
                     focus:AppDockActivity?,previous:[Self]) -> [Self] {
        // Focus can change before the old Space leaves the display.
        // Only visible surfaces can confirm which screen is still occupied.
        guard !displays.isEmpty,!owners.isEmpty else { return [] }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
            kCGNullWindowID) as? [[String:Any]] else { return previous }
        var windows = [pid_t:[AXUIElement]]()
        return visible(displays,rows:rows) { candidate,bounds in
            let pid = candidate.pid
            guard let app = owners[pid],!app.isTerminated,!app.isHidden else { return false }
            if pid == front,let focus,WindowImageRef.sameFrame(focus.focused,bounds) { return focus.fullScreen }
            // Only inspect apps with a screen-sized surface. A maximized
            // document can have exactly the same bounds as a full-screen one.
            if windows[pid] == nil {
                guard let bundle = app.bundleIdentifier,Access.allowed(bundle) else { return false }
                let ax = Access.element(pid)
                AXUIElementSetMessagingTimeout(ax,0.08)
                windows[pid] = ax.windows
            }
            let known = previous.contains(candidate)
            for window in windows[pid] ?? [] {
                AXUIElementSetMessagingTimeout(window,0.08)
                guard let full = window.read("AXFullScreen",as:Bool.self),full || known else { continue }
                if WindowImageRef.sameFrame(window.rect,bounds) { return full }
            }
            // A temporarily unresponsive app must still own the very same
            // on-screen window. An old Space or a new window cannot inherit it.
            return known
        }
    }

    static func visible(_ displays:[Display],rows:[[String:Any]],
                        confirmed:(Self,CGRect)->Bool) -> [Self] {
        var result = [Self]()
        for row in rows {
            if result.count == displays.count { break }
            guard row[kCGWindowLayer as String] as? Int == 0,
                  row[kCGWindowIsOnscreen as String] as? Bool != false,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,id != kCGNullWindowID,
                  let data = row[kCGWindowBounds as String] as? [String:Any],
                  let rect = CGRect(dictionaryRepresentation:data as CFDictionary),
                  let screen = displays.first(where:{ rect.contains($0.area.insetBy(dx:1,dy:1)) }),
                  !result.contains(where:{ $0.display == screen.frame }) else { continue }
            let candidate = Self(display:screen.frame,pid:pid,window:id)
            if confirmed(candidate,rect) { result.append(candidate) }
        }
        return result
    }
}

// Closing several AppKit documents can block the AX server longer than
// the messaging timeout. A missed read never proves that an app is empty.
struct AppDockRead {
    private var retries = 0
    private var sawEmpty = false

    mutating func delay(for next:AppDockActivity?,previous:Int?) -> TimeInterval? {
        guard let next else {
            sawEmpty = false
            guard retries < 2 else { return nil }
            retries += 1
            return retries == 1 ? 0.12:0.35
        }
        guard next.count == 0,previous != 0,!sawEmpty else { return nil }
        sawEmpty = true
        return 0.24
    }
}

final class AppDockWatch {
    let owner:NSRunningApplication
    private let queue:DispatchQueue
    private var observer:AXObserver?
    private var pending:DispatchWorkItem?
    private var settlement:DispatchWorkItem?
    private var revision = 0
    private var stopped = false
    private(set) var activity = AppDockActivity()
    var changed:()->Void = {}

    func updateFocus(_ measurement:AppDockActivity) {
        activity.focused = measurement.focused
        activity.fullScreen = measurement.fullScreen
    }

    init(_ owner:NSRunningApplication,queue:DispatchQueue) {
        self.owner = owner
        self.queue = queue
    }

    func start() {
        let app = owner
        queue.async { [weak self] in
            guard let self,!app.isTerminated,let id = app.bundleIdentifier,Access.allowed(id) else { return }
            var token:AXObserver?
            let callback:AXObserverCallback = { _,_,name,context in
                guard let context else { return }
                let watch = Unmanaged<AppDockWatch>.fromOpaque(context).takeUnretainedValue()
                let moved = name as String == kAXMovedNotification || name as String == kAXResizedNotification
                if !moved || watch.owner.isActive { watch.refresh(after:moved ? 0.13:0.065) }
                if !moved { watch.settle() }
            }
            let pid = app.processIdentifier
            if AXObserverCreate(pid,callback,&token) == .success,let token {
                let ax = Access.element(pid)
                let events = [kAXWindowCreatedNotification,kAXUIElementDestroyedNotification,
                    kAXFocusedWindowChangedNotification,kAXWindowMiniaturizedNotification,
                    kAXWindowDeminiaturizedNotification,kAXMovedNotification,kAXResizedNotification]
                for event in events {
                    AXObserverAddNotification(token,ax,event as CFString,Unmanaged.passUnretained(self).toOpaque())
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.stopped else { return }
                    self.observer = token
                    CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(token),.commonModes)
                }
            }
            DispatchQueue.main.async { [weak self] in self?.refresh(after:0) }
        }
    }

    func refresh(after delay:TimeInterval = 0.08) {
        guard !stopped else { return }
        pending?.cancel()
        revision &+= 1
        sample(AppDockRead(),after:delay,stamp:revision)
    }

    // The Window menu can still list a closed window when AX reports its
    // destruction. A browser going into the background need never emit
    // another event. Recheck once, coalescing a burst of notifications.
    func settle() {
        guard !stopped else { return }
        settlement?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,!self.stopped else { return }
            self.settlement = nil
            if self.pending == nil { self.refresh(after:0) }
        }
        settlement = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:work)
    }

    // Reuse a completed picker scan instead of enumerating the windows a
    // second time on hover. Never remove an icon on an empty partial read.
    func confirm(_ count:Int) {
        guard !stopped,count > 0,activity.count != count else { return }
        if activity.count != nil { Diagnostics.current?.record(.countCorrected) }
        activity.count = count
        changed()
        if pending != nil { settle() }
    }

    private func sample(_ attempt:AppDockRead,after delay:TimeInterval,stamp:Int) {
        let app = owner
        let work = DispatchWorkItem { [weak self] in
            guard self != nil,!app.isTerminated else { return }
            let next = AppDockActivity.read(app)
            DispatchQueue.main.async { [weak self] in
                guard let self,!self.stopped,stamp == self.revision else { return }
                var reading = attempt
                if let delay = reading.delay(for:next,previous:self.activity.count) {
                    self.sample(reading,after:delay,stamp:stamp)
                } else {
                    self.pending = nil
                    self.accept(next ?? AppDockActivity(),stamp:stamp)
                }
            }
        }
        pending = work
        queue.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func accept(_ next:AppDockActivity,stamp:Int) {
        guard !stopped,stamp == revision,next != activity else { return }
        activity = next
        changed()
    }

    func stop() {
        stopped = true
        pending?.cancel()
        settlement?.cancel()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        }
        observer = nil
    }
    deinit { stop() }
}
