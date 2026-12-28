import AppKit

// Actions are attached to a specific menu instance. App liveness and the
// selected bundle are checked again after a context menu has been open.
private final class AppDockCommand:NSMenuItem {
    private let run:()->Void
    init(_ title:String,run:@escaping ()->Void) {
        self.run = run
        super.init(title:title,action:nil,keyEquivalent:"")
        target = self
        action = #selector(invoke)
    }
    required init(coder:NSCoder) { fatalError() }
    @objc private func invoke() { run() }
}

extension AppDock {
    private func edit(_ body:(inout AppDockOptions)->Void) {
        guard let engine,enabled else { return }
        var config = engine.prefs.appDock
        body(&config)
        config.normalize()
        engine.prefs.appDock = config
    }

    private func open(_ url:URL?) {
        guard let url,NSWorkspace.shared.open(url) else {
            engine?.notice(AppNotice("Не удалось открыть папку","Could not open this folder"))
            return
        }
    }

    func launch(_ id:String) {
        guard enabled,let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
              Bundle(url:url)?.bundleIdentifier == id else {
            engine?.notice(AppNotice("Приложение недоступно","App unavailable"))
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at:url,configuration:config) { [weak self] _,error in
            guard error != nil else { return }
            DispatchQueue.main.async { [weak self] in
                self?.engine?.notice(AppNotice("Не удалось открыть приложение","Could not open the app"))
            }
        }
    }

    private func openLauncher(_ mode:AppDockLauncher) {
        // Opening the bundle sends a reopen event even to a running Apsio
        // whose launcher is currently ordered out.
        for target in AppDockLaunchers.installed().targets(mode) {
            if openGridItem(target) { return }
        }
        engine?.notice(AppNotice("Не удалось открыть приложения","Could not open apps"))
    }

    func activate(_ item:AppDockItem,on host:AppDockHost,gesture:AppDockGesture = .click) {
        guard enabled,let engine,hosts.contains(where:{ $0 === host }),let anchor = host.anchor(item) else { return }
        if gesture.scrolling {
            guard engine.prefs.appDock.scrollToCycle,!engine.keyboardBusy,!engine.activation.busy,
                  !host.engaged,let id = item.identifier,running[id]?.isTerminated == false,
                  (icons[id]?.count ?? 2) > 1,engine.prefs.value.allowsDockClick(id) else { return }
        }
        host.dismissHint()
        engine.cancel()
        engine.dock.suppress()
        if case .group(let key) = item {
            host.groupPanel.show(key,on:host)
            return
        }
        host.groupPanel.close()
        switch item {
        case .launcher: openLauncher(engine.prefs.appDock.launcher)
        case .app(let id):
            if gesture == .finder {
                if let url = running[id]?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                return
            }
            guard let app = running[id],!app.isTerminated else {
                if gesture == .click,engine.prefs.appDock.pinned.contains(id) { launch(id) }
                return
            }
            if gesture == .hide {
                if app.isHidden { app.unhide();app.activate(options:[]) } else { app.hide() }
                return
            }
            engine.clickAppDock(app,at:anchor,gesture:gesture)
        case .downloads: open(FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first)
        case .trash: open(FileManager.default.urls(for:.trashDirectory,in:.userDomainMask).first)
        default: break
        }
    }

    func pinDropped(_ ids:[String],on item:AppDockItem) -> Bool {
        guard enabled,let engine,!ids.isEmpty else { return false }
        var bar = engine.prefs.appDock
        switch item {
        case .launcher:
            for id in ids { bar.pin(id) }
        case .group(let key):
            guard bar.groups.contains(where:{ $0.id == key }) else { return false }
            for id in ids { bar.add(id,to:key) }
        default: return false
        }
        bar.normalize()
        engine.prefs.appDock = bar
        return true
    }

