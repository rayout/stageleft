import AppKit
import Carbon.HIToolbox

@main struct AppDockTests {
    private static func checkWindowFit() {
        var options = AppDockOptions()
        precondition(options.fitOnZoom && !options.reservesSpace)
        options.enabled = true
        precondition(!options.reservesSpace)
        options.visibility = .edge
        precondition(!options.reservesSpace)
        options.visibility = .always
        precondition(options.reservesSpace)
        options.fitOnZoom = false
        let saved = try! JSONEncoder().encode(options)
        let reloaded = try! JSONDecoder().decode(AppDockOptions.self,from:saved)
        precondition(!reloaded.reservesSpace && !reloaded.fitOnZoom)

        let main = CGRect(x:0,y:0,width:2560,height:1440)
        let visible = CGRect(x:0,y:30,width:2560,height:1410)
        let bar = CGRect(x:8,y:278,width:76,height:915)
        let area = AppDockFitArea(display:main,visible:visible,dock:bar,edge:.left)
        let strip = CGRect(x:2308.76,y:312,width:235.23,height:845)
        let prior = CGRect(x:540,y:290,width:1040,height:740)
        let adjusted = CGRect(x:88,y:30,width:2216,height:1410)
        precondition(area.available(strip:strip) == adjusted)
        precondition(area.available(strip:nil) == CGRect(x:88,y:30,width:2472,height:1410))
        precondition(area.available(strip:.zero) == area.available(strip:nil))
        precondition(area.available(strip:strip.offsetBy(dx:2560,dy:0)) == area.available(strip:nil))
        precondition(area.available(strip:strip.offsetBy(dx:-1000,dy:0)) == area.available(strip:nil))
        precondition(area.available(strip:CGRect(x:12,y:150,width:180,height:540)).minX == 196)
        precondition(area.destination(from:prior,native:visible,strip:strip) == adjusted)
        precondition(area.destination(from:adjusted,native:visible,strip:strip,restore:prior) == prior)
        precondition(area.destination(from:adjusted,native:prior,strip:strip,restore:prior) == nil)
        precondition(area.destination(from:prior,native:prior,strip:strip) == nil)
        precondition(area.destination(from:prior,native:main,strip:strip) == nil)
        precondition(area.destination(from:prior,native:visible.insetBy(dx:400,dy:0),strip:strip) == nil)
        precondition(area.destination(from:prior,native:adjusted,strip:strip) == nil)
        precondition(area.destination(from:prior,native:visible.offsetBy(dx:2560,dy:0),strip:nil) == nil)
        precondition(AppDockFitArea.titleContains(CGPoint(x:700,y:310),in:prior))
        precondition(!AppDockFitArea.titleContains(CGPoint(x:555,y:310),in:prior))
        precondition(!AppDockFitArea.titleContains(CGPoint(x:700,y:400),in:prior))
        let right = AppDockFitArea(display:main,visible:visible,dock:bar.offsetBy(dx:2468,dy:0),edge:.right)
        precondition(right.available(strip:nil).maxX == 2472)
        precondition(right.available(strip:strip).maxX == adjusted.maxX)
        let secondary = CGRect(x:-1600,y:260,width:1600,height:950)
        let lower = AppDockFitArea(display:secondary,visible:CGRect(x:-1600,y:290,width:1600,height:920),
            dock:CGRect(x:-1450,y:1130,width:850,height:72),edge:.bottom)
        precondition(lower.available(strip:strip) == CGRect(x:-1600,y:290,width:1600,height:836))
    }

