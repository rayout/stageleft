import AppKit

final class Switcher {
    let prefs: Preferences
    let picker = PickerPanel()
    let catalog = Catalog()
    lazy var activation = Activation(catalog:catalog)
    let keyboard = Keyboard()
    let dock = DockWatcher()
    private var escapeMonitor: Any?
    let observer = FocusObserver()
    var paused = false
    var notice: (String) -> Void = { _ in }
    private var front: NSRunningApplication?
    private var watched = [NSObjectProtocol]()
    private var clickWatch: Any?
    private var localWatch: Any?
    private var eligible = false
    private var suspended = false
    private var locked = false
    private var focusRevision = 0
    private var permissionCheck: Timer?
    private var closeRequest: DispatchWorkItem?
    private var version = 0
    private var session: Selection<WindowID>?
    private var entries = [Candidate]()
    private var source: Invocation?
    private var anchor: Anchor?
    private var origin: Candidate?
    private var sessionOwner: NSRunningApplication?
    private var steps = [Int]()
    private var arrows = [UInt16]()
    private var released = false
    private var reveal = false
    private var started = 0.0
    private var returnAction: (() -> Void)?

    init(_ prefs: Preferences) {
        self.prefs = prefs
        keyboard.accept = { [weak self] in
            guard let self, self.isRunning, let app = self.front, app.isActive, let bundle = app.bundleIdentifier,
                  self.prefs.value.allows(.keyboard,bundle) else { return false }
            return self.eligible || self.activation.canReturn(to:bundle)
        }
        keyboard.send = { [weak self] in self?.receive($0) }
        keyboard.failed = { [weak self] in self?.notice(tr("Перехват отключён системой","Keyboard filter disabled")) }
        picker.model.click = { [weak self] id in self?.choose(id) }
        picker.model.close = { [weak self] id in self?.close(id) }
        picker.model.advance = { [weak self] delta in self?.move(delta) }
        activation.error = { [weak self] message in self?.notice(message) }
        activation.finished = { [weak self] in self?.refreshFront() }
        observer.onChange = { [weak self] in self?.focusEvent($0) }
    }

