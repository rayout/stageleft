import AppKit

// The default checks need no accessibility permission or windows. --run
// exercises only the two disposable windows created by a child process.
@main struct WindowActionTests {
    static let identifier = "local.stageleft.fixture"
    static let names = ["StageLeft Actions A","StageLeft Actions B"]

    @MainActor static func main() {
        if Bundle.main.bundleIdentifier == identifier, CommandLine.arguments.contains("--fixture") {
            runFixture()
            return
        }
        let standard = [kAXPressAction,kAXShowMenuAction]
        let fullScreen = standard + ["AXZoomWindow"]
        precondition(WindowActions.zoomAction(subrole:kAXZoomButtonSubrole,actions:standard) == kAXPressAction)
        precondition(WindowActions.zoomAction(subrole:kAXFullScreenButtonSubrole,actions:fullScreen) == "AXZoomWindow")
        precondition(WindowActions.zoomAction(subrole:kAXFullScreenButtonSubrole,actions:standard) == nil)
        precondition(WindowActions.zoomAction(subrole:kAXZoomButtonSubrole,actions:[]) == nil)
        precondition(WindowActions.zoomAction(subrole:kAXCloseButtonSubrole,actions:fullScreen) == nil)
        precondition(WindowActions.zoomAction(subrole:"",actions:fullScreen) == nil)
        precondition(WindowActions.Request.dispatched(.success).accepted)
        precondition(WindowActions.Request.dispatched(.cannotComplete).accepted)
        precondition(WindowActions.Request.resized.accepted)
        precondition(!WindowActions.Request.dispatched(.attributeUnsupported).accepted)
        precondition(!WindowActions.Request.dispatched(.invalidUIElement).accepted)
        precondition(!WindowActions.Request.stateChanged.accepted)
        checkProjections()

        let id = WindowID(pid:100,token:1), other = WindowID(pid:100,token:2)
        let item = Card(id:id,title:"One",status:"",current:false,canClose:true)
        precondition(!item.actions.canMinimize && !item.actions.canPin && !item.actions.canZoom)
        precondition(item.controlCount == 1)
        let picker = PickerState()
        picker.selected = id
        picker.cards = [item]
        var peek = [WindowID?]()
        picker.requestPeek = { peek.append($0) }
        picker.point(at:id,inside:true)
        picker.point(at:id,inside:true,close:true)
        picker.point(at:other,inside:false,close:true)
        picker.point(at:id,inside:false,close:true)
        picker.point(at:id,inside:false)
        precondition(peek == [id,nil,id,nil])
        picker.fileDrag = true
        picker.point(at:id,inside:true)
        precondition(picker.highlighted == nil && picker.hover == nil && peek.count == 4)
        picker.dragTarget = other
        precondition(picker.highlighted == other && picker.selected == id)
        picker.fileDrag = false
        precondition(picker.highlighted == id)
        picker.pinned = [id]
        precondition(picker.announcement(item).contains(tr("Закреплено","Pinned")))
        print("Window actions and drag highlights passed")
        if CommandLine.arguments.contains("--run") {
            do { try checkNative() }
            catch { print("FAIL",error); exit(1) }
        }
    }

    private static func checkProjections() {
        let size = CGSize(width:1024,height:690)
        let id:CGWindowID = 15, owner:pid_t = 70
        let thumb:CGRect = CGRect(x:2,y:50,width:150,height:105)
        var row:[String:Any] = [
            kCGWindowNumber as String:id,kCGWindowOwnerPID as String:owner,kCGWindowLayer as String:0,
            kCGWindowSharingState as String:1,kCGWindowIsOnscreen as String:true,
            kCGWindowBounds as String:thumb.dictionaryRepresentation
        ]
        func projected(_ rows:[[String:Any]]) -> Bool {
            WindowActions.projected(rows,id:id,pid:owner,original:size)
        }
        precondition(projected([row]) && !projected([]) && !projected([row,row]))
        precondition(!WindowActions.projected([row],id:id+1,pid:owner,original:size))
        precondition(!WindowActions.projected([row],id:id,pid:owner+1,original:size))
        precondition(!WindowActions.projected([row],id:id,pid:owner,original:thumb.size))
        row[kCGWindowSharingState as String] = 0
        precondition(!projected([row]))
        row[kCGWindowSharingState as String] = 1
        row[kCGWindowBounds as String] = CGRect(origin:.zero,size:size).dictionaryRepresentation
        precondition(!projected([row]))
        row[kCGWindowIsOnscreen as String] = false
        precondition(!projected([row]))
    }

    private final class Fixture:NSObject,NSWindowDelegate {
        var windows = [NSWindow]()

