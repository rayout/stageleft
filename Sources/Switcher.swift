import AppKit

final class Switcher {
    let prefs: Preferences
    let picker = PickerPanel()
    let catalog = Catalog()
    lazy var activation = Activation(catalog:catalog)
    let keyboard = Keyboard()
    let dock:DockWatcher
    let appDock = AppDock()
    var systemDock:SystemDock?
    var replacesSystemDock:Bool { systemDock?.replaced == true }
    private var dockCycle = AppDockCycle()
    private struct NumberedGroup {
        let group:AppDockGroup
        let slot:Int
        let front:NSRunningApplication?
        let inFlight:WindowID?
        var presses = 1
        var keyCount:UInt32
    }
    private var numberRequest:NumberedGroup?
    private var numberGroupID:UUID?
    private var numberCycle = AppDockCycle()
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
    private var pendingFocus:DispatchWorkItem?
    private var pendingValidation:DispatchWorkItem?
    private var validateAgain = false
    private var permissionCheck: Timer?
    private var closeRequest: DispatchWorkItem?
    private var actionRequests = [WindowID:DispatchWorkItem]()
    private var pins = WindowPins()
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
    // Freeze the app order for one hover or key hold. Activation updates
    // recency only for the next picker.
    private var windowGroup:(id:UUID,name:String,order:[String])?
    private var remainingGroup:(apps:ArraySlice<NSRunningApplication>,rows:[Candidate])?
    private var steps = [Int]()
    private var arrows = [UInt16]()
    private var released = false
    private var reveal = false
    private var started = 0.0
    private var returnAction: (() -> Void)?

    init(_ prefs: Preferences,dock:DockWatcher = DockWatcher()) {
        self.dock = dock
        self.prefs = prefs
        keyboard.accept = { [weak self] in
            guard let self, self.isRunning, self.picker.model.windowFilter == nil,
                  let app = self.front, app.isActive, let bundle = app.bundleIdentifier,
                  self.prefs.value.allows(.keyboard,bundle) else { return false }
            return self.eligible || self.activation.canReturn(to:bundle) ||
                (self.observer.pid == app.processIdentifier && self.appDock.hasOtherGroupWindow(for:bundle))
        }
        keyboard.acceptApps = { [weak self] in
            guard let self, self.isRunning, self.picker.model.windowFilter == nil, self.prefs.value.switchesApps,
                  let app = self.front, app.isActive, let bundle = app.bundleIdentifier else { return false }
            return self.history.accepts(bundle,count:self.appDock.switcherWindowCount)
        }
        keyboard.send = { [weak self] in self?.receive($0) }
        keyboard.failed = { [weak self] in
            Diagnostics.current?.record(.keyboardStopped)
            self?.notice(AppNotice("Перехват отключён системой","Keyboard filter disabled"))
        }
        picker.model.click = { [weak self] id in self?.choose(id) }
        picker.model.beginFiltering = { [weak self] in
            self?.keyboard.resetSelection()
            self?.dock.suppress()
            self?.picker.peek.hide()
        }
        picker.model.cancelFiltering = { [weak self] in self?.cancel() }
        picker.model.close = { [weak self] id in self?.close(id) }
        picker.model.requestActions = { [weak self] id in self?.prepareActions(id) }
        picker.model.act = { [weak self] id,action in self?.perform(action,for:id) }
        picker.model.advance = { [weak self] delta in
            if self?.applications != nil { self?.navigateApplications(.window(delta)) }
            else { self?.move(delta) }
        }
        picker.model.selectApp = { [weak self] id in self?.changeApplication { $0.focus(id) } }
        picker.model.stepApp = { [weak self] in self?.navigateApplications(.application($0)) }
        activation.error = { [weak self] message in
            Diagnostics.current?.record(.windowActivationFailed)
            self?.notice(message)
        }
        activation.finished = { [weak self] in
            guard let self else { return }
            if let app = self.front,app.isActive,self.observer.pid == app.processIdentifier {
                self.picker.thumbnails.memory.focus(app)
                self.record(app)
            } else { self.refreshFront() }
        }
        observer.onChange = { [weak self] in self?.focusEvent($0) }
    }

