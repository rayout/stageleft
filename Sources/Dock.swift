import AppKit

enum DockGeometry {
    // Keep the requested reveal time. Ignore fleeting passes over neighbouring
    // icons and use at most the last 210 ms to prepare the first visible cards.
    static func prepareAfter(_ delay:Double) -> Double {
        max(0,delay - 210)
    }

    static func edge(for icon:CGRect,vertical:Bool?,in screen:CGRect) -> Edge? {
        guard screen.intersects(icon) else { return nil }
        if let vertical {
            return vertical ? (icon.midX < screen.midX ? .left:.right) : .bottom
        }
        return edge(at:CGPoint(x:icon.midX,y:icon.midY),in:screen)
    }

    static func edge(at point: CGPoint, in screen: CGRect) -> Edge? {
        let limits: [(Edge,CGFloat)] = [(.left,point.x-screen.minX),(.right,screen.maxX-point.x),(.bottom,point.y-screen.minY)]
        guard let best = limits.min(by:{ $0.1 < $1.1 }), best.1 >= 0, best.1 < 205 else { return nil }
        return best.0
    }

    // The stationary gap is safe from either side. Passing over another
    // icon requires evidence of motion towards the panel (DockTransit).
    static func contains(_ point: CGPoint, icon: CGRect, panel: CGRect, edge: Edge) -> Bool {
        if panel.insetBy(dx:-2,dy:-2).contains(point) || icon.contains(point) { return true }
        func inside(_ position:CGFloat,_ across:CGFloat,_ start:CGFloat,_ end:CGFloat,
                    _ lo:CGFloat,_ hi:CGFloat,_ toLo:CGFloat,_ toHi:CGFloat) -> Bool {
            let span = end - start
            guard abs(span) > 0 else { return false }
            let t = (position-start)/span
            guard t >= 0, t <= 1 else { return false }
            return across >= lo+(toLo-lo)*t-6 && across <= hi+(toHi-hi)*t+6
        }
        switch edge {
        case .left,.right:
            return inside(point.x,point.y,edge == .left ? icon.maxX : icon.minX,
                edge == .left ? panel.minX : panel.maxX,icon.minY,icon.maxY,panel.minY,panel.maxY)
        case .bottom:
            return inside(point.y,point.x,icon.maxY,panel.minY,icon.minX,icon.maxX,panel.minX,panel.maxX)
        }
    }
}

// Rotate all three Dock orientations into one coordinate system. The first
// coordinate increases from the icon towards the facing edge of the picker.
struct DockTransit {
    private var start:CGPoint?
    private var furthest:CGFloat = 0
    private var advanced:TimeInterval = 0

    mutating func contains(_ point:CGPoint,icon:CGRect,panel:CGRect,edge:Edge,now:TimeInterval) -> Bool {
        if panel.insetBy(dx:-2,dy:-2).contains(point) {
            start = nil
            return true
        }
        func axes(_ p:CGPoint) -> CGPoint {
            switch edge {
            case .left: return p
            case .right: return CGPoint(x:-p.x,y:p.y)
            case .bottom: return CGPoint(x:p.y,y:p.x)
            }
        }
        let p = axes(point)
        if icon.contains(point) {
            // Keep the start of the stroke, even when its last sample inside
            // the icon is already right next to a neighbouring app.
            if start == nil || p.x < furthest-4 || now-advanced > 0.12 {
                start = p
                furthest = p.x
                advanced = now
            } else if p.x > furthest {
                furthest = p.x
                advanced = now
            }
            return true
        }
        if DockGeometry.contains(point,icon:icon,panel:panel,edge:edge) { return true }
        guard let from = start else { return false }
        let face = axes(CGPoint(x:edge == .right ? panel.maxX:panel.minX,y:panel.minY))
        let span = face.x-from.x
        let distance = p.x-from.x
        guard span > 0,distance >= 1,distance <= span,p.x >= furthest-4 else { return false }
        // The triangle spans the entire panel, even when it is clamped
        // against a screen corner. Allow a little curvature and jitter.
        let t = distance/span
        let length = edge == .bottom ? panel.width:panel.height
        let lower = from.y + (face.y-from.y)*t
        guard p.y >= lower-12,p.y <= lower+length*t+12 else { return false }
        if p.x >= furthest+1 {
            furthest = p.x
            advanced = now
        }
        // A deliberate stop on another app must release it, even when the
        // cursor is still inside the triangle. Do not extend the hide delay.
        return now-advanced < 0.20
    }
}

