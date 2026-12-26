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
    var notice: (AppNotice) -> Void = { _ in }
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
    private var history = ApplicationHistory()
    private var applications: ApplicationSelection?
    private var pendingScan: DispatchWorkItem?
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
        keyboard.acceptApps = { [weak self] in
            guard let self, self.isRunning, self.prefs.value.switchesApps,
                  let app = self.front, app.isActive, let bundle = app.bundleIdentifier else { return false }
            return self.history.accepts(bundle)
        }
        keyboard.send = { [weak self] in self?.receive($0) }
        keyboard.failed = { [weak self] in self?.notice(AppNotice("Перехват отключён системой","Keyboard filter disabled")) }
        picker.model.click = { [weak self] id in self?.choose(id) }
        picker.model.close = { [weak self] id in self?.close(id) }
        picker.model.advance = { [weak self] delta in
            if self?.applications != nil { self?.navigateApplications(.window(delta)) }
            else { self?.move(delta) }
        }
        picker.model.selectApp = { [weak self] id in self?.changeApplication { $0.focus(id) } }
        picker.model.stepApp = { [weak self] in self?.navigateApplications(.application($0)) }
        activation.error = { [weak self] message in self?.notice(message) }
        activation.finished = { [weak self] in self?.refreshFront() }
        observer.onChange = { [weak self] in self?.focusEvent($0) }
    }

    var keyboardBusy: Bool { source == .keyboard }
    var dockBusy: Bool { source == .dock }
    var isRunning: Bool { prefs.value.onboarded && !paused && !suspended && !locked }

    func start() {
        locked = (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool == true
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
        watch(NSWorkspace.didDeactivateApplicationNotification) { me,n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                me.picker.thumbnails.memory.leave(app.processIdentifier)
            }
        }
        watch(NSWorkspace.didTerminateApplicationNotification) { me,n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            me.catalog.forget(app.processIdentifier)
            me.picker.thumbnails.sources.forget(app.processIdentifier)
            me.picker.thumbnails.memory.forget(app.processIdentifier)
            if app == me.sessionOwner || me.applications.flatMap({ me.history.apps[$0.app] }) == app {
                me.cancel()
            }
            me.refreshHistory()
            if let id = app.bundleIdentifier, me.applications != nil, me.history.apps[id] == nil {
                if me.applications?.app == id { me.cancel() }
                else {
                    me.applications?.forget(id)
                    if me.picker.shown { me.showApplications() }
                }
            }
            if app.bundleIdentifier == "com.apple.dock" {
                if me.dockBusy { me.cancel() }
                me.dock.stop()
            }
        }
        watch(NSWorkspace.didLaunchApplicationNotification) { me,n in
            me.refreshHistory()
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.bundleIdentifier == "com.apple.dock", me.isRunning, me.prefs.value.dock.enabled,
                Access.allowed("com.apple.dock") { me.dock.start(me) }
        }
        watch(NSWorkspace.activeSpaceDidChangeNotification) { me,_ in
            if me.activation.busy { me.activation.movedToSpace() }
            else { me.cancel() }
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
    @objc private func screenChanged() {
        cancel()
        picker.thumbnails.sources.reset()
    }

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
        picker.thumbnails.memory.configure(settings:settings,running:isRunning)
        let dockEnabled = isRunning && settings.dock.enabled && Access.allowed("com.apple.dock")
        if dockEnabled {
            dock.start(self)
        } else { dock.stop() }
        if let clickWatch { NSEvent.removeMonitor(clickWatch);self.clickWatch = nil }
        if let localWatch { NSEvent.removeMonitor(localWatch);self.localWatch = nil }
        if isRunning && settings.keyboard.enabled && AXIsProcessTrusted() {
            if !keyboard.start(settings.shortcut,applications:settings.applicationShortcut) {
                notice(AppNotice("Сочетание недоступно","Shortcut unavailable"))
            } else if settings.switchesApps && !keyboard.switchesApps {
                notice(AppNotice("⌥Tab занято. Переключение окон работает.","⌥Tab is in use. Window switching is available."))
            }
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
                if let self, event.window !== self.picker.panel { self.activation.cancel(); self.cancel() }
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
        refreshHistory()
        picker.thumbnails.memory.focus(isRunning ? app : nil)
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
        if notification == kAXFocusedWindowChangedNotification || notification == kAXWindowCreatedNotification ||
           notification == kAXWindowDeminiaturizedNotification { picker.thumbnails.memory.focus(front) }
        record(front,rescan:notification != kAXFocusedWindowChangedNotification)
        if notification == kAXUIElementDestroyedNotification && source != nil {
            checkOpenWindows()
        }
    }

    func cancel(keepingFilter:Bool = false) {
        permissionCheck?.invalidate()
        permissionCheck = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if dockBusy { dock.suppress() }
        version &+= 1
        if !keepingFilter { keyboard.resetSelection() }
        pendingScan?.cancel()
        pendingScan = nil
        applications = nil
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
        if picker.shown || !picker.model.cards.isEmpty || picker.model.applications != nil { picker.hide() }
    }

    private func receive(_ command:KeyCommand) {
        switch command {
        case .application(let delta):
            if applications == nil || released { beginApplications(delta) }
            else { navigateApplications(command) }
        case .window: navigateApplications(command)
        case .step(let delta):
            if applications != nil { cancel(keepingFilter:true) }
            if source != .keyboard {
                if activation.busy {
                    guard let next = activation.returnAction() else { return }
                    returnAction = next
                    sessionOwner = front
                    source = .keyboard
                    return
                }
                guard let front else { return }
                if source == .dock { cancel(keepingFilter:true) }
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
            if applications != nil { confirmApplication();return }
            if let action = returnAction { cancel();action();return }
            guard source == .keyboard else { return }
            released = true
            if session != nil { confirm() }
        case .cancel: cancel()
        case .arrow(let key):
            guard source == .keyboard else { return }
            if applications != nil { navigateApplications(command);return }
            reveal = true
            if session != nil { showIfNeeded(); navigate(key) } else { arrows.append(key) }
        }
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
        scan(app,style:style) { me,snapshot,_ in me.load(snapshot) }
    }

    // One foreground request for Dock, window switching or the application
    // rail. Cancel before queuing the next one and between slow AX calls.
    private func scan(_ app:NSRunningApplication,style:Presentation,delay:Double = 0,
                      reply:@escaping (Switcher,Snapshot,Bool)->Void) {
        pendingScan?.cancel()
        let token = version
        weak var job:DispatchWorkItem?
        let request = DispatchWorkItem { [weak self] in
            guard let self,let job,!job.isCancelled else { return }
            let allowed = !app.isTerminated && app.bundleIdentifier.map(Access.allowed) == true
            let snapshot = allowed ? self.catalog.scan(app,forPicker:style,cancelled:{ job.isCancelled }) :
                Snapshot(windows:[],current:nil)
            guard !job.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.version == token,self.pendingScan === job else { return }
                self.pendingScan = nil
                reply(self,snapshot,allowed)
            }
        }
        job = request
        pendingScan = request
        if delay > 0 { catalog.queue.asyncAfter(deadline:.now()+delay,execute:request) }
        else { catalog.queue.async(execute:request) }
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
            let lostAccess = self.applications.map { choice in
                self.picker.model.applications?.status == .ready && !Access.allowed(choice.app)
            } ?? !Access.allowed(bundle)
            if lostAccess || (self.dockBusy && !Access.allowed("com.apple.dock")) ||
                (self.picker.model.style != .list && !CGPreflightScreenCaptureAccess()) {
                self.configure()
                return
            }
            if !self.entries.isEmpty && (app.processIdentifier != self.observer.pid ||
                self.entries.contains(where:{ $0.id.pid != app.processIdentifier })) {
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
        if let apps = applications {
            guard apps.windows?.order.contains(id) == true else { return }
            openApplicationWindow(id)
            return
        }
        guard session?.order.contains(id) == true else { return }
        session?.highlight(id)
        confirm()
    }

    private func close(_ id:WindowID) {
        let windows = applications?.windows ?? session
        guard isRunning, picker.shown, let source, windows?.order.contains(id) == true,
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
                    self?.notice(AppNotice("Не удалось закрыть это окно","Could not close this window"))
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
        let appRevision = applications?.revision
        catalog.queue.async { [weak self] in
            let closed = snapshot.filter { entry in
                if entry.app.isTerminated || entry.handle?.isValid == false { return true }
                guard entry.window == nil, entry.selectable, let menu = entry.menu else { return false }
                let app = Access.element(entry.id.pid)
                return WindowMenu.unique(entry.rawTitle,in:app)?.matches(menu) != true
            }.map(\.id)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == token, self.applications?.revision == appRevision,
                      !closed.isEmpty else { return }
                for id in closed {
                    self.session?.remove(id)
                    self.applications?.remove(id)
                }
                if self.session?.open == false { self.cancel();return }
                self.entries.removeAll { closed.contains($0.id) }
                if let hover = self.picker.model.hover, closed.contains(hover) { self.picker.model.clearPointer() }
                self.picker.model.cards.removeAll { closed.contains($0.id) }
                self.picker.model.selected = self.applications?.windows?.chosen ?? self.session?.chosen
            }
        }
    }
}

extension Switcher {
    private func refreshHistory() {
        let empty = history.apps.isEmpty
        history.refresh(active:front,options:prefs.value,enabled:isRunning && keyboard.switchesApps)
        guard empty, !history.apps.isEmpty else { return }
        let token = history.seed
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let order = ApplicationHistory.visibleOwners()
            DispatchQueue.main.async { [weak self] in self?.history.seedOrder(order,token:token) }
        }
    }

    private func beginApplications(_ delta:Int) {
        guard isRunning, prefs.value.switchesApps, let front, front.isActive,
              let id = front.bundleIdentifier, let selection = history.selection(active:id,delta:delta)
        else { cancel(); return }
        cancel(keepingFilter:true)
        activation.cancel()
        source = .keyboard
        sessionOwner = front
        applications = selection
        let token = version
        let delay = prefs.value.keyboard.delay
        let start = DispatchTime.now()
        // A tap does no window work. During a hold prepare only the current
        // choice, leaving the user's reveal deadline and modifier unchanged.
        if delay >= 100 && prefs.value.keyboard.style != .list {
            let prepare = max(80,delay-210)
            DispatchQueue.main.asyncAfter(deadline:start+prepare/1000) { [weak self] in
                guard let self,self.version == token,!self.released,!self.picker.shown,
                      self.sessionOwner?.isActive == true,self.applications?.app == selection.app,
                      self.prefs.value.allows(.keyboard,selection.app),Access.allowed(selection.app) else { return }
                self.showApplications(preparing:true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:start+delay/1000) { [weak self] in
            guard let self, self.version == token, !self.released, !self.picker.shown else { return }
            self.showApplications()
        }
    }

    private func changeApplication(_ update:(inout ApplicationSelection)->Void) {
        guard var current = applications, !released else { return }
        update(&current)
        if current.app != applications?.app {
            pendingScan?.cancel()
            pendingScan = nil
            entries.removeAll()
        }
        applications = current
        showApplications()
    }

    private func navigateApplications(_ command:KeyCommand) {
        changeApplication { $0.navigate(command) }
    }

    private func showApplications(preparing:Bool = false) {
        guard let choice = applications, isRunning, !released else { return }
        picker.peek.hide()
        let visible = picker.shown
        guard picker.showApplications(choice,apps:history.apps,options:prefs.value,preparing:preparing) else {
            if !preparing { cancel() }
            return
        }
        picker.model.selected = choice.windows?.chosen
        if !visible && !preparing { watchPanel() }
        guard choice.windows == nil, pendingScan == nil, let app = history.apps[choice.app] else { return }
        let revision = choice.revision
        // Coalesce rapid Tab presses. A deliberate window selection has priority.
        scan(app,style:picker.model.style,delay:visible && !choice.inWindows ? 0.045:0) { me,snapshot,allowed in
            guard me.isRunning,me.applications?.revision == revision,
                  me.history.apps[choice.app] == app,!app.isTerminated else { return }
            me.entries = snapshot.windows.filter(\.selectable)
            guard me.applications?.load(me.entries.map(\.id),revision:revision) == true else { return }
            if me.released {
                if me.keyboard.awaitingWindow { me.confirmApplication() }
                else { me.cancel() }
                return
            }
            me.picker.model.applications?.status = allowed ? .ready:.blocked
            me.picker.populate(me.entries,selection:me.applications?.windows?.chosen)
            me.picker.announce()
        }
    }

    private func confirmApplication() {
        guard let choice = applications, isRunning, sessionOwner?.isActive == true,
              let app = history.apps[choice.app], !app.isTerminated,
              prefs.value.allows(.keyboard,choice.app) else { cancel();return }
        switch choice.target {
        case .application:
            cancel()
            if !history.activate(choice.app) {
                notice(AppNotice("Не удалось открыть приложение","Could not switch to the app"))
            }
        case .window(let id):
            openApplicationWindow(id)
        case .waiting:
            // A slow app must not steal focus long after the keys were released.
            guard !released else { return }
            released = true
            keyboard.waitForWindow()
            guard keyboard.awaitingWindow else { cancel();return }
            permissionCheck?.invalidate()
            picker.hide()
            let token = version
            DispatchQueue.main.asyncAfter(deadline:.now()+0.75) { [weak self] in
                guard let self, self.version == token, self.released else { return }
                let timedOut = self.keyboard.awaitingWindow
                self.cancel()
                if timedOut { self.notice(AppNotice("Приложение не ответило вовремя","The app did not respond in time")) }
            }
        case .unavailable: cancel()
        }
    }

    private func openApplicationWindow(_ id:WindowID) {
        guard isRunning, sessionOwner?.isActive == true, let bundle = applications?.app,
              prefs.value.allows(.keyboard,bundle), let target = entries.first(where:{ $0.id == id }),
              target.app.bundleIdentifier == bundle, !target.app.isTerminated else { cancel();return }
        cancel()
        activation.open(target,from:nil)
    }
}
