import AppKit

// Maintain the fallback validation order only when the cache changes. The
// next pass covers at most five entries, including after a close mid-cycle.
struct PreviewAudit {
    private var order = [CGWindowID]()
    private var index = 0

    mutating func insert(_ id:CGWindowID) {
        order.append(id)
    }

    mutating func remove(_ id:CGWindowID) {
        guard let i = order.firstIndex(of:id) else { return }
        order.remove(at:i)
        if i < index { index -= 1 }
    }

    mutating func next<Value>(_ lookup:(CGWindowID)->Value?) -> [Value] {
        guard !order.isEmpty else { return [] }
        let count = min(5,order.count)
        let batch = (0..<count).compactMap { lookup(order[(index+$0)%order.count]) }
        index = (index+count)%order.count
        return batch
    }
}

// Main run loop, shared by Dock and keyboard. One reduced image per open
// window, independent of any picker session. No file, stream or timed refresh.
final class FocusedPreviews {
    typealias Window = PreviewWindow
    typealias Preview = (image:CGImage,date:Date,preferSaved:Bool)
    private struct Entry {
        let window:Window
        let pixels:PreviewPixels
        let date = Date()
        let initial:Bool
    }
    // A slow AX reply must not keep an excluded or closed window's bitmap alive.
    private struct AuditEntry {
        let window:Window
        weak var pixels:PreviewPixels?
    }

    private var allowed: (String) -> Bool = { _ in false }
    private var initialBundles = Set<String>()
    private var requested = false
    private var startup:Task<Void,Never>?
    private var launchRead:(owner:NSRunningApplication,task:Task<CGImage?,Never>)?
    private var audit = PreviewAudit()
    var preparing:Bool { startup != nil }
    private var entries = [CGWindowID:Entry]()
    private var budget = PreviewBudget()
    private var recent:[CGWindowID] { budget.recent }
    private var pressure:DispatchSourceMemoryPressure?
    // A cached card should not wait in the capture queue behind live frames.
    // Only metadata queries run on this actor.
    private let verifier = PreviewCapture()
    private var watchers = [pid_t:(owner:NSRunningApplication,observer:FocusObserver)]()
    private var current:Window?
    private var pending:Task<Void,Never>?
    private var sampling:Task<Void,Never>?
    private var refreshOnLeave = false
    private var departure:(window:Window,task:Task<Void,Never>)?
    private var validation:Task<Void,Never>?
    private var timer:Timer?
    private var focusing:pid_t?
    private let screenAccess:()->Bool
    var removed:((Window)->Void)?
    var updated:((Window,CGImage,Date)->Void)?
    var count:Int { entries.count }

    init(screenAccess:@escaping ()->Bool = CGPreflightScreenCaptureAccess) {
        self.screenAccess = screenAccess
    }

    deinit {
        startup?.cancel()
        launchRead?.task.cancel()
        pending?.cancel()
        sampling?.cancel()
        departure?.task.cancel()
        validation?.cancel()
        pressure?.cancel()
        timer?.invalidate()
    }

    func configure(settings:Options,running:Bool,apps:[NSRunningApplication]? = nil) {
        validation?.cancel()
        validation = nil
        cancelDeparture()
        refreshOnLeave = running && settings.usesImages &&
            settings.rememberPreviews == true && settings.refreshOnLeave == true
        let enabled = settings.preloadAtLaunch == true
        // A launch behind the lock screen has not used its one preload pass.
        if !enabled { requested = false }
        guard running else { clear();return }
        let start = enabled && !requested
        requested = enabled
        guard settings.usesImages, PreviewCapture.supported else { clear(); return }
        let targets = start ? (apps ?? NSWorkspace.shared.runningApplications).filter { app in
            guard app.activationPolicy == .regular, app.processIdentifier != getpid(),
                  let bundle = app.bundleIdentifier else { return false }
            return settings.preloadAllowed(bundle)
        } : []
        let initial = start ? Set(targets.compactMap(\.bundleIdentifier)) : initialBundles.filter(settings.preloadAllowed)
        configure(allowing:settings.rememberAllowed,initial:initial)
        if start && !targets.isEmpty && screenAccess() { preload(targets) }
    }