    var keyboardBusy: Bool { source == .keyboard || picker.model.windowFilter != nil }
    var dockBusy: Bool { source == .dock }
    func usingAppDock(on display:NSScreen? = nil) -> Bool {
        guard dockBusy,let anchor,anchor.appDock else { return false }
        return display == nil || display == anchor.display
    }
    var currentAppDockOwner:NSRunningApplication? { usingAppDock() ? sessionOwner:nil }
    private func allowsAction(_ source:Invocation,_ bundle:String) -> Bool {
        usingAppDock() ? appDock.enabled && prefs.value.allowsDockClick(bundle) : prefs.value.allows(source,bundle)
    }
    private var dockHasAccess:Bool {
        usingAppDock() ? appDock.enabled:Access.allowed("com.apple.dock")
    }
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
                me.appDock.windowFit.cancel(for:app)
                me.picker.thumbnails.memory.deactivate(app.processIdentifier)
                me.appDock.settleCount(app)
            }
        }
        watch(NSWorkspace.didTerminateApplicationNotification) { me,n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            me.catalog.forget(app.processIdentifier)
            me.pins.forget(app.processIdentifier)
            me.picker.thumbnails.sources.forget(app.processIdentifier)
            me.picker.thumbnails.memory.forget(app.processIdentifier)
            if app == me.sessionOwner || me.applications.flatMap({ me.history.apps[$0.app] }) == app {
                me.cancel()
            }
            me.refreshHistory()
            me.appDock.refresh()
            if let id = app.bundleIdentifier, me.applications != nil, me.history.apps[id] == nil {
                if me.applications?.app == id { me.cancel() }
                else {
                    me.applications?.forget(id)
                    if me.picker.shown { me.showApplications() }
                }
            }
            if app.bundleIdentifier == "com.apple.dock" {
                if me.dockBusy && !me.usingAppDock() { me.cancel() }
                if !me.appDock.enabled { me.dock.stop() }
            }
        }
        watch(NSWorkspace.didLaunchApplicationNotification) { me,n in
            me.refreshHistory()
            me.appDock.refresh()
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.bundleIdentifier == "com.apple.dock", me.isRunning, !me.replacesSystemDock, me.prefs.value.dock.enabled,
                Access.allowed("com.apple.dock") { me.dock.start(me) }
        }
        for name in [NSWorkspace.didHideApplicationNotification,NSWorkspace.didUnhideApplicationNotification] {
            watch(name) { me,_ in me.appDock.refresh() }
        }
        watch(NSWorkspace.activeSpaceDidChangeNotification) { me,_ in
            if me.activation.busy { me.activation.movedToSpace() }
            else { me.cancel() }
            me.dock.spaceChanged()
            me.refreshFront(spaceChanged:true)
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
        prefs.dockChanged = { [weak self] prior in
            guard let self else { return }
            if self.numberRequest != nil { self.cancel() }
            if prior.groups != self.prefs.appDock.groups || prior.recentGroupsFirst != self.prefs.appDock.recentGroupsFirst {
                self.numberGroupID = nil
            }
            if self.windowGroup != nil,self.source == .keyboard,
               prior.groups != self.prefs.appDock.groups || prior.keyboardGroupWindows != self.prefs.appDock.keyboardGroupWindows {
                self.cancel()
            }
            if prior.enabled != self.prefs.appDock.enabled || self.appDock.hosts.isEmpty == self.appDock.enabled { self.configure() }
            else { self.appDock.settingsChanged(from:prior) }
        }
        configure()
    }

    @objc func lock() { locked = true; configure() }
    @objc private func unlock() { locked = false; configure() }
    @objc private func screenChanged() {
        cancel()
        picker.thumbnails.sources.reset()
        appDock.screensChanged()
    }

    func stop() {
        paused = true
        systemDock?.restoreOnExit()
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
        numberGroupID = nil
        numberCycle = AppDockCycle()
        let settings = prefs.value
        if !isRunning || !AXIsProcessTrusted() { pins = WindowPins() }
        else { pins.restrict(to:settings) }
        picker.thumbnails.memory.configure(settings:settings,running:isRunning)
        appDock.configure(self)
        // Sleep and lock only suspend the panel. Keep its ownership across
        // those transitions, but release on pause, exit, reset or disable.
        if paused || !settings.onboarded || !prefs.appDock.enabled || !prefs.appDock.hideSystemDock {
            systemDock?.setHidden(false)
        }
        let dockEnabled = isRunning && (appDock.enabled || (settings.dock.enabled && Access.allowed("com.apple.dock")))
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
        if isRunning && (keyboard.enabled || dockEnabled) {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
            clickWatch = NSEvent.addGlobalMonitorForEvents(matching:mask) { [weak self] event in
                self?.activation.cancel()
                self?.dock.suppress()
                self?.cancel()
                self?.appDock.titleClick(event)
            }
            localWatch = NSEvent.addLocalMonitorForEvents(matching:mask) { [weak self] event in
                self?.appDock.windowFit.cancel()
                if let self, event.window !== self.picker.panel { self.activation.cancel(); self.cancel() }
                return event
            }
        }
        if !isRunning || !AXIsProcessTrusted() || (!settings.keyboard.enabled && !settings.dock.enabled) {
            catalog.clear()
        } else { catalog.discardExcluded(by:settings) }
        refreshFront()
    }

    private func refreshFront(spaceChanged:Bool = false) {
        keyboard.recoverTimeout()
        cancelFocusRead()
        let app = NSWorkspace.shared.frontmostApplication
        let unchanged = front == app
        if !unchanged { eligible = false }
        front = app
        if spaceChanged && unchanged { appDock.spaceChanged(app) }
        else { appDock.refresh() }
        refreshHistory()
        picker.thumbnails.memory.focus(isRunning ? app : nil)
        guard isRunning, let app, app.processIdentifier != getpid(), let bundle = app.bundleIdentifier,
            app.activationPolicy == .regular, Access.allowed(bundle) else { eligible = false;observer.stop();return }
        if (prefs.value.allows(.keyboard,bundle) && keyboard.enabled) ||
           (appDock.enabled && prefs.value.allowsDockClick(bundle)) ||
           (!replacesSystemDock && prefs.value.allows(.dock,bundle) && Access.allowed("com.apple.dock")) {
            if observer.pid != app.processIdentifier {
                observer.attach(app)
            }
            record(app,rescan:!unchanged || spaceChanged)
        } else { eligible = false;observer.stop() }
    }

    private func cancelFocusRead() {
        pendingFocus?.cancel()
        pendingFocus = nil
    }

    // At most one background read can compete with a shortcut. Keep the
    // last result for the same owner until its replacement is available.
    private func record(_ app:NSRunningApplication,rescan:Bool = false) {
        cancelFocusRead()
        weak var job:DispatchWorkItem?
        let task = DispatchWorkItem { [weak self] in
            guard let self,let job,!job.isCancelled else { return }
            let hasTarget = self.catalog.record(app,rescan:rescan,cancelled:{ job.isCancelled })
            guard !job.isCancelled else { return }
            DispatchQueue.main.async {
                guard self.pendingFocus === job else { return }
                self.pendingFocus = nil
                guard self.front == app,let bundle = app.bundleIdentifier else { return }
                self.eligible = hasTarget && self.isRunning && self.keyboard.enabled && self.prefs.value.allows(.keyboard,bundle)
            }
        }
        job = task
        pendingFocus = task
        catalog.queue.async(execute:task)
    }

    private func focusEvent(_ notification:String) {
        guard isRunning, let front else { return }
        if notification == kAXFocusedWindowChangedNotification { appDock.focusChanged(front,windowChanged:true) }
        if notification == kAXFocusedWindowChangedNotification || notification == kAXWindowCreatedNotification ||
           notification == kAXWindowDeminiaturizedNotification { picker.thumbnails.memory.focus(front) }
        if notification != kAXUIElementDestroyedNotification || pendingFocus == nil { record(front) }
        if notification == kAXUIElementDestroyedNotification && source != nil {
            checkOpenWindows()
        }
    }

    func cancel(keepingFilter:Bool = false) {
        let wasAppDock = usingAppDock()
        stopActions()
        permissionCheck?.invalidate()
        permissionCheck = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if dockBusy { dock.suppress() }
        version &+= 1
        if !keepingFilter { keyboard.resetSelection() }
        pendingScan?.cancel()
        pendingScan = nil
        pendingValidation?.cancel()
        pendingValidation = nil
        validateAgain = false
        applications = nil
        session?.cancel()
        session = nil
        source = nil
        sessionOwner = nil
        windowGroup = nil
        remainingGroup = nil
        numberRequest = nil
        anchor = nil
        origin = nil
        entries.removeAll()
        if !picker.model.pinned.isEmpty { picker.model.pinned = [] }
        steps.removeAll()
        arrows.removeAll()
        released = false
        reveal = false
        returnAction = nil
        if picker.shown || picker.model.fileDrag || !picker.model.cards.isEmpty || picker.model.applications != nil { picker.hide() }
        if wasAppDock { appDock.resume() }
    }

    private func receive(_ command:KeyCommand) {
        if numberRequest != nil { cancel(keepingFilter:true) }
        if picker.model.windowFilter != nil {
            if case .cancel = command { cancel() }
            return
        }
        switch command {
        case .application(let delta):
            if applications == nil || released { beginApplications(delta) }
            else { navigateApplications(command) }
        case .window: navigateApplications(command)
        case .step(let delta):
            if applications != nil { cancel(keepingFilter:true) }
            if source != .keyboard {
                guard let front else { return }
                if source == .dock { cancel(keepingFilter:true) }
                if activation.busy,!activation.reachedLocalWindow(in:front),let next = activation.returnAction() {
                    returnAction = next
                    sessionOwner = front
                    source = .keyboard
                    steps = [delta]
                    let token = version
                    DispatchQueue.main.asyncAfter(deadline:.now()+prefs.value.keyboard.delay/1000) { [weak self] in
                        guard let self,token == self.version,self.returnAction != nil else { return }
                        self.expandReturn()
                    }
                    return
                }
                if activation.busy { activation.cancel() }
                begin(front,anchor:nil,step:delta)
            } else if returnAction != nil {
                expandReturn(additionalStep:delta)
            } else if released && session == nil {
                // Both taps arrived before AX returned the first snapshot. The
                // requested round trip ends at the original window.
                cancel()
            } else {
                steps.append(delta)
                reveal = true
                if session != nil { move(delta) }
                showIfNeeded()
            }
        case .finish:
            if applications != nil { confirmApplication();return }
            if let action = returnAction { cancel();action();return }
            guard source == .keyboard else { return }
            released = true
            if session != nil { confirm() }
            else if let pending = remainingGroup {
                remainingGroup = nil
                finishGroup(pending.rows)
            }
        case .cancel: cancel()
        case .arrow(let key):
            guard source == .keyboard else { return }
            if applications != nil { navigateApplications(command);return }
            if returnAction != nil { expandReturn(); if source != .keyboard { return } }
            reveal = true
            if session != nil { showIfNeeded(); navigate(key) }
            else { arrows.append(key);showIfNeeded() }
        }
    }

    // A quick tap during a transition means "go back". A hold or another
    // step is a normal picker gesture, including the first step of the hold.
    private func expandReturn(additionalStep:Int? = nil) {
        guard let app = front,app.isActive,app == sessionOwner,let first = steps.first else { cancel();return }
        cancel(keepingFilter:true)
        activation.cancel()
        begin(app,anchor:nil,step:first)
        if let additionalStep { steps.append(additionalStep) }
        reveal = true
    }

    func clickAppDock(_ app:NSRunningApplication,at anchor:Anchor,gesture:AppDockGesture) {
        guard appDock.enabled,let id = app.bundleIdentifier,!app.isTerminated else { return }
        activation.cancel()
        let action = gesture.scrolling || gesture == .number ? AppDockOptions.Click.cycle:prefs.appDock.click(for:id)
        guard prefs.value.allowsDockClick(id),Access.allowed(id) else {
            if gesture == .click || gesture == .number { appDock.launch(id) }
            return
        }
        let previous = NSWorkspace.shared.frontmostApplication
        let style = action == .cycle && gesture != .choose ? Presentation.list:prefs.value.profile(.dock,for:id).style
        scan(app,style:style) { me,snapshot,allowed in
            guard me.appDock.enabled,me.appDock.running[id] == app,!app.isTerminated,
                  NSWorkspace.shared.frontmostApplication == previous,
                  me.appDock.hosts.contains(where:{ $0.screen == anchor.display }) else { return }
            let rows = snapshot.windows.filter(\.selectable)
            if allowed { me.appDock.confirmCount(snapshot.windows.count,for:app) }
            guard allowed,!rows.isEmpty else {
                if gesture == .click || gesture == .number { me.appDock.launch(id) }
                return
            }
            if gesture.scrolling && rows.count < 2 { return }
            let current = rows.first { $0.id == snapshot.current }
            if gesture == .choose || (rows.count > 1 && action != .cycle) {
                guard let host = me.appDock.hosts.first(where:{ $0.screen == anchor.display }),
                      let latest = host.anchor(.app(id)) else { return }
                me.dock.select(app,at:latest)
                me.begin(app,anchor:latest,step:nil,snapshot:snapshot)
                return
            }
            if rows.count == 1,let current,action == .minimizeOrPreviews,let target = current.handle {
                let revision = me.version
                me.catalog.queue.async { [weak me] in
                    guard target.hasFocus else { return }
                    let controls = WindowActions(target:target)
                    guard !controls.minimized,target.hasFocus,!target.owner.isTerminated else { return }
                    if !controls.perform(.minimize,on:target) {
                        DispatchQueue.main.async { [weak me] in
                            guard let me,me.version == revision else { return }
                            me.notice(AppNotice("Не удалось свернуть окно","Could not minimize the window"))
                        }
                    }
                }
                return
            }
            let direction:Int
            if case .scroll(let delta) = gesture { direction = delta }
            else { direction = 1 }
            let selected = me.dockCycle.next(rows.map(\.id),current:current?.id,
                now:ProcessInfo.processInfo.systemUptime,direction:direction)
            guard let target = rows.first(where:{ $0.id == selected }),target.id != current?.id else { return }
            me.activation.open(target,from:current)
        }
    }

    func hover(_ app:NSRunningApplication, at anchor:Anchor,preparing:Bool = false,fileDrag:Bool = false) {
        hover(.app(app),at:anchor,preparing:preparing,fileDrag:fileDrag)
    }

    func hover(_ target:DockHoverTarget,at anchor:Anchor,preparing:Bool = false,fileDrag:Bool = false) {
        guard isRunning,!keyboardBusy,!activation.busy else { return }
        switch target {
        case .app(let app):
            guard anchor.group == nil,let bundle = app.bundleIdentifier,prefs.value.allows(.dock,bundle) else { return }
            guard Access.allowed(bundle) else { Diagnostics.current?.record(.noAccess);return }
            cancel()
            picker.model.fileDrag = fileDrag
            begin(app,anchor:anchor,step:nil,preparing:preparing)
        case .group(let key):
            guard anchor.appDock,let group = anchor.group,group.id == key else { return }
            let apps = appDock.groupApps(key)
            guard !apps.isEmpty else { return }
            cancel()
            picker.model.fileDrag = fileDrag
            source = .dock
            self.anchor = anchor
            reveal = !preparing
            started = ProcessInfo.processInfo.systemUptime
            windowGroup = (key,group.name,apps.compactMap(\.bundleIdentifier))
            scanGroup(apps[...],rows:[])
        }
    }

    // Number shortcuts work independently of hover previews and the window
    // switcher. Coalesce taps while AX is reading the group's windows.
    func cycleNumberedGroup(_ key:UUID,slot:Int) {
        guard let group = prefs.appDock.groups.first(where:{ $0.id == key }) else { return }
        let count = CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown)
        let front = NSWorkspace.shared.frontmostApplication
        if var pending = numberRequest,pending.group == group,pending.slot == slot,pending.front == front {
            pending.presses += 1
            pending.keyCount = count
            numberRequest = pending
            return
        }
        let target = activation.targetID
        if let target {
            guard numberGroupID == key,numberCycle.last == target else { return }
            activation.cancel()
        }
        cancel()
        dock.suppress()
        if numberGroupID != key { numberGroupID = key;numberCycle = AppDockCycle() }
        numberRequest = NumberedGroup(group:group,slot:slot,front:front,inFlight:target,keyCount:count)
        let apps = appDock.groupOrder(group).compactMap { appDock.running[$0] }
        scanGroup(apps[...],rows:[])
    }

    private func finishNumberedGroup(_ request:NumberedGroup,windows:[Candidate]) {
        numberRequest = nil
        let front = NSWorkspace.shared.frontmostApplication
        guard appDock.enabled,!keyboard.recording,prefs.appDock.numberKeys != .off,
              !appDock.hosts.contains(where:\.engaged),let host = appDock.hosts.first,
              host.layout.numberedItems.firstIndex(of:.group(request.group.id)) == request.slot,
              prefs.appDock.groups.contains(request.group),
              request.keyCount == CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown),
              front == request.front || (request.inFlight != nil && request.inFlight?.pid == front?.processIdentifier)
        else { return }
        let rows = windows.filter(\.selectable)
        let focused = rows.first(where:\.selected)
        let next = numberCycle.next(rows.map(\.id),current:request.inFlight ?? focused?.id,
            now:ProcessInfo.processInfo.systemUptime,presses:request.presses)
        guard let next else {
            // Leave the choice to the user when nothing is open.
            if !host.window.isVisible { host.window.orderFrontRegardless() }
            host.groupPanel.show(request.group.id,on:host)
            appDock.resume()
            return
        }
        guard next != focused?.id,let target = rows.first(where:{ $0.id == next }),
              let id = target.app.bundleIdentifier,prefs.value.allowsDockClick(id),Access.allowed(id) else { return }
        activation.open(target,from:focused)
    }

    // The catalog owns AX identities on one serial queue. Reuse its cancellable
    // scan per member and publish once so cards never shift under the pointer.
    private func scanGroup(_ remaining:ArraySlice<NSRunningApplication>,rows:[Candidate]) {
        let numbered = numberRequest != nil
        guard let source = numbered ? Invocation.dock : self.source else { return }
        guard let app = remaining.first else { finishGroup(rows);return }
        // A quick forward tap needs only the first available alternative.
        // Wait for a hold or second press before querying any further apps.
        if source == .keyboard,!reveal,steps == [1],rows.contains(where:{ $0.selectable && !$0.selected && !$0.app.isTerminated }) {
            if released { finishGroup(rows) }
            else { remainingGroup = (remaining,rows) }
            return
        }
        guard !app.isTerminated,let bundle = app.bundleIdentifier,
              numbered ? prefs.value.allowsDockClick(bundle) : prefs.value.allows(source,bundle) else {
            scanGroup(remaining.dropFirst(),rows:rows)
            return
        }
        scan(app,style:numbered ? .list:prefs.value.profile(source,for:bundle).style) { me,snapshot,allowed in
            if source == .dock,allowed { me.appDock.confirmCount(snapshot.windows.count,for:app) }
            me.scanGroup(remaining.dropFirst(),rows:rows + snapshot.windows)
        }
    }

    private func finishGroup(_ rows:[Candidate]) {
        let windows = rows.filter { !$0.app.isTerminated }
        if let request = numberRequest { finishNumberedGroup(request,windows:windows);return }
        if source == .keyboard,windows.allSatisfy({ $0.app.bundleIdentifier == sessionOwner?.bundleIdentifier }) {
            windowGroup = nil
        }
        load(Snapshot(windows:windows,current:windows.first(where:\.selected)?.id))
    }

    private var groupAccess:Bool {
        guard let source,let key = windowGroup?.id,appDock.enabled,
              let group = prefs.appDock.groups.first(where:{ $0.id == key }) else { return false }
        if source == .keyboard {
            guard prefs.appDock.keyboardGroupWindows,let owner = sessionOwner,owner.isActive,
                  let id = owner.bundleIdentifier,group.apps.contains(id),prefs.value.allows(.keyboard,id) else { return false }
        } else if !usingAppDock() || !prefs.appDock.groupPreviews { return false }
        return Set(entries.compactMap { $0.app.bundleIdentifier }).allSatisfy {
            group.apps.contains($0) && prefs.value.allows(source,$0) && Access.allowed($0)
        }
    }

    func showHover(_ app:NSRunningApplication,at anchor:Anchor) {
        showHover(.app(app),at:anchor)
    }

    func showHover(_ target:DockHoverTarget,at anchor:Anchor) {
        guard dockBusy,!picker.shown else { return }
        switch target {
        case .app(let app):
            guard sessionOwner == app,anchor.group == nil else { return }
            guard !app.isTerminated,let bundle = app.bundleIdentifier,
                  prefs.value.allows(.dock,bundle),Access.allowed(bundle) else { cancel();return }
        case .group(let key):
            guard self.anchor?.group?.id == key,anchor.group?.id == key else { return }
            guard groupAccess else { cancel();return }
        }
        guard isRunning,!activation.busy,dockHasAccess,self.anchor?.appDock == anchor.appDock else { cancel();return }
        self.anchor = anchor
        reveal = true
        showIfNeeded()
    }

    private func begin(_ app:NSRunningApplication,anchor:Anchor?,step:Int?,preparing:Bool = false,snapshot:Snapshot? = nil) {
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
        if let snapshot { load(snapshot);return }
        if anchor == nil,step != nil,prefs.appDock.keyboardGroupWindows,let bundle = app.bundleIdentifier,
           let group = prefs.appDock.group(for:bundle) {
            let apps = appDock.groupApps(group.id,for:.keyboard,startingWith:app)
            if apps.count > 1,apps.first == app {
                let name = appDock.groupIcons[group.id]?.name ?? group.title(names:[:])
                windowGroup = (group.id,name,apps.compactMap(\.bundleIdentifier))
                scanGroup(apps[...],rows:[])
                return
            }
        }
        let style = prefs.value.profile(anchor == nil ? .keyboard:.dock,for:app.bundleIdentifier ?? "").style
        scan(app,style:style) { me,snapshot,_ in me.load(snapshot) }
    }

    // One foreground request for Dock, window switching or the application
    // rail. Cancel before queuing the next one and between slow AX calls.
    private func scan(_ app:NSRunningApplication,style:Presentation,delay:Double = 0,deliverAfter:DispatchTime? = nil,
                      reply:@escaping (Switcher,Snapshot,Bool)->Void) {
        if eligible { cancelFocusRead() }
        pendingScan?.cancel()
        let token = version
        weak var job:DispatchWorkItem?
        let request = DispatchWorkItem { [weak self] in
            guard let self,let job,!job.isCancelled else { return }
            let allowed = !app.isTerminated && app.bundleIdentifier.map(Access.allowed) == true
            let snapshot = allowed ? self.catalog.scan(app,forPicker:style,cancelled:{ job.isCancelled }) :
                Snapshot(windows:[],current:nil)
            guard !job.isCancelled else { return }
            let deliver = DispatchWorkItem { [weak self] in
                guard let self,self.version == token,self.pendingScan === job else { return }
                self.pendingScan = nil
                reply(self,snapshot,allowed)
            }
            if let deliverAfter,deliverAfter > .now() {
                DispatchQueue.main.asyncAfter(deadline:deliverAfter,execute:deliver)
            } else { DispatchQueue.main.async(execute:deliver) }
        }
        job = request
        pendingScan = request
        if delay > 0 { catalog.queue.asyncAfter(deadline:.now()+delay,execute:request) }
        else { catalog.queue.async(execute:request) }
    }

    private func load(_ snapshot: Snapshot) {
        guard isRunning else { cancel();return }
        if anchor?.group == nil {
            guard let owner = sessionOwner,!owner.isTerminated,let bundle = owner.bundleIdentifier,
                  Access.allowed(bundle),(source != .keyboard || owner.isActive) else { cancel();return }
            if usingAppDock() { appDock.confirmCount(snapshot.windows.count,for:owner) }
        }
        let available = snapshot.windows.filter(\.selectable)
        guard !available.isEmpty else {
            if dockBusy { Diagnostics.current?.record(.emptyWindows) }
            cancel()
            return
        }
        entries = ordered(snapshot.windows)
        if windowGroup != nil && !groupAccess { cancel();return }
        origin = entries.first { $0.id == snapshot.current }
        if source == .keyboard && available.count == 1 && origin != nil { cancel();return }
        let choices = windowGroup != nil && source == .keyboard ? entries.filter(\.selectable):available
        var state = Selection(choices.map(\.id),current:snapshot.current)
        for step in steps { state.step(step) }
        // The first keyboard step still means "previous actual window".
        // Only the visual order and subsequent steps follow the pins.
        if !picker.model.pinned.isEmpty {
            let selected = state.chosen
            state = Selection(entries.filter(\.selectable).map(\.id),current:selected)
        }
        if source == .dock, let first = entries.first(where:\.selectable) { state.highlight(first.id) }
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
        if reveal,!released,let pending = remainingGroup {
            remainingGroup = nil
            scanGroup(pending.apps,rows:pending.rows)
            return
        }
        guard session != nil, reveal, !released, !picker.shown else { return }
        session?.show()
        picker.present(entries,selection:session?.chosen,options:prefs.value,anchor:anchor,groupName:windowGroup?.name)
        guard picker.shown else { Diagnostics.current?.record(.previewFailed); cancel(); return }
        watchPanel()
        if !dockBusy { picker.peek.scheduleSelection(in:picker) }
        prepareVoiceOverActions()
        if dockBusy {
            appDock.dismissHints()
            dock.keepPicker(at:NSEvent.mouseLocation)
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching:.keyDown) { [weak self] e in
                if e.keyCode == 53 { self?.dock.cancelFile(); self?.cancel() }
            }
        }
    }

    private func watchPanel() {
        permissionCheck?.invalidate()
        let timer = Timer(timeInterval:0.65,repeats:true) { [weak self] _ in
            guard let self,self.picker.shown else { self?.cancel();return }
            let lostAccess:Bool
            if self.windowGroup != nil { lostAccess = !self.groupAccess }
            else {
                guard let app = self.sessionOwner,let bundle = app.bundleIdentifier,!app.isTerminated
                else { self.cancel();return }
                lostAccess = self.applications.map { choice in
                    self.picker.model.applications?.status == .ready && !Access.allowed(choice.app)
                } ?? !Access.allowed(bundle)
            }
            if lostAccess || (self.dockBusy && !self.dockHasAccess) ||
                (self.picker.model.style != .list && !CGPreflightScreenCaptureAccess()) {
                self.configure()
                return
            }
            if !self.entries.isEmpty && (self.windowGroup != nil || self.sessionOwner?.processIdentifier != self.observer.pid ||
                self.entries.contains(where:{ $0.id.pid != self.sessionOwner?.processIdentifier })) {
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
        if !dockBusy { picker.peek.scheduleSelection(in:picker) }
        picker.announce()
    }

    private func navigate(_ key: UInt16) {
        picker.peek.hide()
        guard let state = session, !state.order.isEmpty else { return }
        let index = state.chosen.flatMap { state.order.firstIndex(of:$0) } ?? 0
        let next = Navigation.index(from:index,key:key,count:state.order.count,columns:picker.model.columns)
        session?.highlight(state.order[next])
        picker.model.selected = session?.chosen
        picker.peek.scheduleSelection(in:picker)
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

    func dragPage(_ step:Int) {
        guard dockBusy, picker.shown, picker.model.fileDrag, let state = session, !state.order.isEmpty else { return }
        let index = state.chosen.flatMap { state.order.firstIndex(of:$0) } ?? 0
        let next = min(state.order.count-1,max(0,index + step * picker.model.layout.capacity))
        guard next != index else { return }
        session?.highlight(state.order[next])
        picker.model.selected = session?.chosen
    }

    func revealDragWindow(_ id:WindowID) {
        guard dockBusy, isRunning, picker.shown, picker.model.fileDrag, picker.model.dragTarget == id,
              prefs.value.dragFiles != false, let target = entries.first(where:{ $0.id == id }),
              let bundle = target.app.bundleIdentifier, !target.app.isTerminated,
              prefs.value.allows(.dock,bundle), Access.allowed(bundle), dockHasAccess,
              session?.order.contains(id) == true else { cancel(); return }
        cancel()
        activation.open(target,from:nil,duringDrag:NSPasteboard(name:.drag).changeCount)
    }

    private func ordered(_ rows:[Candidate]) -> [Candidate] {
        let ids = pins.matching(rows)
        picker.model.pinned = Set(ids)
        if ids.isEmpty { return rows }
        let pinned = ids.compactMap { id in rows.first { $0.id == id } }
        let ordered = pinned + rows.filter { !picker.model.pinned.contains($0.id) }
        if let group = windowGroup {
            let members = Dictionary(grouping:ordered) { $0.app.bundleIdentifier ?? "" }
            let grouped = group.order.flatMap { members[$0] ?? [] }
            guard source == .keyboard else { return grouped }
            // Preserve the usual current / previous pair even with pins.
            let head = rows.filter(\.selectable).prefix(rows.first?.selected == true ? 2:1)
            let first = Set(head.map(\.id))
            return Array(head) + grouped.filter { !first.contains($0.id) }
        }
        return ordered
    }

    private func stopActions() {
        for work in actionRequests.values { work.cancel() }
        actionRequests.removeAll()
    }

    private func prepareVoiceOverActions() {
        guard picker.shown, NSWorkspace.shared.isVoiceOverEnabled else { return }
        for entry in entries { prepareActions(entry.id) }
    }

    // Keep AX button discovery off the initial render path. In particular a
    // quick keystroke must never wait for controls on a background document.
    private func prepareActions(_ id:WindowID) {
        guard picker.shown, !picker.model.fileDrag, actionRequests[id] == nil,
              let row = entries.first(where:{ $0.id == id }), row.selectable, !row.isOtherSpace,
              let target = row.handle else { return }
        let token = version
        let thumbnails = picker.thumbnails
        let sourceID = picker.model.style != .list && thumbnails.canPreview(id) ?
            (row.captureID ?? thumbnails.memory.storedWindow(for:row)?.id ?? thumbnails.sources.sourceID(for:id)):nil
        weak var ref:DispatchWorkItem?
        let job = DispatchWorkItem { [weak self] in
            guard let job = ref, !job.isCancelled else { return }
            let controls = WindowActions(target:target,sourceID:sourceID)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == token, self.actionRequests[id] === job else { return }
                self.actionRequests[id] = nil
                guard let i = self.entries.firstIndex(where:{ $0.id == id }),
                      let j = self.picker.model.cards.firstIndex(where:{ $0.id == id }) else { return }
                self.entries[i].actions = controls
                self.picker.model.cards[j].actions = controls
                if sourceID == nil, self.picker.model.hover == id, self.picker.model.style != .list,
                   self.picker.thumbnails.sources.sourceID(for:id) != nil,
                   self.picker.thumbnails.canPreview(id) { self.prepareActions(id) }
            }
        }
        ref = job
        actionRequests[id] = job
        catalog.queue.async(execute:job)
    }

    private func perform(_ action:WindowAction,for id:WindowID) {
        guard isRunning, picker.shown, !picker.model.fileDrag, let source,
              (applications?.windows ?? session)?.order.contains(id) == true,
              let row = entries.first(where:{ $0.id == id }),!row.isOtherSpace,
              let target = row.handle,let bundle = row.app.bundleIdentifier,
              allowsAction(source,bundle),Access.allowed(bundle) else { return }
        if action == .pin {
            guard row.actions.canPin, !target.owner.isTerminated else { return }
            pins.toggle(id,target:target)
            // Reflect the pin immediately but keep this session's positions
            // fixed so the next click cannot hit a different document.
            picker.model.pinned = Set(pins.matching(entries))
            return
        }
        if action == .minimize && row.actions.restoreBySelection {
            choose(id)
            return
        }
        cancel()
        let deadline = DispatchTime.now() + 0.8
        let request = DispatchWorkItem { [weak self] in
            guard DispatchTime.now() < deadline, row.actions.perform(action,on:target) else {
                DispatchQueue.main.async { [weak self] in
                    let message = action == .zoom ? AppNotice("Не удалось изменить размер окна","Could not resize the window") :
                        row.actions.minimized ? AppNotice("Не удалось восстановить окно","Could not restore the window") :
                        AppNotice("Не удалось свернуть окно","Could not minimize the window")
                    self?.notice(message)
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

    private func close(_ id:WindowID) {
        let windows = applications?.windows ?? session
        guard isRunning, picker.shown, !picker.model.fileDrag,let source, windows?.order.contains(id) == true,
              let entry = entries.first(where:{ $0.id == id }), let target = entry.handle,
              let button = entry.closeButton, let bundle = entry.app.bundleIdentifier,
              allowsAction(source,bundle) else { return }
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
        if windowGroup != nil && !groupAccess { cancel();return }
        let id = session?.finish()
        let target = entries.first { $0.id == id }
        let prior = origin
        cancel()
        if let target, target.id != prior?.id { activation.open(target,from:prior) }
    }

    private func checkOpenWindows() {
        guard !entries.isEmpty else { return }
        // A slow validation must still finish when notifications keep arriving.
        if pendingValidation != nil { validateAgain = true;return }
        let snapshot = entries
        let token = version
        let appRevision = applications?.revision
        weak var job:DispatchWorkItem?
        let task = DispatchWorkItem { [weak self] in
            guard let job,!job.isCancelled else { return }
            let closed = snapshot.filter { entry in
                guard !job.isCancelled else { return false }
                if entry.app.isTerminated || entry.handle?.isValid == false { return true }
                guard entry.window == nil, entry.selectable, let menu = entry.menu else { return false }
                let app = Access.element(entry.id.pid)
                return WindowMenu.unique(entry.rawTitle,in:app)?.matches(menu) != true
            }.map(\.id)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.pendingValidation === job else { return }
                self.pendingValidation = nil
                defer {
                    if self.validateAgain {
                        self.validateAgain = false
                        self.checkOpenWindows()
                    }
                }
                guard self.version == token,self.applications?.revision == appRevision,!closed.isEmpty else { return }
                for id in closed {
                    self.session?.remove(id)
                    self.applications?.remove(id)
                    self.picker.peek.invalidate(id)
                    self.pins.remove(id)
                    self.picker.model.pinned.remove(id)
                }
                if self.session?.open == false { self.cancel();return }
                self.entries.removeAll { closed.contains($0.id) }
                if let hover = self.picker.model.hover, closed.contains(hover) { self.picker.model.clearPointer() }
                self.picker.model.cards.removeAll { closed.contains($0.id) }
                self.picker.model.selected = self.applications?.windows?.chosen ?? self.session?.chosen
            }
        }
        job = task
        pendingValidation = task
        catalog.queue.async(execute:task)
    }
}

extension Switcher {
    private func refreshHistory() {
        let empty = history.apps.isEmpty
        history.refresh(active:front,options:prefs.value,enabled:isRunning && keyboard.switchesApps)
        appDock.trackWindows(history.windowCandidates,for:.keyboard)
        guard empty, !history.apps.isEmpty else { return }
        let token = history.seed
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let order = ApplicationHistory.visibleOwners()
            DispatchQueue.main.async { [weak self] in self?.history.seedOrder(order,token:token) }
        }
    }

    private func beginApplications(_ delta:Int) {
        guard isRunning, prefs.value.switchesApps, let front, front.isActive,
              let id = front.bundleIdentifier,
              let selection = history.selection(active:id,delta:delta,count:appDock.switcherWindowCount)
        else { cancel(); return }
        cancel(keepingFilter:true)
        activation.cancel()
        source = .keyboard
        sessionOwner = front
        applications = selection
        let token = version
        let delay = prefs.value.keyboard.delay
        let start = DispatchTime.now()
        // Resolve only the selected app's metadata first. A short tap can
        // cancel the scan without starting any screen reads.
        if delay >= 100 && prefs.value.profile(.keyboard,for:selection.app).style != .list {
            let prepare = max(35,delay-210)
            let pixels = start+prepare/1000
            DispatchQueue.main.asyncAfter(deadline:start+max(8,prepare-27)/1000) { [weak self] in
                guard let self,self.version == token,!self.released,!self.picker.shown,
                      self.sessionOwner?.isActive == true,self.applications?.app == selection.app,
                      self.prefs.value.allows(.keyboard,selection.app),Access.allowed(selection.app) else { return }
                self.showApplications(preparing:true,deliverAfter:pixels)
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
            stopActions()
            picker.model.pinned = []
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

    private func showApplications(preparing:Bool = false,deliverAfter:DispatchTime? = nil) {
        guard let choice = applications, isRunning, !released else { return }
        picker.peek.hide()
        let visible = picker.shown
        guard picker.showApplications(choice,apps:history.apps,options:prefs.value,preparing:preparing) else {
            if !preparing { cancel() }
            return
        }
        picker.model.selected = choice.windows?.chosen
        if !preparing, choice.inWindows, choice.windows?.chosen != nil {
            picker.peek.scheduleSelection(in:picker)
        }
        if !visible && !preparing { watchPanel() }
        if !preparing && !visible { prepareVoiceOverActions() }
        guard choice.windows == nil, pendingScan == nil, let app = history.apps[choice.app] else { return }
        let revision = choice.revision
        // Coalesce rapid Tab presses. A deliberate window selection has priority.
        scan(app,style:picker.model.style,delay:visible && !choice.inWindows ? 0.045:0,deliverAfter:deliverAfter) { me,snapshot,allowed in
            guard me.isRunning,me.applications?.revision == revision,
                  me.history.apps[choice.app] == app,!app.isTerminated else { return }
            me.entries = me.ordered(snapshot.windows.filter(\.selectable))
            guard me.applications?.load(me.entries.map(\.id),revision:revision) == true else { return }
            if me.released {
                if me.keyboard.awaitingWindow { me.confirmApplication() }
                else { me.cancel() }
                return
            }
            me.picker.model.applications?.status = allowed ? .ready:.blocked
            me.picker.resolveApplicationLayout(count:me.entries.count)
            me.picker.populate(me.entries,selection:me.applications?.windows?.chosen)
            if preparing && !me.picker.shown { me.picker.prepareApplicationView() }
            if me.applications?.inWindows == true { me.picker.peek.scheduleSelection(in:me.picker) }
            me.prepareVoiceOverActions()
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
