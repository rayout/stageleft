import AppKit

// One nonactivating surface per selected screen. Keep it open across the
// pointer's diagonal path to a picker. Hosts share a single pointer monitor.
final class AppDockHost {
    private(set) var screen:NSScreen
    let window = AppDockWindow()
    private(set) var strip:AppDockStrip
    weak var dock:AppDock?
    private var closeWork:DispatchWorkItem?
    private var revealWork:DispatchWorkItem?
    private var hintWork:DispatchWorkItem?
    private let hint = AppDockWindow()
    fileprivate private(set) var hides = false
    var menuOpen = false
    let groupPanel = AppDockGroupPanel()
    let drag = AppDockDrag()
    var engaged:Bool { strip.pressed || strip.dropping || menuOpen || groupPanel.isShown }
    var layout:AppDockLayout { strip.layoutInfo }

    init(_ screen:NSScreen,dock:AppDock,layout:AppDockLayout,style:Options,icons:[String:AppDockIcon],
         groups:[UUID:AppDockIcon] = [:]) {
        self.screen = screen
        self.dock = dock
        strip = AppDockStrip(layout:layout,style:style,icons:icons,groups:groups)
        // Hiding StageLeft's settings must not also hide the launcher.
        // Only the visibility policy below should order it out.
        window.canHide = false
        hint.canHide = false
        hint.ignoresMouseEvents = true
        hint.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
        install()
    }

    private func install() {
        let style = strip.style
        window.appearance = style.theme == .system ? nil:NSAppearance(named:style.theme == .dark ? .darkAqua:.aqua)
        window.contentView = strip
        window.setFrame(layout.frame,display:true)
        strip.activate = { [weak self] item,gesture in
            guard let self else { return }
            self.dock?.activate(item,on:self,gesture:gesture)
        }
        strip.menuFor = { [weak self] item,view in
            guard let self else { return }
            self.dismissHint()
            self.menuOpen = true
            self.dock?.menu(item,on:self,from:view)
            self.menuOpen = false
            self.dock?.resume()
        }
        strip.hover = { [weak self] item in self?.hover(item) }
        strip.move = { [weak self] item,point,finished,combine in
            guard let self else { return }
            self.dock?.move(item,point:point,finished:finished,on:self,combine:combine)
        }
        strip.released = { [weak self] in self?.dock?.resume() }
        strip.pinDrop = { [weak self] item,ids in self?.dock?.pinDropped(ids,on:item) ?? false }
        strip.dropFiles = { [weak self] files,slot in self?.dock?.insert(files,at:slot) ?? false }
    }

    func update(_ next:AppDockLayout,on screen:NSScreen,style:Options,icons:[String:AppDockIcon],groups:[UUID:AppDockIcon] = [:]) {
        self.screen = screen
        if layout.frame != next.frame || layout.area != next.area || layout.edge != next.edge || layout.separators != next.separators ||
            layout.cells.map(\.item) != next.cells.map(\.item) || layout.favorites != next.favorites || layout.overflow != next.overflow ||
            layout.launcherName != next.launcherName || layout.scrollEnabled != next.scrollEnabled || layout.style != next.style ||
            strip.style != style || strip.language != InterfaceLanguage.current {
            dismissHint()
            closeWork?.cancel()
            closeWork = nil
            revealWork?.cancel()
            revealWork = nil
            strip = AppDockStrip(layout:next,style:style,icons:icons,groups:groups)
            install()
        } else {
            for (id,icon) in icons { strip.tiles[.app(id)]?.update(icon) }
            for (key,icon) in groups { strip.tiles[.group(key)]?.update(icon) }
        }
    }

    func setVisibility(_ mode:AppDockOptions.Visibility,active:AppDockActivity) {
        hides = active.hides(mode,bar:layout.frame,display:screen.frame,
                             primaryTop:NSScreen.screens.first?.frame.maxY ?? 0,fullScreens:dock?.fullScreens ?? [],
                             uncovered:dock?.uncovered.contains(screen.frame) == true)
        if !hides {
            closeWork?.cancel()
            closeWork = nil
            revealWork?.cancel()
            revealWork = nil
            if !window.isVisible || !window.isOnActiveSpace { window.orderFrontRegardless() }
        }
        track(NSEvent.mouseLocation)
    }