    func move(_ id:String,point:CGPoint?,finished:Bool,on host:AppDockHost,combine:Bool = false) {
        host.strip.insertion = nil
        host.strip.mergeTarget = nil
        guard enabled,let options = engine?.prefs.appDock,let point,
              options.pinned.contains(id) || running[id]?.isTerminated == false else { return }
        let target = host.layout.item(at:point)
        if case .group(let key) = target {
            guard options.group(for:id)?.id != key else { return }
            if finished { edit { $0.add(id,to:key) } }
            else { host.strip.mergeTarget = target }
            return
        }
        if combine {
            guard case .app(let other) = target,id != other,options.group(for:id) == nil,
                  options.group(for:other) == nil else { return }
            if finished { edit { $0.makeGroup([other,id]) } }
            else { host.strip.mergeTarget = target }
            return
        }
        let pins = options.individualPins
        guard let index = host.layout.insertBefore(id,at:point,pins:pins) else { return }
        if finished {
            edit { $0.moveIndividual(id,to:index) }
            return
        }
        let remaining = pins.filter { $0 != id }
        let before = remaining.dropFirst(index).first
        let box = before.flatMap { host.strip.tiles[.app($0)]?.frame }
        let tail = remaining.prefix(index).reversed().compactMap { host.strip.tiles[.app($0)]?.frame }.first
        let lastGroup = options.groups.reversed().compactMap { host.strip.tiles[.group($0.id)]?.frame }.first
        let previous = tail ?? lastGroup ?? host.strip.tiles[.launcher]!.frame
        if host.layout.vertical {
            let y = box.map { $0.maxY } ?? previous.minY
            host.strip.insertion = CGRect(x:11,y:y-1.5,width:host.window.frame.width-22,height:3)
        } else {
            let x = box.map { $0.minX } ?? previous.maxX
            host.strip.insertion = CGRect(x:x-1.5,y:11,width:3,height:host.window.frame.height-22)
        }
    }

    private func groupActions(for id:String,in list:NSMenu) {
        guard let options = engine?.prefs.appDock else { return }
        let existing = options.group(for:id)
        if let existing,let groupIcon = groupIcons[existing.id] {
            list.addItem(AppDockCommand(tr("Из группы «\(groupIcon.name)» на панель","Move out of “\(groupIcon.name)”")) { [weak self] in
                self?.edit { $0.detach(id) }
            })
        }
        let choices = NSMenu()
        for group in options.groups where group.id != existing?.id {
            guard let icon = groupIcons[group.id] else { continue }
            choices.addItem(AppDockCommand(icon.name) { [weak self] in self?.edit { $0.add(id,to:group.id) } })
        }
        if choices.items.count > 0 {
            list.addItem(withTitle:tr("Добавить в группу","Add to Group"),action:nil,keyEquivalent:"").submenu = choices
        }
        guard existing == nil else { return }
        let pairs = NSMenu()
        for (next,icon) in icons.sorted(by:{ $0.value.name.localizedStandardCompare($1.value.name) == .orderedAscending })
            where next != id && options.group(for:next) == nil {
            let row = AppDockCommand(icon.name) { [weak self] in self?.edit { $0.makeGroup([id,next]) } }
            row.image = icon.image.copy() as? NSImage
            row.image?.size = CGSize(width:18,height:18)
            pairs.addItem(row)
        }
        if !pairs.items.isEmpty {
            list.addItem(withTitle:tr("Объединить с…","Group With…"),action:nil,keyEquivalent:"").submenu = pairs
        }
    }

