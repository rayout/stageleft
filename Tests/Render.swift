import AppKit
import SwiftUI

// Renders isolated sample data. No target apps, event tap, ScreenCaptureKit or saved user windows.
@main
struct Render {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        guard args.count > 1 else { print("Pass an output folder");exit(2) }
        let folder = URL(fileURLWithPath:args[1],isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite = "local.stageleft.render.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        let version = try JSONDecoder().decode(ReleaseNotes.self,from:Data(contentsOf:URL(fileURLWithPath:"App/WhatsNew.json"))).version
        let settings = SettingsModel(prefs,updates:UpdateChecker(defaults:defaults,installed:version))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:870,height:736),
            styleMask:[.borderless],backing:.buffered,defer:false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.setFrameOrigin(CGPoint(x:-8600,y:-8000))
        var number = 0

        if args.contains("--dock-changes") {
            // Attention must not change hit targets or wake a hidden panel.
            var sample = AppDockOptions()
            sample.showFolders = false
            sample.indicator = .number
            sample.pinned = ["test.A","test.B","test.C"]
            sample.makeGroup(["test.A","test.B"])
            let group = AppDockItem.group(sample.groups[0].id)
            let icon = AppDockIcon(name:"Test",image:Brand.icon,running:true,count:3)
            let ids = ["test.C","test.D","test.E"]
            for edge:Edge in [.left,.bottom,.right] {
                sample.edge = edge
                let area = CGRect(x:0,y:0,width:500,height:500)
                let layout = AppDockLayout(sample,ids:ids,active:nil,area:area)
                let strip = AppDockStrip(layout:layout,style:Options(),icons:["test.C":icon],sample:true)
                let frames = strip.tiles.mapValues(\.frame)
                let button = strip.tiles[.app("test.C")]!
                let label = button.accessibilityLabel()
                strip.showAttention(["test.A":2,"test.B":4,"test.C":5,"test.Grid":3],launcher:"test.Grid")
                precondition(strip.tiles[group]?.attentionSince == 4 && strip.tiles[.launcher]?.attentionSince == 3)
                precondition(button.attentionSince == 5 && button.accessibilityLabel() != label)
                precondition(strip.tiles[.app("test.D")]?.attentionSince == nil)
                strip.showAttention(["test.A":2])
                precondition(strip.tiles[group]?.attentionSince == 2 && button.attentionSince == nil)
                strip.showAttention([:])
                precondition(button.accessibilityLabel() == label && strip.tiles.values.allSatisfy { $0.attentionSince == nil })
                precondition(strip.tiles.mapValues(\.frame) == frames)
                let live = AppDockLayout(sample,ids:ids+["test.A"],active:nil,area:area)
                let running = AppDockStrip(layout:live,style:Options(),icons:["test.A":icon],sample:true)
                running.showAttention(["test.A":1])
                precondition(running.tiles[.app("test.A")]?.attentionSince == 1 && running.tiles[group]?.attentionSince == nil)
                var compact = sample
                compact.showGroupedAppsSeparately = false
                let separate = compact.items(running:ids+["test.A","test.B"],installed:[],counts:[:],attention:["test.A"])
                let compactLayout = AppDockLayout(compact,ids:separate,active:"test.A",area:area)
                let combined = AppDockStrip(layout:compactLayout,style:Options(),icons:[:],sample:true)
                combined.showAttention(["test.A":1,"test.B":2])
                precondition(combined.tiles[.app("test.A")] == nil && combined.tiles[group]?.attentionSince == 2)
                let small = AppDockLayout(sample,ids:ids,active:nil,area:CGRect(x:0,y:0,width:150,height:150))
                let overflow = AppDockStrip(layout:small,style:Options(),icons:[:],sample:true)
                overflow.showAttention(["test.B":4])
                precondition(overflow.tiles[.more]?.attentionSince == 4)
                overflow.showAttention(["test.D":6])
                precondition(overflow.tiles[.more]?.attentionSince == 6)
                overflow.showAttention([:])
                precondition(overflow.tiles[.more]?.attentionSince == nil)
            }
            prefs.value.onboarded = true
            prefs.value.keyboard.enabled = false
            prefs.value.dock.enabled = false
            let engine = settings.engine
            let bar = engine.appDock
            var scans = 0
            var system = SystemDockSettings()
            var writes = 0
            engine.systemDock = SystemDock(defaults:defaults,read:{ system },apply:{ _,next in
                system = next
                writes += 1
                return true
            })
            bar.applications = { scans += 1;return [] }
            prefs.appDock.enabled = true
            prefs.appDock.visibility = .edge
            prefs.appDock.showFolders = false
            bar.configure(engine)
            defer { bar.stop() }
            guard let host = bar.hosts.first else { exit(4) }
            host.window.ignoresMouseEvents = true
            host.window.alphaValue = 0
            let sizes = Array(stride(from:32,through:72,by:2))+[52]
            for baseline in [true,false] {
                scans = 0
                let start = ProcessInfo.processInfo.systemUptime
                for size in sizes {
                    let old = prefs.appDock
                    prefs.appDock.size = size
                    if baseline { bar.configure(engine) } else { bar.settingsChanged(from:old) }
                    guard host.layout.iconSize == CGFloat(size) else { exit(6) }
                }
                print("Size changes",sizes.count,baseline ? "configure":"settingsChanged","app scans",scans,
                      "ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
                precondition(scans == (baseline ? sizes.count:0))
            }
            let old = prefs.appDock
            prefs.appDock.hide("test.app")
            bar.settingsChanged(from:old)
            precondition(scans == 1)
            precondition(engine.replacesSystemDock && system.noBouncing == true && writes == 1)
            // Switching modes must never reapply the system Dock override.
            for mode in AppDockOptions.Visibility.allCases {
                let old = prefs.appDock
                prefs.appDock.visibility = mode
                bar.settingsChanged(from:old)
                if mode == .always {
                    let covering = AppDockActivity(count:1,focused:Displays.flip(host.layout.frame))
                    host.setVisibility(mode,active:covering)
                    precondition(host.window.isVisible)
                    // The launcher must outlive a hidden settings window.
                    app.hide(nil)
                    let visible = host.window.isVisible
                    app.unhideWithoutActivation()
                    guard visible else { print("Hiding the app also hid the launcher");exit(9) }
                }
                let visible = host.window.isVisible
                host.strip.showAttention(["test.Grid":ProcessInfo.processInfo.systemUptime],launcher:"test.Grid")
                precondition(host.window.isVisible == visible)
                host.strip.showAttention([:])
                precondition(engine.replacesSystemDock && writes == 1)
            }
            let before = prefs.appDock
            prefs.appDock.hideSystemDock = false
            bar.settingsChanged(from:before)
            precondition(!engine.replacesSystemDock && system == SystemDockSettings())
            prefs.appDock.hideSystemDock = true
            engine.configure()
            precondition(engine.replacesSystemDock)
            engine.paused = true
            engine.configure()
            precondition(!engine.replacesSystemDock && bar.hosts.isEmpty && system == SystemDockSettings())
            engine.paused = false
            engine.configure()
            precondition(engine.replacesSystemDock)
            prefs.appDock.enabled = false
            engine.configure()
            precondition(!engine.replacesSystemDock && system == SystemDockSettings())
            prefs.appDock.enabled = true
            engine.configure()
            engine.stop()
            precondition(!engine.replacesSystemDock && system == SystemDockSettings() && writes == 8)
            print("Panel ownership: toggle, redraw, pause, resume, disable and stop passed")
            return
        }

        // The real Dock fills its panel. The settings sample is inside a
        // scroll view and the vertical version is scaled. Click in window
        // coordinates without posting an event to the user's session.
        func checkSample(_ root:NSView,_ name:String) {
            func find(_ view:NSView) -> AppDockStrip? {
                if let sample = view as? AppDockStrip { return sample }
                for child in view.subviews {
                    if let sample = find(child) { return sample }
                }
                return nil
            }
            guard let strip = find(root),let tile = strip.tiles[.app("com.apple.finder")],
                  let previous = strip.tiles[.app("com.apple.Safari")],previous.icon.active,
                  !tile.icon.active,strip.pinDrop == nil else {
                print("Missing settings sample",name);exit(7)
            }
            let before = prefs.appDock
            func center(_ tile:AppDockTile) -> CGPoint {
                tile.convert(CGPoint(x:tile.bounds.midX,y:tile.bounds.midY),to:nil)
            }
            func event(_ type:NSEvent.EventType,_ point:CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
                    windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            }
            tile.mouseDown(with:event(.leftMouseDown,center(tile)))
            tile.mouseUp(with:event(.leftMouseUp,center(previous)))
            guard previous.icon.active,!strip.pressed else { print("Release outside selected a tile",name);exit(7) }
            tile.mouseDown(with:event(.leftMouseDown,center(tile)))
            tile.mouseUp(with:event(.leftMouseUp,center(tile)))
            guard tile.icon.active,!previous.icon.active,!strip.pressed,prefs.appDock == before else {
                print("Sample click failed",name,center(tile),tile.frame);exit(7)
            }
        }

        func save<V:View>(_ root:V,_ width:CGFloat,_ height:CGFloat,_ name:String) throws {
            let frame = CGRect(x:0,y:0,width:width,height:height)
            let host = NSHostingView(rootView:root)
            host.sizingOptions = []
            window.setContentSize(frame.size)
            host.frame = frame
            window.contentView = host
            window.orderBack(nil)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.23))
            host.layoutSubtreeIfNeeded()
            if name.hasSuffix("-edit-group") {
                // SwiftUI inserts the text field on the next layout pass.
                // Wait for that specific field to be in the viewport.
                func visibleEditor(_ view:NSView) -> Bool {
                    if let field = view as? NSTextField,field.isEditable,
                       field.stringValue == prefs.appDock.groups.last?.name {
                        let rect = field.convert(field.bounds,to:host)
                        return host.bounds.contains(rect) && !field.visibleRect.isEmpty
                    }
                    return view.subviews.contains(where:visibleEditor)
                }
                let until = Date(timeIntervalSinceNow:2)
                while !visibleEditor(host) && Date() < until {
                    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.025))
                    host.layoutSubtreeIfNeeded()
                }
                guard visibleEditor(host) else { print("Group editor outside viewport",name);exit(8) }
            }
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:frame) else { exit(3) }
            host.cacheDisplay(in:frame,to:bitmap)
            guard let png = bitmap.representation(using:.png,properties:[:]) else { exit(4) }
            try png.write(to:folder.appendingPathComponent(name+".png"))
            if args.contains("--app-dock"),settings.dockSection != .apps {
                checkSample(host,name)
            }
            number += 1
            window.orderOut(nil)
            window.contentView = nil
        }

        for theme in [Appearance.dark,Appearance.light] {
            let dark = theme == .dark
            window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
            var options = Options()
            options.theme = theme
            prefs.value = options
            let prefix = theme.rawValue+"-"
            if args.contains("--app-filter") {
                options.onboarded = true
                options.keyboard.enabled = true
                options.applicationShortcut = .command
                options.appsWithWindowsOnly = true
                prefs.value = options
                prefs.appDock.enabled = true
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                settings.page = .keyboard
                try save(SettingsView(model:settings,prefs:prefs),870,InterfaceLanguage.current == .ru ? 687:672,prefix+"app-filter")
                continue
            }
            if args.contains("--group-previews") {
                options.onboarded = true
                options.motion = false
                options.dock.style = .auto
                prefs.value = options
                prefs.appDock.enabled = true
                prefs.appDock.groupPreviews = true
                prefs.appDock.showGroupedAppsSeparately = false
                prefs.appDock.recentGroupsFirst = true
                prefs.appDock.keyboardGroupWindows = true
                options.keyboard.enabled = true
                prefs.value = options
                prefs.appDock.numberKeys = .command
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                settings.page = .appDock
                settings.dockSection = .actions
                let saved = Preferences(defaults:defaults).appDock
                precondition(saved.groupPreviews && !saved.showGroupedAppsSeparately)
                precondition(saved.recentGroupsFirst && saved.keyboardGroupWindows)
                try save(SettingsView(model:settings,prefs:prefs),790,710,prefix+"group-toggle")
                settings.page = .keyboard
                try save(SettingsView(model:settings,prefs:prefs),790,740,prefix+"group-keyboard")

                // Large groups must keep every row and allow scrolling. Use
                // synthetic entries with no AX window or capture identifier.
                let panel = PickerPanel(),screen = NSScreen.screens.first!
                let anchor = Anchor(edge:.left,icon:CGRect(x:screen.frame.minX,y:screen.frame.midY,width:48,height:48),
                                    display:screen,appDock:true,group:(UUID(),"Studio"))
                let rows = (1...24).map { i in
                    Candidate(id:WindowID(pid:getpid(),token:UInt64(i)),app:.current,window:nil,closeButton:nil,
                        captureID:nil,menu:nil,title:"Document",rawTitle:"Document",bounds:nil,minimized:false,
                        fullScreen:false,selected:false,isOtherSpace:false,selectable:true)
                }
                panel.prepare(rows,selection:rows.first?.id,options:options,anchor:anchor)
                precondition(panel.model.profile.style == .grid && panel.model.name == "Studio")
                precondition(panel.model.cards.map(\.id) == rows.map(\.id) && Set(panel.model.cards.map(\.title)).count == 24)
                panel.hide()
                panel.prepare(rows,selection:rows[1].id,options:options,anchor:nil,groupName:"Studio")
                precondition(panel.model.profile.style == .strip && panel.model.edge == nil && panel.model.name == "Studio")
                precondition(panel.model.cards.allSatisfy { $0.appIcon != nil })
                panel.hide()
                var list = options
                list.dock.style = .list
                panel.prepare(rows,selection:nil,options:list,anchor:anchor)
                precondition(panel.model.style == .list && panel.thumbnails.captureCount == 0)
                panel.hide()

                let picker = PickerState()
                Demo.fill(picker,options:options,source:.dock,count:4,edge:.left)
                picker.name = tr("Работа","Work")
                picker.icon = NSImage(systemSymbolName:"square.grid.2x2.fill",accessibilityDescription:nil)
                let apps = [("Finder","com.apple.finder"),("Preview","com.apple.Preview"),
                            ("Notes","com.apple.Notes"),("Notes","com.apple.Notes")]
                for (i,app) in apps.enumerated() {
                    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier:app.1).map {
                        NSWorkspace.shared.icon(forFile:$0.path)
                    }
                    let status = [app.0,picker.cards[i].status].filter { !$0.isEmpty }.joined(separator:" · ")
                    picker.cards[i] = Card(id:picker.cards[i].id,title:picker.cards[i].title,status:status,current:i == 0,
                        canClose:true,image:i == 3 ? nil:Demo.art[i],appIcon:icon ?? Brand.icon,previewHidden:i == 3)
                }
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"group-cards")
                continue
            }
            if args.contains("--peek") {
                let picker = PickerState()
                options.dock.style = .strip
                options.dock.size = 0
                Demo.fill(picker,options:options,source:.dock,count:3,area:CGSize(width:830,height:520))
                picker.hover = picker.cards[0].id
                picker.thumbnailOnly = picker.hover
                picker.cards[0].rememberedAt = Date()
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"peek")
                continue
            }
            if args.contains("--diagnostics") {
                settings.page = .general
                settings.access = .init(control:false,dock:.refused,full:false,images:false,keyboard:false)
                try save(SettingsView(model:settings,prefs:prefs),790,660,prefix+"welcome")
                options.onboarded = true
                prefs.value = options
                settings.menuIssue = dark ? .menuHidden:nil
                try save(SettingsView(model:settings,prefs:prefs),790,1020,prefix+"general")
                continue
            }
            if args.contains("--app-dock") {
                options.onboarded = true
                options.excluded["com.apple.Notes"] = [.dock]
                prefs.value = options
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                settings.page = .appDock
                var bar = AppDockOptions()
                bar.enabled = true
                prefs.appDock = bar
                settings.applyDockClick(.focusOrPreviews,to:["com.apple.finder","com.apple.Notes","com.apple.mail"])
                precondition(prefs.appDock.clickApps == ["com.apple.finder","com.apple.mail"])
                precondition(!settings.message.isEmpty && prefs.appDock.pinned.isEmpty)
                settings.applyDockClick(.cycle,to:["com.apple.mail"])
                precondition(prefs.appDock.click(for:"com.apple.finder") == .focusOrPreviews && settings.message.isEmpty)
                precondition(Preferences(defaults:defaults).appDock == prefs.appDock)
                for part in AppDockSection.allCases {
                    if part == .look { bar.indicator = .number }
                    if part == .actions {
                        bar.surface = .solid
                        bar.indicator = .line
                        bar.numberKeys = args.contains("--command-numbers") ? .command:.optionCommand
                        bar.setClick(.focusOrPreviews,for:"com.apple.finder")
                    }
                    if part == .apps { _ = bar.pinFolder(URL(fileURLWithPath:"/Sample/Projects",isDirectory:true)) }
                    settings.dockSection = part
                    prefs.appDock = bar
                    try save(SettingsView(model:settings,prefs:prefs),790,740,prefix+part.rawValue)
                }
                settings.dockSection = .general
                bar.edge = .left
                bar.alignment = .end
                bar.surface = .minimal
                prefs.appDock = bar
                try save(SettingsView(model:settings,prefs:prefs),790,790,prefix+"side")
                bar.edge = .bottom
                bar.size = 72
                bar.gap = 32
                prefs.appDock = bar
                settings.dockSection = .look
                try save(SettingsView(model:settings,prefs:prefs),790,620,prefix+"large")
                settings.dockSection = .apps
                let apps = ["com.apple.finder","com.apple.Safari","com.apple.mail","com.apple.Notes","com.apple.Preview"]
                bar.makeGroup(Array(apps.suffix(3)),name:tr("Каждый день","Every day"))
                for id in apps.prefix(2) { bar.pin(id) }
                prefs.appDock = bar
                try save(SettingsView(model:settings,prefs:prefs),790,780,prefix+"groups")
                for id in ["TextEdit","systempreferences","Terminal","calculator","iCal","reminders","Dictionary","Music"] {
                    bar.pin("com.apple."+id)
                }
                bar.makeGroup(["com.apple.Maps","com.apple.weather"],name:tr("В дороге","On the go"))
                prefs.appDock = bar
                settings.requestedGroup = bar.groups.last?.id
                try save(SettingsView(model:settings,prefs:prefs),790,555,prefix+"edit-group")
                precondition(settings.requestedGroup == nil && prefs.appDock == bar)
                let members = apps.enumerated().compactMap { index,id -> AppDockMember? in
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { return nil }
                    return AppDockMember(id:id,name:url.deletingPathExtension().lastPathComponent,
                        image:NSWorkspace.shared.icon(forFile:url.path),available:true,running:index != 2,active:index == 1)
                }
                let icon = AppDockIcon(name:tr("Каждый день","Every day"),image:Brand.icon,members:members)
                let grid = AppDockGroupGrid(icon:icon,palette:Palette(dark:dark,accent:options.accent),choose:{ _ in },manage:{})
                try save(grid,304,236,prefix+"group-grid")
                continue
            }
            if args.contains("--updates") {
                options.onboarded = true
                prefs.value = options
                let notes = try Data(contentsOf:URL(fileURLWithPath:"App/WhatsNew.json"))
                let version = try JSONDecoder().decode(ReleaseNotes.self,from:notes).version
                defaults.set("v"+version,forKey:"releaseTag")
                defaults.set(Date(timeIntervalSince1970:1798106400),forKey:"releaseCheckedAt")
                for available in [true,false] {
                    if available { defaults.set(notes,forKey:UpdateChecker.notesKey) }
                    else { defaults.removeObject(forKey:UpdateChecker.notesKey) }
                    let sample = SettingsModel(prefs,updates:UpdateChecker(defaults:defaults,installed:"0.3.0"))
                    sample.access = .init(control:true,finder:.allowed,dock:.allowed,images:true)
                    sample.page = .updates
                    try save(SettingsView(model:sample,prefs:prefs),790,555,
                             prefix+(available ? "whats-new":"no-notes"))
                }
                defaults.removeObject(forKey:"releaseTag")
                defaults.removeObject(forKey:"releaseCheckedAt")
                continue
            }
            if args.contains("--profiles") {
                options.onboarded = true
                options.keyboard.enabled = true
                options.applicationShortcut = .option
                options.keyboard.style = .auto
                options.dock.style = .auto
                options.preloadAtLaunch = true
                options.rememberPreviews = true
                options.refreshOnLeave = true
                options.setPrivacy(.private,for:"com.apple.finder")
                options.setPrivacy(.titlesOnly,for:"com.apple.mail")
                options.excluded["com.apple.Notes"] = [.keyboard]
                prefs.value = options
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                var bar = AppDockOptions()
                bar.enabled = true
                bar.pin("com.apple.finder")
                bar.pin("com.apple.Safari")
                prefs.appDock = bar
                for page in [SectionID.general,.dock,.keyboard,.exclusions,.appDock] {
                    settings.page = page
                    try save(SettingsView(model:settings,prefs:prefs),790,860,prefix+page.rawValue)
                }
                continue
            }
            if args.contains("--language") {
                options.onboarded = true
                options.keyboard.enabled = true
                options.applicationShortcut = .option
                prefs.value = options
                settings.access = .init(control:true,dock:.allowed,full:true,images:true,keyboard:true)
                for choice in InterfaceLanguage.allCases {
                    prefs.language = choice
                    try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"language-"+choice.rawValue)
                }
                prefs.language = .system
                continue
            }
            if args.contains("--access") {
                options.onboarded = true
                prefs.value = options
                settings.access = .init()
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-collapsed")
                settings.showingAccessHelp = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-recovery")
                settings.access = .init(control:true,finder:.allowed,dock:.allowed,full:true)
                settings.showingAccessHelp = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-images")
                settings.access.images = true
                try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-ok")
                continue
            }
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"welcome")
            var titles = options
            titles.setPreviews(false)
            titles.dock.enabled = false
            titles.keyboard.enabled = true
            prefs.value = titles
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"welcome-titles")
            settings.access = .init(control:true,finder:.allowed,dock:.allowed)
            prefs.value = options
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"welcome-previews")
            options.keyboard.enabled = true
            options.applicationShortcut = .option
            options.onboarded = true
            prefs.value = options
            settings.page = .general
            settings.access = .init(control:true,keyboard:true)
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-ask")
            settings.access.finder = .allowed
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"access-partial")
            settings.access.dock = .refused
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-refused")
            settings.access.dock = .unavailable
            try save(SettingsView(model:settings,prefs:prefs),790,630,prefix+"access-unavailable")
            settings.access = .init(control:true,finder:.allowed,dock:.allowed,full:false,images:true,keyboard:true)
            options.dock.style = .fan
            options.excluded["com.apple.finder"] = [.keyboard]
            prefs.value = options
            for page in SectionID.allCases {
                settings.page = page
                try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+page.rawValue)
            }
            defaults.set("v"+version,forKey:"releaseTag")
            defaults.set(Date(timeIntervalSince1970:1798106400),forKey:"releaseCheckedAt")
            let sample = SettingsModel(prefs,updates:UpdateChecker(defaults:defaults,installed:"0.3.1"))
            sample.access = settings.access
            sample.page = .updates
            try save(SettingsView(model:sample,prefs:prefs),790,555,prefix+"updates-available")
            defaults.removeObject(forKey:"releaseTag")
            defaults.removeObject(forKey:"releaseCheckedAt")
            options.applicationShortcut = .command
            prefs.value = options
            settings.page = .keyboard
            try save(SettingsView(model:settings,prefs:prefs),870,736,prefix+"keyboard-command")
            options.applicationShortcut = .option
            prefs.value = options
            settings.access = .init()
            let apps = ["com.apple.Safari","com.apple.Terminal","com.apple.mail","com.apple.finder",
                        "com.apple.Notes","com.apple.iCal","com.apple.Preview","com.apple.Maps"]
            let names = ["Safari","Terminal","Mail","Finder","Notes","Calendar","Preview","Maps"]
            for mode in ["apps","windows","list","small","many","empty","blocked","command"] {
                options.applicationShortcut = mode == "command" ? .command:.option
                let picker = PickerState()
                let area = CGSize(width:mode == "small" ? 350:1024,height:mode == "small" ? 320:700)
                options.keyboard.style = mode == "list" ? .list:.strip
                let quantity = mode == "many" ? 14 : mode == "small" ? 1:3
                Demo.fill(picker,options:options,source:.keyboard,count:quantity,area:area)
                picker.layout = PickerLayout(applications:options.keyboard,available:area,images:true)
                let windows = ["windows","list","many"].contains(mode)
                picker.selected = windows ? picker.cards[mode == "many" ? 9:1].id:nil
                if mode == "empty" || mode == "blocked" { picker.cards = [] }
                picker.applications = ApplicationBar(order:apps,selected:"com.apple.finder",width:picker.size.width,
                    inWindows:windows,status:mode == "blocked" ? .blocked:.ready) { bundle in
                    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle).map {
                        NSWorkspace.shared.icon(forFile:$0.path)
                    }
                    return .init(id:bundle,name:names[apps.firstIndex(of:bundle)!],icon:icon)
                }
                guard picker.applications?.selected.name == "Finder" else { exit(8) }
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"switch-"+mode)
            }
            for style in Presentation.allCases {
                options.dock.style = style
                options.keyboard.style = style
                let picker = PickerState()
                Demo.fill(picker,options:options,source:dark ? .keyboard:.dock,count:5,area:CGSize(width:1024,height:810),edge:dark ? nil:.left)
                picker.hover = picker.selected
                if style == .strip {
                    picker.cards[0].rememberedAt = Date()
                    picker.cards[2].image = nil
                }
                try save(PickerBody(model:picker),picker.size.width,picker.size.height,prefix+"picker-"+style.rawValue)
                guard let id = picker.selected else { exit(5) }
                picker.close(id)
                guard picker.cards.count == 4, !picker.cards.contains(where:{ $0.id == id }),
                      picker.hover == nil, picker.selected != id else { exit(6) }
                Demo.fill(picker,options:options,source:.dock)
                guard picker.cards.count == 3, picker.cards.allSatisfy({ $0.id.pid == 0 }) else { exit(7) }
            }
        }
        print("Rendered",number,SectionID.keyboard.title)
        window.close()
    }
}
