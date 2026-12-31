import AppKit
import SwiftUI

// Two-process integration test: the child owns only disposable sample documents.
// The parent uses the same catalog, selection, restoration and focus code as the app.
// A pipe controls fixture state and reports the child's actual key window.
@main
struct NativeTest {
    static let identifier = "local.stageleft.fixture"
    static let otherIdentifier = "local.stageleft.groupfixture"
    static let groupTest = CommandLine.arguments.contains("--dock-groups")
    static let filterTest = CommandLine.arguments.contains("--app-filter")
    static let otherChild = Process()
    static let otherCommands = Pipe()
    static var groupPointer:CGPoint?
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
        if Bundle.main.bundleIdentifier == identifier || Bundle.main.bundleIdentifier == otherIdentifier {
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
        func fixture(_ name:String,_ bundle:String) throws -> URL {
            let contents = executable.deletingLastPathComponent().appendingPathComponent(name+".app/Contents")
            let path = contents.appendingPathComponent("MacOS/"+name)
            try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
            let plist:[String:Any] = ["CFBundleIdentifier":bundle,"CFBundleName":name,
                "CFBundleExecutable":name,"CFBundlePackageType":"APPL","CFBundleVersion":"1",
                "LSUIElement":backgroundFixture]
            try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
                .write(to:contents.appendingPathComponent("Info.plist"),options:.atomic)
            try Data(contentsOf:executable).write(to:path,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:path.path)
            return path
        }
        child.executableURL = try fixture("StageLeftFixture",identifier)
        child.arguments = keyboardClose ? ["--close","--keyboard"] : closeTest ? ["--close"] : []
        if filterTest { child.arguments = ["--app-filter"] }
        if CommandLine.arguments.contains("--peek") { child.arguments?.append("--peek") }
        child.standardInput = commands
        child.standardOutput = events
        if groupTest {
            groupPointer = NSEvent.mouseLocation
            child.arguments = ["--dock-groups"]
            otherChild.executableURL = try fixture("StageLeftPeer",otherIdentifier)
            otherChild.arguments = ["--dock-groups"]
            otherChild.standardInput = otherCommands
            otherChild.standardOutput = FileHandle.nullDevice
            try otherChild.run()
        }
        try child.run()
        let started = Date()
        events.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil;return }
            if let text = String(data:data,encoding:.utf8) { print(text,terminator:""); fflush(stdout) }
        }
        Task { @MainActor in
            await test(original:original)
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier == child.processIdentifier || front == NSRunningApplication.current ||
                (otherChild.isRunning && front.processIdentifier == otherChild.processIdentifier) {
                original.activate(options:[])
            }
            if child.isRunning { send("quit") }
            if otherChild.isRunning { otherCommands.fileHandleForWriting.write(Data("quit\n".utf8)) }
            await wait(0.5)
            if child.isRunning { child.terminate() }
            if otherChild.isRunning { otherChild.terminate() }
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
            if filterTest && index != 0 { continue }
            let frame = index == 3 ? other:first
            let wide = CommandLine.arguments.contains("--peek") && index < 2 && frame.width > 1980
            let width:CGFloat = wide ? 940:628
            let x = index == 1 ? frame.midX+12 : frame.midX-width-46
            let y = index == 2 ? frame.midY-336 : frame.midY+18
            let rect = NSRect(x:max(frame.minX+14,x),y:y,width:width,height:285)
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
            if !backgroundFixture && !groupTest {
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
                    case "primary","secondary":
                        let screen = words.first == "secondary" ? other:first
                        let x = words.last == "Birch" ? screen.midX+12:screen.midX-300
                        target?.setFrameOrigin(CGPoint(x:x,y:screen.midY-140))
                    case "cover":
                        if let frame = sample["Birch"]?.frame { target?.setFrame(frame,display:true) }
                        target?.makeKeyAndOrderFront(nil)
                    case "equal": target?.title = letters[0]
                    case "repaint":
                        target?.backgroundColor = NSColor(srgbRed:0.95,green:0.08,blue:0.1,alpha:1)
                        target?.display()
                    case "mail":
                        for (index,title) in ["Inbox","Message","","Message"].enumerated() {
                            guard let w = sample[letters[index]] else { continue }
                            w.title = title
                            if index == 3,let frame = sample["Birch"]?.frame {
                                w.setFrameOrigin(CGPoint(x:frame.minX,y:frame.minY-frame.height-22))
                            }
                        }
                    case "private": target?.sharingType = .none
                    case "disable": target?.standardWindowButton(.closeButton)?.isEnabled = false
                    case "rename": target?.title = words.last ?? ""
                    case "close": target?.close()
                    case "reopen": target?.orderBack(nil)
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
        let crossings = CommandLine.arguments.contains("--crossings")
        if crossings {
            // Listen for real Space changes. Keep both global input hooks off.
            engine.start()
            prefs.changed = nil
            prefs.value.keyboard.style = .list
            prefs.value.dock.style = .list
        } else { engine.configure() }
        defer { engine.stop() }
        let picker = engine.picker
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        prefs.value.keyboard.enabled = true
        prefs.value.dock.enabled = true
        engine.keyboard.accept = { owner.isActive && !owner.isTerminated }
        engine.notice = { print("Switch error",$0); failed = true }
        let titles = CommandLine.arguments.contains("--titles")
        if titles {
            prefs.value.setPreviews(false)
            prefs.value.rememberPreviews = true
            prefs.value.preloadAtLaunch = true
            picker.thumbnails.memory.configure(settings:prefs.value,running:true,apps:[owner])
            picker.thumbnails.memory.focus(owner)
        }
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
        if CommandLine.arguments.contains("--shortcut-burst") {
            let ax = Access.element(owner.processIdentifier)
            for _ in 0..<2000 { engine.observer.notify(kAXUIElementDestroyedNotification,ax) }
            press(50)
            for _ in 0..<50 where !picker.shown { await wait(0.01) }
            check(picker.shown && a.focused && picker.model.selected == b.id,"held shortcut after AX burst")
            release()
            for _ in 0..<40 where !b.focused { await wait(0.01) }
            check(b.focused,"release reaches the selected window")
            press(50)
            press(50)
            for _ in 0..<50 where !picker.shown { await wait(0.01) }
            check(picker.shown && picker.model.selected != a.id && b.focused,"multiple steps during focus verification")
            press(53)
            release()
            await wait(0.32)
            check(b.focused && !picker.shown && !engine.activation.busy,"Escape clears pending return")
            return
        }
        if crossings {
            let count = CommandLine.arguments.contains("--twenty") ? 20:2
            let anchor = Anchor(edge:.bottom,icon:CGRect(x:screen.frame.midX,y:0,width:40,height:40),display:screen)
            send("full Amber")
            await wait(1.95)
            for step in 0..<count {
                let expected = step.isMultiple(of:2) ? b:a
                let dock = [0,3].contains(step%4)
                guard owner.isActive, !failed, !engine.activation.busy,
                      a.window?.read("AXFullScreen",as:Bool.self) == true else {
                    print("Fixture left the test Space");failed = true;break
                }
                if step%4 == 0 { engine.catalog.clear() }
                let rows = await scan()
                guard let target = rows.first(where:{ $0.title == expected.title }), target.isOtherSpace else {
                    print("Missing off-Space target",expected.title);failed = true;break
                }
                if dock { engine.hover(owner,at:anchor) } else { press(50) }
                for _ in 0..<64 where !picker.shown { await wait(0.02) }
                guard picker.shown, let id = picker.model.cards.first(where:{ $0.title == expected.title })?.id else {
                    print("Missing card",step);failed = true;break
                }
                if dock { picker.model.click(id) }
                else {
                    for _ in 0..<4 where picker.model.selected != id { press(50) }
                    guard picker.model.selected == id else { print("Selection failed");failed = true;break }
                    release()
                }
                let started = ProcessInfo.processInfo.systemUptime
                if step.isMultiple(of:2) {
                    await wait(0.43)
                    for _ in 0..<16 where !b.focused { await wait(0.02) }
                    guard b.focused, engine.activation.busy else { print("Missed transition");failed = true;break }
                    send("cover Cedar")
                    for _ in 0..<24 where !c.focused && engine.activation.busy { await wait(0.01) }
                    guard c.focused else { print("No competing key window");failed = true;break }
                }
                for _ in 0..<100 where engine.activation.busy { await wait(0.04) }
                await wait(0.14)
                let after = await scan()
                let correct = !failed && !engine.activation.busy && !picker.shown &&
                    NSWorkspace.shared.frontmostApplication == owner && expected.focused &&
                    after.first(where:\.selected)?.window?.matches(expected.window) == true
                print("Crossing",step+1,dock ? "Dock":"Keyboard",expected.title,target.window == nil ? "cold":"known",
                      Int((ProcessInfo.processInfo.systemUptime-started)*1000),"ms",correct ? "PASS":"FAIL")
                send("report")
                guard correct else { failed = true;break }
            }
            engine.cancel()
            engine.activation.cancel()
            if owner.isActive, a.focused, a.window?.read("AXFullScreen",as:Bool.self) == true {
                send("full Amber")
                await wait(1.9)
            }
            return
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
        if titles { check(picker.model.style == .list && picker.thumbnails.captureCount == 0,"keyboard titles only") }
        if CommandLine.arguments.contains("--keyboard-peek") {
            if titles {
                await wait(0.5)
                check(!picker.peek.shown && picker.thumbnails.captureCount == 0,"no keyboard peek in a list")
            } else {
                for _ in 0..<150 where !picker.peek.shown { await wait(0.02) }
                check(picker.peek.target == b.id && picker.model.hover == nil && a.focused,
                      "keyboard alone reveals selected window without focus")
                press(123)
                await wait(0.13)
                check(picker.model.selected != b.id && !picker.peek.shown,"arrow hides previous detail")
                press(124)
                await wait(0.22)
                check(!picker.peek.shown && picker.model.selected == b.id,"dwell restarts on selection change")
                for _ in 0..<125 where !picker.peek.shown { await wait(0.02) }
                check(picker.peek.target == b.id && a.focused,"no stale keyboard preview")
                picker.model.point(at:a.id,inside:true)
                for _ in 0..<125 where !picker.peek.shown { await wait(0.02) }
                check(picker.peek.target == a.id && picker.model.selected == b.id && a.focused,
                      "pointer takes over without changing keyboard choice")
            }
            press(53);release()
            await wait(0.1)
            check(!picker.shown && !picker.peek.shown && a.focused,"Escape closes keyboard preview")
            prefs.value.keyboard.peek = false
            press(50)
            await wait(1)
            check(picker.shown && !picker.peek.shown && a.focused,"disabled keyboard peek")
            press(53);release()
            return
        }
        let peek = CommandLine.arguments.contains("--peek")
        if peek {
            // A refresh replaces an existing thumbnail. Start the dwell
            // clock only when the first frame is available.
            for _ in 0..<600 where picker.model.cards.contains(where:{ $0.id == b.id && $0.loading }) {
                await wait(0.02)
            }
            picker.model.clearPointer()
            picker.model.point(at:b.id,inside:true)
            await wait(0.23)
            check(!picker.peek.shown && a.focused,"no premature peek")
            picker.model.point(at:b.id,inside:false)
            await wait(0.28)
            check(!picker.peek.shown,"mouseleave cancels dwell")
            picker.model.point(at:b.id,inside:true)
            // Same hovered window, new image between detail preparation and
            // the 400 ms dwell deadline. No additional pointer movement.
            await wait(0.315)
            if let i = picker.model.cards.firstIndex(where:{ $0.id == b.id }),
               let frame = picker.model.cards[i].liveFrame {
                picker.model.cards[i].image = NSImage(cgImage:frame,size:.zero)
                picker.model.cards[i].liveFrame = frame
                picker.thumbnails.onReady(b.id)
            } else { check(false,"missing source to refresh") }
            for _ in 0..<115 where !picker.peek.shown { await wait(0.01) }
            check(picker.peek.shown && picker.peek.target == b.id && picker.model.selected == b.id &&
                  picker.peek.overlay?.ignoresMouseEvents == true && picker.peek.overlay?.canBecomeKey == false &&
                  picker.peek.overlay?.level.rawValue == picker.panel.level.rawValue-1 && a.focused,
                  "stationary pointer follows a refreshed frame and preserves focus")
            check(picker.panel.sharingType == .none && picker.peek.overlay?.sharingType == NSWindow.SharingType.none,
                  "picker and large preview exclude capture by default")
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
        if titles {
            check(picker.model.style == .list && picker.thumbnails.captureCount == 0 &&
                  picker.thumbnails.memory.count == 0 && picker.model.cards.allSatisfy { !$0.loading && $0.image == nil },
                  "Dock titles without snapshots, preload or cache")
        }
        if peek {
            for _ in 0..<125 where picker.model.cards.contains(where:\.loading) { await wait(0.02) }
            // SwiftUI can deliver a real hover when the transparent fixture
            // appears under the pointer. Start the timed gesture from outside.
            picker.model.clearPointer()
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
            check((picker.peek.imageSize?.width ?? 0) > 550 && picker.thumbnails.captureCount-calls <= 1,"at most one sharper still")
            if let view = picker.peek.overlay?.contentView as? NSHostingView<PeekView> {
                let area = view.rootView.frame
                print("Dock detail points",area.size)
                check(area.width <= 900 && !area.intersects(picker.panel.frame),"detail avoids picker")
                if screen.visibleFrame.width > 1980,screen.backingScaleFactor == 2 {
                    check(area.width == 900 && picker.thumbnails.captureCount-calls == 1,"full Retina detail")
                }
            } else { check(false,"missing detail view") }
            picker.model.point(at:b.id,inside:true,close:true)
            await wait(0.5)
            check(!picker.peek.shown && picker.peek.imageSize == nil && a.focused,"no peek over close")
            picker.model.point(at:b.id,inside:false,close:true)
            for _ in 0..<115 where !picker.peek.shown { await wait(0.01) }
            check(picker.peek.shown && picker.model.thumbnailOnly == nil,"return to tile")
            if let i = picker.model.cards.firstIndex(where:{ $0.id == a.id }) {
                let old = picker.model.cards[i]
                picker.model.clearPointer()
                let reuse = await picker.thumbnails.existingFrame(for:a.id)
                check((reuse?.width ?? 0) >= 600,"full-density card is reusable")
                picker.model.cards[i].image = nil
                picker.model.cards[i].loading = true
                picker.model.point(at:a.id,inside:true)
                await wait(0.47)
                check(!picker.peek.shown,"late frame does not dim an empty screen")
                picker.model.cards[i] = old
                picker.thumbnails.onReady(a.id)
                for _ in 0..<70 where !picker.peek.shown { await wait(0.01) }
                check(picker.peek.shown && picker.peek.target == a.id && a.focused,"late frame without mouse movement")
                picker.model.clearPointer()
                picker.model.cards[i].image = NSImage(size:CGSize(width:192,height:132))
                picker.model.cards[i].rememberedAt = Date()
                let before = picker.thumbnails.captureCount
                picker.model.point(at:a.id,inside:true)
                await wait(0.52)
                check(!picker.peek.shown && picker.peek.imageSize == nil && picker.model.peekHint(picker.model.cards[i]) != nil &&
                      before == picker.thumbnails.captureCount && a.focused,"no enlargement for a cached tile")
                picker.model.cards[i] = old
                picker.thumbnails.onReady(a.id)
                for _ in 0..<90 where !picker.peek.shown { await wait(0.01) }
                check(picker.peek.target == a.id && picker.model.thumbnailOnly == nil && a.focused,
                      "a sharp frame replaces the hint without pointer movement")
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
        for _ in 0..<600 where memory.preparing { await wait(0.02) }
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
        for _ in 0..<500 where picker.model.cards.contains(where:\.loading) { await wait(0.02) }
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
        let refresh = CommandLine.arguments.contains("--refresh")
        if refresh { prefs.value.refreshOnLeave = true }
        let engine = Switcher(prefs)
        let thumbnails = engine.picker.thumbnails
        let memory = thumbnails.memory
        // The child isn't in the launch set. Discover it on focus using
        // the production policy, without subscribing to real app changes.
        func configure() { memory.configure(settings:prefs.value,running:true,apps:[]) }
        // Time only the cache population here. The reveal and dwell deadlines
        // below are independent of macOS starting its screenshot service.
        func awaitSnapshots(_ store:FocusedPreviews,_ count:Int = 1) async {
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<600 where store.count < count { await wait(0.02) }
            print("Focus cache count",store.count,"ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
        }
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
        await awaitSnapshots(memory)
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
        if refresh {
            guard let window = memory.storedWindow(for:a),let first else {
                check(false,"missing initial frame");return
            }
            // Change the old window while it still has focus. A new date
            // alone would not prove the latest window content was captured.
            func repainted(_ image:CGImage) -> Bool {
                guard let context = CGContext(data:nil,width:8,height:8,bitsPerComponent:8,bytesPerRow:32,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image,in:CGRect(x:0,y:0,width:8,height:8))
                guard let bytes = context.data?.assumingMemoryBound(to:UInt8.self) else { return false }
                let i = (8*4+6)*4
                return bytes[i] > 170 && bytes[i+1] < 90 && bytes[i+2] < 90
            }
            var updates = 0
            let forward = memory.updated
            memory.updated = { target,image,date in
                if target.id == window.id { updates += 1 }
                forward?(target,image,date)
            }
            send("repaint Amber")
            await wait(0.3)
            check(saved.map { !repainted($0.image) } == true && updates == 0,"no continuous capture")
            send("front Birch")
            for _ in 0..<80 where !b.focused { await wait(0.015) }
            guard b.focused else { check(false,"second window not focused");return }
            memory.focus(owner)
            memory.focus(owner)
            await awaitSnapshots(memory,2)
            for _ in 0..<100 where updates == 0 { await wait(0.025) }
            memory.focus(owner)
            await wait(0.4)
            guard let after = await memory.preview(a,hiddenOnly:false) else {
                check(false,"lost original snapshot");return
            }
            if updates == 0,await PreviewCapture().availability(window) == .hidden {
                check(after.date == first,"hidden old window retains last good frame")
            } else {
                check(updates == 1 && after.date > first && repainted(after.image),"exactly one fresh exit frame")
            }
            check(memory.count == 2 && b.focused,"refresh preserves focus")
            send("front Amber")
            for _ in 0..<80 where !a.focused { await wait(0.015) }
            memory.focus(owner)
            await wait(0.01)
            prefs.value.setPrivacy(.titlesOnly,for:identifier)
            configure()
            await wait(0.5)
            check(memory.count == 0,"privacy change cancels pending captures")
            return
        }
        if CommandLine.arguments.contains("--peek-spaces") {
            send("front Birch")
            await wait(0.38)
            send("full Birch")
            await wait(1.95)
            if let remote = await scan().first(where:{ $0.id == a.id }),remote.isOtherSpace,
               remote.window?.matches(a.window) == true,b.focused {
                let picker = engine.picker
                picker.panel.alphaValue = 0
                picker.panel.ignoresMouseEvents = true
                picker.present([remote],selection:remote.id,options:prefs.value,anchor:nil)
                picker.model.point(at:remote.id,inside:true)
                for _ in 0..<105 where !picker.peek.shown { await wait(0.015) }
                check(picker.model.cards.first?.rememberedAt == first && picker.peek.shown &&
                      picker.peek.target == remote.id && b.focused && thumbnails.captureCount == 0,
                      "other Space uses only the verified prior snapshot")
                picker.hide()
            } else { check(false,"missing retained off-Space AX identity") }
            if b.window?.read("AXFullScreen",as:Bool.self) == true {
                send("full Birch")
                await wait(1.95)
            }
            return
        }
        send("equal Birch")
        send("front Birch")
        await wait(0.5)
        guard b.focused, a.window?.name == b.window?.name else {
            print("Missing same-title pair"); failed = true; return
        }
        check(await memory.preview(b,hiddenOnly:false) == nil,"no fallback by title")
        memory.focus(owner)
        await awaitSnapshots(memory,2)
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
        if let view = picker.peek.overlay?.contentView as? NSHostingView<PeekView> {
            let area = view.rootView.frame
            print("Hidden detail points",area.size)
            check(area.width <= 900 && !area.intersects(picker.panel.frame) && !view.rootView.note.isEmpty,
                  "hidden detail fits and shows capture time")
            if let screen = picker.panel.screen,screen.visibleFrame.width > 1980,screen.backingScaleFactor == 2,
               CommandLine.arguments.contains("--peek") {
                check(area.width == 900,"full hidden Retina detail")
            }
        } else { check(false,"missing hidden detail view") }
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
        await awaitSnapshots(memory)
        check(memory.count == 1,"resume")
        check(model.cards[0].image != nil && model.cards[0].rememberedAt != nil &&
              thumbnails.captureCount == prior,"focus fills a missing card without reopening")
        memory.forget(owner.processIdentifier)
        check(memory.count == 0 && model.cards[0].image == nil,"termination")
        thumbnails.clear()
        memory.focus(owner)
        await awaitSnapshots(memory)
        let populated = memory.count == 1
        // Call only this instance's handler. Never lock the real session.
        engine.lock()
        check(populated && !engine.isRunning && memory.count == 0,"session lock handler")
        var permission = true
        let restricted = FocusedPreviews(screenAccess:{ permission })
        restricted.configure(settings:prefs.value,running:true,apps:[])
        restricted.focus(owner)
        await awaitSnapshots(restricted)
        let before = restricted.count
        permission = false
        await wait(1.25)
        check(before == 1 && restricted.count == 0,"simulated revocation with picker closed")
    }

    // Test only the disposable app. Never enumerate a user's mailbox or
    // print a document title. Match every screenshot to its real server ID.
    @MainActor static func testMail(_ owner:NSRunningApplication,catalog:Catalog,windows:[Candidate]) async {
        guard owner.processIdentifier == child.processIdentifier,owner.bundleIdentifier == identifier,
              CGPreflightScreenCaptureAccess() else { failed = true; return }
        func check(_ condition:Bool,_ label:String) {
            print("Mail fixture",label,condition ? "PASS":"FAIL")
            if !condition { failed = true }
        }
        send("mail")
        await wait(0.55)
        let snapshot = await withCheckedContinuation { reply in
            catalog.queue.async(execute:DispatchWorkItem { reply.resume(returning:catalog.scan(owner,forPicker:.grid)) })
        }
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly,kCGNullWindowID) as? [[String:Any]] ?? []
        let own = rows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == owner.processIdentifier &&
                                $0[kCGWindowLayer as String] as? Int == 0 }
        var candidates = [Candidate]()
        var ids = [WindowID:CGWindowID]()
        for (index,old) in windows.enumerated() {
            guard let row = snapshot.windows.first(where:{ $0.window?.matches(old.window) == true }),
                  row.selectable,let bounds = row.bounds,let target = row.handle,target.isValid else {
                check(false,"missing live document"); return
            }
            let sources = own.filter { record in
                guard let info = record[kCGWindowBounds as String] as? [String:Any] else { return false }
                return CGRect(dictionaryRepresentation:info as CFDictionary) == bounds
            }
            guard sources.count == 1,let source = sources.first,
                  let id = source[kCGWindowNumber as String] as? CGWindowID else {
                check(false,"missing unique surface"); return
            }
            ids[row.id] = id
            // AX can omit a title that the server has, or provide a draft
            // title that the capture surface lacks. Force the portable path.
            let title = index == 0 ? "" : index == 2 ? "Draft" : row.rawTitle
            candidates.append(Candidate(id:row.id,app:owner,window:row.window,closeButton:nil,
                captureID:nil,menu:row.menu,title:row.title,rawTitle:title,bounds:bounds,
                minimized:false,fullScreen:false,selected:row.selected,isOtherSpace:false,selectable:true))
        }
        check(Set(ids.values).count == 4,"four distinct surfaces")
        let picker = PickerPanel()
        defer { picker.hide() }
        var options = Options()
        options.keyboard.style = .grid
        func prepare(_ list:[Candidate]) async {
            let start = ProcessInfo.processInfo.systemUptime
            let reads = picker.thumbnails.captureCount
            picker.prepare(list,selection:list.first?.id,options:options,anchor:nil)
            var ready:Int?
            for _ in 0..<500 where picker.model.cards.contains(where:\.loading) {
                if ready == nil,picker.thumbnails.captureCount > reads {
                    ready = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                }
                await wait(0.02)
            }
            print("Mail sources",list.map { picker.thumbnails.sources.sourceID(for:$0.id) == ids[$0.id] },
                  "loading",picker.model.cards.filter(\.loading).count,"requests",picker.thumbnails.captureCount-reads,
                  "first request ms",ready ?? -1,
                  "ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
        }
        await prepare(candidates)
        for (i,candidate) in candidates.enumerated() {
            let card = picker.model.cards.first { $0.id == candidate.id }
            check(card?.image != nil && picker.thumbnails.sources.sourceID(for:candidate.id) == ids[candidate.id],
                  ["list without AX title","first message","draft without server title","second message"][i])
        }
        picker.hide()
        send("private Birch")
        await wait(0.25)
        let protected = candidates[1]
        guard let id = ids[protected.id],
              let record = (CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]])?.first else {
            check(false,"missing private window"); return
        }
        if record[kCGWindowSharingState as String] as? Int == 0 {
            let previous = picker.thumbnails.captureCount
            await prepare([protected])
            let card = picker.model.cards.first
            check(card?.enabled == true && card?.image == nil && card?.loading == false &&
                  card?.previewNote.isEmpty == false,"private message selectable by title only")
            check(picker.thumbnails.captureCount-previous <= 1,"no retry after sharing was withdrawn")
        } else { print("Mail fixture system did not report a private window") }
    }

    // Measure from macOS announcing the destination Space. The system slide
    // animation is outside the Dock's control. Use only our fixture's windows.
    @MainActor static func testDockZoom(_ owner:NSRunningApplication,engine:Switcher) async {
        let ax = Access.element(owner.processIdentifier)
        guard let host = engine.appDock.hosts.first,let window = ax.focused,window.name == "Amber",
              let initial = window.rect,owner.isActive,let cursor = CGEvent(source:nil)?.location else {
            print("Zoom fixture not frontmost");failed = true;return
        }
        let area = AppDockFitArea(display:Displays.flip(host.screen.frame),visible:Displays.flip(host.screen.visibleFrame),
                                  dock:Displays.flip(host.layout.frame),edge:host.layout.edge)
        let strip = area.recentWindows()
        var last = cursor
        defer {
            if let point = CGEvent(source:nil)?.location,point == last,point != cursor { CGWarpMouseCursorPosition(cursor) }
        }
        func doubleClick(_ frame:CGRect) async -> Bool {
            let point = CGPoint(x:frame.midX,y:frame.minY+13)
            for n in 1...2 {
                var hit:AXUIElement?,pid:pid_t = 0
                guard owner.isActive,window.matches(ax.focused),NSEvent.pressedMouseButtons == 0,
                      CGEvent(source:nil)?.location == last,
                      AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
                      let hit,AXUIElementGetPid(hit,&pid) == .success,pid == child.processIdentifier,
                      let down = CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:point,mouseButton:.left),
                      let up = CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:point,mouseButton:.left)
                else { print("Zoom target unavailable or desktop in use");return false }
                for event in [down,up] {
                    event.flags = []
                    event.setIntegerValueField(.mouseEventClickState,value:Int64(n))
                    event.post(tap:.cghidEventTap)
                }
                await wait(0.10)
                if CGEvent(source:nil)?.location == point { last = point }
            }
            await wait(0.65)
            return true
        }
        guard await doubleClick(initial),let expanded = window.rect else { failed = true;return }
        let safe = area.available(strip:strip)
        print("Zoom",initial,expanded,"safe area",safe,"strip",strip != nil)
        guard expanded.width > initial.width,expanded.height > initial.height,
              safe.insetBy(dx:-1,dy:-1).contains(expanded),expanded.width >= safe.width*0.9,
              window.matches(ax.focused),await doubleClick(expanded),let restored = window.rect else {
            failed = true;return
        }
        print("Restored",restored)
        guard WindowImageRef.sameFrame(initial,restored) else { failed = true;return }
        print("Native title-bar zoom, visible panel and restore PASS")
    }

    @MainActor static func testDockSpaces(_ owner:NSRunningApplication) async {
        let displays = CommandLine.arguments.contains("--dock-displays")
        let zoom = CommandLine.arguments.contains("--dock-zoom")
        guard !displays || (NSScreen.screens.count >= 2 && NSScreen.screensHaveSeparateSpaces) else {
            print("Two displays with separate Spaces required");failed = true;return
        }
        let suite = "local.stageleft.dockspaces.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.keyboard.enabled = false
        prefs.value.dock.enabled = false
        prefs.value.setPreviews(false)
        prefs.appDock.enabled = true
        prefs.appDock.hideSystemDock = false
        prefs.appDock.visibility = .always
        prefs.appDock.edge = zoom ? .left:.right
        prefs.appDock.allDisplays = displays
        prefs.appDock.showFolders = false
        let engine = Switcher(prefs)
        engine.appDock.applications = { [owner] }
        engine.notice = { print("Unexpected notice",$0);failed = true }
        @MainActor final class Timing {
            var space:TimeInterval?
            var full = false
        }
        let time = Timing(),center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main) { _ in
            MainActor.assumeIsolated {
                time.space = ProcessInfo.processInfo.systemUptime
                time.full = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
            }
        }
        defer { center.removeObserver(token);engine.stop() }
        engine.start()
        await wait(0.35)
        guard !engine.appDock.hosts.isEmpty,owner.isActive,
              engine.appDock.hosts.allSatisfy({ $0.window.isVisible && !$0.layout.keepsOpen(NSEvent.mouseLocation) }) else {
            print("Fixture inactive or pointer is on the test panel");failed = true;return
        }
        for host in engine.appDock.hosts { host.window.ignoresMouseEvents = true }
        // Stage Manager may initially place all documents on the last used
        // display, regardless of the initial NSWindow content rect.
        send("primary Amber")
        send(displays ? "secondary Dune":"primary Birch")
        send("front Amber")
        await wait(0.4)
        if zoom { await testDockZoom(owner,engine:engine);return }
        let ax = Access.element(owner.processIdentifier)
        let first = NSScreen.screens[0].frame
        let target = displays ? NSScreen.screens.last!.frame:first
        guard owner.isActive,let frame = ax.focused?.rect,first.contains(Displays.flip(frame)),
              let other = ax.windows.first(where:{ $0.name == (displays ? "Dune":"Birch") })?.rect,
              target.contains(Displays.flip(other)) else {
            print("Fixture not on expected displays");failed = true;return
        }
        send("full Amber")
        await wait(1.75)
        if displays {
            await testDockDisplays(owner,engine:engine)
            return
        }
        for i in 0..<6 {
            let desktop = i.isMultiple(of:2)
            let target = desktop ? "Birch":"Amber"
            let rows = await withCheckedContinuation { reply in
                engine.catalog.queue.async(execute:DispatchWorkItem {
                    reply.resume(returning:engine.catalog.scan(owner).windows)
                })
            }
            guard owner.isActive,!engine.activation.busy,!failed,
                  let row = rows.first(where:{ $0.title == target }),row.isOtherSpace,
                  let previous = engine.appDock.hosts.first,previous.window.isVisible != desktop else {
                print("Unexpected starting Space",i,"active",owner.isActive,"focus",AppDockActivity.focus(of:owner) as Any,
                      "other",rows.first(where:{ $0.title == target })?.isOtherSpace as Any,
                      "panel",engine.appDock.hosts.first?.window.isVisible as Any)
                failed = true;return
            }
            time.space = nil
            // Reproducible contention on the background window-count queue.
            // This does not stall the fixture or the system Accessibility service.
            if desktop,CommandLine.arguments.contains("--slow-count") {
                engine.appDock.activityQueue.async { Thread.sleep(forTimeInterval:0.85) }
            }
            let start = ProcessInfo.processInfo.systemUptime
            if CommandLine.arguments.contains("--external-change") {
                // Simulate selecting the fixture's own Window menu. The Dock
                // gets no advance knowledge of a StageLeft activation.
                engine.catalog.queue.async { _ = row.activate(ifCurrent:{ owner.isActive }) }
            } else {
                engine.activation.open(row,from:rows.first(where:\.selected))
            }
            var shown:TimeInterval?,onScreen:TimeInterval?
            for _ in 0..<400 {
                await wait(0.006)
                guard owner.isActive else { print("Interrupted");failed = true;return }
                if let host = engine.appDock.hosts.first,host.window.isVisible == desktop {
                    if shown == nil { shown = ProcessInfo.processInfo.systemUptime }
                    if desktop,onScreen == nil,host.window.windowNumber > 0,
                       let info = CGWindowListCopyWindowInfo(.optionIncludingWindow,
                            CGWindowID(host.window.windowNumber)) as? [[String:Any]],
                       info.first?[kCGWindowIsOnscreen as String] as? Bool == true {
                        onScreen = ProcessInfo.processInfo.systemUptime
                    }
                    if time.space != nil,!engine.activation.busy,(!desktop || onScreen != nil) { break }
                } else {
                    shown = nil
                    onScreen = nil
                }
            }
            guard let change = time.space,let shown,row.focused,let latest = engine.appDock.hosts.first,
                  latest.window.isVisible == desktop,(!desktop || onScreen != nil) else {
                print("Did not settle",i,time.space != nil,row.focused);failed = true;return
            }
            print("Dock Space",desktop ? "desktop":"full",String(format:"event %.1f ms, panel %.1f ms, delta %+.1f ms",
                  1000*(change-start),1000*(shown-start),1000*(shown-change)),
                  "system full",time.full,"same window",latest === previous)
            if let onScreen { print(String(format:"Dock WindowServer %.1f ms",1000*(onScreen-start))) }
            await wait(0.15)
        }
    }

    // Both documents are on active Spaces. Switching focus to Dune must
    // never bring the primary panel back, even for one layout pass.
    @MainActor static func testDockDisplays(_ owner:NSRunningApplication,engine:Switcher) async {
        func check(_ step:String,primary:Bool = false) -> Bool {
            let panels = engine.appDock.hosts.map(\.window.isVisible)
            guard owner.isActive,panels.count >= 2,panels.first == primary,panels.last == true else {
                print("Unexpected Dock visibility",step,panels);failed = true;return false
            }
            return true
        }
        guard check("full screen") else { return }
        send("front Dune")
        for _ in 0..<90 {
            await wait(0.01)
            guard check("focus on secondary") else { return }
        }
        let ax = Access.element(owner.processIdentifier)
        guard ax.focused?.name == "Dune",
              ax.windows.contains(where:{ $0.name == "Amber" && $0.read("AXFullScreen",as:Bool.self) == true }) else {
            print("Expected Dune in front and Amber still full screen");failed = true;return
        }
        // Starting without a focus history must also find Amber. No real
        // system Dock writer or user defaults are attached to this switcher.
        engine.appDock.stop()
        engine.appDock.configure(engine)
        for host in engine.appDock.hosts { host.window.ignoresMouseEvents = true }
        await wait(0.35)
        guard check("cold start with focus on secondary") else { return }
        for mode in [AppDockOptions.Visibility.smart,.always] {
            engine.prefs.appDock.visibility = mode
            await wait(0.45)
            guard check("change visibility with focus on secondary") else { return }
        }
        send("front Amber")
        await wait(0.45)
        guard check("focus on primary") else { return }
        send("full Amber")
        await wait(1.65)
        guard check("back on desktop",primary:true) else { return }
        print("Independent Dock visibility on both displays passed")
    }

    // Both apps own windows with the exact same four titles. No system
    // settings writer, real pins, mouse monitor or keyboard shortcut.
    @MainActor static func testDockGroups(_ owner:NSRunningApplication,_ peer:NSRunningApplication) async {
        let suite = "local.stageleft.groups.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.motion = false
        prefs.value.dock.style = .auto
        prefs.appDock.enabled = true
        prefs.appDock.hideSystemDock = false
        prefs.appDock.visibility = .always
        prefs.appDock.showFolders = false
        prefs.appDock.pinned = [identifier,otherIdentifier,"test.notrunning"]
        prefs.appDock.makeGroup(prefs.appDock.pinned,name:"Studio")
        let engine = Switcher(prefs),key = prefs.appDock.groups[0].id
        let bar = engine.appDock,picker = engine.picker
        bar.applications = { [peer,owner] }
        picker.panel.ignoresMouseEvents = true
        picker.panel.alphaValue = 0
        bar.configure(engine)
        defer { engine.cancel();engine.activation.cancel();bar.stop() }
        guard let host = bar.hosts.first else { failed = true;return }
        host.window.ignoresMouseEvents = true
        host.window.alphaValue = 0
        func check(_ label:String,_ ready:()->Bool) async -> Bool {
            for _ in 0..<90 {
                if ready() { print("Group",label,"PASS");return true }
                await wait(0.025)
            }
            print("Group",label,"FAIL",picker.model.cards.count,picker.model.style)
            failed = true
            return false
        }
        func separateIcons(_ enabled:Bool) {
            let before = prefs.appDock
            prefs.appDock.showGroupedAppsSeparately = enabled
            bar.settingsChanged(from:before)
        }
        guard await check("separate icons by default",{
            host.window.isVisible && host.layout.numberedItems == [.group(key),.app(otherIdentifier),.app(identifier)]
        }) else { return }
        separateIcons(false)
        guard await check("group only",{
            host.anchor(.group(key)) != nil && host.layout.numberedItems == [.group(key)] &&
                host.anchor(.app(identifier)) == nil && host.anchor(.app(otherIdentifier)) == nil &&
                bar.groupIcons[key]?.members.filter(\.running).count == 2
        }),
              let box = host.layout.rect(for:.group(key)) else { failed = true;return }
        let point = CGPoint(x:box.midX,y:box.midY)
        guard bar.hit(point) == nil else { print("Unexpected group hover by default");failed = true;return }
        prefs.appDock.groupPreviews = true
        guard let (target,anchor) = bar.hit(point),target == .group(key),anchor.group?.name == "Studio",
              bar.groupApps(key) == [owner,peer] else {
            print("No group target",host.engaged,bar.hit(point) != nil,bar.groupApps(key).count)
            failed = true;return
        }
        let first = owner.processIdentifier,second = peer.processIdentifier
        func idle() -> Bool {
            let events:[CGEventType] = [.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel]
            return NSEvent.pressedMouseButtons == 0 && NSEvent.mouseLocation == groupPointer &&
                events.allSatisfy { CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:$0) > 3 }
        }
        if CommandLine.arguments.contains("--group-numbers") {
            // Four real app shortcuts ahead of the test group. Feed only the
            // fifth slot to the callback, never send a key to another app.
            let before = prefs.appDock
            let ids = ["com.apple.finder","com.apple.TextEdit","com.apple.Preview","com.apple.calculator"]
            for id in ids { prefs.appDock.pin(id) }
            prefs.appDock.place(ids.map(AppDockItem.app),before:.group(key))
            prefs.appDock.numberKeys = .command
            prefs.appDock.groupPreviews = false
            prefs.appDock.recentGroupsFirst = true
            prefs.value.dock.enabled = false
            bar.settingsChanged(from:before)
            guard await check("slot 5 after four apps",{
                host.layout.numberedItems == ids.map(AppDockItem.app)+[.group(key)]
            }) else { return }
            func selected() -> String? {
                guard !engine.activation.busy,!picker.shown else { return nil }
                for app in [owner,peer] where app.isActive {
                    if let title = Access.element(app.processIdentifier).focused?.name,letters.contains(title) {
                        return (app == owner ? "A":"B")+title
                    }
                }
                return nil
            }
            func press(_ count:Int = 1) -> Bool {
                guard idle(),host.layout.numberedItems.last == .group(key),host.layout.numberedItems.count == 5 else {
                    print("Stop group shortcut test");failed = true;return false
                }
                for _ in 0..<count { bar.numberKeys.invoke(4) }
                return true
            }
            let prior = selected()
            var order = [String]()
            for index in 1...8 {
                let old = selected()
                guard press(),await check("number window \(index)",{
                    if let item = selected() { return item != old }
                    return false
                }),let item = selected(),!order.contains(item) else { failed = true;return }
                order.append(item)
            }
            guard Set(order).count == 8,prior != nil || order.first?.first == "A",
                  press(3),await check("three presses before first scan completes",{ selected() == order[2] }) else {
                failed = true;return
            }
            guard press(),await check("first request in flight",{ engine.activation.busy }),
                  press(),await check("repeat during activation",{ selected() == order[4] }) else { return }
            let active = owner.isActive ? identifier:otherIdentifier
            prefs.value.excluded[active] = [.dock]
            guard press(),await check("number skips excluded member",{
                selected() != nil && (active == identifier ? peer:owner).isActive
            }),idle() else { failed = true;return }
            prefs.value.excluded = [:]
            let close = letters.map { "close "+$0+"\n" }.joined()
            commands.fileHandleForWriting.write(Data(close.utf8))
            otherCommands.fileHandleForWriting.write(Data(close.utf8))
            guard await check("no open group windows",{
                Access.element(first).windows.isEmpty && Access.element(second).windows.isEmpty
            }),press(),await check("number opens empty group grid",{ host.groupPanel.current == key }) else { return }
            host.groupPanel.close()
            print("Group number full round PASS")
            return
        }
        let memory = picker.thumbnails.memory
        let capture = CGPreflightScreenCaptureAccess() && PreviewCapture.supported
        prefs.value.rememberPreviews = capture
        func configure() { memory.configure(settings:prefs.value,running:true,apps:[]) }
        configure()
        defer { memory.configure(settings:prefs.value,running:false) }
        // Stage Manager may never render the background fixture. Visit one
        // window in each app as a user would, without preloading other apps.
        if capture {
            for (index,app) in [peer,owner].enumerated() {
                guard idle() else { print("No focus change");failed = true;return }
                app.activate(options:[])
                let pipe = app == owner ? commands : otherCommands
                pipe.fileHandleForWriting.write(Data("front Amber\n".utf8))
                guard await check("focus fixture \(index+1)",{
                    app.isActive && Access.element(app.processIdentifier).focused?.name == "Amber"
                }) else { return }
                // Let the stage finish moving to its final size.
                await wait(0.55)
                guard idle(),app.isActive else { print("Desktop in use");failed = true;return }
                memory.focus(app)
                guard await check("remember fixture \(index+1)",{ memory.count >= index+1 }) else {
                    let source = PreviewCapture()
                    let focus = await source.focusedWindow(app)
                    print("Fixture active",app.isActive,"permitted",prefs.value.rememberAllowed(app.bundleIdentifier ?? ""),"focus",focus != nil)
                    if let focus { print("Ready",await source.readyForFocus(focus)) }
                    return
                }
                memory.leave()
            }
        }
        send("min Cedar")
        await wait(0.6)
        send("report")
        // Stage Manager can put Cedar on the strip without setting AXMinimized.
        // Its card must remain selectable and reflect the flag macOS reports.
        let minimized = Access.element(first).windows.first { $0.name == "Cedar" }?.minimized == true
        print("Group Cedar AXMinimized",minimized)
        let start = ProcessInfo.processInfo.systemUptime
        engine.hover(target,at:anchor,preparing:true)
        guard await check("prepared in group order",{
            !picker.shown && picker.model.name == "Studio" &&
            picker.model.cards.map(\.id.pid) == Array(repeating:first,count:4)+Array(repeating:second,count:4)
        }) else { return }
        print("Group preparation ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
        engine.showHover(target,at:anchor)
        guard await check("eight distinct cards",{
            let cards = picker.model.cards
            return picker.shown && Set(cards.map(\.id)).count == 8 && cards.allSatisfy { $0.appIcon != nil }
        }),await check("same titles from different apps",{
            picker.model.cards.filter { $0.title == "Amber" }.count == 2
        }),await check("minimize preserves Cedar",{
            picker.model.cards.contains {
                $0.id.pid == first && $0.enabled && $0.title == "Cedar" && $0.status.contains(tr("Свёрнуто","Minimized")) == minimized
            }
        }) else { return }
        if capture {
            guard await check("images from both apps",{
                Set(picker.model.cards.filter { $0.image != nil }.map(\.id.pid)) == [first,second]
            }) else {
                print("Group frames",picker.model.cards.map { ($0.id.pid == first,$0.title,$0.image != nil,$0.loading) })
                return
            }
        }
        bar.activate(.group(key),on:host)
        guard await check("click opens shortcuts",{ host.groupPanel.isShown && !picker.shown }) else { return }
        host.groupPanel.close()
        prefs.value.setPrivacy(.private,for:identifier)
        configure()
        engine.hover(target,at:anchor)
        guard await check("per-app privacy",{
            let cards = picker.model.cards
            return picker.shown && cards.count == 8 && cards.prefix(4).allSatisfy {
                $0.previewHidden && !$0.loading && $0.image == nil && $0.status.isEmpty && !letters.contains($0.title)
            } && (!capture || cards.suffix(4).contains { $0.image != nil })
        }) else { return }
        engine.cancel()
        prefs.value.excluded[identifier] = [.dock]
        prefs.value.setPrivacy(.titlesOnly,for:otherIdentifier)
        engine.hover(target,at:anchor,fileDrag:true)
        guard await check("exclusion, titles only and drag",{
            picker.shown && picker.model.fileDrag && picker.model.style == .list && picker.model.cards.count == 4 &&
            picker.model.cards.allSatisfy { $0.id.pid == second && $0.image == nil && letters.contains($0.title) }
        }) else { return }
        engine.cancel()
        prefs.value.excluded[otherIdentifier] = [.dock]
        engine.hover(target,at:anchor)
        guard !engine.dockBusy && !picker.shown else { failed = true;return }
        prefs.value.excluded = [:]
        prefs.value.setPrivacy(.normal,for:identifier)
        prefs.value.setPrivacy(.normal,for:otherIdentifier)
        separateIcons(true)
        guard await check("restore separate icons",{
            host.layout.numberedItems == [.group(key),.app(otherIdentifier),.app(identifier)] && bar.groupApps(key) == [owner,peer]
        }),let expanded = host.anchor(.group(key)) else { failed = true;return }
        engine.hover(target,at:expanded,preparing:true)
        engine.cancel()
        guard let single = host.anchor(.app(identifier)) else { failed = true;return }
        engine.hover(owner,at:single)
        guard await check("switch to single app cancels group",{
            picker.shown && picker.model.cards.count == 4 &&
                picker.model.cards.allSatisfy { $0.id.pid == first && $0.appIcon == nil }
        }) else { return }
        engine.cancel()
        separateIcons(false)
        engine.hover(target,at:anchor)
        guard await check("reopen",{ picker.shown && picker.model.cards.count == 8 }),
              let id = picker.model.cards.first(where:{ $0.id.pid == second && $0.title == "Birch" })?.id,
              idle()
        else { print("No focus change");failed = true;return }
        picker.model.click(id)
        guard await check("choose Birch in second app",{
            peer.isActive && Access.element(second).focused?.name == "Birch" && !picker.shown && !engine.activation.busy
        }),CommandLine.arguments.contains("--group-keys") else { return }

        // Route only synthetic key codes into this isolated engine. No
        // global event tap and no changes to the user's keyboard settings.
        let manual = prefs.appDock
        prefs.appDock.recentGroupsFirst = true
        bar.settingsChanged(from:manual)
        guard await check("recent peer first in grid and previews",{
            bar.groupIcons[key]?.members.first?.id == otherIdentifier &&
            bar.groupApps(key) == [peer,owner] && prefs.appDock.groups == manual.groups
        }) else { return }
        prefs.value.keyboard.enabled = true
        prefs.value.keyboard.delay = 90
        prefs.value.keyboard.style = .strip
        let acceptWindow = engine.keyboard.accept
        engine.keyboard.accept = { (owner.isActive || peer.isActive) && idle() }
        func keyDown(_ code:UInt16 = 50,reverse:Bool = false) {
            let flags = Shortcut.command | (reverse ? Shortcut.shift:0)
            let consumed = engine.keyboard.route(.keyDown,code,flags)
            _ = engine.keyboard.route(.keyUp,code,flags)
            if !consumed { print("Key declined",code);failed = true }
        }
        func release() {
            if !idle() { engine.cancel();failed = true;return }
            _ = engine.keyboard.route(.flagsChanged,55,0)
        }
        guard !engine.keyboard.enabled,idle() else { failed = true;return }
        keyDown()
        guard await check("keyboard opt-out",{
            picker.shown && picker.model.cards.count == 4 &&
                picker.model.cards.allSatisfy { $0.id.pid == second && $0.appIcon == nil }
        }) else { return }
        keyDown(53)
        prefs.appDock.keyboardGroupWindows = true
        prefs.appDock.groupPreviews = false
        prefs.value.excluded[identifier] = [.keyboard]
        keyDown()
        guard await check("keyboard exclusion",{ picker.shown && picker.model.cards.count == 4 }) else { return }
        keyDown(53)
        prefs.value.excluded[identifier] = [.dock]
        prefs.value.setPrivacy(.private,for:identifier)
        configure()
        keyDown()
        guard await check("hold opens mixed keyboard strip",{
            let cards = picker.model.cards
            return picker.shown && picker.model.name == "Studio" && picker.model.edge == nil &&
                picker.model.style == .strip && cards.count == 8 && picker.model.position == 1 &&
                cards.prefix(4).allSatisfy { $0.id.pid == second && $0.appIcon != nil } &&
                cards.suffix(4).allSatisfy { $0.id.pid == first && $0.previewHidden && $0.image == nil && !letters.contains($0.title) }
        }) else { return }
        let order = picker.model.cards.map(\.id)
        for i in 2...8 {
            keyDown()
            guard picker.model.selected == order[i%8],picker.model.cards.map(\.id) == order else {
                print("Group order changed",i);failed = true;return
            }
        }
        keyDown(reverse:true)
        guard picker.model.selected == order.last else { failed = true;return }
        keyDown(53)
        guard !picker.shown,peer.isActive else { failed = true;return }
        print("Group full round, reverse and Escape PASS")
        prefs.value.excluded = [:]
        prefs.value.setPrivacy(.normal,for:identifier)
        configure()
        keyDown()
        release()
        guard await check("quick previous window stays in peer",{
            !engine.keyboardBusy && !engine.activation.busy && !picker.shown &&
                peer.isActive && Access.element(second).focused?.name == "Amber"
        }) else { return }
        for _ in 0..<4 { keyDown() }
        guard await check("four queued presses reach next app",{
            picker.shown && picker.model.position == 4 && picker.model.selected?.pid == first
        }) else { return }
        let title = picker.model.cards[4].title
        release()
        guard await check("release focuses exact peer window",{
            !engine.activation.busy && !picker.shown && owner.isActive && Access.element(first).focused?.name == title &&
                bar.groupIcons[key]?.members.first?.id == identifier
        }),idle() else { failed = true;return }
        for name in letters where name != title { send("close "+name) }
        guard await check("one remaining window",{ Access.element(first).windows.count == 1 }) else { return }
        keyDown()
        release()
        guard await check("single window crosses group on first tap",{
            !engine.activation.busy && !picker.shown && peer.isActive && Access.element(second).focused?.name == "Amber" &&
                bar.groupIcons[key]?.members.first?.id == otherIdentifier
        }) else { return }
        bar.moveMember(identifier,in:prefs.appDock.groups[0],to:0)
        guard await check("drag returns to saved order",{
            bar.groupIcons[key]?.members.map(\.id) == manual.groups[0].apps && prefs.appDock.groups == manual.groups
        }) else { return }
        bar.refresh()
        guard await check("active peer first on refresh",{
            bar.groupIcons[key]?.members.first?.id == otherIdentifier
        }) else { return }
        let recent = prefs.appDock
        prefs.appDock.recentGroupsFirst = false
        bar.settingsChanged(from:recent)
        guard await check("manual grid restored",{
            bar.groupIcons[key]?.members.map(\.id) == manual.groups[0].apps &&
                bar.groupApps(key,for:.keyboard,startingWith:peer) == [peer,owner]
        }),idle() else { failed = true;return }

        // The active app can stay open with no windows. Use the actual key
        // acceptance check for the empty app, still without a global tap.
        let closeAll = letters.map { "close "+$0+"\n" }.joined()
        otherCommands.fileHandleForWriting.write(Data(closeAll.utf8))
        guard await check("no remaining windows in peer",{ Access.element(second).windows.isEmpty }),
              idle() else { failed = true;return }
        if !peer.isActive { peer.activate(options:[]) }
        guard await check("empty app can reach other group window",{ peer.isActive && acceptWindow() }) else { return }
        prefs.value.excluded[identifier] = [.keyboard]
        guard !acceptWindow() else { print("Empty app intercepted excluded peer");failed = true;return }
        prefs.value.excluded = [:]
        engine.keyboard.accept = { idle() && acceptWindow() }
        keyDown()
        release()
        _ = await check("empty app yields to open group window",{
            !engine.activation.busy && !picker.shown && owner.isActive && Access.element(first).focused?.name == title
        })
    }

    // Click through the real NSControl accessibility action. No pointer
    // movement, system hotkeys, Dock preferences or other apps as targets.
    @MainActor static func testAppDock(_ owner:NSRunningApplication) async {
        let suite = "local.stageleft.appdock.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.dock.style = .list
        prefs.value.motion = false
        prefs.appDock.enabled = true
        prefs.appDock.visibility = .always
        prefs.appDock.allDisplays = true
        prefs.appDock.showFolders = false
        let engine = Switcher(prefs)
        let dock = engine.appDock
        dock.applications = { [owner] }
        engine.dock.switcher = engine
        engine.picker.panel.ignoresMouseEvents = true
        engine.picker.panel.alphaValue = 0
        engine.notice = { print("Unexpected Dock notice",$0);failed = true }
        dock.configure(engine)
        defer { engine.cancel();engine.activation.cancel();engine.dock.stop();dock.stop() }
        for host in dock.hosts { host.window.ignoresMouseEvents = true;host.window.alphaValue = 0 }
        let ax = Access.element(owner.processIdentifier)
        func check(_ label:String,_ ready:()->Bool) async -> Bool {
            for _ in 0..<90 {
                if ready() { print("Dock",label,"PASS");return true }
                await wait(0.025)
            }
            print("Dock",label,"FAIL",dock.icons[identifier]?.count as Any,owner.isActive)
            failed = true
            return false
        }
        guard await check("watch four windows",{ dock.icons[identifier]?.count == 4 && owner.isActive }),
              dock.hosts.count == NSScreen.screens.count,let host = dock.hosts.first else {
            failed = true;return
        }
        if CommandLine.arguments.contains("--dock-counts") {
            guard let anchor = host.anchor(.app(identifier)),let tile = host.strip.tiles[.app(identifier)] else {
                failed = true;return
            }
            // Model a stale AX count after closing one browser window.
            dock.confirmCount(5,for:owner)
            guard tile.icon.count == 5 else { failed = true;return }
            dock.settleCount(owner)
            guard await check("settle missed close",{ tile.icon.count == 4 }) else { return }
            dock.confirmCount(5,for:owner)
            engine.dock.select(owner,at:anchor)
            engine.hover(owner,at:anchor)
            guard await check("picker corrects count without moving the icon",{
                engine.picker.shown && engine.picker.model.cards.count == 4 && tile.icon.count == 4 &&
                    host.strip.tiles[.app(identifier)] === tile
            }) else { return }
            engine.cancel()
            send("close Birch")
            guard await check("one fewer window after close",{ tile.icon.count == 3 }) else { return }
            print("Dock indicator recovery PASS")
            return
        }
        if CommandLine.arguments.contains("--dock-edit") {
            prefs.dockChanged = { [weak dock] old in dock?.settingsChanged(from:old) }
            defer { prefs.dockChanged = nil }
            let a = "com.apple.finder",b = "com.apple.Safari",c = "com.apple.mail"
            let initial = ax.focused?.name
            let commandOnly = CommandLine.arguments.contains("--command-numbers")
            let hotkey:DockNumberKeys = commandOnly ? .command:.controlOptionCommand
            prefs.appDock.numberKeys = hotkey
            let slot = dock.numberKeys.hint(0)
            guard slot == hotkey.label+"1",dock.numberKeys.hint(1) == nil else {
                print("Unavailable test hotkey",slot as Any);failed = true;return
            }
            let probe = AppDockHotKeys()
            probe.configure(hotkey,count:1,avoiding:nil)
            guard probe.hint(0) == nil else { print("Conflict");failed = true;return }
            probe.stop()
            if commandOnly {
                // Only send ⌘1 to our active fixture while we own the shortcut.
                guard owner.isActive,owner.processIdentifier == child.processIdentifier,
                      NSWorkspace.shared.frontmostApplication == owner,CGPreflightPostEventAccess(),
                      NSEvent.pressedMouseButtons == 0,
                      CGEventSource.flagsState(.hidSystemState).rawValue & Shortcut.mask == 0,
                      let down = CGEvent(keyboardEventSource:nil,virtualKey:18,keyDown:true),
                      let up = CGEvent(keyboardEventSource:nil,virtualKey:18,keyDown:false) else {
                    print("Needs idle fixture and keyboard event access");failed = true;return
                }
                for event in [down,up] {
                    event.flags = .maskCommand
                    event.post(tap:.cghidEventTap)
                }
            } else { dock.numberKeys.invoke(0) }
            guard await check("number cycles a real window",{ !engine.activation.busy && ax.focused?.name != initial }) else { return }
            prefs.appDock.numberKeys = .off
            probe.configure(hotkey,count:2,avoiding:Shortcut(key:19,modifiers:hotkey.mask,label:"2"))
            guard dock.numberKeys.hint(0) == nil,probe.hint(0) != nil,probe.hint(1) == nil else {
                print("Hotkey ownership after disable");failed = true;return
            }
            probe.stop()
            print("Dock hotkey conflicts and cleanup PASS")
            if commandOnly { return }
            var cfg = prefs.appDock
            cfg.pinned = [a,b,c]
            prefs.appDock = cfg
            func point(_ item:AppDockItem,_ shift:CGFloat = 0) -> CGPoint {
                guard let box = host.layout.rect(for:item) else { print("Missing tile",item);failed = true;return .zero }
                return CGPoint(x:box.midX+shift,y:box.midY)
            }
            let before = host.layout.cells.map(\.item)
            dock.move(.app(a),point:point(.app(c),6),finished:false,on:host)
            guard host.drag.active,host.strip.dropping,host.layout.cells.map(\.item) == before else {
                print("Lost the lift");failed = true;return
            }
            dock.cancelGestures()
            guard !host.strip.dropping,!host.drag.active,prefs.appDock.pinned == [a,b,c] else {
                print("Cancel did not restore original order");failed = true;return
            }
            dock.move(.app(a),point:point(.app(c),6),finished:true,on:host)
            guard prefs.appDock.individualPins == [b,c,a] else { print("Incorrect pin order");failed = true;return }
            dock.move(.app(c),point:point(.app(identifier)),finished:true,on:host)
            guard dock.undo.visible,host.strip.tiles[.app(c)] == nil else { print("Unpin failed");failed = true;return }
            prefs.appDock.indicator = .line
            dock.undo.restorePin()
            guard prefs.appDock.individualPins == [b,c,a],prefs.appDock.indicator == .line,!dock.undo.visible else {
                print("Undo overlaid settings");failed = true;return
            }
            print("Dock reorder, cancel, unpin and undo PASS")
            prefs.appDock.makeGroup([b,c])
            guard let key = prefs.appDock.groups.first?.id else { failed = true;return }
            dock.move(.group(key),point:point(.app(a),10),finished:true,on:host)
            guard prefs.appDock.favoriteOrder == [.app(a),.group(key)] else { print("Group order");failed = true;return }
            dock.activate(.group(key),on:host)
            await wait(0.25)
            guard let member = dock.groupIcons[key]?.members.first,host.groupPanel.isShown,
                  let panel = NSApp.windows.first(where:{ $0.isVisible && $0 !== host.window && $0.frame.width > 170 &&
                    $0.frame.width < 300 && $0.frame.height > 100 && $0.frame.height < 270 }) else {
                print("No visible group");failed = true;return
            }
            let inside = CGPoint(x:panel.frame.midX+20,y:panel.frame.midY)
            host.groupPanel.move(member,to:1,finished:false,at:inside)
            guard host.groupPanel.move(member,to:1,finished:true,at:inside),
                  prefs.appDock.groups[0].apps == [c,b] else { print("Internal drag failed");failed = true;return }
            let outside = point(.app(a),-9)
            host.groupPanel.move(member,to:nil,finished:false,at:outside)
            host.groupPanel.move(member,to:nil,finished:true,at:outside)
            guard prefs.appDock.groups.isEmpty,prefs.appDock.individualPins == [b,a,c],
                  !host.groupPanel.isShown,!host.strip.dropping else { print("Detach failed");failed = true;return }
            print("Dock move group, member reorder and detach PASS")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("StageLeft-Folder-\(UUID())")
            guard (try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)) != nil else {
                failed = true;return
            }
            defer { try? FileManager.default.removeItem(at:directory) }
            _ = FileManager.default.createFile(atPath:directory.appendingPathComponent("notes.txt").path,contents:nil)
            guard let position = host.layout.slot(at:point(.app(a),-5)),dock.insert([directory],at:position),
                  let folder = prefs.appDock.folders.first,host.layout.cells[2].item == .folder(folder.id) else {
                print("Folder position failed");failed = true;return
            }
            dock.activate(.folder(folder.id),on:host)
            guard await check("folder grid",{ host.groupPanel.directory?.page?.files.first?.lastPathComponent == "notes.txt" }) else { return }
            host.groupPanel.close()
            guard host.groupPanel.directory == nil else { failed = true;return }
            prefs.appDock.removeFolder(folder.id)
            dock.undo.restorePin()
            guard prefs.appDock.folders == [folder],host.layout.cells[2].item == .folder(folder.id) else {
                print("Folder undo failed");failed = true;return
            }
            print("Dock folder removal and undo PASS")
            return
        }
        for surface in dock.hosts {
            guard let box = surface.layout.rect(for:.app(identifier)),
                  let (target,anchor) = dock.hit(CGPoint(x:box.midX,y:box.midY)),target == .app(owner),anchor.appDock,
                  anchor.display == surface.screen,anchor.icon == box,anchor.edge == .bottom
            else { print("Bad direct hit");failed = true;return }
        }
        print("Dock hit, screen count",dock.hosts.count)
        var enumerations = 0
        dock.applications = { enumerations += 1;return [owner] }
        let originalSize = prefs.appDock.size
        for size in stride(from:32,through:72,by:2) {
            let previous = prefs.appDock
            prefs.appDock.size = size
            dock.settingsChanged(from:previous)
            guard host.layout.iconSize == CGFloat(size) else { print("Stale Dock size");failed = true;return }
        }
        let previous = prefs.appDock
        prefs.appDock.size = originalSize
        dock.settingsChanged(from:previous)
        guard enumerations == 0 else { print("Unexpected app scans",enumerations);failed = true;return }
        print("Dock 22 size updates, no app scans PASS")
        func click(_ tile:AppDockTile,flags:NSEvent.ModifierFlags = []) {
            let point = CGPoint(x:tile.frame.midX,y:tile.frame.midY)
            func event(_ type:NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:flags,timestamp:0,
                    windowNumber:host.window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            }
            tile.mouseDown(with:event(.leftMouseDown))
            tile.mouseUp(with:event(.leftMouseUp))
        }
        var requested = [URL]()
        for mode in AppDockLauncher.allCases {
            prefs.appDock.launcher = mode
            dock.configure(engine)
            let targets = AppDockLaunchers.installed().targets(mode)
            guard let grid = host.strip.tiles[.launcher] else { failed = true;return }
            let originalMenu = host.strip.menuFor
            var menus = 0
            host.strip.menuFor = { item,_ in if item == .launcher { menus += 1 } }
            dock.openGridItem = { requested.append($0);return true }
            requested.removeAll()
            click(grid)
            guard requested == Array(targets.prefix(1)),menus == 0 else { failed = true;return }
            click(grid,flags:.control)
            guard menus == 1,requested.count == 1 else { failed = true;return }
            requested.removeAll()
            dock.openGridItem = { requested.append($0);return $0 == AppDockLaunchers.folder }
            guard grid.accessibilityPerformPress(),requested == targets,menus == 1 else { failed = true;return }
            host.strip.menuFor = originalMenu
        }
        print("Dock left click, context menu, accessibility press and fallback PASS")
        prefs.appDock.launcher = .automatic
        dock.configure(engine)
        func press() -> Bool {
            guard let tile = host.strip.tiles[.app(identifier)],tile.accessibilityPerformPress() else {
                print("No pressable tile"); failed = true;return false
            }
            return true
        }
        guard let first = ax.focused?.name,letters.contains(first) else { failed = true;return }
        var seen = [first]
        for _ in 0..<4 {
            let previous = ax.focused?.name
            guard owner.isActive,press(),
                  await check("next window",{ !engine.activation.busy && ax.focused?.name != previous }),
                  let new = ax.focused?.name else { failed = true;return }
            seen.append(new)
        }
        print("Dock window cycle",seen)
        guard Set(seen) == Set(letters),seen.last == first else { failed = true;return }
        guard let tile = host.strip.tiles[.app(identifier)] else { failed = true;return }
        click(tile,flags:.option)
        guard await check("Option-click chooser",{ engine.picker.shown && engine.picker.model.cards.count == 4 }),
              ax.focused?.name == first else { failed = true;return }
        engine.cancel()
        func wheel(_ delta:Int32) {
            let event = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:delta,wheel2:0,wheel3:0)!
            event.flags = []
            event.timestamp = 0
            host.strip.tiles[.app(identifier)]?.scrollWheel(with:NSEvent(cgEvent:event)!)
        }
        wheel(1)
        await wait(0.25)
        guard ax.focused?.name == first else { print("Unexpected wheel action");failed = true;return }
        prefs.appDock.scrollToCycle = true
        dock.configure(engine)
        wheel(1)
        guard await check("wheel backward",{ !engine.activation.busy && ax.focused?.name == seen[3] }) else { return }
        await wait(0.24)
        wheel(-1)
        guard await check("wheel forward",{ !engine.activation.busy && ax.focused?.name == first }) else { return }
        for mode in [AppDockOptions.Click.focusOrPreviews,.minimizeOrPreviews] {
            prefs.appDock.click = mode
            prefs.value.dock.enabled = mode == .focusOrPreviews
            prefs.value.dock.style = prefs.value.dock.enabled ? .list:.grid
            guard press(),await check("click chooser",{ engine.picker.shown && engine.picker.model.cards.count == 4 }),
                  engine.picker.model.style == .list,ax.focused?.name == first,engine.usingAppDock(on:host.screen)
            else { failed = true;return }
            engine.cancel()
        }
        for title in letters where title != first { send("close "+title) }
        guard await check("close siblings",{ dock.icons[identifier]?.count == 1 }) else { return }
        prefs.appDock.click = .focusOrPreviews
        guard press() else { return }
        await wait(0.32)
        guard ax.focused?.name == first,!engine.picker.shown else { failed = true;return }
        prefs.appDock.click = .minimizeOrPreviews
        wheel(1)
        await wait(0.22)
        guard ax.focused?.name == first,owner.isActive else { print("Wheel minimized single window");failed = true;return }
        guard press(),await check("minimize one",{ ax.focused?.name != first || !owner.isActive || ax.focused?.minimized == true }) else { return }
        await wait(0.48)
        guard dock.icons[identifier]?.count == 1,press(),
              await check("restore one",{ owner.isActive && ax.focused?.name == first && !engine.activation.busy }) else {
            failed = true;return
        }
        send("close "+first)
        guard await check("last window removes unpinned app",{ child.isRunning && dock.icons[identifier] == nil }) else { return }
        prefs.appDock.windowsOnly = false
        dock.configure(engine)
        guard await check("show running apps without windows",{ dock.icons[identifier]?.count == 0 }),
              let tile = host.strip.tiles[.app(identifier)] else { failed = true;return }
        let point = CGPoint(x:tile.frame.midX,y:tile.frame.midY)
        func mouse(_ type:NSEvent.EventType,_ x:CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:point.y),modifierFlags:[],timestamp:0,
                               windowNumber:host.window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        tile.mouseDown(with:mouse(.leftMouseDown,point.x))
        let pinTarget = host.strip.tiles[.launcher]!.frame.midX
        tile.mouseDragged(with:mouse(.leftMouseDragged,pinTarget))
        guard host.strip.insertion != nil else { failed = true;return }
        tile.mouseUp(with:mouse(.leftMouseUp,pinTarget))
        guard prefs.appDock.pinned == [identifier],!host.strip.pressed,host.strip.insertion == nil else {
            print("Drag to pin failed");failed = true;return
        }
        print("Dock drag to pin PASS")
        prefs.appDock.windowsOnly = true
        dock.configure(engine)
        guard await check("pinned without windows",{ dock.icons[identifier]?.count == 0 }) else { return }
        // The last document need not close separately. A close-all command
        // can destroy the key window and the remaining windows in one event.
        prefs.appDock.unpin(identifier)
        dock.configure(engine)
        for title in letters.reversed() { send("front "+title) }
        guard await check("reopened documents",{ dock.icons[identifier]?.count == 4 }) else { return }
        await wait(0.25)
        send(letters.map { "close "+$0 }.joined(separator:"\n"))
        guard await check("close all removes live app",{ child.isRunning && dock.icons[identifier] == nil }) else {
            print("After close-all AX",ax.windows.count,"menu",WindowMenu.items(of:ax).count)
            return
        }
        let finder = "com.apple.finder", browser = "com.apple.Safari", mail = "com.apple.mail"
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier:finder),
              AppDockTile.droppedApplications([finderURL,finderURL,URL(fileURLWithPath:"/tmp/Document.txt")]) == [finder],
              dock.pinDropped([finder,browser,mail],on:.launcher) else {
            print("Pin validation failed");failed = true;return
        }
        dock.configure(engine)
        guard let finderTile = host.strip.tiles[.app(finder)],let browserTile = host.strip.tiles[.app(browser)] else {
            print("Missing temporary pins");failed = true;return
        }
        let firstRect = finderTile.frame
        let oldHandler = host.strip.activate
        var actions = [AppDockGesture]()
        host.strip.activate = { _,action in actions.append(action) }
        click(finderTile,flags:.command)
        func button(_ kind:NSEvent.EventType,_ tile:AppDockTile,option:Bool = false) -> NSEvent {
            NSEvent.mouseEvent(with:kind,location:CGPoint(x:tile.frame.midX,y:tile.frame.midY),
                modifierFlags:option ? [.option]:[],timestamp:0,windowNumber:host.window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        func middle(_ type:CGEventType) -> NSEvent {
            let point = CGPoint(x:firstRect.midX,y:(NSScreen.screens.first?.frame.maxY ?? 0)-firstRect.midY)
            let raw = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.center)!
            raw.flags = []
            return NSEvent(cgEvent:raw)!
        }
        finderTile.otherMouseDown(with:middle(.otherMouseDown))
        finderTile.otherMouseUp(with:middle(.otherMouseUp))
        host.strip.activate = oldHandler
        guard actions == [.finder,.choose],!host.strip.pressed else {
            print("Gesture mismatch",actions);failed = true;return
        }
        finderTile.mouseDown(with:button(.leftMouseDown,finderTile,option:true))
        finderTile.mouseDragged(with:button(.leftMouseDragged,browserTile,option:true))
        guard host.strip.mergeTarget == .app(browser),finderTile.frame == firstRect else { failed = true;return }
        finderTile.mouseUp(with:button(.leftMouseUp,browserTile,option:true))
        dock.configure(engine)
        guard let key = prefs.appDock.groups.first?.id,let groupTile = host.strip.tiles[.group(key)],
              groupTile.icon.members.count == 2,host.strip.tiles[.app(browser)] == nil else {
            print("Option-drag did not group pins");failed = true;return
        }
        click(groupTile)
        guard await check("open group grid",{ host.groupPanel.isShown && host.groupPanel.current == key }) else { return }
        host.groupPanel.close()
        guard !host.groupPanel.isShown,dock.pinDropped([mail],on:.group(key)),
              prefs.appDock.group(for:mail)?.apps.count == 3 else { failed = true;return }
        prefs.appDock.dissolve(key)
        prefs.value.motion = true
        dock.configure(engine)
        guard host.strip.tiles[.app(browser)] != nil,
              let fresh = host.strip.tiles[.app(finder)] else { failed = true;return }
        let fixed = fresh.frame
        host.strip.aim(at:.app(finder))
        await wait(0.24)
        guard fresh.frame == fixed,(!host.strip.motion || fresh.emphasis == 1) else {
            print("Hover moved the hit box");failed = true;return
        }
        host.strip.aim(at:nil)
        await wait(0.24)
        guard fresh.emphasis == 0 && !host.strip.pressed else { failed = true;return }
        print("Dock middle click, Command-click, groups, app drops and fixed hover hit boxes PASS")
        prefs.appDock.enabled = false
        dock.configure(engine)
        guard dock.hosts.isEmpty,!host.window.isVisible else { failed = true;return }
        print("Dock off, no remaining panel PASS")
    }

    // One ordinary child process stays alive when its last window closes.
    // No global keyboard monitor or system Dock changes are needed.
    @MainActor static func testAppFilter(_ owner:NSRunningApplication,from original:NSRunningApplication) async {
        guard let front = original.bundleIdentifier,original.activationPolicy == .regular else { failed = true; return }
        let dock = AppDock()
        defer { dock.trackWindows([],for:.keyboard);dock.stop() }
        var options = Options()
        options.keyboard.enabled = true
        options.applicationShortcut = .command
        options.appsWithWindowsOnly = true
        var history = ApplicationHistory()
        history.refresh(active:original,options:options,enabled:true,runningApps:[original,owner])
        func check(_ label:String,_ count:Int) async {
            for _ in 0..<70 where dock.switcherWindowCount(owner) != count { await wait(0.04) }
            let choice = history.selection(active:front,delta:1,count:dock.switcherWindowCount)
            let ok = !owner.isTerminated && dock.switcherWindowCount(owner) == count &&
                history.accepts(front,count:dock.switcherWindowCount) == (count > 0) &&
                choice?.app == (count > 0 ? identifier:nil)
            print("App filter",label,"count",dock.switcherWindowCount(owner) ?? -1,ok ? "PASS":"FAIL")
            if !ok { failed = true }
        }
        dock.trackWindows([owner],for:.dock)
        dock.trackWindows([owner],for:.keyboard)
        await check("open",1)
        func visible() -> Bool {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                kCGNullWindowID) as? [[String:Any]] ?? []
            return rows.contains { row in
                guard row[kCGWindowOwnerPID as String] as? pid_t == owner.processIdentifier,
                      let bounds = row[kCGWindowBounds as String] as? [String:Any],
                      let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
                return frame.width > 500 && frame.height > 200
            }
        }
        let originallyVisible = visible()
        dock.trackWindows([],for:.dock)
        send("min Amber")
        await wait(0.85)
        let minimized = Access.element(owner.processIdentifier).windows.first { $0.name == "Amber" }?.minimized == true
        let inStrip = originallyVisible && !visible()
        print("Minimize verified",minimized ? "AXMinimized":inStrip ? "Stage Manager":"no transition")
        if !minimized && !inStrip { failed = true }
        if CommandLine.arguments.contains("--desktop") && !minimized { failed = true }
        await check("minimized, no App Dock",1)
        send("restore Amber")
        await wait(0.45)
        send("close Amber")
        await check("last window closed",0)
        send("reopen Amber")
        await check("reopened",1)
        dock.trackWindows([],for:.keyboard)
        if dock.switcherWindowCount(owner) != nil { failed = true }
    }

    @MainActor static func test(original:NSRunningApplication) async {
        await wait(1.6)
        guard let owner = NSRunningApplication(processIdentifier:child.processIdentifier),
            owner.bundleIdentifier == identifier else {
            let process = NSRunningApplication(processIdentifier:child.processIdentifier)
            print("Fixture unavailable",child.isRunning,process?.bundleIdentifier == identifier,
                process?.isActive == true,process?.activationPolicy.rawValue ?? -1)
            failed = true; return
        }
        if filterTest { await testAppFilter(owner,from:original);return }
        let catalog = Catalog()
        var newKeys:UInt32 = 0
        let activation = Activation(catalog:catalog,keys:{
            CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown) &+ newKeys
        })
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
        let dockSpaces = CommandLine.arguments.contains("--dock-spaces") || CommandLine.arguments.contains("--dock-displays") ||
            CommandLine.arguments.contains("--dock-zoom")
        if groupTest {
            guard otherChild.isRunning,let peer = NSRunningApplication(processIdentifier:otherChild.processIdentifier),
                  peer.bundleIdentifier == otherIdentifier else { failed = true;return }
            await testDockGroups(owner,peer)
            return
        }
        if CommandLine.arguments.contains("--app-dock") || dockSpaces {
            if !owner.isActive {
                let events:[CGEventType] = [.mouseMoved,.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel]
                guard NSWorkspace.shared.frontmostApplication == original,NSEvent.pressedMouseButtons == 0,
                      events.allSatisfy({ CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:$0) > 3 })
                else { print("Desktop in use, no focus change");failed = true;return }
                owner.activate(options:[])
                await wait(0.5)
            }
            if dockSpaces { await testDockSpaces(owner) }
            else { await testAppDock(owner) }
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
            if CommandLine.arguments.contains("--late-focus"), next.isOtherSpace, next.title == "Birch" {
                // A window on the destination desktop becomes key after the
                // first focus notification, without any further user input.
                await wait(0.42)
                while !b.focused && Date().timeIntervalSince(started) < 1 { await wait(0.025) }
                guard b.focused else { print("First focus never arrived");failed = true;return }
                send("cover Cedar")
                await wait(0.085)
                guard c.focused else { print("No competing focus");failed = true;return }
                print("Competing focus",String(format:"%.2fs",Date().timeIntervalSince(started)))
                if CommandLine.arguments.contains("--new-input") {
                    newKeys &+= 1
                    await wait(1.05)
                    guard !activation.busy, c.focused else { print("Late focus stolen");failed = true;return }
                    print("New input canceled recovery")
                    return
                }
            }
            await wait(max(0,seconds-Date().timeIntervalSince(started)))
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
        if CommandLine.arguments.contains("--mail") {
            if !owner.isActive { await choose(a,seconds:1.15) }
            await testMail(owner,catalog:catalog,windows:[a,b,c,d])
            return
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