    func menu(_ item:AppDockItem,on host:AppDockHost,from view:NSView) {
        guard enabled,let engine,let tile = host.strip.tiles[item] else { return }
        engine.cancel()
        host.groupPanel.close()
        let list = NSMenu()
        func add(_ name:String,_ block:@escaping ()->Void) {
            list.addItem(AppDockCommand(name,run:block))
        }
        if let id = item.identifier,let icon = icons[id] {
            let label = list.addItem(withTitle:icon.name,action:nil,keyEquivalent:"")
            label.isEnabled = false
            if let app = running[id],!app.isTerminated {
                if engine.prefs.value.allowsDockClick(id),icon.count != 0,Access.allowed(id) {
                    add(tr("Выбрать окно…","Choose Window…")) { [weak self,weak host] in
                        guard let self,let host else { return }
                        self.activate(item,on:host,gesture:.choose)
                    }
                }
                add(tr("Показать на переднем плане","Bring to Front")) {
                    if !app.isTerminated { app.unhide(); app.activate(options:[]) }
                }
            } else { add(tr("Открыть","Open")) { [weak self] in self?.launch(id) } }
            if engine.prefs.value.allowsDockClick(id) {
                let actions = NSMenu()
                let bar = engine.prefs.appDock
                let choices:[AppDockOptions.Click?] = [nil,.cycle,.minimizeOrPreviews,.focusOrPreviews]
                for choice in choices {
                    let name = choice?.title ?? tr("Как у всех · ","Default · ")+bar.click.title
                    let row = AppDockCommand(name) { [weak self] in self?.edit { $0.setClick(choice,for:id) } }
                    row.state = choice == bar.override(for:id) ? .on:.off
                    actions.addItem(row)
                }
                list.addItem(withTitle:tr("Щелчок по значку","Icon Click"),action:nil,keyEquivalent:"").submenu = actions
            }
            list.addItem(.separator())
            if engine.prefs.appDock.group(for:id) == nil {
                add(icon.pinned ? tr("Открепить","Unpin"):tr("Закрепить на панели","Pin to Dock")) { [weak self] in
                    self?.edit { options in
                        if icon.pinned { options.unpin(id) }
                        else { options.pin(id) }
                    }
                }
            }
            groupActions(for:id,in:list)
            if let url = running[id]?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                add(tr("Показать в Finder","Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            if !engine.prefs.appDock.pinned.contains(id) {
                add(tr("Не показывать на панели","Hide from Dock")) { [weak self] in self?.edit { $0.hide(id) } }
            }
            if let app = running[id],!app.isTerminated {
                list.addItem(.separator())
                add(app.isHidden ? tr("Показать приложение","Show App"):tr("Скрыть приложение","Hide App")) {
                    guard !app.isTerminated else { return }
                    if app.isHidden { app.unhide() } else { app.hide() }
                }
                if id != "com.apple.finder" {
                    add(tr("Завершить","Quit")) { if !app.isTerminated { app.terminate() } }
                }
            }
        } else if case .group(let key) = item,let group = groupIcons[key] {
            add(tr("Изменить группу…","Edit Group…")) { [weak self] in self?.editGroups(key) }
            add(tr("Разгруппировать","Ungroup")) { [weak self] in self?.edit { $0.dissolve(key) } }
            list.addItem(.separator())
            for member in group.members {
                let row = AppDockCommand(member.name) { [weak self] in self?.launch(member.id) }
                row.isEnabled = member.available
                row.image = member.image.copy() as? NSImage
                row.image?.size = CGSize(width:18,height:18)
                list.addItem(row)
            }
        } else if item == .more {
            for extra in host.layout.overflow {
                if case .group(let key) = extra,let group = groupIcons[key] {
                    let choices = NSMenu()
                    for member in group.members {
                        let row = AppDockCommand(member.name) { [weak self] in self?.launch(member.id) }
                        row.isEnabled = member.available
                        choices.addItem(row)
                    }
                    list.addItem(withTitle:group.name,action:nil,keyEquivalent:"").submenu = choices
                    continue
                }
                guard let id = extra.identifier,let icon = icons[id] else { continue }
                let row = AppDockCommand(icon.name) { [weak self] in
                    guard let self else { return }
                    if let app = self.running[id],!app.isTerminated { app.unhide();app.activate(options:[]) }
                    else if self.engine?.prefs.appDock.pinned.contains(id) == true { self.launch(id) }
                }
                row.image = icon.image.copy() as? NSImage
                row.image?.size = CGSize(width:20,height:20)
                list.addItem(row)
            }
        } else if item == .downloads || item == .trash {
            add(tr("Открыть в Finder","Open in Finder")) { [weak self,weak host] in
                guard let self,let host else { return }
                self.activate(item,on:host)
            }
        } else {
            let available = AppDockLaunchers.installed()
            let current = engine.prefs.appDock.launcher
            add(tr("Открыть ","Open ") + available.name(current)) { [weak self] in
                self?.openLauncher(current)
            }
            let choices = NSMenu()
            for mode in AppDockLauncher.allCases {
                let title = mode == .automatic ? mode.title+" · "+available.name(mode):mode.title
                let choice = AppDockCommand(title) { [weak self] in self?.edit { $0.launcher = mode } }
                choice.state = mode == current ? .on:.off
                choices.addItem(choice)
            }
            list.addItem(withTitle:tr("Кнопка с сеткой","Grid Button"),action:nil,keyEquivalent:"").submenu = choices
            add(tr("Приложения и группы…","Apps and Groups…")) { [weak self] in self?.editGroups(nil) }
            list.addItem(.separator())
            add(tr("Показывать только с окнами","Only Show Apps with Windows")) { [weak self] in
                self?.edit { $0.windowsOnly.toggle() }
            }
            list.items.last?.state = engine.prefs.appDock.windowsOnly ? .on:.off
            let visibility = NSMenu()
            for mode in AppDockOptions.Visibility.allCases {
                let choice = AppDockCommand(mode.title) { [weak self] in self?.edit { $0.visibility = mode } }
                choice.state = mode == engine.prefs.appDock.visibility ? .on:.off
                choice.toolTip = mode.explanation
                visibility.addItem(choice)
            }
            list.addItem(withTitle:tr("Видимость","Visibility"),action:nil,keyEquivalent:"").submenu = visibility
        }
        list.addItem(.separator())
        add(tr("Настроить панель…","Dock Settings…")) { [weak self] in
            DispatchQueue.main.async { self?.openSettings() }
        }
        let origin:CGPoint
        switch host.layout.edge {
        case .bottom: origin = CGPoint(x:0,y:view.bounds.maxY+list.size.height+10)
        case .left: origin = CGPoint(x:view.bounds.maxX+12,y:view.bounds.midY)
        case .right: origin = CGPoint(x:-list.size.width-12,y:view.bounds.midY)
        }
        list.popUp(positioning:nil,at:origin,in:tile)
    }
}