    private func clear() {
        configure(allowing:{ _ in false },initial:[])
    }

    // Evaluate the current bundle at focus time. Apps launched after the
    // initial pass must follow the same rules as apps already running.
    private func configure(allowing policy:@escaping (String)->Bool,initial:Set<String>) {
        allowed = policy
        initialBundles = PreviewCapture.supported ? initial : []
        if let launchRead,!permitted(launchRead.owner,initial:true) { cancelLaunchRead() }
        if initialBundles.isEmpty { startup?.cancel(); startup = nil }
        if let focusing, NSRunningApplication(processIdentifier:focusing).map({ permitted($0) }) != true { leave() }
        for (id,entry) in entries where !permitted(entry.window.owner,initial:entry.initial) { discard(id) }
    }

    private func permitted(_ app:NSRunningApplication,initial:Bool = false) -> Bool {
        guard PreviewCapture.supported, app.activationPolicy == .regular,
              app.processIdentifier != getpid(), !app.isTerminated, let bundle = app.bundleIdentifier,
              (initial ? initialBundles.contains(bundle) : allowed(bundle)),
              Access.allowed(bundle) else { return false }
        return canCapture
    }

    private var canCapture:Bool {
        screenAccess() && (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true
    }

    private func cancelLaunchRead() {
        launchRead?.task.cancel()
        launchRead = nil
    }

    // One opt-in pass at launch or when enabled. Separate the slow AX work
    // from interactive hover requests. No retries, activation or timer captures.
    private func preload(_ apps:[NSRunningApplication]) {
        startup?.cancel()
        cancelLaunchRead()
        startup = Task(priority:.utility) { @MainActor [weak self] in
            let capture = PreviewCapture()
            for app in apps {
                guard !Task.isCancelled, let self else { return }
                guard self.permitted(app,initial:true) else { continue }
                let windows = await capture.launchWindows(app)
                for window in windows {
                    guard !Task.isCancelled else { return }
                    guard self.permitted(app,initial:true) else { break }
                    guard self.entries[window.id] == nil, self.current?.id != window.id else { continue }
                    if self.permitted(app), app.isActive, await capture.focusedWindow(app)?.id == window.id { continue }
                    // Revoke one in-flight capture without restarting the
                    // launch pass or dropping other apps still allowed.
                    let read = Task { await capture.launchSnapshot(window) }
                    self.launchRead = (app,read)
                    let frame = await read.value
                    guard !Task.isCancelled else { return }
                    self.launchRead = nil
                    guard !read.isCancelled,let image = frame,
                          self.permitted(app,initial:true), self.entries[window.id] == nil,
                          self.current?.id != window.id else { continue }
                    self.store(window,image,initial:true)
                }
            }
            if !Task.isCancelled { self?.startup = nil }
        }
    }

    private func store(_ window:Window,_ image:CGImage,initial:Bool) {
        if let old = entries[window.id],!old.window.matches(window.target) { discard(window.id) }
        if let previous = entries.first(where:{ $0.key != window.id && $0.value.window.matches(window.target) }) {
            discard(previous.key)
        }
        let entry = Entry(window:window,pixels:PreviewPixels(image),initial:initial)
        if entries[window.id] == nil { audit.insert(window.id) }
        entries[window.id] = entry
        compact(budget.record(window.id))
        updated?(window,image,entry.date)
        observeClosure(window.owner)
    }

    private func compact(_ ids:[CGWindowID]) {
        for id in ids { entries[id]?.pixels.compact(constrained:budget.capacity < 4) }
    }

    private func cancelDeparture() {
        departure?.task.cancel()
        departure = nil
    }

    // Keep at most one optional read in flight. An old reply cannot replace
    // a newer snapshot, a reused window number or a subsequently cleared card.
    private func refresh(_ window:Window) {
        guard refreshOnLeave,let entry = entries[window.id],entry.window.matches(window.target),
              permitted(window.owner) else { return }
        cancelDeparture()
        let previous = entry.pixels
        let size = previous.longEdge
        let task = Task { @MainActor [weak self,weak previous] in
            defer { if !Task.isCancelled { self?.departure = nil } }
            guard !Task.isCancelled, self?.permitted(window.owner) == true,
                  let image = await window.departingSnapshot(previous:size),
                  !Task.isCancelled,let self,let previous,self.entries[window.id]?.pixels === previous,
                  self.current?.id != window.id,self.refreshOnLeave,self.permitted(window.owner) else { return }
            self.store(window,image,initial:false)
        }
        departure = (window,task)
    }

    // Workspace can announce activation before the previous app deactivates.
    // Only the first event for the tracked owner may request the exit frame.
    func deactivate(_ pid:pid_t) {
        guard pid == focusing else { return }
        if let current { refresh(current) }
        leave(pid)
    }

    func leave(_ pid:pid_t? = nil) {
        if let pid, pid != focusing { return }
        pending?.cancel()
        pending = nil
        sampling?.cancel()
        sampling = nil
        current = nil
        focusing = nil
    }

    func forget(_ pid:pid_t) {
        validation?.cancel()
        validation = nil
        if launchRead?.owner.processIdentifier == pid { cancelLaunchRead() }
        if departure?.window.owner.processIdentifier == pid { cancelDeparture() }
        leave(pid)
        for (id,entry) in entries where entry.window.owner.processIdentifier == pid { discard(id) }
    }

    func focus(_ app:NSRunningApplication?) {
        if let app,let focusing,focusing != app.processIdentifier { deactivate(focusing) }
        // A quick round trip can return to this process before the next
        // focusedWindow lookup. The old exit frame is already obsolete.
        if let app, focusing == nil,departure?.window.owner == app { cancelDeparture() }
        guard let app, permitted(app) else { leave(); return }
        focusing = app.processIdentifier
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            // AX and Workspace both announce a transition. Coalesce them
            // without making a stable foreground window wait for animation.
            let capture = PreviewCapture()
            // AXFocusedWindow can be briefly absent when a stage opens.
            // Retry only identity lookups, never the screenshot itself.
            var window:Window?
            // Inside one app the old window may shrink while the new stage
            // animates. Identify a genuine switch early, then still give the
            // new window the usual settling time before its own capture.
            let early = self?.refreshOnLeave == true && self?.current != nil
            let delays:[UInt64] = early ? [0,125,100,150,240] : [125,100,150,240]
            var settle:UInt64 = 0
            for delay in delays {
                if delay > 0 { try? await Task.sleep(nanoseconds:delay*1_000_000) }
                guard !Task.isCancelled,self?.permitted(app) == true else { return }
                window = await capture.focusedWindow(app)
                if delay == 0, let window {
                    if self?.current?.matches(window.target) == true { continue }
                    settle = 125
                }
                if window != nil { break }
            }
            guard !Task.isCancelled, let self else { return }
            guard let window else { self.current = nil; self.sampling?.cancel(); return }
            if self.current?.id == window.id, self.current?.matches(window.target) == true { return }
            if self.departure?.window.id == window.id { self.cancelDeparture() }
            if let previous = self.current { self.refresh(previous) }
            // A second AX notification for this same focus must not cancel
            // an already running read and leave the window without a preview.
            self.sampling?.cancel()
            self.current = window
            self.sampling = Task { @MainActor [weak self] in
                // During a transition check metadata only. Read pixels once,
                // and only if this exact window still owns the focus.
                for delay in [settle,100,150,240] {
                    if delay > 0 { try? await Task.sleep(nanoseconds:delay*1_000_000) }
                    guard !Task.isCancelled,self?.permitted(app) == true,app.isActive else { return }
                    guard await capture.readyForFocus(window) else { continue }
                    if let image = await capture.focusedSnapshot(window),let self,!Task.isCancelled,
                       self.permitted(app),self.current?.id == window.id {
                        self.store(window,image,initial:false)
                        return
                    }
                    break
                }
                if !Task.isCancelled,self?.current?.id == window.id { self?.current = nil }
            }
        }
    }