    func track(_ point:CGPoint) {
        guard hides else { return }
        let zone = layout.revealZone
        if !window.isVisible {
            if !zone.contains(point) {
                revealWork?.cancel()
                revealWork = nil
            } else if revealWork == nil {
                let show = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.revealWork = nil
                    guard self.hides,zone.contains(NSEvent.mouseLocation),self.dock?.enabled == true else { return }
                    let fade = self.strip.motion && !self.window.ignoresMouseEvents
                    if fade { self.window.alphaValue = 0.38 }
                    self.window.orderFrontRegardless()
                    if fade {
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0.115
                            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                            self.window.animator().alphaValue = 1
                        }
                    }
                }
                revealWork = show
                DispatchQueue.main.asyncAfter(deadline:.now()+layout.style.reveal,execute:show)
            }
            return
        }
        if engaged || layout.keepsOpen(point) ||
            dock?.engine?.usingAppDock(on:screen) == true {
            closeWork?.cancel()
            closeWork = nil
        } else if closeWork == nil {
            let close = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.closeWork = nil
                guard self.hides, !self.engaged,self.dock?.engine?.usingAppDock(on:self.screen) != true,
                      !self.layout.keepsOpen(NSEvent.mouseLocation) else { return }
                self.dismissHint()
                self.strip.resetHover()
                self.window.orderOut(nil)
            }
            closeWork = close
            DispatchQueue.main.asyncAfter(deadline:.now()+layout.style.hide,execute:close)
        }
    }

    func dismissHint() {
        hintWork?.cancel()
        hintWork = nil
        if hint.isVisible { hint.orderOut(nil) }
    }

    private func hover(_ item:AppDockItem?) {
        guard !drag.active else { return }
        dismissHint()
        guard let item,let tile = strip.tiles[item] else { return }
        dock?.engine?.dock.enteredPanel()
        let work = DispatchWorkItem { [weak self,weak tile] in
            guard let self,let tile,self.window.isVisible,self.layout.item(at:NSEvent.mouseLocation) == item,
                  !self.engaged,NSEvent.pressedMouseButtons == 0,self.dock?.engine?.picker.shown == false,
                  let anchor = self.layout.rect(for:item) else { return }
            var title = tile.icon.name
            if let dock = self.dock,
               let index = dock.hosts.first?.layout.numberedItems.firstIndex(of:item),let key = dock.numberKeys.hint(index) {
                title += "   "+key
            }
            self.showHint(title,at:anchor)
        }
        hintWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.34,execute:work)
    }

    func showHint(_ text:String,at anchor:CGRect) {
        let label = NSTextField(labelWithString:text)
        label.font = .systemFont(ofSize:13,weight:.medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = strip.dark ? .white:Brand.color(0x171820)
        label.sizeToFit()
        let size = CGSize(width:min(300,label.frame.width+22),height:30)
        let view = NSView(frame:CGRect(origin:.zero,size:size))
        view.wantsLayer = true
        view.layer?.cornerRadius = 11
        view.layer?.backgroundColor = Brand.color(strip.dark ? 0x191A22:0xFAFAFD).withAlphaComponent(0.97).cgColor
        view.layer?.borderWidth = 0.75
        view.layer?.borderColor = (strip.dark ? NSColor.white:.black).withAlphaComponent(0.16).cgColor
        label.frame = CGRect(x:11,y:(size.height-label.frame.height)/2,width:size.width-22,height:label.frame.height)
        view.addSubview(label)
        var rect = CGRect(x:anchor.midX-size.width/2,y:anchor.midY-size.height/2,width:size.width,height:size.height)
        switch layout.edge {
        case .left: rect.origin.x = layout.frame.maxX+8
        case .right: rect.origin.x = layout.frame.minX-size.width-8
        case .bottom: rect.origin.y = layout.frame.maxY+8
        }
        let area = layout.area
        rect.origin.x = max(area.minX,min(area.maxX-size.width,rect.minX)).rounded()
        rect.origin.y = max(area.minY,min(area.maxY-size.height,rect.minY)).rounded()
        hint.contentView = view
        hint.setFrame(rect,display:true)
        hint.orderFrontRegardless()
    }

    func anchor(_ item:AppDockItem) -> Anchor? {
        guard window.isVisible,let box = layout.rect(for:item) else { return nil }
        var anchor = Anchor(edge:layout.edge,icon:box,display:screen,appDock:true)
        if case .group(let key) = item,let name = dock?.groupIcons[key]?.name { anchor.group = (key,name) }
        return anchor
    }

    func stop() {
        closeWork?.cancel()
        revealWork?.cancel()
        groupPanel.close()
        drag.end(on:self)
        strip.resetHover()
        dismissHint()
        window.orderOut(nil)
    }
}

