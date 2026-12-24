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
    }

    static func checkPreviewPolicy() {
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
        let target = CGRect(x:150,y:240,width:1200,height:600)
        for width in [192,220,420,550] {
            Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:width,height:width/2),scale:1) == nil)
        }
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:680,height:340),scale:2) == nil)
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:1440,height:720),scale:2)
                     == CGRect(x:390,y:360,width:720,height:360))
        Checks.check(PeekLayout.sharpFrame(target,pixels:CGSize(width:1440,height:720),scale:1) == target)
        let screen = CGRect(x:-1920,y:110,width:1920,height:1040)
        let wide = CGSize(width:1500,height:980)
        for panel in [CGRect(x:-1910,y:145,width:275,height:890),CGRect(x:-330,y:460,width:290,height:565),
                      CGRect(x:-1370,y:118,width:810,height:265),CGRect(x:-1370,y:505,width:810,height:265)] {
            for source in [wide,CGSize(width:400,height:910),CGSize(width:718,height:718)] {
                for saved in [true,false] {
                    let f = PeekLayout.image(in:screen,avoiding:panel,size:source,saved:saved)!
                    Checks.check(screen.contains(f) && !f.intersects(panel))
                    Checks.check(!panel.intersects(f.offsetBy(dx:0,dy:-42)))
                    Checks.check(max(f.width,f.height) <= (saved ? 760:1440))
                    Checks.check(abs(f.width*source.height/(f.height*source.width)-1) < 0.01)
                }
            }
        }
        Checks.check(PeekLayout.image(in:screen,avoiding:screen,size:wide,saved:false) == nil)
        Checks.check(PeekLayout.image(in:screen,avoiding:.zero,size:.zero,saved:false) == nil)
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

    static func main() {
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
        Checks.check(WindowMenu.pairedTitles(menu:[plain],windows:[spaced]) == [spaced])
        Checks.check(WindowMenu.pairedTitles(menu:[spaced],windows:[plain]) == [plain])
        Checks.check(WindowMenu.pairedTitles(menu:[plain,spaced],windows:[spaced]) == [plain,spaced])
        Checks.check(WindowMenu.pairedTitles(menu:[plain],windows:[spaced,plain]) == [plain])
        Checks.check(WindowMenu.pairedTitles(menu:[plain,plain],windows:[spaced]) == [plain,plain])
        Checks.check(WindowMenu.pairedTitles(menu:["A  B"],windows:["A B"]) == ["A  B"])
        Checks.check(WindowMenu.pairedTitles(menu:["A-B","A"],windows:["A B","a"]) == ["A-B","A"])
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
                            if space.width > 1400 { Checks.check(layout.style == mode) }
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
        print("Core checks:",Checks.count)
    }
}