    private static func checkFullScreenDisplays() {
        let primary = CGRect(x:0,y:0,width:1920,height:1080)
        let lower = CGRect(x:-160,y:-900,width:1440,height:900)
        let usable = CGRect(x:0,y:30,width:1920,height:1050)
        let displays:[AppDockFullScreen.Display] = [(primary,usable),(lower,CGRect(x:-160,y:1104,width:1440,height:876))]
        func row(_ pid:pid_t,_ id:CGWindowID,_ bounds:CGRect,shown:Bool = true,layer:Int = 0,alpha:Double = 1) -> [String:Any] {
            [kCGWindowOwnerPID as String:pid,kCGWindowNumber as String:id,kCGWindowLayer as String:layer,
             kCGWindowIsOnscreen as String:shown,kCGWindowAlpha as String:alpha,
             kCGWindowBounds as String:bounds.dictionaryRepresentation]
        }
        let first = row(10,11,usable)
        let second = row(10,12,displays[1].area)
        let hidden = [row(10,11,usable,shown:false),row(10,11,usable,layer:25),row(10,11,usable,alpha:0),
                      row(10,11,CGRect(x:18,y:90,width:180,height:124))]
        let desktop = AppDockFullScreen.scan(displays,rows:hidden).surfaces
        precondition(desktop.isEmpty)
        precondition(AppDockFullScreen.uncovered(displays,surfaces:desktop,mode:.always) == [primary,lower])
        precondition(AppDockFullScreen.uncovered(displays,surfaces:nil,mode:.always).isEmpty)
        precondition(AppDockFullScreen.uncovered(displays,surfaces:desktop,mode:.smart).isEmpty)
        precondition(AppDockFullScreen.uncovered(displays,surfaces:desktop,mode:.edge).isEmpty)
        let candidate = AppDockFullScreen.scan(displays,rows:[first]).surfaces
        precondition(AppDockFullScreen.uncovered(displays,surfaces:candidate,mode:.always) == [lower])
        let full = AppDockFullScreen.visible(AppDockFullScreen.scan(displays,rows:[first,second]).surfaces) { candidate,rect in
            // Same app on both displays, but only the first is in full screen.
            candidate.pid == 10 && WindowImageRef.sameFrame(usable,rect)
        }
        precondition(full == [AppDockFullScreen(display:primary,pid:10,window:11)])
        let nextFrame = CGRect(x:300,y:100,width:800,height:640)
        let departure = AppDockFullScreen.scan(displays,rows:[first],front:10)
        precondition(departure.returningDisplay(to:nextFrame,departing:[primary],switching:false) == primary)
        precondition(departure.returningDisplay(to:nextFrame,departing:[],switching:true) == nil)
        precondition(departure.returningDisplay(to:displays[1].area,departing:[primary],switching:true) == nil)
        let overlay = AppDockFullScreen.scan(displays,rows:[first,row(10,13,nextFrame)],front:10)
        precondition(overlay.returningDisplay(to:nextFrame,departing:[primary],switching:false) == nil)
        precondition(overlay.returningDisplay(to:nextFrame,departing:[primary],switching:true) == primary)
        let both = AppDockFullScreen.visible(AppDockFullScreen.scan(displays,rows:[second,first,first]).surfaces) { _,_ in true }
        precondition(both.map(\.display) == [lower,primary])
        let chat = AppDockActivity(focused:CGRect(x:150,y:1250,width:640,height:380))
        let bar = CGRect(x:8,y:200,width:76,height:600)
        let otherBar = CGRect(x:300,y:-880,width:640,height:76)
        for mode in [AppDockOptions.Visibility.always,.smart] {
            precondition(chat.hides(mode,bar:bar,display:primary,primaryTop:1080,fullScreens:full))
            precondition(!chat.hides(mode,bar:otherBar,display:lower,primaryTop:1080,fullScreens:full))
            precondition(chat.hides(mode,bar:otherBar,display:lower,primaryTop:1080,fullScreens:both))
            precondition(!chat.hides(mode,bar:bar,display:primary,primaryTop:1080,fullScreens:[]))
        }
        let maximized = AppDockActivity(focused:usable)
        let stale = AppDockActivity(focused:usable,fullScreen:true)
        precondition(!stale.hides(.always,bar:bar,display:primary,primaryTop:1080,fullScreens:[],uncovered:true))
        precondition(stale.hides(.smart,bar:bar,display:primary,primaryTop:1080,fullScreens:[],uncovered:true))
        precondition(!maximized.hides(.always,bar:bar,display:primary,primaryTop:1080,fullScreens:[]))
        precondition(maximized.hides(.smart,bar:bar,display:primary,primaryTop:1080,fullScreens:[]))
        precondition(chat.hides(.edge,bar:bar,display:primary,primaryTop:1080,fullScreens:[]))
    }