final class AppDock {
    let windowFit = AppDockWindowFit()
    weak var engine:Switcher?
    var applications:()->[NSRunningApplication] = { NSWorkspace.shared.runningApplications }
    var openSettings:()->Void = {}
    var editGroups:(UUID?)->Void = { _ in }
    var openGridItem:(URL)->Bool = { NSWorkspace.shared.open($0) }
    private var launchers = AppDockLaunchers(apsio:nil,system:nil)
    private var gridApplication:String?
    private(set) var hosts = [AppDockHost]()
    let activityQueue = DispatchQueue(label:"local.stageleft.appdock.activity",qos:.utility)
    private let visibilityQueue = DispatchQueue(label:"local.stageleft.appdock.visibility",qos:.userInitiated)
    private let focusQueue = DispatchQueue(label:"local.stageleft.appdock.focus",qos:.userInitiated)
    private var visibilityRead:DispatchWorkItem?
    private var transitionCheck:DispatchWorkItem?
    fileprivate private(set) var uncovered = [CGRect]()
    fileprivate private(set) var fullScreens = [AppDockFullScreen]()
    private var watches = [pid_t:AppDockWatch]()
    private var keyboardWatches = [pid_t:AppDockWatch]()
    private(set) var running = [String:NSRunningApplication]()
    private var order = [String]()
    private var groupRecency = Recency<String>()
    var inlineAfter = [AppDockItem:String]()
    let undo = AppDockUndo()
    let numberKeys = AppDockHotKeys()
    let attention = AppDockAttention()
    private var installed = [String:URL]()
    private(set) var icons = [String:AppDockIcon]()
    private(set) var groupIcons = [UUID:AppDockIcon]()
    private var pinnedImages = [String:NSImage]()
    private var redraw:DispatchWorkItem?
    private var deferred = false
    private var members = [String:[NSRunningApplication]]()
    var enabled:Bool { engine?.isRunning == true && engine?.prefs.appDock.enabled == true }

    func configure(_ switcher:Switcher) {
        engine = switcher
        guard enabled else { stop();return }
        windowFit.reset()
        attention.changed = { [weak self] in
            guard let self,self.enabled else { return }
            // A picker or a drag freezes the layout, not the attention mark.
            for host in self.hosts { host.strip.showAttention(self.attention.since,launcher:self.gridApplication) }
            self.scheduleLayout()
        }
        if switcher.usingAppDock() { switcher.cancel() }
        for host in hosts { host.groupPanel.close() }
        resolveLauncher()
        resolvePins(switcher.prefs.appDock.pinned)
        refresh()
    }