    func storedWindow(for candidate:Candidate) -> Window? {
        if let id = candidate.captureID {
            guard let window = entries[id]?.window,window.matches(candidate) else { return nil }
            return window
        }
        // Public capture associates the snapshot with the same AX element.
        // Never bind a saved image by title, geometry or app name alone.
        return entries.values.first(where:{ $0.window.matches(candidate) })?.window
    }

    @MainActor func preview(_ candidate:Candidate,hiddenOnly:Bool) async -> Preview? {
        guard let window = storedWindow(for:candidate), let target = candidate.handle else { return nil }
        let id = window.id
        // A slow validation of an unrelated app during the periodic sweep
        // must never hold up a panel. Only visible requests reach this path.
        let state = await PreviewCapture().availability(window,original:candidate.bounds?.size)
        guard !Task.isCancelled, let entry = entries[id], entry.window.matches(target) else { return nil }
        guard state != .invalid, permitted(window.owner,initial:entry.initial) else { discard(id); return nil }
        if hiddenOnly && state == .visible && !candidate.minimized { return nil }
        guard let image = await entry.pixels.read(), !Task.isCancelled,
              entries[id]?.pixels === entry.pixels else { return nil }
        let preferSaved = candidate.isOtherSpace || candidate.minimized || (state == .hidden &&
            (!entry.initial || max(image.width,image.height) >= 420))
        return (image,entry.date,preferSaved)
    }