        func windowDidMiniaturize(_ notification:Notification) {
            print("Fixture did miniaturize")
            fflush(stdout)
        }

        func windowDidDeminiaturize(_ notification:Notification) {
            print("Fixture did restore")
            fflush(stdout)
        }

        func windowWillClose(_ notification:Notification) {
            windows.removeAll { $0 === notification.object as? NSWindow }
        }

        func windowWillEnterFullScreen(_ notification:Notification) {
            print("FAIL zoom entered full screen")
            exit(3)
        }
    }

    @MainActor private static func runFixture() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = Fixture()
        guard let screen = NSScreen.main?.visibleFrame else { exit(2) }
        for i in [1,0] {
            let frame = CGRect(x:screen.midX + (i == 0 ? -370:10),y:screen.midY-125,width:360,height:250)
            let window = NSWindow(contentRect:frame,styleMask:[.closable,.titled,.miniaturizable,.resizable],
                                  backing:.buffered,defer:false)
            window.delegate = controller
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.collectionBehavior = i == 0 ? [.managed,.primary,.fullScreenPrimary]:[.managed,.fullScreenNone]
            window.backgroundColor = i == 0 ? .systemIndigo:.systemTeal
            controller.windows.append(window)
            window.makeKeyAndOrderFront(nil)
            // Pass only the fixture's own WindowServer ID to the parent via AX.
            window.title = names[i] + " #\(window.windowNumber)"
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) {
            app.activate()
            controller.windows.last?.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+35) { app.terminate(nil) }
        withExtendedLifetime(controller) { app.run() }
    }

    // Let AppKit finish its animation before observing or reversing an action.
    private static func settled(_ timeout:TimeInterval = 3,when ready:()->Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var since:Date?
        while Date() < deadline {
            if ready() {
                if since == nil { since = Date() }
                if let since, Date().timeIntervalSince(since) > 0.4 { return true }
            } else { since = nil }
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        }
        return false
    }

    private struct Failure:Error,CustomStringConvertible {
        let description:String
        init(_ text:String) { description = text }
    }

    @MainActor private static func checkNative() throws {
        guard Access.allowed(identifier),
              let original = NSWorkspace.shared.frontmostApplication, original.bundleIdentifier != "com.apple.loginwindow",
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true else {
            print("Needs an unlocked desktop and Accessibility for the fixture")
            exit(2)
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        let files = FileManager.default
        let bundle = files.temporaryDirectory.appendingPathComponent("StageLeftActions-\(UUID().uuidString).app")
        let contents = bundle.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/StageLeftActions")
        try files.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer { try? files.removeItem(at:bundle) }
        let plist:[String:Any] = ["CFBundleIdentifier":identifier,"CFBundleName":"StageLeftActions",
            "CFBundleExecutable":"StageLeftActions","CFBundlePackageType":"APPL","CFBundleVersion":"1"]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        guard let source = Bundle.main.executableURL else { throw Failure("Missing executable") }
        try files.copyItem(at:source.resolvingSymlinksInPath(),to:executable)
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--fixture"]
        try child.run()
        let pid = child.processIdentifier
        defer {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { original.activate(options:[]) }
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        let ax = Access.element(pid)
        guard settled(6,when:{
            guard child.isRunning, let app = NSRunningApplication(processIdentifier:pid),
                  app.bundleIdentifier == identifier else { return false }
            let windows = ax.windows
            return windows.count == 2 && names.allSatisfy { name in windows.contains { $0.name.hasPrefix(name+" #") } }
        }), let owner = NSRunningApplication(processIdentifier:pid),
            let first = ax.windows.first(where:{ $0.name.hasPrefix(names[0]+" #") }),
            let second = ax.windows.first(where:{ $0.name.hasPrefix(names[1]+" #") }),
            let number = first.name.split(separator:"#").last.flatMap({ CGWindowID($0) }),
            let initial = first.rect?.size else { throw Failure("Fixture did not become ready, \(ax.windows.count) AX windows") }
        let a = WindowTarget(owner:owner,element:first), b = WindowTarget(owner:owner,element:second)
        if !a.hasFocus { _ = a.requestFocus() }
        func describe(_ target:WindowTarget) -> String {
            let state = target.element.read(kAXMinimizedAttribute,as:Bool.self)
            let full = target.element.read("AXFullScreen",as:Bool.self)
            return "valid=\(target.isValid) minimized=\(String(describing:state)) focused=\(target.hasFocus) full=\(String(describing:full))"
        }
        func send(_ controls:WindowActions,_ action:WindowAction,_ target:WindowTarget,_ label:String) throws {
            let request = controls.request(action,on:target)
            if case let .dispatched(status) = request { print(label,"AX result",status.rawValue) }
            guard request.accepted else { throw Failure("\(label) rejected \(request) · \(describe(target))") }
        }
        func surface() -> PreviewWindow.Availability {
            let rows = WindowActions.metadata(number) ?? []
            return PreviewWindow.cachedState(rows,id:number,pid:pid,minimized:false,original:initial)
        }
        guard settled(when:{ a.hasFocus && surface() == .visible }) else {
            throw Failure("Fixture started without a visible first window · \(surface())")
        }
        let controls = WindowActions(target:a,sourceID:number)
        guard controls.canPin, controls.canMinimize, controls.canZoom, !controls.minimized else {
            throw Failure("Initial controls pin=\(controls.canPin) minimize=\(controls.canMinimize) zoom=\(controls.canZoom) · \(describe(a))")
        }
        guard controls.request(.minimize,on:b) == .invalidTarget,
              controls.request(.zoom,on:b) == .invalidTarget else { throw Failure("Window substitution accepted") }
        guard !second.minimized else { throw Failure("Sibling already minimized") }
        try send(controls,.minimize,a,"Minimize")
        guard settled(when:{ first.minimized || (surface() == .hidden && !a.hasFocus && b.hasFocus) }) else {
            throw Failure("No miniaturization or hidden surface · \(surface()) · A \(describe(a)) · B \(describe(b))")
        }
        guard !second.minimized else { throw Failure("Sibling minimized too") }
        let restore = WindowActions(target:a,sourceID:number)
        if first.minimized {
            guard restore.canMinimize,restore.minimized,!restore.restoreBySelection,
                  controls.request(.minimize,on:a) == .stateChanged else { throw Failure("Classic minimized or stale-state guard") }
            try send(restore,.minimize,a,"Restore")
            print("Classic minimize and restore")
        } else {
            let projected = WindowActions.projected(WindowActions.metadata(number) ?? [],id:number,pid:pid,original:initial)
            guard !WindowActions(target:a).restoreBySelection else { throw Failure("Inferred stage without evidence") }
            if projected {
                guard restore.restoreBySelection,restore.canMinimize,restore.minimized,!restore.canZoom,
                      controls.request(.minimize,on:a) == .stateChanged,
                      restore.request(.minimize,on:a) == .unavailable else { throw Failure("Stage restore or stale-state guard") }
                print("Stage Manager projection confirmed, Restore selects the window")
            } else {
                guard !restore.restoreBySelection, !restore.minimized else { throw Failure("Unverified hidden frame classified as a projection") }
                print("Hidden without a projection, ordinary selection only")
            }
            guard a.requestFocus(), settled(when:{ a.hasFocus }) else { throw Failure("Could not select original stage window") }
        }
        guard settled(when:{ first.read(kAXMinimizedAttribute,as:Bool.self) == false && surface() == .visible }),
              !WindowActions(target:a,sourceID:number).restoreBySelection else {
            throw Failure("Original surface did not return · \(surface()) · \(describe(a))")
        }
        print("PASS minimize, restore and reject window substitution")
        for (index,target) in [a,b].enumerated() {
            let window = target.element
            guard let start = window.rect else { throw Failure("Missing frame") }
            func restored() -> Bool {
                guard let frame = window.rect else { return false }
                return abs(frame.width-start.width) < 3 && abs(frame.height-start.height) < 3
            }
            try send(WindowActions(target:target),.zoom,target,"Zoom \(index)")
            guard settled(when:{ window.rect != nil && !restored() && window.read("AXFullScreen",as:Bool.self) != true }) else {
                throw Failure("Zoom \(index) did not change frame · \(describe(target))")
            }
            try send(WindowActions(target:target),.zoom,target,"Undo zoom \(index)")
            guard settled(when:{ restored() && window.read("AXFullScreen",as:Bool.self) != true }) else {
                throw Failure("Zoom \(index) did not restore frame · \(describe(target))")
            }
        }
        print("PASS zoom and restore for both types of green button")
        let stale = WindowActions(target:a)
        guard let close = a.closeButton, a.requestClose(close) else { throw Failure("Close request rejected") }
        guard settled(when:{ child.isRunning && ax.windows.count == 1 && second.matches(ax.windows.first) }) else {
            throw Failure("Original window did not close or sibling disappeared")
        }
        guard !stale.perform(.minimize,on:a), !stale.perform(.zoom,on:a) else { throw Failure("Closed target accepted action") }
        guard !stale.perform(.zoom,on:b), b.isValid, !second.minimized else { throw Failure("Wrong target after close") }
        print("PASS closed window rejected")
    }
}