    // During a slider drag the list of apps and AX observers is unchanged.
    // Restrict work to the part of the Dock that the user actually edited.
    func settingsChanged(from old:AppDockOptions) {
        guard enabled,let engine else { return }
        let current = engine.prefs.appDock
        if !current.reservesSpace || old.edge != current.edge || old.hidden != current.hidden ||
            old.allDisplays != current.allDisplays || old.size != current.size { windowFit.reset() }
        let priorInline = inlineAfter
        if old.recentGroupsFirst != current.recentGroupsFirst {
            groupRecency = Recency()
            recordGroupFocus(current)
        } else if current.recentGroupsFirst,old.groups != current.groups {
            // A deliberate drag establishes a new order only for that group.
            for group in current.groups {
                guard let before = old.groups.first(where:{ $0.id == group.id }),
                      before.apps != group.apps,Set(before.apps) == Set(group.apps) else { continue }
                groupRecency.removeAll { group.apps.contains($0) }
            }
        }
        let pins = Set(current.favoriteOrder)
        inlineAfter = inlineAfter.filter { pins.contains($0.key) && !pins.contains(.app($0.value)) }
        if !current.sameShortcuts(as:old) { undo.dismiss() }
        if engine.usingAppDock() { engine.cancel() }
        for host in hosts where !host.groupPanel.reordering { host.groupPanel.close() }
        if old.launcher != current.launcher { resolveLauncher() }
        if Set(old.pinned) != Set(current.pinned) { resolvePins(current.pinned) }
        if old.hidden != current.hidden { refresh() }
        else {
            if old.visibility != current.visibility || old.allDisplays != current.allDisplays {
                focusChanged(NSWorkspace.shared.frontmostApplication)
            }
            layout()
        }
        let unpinned = old.pinned.count > current.pinned.count || old.folders.count > current.folders.count
        if unpinned,old.hidden == current.hidden,let host = hosts.first(where:{ $0.layout.keepsOpen(NSEvent.mouseLocation) }) ?? hosts.first {
            undo.offer(on:host) { [weak self] in
                guard let self,self.enabled,let prefs = self.engine?.prefs,prefs.appDock.sameShortcuts(as:current) else { return }
                var options = prefs.appDock
                options.pinned = old.pinned
                options.groups = old.groups
                options.folders = old.folders
                options.savedOrder = old.savedOrder
                self.inlineAfter = priorInline
                prefs.appDock = options
            }
        }
    }