    // The test suite and previews never attach a live Dock writer.
    private static func checkSystemDock(_ defaults:UserDefaults) {
        typealias State = SystemDockSettings
        var current = State()
        var writes = 0,reads = 0,failures = 0
        var reject = false
        func controller() -> SystemDock {
            let dock = SystemDock(defaults:defaults,read:{ reads += 1;return current },apply:{ old,new in
                precondition(old == current)
                writes += 1
                current.delay = new.delay
                if reject { reject = false;return false }
                current = new
                return true
            })
            dock.failed = { _ in failures += 1 }
            return dock
        }
        controller().setHidden(false)
        precondition(writes == 0 && reads == 0)
        for enabled:Bool? in [nil,false,true] {
            for delay:Double? in [nil,0,0.42,1000,2000] {
                let old = State(autoHide:enabled,delay:delay)
                current = old
                let dock = controller()
                let start = writes
                dock.setHidden(true)
                precondition(current.autoHide == true && current.delay == max(1000,delay ?? 0) &&
                             current.noBouncing == true && dock.replaced)
                let first = reads
                for _ in 0..<25 { dock.setHidden(true) }
                precondition(reads == first)
                dock.setHidden(false)
                dock.setHidden(false)
                precondition(current == old && !dock.replaced && writes == start + (old == old.hidden ? 0:2))
            }
        }
        // A missing preference differs from an explicit false, even though
        // both allow the system to bounce attention requests.
        for value:Bool? in [nil,false,true] {
            let old = State(autoHide:true,delay:1400,noBouncing:value)
            current = old
            let dock = controller()
            let start = writes
            dock.setHidden(true)
            precondition(current.noBouncing == true && current.delay == 1400)
            dock.restoreOnExit()
            precondition(current == old && writes == start + (value == true ? 0:2))
        }
        let legacy = try! PropertyListSerialization.data(fromPropertyList:["autoHide":false,"delay":0.2] as [String:Any],
                                                        format:.binary,options:0)
        for value:Bool? in [nil,false,true] {
            defaults.set(legacy,forKey:"StageLeft.systemDockRestore.1")
            current = State(autoHide:true,delay:1000,noBouncing:value)
            controller().setHidden(false)
            precondition(current == State(autoHide:false,delay:0.2,noBouncing:value))
        }
        current = State(delay:0.15)
        var dock = controller()
        dock.setHidden(true)
        current.autoHide = false // Changed outside StageLeft.
        dock.setHidden(false)
        precondition(current == State(autoHide:false,delay:0.15))
        current = State()
        dock.setHidden(true)
        current.delay = 0.75
        current.noBouncing = false
        dock.setHidden(false)
        precondition(current == State(delay:0.75,noBouncing:false))

        // A restart while enabled retains the first snapshot. Starting
        // disabled after a crash must also release an abandoned override.
        let original = State(autoHide:false,delay:0.1)
        current = original
        dock.setHidden(true)
        let before = writes
        dock = controller()
        dock.setHidden(true)
        precondition(current == original.hidden && before == writes)
        dock.setHidden(false)
        precondition(current == original)
        dock.setHidden(true)
        controller().setHidden(false)
        precondition(current == original)
        dock = controller()
        reject = true
        dock.setHidden(true)
        precondition(!dock.replaced && failures == 1 && current == original)
        dock.setHidden(false)
        dock.setHidden(true)
        reject = true
        dock.setHidden(false)
        precondition(failures == 2)
        dock.restoreOnExit()
        precondition(current == original)

        var options = Options()
        options.onboarded = true
        options.keyboard.enabled = false
        options.dock.enabled = true
        var access = AccessState(finder:.allowed,replacesSystemDock:true)
        precondition(access.missingTargets(for:options).isEmpty && access.availability(for:options) == .ready)
        access.replacesSystemDock = false
        precondition(access.missingTargets(for:options) == ["com.apple.dock"])
        print("System Dock: restoration, custom values, external changes, failure, relaunch and permissions passed")
    }

