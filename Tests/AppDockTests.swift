import AppKit

@main struct AppDockTests {
    static func main() {
        var config = AppDockOptions()
        precondition(!config.enabled && config.edge == .bottom && config.click == .cycle)
        precondition(config.pinned.isEmpty && config.windowsOnly)
        precondition(config.launcher == .automatic && !config.scrollToCycle)
        let app = URL(fileURLWithPath:"/Applications/Apsio.app",isDirectory:true)
        let system = URL(fileURLWithPath:"/System/Applications/Apps.app",isDirectory:true)
        let folder = AppDockLaunchers.folder
        let both = AppDockLaunchers(apsio:app,system:system)
        precondition(both.targets(.automatic) == [app,system,folder] && both.name(.automatic) == "Apsio")
        precondition(both.targets(.system) == [system,folder] && both.targets(.folder) == [folder])
        precondition(AppDockLaunchers(apsio:nil,system:system).targets(.automatic) == [system,folder])
        precondition(AppDockLaunchers(apsio:nil,system:nil).targets(.automatic) == [folder])
        precondition(AppDockLaunchers(apsio:app,system:nil).targets(.system) == [folder])
        var wheel = AppDockScroll()
        precondition(wheel.step(x:0,y:-1,precise:false,phase:[],momentum:false,now:0) == 1)
        precondition(wheel.step(x:0,y:-1,precise:false,phase:[],momentum:false,now:0.03) == nil)
        precondition(wheel.step(x:0,y:1,precise:false,phase:[],momentum:false,now:0.25) == -1)
        precondition(wheel.step(x:0,y:24,precise:true,phase:.began,momentum:false,now:1) == nil)
        precondition(wheel.step(x:0,y:23,precise:true,phase:.changed,momentum:false,now:1.04) == -1)
        precondition(wheel.step(x:0,y:-90,precise:true,phase:.changed,momentum:true,now:1.3) == nil)
        precondition(wheel.step(x:55,y:45,precise:true,phase:.changed,momentum:false,now:1.4) == nil)
        precondition(wheel.step(x:0,y:35,precise:true,phase:.began,momentum:false,now:1.5) == nil)
        precondition(wheel.step(x:0,y:-25,precise:true,phase:.changed,momentum:false,now:1.6) == nil)
        precondition(wheel.step(x:0,y:-25,precise:true,phase:.cancelled,momentum:false,now:1.7) == nil)
        precondition(wheel.step(x:0,y:-25,precise:true,phase:.changed,momentum:false,now:1.8) == nil)
        let a = "test.A", b = "test.B", c = "test.C", d = "test.D"
        config.pin(a)
        config.pin(b)
        config.pin(b)
        config.pin(c,at:1)
        precondition(config.pinned == [a,c,b])
        config.pin(b,at:0)
        precondition(config.pinned == [b,a,c])
        config.hide(a)
        precondition(config.items(running:[a,b,d,d],installed:[a,c],counts:[a:3,b:0,d:0]) == [b,c])
        precondition(config.items(running:[b,d],installed:[a,c],counts:[b:2]) == [b,c,d])
        config.windowsOnly = false
        precondition(config.items(running:[d],installed:[b,c],counts:[d:0]) == [b,c,d])
        precondition(config.items(running:[],installed:[b,c],counts:[:]) == [b,c])
        config.pin(a)
        precondition(config.hidden.isEmpty && config.pinned == [b,c,a])
        config.pinned += [a,"/tmp/untrusted.app","","com.apple.dock"]
        config.size = 9999
        config.normalize()
        precondition(config.pinned == [b,c,a] && config.size == 72)
        let tiles:[[String:Any]] = [["tile-type":"file-tile","tile-data":["bundle-identifier":a]],
            ["tile-type":"directory-tile","tile-data":["bundle-identifier":b]]]
        precondition(AppDockOptions.systemPins(tiles) == ["com.apple.finder",a])
        let suite = "local.stageleft.dock.test.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.keyboard.enabled = true
        prefs.value.applicationShortcut = .option
        let prior = defaults.data(forKey:Preferences.key)
        let legacy = Data(#"{"enabled":true,"edge":"right","click":"focusOrPreviews","size":48,"visibility":"edge","allDisplays":true,"showFolders":false,"windowsOnly":false,"pinned":["test.A"],"hidden":["test.B"]}"#.utf8)
        defaults.set(legacy,forKey:Preferences.dockKey)
        let migrated = Preferences(defaults:defaults).appDock
        precondition(migrated.enabled && migrated.pinned == [a] && migrated.hidden == [b] && migrated.size == 48)
        precondition(migrated.edge == .right && migrated.click == .focusOrPreviews && migrated.visibility == .edge)
        precondition(migrated.launcher == .automatic && !migrated.scrollToCycle)
        precondition(migrated.groups.isEmpty && migrated.indicator == .dots && migrated.zoom == .wave)
        precondition(migrated.gap == 8 && migrated.revealDelay == 110 && migrated.hideDelay == 360)
        precondition(migrated.middleClick == .choose && migrated.surface == .glass && migrated.alignment == .middle)
        var grouped = AppDockOptions()
        grouped.pin(a)
        grouped.pin(b)
        grouped.pin(c)
        grouped.makeGroup([a,a,"/not-a-bundle"])
        precondition(grouped.groups.isEmpty)
        grouped.makeGroup([a,b,a],name:"  Daily\napps  ")
        let group = grouped.groups[0]
        precondition(group.name == "Daily apps" && group.apps == [a,b])
        precondition(grouped.individualPins == [c] && grouped.pinned == [a,b,c])
        grouped.makeGroup([a,d])
        precondition(grouped.groups.count == 1 && !grouped.pinned.contains(d))
        precondition(grouped.items(running:[a,b,d],installed:[a,b,c],counts:[a:3,b:0,d:1]) == [c,a,d])
        grouped.add(d,to:group.id)
        grouped.add(d,to:group.id)
        precondition(grouped.groups[0].apps == [a,b,d] && grouped.pinned == [a,b,c,d])
        grouped.moveIndividual(d,to:0)
        precondition(grouped.individualPins == [d,c] && grouped.groups[0].apps == [a,b])
        grouped.hide(b)
        precondition(grouped.groups.isEmpty && grouped.pinned.contains(a) && grouped.hidden == [b])
        grouped.makeGroup([a,c])
        grouped.makeGroup([b,d])
        let destination = grouped.groups[1].id
        grouped.add(c,to:destination)
        precondition(grouped.groups.count == 1 && grouped.groups[0].apps == [b,d,c] && grouped.hidden.isEmpty)
        grouped.unpin(c)
        let pinned = grouped.pinned
        grouped.dissolve(destination)
        precondition(grouped.pinned == pinned && grouped.groups.isEmpty)
        grouped.makeGroup([a,b])
        grouped.groups.append(grouped.groups[0])
        grouped.groups.append(AppDockGroup(apps:[a,b,c]))
        grouped.normalize()
        precondition(grouped.groups.count == 1)
        grouped.surface = .minimal
        grouped.indicator = .number
        grouped.zoom = .lift
        grouped.middleClick = .finder
        grouped.gap = 40
        grouped.revealDelay = -10
        grouped.hideDelay = 2000
        grouped.alignment = .end
        grouped.setClick(.minimizeOrPreviews,for:a)
        grouped.setClick(.focusOrPreviews,for:"/not.an.app")
        precondition(grouped.clickApps == [a] && grouped.click(for:a) == .minimizeOrPreviews)
        precondition(grouped.click(for:b) == .cycle && grouped.override(for:b) == nil)
        prefs.appDock = grouped
        precondition(Preferences(defaults:defaults).appDock == grouped)
        grouped.setClick(nil,for:a)
        precondition(grouped.clickApps.isEmpty && grouped.click(for:a) == .cycle)
        precondition(grouped.gap == 32 && grouped.revealDelay == 0 && grouped.hideDelay == 1500)
        precondition(defaults.data(forKey:Preferences.key) == prior)
        for mode in AppDockLauncher.allCases {
            config.launcher = mode
            config.scrollToCycle.toggle()
            prefs.appDock = config
            precondition(Preferences(defaults:defaults).appDock == config)
        }
        for choice in AppDockOptions.Click.allCases {
            config.click = choice
            prefs.appDock = config
            let newer = Preferences(defaults:defaults)
            precondition(newer.appDock == config && newer.value.applicationShortcut == .option)
            precondition(defaults.data(forKey:Preferences.key) == prior)
        }
        defaults.set(Data("old".utf8),forKey:Preferences.dockKey)
        let reset = Preferences(defaults:defaults)
        precondition(!reset.appDock.enabled && reset.value.applicationShortcut == .option)

        // Focus changes move an app's most recent window to the front.
        // Four clicks must still reach all four, then wrap to the first.
        let ids = (1...4).map { WindowID(pid:77,token:UInt64($0)) }
        var cycle = AppDockCycle()
        var mru = ids
        for index in 0..<9 {
            let item = cycle.next(mru,current:index == 0 ? nil:mru.first,now:Double(index)/3)!
            precondition(item == ids[index%4])
            mru = [item]+mru.filter { $0 != item }
        }
        precondition(cycle.next([ids[0],ids[3]],current:ids[0],now:4) == ids[3])
        precondition(cycle.next([ids[3],ids[0]],current:ids[3],now:9) == ids[0])
        precondition(cycle.next([],current:nil,now:10) == nil)
        precondition(cycle.next(ids,current:ids[0],now:11,direction:-1) == ids[3])
        precondition(cycle.next(ids.reversed(),current:ids[3],now:11.2,direction:1) == ids[0])
        var hover = Options()
        hover.dock.enabled = false
        precondition(hover.allowsDockClick(a) && !hover.allows(.dock,a))
        precondition(hover.profile(.dock,for:a).style == .list)
        hover.excluded[a] = [.dock]
        precondition(!hover.allowsDockClick(a))

        let screen = CGRect(x:0,y:0,width:1920,height:1080)
        let bar = CGRect(x:240,y:8,width:1400,height:80)
        let top = AppDockActivity(count:1,focused:CGRect(x:210,y:30,width:1150,height:425))
        let bottom = AppDockActivity(count:1,focused:CGRect(x:210,y:674,width:1150,height:380))
        precondition(!top.obscures(bar,on:screen,primaryTop:1080))
        precondition(bottom.obscures(bar,on:screen,primaryTop:1080))
        var closing = AppDockRead()
        let empty = AppDockActivity(count:0)
        precondition(closing.delay(for:nil,previous:4) != nil)
        precondition(closing.delay(for:empty,previous:4) != nil)
        precondition(closing.delay(for:nil,previous:4) != nil)
        precondition(closing.delay(for:empty,previous:4) != nil)
        precondition(closing.delay(for:empty,previous:4) == nil)
        var blocked = AppDockRead()
        precondition(blocked.delay(for:nil,previous:4) != nil)
        precondition(blocked.delay(for:nil,previous:4) != nil)
        precondition(blocked.delay(for:nil,previous:4) == nil)
        var transition = AppDockRead()
        precondition(transition.delay(for:empty,previous:2) != nil)
        precondition(transition.delay(for:top,previous:2) == nil)
        precondition(transition.delay(for:AppDockActivity(),previous:2) == nil)

        var cases = 0
        for edge in Edge.allCases {
            config.edge = edge
            for area in [CGRect(x:88,y:0,width:2472,height:1410),CGRect(x:-1280,y:500,width:1280,height:705),
                         CGRect(x:200,y:-700,width:390,height:434),CGRect(x:60,y:120,width:278,height:212)] {
                for n in [0,1,3,7,17,45,230] {
                    let apps = (0..<n).map { "com.fixture.\($0)" }
                    config.pinned = Array(apps.prefix(3))
                    for size in [32,48,62,72] {
                        config.size = size
                        let layout = AppDockLayout(config,ids:apps,active:apps.last,area:area)
                        precondition(layout.cells.first?.item == .launcher && layout.scrollEnabled == config.scrollToCycle)
                        precondition(area.contains(layout.frame))
                        precondition(area.contains(layout.revealZone(in:area)))
                        let visible = layout.cells.compactMap { $0.item.identifier }
                        precondition(visible.count+layout.overflow.count == n)
                        precondition(Set(visible+layout.overflow.compactMap(\.identifier)) == Set(apps))
                        if let active = apps.last,!visible.isEmpty { precondition(visible.contains(active)) }
                        for (item,_) in layout.cells {
                            guard let frame = layout.rect(for:item) else { fatalError() }
                            precondition(frame.width >= 32 && layout.frame.contains(frame))
                            precondition(layout.item(at:CGPoint(x:frame.midX,y:frame.midY)) == item)
                        }
                        if let first = config.pinned.first,let pinned = layout.rect(for:.app(first)),visible.first == first {
                            let insert = CGPoint(x:pinned.midX-5,y:pinned.midY+5)
                            precondition(layout.insertBefore("test",at:insert,pins:config.pinned) == 0)
                        }
                        precondition(layout.insertBefore(a,at:CGPoint(x:-9900,y:-9900),pins:config.pinned) == nil)
                        let raw = CGRect(x:area.minX,y:1440-area.maxY,width:area.width,height:area.height)
                        precondition(AppDockActivity(count:1,focused:raw).obscures(layout.frame,on:area,primaryTop:1440))
                        precondition(!AppDockActivity(count:0).obscures(layout.frame,on:area,primaryTop:1440))
                        cases += 1
                    }
                }
            }
        }
        for edge in Edge.allCases {
            grouped.edge = edge
            for position in AppDockOptions.Alignment.allCases {
                grouped.alignment = position
                for gap in [0,8,32] {
                    grouped.gap = gap
                    for area in [screen,CGRect(x:-1420,y:-560,width:390,height:330),
                                 CGRect(x:200,y:40,width:310,height:768)] {
                        let many = (0..<22).map { "app\($0)" }
                        for ids in [[a,b,d],many] {
                            let layout = AppDockLayout(grouped,ids:ids,active:ids.last,area:area)
                            let groupItem = AppDockItem.group(grouped.groups[0].id)
                            let all = layout.cells.map(\.item)+layout.overflow
                            precondition(all.filter { $0 == groupItem }.count == 1 && Set(all).count == all.count)
                            precondition(Set(all.compactMap(\.identifier)) == Set(ids))
                            precondition(area.contains(layout.frame))
                            let zone = layout.revealZone(in:area)
                            precondition(layout.keepsOpen(CGPoint(x:zone.midX,y:zone.midY),in:area))
                            precondition(!layout.keepsOpen(CGPoint(x:area.maxX+60,y:area.maxY+60),in:area))
                            for (item,_) in layout.cells {
                                let frame = layout.rect(for:item)!
                                precondition(area.contains(frame))
                                precondition(layout.item(at:CGPoint(x:frame.midX,y:frame.midY)) == item)
                            }
                            cases += 1
                        }
                    }
                }
            }
        }
        print("App Dock: \(cases) layouts, launcher, groups, alignment, wheel gestures, pins, styles and legacy profile migration passed")
    }
}