    private func resolvePins(_ pins:[String]) {
        installed = Dictionary(uniqueKeysWithValues:pins.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier:id).map { (id,$0) }
        })
        pinnedImages = pinnedImages.filter { installed[$0.key] != nil }
    }

    private func resolveLauncher() {
        guard let mode = engine?.prefs.appDock.launcher else { return }
        launchers = AppDockLaunchers.installed()
        let target = launchers.targets(mode).first
        gridApplication = target.flatMap { $0.pathExtension == "app" ? Bundle(url:$0)?.bundleIdentifier:nil }
    }

    func stop() {
        windowFit.reset()
        undo.dismiss()
        numberKeys.stop()
        attention.stop()
        inlineAfter.removeAll()
        visibilityRead?.cancel()
        visibilityRead = nil
        transitionCheck?.cancel()
        transitionCheck = nil
        fullScreens.removeAll()
        uncovered.removeAll()
        redraw?.cancel()
        redraw = nil
        deferred = false
        for host in hosts { host.stop() }
        hosts.removeAll()
        trackWindows([],for:.dock)
        running.removeAll()
        order.removeAll()
        groupRecency = Recency()
        members.removeAll()
        icons.removeAll()
        groupIcons.removeAll()
        pinnedImages.removeAll()
        installed.removeAll()
    }

    private func recordGroupFocus(_ options:AppDockOptions) {
        guard options.recentGroupsFirst,let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              running[id] != nil,options.group(for:id) != nil else { return }
        groupRecency.focus(id)
    }

    func groupOrder(_ group:AppDockGroup,first:String? = nil) -> [String] {
        group.ordered(by:engine?.prefs.appDock.recentGroupsFirst == true ? groupRecency:nil,first:first)
    }

    func moveMember(_ id:String,in group:AppDockGroup,to index:Int) {
        guard let prefs = engine?.prefs else { return }
        let visible = groupOrder(group)
        guard visible.indices.contains(index),visible[index] != id,visible.contains(id) else { return }
        // A drag back to the saved order may leave preferences unchanged.
        // In that case there is no settings notification to clear recency.
        groupRecency.removeAll { group.apps.contains($0) }
        prefs.appDock.moveMember(id,of:group.id,to:index,displayed:visible)
        layout()
    }

    func refresh() {
        guard enabled,let engine else { return }
        let config = engine.prefs.appDock
        let apps = applications().filter { app in
            guard app.activationPolicy == .regular,!app.isTerminated,app.processIdentifier != getpid(),
                  let id = app.bundleIdentifier,!config.hidden.contains(id),id != "com.apple.dock" else { return false }
            return true
        }
        members = Dictionary(grouping:apps,by:{ $0.bundleIdentifier ?? "" })
        members.removeValue(forKey:"")
        let old = running
        running = members.compactMapValues { group in
            group.first(where:\.isActive) ?? group.first
        }
        recordGroupFocus(config)
        let ids = Set(running.keys)
        inlineAfter = inlineAfter.filter { ids.contains($0.value) }
        order.removeAll { !ids.contains($0) }
        let existing = Set(order)
        order += AppDockOptions.identifiers(apps.compactMap(\.bundleIdentifier)).filter { !existing.contains($0) }
        let allowed = apps.filter { $0.bundleIdentifier.map(engine.prefs.value.allowsDockClick) == true }
        attention.track(allowed)
        trackWindows(allowed,for:.dock)
        if let app = engine.currentAppDockOwner,let id = app.bundleIdentifier,
           running[id] != app || old[id] != app { engine.cancel() }
        focusChanged(NSWorkspace.shared.frontmostApplication)
        layout()
    }

    // Both features use the same event-driven count, even when the Dock
    // hides an icon or is disabled. Their exclusions remain independent.
    func trackWindows(_ apps:[NSRunningApplication],for source:Invocation) {
        let current = source == .dock ? watches:keyboardWatches
        let other = source == .dock ? keyboardWatches:watches
        var next = [pid_t:AppDockWatch]()
        for app in apps {
            let pid = app.processIdentifier
            guard let id = app.bundleIdentifier,!app.isTerminated else { continue }
            if source == .keyboard,let watch = other[pid],watch.owner == app {
                next[pid] = watch
                continue
            }
            guard Access.allowed(id) else { continue }
            if let watch = current[pid] ?? other[pid],watch.owner == app {
                next[pid] = watch
                if app.isActive { watch.refresh() }
            } else {
                let watch = AppDockWatch(app,queue:activityQueue)
                watch.changed = { [weak self,weak watch] in
                    guard let self,let watch,self.watches[pid] === watch else { return }
                    // A picker freezes the layout, not the indicator. Update
                    // in place without moving the icon under the pointer.
                    if self.members[id]?.count == 1,var icon = self.icons[id],icon.count != watch.activity.count {
                        icon.count = watch.activity.count
                        self.icons[id] = icon
                        for host in self.hosts { host.strip.tiles[.app(id)]?.update(icon) }
                    }
                    self.scheduleLayout()
                }
                next[pid] = watch
                watch.start()
            }
        }
        for (pid,watch) in current where next[pid] !== watch && other[pid] !== watch { watch.stop() }
        if source == .dock { watches = next }
        else { keyboardWatches = next }
    }

    func switcherWindowCount(_ app:NSRunningApplication) -> Int? {
        guard let watch = keyboardWatches[app.processIdentifier],watch.owner == app else { return nil }
        return watch.activity.count
    }

    func settleCount(_ app:NSRunningApplication) {
        let pid = app.processIdentifier
        guard let watch = watches[pid] ?? keyboardWatches[pid],watch.owner == app else { return }
        watch.settle()
    }

    func confirmCount(_ count:Int,for app:NSRunningApplication) {
        guard enabled,let id = app.bundleIdentifier,members[id]?.count == 1,
              let watch = watches[app.processIdentifier],watch.owner == app else { return }
        if count == 0 { watch.settle() }
        else { watch.confirm(count) }
    }

    // The active desktop and monitor geometry can change without changing
    // the set of running applications, their permissions or our AX observers.
    func spaceChanged(_ app:NSRunningApplication?) {
        windowFit.cancel()
        guard enabled else { return }
        focusChanged(app)
        if let app { watches[app.processIdentifier]?.refresh() }
    }

    func screensChanged() {
        windowFit.reset()
        guard enabled else { return }
        focusChanged(NSWorkspace.shared.frontmostApplication)
        layout()
    }

    func titleClick(_ event:NSEvent) {
        guard enabled,engine?.prefs.appDock.reservesSpace == true,event.type == .leftMouseDown,
              let cg = event.cgEvent,let app = NSWorkspace.shared.frontmostApplication else { windowFit.cancel();return }
        let point = cg.location
        // A global NSEvent can carry the monitor's PID. Bind both clicks to
        // the foreground owner and recheck its exact AX window before writing.
        if event.clickCount == 2 { windowFit.finish(point,owner:app);return }
        windowFit.cancel()
        guard event.clickCount == 1,let watch = watches[app.processIdentifier],watch.owner == app,
              !watch.activity.fullScreen,let frame = watch.activity.focused,
              AppDockFitArea.titleContains(point,in:frame),
              let host = hosts.first(where:{ !$0.hides && $0.window.isVisible && Displays.flip($0.screen.frame).contains(point) })
        else { return }
        let area = AppDockFitArea(display:Displays.flip(host.screen.frame),visible:Displays.flip(host.screen.visibleFrame),
                                  dock:Displays.flip(host.layout.frame),edge:host.layout.edge)
        windowFit.begin(watch.owner,point:point,area:area)
    }

    // Keep WindowServer reads off the AX queue. A slow reply from the last
    // Space must never block an ordinary desktop from getting its Dock back.
    func focusChanged(_ app:NSRunningApplication?,windowChanged:Bool = false,allowTransition:Bool = true) {
        transitionCheck?.cancel()
        transitionCheck = nil
        visibilityRead?.cancel()
        visibilityRead = nil
        guard enabled,let config = engine?.prefs.appDock,config.visibility != .edge else {
            fullScreens.removeAll()
            uncovered.removeAll()
            return
        }
        let screens = NSScreen.screens
        let mode = config.visibility
        let displays:[AppDockFullScreen.Display] = mode == .smart && screens.count < 2 ? [] :
            screens.prefix(config.allDisplays ? Int.max:1).map { ($0.frame,Displays.flip($0.visibleFrame)) }
        fullScreens.removeAll { item in
            watches[item.pid] == nil || !displays.contains(where:{ $0.frame == item.display })
        }
        let pid = app?.processIdentifier
        let watch = pid.flatMap { watches[$0] }
        let owners = displays.isEmpty ? [:]:watches.mapValues(\.owner)
        let previous = fullScreens
        let switching = engine?.activation.crossingSpace(to:app) == true
        // On the first full-screen transition AX can hide the panel before
        // WindowServer has published the full-screen surface's ID.
        let departing = mode == .always && allowTransition ? hosts.filter(\.hides).map { $0.screen.frame }:[]
        let checkReturn = !departing.isEmpty
        let entering = (switching || windowChanged) && !checkReturn
        let queue = focusQueue
        weak var request:DispatchWorkItem?
        let work = DispatchWorkItem { [weak self,weak watch] in
            guard let request,!request.isCancelled else { return }
            let scan = AppDockFullScreen.scan(displays,front:checkReturn ? pid:nil)
            let surfaces = scan?.surfaces
            guard !request.isCancelled else { return }
            // The outgoing desktop has no full-screen surface when entering
            // full screen. Read the actual destination for a pending switch.
            let clear = entering ? []:AppDockFullScreen.uncovered(displays,surfaces:surfaces,mode:mode)
            if !clear.isEmpty {
                // Even if the other monitor needs AX confirmation, this
                // monitor is ready now. Do not wait for the other app.
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.visibilityRead === request else { return }
                    self.uncovered = clear
                    self.fullScreens.removeAll { clear.contains($0.display) }
                    if clear.count == displays.count { self.visibilityRead = nil }
                    for host in self.hosts where clear.contains(host.screen.frame) {
                        host.setVisibility(mode,active:AppDockActivity())
                    }
                }
                if clear.count == displays.count { return }
            }
            queue.async(execute:DispatchWorkItem { [weak self,weak watch] in
                guard !request.isCancelled else { return }
                let needsFocus = mode == .smart || entering || checkReturn || surfaces == nil ||
                                 surfaces?.contains { $0.window.pid == pid } == true
                let focus = needsFocus ? watch.flatMap { AppDockActivity.inspect($0.owner,checkDesktop:checkReturn) }:nil
                guard !request.isCancelled else { return }
                let measurement = focus?.activity
                let returning = focus?.desktop == true ? measurement?.focused.flatMap {
                    scan?.returningDisplay(to:$0,departing:departing,switching:switching)
                }:nil
                let remaining = surfaces?.filter { $0.window.display != returning }
                let full = AppDockFullScreen.read(remaining,owners:owners,front:pid,focus:measurement,
                                                  previous:previous,cancelled:{ request.isCancelled })
                DispatchQueue.main.async { [weak self,weak watch] in
                    guard let self,self.visibilityRead === request else { return }
                    self.visibilityRead = nil
                    self.uncovered = clear
                    self.fullScreens = full + previous.filter { $0.display == returning }
                    if let measurement,let watch,watch.owner.isActive {
                        watch.updateFocus(measurement)
                        if let returning {
                            self.uncovered.append(returning)
                            self.verifyTransition()
                        }
                    }
                    let active = NSWorkspace.shared.frontmostApplication.flatMap { self.watches[$0.processIdentifier]?.activity }
                    for host in self.hosts where !clear.contains(host.screen.frame) {
                        host.setVisibility(mode,active:active ?? AppDockActivity())
                    }
                }
            })
        }
        request = work
        visibilityRead = work
        visibilityQueue.async(execute:work)
    }

    // A cancelled gesture may not post activeSpaceDidChange. Reconcile once
    // after the animation, unless a newer event has already taken over.
    private func verifyTransition() {
        let work = DispatchWorkItem { [weak self] in
            self?.focusChanged(NSWorkspace.shared.frontmostApplication,allowTransition:false)
        }
        transitionCheck = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.55,execute:work)
    }

    private func scheduleLayout() {
        guard redraw == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.redraw = nil
            self?.layout()
        }
        redraw = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.045,execute:work)
    }

    func resume() {
        if deferred { scheduleLayout() }
        track(NSEvent.mouseLocation)
    }

    func reorder(_ id:String,before next:String?) {
        guard running[id]?.isTerminated == false else { return }
        order.removeAll { $0 == id }
        order.insert(id,at:next.flatMap { order.firstIndex(of:$0) } ?? order.count)
        layout()
    }

    func rearrange() { layout() }

    private func layout() {
        guard enabled,let engine else { return }
        guard !hosts.contains(where:\.engaged),!engine.usingAppDock() else { deferred = true;return }
        deferred = false
        let config = engine.prefs.appDock
        var counts = [String:Int]()
        for (id,group) in members {
            let values = group.compactMap { watches[$0.processIdentifier]?.activity.count }
            if values.count == group.count { counts[id] = values.reduce(0,+) }
        }
        // A system Dock import may contain the launcher as a normal pin.
        // Keep the pin in preferences, but render its button only once.
        let ids = config.items(running:order,installed:Set(installed.keys),counts:counts,
                               attention:Set(attention.since.keys)).filter { $0 != gridApplication }
        var next = [String:AppDockIcon]()
        let activeApp = NSWorkspace.shared.frontmostApplication
        let active = activeApp.flatMap { watches[$0.processIdentifier]?.activity } ?? AppDockActivity()
        let favorites = Set(config.individualPins)
        for id in ids {
            let app = running[id]
            let url = app?.bundleURL ?? installed[id]
            let icon = icons[id]?.image ?? app?.icon ?? url.map { NSWorkspace.shared.icon(forFile:$0.path) } ?? Brand.icon
            let name = app?.localizedName ?? url?.deletingPathExtension().lastPathComponent ?? id
            next[id] = AppDockIcon(name:name,image:icon,running:app != nil,
                active:app?.isActive == true,hidden:app?.isHidden == true,count:counts[id],
                pinned:favorites.contains(id))
        }
        icons = next
        var groups = [UUID:AppDockIcon]()
        for group in config.groups {
            let appItems = groupOrder(group).map { id -> AppDockMember in
                let app = running[id]
                let url = app?.bundleURL ?? installed[id]
                let name = next[id]?.name ?? app?.localizedName ?? url?.deletingPathExtension().lastPathComponent ?? id
                let icon = next[id]?.image ?? pinnedImages[id] ?? app?.icon ?? url.map { NSWorkspace.shared.icon(forFile:$0.path) }
                if let icon { pinnedImages[id] = icon }
                return AppDockMember(id:id,name:name,image:icon ?? NSImage(named:NSImage.applicationIconName) ?? Brand.icon,
                                     available:url != nil,running:app != nil,active:app?.isActive == true)
            }
            let names = Dictionary(uniqueKeysWithValues:appItems.map { ($0.id,$0.name) })
            var tile = AppDockIcon(name:group.title(names:names),image:Brand.icon,pinned:true,members:appItems)
            if !config.showGroupedAppsSeparately {
                let live = appItems.filter(\.running)
                tile.active = live.contains(where:\.active)
                tile.running = !live.isEmpty
                let totals = live.compactMap { counts[$0.id] }
                if totals.count == live.count { tile.count = totals.reduce(0,+) }
            }
            groups[group.id] = tile
        }
        groupIcons = groups
        let screens = NSScreen.screens.prefix(config.allDisplays ? Int.max:1)
        guard !screens.isEmpty else { return }
        // A new NSScreen instance can describe the same physical display.
        // Keep its existing panel ordered throughout the Space transition.
        if hosts.count != screens.count || !zip(hosts,screens).allSatisfy({ host,screen in
            if host.screen == screen { return true }
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let id = host.screen.deviceDescription[key] as? NSNumber else { return false }
            return id == screen.deviceDescription[key] as? NSNumber
        }) {
            for host in hosts { host.stop() }
            hosts.removeAll()
        }
        for (index,screen) in screens.enumerated() {
            let geometry = AppDockLayout(config,ids:ids,active:activeApp?.bundleIdentifier,
                                         area:screen.visibleFrame,launcherName:launchers.name(config.launcher),inlineAfter:inlineAfter)
            let style = engine.prefs.value
            if index >= hosts.count {
                hosts.append(AppDockHost(screen,dock:self,layout:geometry,style:style,icons:icons,groups:groups))
            } else { hosts[index].update(geometry,on:screen,style:style,icons:icons,groups:groups) }
            hosts[index].strip.showAttention(attention.since,launcher:gridApplication)
            // A layout triggered by the new app can precede its visibility
            // read. Never flash a hidden panel using that app's stale focus.
            if visibilityRead == nil || hosts[index].window.isVisible {
                hosts[index].setVisibility(config.visibility,active:active)
            }
        }
        // Wait for a usable replacement. Smart hiding, an open group and
        // the example in Settings must never toggle the system Dock.
        refreshNumberKeys()
        engine.systemDock?.setHidden(config.hideSystemDock)
    }

    func track(_ point:CGPoint) {
        for host in hosts { host.track(point) }
    }

    func dismissHints() {
        for host in hosts { host.dismissHint() }
    }

    func cancelGestures() {
        for host in hosts where host.strip.pressed || host.strip.dropping || host.drag.active {
            for tile in host.strip.tiles.values { tile.cancelPress() }
            host.strip.pressed = false
            host.drag.end(on:host)
        }
        resume()
    }

    func contains(_ point:CGPoint) -> Bool {
        hosts.contains { $0.window.isVisible && $0.layout.frame.contains(point) }
    }

    // macOS may leave the app active after its last window closes. Consult
    // only cached counts here. An event tap must never wait for an AX query.
    func hasOtherGroupWindow(for id:String) -> Bool {
        guard enabled,let prefs = engine?.prefs,prefs.appDock.keyboardGroupWindows,
              let group = prefs.appDock.group(for:id) else { return false }
        return group.apps.contains { peer in
            guard peer != id,prefs.value.allows(.keyboard,peer),let apps = members[peer] else { return false }
            return apps.contains { (watches[$0.processIdentifier]?.activity.count ?? 0) > 0 }
        }
    }

    func groupApps(_ key:UUID,for source:Invocation = .dock,startingWith front:NSRunningApplication? = nil) -> [NSRunningApplication] {
        guard enabled,let prefs = engine?.prefs,
              source == .keyboard ? prefs.appDock.keyboardGroupWindows:prefs.appDock.groupPreviews,
              let group = prefs.appDock.groups.first(where:{ $0.id == key }) else { return [] }
        return groupOrder(group,first:front?.bundleIdentifier).compactMap { id in
            let candidate = id == front?.bundleIdentifier ? front:running[id]
            guard prefs.value.allows(source,id),let app = candidate,!app.isTerminated else { return nil }
            return app
        }
    }

    func hit(_ point:CGPoint) -> (DockHoverTarget,Anchor)? {
        for host in hosts where host.window.isVisible && !host.engaged {
            guard let item = host.layout.item(at:point),let anchor = host.anchor(item) else { continue }
            if let id = item.identifier,let owner = running[id],!owner.isTerminated { return (.app(owner),anchor) }
            if let group = anchor.group,engine?.prefs.appDock.groupPreviews == true { return (.group(group.id),anchor) }
        }
        return nil
    }
}
