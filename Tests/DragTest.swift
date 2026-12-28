import AppKit
import UniformTypeIdentifiers

// Only the fixture receives documents. The optional pin test drags a URL
// to an isolated launcher tile. --run uses the pointer and two sample windows.
@main struct DragTest {
    static let identifier = "local.stageleft.fixture"
    static let source = "Drag Source"
    static let destination = "Drag Target"
    static var windows = [NSWindow]()
    static let pinApp = CommandLine.arguments.contains("--pin-app")
    static let pinID = "com.apple.calculator"
    static var document:URL {
        if pinApp,let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:pinID) { return url }
        return Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Sample.txt")
    }

    static func gestures() {
        var drag = FileDrag()
        let a = WindowID(pid:5,token:1), b = WindowID(pid:5,token:2)
        drag.press(at:.zero,change:10)
        drag.inspect(at:CGPoint(x:18,y:0),change:10) { fatalError("stale drag") }
        drag.inspect(at:CGPoint(x:2,y:0),change:11) { fatalError("click") }
        drag.inspect(at:CGPoint(x:20,y:10),change:11) { false }
        precondition(!drag.active)
        drag.inspect(at:CGPoint(x:20,y:10),change:12) { true }
        precondition(drag.valid(pressed:1,change:12) && !drag.valid(pressed:0,change:12))
        precondition(!drag.valid(pressed:2,change:12) && !drag.valid(pressed:1,change:15))
        precondition(drag.hold(.card(a),now:0) == nil)
        precondition(drag.hold(.card(a),now:0.449) == nil)
        precondition(drag.hold(.card(b),now:0.5) == nil)
        precondition(drag.hold(nil,now:0.6) == nil)
        precondition(drag.hold(.card(b),now:1) == nil)
        precondition(drag.hold(.card(b),now:1.46) == .card(b))
        precondition(drag.hold(.step(-1),now:2) == nil)
        precondition(drag.hold(.step(-1),now:2.46) == .step(-1))
        drag.resetTarget()
        precondition(drag.hold(.step(-1),now:3) == nil)
        drag.inspect(at:.zero,change:13) { true }
        precondition(!drag.tracking && drag.hold(.card(a),now:4) == nil)
        print("File drag readiness, dwell, retarget, cancellation and paging passed")
    }

    @MainActor static func checkPins() {
        let scratch = NSPasteboard.withUniqueName()
        defer { scratch.releaseGlobally() }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:pinID) else { exit(2) }
        let example = URL(fileURLWithPath:"App/WhatsNew.json").standardizedFileURL
        var options = AppDockOptions()
        options.makeGroup(["com.apple.finder","com.apple.Safari"])
        let key = options.groups[0].id
        let layout = AppDockLayout(options,ids:[identifier],active:nil,area:CGRect(x:0,y:0,width:900,height:480))
        let strip = AppDockStrip(layout:layout,style:Options(),icons:[:])
        guard let grid = strip.tiles[.launcher],let group = strip.tiles[.group(key)],
              let normal = strip.tiles[.app(identifier)] else { exit(3) }
        var accepted = [AppDockItem]()
        strip.pinDrop = { item,ids in
            precondition(ids == [pinID])
            accepted.append(item)
            return true
        }
        precondition(grid.registeredDraggedTypes.contains(.fileURL))
        precondition(group.registeredDraggedTypes.contains(.fileURL))
        precondition(!normal.registeredDraggedTypes.contains(.fileURL))
        precondition(scratch.writeObjects([example as NSURL]))
        precondition(grid.appDrag(scratch,operations:.copy).isEmpty)
        precondition(group.appDrag(scratch,operations:.copy).isEmpty && !group.completeAppDrag(scratch))
        scratch.clearContents()
        precondition(scratch.writeObjects([app as NSURL]))
        precondition(normal.appDrag(scratch,operations:.every).isEmpty)
        precondition(grid.appDrag(scratch,operations:.move).isEmpty)
        precondition(grid.appDrag(scratch,operations:.copy) == .copy)
        grid.draggingExited(nil)
        precondition(!grid.completeAppDrag(scratch) && accepted.isEmpty)
        precondition(grid.appDrag(scratch,operations:.every) == .link)
        precondition(grid.completeAppDrag(scratch) && strip.mergeTarget == nil)
        precondition(group.appDrag(scratch,operations:.copy) == .copy)
        precondition(group.completeAppDrag(scratch) && strip.mergeTarget == nil)
        precondition(accepted == [.launcher,.group(key)])
        print("App-only drop targets, correct bundle, rejected documents, cancellation and move protection passed")
    }

    final class Document:NSView,NSDraggingSource {
        var started = false
        override func mouseDown(with event:NSEvent) { started = false }
        override func mouseDragged(with event:NSEvent) {
            guard !started,window?.title == DragTest.source else { return }
            started = true
            let item = NSDraggingItem(pasteboardWriter:DragTest.document as NSURL)
            item.setDraggingFrame(CGRect(origin:convert(event.locationInWindow,from:nil),size:CGSize(width:30,height:30)),
                                  contents:NSImage(systemSymbolName:"doc",accessibilityDescription:nil))
            beginDraggingSession(with:[item],event:event,source:self)
        }
        func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation {
            .copy
        }
        override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
            window?.title == DragTest.destination ? .copy:[]
        }
        override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
            guard window?.title == DragTest.destination, let source = sender.draggingSource as? Document,
                  source.window?.title == DragTest.source, let urls = sender.draggingPasteboard.readObjects(
                    forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],
                  urls == [DragTest.document] else { return false }
            window?.title = "Received"
            return true
        }
    }

    @MainActor static func fixture() {
        NSApp.setActivationPolicy(.regular)
        let area = NSScreen.main!.visibleFrame
        for title in [destination,source] {
            let box = CGRect(x:area.midX+(title == source ? -220:-170),y:area.midY-125,width:400,height:250)
            let window = NSWindow(contentRect:box,styleMask:[.closable,.titled,.miniaturizable,.resizable],
                                  backing:.buffered,defer:false)
            window.title = title
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.backgroundColor = title == source ? .systemIndigo:.systemTeal
            let view = Document(frame:CGRect(origin:.zero,size:box.size))
            if title == destination { view.registerForDraggedTypes([.fileURL]) }
            window.contentView = view
            windows.append(window)
            window.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) {
            NSApp.activate()
            windows.last?.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+20) { NSApp.terminate(nil) }
        NSApp.run()
    }

    static func pause(_ ms:Int) async { try? await Task.sleep(nanoseconds:UInt64(ms)*1_000_000) }
    static func post(_ kind:CGEventType,_ point:CGPoint) {
        CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:.left)?.post(tap:.cghidEventTap)
    }
    static func center(_ rect:CGRect) -> CGPoint { CGPoint(x:rect.midX,y:rect.midY) }
    @MainActor static func test(_ owner:NSRunningApplication) async -> Bool {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
              let screen = NSScreen.screens.first else { return false }
        let simulated = CommandLine.arguments.contains("--panel")
        let custom = CommandLine.arguments.contains("--app-dock")
        let edge = custom && CommandLine.arguments.contains("--edge")
        weak var bar:AppDock?
        let sample = CGRect(x:100,y:screen.frame.height*0.68,width:60,height:60)
        let ax = Access.element(owner.processIdentifier)
        func iconRect() -> CGRect? {
            if custom { return bar?.hosts.first?.layout.rect(for:pinApp ? .launcher:.app(identifier)).map(Displays.flip) }
            if simulated { return sample }
            return Access.element(dock.processIdentifier).children.flatMap(\.children)
                .first { $0.subrole == "AXApplicationDockItem" && DockItem.owner(of:$0) == owner }?.rect
        }
        if let sourceWindow = ax.windows.first(where:{ $0.name == source }), !owner.isActive {
            _ = WindowTarget(owner:owner,element:sourceWindow).requestFocus()
        }
        for _ in 0..<40 {
            if owner.isActive,ax.focused?.name == source,custom || iconRect() != nil { break }
            await pause(100)
        }
        guard owner.isActive,let first = ax.focused,first.name == source,let rect = first.rect
        else { print("No active test source or fixture Dock icon");return false }
        let suite = "local.stageleft.dragtest.\(getpid())"
        let store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:store)
        var options = Options()
        options.onboarded = true
        options.dock.style = CommandLine.arguments.contains("--titles") ? .list:.grid
        for app in NSWorkspace.shared.runningApplications {
            if let bundle = app.bundleIdentifier,bundle != identifier { options.excluded[bundle] = [.dock] }
        }
        prefs.value = options
        let engine = Switcher(prefs,dock:simulated ? DockWatcher { point in
            sample.contains(point) ? DockItem(owner:owner,frame:sample,vertical:true):nil
        } : DockWatcher())
        if custom {
            prefs.appDock.enabled = true
            prefs.appDock.visibility = edge ? .edge:.always
            prefs.appDock.showFolders = false
            if pinApp { prefs.appDock.edge = .right }
            bar = engine.appDock
            engine.appDock.applications = { [owner] }
            engine.appDock.configure(engine)
        }
        engine.dock.start(engine)
        defer { engine.dock.stop();engine.cancel();engine.activation.cancel();engine.appDock.stop() }
        guard let icon = iconRect() else { print("No test icon");return false }
        let saved = CGEvent(source:nil)!.location
        let origin = center(rect)
        func overFixture(_ point:CGPoint,_ title:String) -> Bool {
            guard owner.isActive,ax.focused?.name == title else { return false }
            var hit:AXUIElement?
            var pid:pid_t = 0
            return AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success &&
                hit.map { AXUIElementGetPid($0,&pid) == .success && pid == owner.processIdentifier } == true
        }
        // The Stage Manager animation can outlast the first AX focus change.
        for _ in 0..<18 where !overFixture(origin,source) { await pause(50) }
        guard overFixture(origin,source), CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:.mouseMoved) > 2,
              NSEvent.pressedMouseButtons == 0 else { print("Source is covered");return false }
        var held = false
        defer {
            if held {
                // Always end a failed probe over its own source, never the Dock.
                post(.leftMouseDragged,origin)
                post(.leftMouseUp,origin)
            }
            post(.mouseMoved,saved)
        }
        let board = NSPasteboard(name:.drag)
        let old = board.changeCount
        post(.mouseMoved,origin);await pause(60)
        guard overFixture(origin,source) else { return false }
        post(.leftMouseDown,origin);held = true;await pause(100)
        post(.leftMouseDragged,CGPoint(x:origin.x+14,y:origin.y));await pause(170)
        print("Mouse held",NSEvent.pressedMouseButtons,"new drag",old != board.changeCount,
              "file flag",board.types?.contains(.fileURL) == true)
        let frame = Displays.flip(screen.frame)
        if edge {
            guard let host = bar?.hosts.first,!host.window.isVisible else { print("Expected hidden bar");return false }
            let zone = Displays.flip(host.layout.revealZone)
            post(.leftMouseDragged,center(zone))
            for _ in 0..<18 where !host.window.isVisible { await pause(40) }
            guard host.window.isVisible else { print("Hidden bar failed to appear");return false }
            print("Hidden bar revealed while holding a file")
        }
        let reach = CGPoint(x:min(max(icon.midX,frame.minX),frame.maxX-1),
                            y:min(max(icon.midY,frame.minY),frame.maxY-1))
        post(.leftMouseDragged,reach)
        for _ in 0..<20 {
            if let current = iconRect(),frame.contains(center(current)) { break }
            await pause(40)
        }
        guard let icon = iconRect(),frame.contains(center(icon)) else { print("Dock icon still hidden");return false }
        post(.leftMouseDragged,center(icon))
        if pinApp {
            guard custom,let host = bar?.hosts.first else { return false }
            for attempt in 0..<20 where host.strip.mergeTarget != .launcher {
                if attempt == 4 || attempt == 11 {
                    if let latest = iconRect() { post(.leftMouseDragged,CGPoint(x:latest.midX,y:latest.midY+1)) }
                }
                await pause(40)
            }
            guard host.strip.mergeTarget == .launcher,host.window.isVisible,owner.isActive,
                  let latest = iconRect(),center(latest) == center(icon),NSEvent.pressedMouseButtons == 1
            else {
                let expected = board.canReadObject(forClasses:[NSURL.self],options:[
                    .urlReadingFileURLsOnly:true,.urlReadingContentsConformToTypes:[UTType.applicationBundle.identifier]])
                let tile = host.strip.tiles[.launcher]
                let local = host.window.convertPoint(fromScreen:NSEvent.mouseLocation)
                print("App drop check",host.strip.mergeTarget == .launcher,"visible",host.window.isVisible,
                      "owner",owner.isActive,"same frame",iconRect() == icon,"held",NSEvent.pressedMouseButtons,
                      "app type",expected,"hover",tile?.hot ?? false,
                      "over grid",host.strip.hitTest(local) === tile,"registered",tile?.registeredDraggedTypes.count ?? 0)
                return false
            }
            post(.leftMouseUp,center(icon));held = false
            for _ in 0..<16 where prefs.appDock.pinned.isEmpty { await pause(40) }
            let pinned = prefs.appDock.pinned == [pinID] && !engine.picker.shown
            print("Isolated Dock pinned exactly the dragged application",pinned)
            return pinned
        }
        for _ in 0..<35 where !engine.picker.shown { await pause(40) }
        guard engine.picker.shown,engine.picker.model.fileDrag,
              let id = engine.picker.model.cards.first(where:{ $0.title == destination })?.id
        else { print("Drag picker not available",engine.dockBusy,engine.picker.model.cards.count);return false }
        await pause(80)
        let picker = engine.picker
        var point:CGPoint?
        let panel = picker.panel.frame
        for x in stride(from:panel.minX+40,to:panel.maxX-24,by:24) {
            for y in stride(from:panel.minY+24,to:panel.maxY-24,by:16) {
                if picker.dragCard(at:CGPoint(x:x,y:y)) == id { point = CGPoint(x:x,y:y);break }
            }
            if point != nil { break }
        }
        guard let point else { print("No card hit region");return false }
        post(.leftMouseDragged,Displays.flip(CGRect(origin:point,size:.zero)).origin)
        await pause(180)
        guard picker.model.dragTarget == id,ax.focused?.name == source else { print("Early focus or missing highlight");return false }
        for _ in 0..<30 where ax.focused?.name != destination { await pause(50) }
        guard !picker.shown,owner.isActive,ax.focused?.name == destination,let target = ax.focused?.rect,
              NSEvent.pressedMouseButtons == 1 else { print("Could not spring open target");return false }
        // Stage Manager may still be expanding the receiving window.
        // Wait for a stable destination and send a final drag inside it.
        var drop = center(target)
        for _ in 0..<20 {
            await pause(50)
            guard ax.focused?.name == destination,let real = ax.focused?.rect else { continue }
            if center(real) == drop,overFixture(drop,destination) { break }
            drop = center(real)
        }
        guard overFixture(drop,destination) else { print("Destination is covered");return false }
        post(.leftMouseDragged,CGPoint(x:drop.x-6,y:drop.y));await pause(120)
        post(.leftMouseDragged,drop);await pause(150)
        guard overFixture(drop,destination) else { print("Destination moved");return false }
        post(.leftMouseUp,drop);held = false
        for _ in 0..<18 where !ax.windows.contains(where:{ $0.name == "Received" }) { await pause(50) }
        let delivered = ax.windows.contains { $0.name == "Received" }
        print(custom ? "StageLeft Dock":simulated ? "Fixture anchor":"System Dock",
              "exact window up while held, receiver confirmed",delivered)
        return delivered
    }

    // Optional live regression check. An empty visibleFrame inset alone
    // doesn't prove the system Dock will stay hidden at the screen edge.
    @MainActor static func checkDockHover() {
        guard let screen = NSScreen.screens.first,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier:"io.github.rayout.stageleft").first,
              let saved = CGEvent(source:nil)?.location,CGPreflightPostEventAccess()
        else { print("Needs StageLeft, macOS Dock and event access");exit(2) }
        // The system Dock can own one display-sized compositor window.
        // Its AX list, in contrast, moves fully offscreen when hidden.
        guard Access.allowed("com.apple.dock"),
              let list = Access.element(dock.processIdentifier).children.first(where:{ $0.role == kAXListRole }),
              list.rect != nil else { print("Needs the macOS Dock accessibility list");exit(2) }
        let frame = Displays.flip(screen.frame)
        let name = UserDefaults(suiteName:"com.apple.dock")?.string(forKey:"orientation") ?? "bottom"
        let edge = Edge(rawValue:name) ?? .bottom
        let vertical = edge != .bottom
        func panel(_ options:CGWindowListOption) -> CGRect? {
            let windows = CGWindowListCopyWindowInfo(options,kCGNullWindowID) as? [[String:Any]] ?? []
            for window in windows {
                guard window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                      window[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                      let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                      let box = CGRect(dictionaryRepresentation:bounds),frame.intersects(box),
                      (vertical ? box.height:box.width) > 100,(vertical ? box.width:box.height) < 225,
                      (vertical ? box.width:box.height) > 5 else { continue }
                let gap = vertical ? (edge == .left ? box.minX-frame.minX:frame.maxX-box.maxX):frame.maxY-box.maxY
                if gap >= 0,gap < 50 { return box }
            }
            return nil
        }
        let kinds:[CGEventType] = [.mouseMoved,.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel]
        guard let target = panel(.optionAll),
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true,
              NSEvent.pressedMouseButtons == 0,
              kinds.allSatisfy({ CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:$0) > 5 })
        else { print("Needs matching edges and idle unlocked screen");exit(2) }
        let point = vertical ? CGPoint(x:edge == .left ? frame.minX:frame.maxX-1,y:target.midY.rounded()):
            CGPoint(x:target.midX.rounded(),y:frame.maxY-1)
        func stillAtEdge() -> Bool { NSEvent.pressedMouseButtons == 0 && CGEvent(source:nil)?.location == point }
        post(.mouseMoved,point)
        var native = 0,visible = 0,unreadable = 0
        var maxOverlap:CGFloat = 0
        for _ in 0..<32 {
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.065))
            guard stillAtEdge() else { print("Pointer moved, stopping");exit(2) }
            if let bounds = list.rect {
                let area = frame.intersection(bounds)
                let overlap = vertical ? area.width:area.height
                maxOverlap = max(maxOverlap,overlap)
                if overlap > 1 { native += 1 }
            } else { unreadable += 1 }
            if panel(.optionOnScreenOnly) != nil { visible += 1 }
        }
        if stillAtEdge() { post(.mouseMoved,saved) }
        print("Hover",edge.rawValue,"32 samples, native",native,"StageLeft",visible,
              "max native overlap",maxOverlap,"unreadable",unreadable)
        guard !dock.isTerminated,!app.isTerminated,unreadable == 0,native == 0,visible >= 12 else { exit(3) }
    }

    @MainActor static func main() throws {
        if Bundle.main.bundleIdentifier == identifier { _ = NSApplication.shared; fixture();return }
        gestures()
        if CommandLine.arguments.contains("--check-pins") {
            NSApplication.shared.setActivationPolicy(.accessory)
            checkPins()
            return
        }
        guard CommandLine.arguments.contains("--run") else { return }
        guard !pinApp || (CommandLine.arguments.contains("--app-dock") && document.pathExtension == "app") else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--dock-hover") { checkDockHover();return }
        guard let original = NSWorkspace.shared.frontmostApplication, original.bundleIdentifier != "com.apple.loginwindow",
              Access.allowed("com.apple.dock"),Access.allowed(identifier),
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true,
              CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:.mouseMoved) > 2
        else { print("Needs idle mouse, unlocked screen and AX"); exit(2) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StageLeft-\(UUID().uuidString)")
        let contents = folder.appendingPathComponent("DragFixture.app/Contents")
        let exe = contents.appendingPathComponent("MacOS/DragFixture")
        try FileManager.default.createDirectory(at:exe.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("StageLeft".utf8).write(to:folder.appendingPathComponent("Sample.txt"))
        let plist = ["CFBundleIdentifier":identifier,"CFBundleExecutable":"DragFixture",
                     "CFBundlePackageType":"APPL","CFBundleName":"StageLeft Drag Test","CFBundleVersion":"1"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        try FileManager.default.copyItem(at:Bundle.main.executableURL!,to:exe)
        let child = Process()
        child.executableURL = exe
        if pinApp { child.arguments = ["--pin-app"] }
        try child.run()
        Task { @MainActor in
            await pause(800)
            var passed = false
            if let owner = NSRunningApplication(processIdentifier:child.processIdentifier),owner.bundleIdentifier == identifier {
                passed = await test(owner)
                if owner.isActive { original.activate(options:[]) }
            }
            if child.isRunning { child.terminate() }
            await pause(280)
            try? FileManager.default.removeItem(at:folder)
            exit(passed ? 0:1)
        }
        app.run()
    }
}