struct DockItem {
    let owner: NSRunningApplication
    let frame: CGRect
    let vertical: Bool?
    static func owner(of item:AXUIElement) -> NSRunningApplication? {
        guard item.subrole == "AXApplicationDockItem",
              let url = item.read(kAXURLAttribute,as:URL.self),url.isFileURL,
              let id = Bundle(url:url)?.bundleIdentifier else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:id)
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let real = url.resolvingSymlinksInPath()
        return apps.first { $0.bundleURL?.resolvingSymlinksInPath() == real } ?? (apps.count == 1 ? apps.first : nil)
    }

    static func hit(at point:CGPoint) -> DockItem? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
            Access.allowed("com.apple.dock") else { return nil }
        let ax = Access.element(dock.processIdentifier)
        func resolved(_ item:AXUIElement) -> DockItem? {
            guard item.subrole == "AXApplicationDockItem", let rect = item.rect,
                rect.insetBy(dx:-2,dy:-2).contains(point), let app = owner(of:item) else { return nil }
            let list = item.child(kAXParentAttribute)
            let orientation: String? = list?.read(kAXOrientationAttribute)
            let vertical: Bool?
            if orientation == kAXVerticalOrientationValue { vertical = true }
            else if orientation == kAXHorizontalOrientationValue { vertical = false }
            else if let area = list?.rect, area.width > 0, area.height > 0 { vertical = area.height > area.width }
            else { vertical = nil }
            return DockItem(owner:app,frame:rect,vertical:vertical)
        }
        var object: AXUIElement?
        if AXUIElementCopyElementAtPosition(ax,Float(point.x),Float(point.y),&object) == .success, let item = object {
            if let result = resolved(item) { return result }
            if let parent = item.child(kAXParentAttribute), let result = resolved(parent) { return result }
            if item.role == kAXMenuRole || item.role == kAXMenuItemRole { return nil }
        }
        // A magnifying Dock may expose the list itself while it animates.
        // Only accept one icon whose real frame contains the pointer.
        guard let list = ax.children.first(where:{ $0.role == kAXListRole && $0.rect?.contains(point) == true }) else { return nil }
        let hits = list.children.filter { $0.rect?.contains(point) == true }
        return hits.count == 1 ? resolved(hits[0]):nil
    }
}

enum DockHoverTarget:Equatable {
    case app(NSRunningApplication)
    case group(UUID)
}

