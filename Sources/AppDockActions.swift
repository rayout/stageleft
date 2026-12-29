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
        if case .folder(let key) = item,let folder = engine.prefs.appDock.folders.first(where:{ $0.id == key }) {
            if gesture == .finder {
                host.groupPanel.close()
                open(folder.url)
            } else { host.groupPanel.show(folder,on:host) }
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

    func insert(_ files:[URL],at slot:AppDockSlot) -> Bool {
        guard enabled,let engine,!files.isEmpty else { return false }
        var config = engine.prefs.appDock
        var items = [AppDockItem]()
        for url in files {
            if let id = AppDockTile.droppedApplications([url]).first {
                config.detach(id)
                config.pin(id)
                items.append(.app(id))
            } else {
                guard AppDockTile.isFolder(url),let folder = config.pinFolder(url) else { return false }
                items.append(folder)
            }
        }
        // Never reinterpret a document as a shortcut or perform a partial drop.
        guard Set(items).count == items.count else { return false }
        config.place(items,before:slot.before)
        config.normalize()
        for item in items { inlineAfter[item] = slot.inFavorites ? nil:slot.afterRunning }
        if config != engine.prefs.appDock { engine.prefs.appDock = config }
        else { rearrange() }
        return true
    }

    func move(_ item:AppDockItem,point:CGPoint?,finished:Bool,on host:AppDockHost,combine:Bool = false) {
        if finished { host.drag.end(on:host) }
        guard enabled,let options = engine?.prefs.appDock,let point,item.movable,
              hosts.contains(where:{ $0 === host }),host.strip.tiles[item] != nil else { return }
        let target = host.layout.item(at:point)
        func preview(_ text:String?,_ position:AppDockSlot? = nil,merge:AppDockItem? = nil) {
            host.strip.suggest(slot:position,moving:item,merge:merge)
            host.drag.show(item,on:host,at:point,title:text)
        }
        guard let slot = host.layout.slot(at:point,removing:item) else {
            if !finished { preview(tr("Отмена","Cancel")) }
            return
        }
        if let id = item.identifier {
            guard options.pinned.contains(id) || running[id]?.isTerminated == false else { return }
            if case .group(let key) = target,let box = host.layout.rect(for:.group(key)),
               box.insetBy(dx:box.width*0.2,dy:box.height*0.2).contains(point),options.group(for:id)?.id != key {
                if finished { edit { $0.add(id,to:key) } }
                else { preview(tr("В группу","Add to group"),merge:target) }
                return
            }
            if combine {
                guard case .app(let other) = target,id != other,options.group(for:id) == nil,
                      options.group(for:other) == nil else {
                    if !finished { preview(tr("Отмена","Cancel")) }
                    return
                }
                if finished { edit { $0.makeGroup([other,id]) } }
                else { preview(tr("Создать группу","Create group"),merge:target) }
                return
            }
            let pinned = host.layout.favorites.contains(item)
            // A running grouped app has a separate launch tile. Reordering
            // that tile in the running area must not dissolve its group.
            let inline = inlineAfter[item] != nil
            let enteringLive = !slot.inFavorites && (!inline || !pinned)
            if enteringLive {
                if finished {
                    if pinned { edit { $0.unpin(id) } }
                    reorder(id,before:slot.nextRunning)
                } else {
                    preview(pinned ? tr("Открепить","Unpin"):tr("Переместить","Move"),slot)
                }
                return
            }
        }
        if !finished {
            let text = host.layout.favorites.contains(item) ? tr("Переместить","Move"):tr("Закрепить","Pin to Dock")
            preview(text,slot)
            return
        }
        var config = options
        if let id = item.identifier {
            config.detach(id)
            config.pin(id)
        }
        let prior = inlineAfter[item]
        inlineAfter[item] = slot.inFavorites ? nil:slot.afterRunning
        config.place([item],before:slot.before)
        if config != options { engine?.prefs.appDock = config }
        else if prior != inlineAfter[item] { rearrange() }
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
                if attention.since[member.id] != nil { row.title += "  ❗" }
                row.isEnabled = member.available
                row.image = member.image.copy() as? NSImage
                row.image?.size = CGSize(width:18,height:18)
                list.addItem(row)
            }
        } else if case .folder(let key) = item,let folder = engine.prefs.appDock.folders.first(where:{ $0.id == key }) {
            add(tr("Открыть в Finder","Open in Finder")) { [weak self] in self?.open(folder.url) }
            add(tr("Открепить","Unpin")) { [weak self] in self?.edit { $0.removeFolder(key) } }
        } else if item == .more {
            for extra in host.layout.overflow {
                if case .folder(let key) = extra,let folder = engine.prefs.appDock.folders.first(where:{ $0.id == key }) {
                    add(folder.name) { [weak self] in self?.open(folder.url) }
                    continue
                }
                if case .group(let key) = extra,let group = groupIcons[key] {
                    let choices = NSMenu()
                    for member in group.members {
                        let row = AppDockCommand(member.name) { [weak self] in self?.launch(member.id) }
                        if attention.since[member.id] != nil { row.title += "  ❗" }
                        row.isEnabled = member.available
                        choices.addItem(row)
                    }
                    let marked = group.members.contains { attention.since[$0.id] != nil }
                    list.addItem(withTitle:group.name+(marked ? "  ❗":""),action:nil,keyEquivalent:"").submenu = choices
                    continue
                }
                guard let id = extra.identifier,let icon = icons[id] else { continue }
                let row = AppDockCommand(icon.name) { [weak self] in
                    guard let self else { return }
                    if let app = self.running[id],!app.isTerminated { app.unhide();app.activate(options:[]) }
                    else if self.engine?.prefs.appDock.pinned.contains(id) == true { self.launch(id) }
                }
                row.image = icon.image.copy() as? NSImage
                if attention.since[id] != nil { row.title += "  ❗" }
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
