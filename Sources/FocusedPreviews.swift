import AppKit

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

    private var allowed: (String) -> Bool = { _ in false }
    private var initialBundles = Set<String>()
    private var requested = false
    private var startup:Task<Void,Never>?
    private var checkIndex = 0
    var preparing:Bool { startup != nil }
    private var entries = [CGWindowID:Entry]()
    private var recent = [CGWindowID]()
    // A cached card should not wait in the capture queue behind live frames.
    // Only metadata queries run on this actor.
    private let verifier = PreviewCapture()
    private var watchers = [pid_t:FocusObserver]()
    private var current:Window?
    private var pending:Task<Void,Never>?
    private var sampling:Task<Void,Never>?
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
        pending?.cancel()
        sampling?.cancel()
        validation?.cancel()
        timer?.invalidate()
    }

    func configure(settings:Options,running:Bool,apps:[NSRunningApplication]? = nil) {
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
        if initialBundles.isEmpty { startup?.cancel(); startup = nil }
        if let focusing, NSRunningApplication(processIdentifier:focusing).map({ permitted($0) }) != true { leave() }
        for (id,entry) in entries where !permitted(entry.window.owner,initial:entry.initial) { discard(id) }
    }

    private func permitted(_ app:NSRunningApplication,initial:Bool = false) -> Bool {
        guard PreviewCapture.supported, app.activationPolicy == .regular,
              app.processIdentifier != getpid(), !app.isTerminated, let bundle = app.bundleIdentifier,
              (initial ? initialBundles.contains(bundle) : allowed(bundle)),
              Access.allowed(bundle), screenAccess() else { return false }
        return (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true
    }

    // One opt-in pass at launch or when enabled. Separate the slow AX work
    // from interactive hover requests. No retries, activation or timer captures.
    private func preload(_ apps:[NSRunningApplication]) {
        startup?.cancel()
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
                    guard let image = await capture.launchSnapshot(window), !Task.isCancelled,
                          self.permitted(app,initial:true), self.entries[window.id] == nil,
                          self.current?.id != window.id else { continue }
                    self.store(window,image,initial:true)
                }
            }
            if !Task.isCancelled { self?.startup = nil }
        }
    }

    private func store(_ window:Window,_ image:CGImage,initial:Bool) {
        if let previous = entries.first(where:{ $0.key != window.id && $0.value.window.matches(window.target) }) {
            discard(previous.key)
        }
        let entry = Entry(window:window,pixels:PreviewPixels(image),initial:initial)
        entries[window.id] = entry
        // Keep the four latest captures immediately readable for quick
        // back-and-forth switches. Older entries keep their full resolution.
        recent.removeAll { $0 == window.id }
        recent.append(window.id)
        if recent.count > 4 { entries[recent.removeFirst()]?.pixels.compact() }
        updated?(window,image,entry.date)
        observeClosure(window.owner)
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
        leave(pid)
        for (id,entry) in entries where entry.window.owner.processIdentifier == pid { discard(id) }
    }

    func focus(_ app:NSRunningApplication?) {
        guard let app, permitted(app) else { leave(); return }
        if focusing != app.processIdentifier { leave() }
        focusing = app.processIdentifier
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            // AX and Workspace both announce a transition. Coalesce them
            // without making a stable foreground window wait for animation.
            let capture = PreviewCapture()
            // AXFocusedWindow can be briefly absent when a stage opens.
            // Retry only identity lookups, never the screenshot itself.
            var window:Window?
            for delay in [UInt64(125),100,150,240] {
                try? await Task.sleep(nanoseconds:delay*1_000_000)
                guard !Task.isCancelled,self?.permitted(app) == true else { return }
                window = await capture.focusedWindow(app)
                if window != nil { break }
            }
            guard !Task.isCancelled, let self else { return }
            guard let window else { self.current = nil; self.sampling?.cancel(); return }
            if self.current?.id == window.id, self.current?.matches(window.target) == true { return }
            // A second AX notification for this same focus must not cancel
            // an already running read and leave the window without a preview.
            self.sampling?.cancel()
            self.current = window
            self.sampling = Task { @MainActor [weak self] in
                // During a transition check metadata only. Read pixels once,
                // and only if this exact window still owns the focus.
                for delay in [UInt64(0),100,150,240] {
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
            watchers[pid] = observer
        }
        guard timer == nil else { return }
        // Some apps omit destruction notifications. While images exist,
        // check permission and window identity, never request more pixels.
        let timer = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.validate() }
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }

    private func validate() {
        guard validation == nil else { return }
        // Check permissions for every owner. Destruction notifications are
        // immediate. Bound the fallback work for apps that miss a notification.
        for observer in Array(watchers.values) {
            guard let pid = observer.pid, let sample = entries.values.first(where:{ $0.window.owner.processIdentifier == pid })
            else { continue }
            if !permitted(sample.window.owner,initial:sample.initial) { forget(pid) }
        }
        guard !entries.isEmpty else { return }
        let ids = entries.keys.sorted()
        let windows = (0..<min(5,ids.count)).compactMap { entries[ids[(checkIndex+$0)%ids.count]]?.window }
        checkIndex = (checkIndex+windows.count)%ids.count
        validation = Task { @MainActor [weak self] in
            for window in windows {
                guard !Task.isCancelled, let self else { return }
                let state = await self.verifier.availability(window)
                guard !Task.isCancelled, self.entries[window.id]?.window.matches(window.target) == true else { continue }
                if state == .invalid { self.discard(window.id) }
            }
            if !Task.isCancelled { self?.validation = nil }
        }
    }

    private func discard(_ id:CGWindowID) {
        guard let entry = entries.removeValue(forKey:id) else { return }
        recent.removeAll { $0 == id }
        let pid = entry.window.owner.processIdentifier
        if current?.id == id { current = nil; sampling?.cancel() }
        if !entries.values.contains(where:{ $0.window.owner.processIdentifier == pid }) {
            watchers.removeValue(forKey:pid)?.stop()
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