    var keyboardBusy: Bool { source == .keyboard }
    var dockBusy: Bool { source == .dock }
    var isRunning: Bool { prefs.value.onboarded && !paused && !suspended && !locked }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        func watch(_ name: Notification.Name, _ action:@escaping (Switcher,Notification)->Void) {
            watched.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                if let self { action(self,note) }
            })
        }
        watch(NSWorkspace.didActivateApplicationNotification) { me,note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                me.activation.outside(app)
                if me.source == .keyboard && me.sessionOwner != app {
                    if me.returnAction == nil || me.sessionOwner?.bundleIdentifier != app.bundleIdentifier { me.cancel() }
                }
            }
            me.refreshFront()
        }
        watch(NSWorkspace.didTerminateApplicationNotification) { me,n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            me.catalog.forget(app.processIdentifier)
            me.picker.thumbnails.sources.forget(app.processIdentifier)
            if app == me.sessionOwner { me.cancel() }
            if app.bundleIdentifier == "com.apple.dock" {
                if me.dockBusy { me.cancel() }
                me.dock.stop()
            }
        }
        watch(NSWorkspace.didLaunchApplicationNotification) { me,n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.bundleIdentifier == "com.apple.dock", me.isRunning, me.prefs.value.dock.enabled,
                Access.allowed("com.apple.dock") { me.dock.start(me) }
        }
        watch(NSWorkspace.activeSpaceDidChangeNotification) { me,_ in
            if !me.activation.busy { me.cancel() }
            me.refreshFront()
        }
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            watch(name) { me,_ in me.suspended = true; me.configure() }
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            watch(name) { me,_ in me.suspended = false; me.configure() }
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self,selector:#selector(lock),name:.init("com.apple.screenIsLocked"),object:nil)
        distributed.addObserver(self,selector:#selector(unlock),name:.init("com.apple.screenIsUnlocked"),object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(screenChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        prefs.changed = { [weak self] in self?.configure() }
        configure()
    }

    @objc func lock() { locked = true; configure() }
    @objc private func unlock() { locked = false; configure() }
    @objc private func screenChanged() { cancel() }

    func stop() {
        paused = true
        configure()
        watched.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        watched.removeAll()
    }

    func configure() {
        closeRequest?.cancel()
        closeRequest = nil
        cancel()
        activation.cancel()
        let settings = prefs.value
        let dockEnabled = isRunning && settings.dock.enabled && Access.allowed("com.apple.dock")
        if dockEnabled {
            dock.start(self)
        } else { dock.stop() }
        if let clickWatch { NSEvent.removeMonitor(clickWatch);self.clickWatch = nil }
        if let localWatch { NSEvent.removeMonitor(localWatch);self.localWatch = nil }
        if isRunning && settings.keyboard.enabled && AXIsProcessTrusted() {
            if !keyboard.start(settings.shortcut) { notice(tr("Сочетание недоступно","Shortcut unavailable")) }
        } else { keyboard.stop() }
        picker.thumbnails.sources.reset()
        if isRunning && (keyboard.enabled || (settings.dock.enabled && Access.allowed("com.apple.dock"))) {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
            clickWatch = NSEvent.addGlobalMonitorForEvents(matching:mask) { [weak self] _ in
                self?.activation.cancel()
                self?.dock.suppress()
                self?.cancel()
            }
            localWatch = NSEvent.addLocalMonitorForEvents(matching:mask) { [weak self] event in
                if let self, event.window !== self.picker.panel { self.cancel() }
                return event
            }
        }
        if !isRunning || !AXIsProcessTrusted() || (!settings.keyboard.enabled && !settings.dock.enabled) {
            catalog.clear()
        } else { catalog.discardExcluded(by:settings) }
        refreshFront()
    }

    private func refreshFront() {
        eligible = false
        focusRevision &+= 1
        let app = NSWorkspace.shared.frontmostApplication
        front = app
        guard isRunning, let app, app.processIdentifier != getpid(), let bundle = app.bundleIdentifier,
            app.activationPolicy == .regular, Access.allowed(bundle) else { observer.stop();return }
        if (prefs.value.allows(.keyboard,bundle) && keyboard.enabled) ||
           (prefs.value.allows(.dock,bundle) && Access.allowed("com.apple.dock")) {
            if observer.pid != app.processIdentifier {
                observer.attach(app)
            }
            record(app, rescan:true)
        } else { observer.stop() }
    }

    private func record(_ app:NSRunningApplication, rescan:Bool) {
        let revision = focusRevision
        catalog.queue.async { [weak self] in
            guard let self else { return }
            let hasTarget = self.catalog.record(app,rescan:rescan)
            DispatchQueue.main.async {
                guard self.focusRevision == revision, self.front == app, let bundle = app.bundleIdentifier else { return }
                self.eligible = hasTarget && self.isRunning && self.keyboard.enabled && self.prefs.value.allows(.keyboard,bundle)
            }
        }
    }

    private func focusEvent(_ notification:String) {
        guard isRunning, let front else { return }
        record(front,rescan:notification != kAXFocusedWindowChangedNotification)
        if notification == kAXUIElementDestroyedNotification && source != nil {
            checkOpenWindows()
        }
    }

    func cancel() {
        permissionCheck?.invalidate()
        permissionCheck = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if dockBusy { dock.suppress() }
        version &+= 1
        keyboard.resetSelection()
        session?.cancel()
        session = nil
        source = nil
        sessionOwner = nil
        anchor = nil
        origin = nil
        entries.removeAll()
        steps.removeAll()
        arrows.removeAll()
        released = false
        reveal = false
        returnAction = nil
        if picker.shown || !picker.model.cards.isEmpty { picker.hide() }
    }

    private func receive(_ command:KeyCommand) {
        switch command {
        case .step(let delta):
            if source != .keyboard {
                if activation.busy {
                    guard let next = activation.returnAction() else { return }
                    returnAction = next
                    sessionOwner = front
                    source = .keyboard
                    return
                }
                guard let front else { return }
                if source == .dock { cancelKeepingFilter() }
                begin(front,anchor:nil,step:delta)
            } else if returnAction != nil {
                return
            } else if released && session == nil {
                // Both taps arrived before AX returned the first snapshot. The
                // requested round trip ends at the original window.
                cancel()
            } else {
                steps.append(delta)
                reveal = true
                if session != nil { move(delta); showIfNeeded() }
            }
        case .finish:
            if let action = returnAction { cancel();action();return }
            guard source == .keyboard else { return }
            released = true
            if session != nil { confirm() }
        case .cancel: cancel()
        case .arrow(let key):
            guard source == .keyboard else { return }
            reveal = true
            if session != nil { showIfNeeded(); navigate(key) } else { arrows.append(key) }
        }
    }

    private func cancelKeepingFilter() {
        permissionCheck?.invalidate()
        permissionCheck = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor);self.escapeMonitor = nil }
        dock.suppress()
        version &+= 1
        session = nil
        source = nil
        sessionOwner = nil
        anchor = nil
        entries.removeAll()
        origin = nil
        if picker.shown || !picker.model.cards.isEmpty { picker.hide() }
    }

    func hover(_ app:NSRunningApplication, at anchor:Anchor,preparing:Bool = false) {
        guard isRunning, !keyboardBusy, !activation.busy, let bundle = app.bundleIdentifier, Access.allowed(bundle),
              prefs.value.allows(.dock,bundle) else { return }
        cancel()
        begin(app,anchor:anchor,step:nil,preparing:preparing)
    }

    func showHover(_ app:NSRunningApplication,at anchor:Anchor) {
        guard dockBusy, sessionOwner == app, !picker.shown else { return }
        guard isRunning, !activation.busy, !app.isTerminated, let bundle = app.bundleIdentifier,
              prefs.value.allows(.dock,bundle), Access.allowed(bundle), Access.allowed("com.apple.dock")
        else { cancel(); return }
        self.anchor = anchor
        reveal = true
        showIfNeeded()
    }

    private func begin(_ app:NSRunningApplication,anchor:Anchor?,step:Int?,preparing:Bool = false) {
        version &+= 1
        let token = version
        source = anchor == nil ? .keyboard : .dock
        self.anchor = anchor
        sessionOwner = app
        steps = step.map { [$0] } ?? []
        arrows = []
        released = false
        reveal = anchor != nil && !preparing
        started = ProcessInfo.processInfo.systemUptime
        let delay = prefs.value.keyboard.delay
        if anchor == nil {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay/1000) { [weak self] in
                guard let self, self.version == token, !self.released else { return }
                self.reveal = true
                self.showIfNeeded()
            }
        }
        let style = anchor == nil ? prefs.value.keyboard.style : prefs.value.dock.style
        catalog.queue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.catalog.scan(app,forPicker:style)
            DispatchQueue.main.async {
                guard self.version == token else { return }
                self.load(snapshot)
            }
        }
    }

    private func load(_ snapshot: Snapshot) {
        guard isRunning, let owner = sessionOwner, !owner.isTerminated,
              let bundle = owner.bundleIdentifier,Access.allowed(bundle),
              (source != .keyboard || owner.isActive) else { cancel();return }
        let available = snapshot.windows.filter(\.selectable)
        guard !available.isEmpty else { cancel();return }
        entries = snapshot.windows
        origin = entries.first { $0.id == snapshot.current }
        if source == .keyboard && available.count == 1 && origin != nil { cancel();return }
        var state = Selection(available.map(\.id),current:snapshot.current)
        for step in steps { state.step(step) }
        if source == .dock { state.highlight(available[0].id) }
        session = state
        if released { for key in arrows { navigate(key) }; confirm();return }
        if dockBusy && !reveal {
            picker.prepare(entries,selection:state.chosen,options:prefs.value,anchor:anchor)
            return
        }
        let held = (ProcessInfo.processInfo.systemUptime-started)*1000
        if Navigation.shouldReveal(heldMS:held,delay:prefs.value.keyboard.delay,steps:steps.count) { reveal = true }
        showIfNeeded()
        for key in arrows { navigate(key) }
    }

    private func showIfNeeded() {
        guard session != nil, reveal, !released, !picker.shown else { return }
        session?.show()
        picker.present(entries,selection:session?.chosen,options:prefs.value,anchor:anchor)
        guard picker.shown else { cancel(); return }
        watchPanel()
        if dockBusy {
            dock.keepPicker(at:NSEvent.mouseLocation)
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching:.keyDown) { [weak self] e in
                if e.keyCode == 53 { self?.cancel() }
            }
        }
    }

    private func watchPanel() {
        permissionCheck?.invalidate()
        let timer = Timer(timeInterval:0.65,repeats:true) { [weak self] _ in
            guard let self, self.picker.shown, let app = self.sessionOwner,
                  let bundle = app.bundleIdentifier, !app.isTerminated else { self?.cancel(); return }
            if !Access.allowed(bundle) || (self.dockBusy && !Access.allowed("com.apple.dock")) ||
                (self.picker.model.style != .list && !CGPreflightScreenCaptureAccess()) {
                self.configure()
                return
            }
            if app.processIdentifier != self.observer.pid || self.entries.contains(where:{ $0.id.pid != app.processIdentifier }) {
                self.checkOpenWindows()
            }
        }
        RunLoop.main.add(timer,forMode:.common)
        permissionCheck = timer
    }

    private func move(_ delta:Int) {
        picker.peek.hide()
        session?.step(delta)
        picker.model.selected = session?.chosen
        picker.announce()
    }

    private func navigate(_ key: UInt16) {
        picker.peek.hide()
        guard let state = session, !state.order.isEmpty else { return }
        let index = state.chosen.flatMap { state.order.firstIndex(of:$0) } ?? 0
        let next = Navigation.index(from:index,key:key,count:state.order.count,columns:picker.model.columns)
        session?.highlight(state.order[next])
        picker.model.selected = session?.chosen
        picker.announce()
    }

    private func choose(_ id:WindowID) {
        guard session?.order.contains(id) == true else { return }
        session?.highlight(id)
        confirm()
    }

    private func close(_ id:WindowID) {
        guard isRunning, picker.shown, let source, session?.order.contains(id) == true,
              let entry = entries.first(where:{ $0.id == id }), let target = entry.handle,
              let button = entry.closeButton, let bundle = entry.app.bundleIdentifier,
              prefs.value.allows(source,bundle) else { return }
        // End the selection first. Releasing Command must not activate another
        // window, and the panel must not cover the application's save sheet.
        cancel()
        let deadline = DispatchTime.now() + 0.8
        let request = DispatchWorkItem { [weak self] in
            guard DispatchTime.now() < deadline, target.requestClose(button) else {
                DispatchQueue.main.async { [weak self] in
                    self?.notice(tr("Не удалось закрыть это окно","Could not close this window"))
                }
                return
            }
        }
        request.notify(queue:.main) { [weak self,weak request] in
            if self?.closeRequest === request { self?.closeRequest = nil }
        }
        closeRequest = request
        catalog.queue.async(execute:request)
    }

    private func confirm() {
        let id = session?.finish()
        let target = entries.first { $0.id == id }
        let prior = origin
        cancel()
        if let target, target.id != prior?.id { activation.open(target,from:prior) }
    }

    private func checkOpenWindows() {
        let snapshot = entries
        let token = version
        catalog.queue.async { [weak self] in
            let closed = snapshot.filter { entry in
                if entry.app.isTerminated || entry.handle?.isValid == false { return true }
                guard entry.window == nil, entry.selectable, let menu = entry.menu else { return false }
                let app = Access.element(entry.id.pid)
                return WindowMenu.unique(entry.rawTitle,in:app)?.matches(menu) != true
            }.map(\.id)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == token else { return }
                for id in closed { self.session?.remove(id) }
                if self.session?.open == false { self.cancel();return }
                if let hover = self.picker.model.hover, closed.contains(hover) { self.picker.model.clearPointer() }
                self.picker.model.cards.removeAll { closed.contains($0.id) }
                self.picker.model.selected = self.session?.chosen
            }
        }
    }
}
