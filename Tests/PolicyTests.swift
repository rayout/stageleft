import AppKit

@main
struct PolicyTests {
    @MainActor static func main() throws {
        try checkDiagnostics()
        if CommandLine.arguments.contains("--diagnostics") { return }
        try checkPrivacy()
        checkLayouts()
        checkFilter()
        checkFilterEntry()
        print("Window privacy, migration, automatic layouts and local window search passed")
        if CommandLine.arguments.contains("--field") { checkNativeField() }
    }

    static func checkDiagnostics() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StageLeftLog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("StageLeft.log")
        let now = Date()
        let log = Diagnostics(file:file,now:now)
        for _ in 0..<4 { log.record(.missedMotion) }
        log.record(.keyboardTimeout)
        log.record(.keyboardResumed)
        log.record(.captureMissing)
        log.record(.captureAllowed)
        log.record(.captureMissing)
        let text = log.report()
        let stored = try String(contentsOf:file,encoding:.utf8)
        let attributes = try FileManager.default.attributesOfItem(atPath:file.path)
        precondition(stored == text && attributes[.posixPermissions] as? Int == 0o600)
        precondition(text.components(separatedBy:" missedMotion ").count == 2)
        precondition(text.contains(" keyboardTimeout ") && text.contains(" keyboardResumed "))
        precondition(text.components(separatedBy:" captureMissing ").count == 3)
        let altered = stored.replacingOccurrences(of:" · ",with:" · /private/DO-NOT-INCLUDE ")
        try altered.write(to:file,atomically:true,encoding:.utf8)
        let next = Diagnostics(file:file)
        precondition(!next.report().contains("DO-NOT-INCLUDE") && next.report().contains(" interrupted "))
        for i in 1...127 { next.record(.imageFailed,at:now.addingTimeInterval(Double(i)*62)) }
        precondition(next.report().split(separator:"\n").count == 121)
        let expired = Diagnostics(file:file,now:now.addingTimeInterval(9*86400))
        precondition(!expired.report().contains(" imageFailed "))
        let current = Diagnostics(file:file)
        current.finish()
        let clean = Diagnostics(file:file)
        precondition(!clean.report().contains(" interrupted "))
        if CommandLine.arguments.contains("--copy") {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            precondition(clean.copy(to:board) && board.string(forType:.string) == clean.report())
        }
        print("Diagnostics privacy, permissions, throttling, retention and relaunch passed")
    }

    static func checkPrivacy() throws {
        let mail = "test.mail", editor = "test.editor"
        var old = Options()
        old.onboarded = true
        old.keyboard.enabled = true
        old.applicationShortcut = .option
        old.rememberPreviews = true
        old.preloadAtLaunch = true
        old.excluded[editor] = [.dock]
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let data = try encoder.encode(old)
        let keys = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(keys["refreshOnLeave"] == nil && keys["windowPrivacy"] == nil && keys["dragFiles"] == nil)
        var options = try decoder.decode(Options.self,from:data)
        options.normalize()
        precondition(options == old && options.privacy(for:mail) == .normal)
        precondition(options.dragFiles != false && options.refreshOnLeave != true)
        precondition(options.preloadAllowed(mail) && options.rememberAllowed(mail))
        options.dragFiles = false
        options.refreshOnLeave = true
        options.keyboard.style = .auto
        options.dock.style = .fan
        for policy in [WindowPrivacy.titlesOnly,.private] {
            options.setPrivacy(policy,for:mail)
            precondition(options.protectedApps == [mail])
            precondition(!options.preloadAllowed(mail) && !options.rememberAllowed(mail))
            for source in Invocation.allCases {
                precondition(options.allows(source,mail))
                precondition(options.profile(source,for:mail).style == .list)
                precondition(!options.profile(source,for:mail,count:7).showsPeek)
            }
            precondition(options.profile(.keyboard,for:editor,count:7).style == .grid)
            precondition(!options.allows(.dock,editor) && options.allows(.keyboard,editor))
            let reloaded = try decoder.decode(Options.self,from:encoder.encode(options))
            precondition(reloaded == options && reloaded.privacy(for:mail) == policy)
        }
        options.resetStyle()
        precondition(options.privacy(for:mail) == .private && options.dragFiles == false)
        options.setPrivacy(.normal,for:mail)
        precondition(options.protectedApps.isEmpty && options.rememberAllowed(mail) && options.preloadAllowed(mail))
        precondition(options.excluded == old.excluded && options.applicationShortcut == .option)
        let unknown = try decoder.decode(WindowPrivacy.self,from:Data("\"futureMode\"".utf8))
        precondition(unknown == .private)
    }

    static func checkLayouts() {
        let profile = Profile(style:.auto,size:2,peek:false)
        let modes:[(Int,Presentation,Int)] = [
            (1,.strip,2),(3,.strip,2),(4,.grid,1),(8,.grid,1),
            (9,.grid,0),(16,.grid,0),(17,.list,1),(200,.list,1)
        ]
        let space = CGSize(width:1440,height:900)
        let initial = PickerLayout(applications:profile,available:space,images:true)
        for (count,mode,level) in modes {
            let resolved = profile.resolved(for:count)
            precondition(resolved.style == mode && resolved.size == level && !resolved.showsPeek)
            precondition(profile.size == 2 && profile.style == .auto)
            let direct = PickerLayout(profile:profile,count:count,available:space)
            precondition(direct == PickerLayout(profile:resolved,count:count,available:space))
            let app = PickerLayout(applications:profile,available:space,images:true,count:count)
            precondition(app.style == mode && app.size.width == initial.size.width)
            precondition(app.size.height <= space.height && app.capacity > 0)
            precondition(PickerLayout(applications:profile,available:space,images:false,count:count).style == .list)
            let narrow = CGSize(width:300,height:228)
            let compact = PickerLayout(applications:profile,available:narrow,images:true,count:count)
            precondition(compact.size.width <= narrow.width && compact.size.height <= narrow.height)
            precondition(compact.style == .list && compact.capacity > 0)
        }
        for style in Presentation.allCases where style != .auto {
            let manual = Profile(style:style)
            precondition(manual.resolved(for:17) == manual)
            precondition(PickerLayout(applications:manual,available:space,images:true,count:17) ==
                PickerLayout(applications:manual,available:space,images:true))
        }
    }

    static func checkFilter() {
        let windows = ["Отчёт за март","Рабочий стол","ОТЧЁТ за апрель","Projects","Mail · 4","Отчёт за май"]
            .enumerated().map { index,title in
                Card(id:WindowID(pid:1,token:UInt64(index+1)),title:title,status:"Секрет",current:index == 0,
                     enabled:index != 5)
            }
        var filter = WindowFilter(windows,selected:windows[1].id)
        precondition(filter.target(in:windows) == windows[1].id)
        filter.update("  отчёт ",in:windows)
        precondition(filter.results(in:windows).map(\.id) == [windows[0].id,windows[2].id,windows[5].id])
        precondition(filter.target(in:windows) == windows[0].id)
        filter.step(-1,in:windows)
        precondition(filter.target(in:windows) == windows[2].id)
        let remaining = windows.filter { $0.id != windows[2].id }
        precondition(filter.target(in:remaining) == nil)
        filter.step(1,in:remaining)
        precondition(filter.target(in:remaining) == windows[0].id)
        filter.update("май",in:remaining)
        precondition(filter.results(in:remaining).count == 1 && filter.target(in:remaining) == nil)
        filter.update("Секрет",in:remaining)
        precondition(filter.results(in:remaining).isEmpty && filter.target(in:remaining) == nil)
        filter.update("proJECT",in:remaining)
        precondition(filter.target(in:remaining) == windows[3].id)
        filter.update("4",in:remaining)
        precondition(filter.target(in:remaining) == windows[4].id)
        filter.update("",in:remaining)
        precondition(filter.results(in:remaining).count == remaining.count)
    }

    static func checkFilterEntry() {
        let model = PickerState()
        model.options.keyboard.style = .auto
        model.options.dock.style = .list
        model.layout = PickerLayout(profile:model.options.keyboard,count:17,available:CGSize(width:400,height:600))
        model.cards = (1...17).map { n in
            Card(id:WindowID(pid:1,token:UInt64(n)),title:"Sample \(n)",status:"",current:false)
        }
        model.edge = .bottom
        precondition(!model.canFilterWindows)
        model.edge = nil
        model.fileDrag = true
        precondition(!model.canFilterWindows)
        model.fileDrag = false
        var keyFilter = KeyFilter()
        keyFilter.applications = .option
        let keyboard = Keyboard(filter:keyFilter)
        keyboard.acceptApps = { true }
        var finished = false
        keyboard.send = { if $0 == .finish { finished = true } }
        model.beginFiltering = keyboard.resetSelection
        precondition(keyboard.route(.keyDown,48,Shortcut.option) && keyboard.selecting)
        model.startWindowFilter()
        _ = keyboard.route(.flagsChanged,58,0)
        precondition(!keyboard.selecting && !finished && model.windowFilter != nil)
        model.cards.removeLast()
        precondition(!model.canFilterWindows && model.windowFilter != nil)
    }

    // Explicit, local-only smoke test. Never post events to the global session.
    @MainActor static func checkNativeField() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        guard let front = NSWorkspace.shared.frontmostApplication,front.bundleIdentifier != "com.apple.loginwindow",
              let screen = NSScreen.main,
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true else {
            print("The window filter test needs an unlocked desktop")
            exit(2)
        }
        let picker = PickerPanel(), area = screen.visibleFrame
        let panel = picker.panel, model = picker.model
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true
        let cards = (1...17).map { n in
            Card(id:WindowID(pid:getpid(),token:UInt64(n)),title:n <= 2 ? "Отчёт \(n)":"Sample \(n)",
                 status:"",current:n == 1)
        }
        var opened:WindowID?, cancelled = false
        model.click = { [weak picker] id in opened = id; picker?.hide() }
        model.cancelFiltering = { [weak picker] in cancelled = true; picker?.hide() }
        func settle() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.09)) }
        func expect(_ success:Bool,line:Int = #line) {
            if !success { picker.hide(); print("Native window filter failed at line",line); exit(1) }
        }
        func key(_ code:UInt16,_ characters:String) {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:code >= 123 ? [.function,.numericPad]:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                characters:characters,charactersIgnoringModifiers:characters,isARepeat:false,keyCode:code)!
            panel.sendEvent(event)
            settle()
        }
        for apps in [false,true] {
            model.options.motion = false
            model.options.keyboard.style = .auto
            model.options.dock.style = .auto
            model.profile = model.options.keyboard.resolved(for:cards.count)
            model.edge = apps ? nil:.bottom
            model.cards = cards
            model.selected = cards[0].id
            let available = CGSize(width:min(740,area.width),height:min(560,area.height))
            if apps {
                model.layout = PickerLayout(applications:model.options.keyboard,available:available,images:true,count:cards.count)
                model.applications = ApplicationBar(order:["sample"],selected:"sample",width:model.size.width,
                    inWindows:true,status:.ready) { .init(id:$0,name:"Sample",icon:nil) }
            } else {
                model.layout = PickerLayout(profile:model.options.dock,count:cards.count,available:available,edge:.bottom)
            }
            picker.show(CGRect(origin:area.origin,size:model.size))
            settle()
            expect(!panel.canBecomeKey && !panel.isKeyWindow)
            model.startWindowFilter()
            settle()
            expect(panel.isKeyWindow && front.isActive)
            guard let editor = panel.firstResponder as? NSTextView else {
                picker.hide(); print("No native field editor"); exit(1)
            }
            editor.insertText("отчёт",replacementRange:NSRange(location:NSNotFound,length:0))
            settle()
            expect(model.windowFilter?.results(in:model.cards).count == 2)
            if apps {
                key(53,"\u{1B}")
                expect(cancelled && opened == nil)
            } else {
                key(125,"\u{F701}")
                expect(model.highlighted == cards[1].id)
                model.cards.remove(at:1)
                key(36,"\r")
                expect(opened == nil && picker.shown)
                key(126,"\u{F700}")
                key(36,"\r")
                expect(opened == cards[0].id && !cancelled)
            }
            expect(!picker.shown && model.windowFilter == nil && !panel.isKeyWindow && front.isActive)
            opened = nil
        }
        print("Native search field, local input, arrows, closed target, Return, Escape and app focus passed")
    }
}
