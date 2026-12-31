import AppKit
import ScreenCaptureKit

enum Checks {
    static var count = 0
    static func check(_ condition: @autoclosure ()->Bool, line:Int = #line) {
        count += 1
        if !condition() { fatalError("Check failed at line \(line)") }
    }
}

@main
struct CoreTests {
    static func checkFrames() {
        let surface = CGSize(width:96,height:99)
        let original = CGSize(width:983,height:630)
        Checks.check(WindowPerspective.projected(surface,original:original))
        Checks.check(!WindowPerspective.projected(surface,original:nil))
        Checks.check(!WindowPerspective.projected(surface,original:surface))
        Checks.check(!WindowPerspective.projected(CGSize(width:440,height:330),original:original))
        let context = CGContext(data:nil,width:192,height:198,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let blank = context.makeImage()!
        Checks.check(!Thumbnails.hasContent(blank))
        Checks.check(WindowPerspective.corrected(blank,original:original,pixels:550) == nil)
        // A left-hand Stage Manager thumbnail with foreshortening on the right.
        context.setFillColor(red:0.3,green:0.75,blue:0.2,alpha:1)
        context.addLines(between:[CGPoint(x:5,y:2),CGPoint(x:185,y:24),
                                  CGPoint(x:185,y:173),CGPoint(x:5,y:196)])
        context.closePath()
        context.fillPath()
        let skewed = context.makeImage()!
        Checks.check(Thumbnails.hasContent(skewed))
        Checks.check(!Thumbnails.hasContent(skewed,minimumSamples:64))
        let corrected = WindowPerspective.corrected(skewed,original:original,pixels:550)
        Checks.check(corrected.map { $0.width <= 192 && $0.height <= 198 &&
            abs(CGFloat($0.width)/CGFloat($0.height)-original.width/original.height)<0.02 } == true)
        Checks.check(corrected.map { Thumbnails.hasContent($0,minimumSamples:64) } == true)
        func minimizedState(_ rows:[[String:Any]],mini:Bool = true) -> PreviewWindow.Availability {
            PreviewWindow.cachedState(rows,id:7,pid:8,minimized:mini,original:original)
        }
        var row:[String:Any] = ["kCGWindowNumber":CGWindowID(7),"kCGWindowOwnerPID":pid_t(8),
                                "kCGWindowSharingState":1,"kCGWindowLayer":-1]
        Checks.check(minimizedState([]) == .hidden && minimizedState([],mini:false) == .invalid)
        Checks.check(minimizedState([row]) == .invalid && minimizedState([row],mini:false) == .invalid)
        row["kCGWindowLayer"] = 0
        row["kCGWindowBounds"] = CGRect(origin:.zero,size:original).dictionaryRepresentation
        Checks.check(minimizedState([row]) == .hidden)
        row["kCGWindowSharingState"] = 0
        Checks.check(minimizedState([row]) == .invalid)
        row["kCGWindowSharingState"] = 2
        row["kCGWindowOwnerPID"] = pid_t(9)
        Checks.check(minimizedState([row]) == .invalid)
        row["kCGWindowOwnerPID"] = pid_t(8)
        row["kCGWindowNumber"] = CGWindowID(9)
        Checks.check(minimizedState([row]) == .invalid)
        Checks.check(!PreviewWindow.usable(skewed,original:original))
    }

    static func checkPreviewPolicy() {
        let available = CGSize(width:1280,height:800)
        let regular = PickerLayout(profile:Profile(),count:3,available:available)
        let wide = PickerLayout(profile:Profile(style:.stack,size:2),count:1,available:available)
        let clear = CGSize(width:1024,height:656)
        Checks.check(regular.previewPixels == 912 && wide.previewPixels >= 868)
        Checks.check(regular.preferSaved(live:CGSize(width:192,height:123),saved:clear))
        Checks.check(regular.preferSaved(live:CGSize(width:123,height:192),saved:CGSize(width:656,height:1024)))
        Checks.check(!regular.preferSaved(live:CGSize(width:550,height:352),saved:clear))
        Checks.check(!regular.preferSaved(live:CGSize(width:192,height:123),saved:CGSize(width:198,height:127)))
        Checks.check(wide.preferSaved(live:CGSize(width:550,height:352),saved:clear))
        Checks.check(CGFloat(PreviewWindow.savedPixels) >= (wide.tile.width-16)*2)
        Checks.check(!PreviewWindow.fullSize(CGSize(width:640,height:410),original:clear))
        Checks.check(PreviewWindow.fullSize(CGSize(width:1023,height:655),original:clear))
        let finder = "com.apple.finder"
        let thunderbird = "org.mozilla.thunderbird"
        var old = Options()
        old.dock.enabled = true
        old.keyboard.enabled = true
        old.onboarded = true
        old.dock.size = 2
        let data = try! JSONEncoder().encode(old)
        Checks.check(!String(decoding:data,as:UTF8.self).contains("rememberPreviews"))
        Checks.check(!String(decoding:data,as:UTF8.self).contains("preloadAtLaunch"))
        var options = try! JSONDecoder().decode(Options.self,from:data)
        let editor = "local.stageleft.fixture"
        let apps = [finder,thunderbird,editor]
        func remembered() -> [String] { apps.filter(options.rememberAllowed) }
        Checks.check(options == old && remembered().isEmpty)
        Checks.check(!options.preloadAllowed(finder))
        options.preloadAtLaunch = true
        Checks.check(options.preloadAllowed(finder) && options.preloadAllowed("local.stageleft.fixture"))
        Checks.check(!options.preloadAllowed("") && remembered().isEmpty)
        options.rememberPreviews = true
        Checks.check(remembered() == apps && !options.rememberAllowed(""))
        Checks.check(options.rememberAllowed("launched.after.preload"))
        options.excluded[finder] = [.dock]
        Checks.check(!options.preloadAllowed(finder))
        Checks.check(remembered() == [thunderbird,editor])
        options.excluded[thunderbird] = [.keyboard]
        Checks.check(remembered() == [editor])
        options.excluded[editor] = [.dock,.keyboard]
        Checks.check(remembered().isEmpty)
        options.excluded = [:]
        options.dock.style = .list
        options.keyboard.style = .list
        Checks.check(!options.preloadAllowed(thunderbird))
        Checks.check(remembered().isEmpty)
        options.keyboard.style = .grid
        Checks.check(remembered() == apps)
        options.keyboard.enabled = false
        Checks.check(remembered().isEmpty)
        options.dock.style = .strip
        options.onboarded = false
        Checks.check(!options.preloadAllowed(finder))
        Checks.check(remembered().isEmpty)
        options.onboarded = true
        options.rememberPreviews = false
        Checks.check(remembered().isEmpty && options.preloadAllowed(editor))
        var card = Card(id:WindowID(pid:1,token:1),title:"Test",status:"",current:false,
                        image:NSImage(size:CGSize(width:50,height:50)))
        Checks.check(card.previewNote.isEmpty)
        card.rememberedAt = Date(timeIntervalSinceNow:-660)
        Checks.check(!card.previewNote.isEmpty)
        let state = PickerState()
        Checks.check(state.announcement(card).contains(card.previewNote))
        card.rememberedAt = Date(timeIntervalSinceNow:-172800)
        Checks.check(card.previewNote.contains(card.rememberedAt!.formatted(date:.numeric,time:.shortened)))
        card.loading = true
        Checks.check(!card.previewNote.isEmpty)
        Checks.check(DockGeometry.prepareAfter(0) == 0)
        Checks.check(DockGeometry.prepareAfter(60) == 0)
        Checks.check(DockGeometry.prepareAfter(250) == 40)
        Checks.check(DockGeometry.prepareAfter(1000) == 790)
    }

    static func checkDockTransit() {
        for side:Edge in [.left,.right,.bottom] {
            func point(_ depth:CGFloat,_ along:CGFloat) -> CGPoint {
                switch side {
                case .left: return CGPoint(x:-1650+depth,y:along)
                case .right: return CGPoint(x:1420-depth,y:along)
                case .bottom: return CGPoint(x:along,y:-900+depth)
                }
            }
            func rect(_ d:CGFloat,_ a:CGFloat,_ w:CGFloat,_ h:CGFloat) -> CGRect {
                let p = point(d,a), q = point(d+w,a+h)
                return CGRect(x:min(p.x,q.x),y:min(p.y,q.y),width:abs(p.x-q.x),height:abs(p.y-q.y))
            }
            let icon = rect(0,800,60,60)
            for offset:CGFloat in [125,460,765] {
                let panel = rect(70,offset,320,760)
                for destination in [offset+4,offset+126,offset+756] {
                    for ticks in [2,6,16] {
                        var path = DockTransit()
                        for k in 0...ticks {
                            let t = CGFloat(k)/CGFloat(ticks)
                            let p = point(24+52*t,832+(destination-832)*t)
                            Checks.check(path.contains(p,icon:icon,panel:panel,edge:side,now:Double(k)*0.045))
                        }
                    }
                }
            }
            let panel = rect(70,125,320,760)
            var path = DockTransit()
            func holds(_ d:CGFloat,_ a:CGFloat,_ t:Double) -> Bool {
                path.contains(point(d,a),icon:icon,panel:panel,edge:side,now:t)
            }
            Checks.check(holds(22,830,0))
            Checks.check(!holds(22,755,0.04)) // along the Dock
            Checks.check(holds(22,830,1))
            Checks.check(holds(30,757,1.05)) // crosses a second icon
            Checks.check(holds(29,756,1.15)) // jitter
            Checks.check(!holds(30,757,1.30)) // stopped there
            Checks.check(holds(24,820,2))
            Checks.check(holds(39,669,2.05))
            Checks.check(!holds(31,641,2.09)) // reversed away
            Checks.check(!holds(44,1000,2.10)) // moving outside the corridor
            Checks.check(holds(80,132,2.15))
            Checks.check(!holds(35,736,2.20)) // no stale protection after entry
        }
    }

    static func checkPeek() {
        let target = CGRect(x:150,y:240,width:900,height:450)
        for width in [192,220,420,550] {
            Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:width,height:width/2),scale:1) == nil)
        }
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:680,height:340),scale:2) == nil)
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:1440,height:720),scale:2)
                     == CGRect(x:240,y:285,width:720,height:360))
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:1440,height:720),scale:1) == target)
        Checks.check(PeekLayout.requestedPixels(target,scale:2) == 1800 && PreviewWindow.savedPixels == 1800)
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:704,height:352),scale:2) == nil)
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:720,height:360),scale:2)?.width == 360)
        let desk = CGRect(x:0,y:0,width:2560,height:1410)
        for y in [12,540,1100] {
            let picker = CGRect(x:88,y:y,width:320,height:288)
            for width in [912,1120,1800,2560] {
                let area = PeekLayout.image(in:desk,avoiding:picker,size:CGSize(width:width,height:width/2))
                Checks.check(area == CGRect(x:830,y:480,width:900,height:450))
                Checks.check(PeekLayout.sharpFrame(area!,pixels:CGSize(width:1800,height:900),scale:2) == area)
            }
        }
        let gap = CGRect(x:50,y:30,width:520,height:260)
        Checks.check(PeekLayout.requestedPixels(gap,scale:1) == 600)
        Checks.check(PeekLayout.requestedPixels(gap,scale:2) == 1040)
        Checks.check(PeekLayout.sharpFrame(gap,pixels:CGSize(width:600,height:300),scale:1) == gap)
        Checks.check(PeekLayout.sharpFrame(gap,pixels:CGSize(width:240,height:120),scale:1) == nil)
        let screen = CGRect(x:-1920,y:110,width:1920,height:1040)
        let wide = CGSize(width:1500,height:980)
        for panel in [CGRect(x:-1910,y:145,width:275,height:890),CGRect(x:-330,y:460,width:290,height:565),
                      CGRect(x:-1370,y:118,width:810,height:265),CGRect(x:-1370,y:505,width:810,height:265)] {
            for source in [wide,CGSize(width:400,height:910),CGSize(width:718,height:718)] {
                let f = PeekLayout.image(in:screen,avoiding:panel,size:source)!
                Checks.check(screen.contains(f) && !f.intersects(panel))
                Checks.check(!panel.intersects(f.offsetBy(dx:0,dy:-42)))
                Checks.check(max(f.width,f.height) <= 900)
                Checks.check(abs(f.width*source.height/(f.height*source.width)-1) < 0.01)
            }
        }
        Checks.check(PeekLayout.image(in:screen,avoiding:screen,size:wide) == nil)
        Checks.check(PeekLayout.image(in:screen,avoiding:.zero,size:.zero) == nil)
        let old = try! JSONDecoder().decode(Profile.self,from:Data(#"{"enabled":true,"style":"strip","size":1,"delay":250,"dismiss":180}"#.utf8))
        Checks.check(old.showsPeek)
        let m = PickerState()
        var requests = [WindowID?]()
        m.requestPeek = { requests.append($0) }
        let one = WindowID(pid:5,token:1), two = WindowID(pid:5,token:2)
        m.point(at:one,inside:true)
        m.point(at:two,inside:true)
        m.point(at:one,inside:false)
        Checks.check(requests == [one,two] && m.hover == two)
        m.point(at:two,inside:true,close:true)
        m.point(at:two,inside:false,close:true)
        m.point(at:two,inside:false)
        Checks.check(requests == [one,two,nil,two,nil] && m.hover == nil)
        m.profile.peek = false
        m.point(at:one,inside:true)
        Checks.check(requests.last! == nil)
        m.profile.peek = true
        m.profile.style = .list
        m.point(at:two,inside:true)
        Checks.check(requests.last! == nil)
    }

    static func checkApplicationKeys() {
        let alt = Shortcut.option, cmd = Shortcut.command, shift = Shortcut.shift
        var filter = KeyFilter()
        func key(_ n:UInt16,_ flags:UInt64,_ type:CGEventType = .keyDown,
                 repeatKey:Bool = false, eligible:Bool = true) -> (Bool,KeyCommand?) {
            filter.handle(type:type,key:n,flags:flags,repeatKey:repeatKey,eligible:eligible)
        }
        // An existing profile must never opt in to handling Command-Tab.
        Checks.check(!key(48,alt).0 && !key(48,cmd).0)
        filter.applications = .option
        for mods:UInt64 in [0,shift,cmd,cmd|shift,cmd|alt,Shortcut.control,alt|Shortcut.control] {
            Checks.check(!key(48,mods).0 && !filter.selecting)
        }
        Checks.check(!key(48,alt,eligible:false).0)
        Checks.check(!key(48,alt,repeatKey:true).0)
        Checks.check(!key(50,alt|cmd).0)
        Checks.check(key(48,alt).1 == .application(1))
        Checks.check(key(48,alt,repeatKey:true).0)
        Checks.check(key(48,alt,repeatKey:true).1 == nil)
        Checks.check(key(48,alt,.keyUp).0)
        Checks.check(key(55,alt|cmd,.flagsChanged).1 == nil)
        Checks.check(key(50,alt|cmd,eligible:false).1 == .window(1))
        Checks.check(key(50,alt|cmd,.keyUp).0)
        Checks.check(key(55,alt,.flagsChanged).1 == nil && filter.selecting)
        Checks.check(key(50,alt|shift).1 == .window(-1))
        Checks.check(key(50,alt,.keyUp).0)
        Checks.check(key(124,alt).1 == .arrow(124))
        Checks.check(key(124,alt,.keyUp).0)
        Checks.check(key(48,alt|shift).1 == .application(-1))
        Checks.check(key(58,0,.flagsChanged).1 == .finish && !filter.selecting)
        Checks.check(key(48,0,.keyUp).0 && !key(48,0,.keyUp).0)
        Checks.check(key(48,alt).1 == .application(1))
        Checks.check(key(50,alt|cmd|shift).1 == .window(-1))
        Checks.check(key(58,cmd,.flagsChanged).1 == .finish)
        Checks.check(key(55,0,.flagsChanged).1 == nil)
        Checks.check(key(50,0,.keyUp).0)
        Checks.check(key(48,0,.keyUp).0)
        for n:UInt16 in [53,36,76,0,48] {
            Checks.check(key(48,alt).1 == .application(1))
            Checks.check(key(48,alt,.keyUp).0)
            let (blocked,action) = key(n,n == 48 ? cmd:alt)
            Checks.check(blocked == [53,36,76].contains(n))
            Checks.check(action == ([36,76].contains(n) ? .finish:.cancel))
            Checks.check(key(n,0,.keyUp).0 == blocked)
            Checks.check(!filter.selecting && key(58,0,.flagsChanged).1 == nil)
        }
        Checks.check(key(50,cmd).1 == .step(1))
        Checks.check(key(55,0,.flagsChanged).1 == .finish)
        Checks.check(key(50,0,.keyUp).0)
        // The configurable one-app shortcut must not capture the nested key.
        filter.shortcut = Shortcut(key:50,modifiers:alt,label:"grave")
        Checks.check(key(50,alt).1 == .step(1))
        Checks.check(key(58,0,.flagsChanged).1 == .finish)
        Checks.check(key(50,0,.keyUp).0)
        Checks.check(key(48,alt).1 == .application(1))
        Checks.check(key(50,alt).1 == .window(1))
        filter.cancel()
        Checks.check(key(58,0,.flagsChanged).1 == nil)
        Checks.check(key(50,0,.keyUp).0 && key(48,0,.keyUp).0)
        filter.shortcut = Shortcut()
        filter.applications = .command
        for flags:UInt64 in [0,alt,shift,alt|cmd,cmd|Shortcut.control,alt|shift] {
            Checks.check(!key(48,flags).0 && !filter.selecting)
        }
        Checks.check(!key(48,cmd,eligible:false).0 && !filter.selecting)
        Checks.check(!key(48,cmd,repeatKey:true).0)
        Checks.check(key(48,cmd).1 == .application(1))
        Checks.check(key(48,cmd,.keyUp).0)
        Checks.check(key(55,0,.flagsChanged).1 == .finish && !filter.selecting)
        Checks.check(key(48,cmd|shift).1 == .application(-1))
        Checks.check(key(48,cmd,.keyUp).0)
        Checks.check(key(50,cmd).1 == .window(1) && key(50,cmd,.keyUp).0)
        Checks.check(key(50,cmd|shift).1 == .window(-1) && key(50,cmd,.keyUp).0)
        Checks.check(key(125,cmd).1 == .arrow(125) && key(125,cmd,.keyUp).0)
        Checks.check(key(56,cmd,.flagsChanged).1 == nil && filter.selecting)
        for n:UInt16 in [12,13,4,46] {
            let result = key(n,cmd)
            Checks.check(result.0 && result.1 == nil && key(n,cmd,.keyUp).0 && filter.selecting)
        }
        Checks.check(key(55,0,.flagsChanged).1 == .finish)
        Checks.check(!key(12,cmd).0)
        Checks.check(key(50,cmd).1 == .step(1) && key(50,cmd,.keyUp).0)
        Checks.check(key(48,cmd).1 == .application(1) && key(48,cmd,.keyUp).0)
        Checks.check(key(53,cmd).1 == .cancel && key(53,cmd,.keyUp).0)
        Checks.check(key(55,0,.flagsChanged).1 == nil && !filter.selecting)
        let keyboard = Keyboard(filter:filter)
        var commands = [KeyCommand]()
        keyboard.send = { commands.append($0) }
        Checks.check(!keyboard.route(.keyDown,48,cmd))
        keyboard.acceptApps = { true }
        keyboard.recording = true
        Checks.check(!keyboard.route(.keyDown,48,cmd))
        keyboard.recording = false
        keyboard.accept = { true }
        for code:UInt16 in [50,48,50] {
            Checks.check(keyboard.route(.keyDown,code,cmd) && keyboard.route(.keyUp,code,cmd))
        }
        Checks.check(!keyboard.route(.flagsChanged,55,0))
        Checks.check(commands == [.step(1),.application(1),.window(1),.finish])
    }

    static func checkApplications() {
        var prefs = Options()
        prefs.keyboard.enabled = true
        let legacy = try! JSONEncoder().encode(prefs)
        Checks.check(!String(decoding:legacy,as:UTF8.self).contains("switchApps"))
        let old = try! JSONDecoder().decode(Options.self,from:legacy)
        Checks.check(!old.switchesApps && old.keyboard.enabled && old.shortcut == Shortcut())
        Checks.check(old.appsWithWindowsOnly == nil)
        prefs.switchApps = true
        let saved = try! JSONDecoder().decode(Options.self,from:JSONEncoder().encode(prefs))
        Checks.check(saved.switchesApps && saved.applicationShortcut == .option)
        var configured = saved
        configured.appsWithWindowsOnly = true
        for shortcut in [AppShortcut.command,.off,.option] {
            configured.applicationShortcut = shortcut
            let data = try! JSONEncoder().encode(configured)
            let restored = try! JSONDecoder().decode(Options.self,from:data)
            Checks.check(restored.applicationShortcut == shortcut && restored.switchApps == nil)
            Checks.check(restored.appsWithWindowsOnly == true)
            Checks.check(restored.switchesApps == (shortcut != .off))
            configured.keyboard.enabled = false
            Checks.check(!configured.switchesApps && configured.applicationShortcut == shortcut)
            configured.keyboard.enabled = true
        }
        Checks.check(!ShortcutConflict.appSwitcherUnavailable(.command) && !ShortcutConflict.appSwitcherUnavailable(.off))
        prefs.keyboard.enabled = false
        Checks.check(!prefs.switchesApps && prefs.switchApps == true)
        prefs.keyboard.enabled = true
        prefs.excluded["Mail"] = [.keyboard]
        prefs.excluded["Finder"] = [.dock]
        let candidates = ["Notes","Mail","Finder","Terminal","Notes"].filter { prefs.allows(.keyboard,$0) }
        var recent = Recency<String>()
        for app in ["Terminal","Mail","Finder","Notes"] { recent.focus(app) }
        func start(_ delta:Int) -> ApplicationSelection {
            ApplicationSelection(running:candidates,recent:recent,active:"Notes",delta:delta)!
        }
        for running in [[], ["Notes"],["Notes","Notes"],["Terminal","Finder"]] {
            Checks.check(ApplicationSelection(running:running,recent:recent,active:"Notes",delta:1) == nil)
        }
        var apps = start(1)
        Checks.check(apps.order == ["Notes","Finder","Terminal"])
        Checks.check(apps.target == .application("Finder"))
        Checks.check(start(-1).target == .application("Terminal"))
        let ids = (1...4).map { WindowID(pid:77,token:UInt64($0)) }
        let stale = apps.revision
        apps.selectWindow(1)
        apps.selectWindow(1)
        Checks.check(apps.target == .waiting)
        apps.step(1)
        Checks.check(apps.target == .application("Terminal"))
        apps.step(-1)
        Checks.check(!apps.load(ids,revision:stale) && apps.windows == nil)
        apps.selectWindow(1)
        apps.selectWindow(1)
        Checks.check(apps.load(ids,revision:apps.revision))
        Checks.check(apps.target == .window(ids[1]))
        Checks.check(!apps.load([ids[3]],revision:apps.revision))
        apps.remove(ids[0])
        Checks.check(apps.target == .window(ids[1]))
        apps.remove(ids[1])
        Checks.check(apps.target == .unavailable)
        apps.selectWindow(1)
        Checks.check(apps.target == .window(ids[2]))
        apps.up()
        Checks.check(apps.target == .application("Finder"))
        apps.selectWindow(-1)
        Checks.check(apps.target == .window(ids[3]))
        apps.focus("Mail")
        Checks.check(apps.target == .window(ids[3]))
        apps.focus("Terminal")
        Checks.check(apps.windows == nil && !apps.inWindows)
        apps.forget("Finder")
        Checks.check(apps.order == ["Notes","Terminal"])
        Checks.check(apps.load([],revision:apps.revision))
        apps.selectWindow(1)
        Checks.check(apps.target == .unavailable)
        apps.up()
        Checks.check(apps.target == .application("Terminal"))
        // A late AX result must produce exactly the same selection as an
        // immediate one, for any sequence of forward and backward steps.
        for n in 1...8 {
            let list = (1...n).map { WindowID(pid:103,token:UInt64($0)) }
            for pattern in 0..<64 {
                var ready = start(1), slow = start(1)
                _ = ready.load(list,revision:ready.revision)
                for bit in 0..<6 {
                    let step = (pattern >> bit) & 1 == 0 ? 1 : -1
                    ready.selectWindow(step)
                    slow.selectWindow(step)
                }
                Checks.check(slow.target == .waiting)
                _ = slow.load(list,revision:slow.revision)
                Checks.check(ready.target == slow.target)
            }
        }
        let many = (0..<107).map { "app\($0)" }
        var large = ApplicationSelection(running:many,recent:Recency(),active:many[0],delta:-1)!
        for id in many {
            large.step(1)
            Checks.check(large.app == id)
            let bar = ApplicationBar(order:many,selected:id,width:620,inWindows:false,status:.loading) {
                .init(id:$0,name:$0,icon:nil)
            }!
            Checks.check(bar.selected.id == id && bar.items.count == 7 && bar.total == 107)
            Checks.check(bar.items.contains(where:{ $0.id == id }))
        }
        for width:CGFloat in [300,350,460,500,630,740,772,928,1080,1800] {
            for height:CGFloat in [228,280,320,407,760] {
                for level in 0...2 {
                    for images in [false,true] {
                        let space = CGSize(width:width,height:height)
                        let layout = PickerLayout(applications:Profile(size:level),available:space,images:images)
                        Checks.check(layout.size.width <= width && layout.size.height <= height)
                        Checks.check(layout.capacity >= 1 && (images || layout.style == .list))
                        let range = layout.visibleRange(selected:9,count:16)
                        Checks.check(range.contains(9) && range.count == layout.capacity)
                        if !layout.vertical {
                            let row = CGFloat(layout.capacity)*(layout.tile.width+8)-8
                            Checks.check(row <= layout.size.width-24)
                        }
                    }
                }
            }
        }
    }

    static func checkApplicationFlow() {
        let alt = Shortcut.option, cmd = Shortcut.command, shift = Shortcut.shift
        let running = ["Terminal","Finder","Mail","Notes"]
        let windows = (0...3).map { WindowID(pid:5,token:UInt64($0)) }
        var filter = KeyFilter()
        filter.applications = .option
        let keyboard = Keyboard(filter:filter)
        var selection: ApplicationSelection?
        var targets = [ApplicationSelection.Target]()
        var cancelCount = 0
        keyboard.acceptApps = { true }
        keyboard.send = { command in
            switch command {
            case .application(let step) where selection == nil:
                selection = ApplicationSelection(running:running,recent:Recency(),active:"Terminal",delta:step)
            case .finish:
                if let target = selection?.target { targets.append(target) }
                selection = nil
            case .cancel:
                cancelCount += 1
                selection = nil
            default: selection?.navigate(command)
            }
        }
        func press(_ code:UInt16,_ flags:UInt64) {
            Checks.check(keyboard.route(.keyDown,code,flags))
            Checks.check(keyboard.route(.keyUp,code,flags))
        }
        func release() {
            Checks.check(!keyboard.route(.flagsChanged,58,0))
            Checks.check(!keyboard.selecting)
        }
        keyboard.recording = true
        Checks.check(!keyboard.route(.keyDown,48,alt))
        keyboard.recording = false
        press(48,alt)
        release()
        Checks.check(targets == [.application("Finder")] && cancelCount == 0)
        press(48,alt)
        press(48,alt)
        press(123,alt)
        Checks.check(selection?.app == "Finder")
        press(50,alt|cmd)
        Checks.check(!keyboard.route(.flagsChanged,55,alt))
        press(124,alt)
        Checks.check(selection?.target == .waiting && keyboard.selecting)
        let revision = selection!.revision
        Checks.check(selection?.load(windows,revision:revision) == true)
        release()
        Checks.check(targets == [.application("Finder"),.window(windows[1])])
        press(48,alt|shift)
        Checks.check(selection?.app == "Notes")
        press(125,alt)
        press(126,alt)
        Checks.check(selection?.target == .application("Notes"))
        press(50,alt|cmd)
        press(48,alt|cmd)
        Checks.check(selection?.target == .application("Terminal"))
        press(53,alt)
        release()
        Checks.check(cancelCount == 1 && targets.count == 2 && selection == nil)
        press(48,alt)
        press(50,alt|cmd|shift)
        let stamp = selection!.revision
        Checks.check(selection?.load(windows,revision:stamp) == true)
        press(36,alt)
        release()
        Checks.check(targets.count == 3 && targets.last == .window(windows[3]))
        press(48,alt)
        Checks.check(!keyboard.route(.keyDown,48,cmd))
        release()
        Checks.check(cancelCount == 2 && targets.count == 3)
        keyboard.waitForWindow()
        Checks.check(!keyboard.route(.flagsChanged,55,0))
        Checks.check(keyboard.awaitingWindow)
        Checks.check(!keyboard.route(.keyDown,0,0))
        Checks.check(!keyboard.awaitingWindow)
        keyboard.waitForWindow()
        keyboard.stop()
        Checks.check(!keyboard.awaitingWindow)
    }

    @MainActor static func checkFocusBursts() async {
        var transition = FocusCheck(crossing:false)
        Checks.check(transition.sample(at:0.09,focused:true,canRestore:true) == .wait)
        Checks.check(transition.lastFocused && !transition.spaceChanged)
        transition.moved(at:0.18)
        Checks.check(!transition.lastFocused && transition.spaceChanged)
        Checks.check(transition.sample(at:0.26,focused:true,canRestore:true) == .wait)
        Checks.check(transition.sample(at:0.45,focused:false,canRestore:true) == .wait)
        Checks.check(transition.sample(at:0.85,focused:false,canRestore:false) == .wait)
        Checks.check(transition.sample(at:1.04,focused:false,canRestore:true) == .restore)
        Checks.check(transition.sample(at:1.25,focused:false,canRestore:true) == .wait)
        Checks.check(transition.sample(at:1.45,focused:true,canRestore:true) == .wait)
        Checks.check(transition.sample(at:1.65,focused:true,canRestore:true) == .success)
        var late = FocusCheck(crossing:true)
        Checks.check(late.sample(at:0.38,focused:true,canRestore:true) == .wait)
        late.moved(at:0.68)
        Checks.check(late.sample(at:0.78,focused:false,canRestore:true) == .wait)
        Checks.check(late.sample(at:1.12,focused:false,canRestore:false) == .wait)
        Checks.check(late.sample(at:2.2,focused:false,canRestore:true) == .wait)
        Checks.check(late.sample(at:2.7,focused:false,canRestore:true) == .failure)

        let observer = FocusObserver()
        let element = AXUIElementCreateApplication(getpid())
        var wiped = 0, events = [String]()
        observer.onDestroyed = { _ in wiped += 1 }
        observer.onChange = { events.append($0) }
        for _ in 0..<2000 { observer.notify(kAXUIElementDestroyedNotification,element) }
        observer.notify(kAXFocusedWindowChangedNotification,element)
        Checks.check(wiped == 2000 && events == [kAXFocusedWindowChangedNotification])
        try? await Task.sleep(nanoseconds:140_000_000)
        Checks.check(events == [kAXFocusedWindowChangedNotification,kAXUIElementDestroyedNotification])
        observer.notify(kAXUIElementDestroyedNotification,element)
        observer.stop()
        try? await Task.sleep(nanoseconds:140_000_000)
        Checks.check(wiped == 2001 && events.count == 2)
        var checks = 0
        let recorded = Catalog().record(.current,rescan:true,cancelled:{ checks += 1;return true })
        Checks.check(!recorded && checks == 1)
    }

    static func checkQueuedInput() {
        var filter = KeyFilter()
        filter.applications = .option
        let keyboard = Keyboard(filter:filter)
        keyboard.acceptApps = { true }
        keyboard.accept = { true }
        var events = [KeyCommand]()
        keyboard.send = { [weak keyboard] event in
            events.append(event)
            if event == .finish || event == .cancel { keyboard?.resetSelection() }
        }
        func press(_ code:UInt16,_ flags:UInt64) {
            Checks.check(keyboard.route(.keyDown,code,flags,deferred:true))
            Checks.check(keyboard.route(.keyUp,code,flags,deferred:true))
        }
        func drain() {
            var ready = false
            DispatchQueue.main.async { ready = true }
            let deadline = Date(timeIntervalSinceNow:0.5)
            while !ready && Date() < deadline {
                _ = RunLoop.main.run(mode:.default,before:deadline)
            }
            Checks.check(ready)
        }
        for end:UInt16 in [58,53,36] {
            for next:UInt16 in [48,50] {
                events.removeAll()
                press(48,Shortcut.option)
                if end == 58 { _ = keyboard.route(.flagsChanged,58,0,deferred:true) }
                else { press(end,Shortcut.option) }
                press(next,next == 48 ? Shortcut.option : Shortcut.command)
                drain()
                Checks.check(keyboard.selecting)
                Checks.check(events == [.application(1),end == 53 ? .cancel:.finish,next == 48 ? .application(1):.step(1)])
                _ = keyboard.route(.flagsChanged,58,0,deferred:true)
                drain()
                Checks.check(!keyboard.selecting && events.count == 4 && events.last == .finish)
            }
        }
        keyboard.send = { [weak keyboard] event in
            if event == .finish { keyboard?.waitForWindow() }
        }
        press(48,Shortcut.option)
        _ = keyboard.route(.flagsChanged,58,0,deferred:true)
        Checks.check(!keyboard.route(.keyDown,0,0,deferred:true))
        drain()
        Checks.check(!keyboard.awaitingWindow)
        // The timed-out tap must not deliver the queued selection on recovery.
        keyboard.send = { events.append($0) }
        events.removeAll()
        press(50,Shortcut.command)
        keyboard.interrupted(.tapDisabledByTimeout)
        drain()
        Checks.check(events == [.cancel] && !keyboard.selecting && !keyboard.awaitingWindow)
        events.removeAll()
        press(50,Shortcut.command)
        keyboard.interrupted(.tapDisabledByTimeout)
        keyboard.stop()
        drain()
        Checks.check(events.isEmpty && !keyboard.enabled)
        var failures = 0
        keyboard.failed = { failures += 1 }
        keyboard.interrupted(.tapDisabledByUserInput)
        keyboard.recoverTimeout()
        Checks.check(failures == 1 && !keyboard.enabled && events == [.cancel])
        keyboard.stop()
    }

    // Stand-ins receive the same activation requests as a running application
    // without interacting with other processes or the real keyboard.
    final class SampleApp:NSRunningApplication, @unchecked Sendable {
        let id:String
        let pid:pid_t
        var policy = NSApplication.ActivationPolicy.regular
        var testTerminated = false
        var testHidden = false
        var testActive = false
        var events = [String]()

        init(_ id:String,_ pid:pid_t) { self.id = id;self.pid = pid;super.init() }
        override var bundleIdentifier:String? { id }
        override var localizedName:String? { id }
        override var processIdentifier:pid_t { pid }
        override var isTerminated:Bool { testTerminated }
        override var isActive:Bool { testActive }
        override var isHidden:Bool { testHidden }
        override var activationPolicy:NSApplication.ActivationPolicy { policy }
        override func isEqual(_ object:Any?) -> Bool { (object as? SampleApp)?.pid == pid }
        override var hash:Int { Int(pid) }
        override func unhide() -> Bool { events.append("unhide");testHidden = false;return true }
        override func activate(options:NSApplication.ActivationOptions = []) -> Bool {
            events.append("activate")
            testActive = true
            return true
        }
    }

    static func checkHistory() {
        checkWindowFilter()
        let editor = SampleApp("Editor",-1), finder = SampleApp("Finder",-2), mail = SampleApp("Mail",-3)
        let agent = SampleApp("Menu",-4), own = SampleApp("StageLeft",getpid())
        let secret = SampleApp("Secret",-5), stopped = SampleApp("Stopped",-6), second = SampleApp("Mail",-7)
        editor.testActive = true
        agent.policy = .accessory
        stopped.testTerminated = true
        finder.testHidden = true
        let processes = [editor,mail,secret,agent,stopped,finder,own,second]
        var probes = 0
        let cancelled = Catalog().scan(finder,forPicker:.strip,cancelled:{ probes += 1;return true })
        Checks.check(probes == 1 && cancelled.windows.isEmpty && cancelled.current == nil)
        var prefs = Options()
        prefs.keyboard.enabled = true
        prefs.excluded["Secret"] = [.keyboard]
        prefs.excluded["Finder"] = [.dock]
        var history = ApplicationHistory()
        history.refresh(active:editor,options:prefs,enabled:true,runningApps:processes)
        Checks.check(history.apps.isEmpty)
        prefs.switchApps = true
        history.refresh(active:editor,options:prefs,enabled:true,runningApps:processes)
        Checks.check(history.apps.count == 3 && !history.accepts("Secret") && history.accepts("Editor"))
        Checks.check(history.apps["Mail"] === mail)
        let token = history.seed
        history.seedOrder([-5,-4,-1,-2,-2,-7,-3],token:token)
        var selection = history.selection(active:"Editor",delta:1)!
        Checks.check(selection.order == ["Editor","Finder","Mail"])
        let pending = selection.revision
        selection.navigate(.application(1))
        selection.navigate(.arrow(123))
        Checks.check(!selection.load([WindowID(pid:-7,token:1)],revision:pending))
        Checks.check(processes.allSatisfy { $0.events.isEmpty })
        Checks.check(selection.target == .application("Finder"))
        Checks.check(history.activate(selection.app))
        Checks.check(finder.events == ["unhide","activate"] && mail.events.isEmpty)
        editor.testActive = false
        history.refresh(active:finder,options:prefs,enabled:true,runningApps:processes)
        Checks.check(history.selection(active:"Finder",delta:1)?.target == .application("Editor"))
        finder.testActive = false
        second.testActive = true
        history.refresh(active:second,options:prefs,enabled:true,runningApps:processes)
        second.testActive = false
        editor.testActive = true
        history.refresh(active:editor,options:prefs,enabled:true,runningApps:processes)
        Checks.check(history.apps["Mail"] === second)
        Checks.check(history.selection(active:"Editor",delta:1)?.target == .application("Mail"))
        second.testTerminated = true
        Checks.check(!history.activate("Mail") && mail.events.isEmpty)
        prefs.excluded["Mail"] = [.keyboard]
        history.refresh(active:editor,options:prefs,enabled:true,runningApps:processes)
        Checks.check(history.selection(active:"Editor",delta:1)?.target == .application("Finder"))
        Checks.check(!history.activate("Secret") && secret.events.isEmpty)
        history.refresh(active:editor,options:prefs,enabled:false,runningApps:processes)
        Checks.check(history.apps.isEmpty && history.seed != token && !history.activate("Editor"))
        prefs.excluded = [:]
        history.refresh(active:editor,options:prefs,enabled:true,runningApps:processes)
        history.seedOrder([-2,-1,-3],token:token)
        Checks.check(history.selection(active:"Editor",delta:1)?.target == .application("Mail"))
    }

    static func checkWindowFilter() {
        let editor = SampleApp("Editor",-1), finder = SampleApp("Finder",-2)
        let mail = SampleApp("Mail",-3), second = SampleApp("Mail",-4), secret = SampleApp("Secret",-5)
        mail.testHidden = true
        let owners = [editor,finder,mail,second,secret]
        var counts:[pid_t:Int] = [-1:1,-2:0,-3:0,-4:1,-5:1]
        func count(_ app:NSRunningApplication) -> Int? { counts[app.processIdentifier] }
        var options = Options()
        options.keyboard.enabled = true
        options.applicationShortcut = .command
        options.excluded = ["Secret":[.keyboard],"Finder":[.dock]]
        options.appsWithWindowsOnly = true
        var history = ApplicationHistory()
        func refresh(_ front:SampleApp) {
            history.refresh(active:front,options:options,enabled:true,runningApps:owners)
        }
        refresh(finder)
        refresh(editor)
        history.seedOrder([-2,-1,-3],token:history.seed)
        Checks.check(history.windowCandidates.count == 4 && !history.windowCandidates.contains(secret))
        Checks.check(history.accepts("Editor",count:count) && !history.accepts("Secret",count:count))
        let current = history.selection(active:"Editor",delta:1,count:count)
        Checks.check(current?.order == ["Editor","Mail"] && current?.app == "Mail")
        Checks.check(history.apps["Mail"] === second)
        counts[-2] = 1
        Checks.check(current?.order == ["Editor","Mail"])
        Checks.check(history.selection(active:"Editor",delta:1,count:count)?.app == "Finder")
        counts[-2] = 0
        refresh(finder)
        Checks.check(history.accepts("Finder",count:count))
        Checks.check(history.selection(active:"Finder",delta:1,count:count)?.app == "Editor")
        Checks.check(history.selection(active:"Finder",delta:-1,count:count)?.app == "Mail")
        counts[-4] = 0
        Checks.check(history.selection(active:"Finder",delta:-1,count:count)?.order == ["Editor"])
        refresh(editor)
        Checks.check(!history.accepts("Editor",count:count))
        Checks.check(history.selection(active:"Editor",delta:1,count:count) == nil)
        // A missing AX reply must not be interpreted as a closed window.
        counts[-3] = nil
        Checks.check(history.selection(active:"Editor",delta:1,count:count)?.app == "Mail")
        Checks.check(history.apps["Mail"] === mail)
        counts[-4] = 1
        Checks.check(history.selection(active:"Editor",delta:-1,count:count)?.app == "Mail")
        Checks.check(history.apps["Mail"] === second)
        options.appsWithWindowsOnly = false
        refresh(editor)
        Checks.check(history.windowCandidates.isEmpty)
        Checks.check(history.selection(active:"Editor",delta:1,count:count)?.app == "Finder")
        options.appsWithWindowsOnly = true
        options.applicationShortcut = .off
        refresh(editor)
        Checks.check(history.windowCandidates.isEmpty && history.apps.isEmpty)
        Checks.check(owners.allSatisfy { $0.events.isEmpty })
    }

    // Never use a real network or the user's preferences during tests.
    @MainActor static func checkUpdates() async {
        let newer = Release("v0.10.0")!
        Checks.check(newer.isNewer(than:"0.9.9") && !newer.isNewer(than:"0.10"))
        Checks.check(!newer.isNewer(than:"1.0") && !newer.isNewer(than:""))
        for tag in ["","v","1..3","0.2.2-beta","+5","1.0/../","1.02","1.2.","1.2.3.4",
                    "2.0?ref=test","1.2%2F3","１.０","1.2.3456789012"] {
            Checks.check(Release(tag) == nil)
        }
        func followed(_ location:String?,status:Int = 302,url:URL = GitHubReleases.endpoint) -> Release? {
            guard let http = HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/2",
                                             headerFields:location.map { ["Location":$0] })
            else { return nil }
            return try? GitHubReleases.release(from:http)
        }
        let location = "https://github.com/rayout/stageleft/releases/tag/v0.10.0"
        Checks.check(followed(location) == newer && followed(location,status:307) == newer)
        Checks.check(followed(nil) == nil && followed(location,status:200) == nil)
        Checks.check(followed(location,status:403) == nil && followed(location,status:500) == nil)
        Checks.check(followed(location,url:newer.page) == nil)
        for invalid in [location + "-beta",location + "?foo",location + "/","/tag/v0.10.0",
                        location.replacingOccurrences(of:"rayout/stageleft",with:"other/project"),
                        location.replacingOccurrences(of:"https://",with:"http://"),
                        location.replacingOccurrences(of:"github.com",with:"github.com.invalid")] {
            Checks.check(followed(invalid) == nil)
        }
        let now = Date()
        Checks.check(UpdateChecker.delay(since:nil,now:now) == 0)
        Checks.check(UpdateChecker.delay(since:now.addingTimeInterval(-86399),now:now) == 1)
        Checks.check(UpdateChecker.delay(since:now.addingTimeInterval(-86400),now:now) == 0)
        Checks.check(UpdateChecker.delay(since:now.addingTimeInterval(3600),now:now) == 0)

        let suite = "local.stageleft.release-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        var requests = 0
        var response:Release? = newer
        func checker(_ installed:String = "0.2.2") -> UpdateChecker {
            UpdateChecker(defaults:defaults,installed:installed,fetchNotes:{ _ in throw URLError(.fileDoesNotExist) }) {
                requests += 1
                guard let response else { throw URLError(.notConnectedToInternet) }
                return response
            }
        }
        func finish(_ checker:UpdateChecker) async {
            for _ in 0..<100 where checker.status == .checking {
                try? await Task.sleep(for:.milliseconds(5))
            }
            Checks.check(checker.status != .checking)
        }
        let first = checker()
        var badges = [Bool]()
        first.badgeChanged = { [weak first] in badges.append(first?.unread == true) }
        first.start()
        Checks.check(!first.automatic && requests == 0 && first.status == .idle && !first.unread)
        first.setAutomatic(true)
        first.checkNow()
        await finish(first)
        Checks.check(requests == 1 && first.available == newer && first.unread && first.lastChecked != nil)
        Checks.check(badges == [true])
        let reopened = checker()
        reopened.start()
        Checks.check(reopened.automatic && reopened.unread && reopened.available == newer && requests == 1)
        let model = SettingsModel(Preferences(defaults:defaults),updates:reopened)
        model.page = .updates
        model.prefs.value.onboarded = true
        model.acknowledgeUpdateIfVisible()
        Checks.check(reopened.unread)
        first.markSeen()
        reopened.markSeen()
        Checks.check(!reopened.unread && checker().available == newer && !checker().unread && badges == [true,false])
        reopened.checkNow()
        await finish(reopened)
        Checks.check(requests == 2 && !reopened.unread)
        response = Release("v1.0.0")
        reopened.checkNow()
        await finish(reopened)
        Checks.check(reopened.unread && reopened.available == response)
        Checks.check(checker("1.0.0").available == nil && !checker("1.0.0").unread)
        reopened.setAutomatic(false)
        Checks.check(!checker().automatic)
        let last = reopened.lastChecked
        response = nil
        reopened.checkNow()
        await finish(reopened)
        Checks.check(reopened.status == .failed && reopened.lastChecked == last && reopened.available?.version == "1.0.0")
        response = Release("v0.2.2")
        reopened.checkNow()
        await finish(reopened)
        Checks.check(reopened.status == .current && !reopened.unread && reopened.available == nil)
        defaults.set(now.addingTimeInterval(-90_000),forKey:"releaseAttempt")
        let cancelling = checker()
        response = newer
        cancelling.setAutomatic(true)
        Checks.check(cancelling.status == .checking)
        cancelling.setAutomatic(false)
        await Task.yield()
        Checks.check(cancelling.status != .checking && checker().available == nil && requests == 5)
        await checkReleaseNotes()
    }

    @MainActor static func checkReleaseNotes() async {
        let suite = "local.stageleft.notes." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        defer { prefs.language = .system }
        let contents = try! Data(contentsOf:URL(fileURLWithPath:"App/WhatsNew.json"))
        let metadata = NSDictionary(contentsOfFile:"App/Info.plist")!
        let version = metadata["CFBundleShortVersionString"] as! String
        let release = Release("v"+version)!
        guard let valid = ReleaseNotes.decode(contents,for:release) else {
            fatalError("Provide short matching English and Russian notes in App/WhatsNew.json for "+version)
        }
        Checks.check(release.notesURL.absoluteString == "https://raw.githubusercontent.com/rayout/stageleft/v\(version)/App/WhatsNew.json")
        Checks.check(ReleaseNotes.decode(contents,for:Release("900.0")!) == nil)
        Checks.check(ReleaseNotes.decode(Data(repeating:32,count:ReleaseNotes.maxBytes+1),for:release) == nil)
        Checks.check(ReleaseNotes.decode(Data("<html>".utf8),for:release) == nil)
        for invalid in [[],[""],["a","a"],["a","b","c","d"],["line\nwrap"],[" padded"],
                        ["a\u{202E}b"],[String(repeating:"А",count:136)]] {
            let copy = ReleaseNotes.Copy(summary:"Version",items:invalid)
            let data = try! JSONEncoder().encode(ReleaseNotes(version:version,ru:copy,en:copy))
            Checks.check(ReleaseNotes.decode(data,for:release) == nil)
        }
        let other = ReleaseNotes.Copy(summary:"Version",items:valid.en.items.count == 1 ? ["one","two"]:["one"])
        let mismatch = ReleaseNotes(version:version,ru:valid.ru,en:other)
        Checks.check(ReleaseNotes.decode(try! JSONEncoder().encode(mismatch),for:release) == nil)

        var target:Release? = release
        var calls = 0
        func make(_ installed:String = "0.0.1") -> UpdateChecker {
            UpdateChecker(defaults:defaults,installed:installed,fetchNotes:{ requested in
                calls += 1
                if requested == release { return contents }
                throw URLError(.notConnectedToInternet)
            },fetch:{
                guard let target else { throw URLError(.timedOut) }
                return target
            })
        }
        func check(_ updater:UpdateChecker) async {
            updater.checkNow()
            updater.checkNow()
            for _ in 0..<100 where updater.status == .checking { try? await Task.sleep(for:.milliseconds(5)) }
            Checks.check(updater.status != .checking)
        }
        let updater = make()
        Checks.check(calls == 0 && updater.notes == nil)
        await check(updater)
        Checks.check(updater.unread && updater.available == release && updater.notes == valid && calls == 1)
        prefs.language = .ru
        Checks.check(updater.notes?.localized == valid.ru)
        prefs.language = .en
        Checks.check(updater.notes?.localized == valid.en)
        prefs.language = .system
        Checks.check(updater.notes?.localized == (InterfaceLanguage.system.resolved() == .ru ? valid.ru:valid.en))
        updater.markSeen()
        let restored = make()
        Checks.check(!restored.unread && restored.notes == valid && calls == 1)
        await check(restored)
        Checks.check(calls == 1 && restored.notes == valid)
        target = nil
        await check(restored)
        Checks.check(restored.status == .failed && restored.available == release && restored.notes == valid)
        Checks.check(make(version).notes == nil)
        target = Release("v900.0")
        await check(restored)
        Checks.check(restored.status == .available && restored.available == target && restored.notes == nil && calls == 2)
        Checks.check(make().notes == nil && defaults.data(forKey:UpdateChecker.notesKey) == nil)
        target = release
        let current = make(version)
        await check(current)
        Checks.check(current.status == .current && calls == 2 && current.notes == nil)

        // A cancelled optional request must not overwrite a newer check.
        defaults.removeObject(forKey:"releaseAttempt")
        var started = false
        let pending = UpdateChecker(defaults:defaults,installed:"0.0.1",fetchNotes:{ _ in
            started = true
            try? await Task.sleep(for:.seconds(1))
            return contents
        },fetch:{ release })
        pending.setAutomatic(true)
        for _ in 0..<100 where !started { try? await Task.sleep(for:.milliseconds(2)) }
        Checks.check(started && pending.status == .checking)
        pending.setAutomatic(false)
        await Task.yield()
        Checks.check(pending.notes == nil && defaults.data(forKey:UpdateChecker.notesKey) == nil)
    }

    static func checkLanguage() {
        let system = InterfaceLanguage.system
        Checks.check(system.resolved(preferred:[]) == .en)
        Checks.check(system.resolved(preferred:["de-DE","fr-FR"]) == .en)
        Checks.check(system.resolved(preferred:["ru-RU","en-US"]) == .ru)
        Checks.check(system.resolved(preferred:["de","ru-Cyrl-KZ","en"]) == .ru)
        Checks.check(system.resolved(preferred:["en-GB","ru"]) == .en)
        Checks.check(InterfaceLanguage.en.resolved(preferred:["ru"]) == .en)
        Checks.check(InterfaceLanguage.ru.resolved(preferred:["en"]) == .ru)

        let suite = "local.stageleft.language.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let appleLanguages = defaults.stringArray(forKey:"AppleLanguages")
        var old = Options()
        old.onboarded = true
        old.keyboard.enabled = true
        old.applicationShortcut = .option
        old.rememberPreviews = true
        old.preloadAtLaunch = true
        old.excluded["com.example.editor"] = [.dock]
        old.shortcut = Shortcut(key:49,modifiers:Shortcut.control,label:"Пробел")
        let data = try! JSONEncoder().encode(old)
        defaults.set(data,forKey:Preferences.key)
        let prefs = Preferences(defaults:defaults)
        Checks.check(prefs.language == .system && prefs.value == old)
        Checks.check(InterfaceLanguage.current == system.resolved())
        var reconfigurations = 0, changes = 0
        prefs.changed = { reconfigurations += 1 }
        prefs.languageChanged = { changes += 1 }
        let warning = AppNotice("Нет доступа","Access needed")
        let card = Card(id:WindowID(pid:1,token:1),title:"Test",status:"",current:false)
        prefs.language = .en
        Checks.check(InterfaceLanguage.locale.language.languageCode?.identifier == "en")
        Checks.check(SectionID.general.title == "General" && InterfaceLanguage.system.title == "Use macOS language")
        Checks.check(warning.description == "Access needed" && card.previewNote == "Preview unavailable")
        Checks.check(old.shortcut.display.hasSuffix("Space"))
        Checks.check(Preferences(defaults:defaults).language == .en)
        prefs.language = .ru
        prefs.language = .ru
        prefs.refreshSystemLanguage()
        Checks.check(InterfaceLanguage.locale.language.languageCode?.identifier == "ru")
        Checks.check(changes == 2 && reconfigurations == 0)
        Checks.check(SectionID.general.title == "Основные" && InterfaceLanguage.system.title == "Как в macOS")
        Checks.check(warning.description == "Нет доступа" && card.previewNote == "Снимок недоступен")
        Checks.check(old.shortcut.display.hasSuffix("Пробел"))
        Checks.check(InterfaceLanguage.en.title == "English" && InterfaceLanguage.ru.title == "Русский")
        Checks.check(Preferences(defaults:defaults).language == .ru)
        prefs.language = .system
        Checks.check(changes == 3 && reconfigurations == 0)
        Checks.check(defaults.object(forKey:Preferences.languageKey) == nil)
        Checks.check(InterfaceLanguage.current == system.resolved())
        Checks.check(Preferences(defaults:defaults).language == .system)
        defaults.set("unknown",forKey:Preferences.languageKey)
        let fallback = Preferences(defaults:defaults)
        Checks.check(fallback.language == .system && fallback.value == old)
        Checks.check(defaults.data(forKey:Preferences.key) == data)
        Checks.check(defaults.stringArray(forKey:"AppleLanguages") == appleLanguages)
    }

    static func checkAccessRecovery() {
        var options = Options()
        var state = AccessState()
        Checks.check(state.recovery(for:options) == (false,false))
        options.onboarded = true
        Checks.check(state.recovery(for:options) == (true,true))
        options.setPreviews(false)
        Checks.check(state.recovery(for:options) == (true,false))
        options.setPreviews(true)
        state.control = true
        state.finder = .allowed
        state.dock = .refused
        Checks.check(state.recovery(for:options) == (false,true))
        state.images = true
        Checks.check(state.recovery(for:options) == (false,false))
        state.dock = .unavailable
        Checks.check(state.recovery(for:options) == (false,false))
        state.dock = .allowed
        Checks.check(state.recovery(for:options) == (false,false))
        options.dock.enabled = false
        options.keyboard.enabled = false
        Checks.check(AccessState().recovery(for:options) == (false,false))
    }

    @MainActor static func main() async {
        if CommandLine.arguments.contains("--keyboard") {
            checkQueuedInput()
            checkHistory()
            checkApplications()
            checkApplicationKeys()
            checkApplicationFlow()
            await checkFocusBursts()
            print("Keyboard checks:",Checks.count)
            return
        }
        if CommandLine.arguments.contains("--updates") {
            await checkUpdates()
            print("Release checks:",Checks.count)
            return
        }
        if CommandLine.arguments.contains("--language") {
            checkLanguage()
            print("Language checks:",Checks.count,InterfaceLanguage.current.rawValue)
            return
        }
        checkAccessRecovery()
        if CommandLine.arguments.contains("--access-recovery") { print("Recovery checks:",Checks.count);return }
        checkLanguage()
        checkQueuedInput()
        checkHistory()
        checkApplicationFlow()
        checkApplicationKeys()
        await checkFocusBursts()
        checkApplications()
        checkDockTransit()
        checkPeek()
        checkPreviewPolicy()
        checkFrames()
        var recent = Recency<String>()
        for key in ["C","B","A"] { recent.focus(key) }
        var selection = Selection(recent.sorted(["C","A","B"],active:"A"),current:"A")
        selection.step(1)
        Checks.check(selection.chosen == "B")
        selection.step(1)
        Checks.check(selection.chosen == "C")
        Checks.check(selection.finish() == "C")
        Checks.check(selection.finish() == nil)
        Checks.check(recent.latest == ["A","B","C"])
        recent.focus("B")
        Checks.check(recent.sorted(["A","B","C"],active:"B") == ["B","A","C"])
        recent.removeAll { $0 == "B" }
        Checks.check(recent.latest == ["A","C"])
        var back = Selection(["A","B","C"],current:"A")
        back.step(-1)
        Checks.check(back.chosen == "C")
        back.remove("C")
        Checks.check(back.chosen == nil)
        back.step(1)
        Checks.check(back.chosen == "A")
        back.cancel()
        Checks.check(back.finish() == nil)
        var empty = Selection([Int](),current:nil)
        empty.step(-1)
        Checks.check(empty.finish() == nil)
        var none = Selection(["C"],current:nil)
        none.step(1)
        Checks.check(none.finish() == "C")
        var lost = Selection([1,2],current:1)
        lost.step(1)
        lost.remove(2)
        Checks.check(lost.finish() == nil)
        for t in [149,150,151] {
            Checks.check(Navigation.shouldReveal(heldMS:Double(t),delay:150,steps:1) == (t >= 150))
        }
        Checks.check(Navigation.shouldReveal(heldMS:5,delay:150,steps:2))
        Checks.check(Navigation.index(from:1,key:126,count:8,columns:3) == 7)
        Checks.check(Navigation.index(from:5,key:125,count:8,columns:3) == 2)
        var filter = KeyFilter()
        func key(_ n:UInt16=50,_ type:CGEventType = .keyDown,_ flags:UInt64=Shortcut.command, repeatKey:Bool=false, eligible:Bool=true) -> (Bool,KeyCommand?) {
            filter.handle(type:type,key:n,flags:flags,repeatKey:repeatKey,eligible:eligible)
        }
        Checks.check(!key(eligible:false).0)
        Checks.check(!key(48).0)
        Checks.check(key().0)
        Checks.check(key(repeatKey:true).1 == nil)
        Checks.check(key(50,.keyUp).0)
        if case .step(-1)? = key(50,.keyDown,Shortcut.command | Shortcut.shift).1 {} else { fatalError("shift") }
        Checks.check(key(56,.flagsChanged,Shortcut.command).1 == nil)
        if case .finish? = key(55,.flagsChanged,0).1 {} else { fatalError("release") }
        Checks.check(!filter.selecting)
        Checks.check(key().0)
        filter.cancel()
        Checks.check(key(55,.flagsChanged,0).1 == nil)
        Checks.check(key(50,.keyUp).0)
        Checks.check(key().0)
        Checks.check(key(53).0)
        Checks.check(key(55,.flagsChanged,0).1 == nil)
        Checks.check(key().0)
        Checks.check(!key(48).0 && !filter.selecting)
        Checks.check(key().0)
        Checks.check(key(36).0 && !filter.selecting)
        Checks.check(!Shortcut(key:48).valid)
        Checks.check(!Shortcut(key:20,modifiers:0).valid)
        Checks.check(ShortcutConflict.unavailable(Shortcut(key:48)))
        Checks.check(ShortcutConflict.unavailable(Shortcut(key:8,label:"C")))
        Checks.check(!ShortcutConflict.unavailable(Shortcut()))
        Checks.check(!Shortcut(key:50,modifiers:Shortcut.shift | Shortcut.option).valid)
        Checks.check(Shortcut().matches(50,Shortcut.command | Shortcut.shift))
        Checks.check(!Shortcut().matches(50,Shortcut.command | Shortcut.control))
        var features = Options()
        features.onboarded = true
        features.keyboard.enabled = true
        var permission = AccessState(control:true,keyboard:true)
        // A registered event tap and per-request authorization alone cannot
        // retrieve any windows.
        Checks.check(permission.availability(for:features) == .needsAccess)
        Checks.check(permission.missingTargets(for:features) == ["com.apple.finder","com.apple.dock"])
        var firstRun = Options()
        let selectedApps = ["example.editor","example.editor","com.apple.dock"]
        Checks.check(firstRun.requestsImages && !firstRun.usesImages)
        firstRun.setPreviews(false)
        Checks.check(!firstRun.requestsImages && firstRun.keyboard.style == .list && firstRun.dock.style == .list)
        Checks.check(permission.requestTargets(for:firstRun,selected:selectedApps) == ["example.editor","com.apple.dock"])
        firstRun.dock.enabled = false
        Checks.check(permission.requestTargets(for:firstRun,selected:selectedApps).isEmpty)
        firstRun.keyboard.enabled = true
        firstRun.onboarded = true
        firstRun.rememberPreviews = true
        firstRun.preloadAtLaunch = true
        Checks.check(!firstRun.usesImages && !firstRun.rememberAllowed("example.editor") && !firstRun.preloadAllowed("example.editor"))
        Checks.check(permission.requestTargets(for:firstRun,selected:selectedApps) == ["example.editor"])
        Checks.check(permission.requestTargets(for:firstRun) == ["com.apple.finder"])
        Checks.check(AccessState(otherTarget:true).missingTargets(for:firstRun).isEmpty)
        Checks.check(AccessState(finder:.unavailable).requestTargets(for:firstRun).isEmpty)
        firstRun.dock.style = .fan
        firstRun.setPreviews(true)
        Checks.check(firstRun.usesImages && firstRun.keyboard.style == .strip && firstRun.dock.style == .fan)
        firstRun.setPreviews(false)
        Checks.check(!firstRun.requestsImages && firstRun.keyboard.style == .list && firstRun.dock.style == .fan)
        Checks.check(try! JSONDecoder().decode(Options.self,from:JSONEncoder().encode(firstRun)) == firstRun)
        permission.finder = .allowed
        Checks.check(permission.availability(for:features) == .partial)
        Checks.check(permission.missingTargets(for:features) == ["com.apple.dock"])
        features.dock.enabled = false
        Checks.check(permission.availability(for:features) == .ready)
        Checks.check(permission.missingTargets(for:features).isEmpty)
        permission.keyboard = false
        Checks.check(permission.availability(for:features) == .needsAccess)
        features.onboarded = false
        Checks.check(permission.availability(for:features) == .ready)
        features.onboarded = true
        features.dock.enabled = true
        permission.dock = .allowed
        Checks.check(permission.availability(for:features) == .partial)
        permission.finder = .missing
        Checks.check(permission.missingTargets(for:features) == ["com.apple.finder"])
        permission.otherTarget = true
        Checks.check(permission.missingTargets(for:features).isEmpty)
        features.keyboard.enabled = false
        Checks.check(permission.availability(for:features) == .ready)
        features.dock.enabled = false
        Checks.check(permission.availability(for:features) == .disabled)
        Checks.check(AccessState().missingTargets(for:features).isEmpty)
        features.dock.enabled = true
        Checks.check(AccessState(dock:.allowed,full:true).availability(for:features) == .ready)
        Checks.check(Access.Readiness.check(trusted:false) { fatalError("must not query unapproved target") } == .missing)
        Checks.check(Access.Readiness.check(trusted:true) { .success } == .allowed)
        Checks.check(Access.Readiness.check(trusted:true) { .cannotComplete } == .unavailable)
        Checks.check(Access.Readiness.check(trusted:true) { .invalidUIElement } == .unavailable)
        let refused = Access.Readiness.check(trusted:true) { .apiDisabled }
        Checks.check(refused == .refused)
        var partial = AccessState(control:true,finder:.allowed,dock:refused,images:true,keyboard:true)
        Checks.check(partial.missingTargets(for:features) == ["com.apple.dock"])
        Checks.check(partial.availability(for:features) == .needsAccess)
        features.keyboard.enabled = true
        Checks.check(partial.availability(for:features) == .partial)
        partial.dock = .unavailable
        Checks.check(partial.availability(for:features) == .partial)
        partial.full = true
        Checks.check(partial.availability(for:features) == .partial)
        partial.dock = .allowed
        Checks.check(partial.availability(for:features) == .ready)
        partial.dock = .refused
        features.dock.enabled = false
        Checks.check(partial.availability(for:features) == .ready)
        Checks.check(partial.missingTargets(for:features).isEmpty)
        let small = Thumbnails.configuration(for:CGSize(width:95,height:99),pixels:550)
        Checks.check(small.scalesToFit && small.preservesAspectRatio)
        Checks.check(small.height == 550 && small.width == 527)
        Checks.check(!small.capturesAudio && !small.showsCursor && small.ignoreShadowsSingleWindow)
        let regular = Thumbnails.configuration(for:CGSize(width:983,height:630),pixels:550)
        Checks.check(regular.width == 550 && regular.height == 352)
        func scError(_ code:SCStreamError.Code) -> NSError {
            NSError(domain:SCStreamErrorDomain,code:code.rawValue)
        }
        Checks.check(Thumbnails.retryable(scError(.internalError)))
        Checks.check(Thumbnails.retryable(scError(.noWindowList)))
        Checks.check(!Thumbnails.retryable(scError(.userDeclined)))
        Checks.check(!Thumbnails.retryable(scError(.missingEntitlements)))
        Checks.check(!Thumbnails.retryable(scError(.userStopped)))
        Checks.check(!Thumbnails.retryable(CancellationError()))
        var opt = Options()
        opt.excluded["test"] = [.keyboard]
        opt.keyboard.enabled = true
        opt.dock.style = .fan
        opt.keyboard.style = .strip
        opt.opacity = 0.1
        opt.normalize()
        Checks.check(opt.opacity == 0.65)
        Checks.check(opt.allows(.dock,"test") && !opt.allows(.keyboard,"test"))
        let data = try! JSONEncoder().encode(opt)
        let copy = try! JSONDecoder().decode(Options.self,from:data)
        Checks.check(copy == opt)
        let bounds = CGRect(x:50,y:60,width:800,height:700)
        let plain = "Web — Яндекс Браузер"
        let spaced = "Web — Яндекс\u{00a0}Браузер"
        let numbered = ["1: A","2: "+plain]
        Checks.check(WindowMenu.numberedTitles(menu:numbered,windows:[spaced]) == ["2: "+spaced])
        Checks.check(WindowMenu.numberedTitles(menu:numbered,windows:[spaced,"A"]) == ["2: "+spaced,"1: A"])
        Checks.check(WindowMenu.numberedTitles(menu:numbered,windows:[plain,spaced]) == [plain,spaced])
        Checks.check(WindowMenu.numberedTitles(menu:numbered,windows:["1: A","A"]) == ["1: A","A"])
        Checks.check(WindowMenu.numberedTitles(menu:["1: A","2: A"],windows:["A"]) == ["A"])
        Checks.check(WindowMenu.numberedTitles(menu:["1: A","3: B"],windows:["A"]) == ["A"])
        Checks.check(WindowMenu.numberedTitles(menu:["1: A"],windows:["A"]) == ["A"])
        Checks.check(WindowMenu.numberedTitles(menu:["A","2: B"],windows:["B"]) == ["B"])
        Checks.check(WindowMenu.pairedTitles(menu:[plain],windows:[spaced]) == [spaced])
        Checks.check(WindowMenu.pairedTitles(menu:[spaced],windows:[plain]) == [plain])
        Checks.check(WindowMenu.pairedTitles(menu:[plain,spaced],windows:[spaced]) == [plain,spaced])
        Checks.check(WindowMenu.pairedTitles(menu:[plain],windows:[spaced,plain]) == [plain])
        Checks.check(WindowMenu.pairedTitles(menu:[plain,plain],windows:[spaced]) == [plain,plain])
        Checks.check(WindowMenu.pairedTitles(menu:["A  B"],windows:["A B"]) == ["A  B"])
        Checks.check(WindowMenu.pairedTitles(menu:["A-B","A"],windows:["A B","a"]) == ["A-B","A"])
        Checks.check(WindowMenu.uniqueIndex(plain,in:["A",spaced]) == 1)
        Checks.check(WindowMenu.uniqueIndex(spaced,in:[plain,spaced]) == nil)
        Checks.check(WindowMenu.uniqueIndex("A",in:["A","A"]) == nil)
        Checks.check(WindowMenu.uniqueIndex("",in:[""]) == nil)
        // A utility overlay is not a document, while a genuine dialog may
        // have no traffic lights and still be the only way to interact.
        Checks.check(!Catalog.independentDialog(focused:false,main:false,modal:false,controls:false))
        Checks.check(Catalog.independentDialog(focused:true,main:false,modal:false,controls:false))
        Checks.check(Catalog.independentDialog(focused:false,main:true,modal:false,controls:false))
        Checks.check(Catalog.independentDialog(focused:false,main:false,modal:true,controls:false))
        Checks.check(Catalog.independentDialog(focused:false,main:false,modal:false,controls:true))
        let generic = "Example"
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A"],server:"A",marked:[]) == "A")
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A","B"],server:"B",marked:[]) == "B")
        Checks.check(WindowMenu.resolvedTitle(generic,menu:[plain],server:spaced,marked:[]) == spaced)
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A"],server:nil,marked:["A"]) == "A")
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A"],server:nil,marked:[]) == generic)
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A"],server:"B",marked:["A"]) == generic)
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A","A"],server:nil,marked:["A"]) == generic)
        Checks.check(WindowMenu.resolvedTitle(generic,menu:["A","B"],server:nil,marked:["A","B"]) == generic)
        Checks.check(WindowMenu.resolvedTitle(generic,menu:[generic,"A"],server:"A",marked:[]) == generic)
        var placeholder = Card(id:WindowID(pid:10,token:1),title:"Test",status:"",current:false,loading:true)
        Checks.check(placeholder.previewNote.isEmpty)
        placeholder.loading = false
        Checks.check(!placeholder.previewNote.isEmpty)
        placeholder.enabled = false
        Checks.check(placeholder.previewNote.isEmpty)
        let refs = [WindowImageRef(id:1,title:"A",bounds:bounds),
                    WindowImageRef(id:2,title:"A",bounds:bounds)]
        Checks.check(WindowImageRef.match(title:"A",bounds:bounds,unique:false,rows:refs) == nil)
        Checks.check(WindowImageRef.match(title:"A",bounds:nil,unique:true,rows:[refs[1]])?.id == 2)
        Checks.check(WindowImageRef.match(title:"B",bounds:bounds,unique:true,rows:refs) == nil)
        let blank = WindowImageRef(id:3,title:"",bounds:bounds)
        let offset = bounds.offsetBy(dx:0.5,dy:1)
        Checks.check(WindowImageRef.match(title:"",bounds:offset,unique:true,rows:[refs[0]])?.id == 1)
        Checks.check(WindowImageRef.match(title:"Draft",bounds:bounds,unique:true,rows:[blank])?.id == 3)
        Checks.check(WindowImageRef.match(title:"",bounds:bounds,unique:true,rows:[blank])?.id == 3)
        Checks.check(WindowImageRef.match(title:"",bounds:nil,unique:true,rows:[blank]) == nil)
        Checks.check(WindowImageRef.match(title:"",bounds:bounds,unique:true,rows:[blank,refs[1]]) == nil)
        Checks.check(WindowImageRef.match(title:"Draft",bounds:bounds,unique:true,rows:[blank,refs[1]]) == nil)
        Checks.check(WindowImageRef.match(title:"",bounds:bounds.offsetBy(dx:2,dy:0),unique:true,rows:[blank]) == nil)
        Checks.check(WindowImageRef.match(title:spaced,bounds:bounds,unique:true,
            rows:[WindowImageRef(id:5,title:plain,bounds:bounds)])?.id == 5)
        Checks.check(!WindowImageRef.sameFrame(.zero,.zero))
        let moved = bounds.offsetBy(dx:18,dy:25)
        Checks.check(PreviewCapture.match(bounds,title:"A",rows:refs) == nil)
        Checks.check(PreviewCapture.match(moved,title:"A",rows:[refs[0]]) == nil)
        Checks.check(PreviewCapture.match(bounds,title:"B",rows:[refs[0]]) == nil)
        Checks.check(PreviewCapture.match(bounds,title:"A",rows:[refs[0]]) == 1)
        Checks.check(PreviewCapture.match(bounds,title:"B",rows:[refs[0],
            WindowImageRef(id:3,title:"B",bounds:bounds)]) == 3)
        Checks.check(PreviewCapture.match(bounds,title:"A",rows:[refs[0],
            WindowImageRef(id:4,title:"A",bounds:moved)]) == 1)
        let screen = CGRect(x:0,y:0,width:1920,height:1080)
        let icon = CGRect(x:0,y:100,width:65,height:65)
        let left = CGRect(x:75,y:25,width:340,height:325)
        Checks.check(DockGeometry.edge(at:CGPoint(x:18,y:256),in:screen) == .left)
        Checks.check(DockGeometry.edge(at:CGPoint(x:1890,y:280),in:screen) == .right)
        Checks.check(DockGeometry.edge(at:CGPoint(x:480,y:30),in:screen) == .bottom)
        Checks.check(DockGeometry.edge(at:CGPoint(x:800,y:400),in:screen) == nil)
        let corner = CGRect(x:2,y:35,width:64,height:64)
        Checks.check(DockGeometry.edge(for:corner,vertical:false,in:screen) == .bottom)
        Checks.check(DockGeometry.edge(for:corner,vertical:true,in:screen) == .left)
        Checks.check(DockGeometry.edge(for:corner.offsetBy(dx:1850,dy:0),vertical:true,in:screen) == .right)
        Checks.check(DockGeometry.edge(for:corner.offsetBy(dx:-100,dy:0),vertical:true,in:screen) == nil)
        Checks.check(DockGeometry.contains(CGPoint(x:69,y:207),icon:icon,panel:left,edge:.left))
        Checks.check(!DockGeometry.contains(CGPoint(x:30,y:207),icon:icon,panel:left,edge:.left))
        Checks.check(!DockGeometry.contains(CGPoint(x:71,y:7),icon:icon,panel:left,edge:.left))
        Checks.check(DockGeometry.contains(CGPoint(x:420,y:120),icon:CGRect(x:425,y:100,width:60,height:60),panel:left,edge:.right))
        Checks.check(DockGeometry.contains(CGPoint(x:100,y:70),icon:CGRect(x:90,y:0,width:70,height:65),
                     panel:CGRect(x:0,y:75,width:360,height:160),edge:.bottom))
        let area = PickerLayout.area(in:screen,icon:icon,edge:.left)
        Checks.check(area.minX > icon.maxX)
        for count in [1,2,3,20,60] {
            for edge: Edge? in [nil,.left,.right,.bottom] {
                let layout = PickerLayout(profile:Profile(),count:count,available:area.size,edge:edge)
                Checks.check(layout.vertical == (edge == .left || edge == .right))
                Checks.check(layout.tile.height <= layout.size.height && layout.size.height <= area.height)
                Checks.check(layout.tile.width <= layout.size.width && layout.size.width <= area.width)
                Checks.check(PickerLayout(profile:Profile(),count:count,available:area.size,edge:edge,images:false).style == .list)
            }
        }
        let suite = "local.stageleft.coretests.\(getpid())"
        let store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:store)
        opt.dock.size = 0
        opt.keyboard.size = 2
        opt.shortcut = Shortcut(key:50,modifiers:Shortcut.option)
        prefs.value = opt
        let reloaded = Preferences(defaults:store)
        Checks.check(reloaded.value == opt)
        reloaded.value.resetStyle()
        Checks.check(reloaded.value.shortcut == opt.shortcut && reloaded.value.excluded == opt.excluded)
        Checks.check(reloaded.value.keyboard.style == .strip && reloaded.value.dock.style == .strip)
        for mode in Presentation.allCases {
            for level in 0...2 {
                for count in [1,2,3,7,20,60] {
                    for edge: Edge? in [nil,.left,.right,.bottom] {
                        for space in [CGSize(width:344,height:210),CGSize(width:988,height:665),CGSize(width:1496,height:926)] {
                            let profile = Profile(style:mode,size:level)
                            let layout = PickerLayout(profile:profile,count:count,available:space,edge:edge)
                            Checks.check(layout.columns > 0 && layout.capacity > 0)
                            Checks.check(layout.tile.height <= layout.size.height && layout.size.height <= space.height)
                            Checks.check(layout.tile.width <= layout.size.width && layout.size.width <= space.width)
                            if space.width > 1400 { Checks.check(layout.style == profile.resolved(for:count).style) }
                            for selected in 0..<count {
                                let range = layout.visibleRange(selected:selected,count:count)
                                Checks.check(range.contains(selected) && range.lowerBound >= 0 && range.upperBound <= count)
                            }
                        }
                    }
                }
            }
        }
        let reverse = Shortcut(key:21,modifiers:Shortcut.control|Shortcut.option,label:"4")
        var multi = KeyFilter()
        multi.shortcut = reverse
        Checks.check(multi.handle(type:.keyDown,key:21,flags:reverse.modifiers,repeatKey:false,eligible:true).0)
        Checks.check(multi.handle(type:.flagsChanged,key:59,flags:Shortcut.option,repeatKey:false,eligible:true).1 == nil)
        if case .finish? = multi.handle(type:.flagsChanged,key:58,flags:0,repeatKey:false,eligible:true).1 {} else { fatalError("multi") }
        await checkUpdates()
        print("Core checks:",Checks.count)
    }
}