    private func observeClosure(_ app:NSRunningApplication) {
        let pid = app.processIdentifier
        if watchers[pid] == nil {
            let observer = FocusObserver()
            observer.onDestroyed = { [weak self] element in
                guard let self else { return }
                for (id,entry) in self.entries where entry.window.owner == app &&
                    entry.window.target.element.matches(element) { self.discard(id) }
            }
            observer.attach(app,destructionOnly:true)
            watchers[pid] = (app,observer)
        }
        guard timer == nil else { return }
        if pressure == nil {
            let source = DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.main)
            source.setEventHandler { [weak self] in
                guard let self,let level = self.pressure?.data else { return }
                self.compact(self.budget.adjust(level))
            }
            pressure = source
            source.activate()
        }
        // Some apps omit destruction notifications. While images exist,
        // check permission and window identity, never request more pixels.
        let timer = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.validate() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    private func validate() {
        // Check the shared session once and the AX grant once per owner, even
        // while a slow identity check is in flight. Never depend on an observer
        // having registered successfully to discover a revoked grant.
        guard canCapture else {
            startup?.cancel()
            startup = nil
            cancelLaunchRead()
            cancelDeparture()
            leave()
            for id in entries.keys { discard(id) }
            return
        }
        for (pid,watcher) in watchers {
            let owner = watcher.owner
            guard !owner.isTerminated,owner.activationPolicy == .regular,let bundle = owner.bundleIdentifier,
                  (initialBundles.contains(bundle) || allowed(bundle)),Access.allowed(bundle)
            else { forget(pid);continue }
        }
        guard validation == nil,!entries.isEmpty else { return }
        let batch = audit.next { id in entries[id].map { AuditEntry(window:$0.window,pixels:$0.pixels) } }
        validation = Task(priority:.utility) { @MainActor [weak self] in
            guard !Task.isCancelled,let verifier = self?.verifier else { return }
            let invalid = await verifier.invalidated(batch.map(\.window))
            guard !Task.isCancelled,let self else { return }
            self.validation = nil
            for window in invalid {
                guard let pixels = batch.first(where:{ $0.window.id == window.id })?.pixels,
                      self.entries[window.id]?.pixels === pixels else { continue }
                self.discard(window.id)
            }
        }
    }

    private func discard(_ id:CGWindowID) {
        guard let entry = entries.removeValue(forKey:id) else { return }
        if departure?.window.id == id { cancelDeparture() }
        budget.forget(id)
        audit.remove(id)
        let pid = entry.window.owner.processIdentifier
        if current?.id == id { current = nil; sampling?.cancel() }
        if !entries.values.contains(where:{ $0.window.owner.processIdentifier == pid }) {
            watchers.removeValue(forKey:pid)?.observer.stop()
        }
        if entries.isEmpty {
            timer?.invalidate()
            timer = nil
            validation?.cancel()
            validation = nil
        }
        removed?(entry.window)
    }
}
