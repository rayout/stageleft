import AppKit

// Two-process integration test: the child owns only disposable sample documents.
// The parent uses the same catalog, selection, restoration and focus code as the app.
// A pipe controls fixture state and reports the child's actual key window.
@main
struct NativeTest {
    static let identifier = "local.stageleft.fixture"
    static let letters = ["Amber","Birch","Cedar","Dune"]
    static let closeTest = CommandLine.arguments.contains("--close")
    static let keyboardClose = closeTest && CommandLine.arguments.contains("--keyboard")
    static var backgroundFixture:Bool { closeTest && !keyboardClose }
    static let veto = RefuseClose()
    final class RefuseClose: NSObject, NSWindowDelegate {
        var requests = 0
        func windowShouldClose(_ sender:NSWindow) -> Bool {
            requests += 1
            sender.title = "Veto \(requests)"
            return false
        }
    }
    static let child = Process()
    static let commands = Pipe()
    static let events = Pipe()
    static var sample = [String:NSWindow]()
    static var failed = false

    @MainActor static func main() throws {
        let app = NSApplication.shared
        if Bundle.main.bundleIdentifier == identifier {
            runFixture()
            return
        }
        guard CommandLine.arguments.contains("--run"), Access.allowed(identifier),
              let original = NSWorkspace.shared.frontmostApplication, original.bundleIdentifier != "com.apple.loginwindow",
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true else {
            print("Manual run only. Needs an unlocked desktop, Accessibility and --run.")
            exit(2)
        }
        app.setActivationPolicy(.accessory)
        let executable = Bundle.main.executableURL!.resolvingSymlinksInPath()
        let contents = executable.deletingLastPathComponent().appendingPathComponent("StageLeftFixture.app/Contents")
        let path = contents.appendingPathComponent("MacOS/StageLeftFixture")
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        let plist:[String:Any] = ["CFBundleIdentifier":identifier,"CFBundleName":"StageLeftFixture",
            "CFBundleExecutable":"StageLeftFixture","CFBundlePackageType":"APPL","CFBundleVersion":"1",
            "LSUIElement":backgroundFixture]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"),options:.atomic)
        try Data(contentsOf:executable).write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:path.path)
        child.executableURL = path
        child.arguments = keyboardClose ? ["--close","--keyboard"] : closeTest ? ["--close"] : []
        child.standardInput = commands
        child.standardOutput = events
        try child.run()
        let started = Date()
        events.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil;return }
            if let text = String(data:data,encoding:.utf8) { print(text,terminator:""); fflush(stdout) }
        }
        Task { @MainActor in
            await test()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier {
                original.activate(options:[])
            }
            if child.isRunning { send("quit") }
            await wait(0.5)
            if child.isRunning { child.terminate() }
            print("Fixture complete",String(format:"%.2fs",Date().timeIntervalSince(started)),failed ? "FAIL":"PASS")
            exit(failed ? 1:0)
        }
        app.run()
    }

    @MainActor static func runFixture() {
        let app = NSApplication.shared
        app.setActivationPolicy(backgroundFixture ? .accessory:.regular)
        let root = NSMenu()
        let appMenu = NSMenuItem()
        let windowItem = NSMenuItem(title:"Window",action:nil,keyEquivalent:"")
        appMenu.submenu = NSMenu(title:"Fixture")
        appMenu.submenu?.addItem(withTitle:"Quit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let windowMenu = NSMenu(title:"Window")
        windowMenu.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windowItem.submenu = windowMenu
        root.addItem(appMenu)
        root.addItem(windowItem)
        app.mainMenu = root
        app.windowsMenu = windowMenu
        let first = NSScreen.screens.first!.visibleFrame
        let other = NSScreen.screens.last!.visibleFrame
        for (index,title) in letters.enumerated().reversed() {
            let frame = index == 3 ? other:first
            let x = index == 1 ? frame.midX+12 : frame.midX-674
            let y = index == 2 ? frame.midY-336 : frame.midY+18
            let rect = NSRect(x:max(frame.minX+14,x),y:y,width:628,height:285)
            let window = NSWindow(contentRect:rect,styleMask:[.closable,.miniaturizable,.resizable,.titled],
                backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.managed,.primary,.fullScreenPrimary]
            window.title = title
            window.tabbingMode = .disallowed
            window.backgroundColor = [.systemOrange,.systemTeal,.systemIndigo,.systemBlue][index]
            let label = NSTextField(labelWithString:"StageLeft · "+title)
            label.font = NSFont.systemFont(ofSize:30,weight:.semibold)
            label.textColor = .white
            label.frame.origin = CGPoint(x:24,y:120)
            label.sizeToFit()
            window.contentView?.addSubview(label)
            sample[title] = window
            if closeTest && index == 3 { window.delegate = veto }
            if backgroundFixture {
                window.collectionBehavior = [.transient,.ignoresCycle]
                window.ignoresMouseEvents = true
                window.setFrameOrigin(CGPoint(x:-8200,y:-8000))
                window.orderBack(nil)
            } else { window.makeKeyAndOrderFront(nil) }
            app.addWindowsItem(window,title:title,filename:false)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) {
            if !backgroundFixture {
                app.activate()
                sample[letters[0]]?.makeKeyAndOrderFront(nil)
            }
            print("Fixture",Bundle.main.bundleIdentifier == identifier,"windows",sample.count,"active",app.isActive)
            fflush(stdout)
        }
        FileHandle.standardInput.readabilityHandler = { handle in
            let bytes = handle.availableData
            let commands = String(decoding:bytes,as:UTF8.self).split(separator:"\n").map(String.init)
            if bytes.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                if bytes.isEmpty { NSApp.terminate(nil) }
                for command in commands {
                    let words = command.components(separatedBy:" ")
                    let target = sample[words.last ?? ""]
                    switch words.first {
                    case "min": target?.miniaturize(nil)
                    case "reduce": target?.performMiniaturize(nil)
                    case "restore": target?.deminiaturize(nil)
                    case "hide": NSApp.hide(nil)
                    case "front": target?.makeKeyAndOrderFront(nil)
                    case "equal": target?.title = letters[0]
                    case "disable": target?.standardWindowButton(.closeButton)?.isEnabled = false
                    case "rename": target?.title = words.last ?? ""
                    case "close": target?.close()
                    case "full": target?.toggleFullScreen(nil)
                    case "quit": NSApp.terminate(nil)
                    case "report":
                        print("Child key",sample.first(where: { $0.value.isKeyWindow })?.key ?? "-",
                            "minimized",sample.filter { $0.value.isMiniaturized }.keys.sorted(),
                            "hidden",NSApp.isHidden)
                        fflush(stdout)
                    default: break
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+90) { NSApp.terminate(nil) }
        app.run()
    }

    static func send(_ line:String) {
        guard child.isRunning else { return }
        commands.fileHandleForWriting.write(Data((line+"\n").utf8))
    }
    static func wait(_ duration:Double) async { try? await Task.sleep(nanoseconds:UInt64(duration*1e9)) }

    @MainActor static func testClose(_ owner:NSRunningApplication, windows:[Candidate]) async {
        guard owner.processIdentifier == child.processIdentifier, owner.bundleIdentifier == identifier,
              let screen = NSScreen.screens.first, windows.count == 4, windows.allSatisfy({ $0.app == owner }),
              let a = windows[0].handle, let b = windows[1].handle, let c = windows[2].handle,
              let d = windows[3].handle, let ab = a.closeButton, let bb = b.closeButton,
              let cb = c.closeButton, let db = d.closeButton else {
            print("Fixture close controls unavailable",windows.map { $0.handle?.closeButton != nil })
            failed = true; return
        }
        send("equal Birch")
        send("disable Cedar")
        await wait(0.2)
        guard b.element.name == a.element.name, !a.requestClose(bb), !b.requestClose(ab),
              c.closeButton == nil, !c.requestClose(cb), a.isValid, b.isValid, c.isValid else {
            print("Wrong or disabled button accepted"); failed = true; return
        }
        let suite = "local.stageleft.close.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.motion = false
        prefs.value.dock.style = CommandLine.arguments.compactMap(Presentation.init(rawValue:)).first ?? .grid
        let switcher = Switcher(prefs)
        let picker = switcher.picker
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        defer { switcher.cancel() }
        switcher.notice = { print("Close error",$0); failed = true }
        let anchor = Anchor(edge:.bottom,icon:CGRect(x:screen.frame.midX,y:0,width:40,height:40),display:screen)
        if keyboardClose {
            // Seed the frontmost app without installing a system event tap.
            guard a.hasFocus else { print("Fixture not focused"); failed = true; return }
            prefs.value.dock.enabled = false
            switcher.configure()
            prefs.value.keyboard.style = prefs.value.dock.style
            prefs.value.keyboard.enabled = true
            switcher.keyboard.accept = { owner.isActive && !owner.isTerminated }
            guard !switcher.keyboard.enabled, switcher.keyboard.route(.keyDown,50,Shortcut.command),
                  switcher.keyboard.route(.keyUp,50,Shortcut.command) else {
                print("Keyboard routing failed"); failed = true; return
            }
        } else { switcher.hover(owner,at:anchor) }
        for _ in 0..<90 where !picker.shown { await wait(0.01) }
        let model = picker.model
        let snapshot = await withCheckedContinuation { reply in
            switcher.catalog.queue.async(execute:DispatchWorkItem { reply.resume(returning:switcher.catalog.scan(owner)) })
        }
        guard picker.shown,model.cards.count == 4,model.cards.filter(\.canClose).count == 3,
              keyboardClose ? (switcher.keyboardBusy && switcher.keyboard.selecting) : switcher.dockBusy,
              let id = snapshot.windows.first(where:{ b.element.matches($0.window) })?.id,
              let card = model.cards.first(where:{ $0.id == id && $0.canClose }) else {
            print("Close card unavailable",model.cards.count,model.cards.map(\.canClose)); failed = true; return
        }
        var clicks = 0
        model.click = { _ in clicks += 1 }
        if model.style == .stack { model.selected = id }
        // SwiftUI still evaluates pointer tracking in an invisible NSPanel.
        // Move only the test panel out from under the real pointer.
        if picker.panel.frame.contains(NSEvent.mouseLocation) {
            let area = screen.visibleFrame.insetBy(dx:12,dy:12)
            let x = NSEvent.mouseLocation.x < area.midX ? area.maxX-picker.panel.frame.width : area.minX
            let y = NSEvent.mouseLocation.y < area.midY ? area.maxY-picker.panel.frame.height : area.minY
            picker.panel.setFrameOrigin(NSPoint(x:x,y:y))
        }
        await wait(0.15)
        model.hover = id
        picker.panel.displayIfNeeded()
        let label = tr("Закрыть окно «\(card.title)»","Close window “\(card.title)”")
        func closeControl(_ item:AXUIElement,depth:Int = 0) -> AXUIElement? {
            guard depth < 24 else { return nil }
            let description = item.read(kAXDescriptionAttribute,as:String.self)
            if item.role == kAXButtonRole && (description == label || item.name == label) {
                return item
            }
            for child in item.children {
                if let button = closeControl(child,depth:depth+1) { return button }
            }
            return nil
        }
        // SwiftUI can publish the AX tree after drawing the cards. Wait for
        // this specific button to exist, then issue the press exactly once.
        var control:AXUIElement?
        for _ in 0..<24 where control == nil && picker.shown {
            await wait(0.05)
            for panel in Access.element(getpid()).windows {
                if let button = closeControl(panel) { control = button; break }
            }
        }
        guard let control, control.perform(kAXPressAction) == .success else {
            print("Close button unavailable",picker.shown,model.hover == id,control != nil,
                  "pointer inside",picker.panel.frame.contains(NSEvent.mouseLocation)); failed = true; return
        }
        if keyboardClose {
            guard !switcher.keyboard.selecting, !switcher.keyboardBusy else {
                print("Keyboard still selecting after close"); failed = true; return
            }
            _ = switcher.keyboard.route(.flagsChanged,55,0)
        }
        await wait(0.4)
        guard clicks == 0, !picker.shown, !switcher.dockBusy, !b.isValid, !b.requestClose(bb),
              !keyboardClose || (a.hasFocus && !switcher.activation.busy),
              model.style != .list || picker.thumbnails.captureCount == 0,
              a.isValid, c.isValid, d.isValid, !owner.isTerminated else {
            print("Close targeted wrong window",clicks,picker.shown,a.isValid,b.isValid,c.isValid,d.isValid)
            failed = true; return
        }
        guard d.requestClose(db) else { print("Request failed"); failed = true; return }
        await wait(0.4)
        guard d.isValid, d.element.name == "Veto 1" else { print("Veto lost or repeated"); failed = true; return }
        print("Close",keyboardClose ? "keyboard":"Dock",model.style.rawValue,
            "one namesake, disabled, stale and veto guarded, selection clicks",clicks)
    }

    // Same application and command path with or without Stage Manager.
    // Route keys into this isolated engine, never post global input.
    @MainActor static func testSwitch(_ owner:NSRunningApplication) async {
        guard owner.processIdentifier == child.processIdentifier, owner.bundleIdentifier == identifier,
              owner.isActive,let screen = NSScreen.screens.first else { failed = true; return }
        let suite = "local.stageleft.switch.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.dock.enabled = false
        let engine = Switcher(prefs)
        engine.configure()
        defer { engine.stop() }
        let picker = engine.picker
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        prefs.value.keyboard.enabled = true
        prefs.value.dock.enabled = true
        engine.keyboard.accept = { owner.isActive && !owner.isTerminated }
        engine.notice = { print("Switch error",$0); failed = true }
        func scan() async -> [Candidate] {
            await withCheckedContinuation { reply in
                engine.catalog.queue.async(execute:DispatchWorkItem {
                    reply.resume(returning:engine.catalog.scan(owner,forPicker:.strip).windows)
                })
            }
        }
        func press(_ code:UInt16) {
            _ = engine.keyboard.route(.keyDown,code,Shortcut.command)
            _ = engine.keyboard.route(.keyUp,code,Shortcut.command)
        }
        func release() { _ = engine.keyboard.route(.flagsChanged,55,0) }
        func check(_ condition:Bool,_ label:String) {
            print("Switch",label,condition ? "PASS":"FAIL")
            if !condition { failed = true }
        }
        send("front Birch")
        await wait(0.45)
        let before = await scan()
        send("front Amber")
        await wait(0.45)
        let start = await scan()
        guard let a = start.first(where:{ $0.title == "Amber" }), a.focused,
              let b = before.first(where:{ $0.title == "Birch" && $0.selected }),
              let c = start.first(where:{ $0.title == "Cedar" }), !engine.keyboard.enabled else {
            print("Missing initial MRU pair"); failed = true; return
        }
        press(50); release()
        await wait(0.8)
        check(b.focused && !picker.shown && picker.thumbnails.captureCount == 0,"quick A to B without panel")
        press(50); release()
        await wait(0.8)
        check(a.focused && !picker.shown,"quick B to A")
        press(50)
        await wait(0.45)
        check(picker.shown && picker.model.cards.count == 4 && picker.model.selected == b.id,"hold and preview")
        let peek = CommandLine.arguments.contains("--peek")
        if peek {
            picker.model.point(at:b.id,inside:true)
            await wait(0.23)
            check(!picker.peek.shown && a.focused,"no premature peek")
            picker.model.point(at:b.id,inside:false)
            await wait(0.28)
            check(!picker.peek.shown,"mouseleave cancels dwell")
            picker.model.point(at:b.id,inside:true)
            for _ in 0..<115 where !picker.peek.shown { await wait(0.01) }
            check(picker.peek.shown && picker.peek.target == b.id && picker.model.selected == b.id &&
                  picker.peek.overlay?.ignoresMouseEvents == true && picker.peek.overlay?.canBecomeKey == false &&
                  picker.peek.overlay?.level.rawValue == picker.panel.level.rawValue-1 && a.focused,
                  "keyboard peek leaves focus unchanged")
        }
        press(53); release()
        await wait(0.15)
        check(!picker.shown && !picker.peek.shown && a.focused,"Escape keeps focus")
        send("min Cedar")
        await wait(1)
        let minimized = await scan().first(where:{ $0.id == c.id })
        let desktop = CommandLine.arguments.contains("--desktop")
        print("Minimized flag",minimized?.minimized == true)
        check(minimized != nil && (!desktop || minimized?.minimized == true),"minimized target in catalog")
        let anchor = Anchor(edge:.bottom,icon:CGRect(x:screen.frame.midX,y:0,width:40,height:40),display:screen)
        engine.hover(owner,at:anchor,preparing:true)
        await wait(0.21)
        check(!picker.shown && picker.model.cards.count == 4,"invisible preparation")
        engine.showHover(owner,at:anchor)
        await wait(0.18)
        print("Dock images",picker.model.cards.filter { $0.image != nil }.count,"of",picker.model.cards.count)
        if peek {
            let selected = picker.model.selected
            let calls = picker.thumbnails.captureCount
            picker.model.point(at:a.id,inside:true)
            await wait(0.18)
            let entered = ProcessInfo.processInfo.systemUptime
            picker.model.point(at:b.id,inside:true)
            picker.model.point(at:a.id,inside:false)
            await wait(0.29)
            check(!picker.peek.shown,"superseded dwell cannot reveal")
            for _ in 0..<90 where !picker.peek.shown { await wait(0.01) }
            let first = ProcessInfo.processInfo.systemUptime-entered
            print("Peek width",Int(picker.peek.imageSize?.width ?? 0),"extra captures",picker.thumbnails.captureCount-calls,
                  "first ms",Int(first*1000))
            check(picker.peek.shown && picker.peek.target == b.id && picker.model.selected == selected &&
                  c.window?.minimized == minimized?.minimized && a.focused,"Dock peek respects minimized and active windows")
            check((picker.peek.imageSize?.width ?? 0) > 550 && picker.thumbnails.captureCount-calls == 1,"one sharper still")
            picker.model.point(at:b.id,inside:true,close:true)
            await wait(0.5)
            check(!picker.peek.shown && picker.peek.imageSize == nil && a.focused,"no peek over close")
            picker.model.point(at:b.id,inside:false,close:true)
            for _ in 0..<115 where !picker.peek.shown { await wait(0.01) }
            check(picker.peek.shown,"return to tile")
            if let i = picker.model.cards.firstIndex(where:{ $0.id == a.id }) {
                let old = picker.model.cards[i]
                picker.model.cards[i].image = NSImage(size:CGSize(width:192,height:132))
                picker.model.cards[i].rememberedAt = Date()
                let before = picker.thumbnails.captureCount
                picker.model.point(at:a.id,inside:true)
                await wait(0.52)
                check(!picker.peek.shown && picker.peek.imageSize == nil &&
                      before == picker.thumbnails.captureCount && a.focused,"no enlargement for a cached tile")
                picker.model.cards[i] = old
                picker.model.point(at:a.id,inside:false)
            }
        }
        guard picker.shown, let target = picker.model.cards.first(where:{ $0.id == c.id && $0.enabled }) else {
            print("Missing Dock target"); failed = true; return
        }
        picker.model.click(target.id)
        await wait(1.05)
        check(!picker.shown && !picker.peek.shown && c.focused && c.window?.minimized == false,"Dock restores exact window")
        if peek {
            prefs.value.dock.peek = false
            engine.hover(owner,at:anchor)
            await wait(0.45)
            picker.model.point(at:b.id,inside:true)
            await wait(0.56)
            check(picker.shown && !picker.peek.shown && c.focused,"disabled peek")
            engine.cancel()
        }
    }

    @MainActor static func testPreload(_ owner:NSRunningApplication) async {
        guard owner.processIdentifier == child.processIdentifier, owner.bundleIdentifier == identifier,
              owner.isActive, CGPreflightScreenCaptureAccess(), PreviewCapture.supported,
              let screen = NSScreen.screens.first else { failed = true; return }
        let suite = "local.stageleft.preload.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.preloadAtLaunch = true
        prefs.value.dock.style = .grid
        let engine = Switcher(prefs)
        let picker = engine.picker
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        let thumbs = picker.thumbnails
        let memory = thumbs.memory
        let anchor = Anchor(edge:.bottom,icon:CGRect(x:screen.frame.midX,y:0,width:40,height:40),display:screen)
        defer { engine.stop() }
        func check(_ condition:Bool,_ label:String) {
            if !condition { failed = true }
            print("Preload",label,condition ? "PASS":"FAIL")
        }
        func refresh() { memory.configure(settings:prefs.value,running:true,apps:[owner]) }
        prefs.value.excluded[identifier] = [.keyboard]
        refresh()
        check(memory.count == 0 && !memory.preparing,"skip any exclusion")
        prefs.value.preloadAtLaunch = false
        prefs.value.excluded.removeAll()
        refresh()
        prefs.value.preloadAtLaunch = true
        refresh()
        for _ in 0..<250 where memory.preparing { await wait(0.01) }
        check(memory.count == 4 && !memory.preparing && !picker.shown,"one startup pass, four windows")
        refresh()
        check(!memory.preparing,"no repeat on configure")
        engine.hover(owner,at:anchor,preparing:true)
        await wait(0.21)
        let staged = picker.model.cards
        let ready = staged.filter { $0.image != nil }.count
        print("Before reveal",ready,"ready of",staged.count,"live requests",thumbs.captureCount)
        check(!picker.shown && ready == 4,"prepared before reveal")
        engine.showHover(owner,at:anchor)
        check(picker.shown && picker.model.cards.map(\.id) == staged.map(\.id) &&
              picker.model.cards.allSatisfy { $0.image != nil },"no first-frame spinner")
        for _ in 0..<100 where picker.model.cards.contains(where:\.loading) { await wait(0.01) }
        check(thumbs.captureCount == 4 && picker.model.cards.allSatisfy { $0.image != nil && $0.rememberedAt == nil },
              "one refresh per window, live wins")
        engine.cancel()
        check(!picker.shown && picker.model.cards.isEmpty && memory.count == 4,"only startup images retained")
        engine.hover(owner,at:anchor,preparing:true)
        await wait(0.04)
        engine.cancel()
        engine.showHover(owner,at:anchor)
        await wait(0.25)
        check(!picker.shown && picker.model.cards.isEmpty,"late reveal ignored")
        prefs.value.excluded[identifier] = [.dock]
        refresh()
        check(memory.count == 0,"new exclusion clears cache")
        prefs.value.excluded.removeAll()
        prefs.value.preloadAtLaunch = false
        refresh()
        prefs.value.preloadAtLaunch = true
        refresh()
        engine.lock()
        await wait(0.4)
        check(!memory.preparing && memory.count == 0,"cancellation during launch")
    }

    @MainActor static func testMemory(_ owner:NSRunningApplication, catalog:Catalog) async {
        guard owner.processIdentifier == child.processIdentifier, owner.bundleIdentifier == identifier,
              owner.isActive, CGPreflightScreenCaptureAccess(), PreviewCapture.supported else {
            print("Fixture not active or no capture permission"); failed = true; return
        }
        func scan() async -> [Candidate] {
            await withCheckedContinuation { reply in
                catalog.queue.async(execute:DispatchWorkItem {
                    reply.resume(returning:catalog.scan(owner,forPicker:.strip).windows)
                })
            }
        }
        func check(_ condition:Bool,_ label:String) {
            if !condition { failed = true }
            print("Focus memory",label,condition ? "PASS":"FAIL")
        }
        let suite = "local.stageleft.memory.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.rememberPreviews = true
        let engine = Switcher(prefs)
        let thumbnails = engine.picker.thumbnails
        let memory = thumbnails.memory
        // The child isn't in the launch set. Discover it on focus using
        // the production policy, without subscribing to real app changes.
        func configure() { memory.configure(settings:prefs.value,running:true,apps:[]) }
        configure()
        defer { memory.configure(settings:prefs.value,running:false) }
        guard let a = await scan().first(where:{ $0.title == "Amber" }), a.focused,
              let b = await scan().first(where:{ $0.title == "Birch" }) else {
            print("Missing fixture windows"); failed = true; return
        }
        memory.focus(owner)
        memory.leave()
        await wait(0.5)
        check(memory.count == 0,"cancel before capture")
        memory.focus(owner)
        memory.focus(owner)
        await wait(0.8)
        let saved = await memory.preview(a,hiddenOnly:false)
        let first = saved?.date
        check(first != nil && memory.count == 1,"foreground snapshot")
        if let frame = saved?.image {
            print("Focus pixels",frame.width,frame.height)
            check(frame.width == min(PreviewWindow.savedPixels,Int((a.bounds?.width ?? 0) *
                  (NSScreen.main?.backingScaleFactor ?? 1))),"native resolution capped once")
        }
        check(await memory.preview(a,hiddenOnly:true) == nil,"prefer live while visible")
        memory.focus(owner)
        await wait(0.55)
        check(await memory.preview(a,hiddenOnly:false)?.date == first,"deduplicate focus")
        send("equal Birch")
        send("front Birch")
        await wait(0.5)
        guard b.focused, a.window?.name == b.window?.name else {
            print("Missing same-title pair"); failed = true; return
        }
        check(await memory.preview(b,hiddenOnly:false) == nil,"no fallback by title")
        memory.focus(owner)
        await wait(0.8)
        check(memory.count == 2,"independent same-title snapshots")
        send("min Amber")
        await wait(0.8)
        // Stage Manager can send this to its strip without setting AXMinimized.
        guard let minimized = await scan().first(where:{ $0.id == a.id }), let target = minimized.handle,
              let window = memory.storedWindow(for:minimized) else {
            print("Missing window after minimize"); failed = true; return
        }
        var surface = await PreviewCapture.shared.availability(window,original:minimized.bounds?.size)
        for _ in 0..<20 where !minimized.minimized && surface == .visible {
            await wait(0.08)
            surface = await PreviewCapture.shared.availability(window,original:minimized.bounds?.size)
        }
        print("After minimize",surface,"AXMinimized",minimized.minimized,"retained",memory.count)
        check(minimized.minimized || surface == .hidden,"minimized or in Stage Manager")
        if CommandLine.arguments.contains("--desktop") {
            check(minimized.minimized && surface == .hidden && window.matches(a) &&
                  a.window?.matches(target.element) == true,"classic minimized window still identifiable")
        }
        let picker = engine.picker
        let model = picker.model
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        defer { picker.hide() }
        for i in 1...2 {
            picker.present([minimized],selection:minimized.id,options:prefs.value,anchor:nil)
            guard picker.shown,model.cards.count == 1 else { check(false,"missing picker");return }
            for _ in 0..<100 where model.cards[0].loading { await wait(0.01) }
            check(model.cards[0].image != nil && model.cards[0].rememberedAt == first &&
                  !model.cards[0].previewNote.isEmpty && thumbnails.captureCount == 0,"minimized picker #\(i)")
            let detail = await thumbnails.detail(for:minimized.id,pixels:2000,rememberedAt:first)
            check(detail != nil && detail?.width == saved?.image.width && thumbnails.captureCount == 0,
                  "reuse verified hidden frame without capturing again")
            check(await thumbnails.detail(for:minimized.id,pixels:2000,rememberedAt:Date()) == nil,
                  "reject mismatched timestamp")
            if i == 1 { picker.hide() }
        }
        model.point(at:minimized.id,inside:true)
        await wait(0.55)
        check(picker.peek.shown && picker.peek.target == minimized.id && b.focused &&
              picker.peek.imageSize == model.cards[0].image?.size && thumbnails.captureCount == 0,
              "sharp cached peek preserves focus and uses no extra reads")
        send("close Amber")
        await wait(1.25)
        check(memory.count == 1 && model.cards[0].image == nil && !picker.peek.shown,
              "drop closed preview, including panel and peek")
        check(await memory.preview(a,hiddenOnly:false) == nil,"stale identity rejected")
        picker.hide()
        prefs.value.excluded[identifier] = [.keyboard]
        configure()
        check(memory.count == 0,"purge on exclusion")
        prefs.value.excluded = [:]
        configure()
        guard let active = await scan().first(where:{ $0.selected }) else { failed = true; return }
        model.cards = [Card(id:active.id,title:"Active",status:"",current:true,loading:true)]
        thumbnails.begin([active],model:model)
        for _ in 0..<125 where model.cards[0].loading { await wait(0.01) }
        model.cards[0].image = nil // Simulate a miss during the stage transition.
        let prior = thumbnails.captureCount
        memory.focus(owner)
        await wait(0.8)
        check(memory.count == 1,"resume")
        check(model.cards[0].image != nil && model.cards[0].rememberedAt != nil &&
              thumbnails.captureCount == prior,"focus fills a missing card without reopening")
        memory.forget(owner.processIdentifier)
        check(memory.count == 0 && model.cards[0].image == nil,"termination")
        thumbnails.clear()
        memory.focus(owner)
        await wait(0.75)
        let populated = memory.count == 1
        // Call only this instance's handler. Never lock the real session.
        engine.lock()
        check(populated && !engine.isRunning && memory.count == 0,"session lock handler")
        var permission = true
        let restricted = FocusedPreviews(screenAccess:{ permission })
        restricted.configure(settings:prefs.value,running:true,apps:[])
        restricted.focus(owner)
        await wait(0.75)
        let before = restricted.count
        permission = false
        await wait(1.25)
        check(before == 1 && restricted.count == 0,"simulated revocation with picker closed")
    }

    @MainActor static func test() async {
        await wait(1.6)
        guard let owner = NSRunningApplication(processIdentifier:child.processIdentifier),
            owner.bundleIdentifier == identifier else {
            let process = NSRunningApplication(processIdentifier:child.processIdentifier)
            print("Fixture unavailable",child.isRunning,process?.bundleIdentifier == identifier,
                process?.isActive == true,process?.activationPolicy.rawValue ?? -1)
            failed = true; return
        }
        let catalog = Catalog()
        let activation = Activation(catalog:catalog)
        activation.error = { print("Error",$0);failed = true }
        func scan() async -> Snapshot {
            await withCheckedContinuation { reply in
                catalog.queue.async(execute:DispatchWorkItem { reply.resume(returning:catalog.scan(owner)) })
            }
        }
        func report(_ label:String) async {
            let current = await scan()
            let cg = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                kCGNullWindowID) as? [[String:Any]] ?? []
            let frames = cg.compactMap { row -> String? in
                guard row["kCGWindowOwnerPID"] as? Int32 == owner.processIdentifier,
                      let name = row["kCGWindowName"] as? String, letters.contains(name),
                      let frame = row["kCGWindowBounds"] as? [String:Any] else { return nil }
                return name+":"+String(describing:frame["Width"] ?? "-")
            }
            print(label,"AX",current.windows.map { $0.title+($0.minimized ? "↓":"")+($0.selected ? "*":"") },
                "display",frames)
            send("report")
            await wait(0.07)
        }
        let start = await scan()
        guard start.windows.count == letters.count,
            let a = start.windows.first(where:{ $0.title == "Amber" }),
            let b = start.windows.first(where:{ $0.title == "Birch" }),
            let c = start.windows.first(where:{ $0.title == "Cedar" }),
            let d = start.windows.first(where:{ $0.title == "Dune" }) else {
            await report("Missing targets")
            failed = true
            return
        }
        if closeTest { await testClose(owner,windows:[a,b,c,d]); return }
        func choose(_ candidate:Candidate, seconds:Double = 0.8) async {
            let snap = await scan()
            guard let next = snap.windows.first(where:{ $0.id == candidate.id }) else {
                print("Missing identity",candidate.title);failed = true;return
            }
            if CommandLine.arguments.contains("--full") {
                print("Selecting",candidate.title,"other",next.isOtherSpace,"full",next.fullScreen,"has menu",next.menu != nil,
                    "identity",candidate.id.token,"before",activation.busy)
            }
            let started = Date()
            activation.open(next,from:snap.windows.first(where:\.selected))
            await wait(seconds)
            while activation.busy && Date().timeIntervalSince(started) < 5 { await wait(0.1) }
            if CommandLine.arguments.contains("--full") {
                print("Verified after",String(format:"%.2f",Date().timeIntervalSince(started)))
            }
            if !next.focused {
                print("Wrong target",candidate.title,"still pending",activation.busy)
                failed = true
            }
            await report("Choose "+candidate.title)
        }
        await report("Cold")
        if !owner.isActive { await choose(a,seconds:1.15) }
        guard owner.isActive else { print("Could not activate fixture");failed = true;return }
        if CommandLine.arguments.contains("--switch") {
            await testSwitch(owner)
            return
        }
        if CommandLine.arguments.contains("--preload") {
            await testPreload(owner)
            return
        }
        if CommandLine.arguments.contains("--memory") {
            if !a.focused { await choose(a) }
            await testMemory(owner,catalog:catalog)
            return
        }
        if CommandLine.arguments.contains("--rapid") {
            if !a.focused { await choose(a) }
            send("min Cedar")
            await wait(0.65)
            send("min Birch")
            await wait(0.65)
            await report("Before return")
            let prepared = await scan()
            guard a.focused, let staged = prepared.windows.first(where:{ $0.id == b.id }) else {
                print("Missing initial pair");failed = true;return
            }
            activation.open(staged,from:a)
            guard let back = activation.returnAction() else { failed = true;return }
            await wait(0.15)
            back()
            var sawB = false
            for _ in 0..<90 {
                if b.focused { sawB = true }
                if !activation.busy { break }
                await wait(0.04)
            }
            await report("After return")
            guard sawB, a.focused, !activation.busy else {
                print("Return failed",sawB,a.focused,activation.busy);failed = true;return
            }

            // Close the selected window after freezing the list. A different
            // window with exactly the same title must not take its place.
            await choose(c)
            send("equal Birch")
            await wait(0.3)
            let sameTitle = await scan()
            guard let stale = sameTitle.windows.first(where:{ $0.id == b.id }),
                stale.rawTitle == a.rawTitle, stale.handle?.isValid == true, c.focused else {
                print("Missing duplicate");failed = true;return
            }
            send("close Birch")
            await wait(0.35)
            guard stale.handle?.isValid == false else { print("Close failed");failed = true;return }
            var rejections = 0
            activation.error = { _ in rejections += 1 }
            activation.open(stale,from:c)
            await wait(0.45)
            await report("After stale selection")
            guard rejections == 1, !activation.busy, c.focused, a.handle?.isValid == true else {
                print("Unexpected fallback",rejections);failed = true;return
            }
            print("Closed namesake rejected, original focus preserved")
            return
        }
        if CommandLine.arguments.contains("--full") {
            let cold = CommandLine.arguments.contains("--cold")
            send("full Amber")
            await wait(1.95)
            if cold { catalog.clear() }
            await report("Full A")
            let loaded = await scan()
            print("Full screen",loaded.windows.filter(\.fullScreen).map(\.title),"menu-only",
                loaded.windows.filter(\.isOtherSpace).map(\.title))
            let check = loaded.windows.first(where:{ $0.title == "Birch" })
            let again = await scan()
            let second = again.windows.first { $0.title == "Birch" }
            print("B",b.id.token,check?.id.token ?? 0,second?.id.token ?? 0,
                "menu",b.menu != nil,check?.menu?.matches(b.menu) == true,second?.menu?.matches(check?.menu) == true,
                "old AX",b.handle?.isValid == true,b.window?.name == b.title)
            if loaded.windows.contains(where:{ $0.title == "Amber" && $0.fullScreen }) {
                await choose(check ?? b,seconds:1.4)
                let returned = await scan()
                let after = returned.windows.first { $0.title == "Birch" }
                print("After B",after?.id.token ?? 0,"menu",check?.menu?.matches(after?.menu) == true,
                     "same AX",b.window?.matches(after?.window) == true)
                let mark = after?.menu?.read(kAXMenuItemMarkCharAttribute,as:String.self) ?? ""
                print("Menu mark",mark.unicodeScalars.map(\.value),"active",after?.window?.read(kAXMainAttribute,as:Bool.self) == true,
                    "unique targets",returned.windows.filter { $0.title == "Birch" }.count)
                await choose(returned.windows.first(where:{ $0.title == "Amber" }) ?? a,seconds:1.4)
                if a.window?.read("AXFullScreen",as:Bool.self) == true {
                    send("full Amber")
                    await wait(2.1)
                }
                await report("Restored")
                if (!cold && b.id != check?.id) || check?.id != after?.id { failed = true }
            } else { failed = true }
            return
        }
        if CommandLine.arguments.contains("--stage") {
            guard Access.allowed("com.apple.WindowManager"),CGPreflightScreenCaptureAccess() else {
                print("Stage metadata unavailable");failed = true;return
            }
            send("min Birch")
            await wait(0.7)
            if !CommandLine.arguments.contains("--one") {
                send("min Cedar")
                await wait(0.7)
            }
            await report("Stage strip")
            func stageItem(_ name:String) -> AXUIElement? {
                let items = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                    kCGNullWindowID) as? [[String:Any]] ?? []
                let matches = items.filter {
                    $0["kCGWindowOwnerPID"] as? Int32 == owner.processIdentifier &&
                    $0["kCGWindowLayer"] as? Int == 0 && $0["kCGWindowName"] as? String == name
                }
                guard matches.count == 1, let info = matches[0]["kCGWindowBounds"] as? [String:Any],
                      let bounds = CGRect(dictionaryRepresentation:info as CFDictionary),
                      bounds.width < 230,bounds.width > 40 else { return nil }
                print(name,"CG",bounds)
                var result: AXUIElement?
                let error = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
                    Float(bounds.midX),Float(bounds.midY),&result)
                guard error == .success, let item = result,item.role == kAXButtonRole else { return nil }
                var pid:pid_t = 0
                AXUIElementGetPid(item,&pid)
                guard NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "com.apple.WindowManager" else { return nil }
                let siblings = item.child(kAXParentAttribute)?.children.filter { letters.contains($0.name) } ?? []
                print("Stage title",letters.contains(item.name) ? item.name:"-", "siblings",siblings.map(\.name))
                return item
            }
            let target = stageItem("Birch")
            let other = stageItem("Cedar")
            print("same group",target?.matches(other) == true)
            if let target, CommandLine.arguments.contains("--select"), target.name == "Birch" {
                let status = target.perform(kAXPressAction)
                print("Stage press",status.rawValue)
                await wait(1)
                await report("After stage selection")
                if !b.focused { failed = true }
                if let back = stageItem("Amber"),back.name == "Amber" {
                    print("Back",back.perform(kAXPressAction).rawValue)
                    await wait(1)
                    await report("After stage return")
                    if !a.focused { failed = true }
                }
            }
            return
        }
        if CommandLine.arguments.contains("--methods") {
            let ax = Access.element(owner.processIdentifier)
            print("Test menu",WindowMenu.items(of:ax).map(\.name))
            for method in ["menu","main","focused","raise"] {
                send("front Amber")
                await wait(0.35)
                send("min Birch")
                await wait(0.7)
                await report("Prepared "+method)
                let result: AXError?
                switch method {
                case "menu": result = WindowMenu.unique("Birch",in:ax)?.perform(kAXPressAction)
                case "main": result = b.window?.set(kAXMainAttribute,true)
                case "focused": result = b.window?.set(kAXFocusedAttribute,true)
                default: result = b.window?.perform(kAXRaiseAction)
                }
                print("Action",method,result?.rawValue ?? 1)
                await wait(0.86)
                await report("Result "+method)
                if !b.focused { await choose(b) }
            }
            let result = c.window?.set(kAXMinimizedAttribute,true)
            print("AX minimize",result?.rawValue ?? 1)
            await wait(0.65)
            await report("AX minimized")
            await choose(c)
            return
        }
        send("min Birch")
        await wait(0.65)
        send("reduce Cedar")
        await wait(0.65)
        await report("Minimize B+C")
        await choose(b)
        await choose(a)
        await choose(b)
        await choose(c)
        await choose(d)
        await choose(a)
        send("hide")
        await wait(0.5)
        await report("Hidden")
        await choose(c,seconds:1.0)
        send("equal Birch")
        await wait(0.28)
        await report("Equal titles A+B")
        await choose(b)
        await choose(a)
        send("rename Birch")
        await wait(0.26)
        send("close Birch")
        await wait(0.38)
        let closed = await scan()
        if closed.windows.contains(where:{ $0.id == b.id }) || b.handle?.isValid == true {
            print("Closed identity still available");failed = true
        }
        await report("Closed B")
    }
}