    @MainActor private static func checkAttention() {
        let records = """
        { "LSASN"=ASN:0x0-0x123:, "LSWantsAttention"=true, "pid"=513 }
        ---
        { "pid"=514, "LSWantsAttention"=false }
        ---
        { "pid"=515 }
        ---
        { "LSWantsAttention"=true }
        ---
        { "pid" = 516, "LSWantsAttention" = 1 }
        ---
        { "pid"=517, "LSWantsAttention"=10 }
        """
        precondition(AppDockAttention.requestingPIDs(records) == [513,516])
        precondition(AppDockAttention.requestingPIDs("").isEmpty)
        precondition(AppDockTile.lift(at:0) == 0 && AppDockTile.lift(at:0.24) == 1)
        precondition(AppDockTile.lift(at:0.48) == 0 && abs(AppDockTile.lift(at:0.665)-0.6) < 0.001)
        precondition(AppDockTile.lift(at:0.85) == 0 && AppDockTile.lift(at:10) == 0)
    }

    // On-demand live comparison. Only classifications, no user titles,
    // identifiers, paths or captures. Never activate any of the applications.
    @MainActor static func counts() {
        let targets = ["com.apple.finder","org.mozilla.thunderbird","com.google.chrome","com.apple.mail"]
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,let id = app.bundleIdentifier,
                  targets.contains(id) || id.lowercased().contains("yandex"),
                  !app.isTerminated,Access.allowed(id) else { continue }
            let ax = Access.element(app.processIdentifier)
            let windows = ax.windows
            let commands = WindowMenu.items(of:ax,requireTitle:false)
            let activity = AppDockActivity.read(app)
            let catalog = Catalog()
            let rows = catalog.queue.sync { catalog.scan(app,forPicker:.list).windows }
            print(app.localizedName ?? "App","count",activity?.count ?? -1,"AX",windows.count,
                  "menu",commands.count,"titled",commands.filter { !$0.name.isEmpty }.count,
                  "cards",rows.count,"selectable",rows.filter(\.selectable).count,
                  "other space",rows.filter(\.isOtherSpace).count)
            for (i,w) in windows.enumerated() {
                let buttons = [kAXCloseButtonAttribute,kAXMinimizeButtonAttribute,kAXZoomButtonAttribute]
                    .map { w.child($0) != nil }
                print(i,w.subrole,"empty",w.name.isEmpty,"menu",commands.contains { w.name == $0.name },
                      "main",w.read(kAXMainAttribute,as:Bool.self) == true,"focused",w.matches(ax.focused),
                      "min",w.minimized,"buttons",buttons,"size",w.rect?.size ?? .zero,
                      "duplicate",windows.prefix(i).contains { $0.matches(w) })
            }
        }
    }

    @MainActor static func main() {
        if CommandLine.arguments.contains("--counts") { counts();return }
        var config = AppDockOptions()
        precondition(config.hideSystemDock)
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
        checkAttention()
        precondition(config.items(running:[a,b,d,d],installed:[a,c],counts:[a:0,b:0,d:0],attention:[a,d]) == [b,c,d])
        precondition(config.items(running:[b],installed:[a,c],counts:[b:0],attention:[d]) == [b,c])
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
        checkSystemDock(defaults)
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.keyboard.enabled = true
        prefs.value.applicationShortcut = .option
        let prior = defaults.data(forKey:Preferences.key)
        let legacy = Data(#"{"enabled":true,"edge":"right","click":"focusOrPreviews","size":48,"visibility":"edge","allDisplays":true,"showFolders":false,"windowsOnly":false,"pinned":["test.A"],"hidden":["test.B"]}"#.utf8)
        defaults.set(legacy,forKey:Preferences.dockKey)
        let migrated = Preferences(defaults:defaults).appDock
        precondition(migrated.hideSystemDock)
        var bothDocks = migrated
        bothDocks.hideSystemDock = false
        prefs.appDock = bothDocks
        precondition(Preferences(defaults:defaults).appDock == bothDocks && !bothDocks.hideSystemDock)
        bothDocks.hideSystemDock = true
        precondition(bothDocks == migrated)
        bothDocks.visibility = .always
        bothDocks.enabled = false
        prefs.appDock = bothDocks
        let retained = Preferences(defaults:defaults)
        retained.appDock.enabled = true
        precondition(retained.appDock.visibility == .always && retained.appDock.hideSystemDock)
        precondition(migrated.enabled && migrated.pinned == [a] && migrated.hidden == [b] && migrated.size == 48)
        precondition(migrated.edge == .right && migrated.click == .focusOrPreviews && migrated.visibility == .edge)
        precondition(migrated.launcher == .automatic && !migrated.scrollToCycle && !migrated.groupPreviews)
        precondition(migrated.showGroupedAppsSeparately)
        precondition(!migrated.recentGroupsFirst && !migrated.keyboardGroupWindows)
        precondition(migrated.fitOnZoom)
        var shortcutGroup = migrated
        shortcutGroup.recentGroupsFirst = true
        shortcutGroup.keyboardGroupWindows = true
        prefs.appDock = shortcutGroup
        precondition(Preferences(defaults:defaults).appDock == shortcutGroup)
        shortcutGroup.recentGroupsFirst = false
        shortcutGroup.keyboardGroupWindows = false
        precondition(shortcutGroup == migrated)
        var previews = migrated
        previews.groupPreviews = true
        let groupData = try! JSONEncoder().encode(previews)
        let restored = try! JSONDecoder().decode(AppDockOptions.self,from:groupData)
        precondition(restored == previews && restored.groupPreviews)
        previews.groupPreviews = false
        precondition(previews == migrated)
        precondition(migrated.groups.isEmpty && migrated.indicator == .dots && migrated.zoom == .wave)
        precondition(migrated.gap == 8 && migrated.revealDelay == 110 && migrated.hideDelay == 360)
        precondition(migrated.middleClick == .choose && migrated.surface == .glass && migrated.alignment == .middle)
        precondition(migrated.favoriteOrder == [.app(a)] && migrated.folders.isEmpty)
        precondition(migrated.numberKeys == .off)
        precondition(DockNumberKeys.codes == [18,19,20,21,23,22,26,28,25])
        precondition(Set(DockNumberKeys.allCases.map(\.carbon)).count == DockNumberKeys.allCases.count)
        precondition(DockNumberKeys.command.mask == Shortcut.command)
        precondition(DockNumberKeys.command.carbon == UInt32(cmdKey) && DockNumberKeys.command.label == "⌘")
        var shortcutBar = migrated
        for option in [DockNumberKeys.optionCommand,.command,.controlCommand,.command,.off] {
            shortcutBar.numberKeys = option
            let data = try! JSONEncoder().encode(shortcutBar)
            let keys = try! JSONSerialization.jsonObject(with:data) as! [String:Any]
            precondition((keys["commandNumbers"] as? Bool) == (option == .command ? true:nil))
            precondition((keys["savedNumbers"] as? String) == ([.off,.command].contains(option) ? nil:option.rawValue))
            let restored = try! JSONDecoder().decode(AppDockOptions.self,from:data)
            precondition(restored.numberKeys == option && restored.pinned == migrated.pinned)
        }
        precondition(shortcutBar == migrated)
        func checkPinOrder() {
            var bar = AppDockOptions()
            bar.pinned = [a,b,c,d]
            bar.numberKeys = .controlCommand
            bar.makeGroup([a,b])
            let pair = bar.groups[0].id
            let groupItem = AppDockItem.group(pair)
            let path = URL(fileURLWithPath:"/tmp/StageLeft-Project",isDirectory:true)
            let folder = bar.pinFolder(path)!
            precondition(bar.pinFolder(path) == folder && bar.folders.count == 1)
            precondition(bar.pinFolder(URL(string:"https://example.org/")!) == nil)
            bar.place([groupItem],before:.app(d))
            bar.place([folder],before:groupItem)
            precondition(bar.favoriteOrder == [.app(c),folder,groupItem,.app(d)])
            bar.moveMember(a,of:pair,to:1)
            precondition(bar.groups[0].apps == [b,a])
            prefs.appDock = bar
            precondition(Preferences(defaults:defaults).appDock == bar)
            let mixed = bar.displayOrder([c,d,"tmp.1","tmp.2"],inlineAfter:[.app(d):"tmp.1"])
            precondition(mixed == [.app(c),folder,groupItem,.app("tmp.1"),.app(d),.app("tmp.2")])
            for edge in Edge.allCases {
                bar.edge = edge
                let layout = AppDockLayout(bar,ids:[c,d,"tmp.1","tmp.2"],active:nil,area:CGRect(x:-190,y:83,width:1200,height:940))
                precondition(layout.numberedItems == [.app(c),groupItem,.app(d),.app("tmp.1"),.app("tmp.2")])
                func slot(_ id:String,moving:AppDockItem,offset:CGFloat) -> AppDockSlot {
                    let box = layout.rect(for:.app(id))!
                    let p = CGPoint(x:box.midX+offset,y:box.midY-offset)
                    return layout.slot(at:p,removing:moving)!
                }
                let pin = slot(c,moving:.app("tmp.1"),offset:-4)
                precondition(pin.inFavorites && pin.before == .app(c))
                let drag = slot("tmp.1",moving:.app("tmp.2"),offset:-4)
                precondition(!drag.inFavorites && drag.nextRunning == "tmp.1")
                let drop = slot("tmp.2",moving:folder,offset:-4)
                precondition(!drop.inFavorites && drop.afterRunning == "tmp.1" && drop.nextRunning == "tmp.2")
                precondition(layout.slot(at:CGPoint(x:-10000,y:20)) == nil)
            }
            bar.detach(a)
            precondition(bar.groups.isEmpty && bar.favoriteOrder == [.app(c),folder,.app(b),.app(a),.app(d)])
            bar.unpin(b)
            bar.savedOrder = (bar.savedOrder ?? []) + [.trash,.launcher,.group(pair),.app(c)]
            bar.normalize()
            precondition(bar.favoriteOrder == [.app(c),folder,.app(a),.app(d)])
            bar.removeFolder(bar.folders[0].id)
            precondition(bar.individualPins == [c,a,d])
        }
        checkPinOrder()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("StageLeft-Grid-\(UUID())")
        try! FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        precondition(AppDockFolderPage.read(directory)?.files == [])
        for name in [".private","2.txt","1.txt","10.txt"] {
            try! Data().write(to:directory.appendingPathComponent(name))
        }
        let sub = directory.appendingPathComponent("nested")
        try! FileManager.default.createDirectory(at:sub,withIntermediateDirectories:false)
        try! Data().write(to:sub.appendingPathComponent("deeper.txt"))
        precondition(AppDockFolderPage.read(directory)?.files.map(\.lastPathComponent) == ["1.txt","2.txt","10.txt","nested"])
        precondition(AppDockFolderPage.read(directory.appendingPathComponent("missing")) == nil)
        for i in 1...25 { try! Data().write(to:directory.appendingPathComponent("more-\(i)")) }
        let page = AppDockFolderPage.read(directory)
        precondition(page?.more == true && page?.files.count == AppDockFolderPage.limit)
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
        do {
            var bar = grouped
            bar.add(c,to:group.id)
            let members = bar.groups[0]
            var recent = Recency<String>()
            recent.focus(b)
            recent.focus(d)
            recent.focus(c)
            let shown = members.ordered(by:recent)
            precondition(shown == [c,b,a] && members.apps == [a,b,c])
            precondition(members.ordered(by:nil) == [a,b,c])
            precondition(members.ordered(by:recent,first:a) == [a,c,b])
            precondition(members.ordered(by:nil,first:b) == [b,a,c])
            precondition(members.ordered(by:recent,first:d) == shown)
            bar.moveMember(a,of:group.id,to:0,displayed:[c,b,d])
            precondition(bar.groups[0].apps == [a,b,c])
            bar.moveMember(a,of:group.id,to:1,displayed:shown)
            precondition(bar.groups[0].apps == [c,a,b])
        }
        precondition(grouped.items(running:[a,b,d],installed:[a,b,c],counts:[a:3,b:0,d:1]) == [c,a,d])
        do {
            var bar = grouped
            bar.showGroupedAppsSeparately = false
            prefs.appDock = bar
            bar = Preferences(defaults:defaults).appDock
            precondition(!bar.showGroupedAppsSeparately && !bar.groupPreviews && bar.hidden.isEmpty)
            precondition(bar.items(running:[b,a,d],installed:[a,b,c],counts:[a:3,b:0,d:1],attention:[b]) == [c,d])
            bar.groupPreviews = true
            bar.windowsOnly = false
            precondition(bar.items(running:[b,a,d],installed:[c],counts:[:]) == [c,d])
            let first = AppDockItem.group(group.id)
            let live = (0..<18).map { "live.\($0)" }
            let ids = bar.items(running:live+[a,b],installed:[c],counts:[:])
            precondition(bar.displayOrder(ids,inlineAfter:[.app(c):a]) == [first,.app(c)]+live.map(AppDockItem.app))
            for edge in Edge.allCases {
                bar.edge = edge
                let area = CGRect(x:0,y:0,width:400,height:400)
                let layout = AppDockLayout(bar,ids:ids,active:a,area:area)
                let all = layout.cells.map(\.item) + layout.overflow
                precondition(!layout.overflow.isEmpty && all.contains(first) && all.filter { $0 == first }.count == 1)
                precondition(!all.contains(.app(a)) && !all.contains(.app(b)))
                let expected = [first,.app(c)] + live.map(AppDockItem.app)
                precondition(layout.numberedItems == Array(expected.prefix(layout.numberedItems.count)))
                precondition(layout.numberedItems.first == first)
                let wide = AppDockLayout(bar,ids:ids,active:a,area:CGRect(x:0,y:0,width:1400,height:1400))
                precondition(wide.numberedItems == Array(expected.prefix(9)))
            }
            bar.dissolve(group.id)
            precondition(bar.items(running:[a,b,d],installed:[c],counts:[:]) == [a,b,c,d])
            var restored = prefs.appDock
            restored.showGroupedAppsSeparately = true
            precondition(restored == grouped)
        }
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
        precondition(cycle.next(ids,current:nil,now:12,presses:3) == ids[2])
        precondition(cycle.next(ids.reversed(),current:ids[2],now:12.1,presses:3) == ids[1])
        var hover = Options()
        hover.dock.enabled = false
        precondition(hover.allowsDockClick(a) && !hover.allows(.dock,a))
        precondition(hover.profile(.dock,for:a).style == .list)
        hover.excluded[a] = [.dock]
        precondition(!hover.allowsDockClick(a))

        checkFullScreenDisplays()
        checkWindowFit()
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

        // The native Dock can reserve 88 points at launch. When the Dock
        // goes away, a stationary pointer at the physical edge must work.
        var left = AppDockOptions()
        left.edge = .left
        let inset = AppDockLayout(left,ids:[a,b],active:a,area:CGRect(x:88,y:0,width:2472,height:1410))
        let flush = AppDockLayout(left,ids:[a,b],active:a,area:CGRect(x:0,y:0,width:2560,height:1410))
        let edgePoint = CGPoint(x:0,y:flush.frame.midY)
        precondition(inset.revealZone.minX == 88 && !inset.revealZone.contains(edgePoint))
        precondition(flush.revealZone.contains(edgePoint) && flush.keepsOpen(edgePoint))
        precondition(!flush.revealZone.contains(CGPoint(x:90,y:edgePoint.y)))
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
                        precondition(area.contains(layout.revealZone))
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
                            precondition(layout.slot(at:insert)?.before == .app(first))
                        }
                        precondition(layout.slot(at:CGPoint(x:-9900,y:-9900),removing:.app(a)) == nil)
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
                            let zone = layout.revealZone
                            precondition(layout.keepsOpen(CGPoint(x:zone.midX,y:zone.midY)))
                            precondition(!layout.keepsOpen(CGPoint(x:area.maxX+60,y:area.maxY+60)))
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