final class DockWatcher {
    private let hitTest:(CGPoint)->DockItem?
    init(hitTest:@escaping (CGPoint)->DockItem? = DockItem.hit) { self.hitTest = hitTest }
    private let queue = DispatchQueue(label:"local.stageleft.dock",qos:.userInitiated)
    private var monitors = [Any]()
    private var pending: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var timer: Timer?
    private var recovery:Timer?
    private var lastPoint:CGPoint?
    private var lastMotion:TimeInterval = 0
    private var missedRelease = false
    private var generation = 0
    private var inside = false
    private var checking = false
    private var blocked = false
    private var transit = DockTransit()
    private var file = FileDrag()
    private var arm: DispatchWorkItem?
    private var dragBoard: NSPasteboard { NSPasteboard(name:.drag) }
    private var dockPID:pid_t?
    private var keysAtPress:UInt32 = 0
    private var keyCount:UInt32 { CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown) }
    private(set) var icon: Anchor?
    private var target:DockHoverTarget?
    weak var switcher: Switcher?

    func observePanel() {
        guard recovery == nil,switcher?.appDock.enabled == true else { return }
        lastPoint = NSEvent.mouseLocation
        // A nonactivating panel can remain visible after AppKit has
        // stopped delivering motion. Only reconcile a changed point.
        // Never enumerate windows or take snapshots on an idle tick.
        let check = Timer(timeInterval:0.20,repeats:true) { [weak self] _ in self?.recoverPointer() }
        check.tolerance = 0.04
        recovery = check
        RunLoop.main.add(check,forMode:.common)
    }

    func start(_ switcher: Switcher) {
        stop()
        self.switcher = switcher
        observePanel()
        var mask: NSEvent.EventTypeMask = [.mouseMoved,.leftMouseDragged,.otherMouseDragged,.rightMouseDragged,.scrollWheel]
        if switcher.prefs.value.dock.enabled && switcher.prefs.value.dragFiles != false {
            mask.formUnion([.leftMouseDown,.leftMouseUp])
            if !switcher.replacesSystemDock {
                dockPID = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first?.processIdentifier
            }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching:mask,handler:{ [weak self] event in self?.handle(event) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching:mask,handler:{ [weak self] e in self?.handle(e); return e }) {
            monitors.append(m)
        }
    }
    func stop() {
        recovery?.invalidate()
        recovery = nil
        lastPoint = nil
        missedRelease = false
        arm?.cancel()
        arm = nil
        file = FileDrag()
        dockPID = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timer?.invalidate()
        timer = nil
        clear()
    }
    func suppress() {
        file.resetTarget()
        transit = DockTransit()
        if target != nil { blocked = true }
        pending?.cancel()
        pending = nil
        closeWork?.cancel()
        closeWork = nil
        generation &+= 1
    }
    private func clear() {
        suppress()
        icon = nil
        target = nil
        inside = false
        blocked = false
    }

    private func handle(_ event:NSEvent) {
        let point = NSEvent.mouseLocation
        lastPoint = point
        switcher?.appDock.track(point)
        switch event.type {
        case .leftMouseDown:
            endFile()
            guard switcher?.isRunning == true, !(event.window is AppDockWindow),
                  event.window == nil || event.window !== switcher?.picker.panel,
                  let target = event.cgEvent?.getIntegerValueField(.eventTargetUnixProcessID),
                  pid_t(truncatingIfNeeded:target) != dockPID else { return }
            keysAtPress = keyCount
            file.press(at:point,change:dragBoard.changeCount)
            // Some drag sessions take over mouse delivery. Arm a short-lived
            // fallback only for a held press, never while the computer is idle.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.file.tracking, NSEvent.pressedMouseButtons == 1 else { return }
                self.motion()
            }
            arm = work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:work)
        case .leftMouseUp: endFile()
        default: motion(at:point)
        }
    }

    // A tile's own tracking area can deliver mouseEntered even when no
    // mouseMoved accompanies it. Keep the same dwell, privacy and Esc rules.
    func enteredPanel() {
        guard recovery != nil,NSEvent.pressedMouseButtons == 0 else { return }
        let point = NSEvent.mouseLocation
        lastPoint = point
        motion(at:point)
    }

    func spaceChanged() {
        guard !file.tracking else { return }
        clear()
        lastPoint = NSEvent.mouseLocation
    }

    private func recoverPointer() {
        guard let s = switcher,s.appDock.enabled else { return }
        guard NSEvent.pressedMouseButtons == 0 else { missedRelease = false;return }
        let point = NSEvent.mouseLocation
        let stale = file.tracking || s.appDock.hosts.contains { $0.strip.pressed || $0.strip.dropping || $0.drag.active }
        // Give a queued mouseUp/drop a full run loop turn before cancelling it.
        let release = stale && missedRelease
        missedRelease = stale && !release
        if release {
            Diagnostics.current?.record(.missedRelease)
            endFile()
            s.appDock.cancelGestures()
        }
        guard point != lastPoint || release else { return }
        lastPoint = point
        s.appDock.track(point)
        guard s.appDock.contains(point) || icon?.appDock == true else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !release,now-lastMotion > 0.18 { Diagnostics.current?.record(.missedMotion) }
        motion(at:point)
    }

    func cancelFile() { endFile() }

    // A keyboard or accessibility press can open the same window chooser.
    // Wait for the next pointer movement before interpreting a departure.
    func select(_ app:NSRunningApplication,at anchor:Anchor) {
        timer?.invalidate()
        timer = nil
        clear()
        target = .app(app)
        inside = true
        icon = anchor
    }

    private func endFile() {
        arm?.cancel()
        arm = nil
        let wasDragging = file.active
        file = FileDrag()
        if switcher?.picker.model.fileDrag == true { switcher?.cancel() }
        if wasDragging { clear() }
    }

    private var buttonsAllowed:Bool {
        if file.active { return keyCount == keysAtPress && file.valid(pressed:NSEvent.pressedMouseButtons,change:dragBoard.changeCount) }
        return NSEvent.pressedMouseButtons == 0
    }

    private func motion(at point:CGPoint = NSEvent.mouseLocation) {
        guard let s = switcher, !s.keyboardBusy,s.prefs.value.dock.enabled || s.dockBusy else { return }
        if NSEvent.pressedMouseButtons != 0 && !file.tracking {
            if s.dockBusy && (!s.picker.shown || !s.picker.panel.frame.contains(point)) { s.cancel() }
            suppress()
            return
        }
        // The panel has already tracked this point for edge reveal. While
        // replacing the system Dock, ordinary motion elsewhere needs no
        // screen lookup, hover hit test or timer.
        if s.replacesSystemDock,icon == nil,!s.dockBusy,!file.tracking,!s.appDock.contains(point) { return }
        lastMotion = ProcessInfo.processInfo.systemUptime
        if timer?.isValid != true {
            tick()
            guard icon != nil || file.tracking || s.appDock.contains(point) || (!s.replacesSystemDock && nearEdge()) else { return }
            let next = Timer(timeInterval:0.045,target:self,selector:#selector(tick),userInfo:nil,repeats:true)
            RunLoop.main.add(next,forMode:.common)
            timer = next
        }
    }
    private func nearEdge() -> Bool {
        guard let screen = Displays.pointer else { return false }
        return DockGeometry.edge(at:NSEvent.mouseLocation,in:screen.frame) != nil
    }
    @discardableResult func keepPicker(at point:CGPoint) -> Bool {
        guard let icon,let s = switcher,s.dockBusy,s.picker.shown,
              transit.contains(point,icon:icon.icon,panel:s.picker.panel.frame,edge:icon.edge,
                               now:ProcessInfo.processInfo.systemUptime) else { return false }
        closeWork?.cancel()
        closeWork = nil
        inside = true
        return true
    }
    @objc private func tick() {
        guard let s = switcher, !s.keyboardBusy,
              file.tracking || ProcessInfo.processInfo.systemUptime-lastMotion < 1.4 else {
            timer?.invalidate();timer = nil;return
        }
        guard !s.activation.busy else { return }
        let point = NSEvent.mouseLocation
        if file.tracking {
            // Esc can end a drag without releasing the button. A counter
            // detects cancellation even if AppKit owns the tracking loop.
            guard NSEvent.pressedMouseButtons == 1,keyCount == keysAtPress else { endFile();return }
            s.appDock.track(point)
            guard file.active || nearEdge() || s.appDock.contains(point) else { return }
            let board = dragBoard
            let before = file.active
            file.inspect(at:point,change:board.changeCount) {
                board.types?.contains(.fileURL) == true
            }
            if !file.active {
                if before { endFile();clear() }
                return
            }
            if !before {
                clear()
                // Some Dock reordering events have no destination PID.
                // A gesture that began on an icon belongs to the Dock.
                if !s.replacesSystemDock,let origin = file.origin,let screen = NSScreen.screens.first(where:{ $0.frame.contains(origin) }),
                   DockGeometry.edge(at:origin,in:screen.frame) != nil,
                   DockItem.hit(at:Displays.flip(CGRect(origin:origin,size:.zero)).origin) != nil {
                    endFile()
                    return
                }
            }
            if s.picker.shown && s.picker.model.fileDrag {
                let id = s.picker.dragCard(at:point)
                let hit = id.map(FileDrag.Hit.card) ?? s.picker.dragStep(at:point).map(FileDrag.Hit.step)
                if s.picker.model.dragTarget != id { s.picker.model.dragTarget = id }
                if let action = file.hold(hit,now:ProcessInfo.processInfo.systemUptime), buttonsAllowed {
                    switch action {
                    case .card(let target):
                        // Raise exactly once. macOS continues the original
                        // drag and only the receiving app can accept the drop.
                        file = FileDrag()
                        s.revealDragWindow(target)
                        clear()
                        return
                    case .step(let delta): s.dragPage(delta)
                    }
                }
            }
        } else if NSEvent.pressedMouseButtons != 0 { timer?.invalidate();timer = nil;return }
        if keepPicker(at:point) { return }
        if !s.prefs.value.dock.enabled { leave();return }
        // Our own cells already know their owner and exact screen frame.
        // They do not require AX access to the macOS Dock.
        if s.appDock.contains(point) {
            if let (target,anchor) = s.appDock.hit(point) { enter(target,anchor) }
            else { leave() }
            return
        }
        guard !s.replacesSystemDock,let screen = Displays.pointer, DockGeometry.edge(at:point,in:screen.frame) != nil else {
            leave()
            if !file.tracking { timer?.invalidate();timer = nil }
            return
        }
        guard !checking else { return }
        checking = true
        let stamp = generation
        let axPoint = Displays.flip(CGRect(origin:point,size:.zero)).origin
        let hitTest = self.hitTest
        queue.async { [weak self] in
            let hit = hitTest(axPoint)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.checking = false
                guard stamp == self.generation, self.switcher?.keyboardBusy == false,
                      self.switcher?.replacesSystemDock == false, self.buttonsAllowed else { return }
                // AX replies can arrive after the pointer has crossed the gap.
                guard !self.keepPicker(at:NSEvent.mouseLocation),
                      self.switcher?.appDock.contains(NSEvent.mouseLocation) != true else { return }
                guard let hit else { self.leave();return }
                let rect = Displays.flip(hit.frame)
                guard rect.contains(NSEvent.mouseLocation) else { return }
                guard let edge = DockGeometry.edge(for:rect,vertical:hit.vertical,in:screen.frame)
                else { self.leave();return }
                self.enter(.app(hit.owner), Anchor(edge:edge,icon:rect,display:screen))
            }
        }
    }

    private func enter(_ item:DockHoverTarget, _ next:Anchor) {
        guard let s = switcher else { return }
        closeWork?.cancel()
        closeWork = nil
        inside = true
        let unchanged = target == item && icon?.appDock == next.appDock && icon?.display == next.display
        icon = next
        if unchanged { return }
        if s.dockBusy { s.cancel() }
        transit = DockTransit()
        pending?.cancel()
        blocked = false
        target = item
        generation &+= 1
        let stamp = generation
        let dragging = file.active
        let delay = dragging ? max(150,s.prefs.value.dock.delay):s.prefs.value.dock.delay
        let deadline = DispatchTime.now()+delay/1000
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.inside, !self.blocked, stamp == self.generation, let icon = self.icon,
                icon.icon.insetBy(dx:-3,dy:-3).contains(NSEvent.mouseLocation),
                self.file.active == dragging,self.buttonsAllowed
            else { return }
            self.switcher?.hover(item,at:icon,preparing:true,fileDrag:dragging)
            guard self.switcher?.dockBusy == true, stamp == self.generation else { return }
            let reveal = DispatchWorkItem { [weak self] in
                guard let self, self.generation == stamp, let s = self.switcher, s.dockBusy else { return }
                guard self.inside, !self.blocked, let latest = self.icon, self.target == item,
                      latest.icon.insetBy(dx:-3,dy:-3).contains(NSEvent.mouseLocation),
                      self.file.active == dragging,self.buttonsAllowed else { s.cancel(); self.clear(); return }
                s.showHover(item,at:latest)
            }
            self.pending = reveal
            DispatchQueue.main.asyncAfter(deadline:deadline,execute:reveal)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+DockGeometry.prepareAfter(delay)/1000,execute:work)
    }

    private func leave() {
        guard inside else { return }
        inside = false
        guard let s = switcher, s.dockBusy else { clear();return }
        if !s.picker.shown { s.cancel(); clear(); return }
        guard closeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.inside,!self.keepPicker(at:NSEvent.mouseLocation) else { return }
            if self.switcher?.dockBusy == true { self.switcher?.cancel() }
            self.clear()
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+s.prefs.value.dock.dismiss/1000,execute:work)
    }
    deinit { stop() }
}
