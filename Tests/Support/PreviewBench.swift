import AppKit
import ScreenCaptureKit

final class InactiveDocument:NSWindow {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

// Use only the temporary child as a window source. The active application is
// the starting point of the app rail, never scanned, activated or captured.
extension ApplicationHistory {
    // The sample app deliberately stays an accessory. A regular child
    // would take foreground focus from the user during launch.
    mutating func seed(_ front:NSRunningApplication,_ sample:NSRunningApplication) {
        apps = [front.bundleIdentifier!:front,sample.bundleIdentifier!:sample]
        running = [front.bundleIdentifier!,sample.bundleIdentifier!]
    }
}

extension Switcher {
    func seed(_ owner:NSRunningApplication) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app != owner,
              let id = app.bundleIdentifier else { return false }
        front = app
        history.seed(app,owner)
        return history.selection(active:id,delta:1)?.app == owner.bundleIdentifier
    }
}

extension FocusedPreviews {
    var payload:Int { entries.values.reduce(0) { $0 + $1.pixels.byteCount } }
    var immediate:[CGWindowID] { recent }
    func insert(_ image:CGImage,for window:Window) { store(window,image,initial:false) }
    func pixels(_ id:CGWindowID) async -> CGImage? { await entries[id]?.pixels.read() }
    func isolate() { timer?.invalidate();timer = nil }
}

extension WindowSources {
    var freshEnumeration:Bool { lookups[.visible] != nil }
    var bindingCount:Int { recent.count }
    @MainActor func testIdentity(_ rows:[Candidate]) async -> Bool {
        guard rows.count > 1,let first = rows.first,let other = rows[1].handle,
              let good = recent[first.id] else { print("No visible binding",recent.count);return false }
        let wrong = Binding(window:PreviewWindow(target:other,id:good.window.id),source:good.source)
        let bad = await Self.revalidate([first.id:wrong],among:rows)
        guard bad.isEmpty else { print("Reused a different AX window");return false }
        clear()
        guard let reused = try? await window(for:first.id,among:rows),
              reused.windowID == good.window.id else { print("Window identity changed");return false }
        guard !freshEnumeration,invalidateReuse(first.id,source:reused) else {
            print("No repeat hit",freshEnumeration,first.app.isHidden,recent.count)
            return false
        }
        guard let fresh = try? await window(for:first.id,among:rows),freshEnumeration,
              fresh.windowID == good.window.id else { print("Fresh lookup after invalidation failed");return false }
        // A newly opened sibling causes a full lookup while the first
        // capture is using its shortcut. That lookup is also a valid retry.
        clear()
        recent[rows[1].id] = nil
        guard let hit = try? await window(for:first.id,among:rows),!freshEnumeration,
              let sibling = try? await window(for:rows[1].id,among:rows),freshEnumeration,
              sibling.windowID != hit.windowID,invalidateReuse(first.id,source:hit),
              let retry = try? await window(for:first.id,among:rows),retry.windowID == good.window.id,
              lookups[.retryVisible] == nil,lookups[.all] == nil else {
            print("Redundant enumeration for mixed list",lookups[.retryVisible] != nil,lookups[.all] != nil)
            return false
        }
        forget(first.id.pid)
        guard recent.isEmpty else { print("Owner bindings retained");return false }
        reset()
        return targets.isEmpty && lookups.isEmpty && sources.isEmpty
    }
}

extension Thumbnails {
    func progress(_ entries:ArraySlice<Card>) -> String {
        entries.map { card in
            let id = card.id
            if card.image != nil { return "ready" }
            if !visible.contains(id) { return "offscreen" }
            if wanted.contains(id) { return "queued" }
            if completed.contains(id) { return "empty" }
            if restoring[id] != nil { return "restoring" }
            guard requests[id] != nil else { return "idle" }
            return sources.sourceID(for:id) == nil ? "lookup":"capture"
        }.joined(separator:",")
    }
}

@main
struct PreviewBench {
    static let identifier = "local.stageleft.fixture"
    static let letters = (1...12).map { "Sample \($0)" }
    static var failed = false
    static var windows = [NSWindow]()

    @MainActor static func main() throws {
        let app = NSApplication.shared
        if Bundle.main.bundleIdentifier == identifier {
            makeWindows()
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
        let contents = executable.deletingLastPathComponent().appendingPathComponent("StageLeftBenchFixture.app/Contents")
        let path = contents.appendingPathComponent("MacOS/StageLeftBenchFixture")
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        let plist:[String:Any] = ["CFBundleIdentifier":identifier,"CFBundleName":"StageLeftBenchFixture",
            "CFBundleExecutable":"StageLeftBenchFixture","CFBundlePackageType":"APPL","CFBundleVersion":"1",
            "LSUIElement":!CommandLine.arguments.contains("resources")]
        try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"),options:.atomic)
        try Data(contentsOf:executable).write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:path.path)
        let config = NSWorkspace.OpenConfiguration()
        if CommandLine.arguments.contains("resources") { config.arguments = ["--resources"] }
        config.activates = false
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = true
        let started = Date()
        NSWorkspace.shared.openApplication(at:contents.deletingLastPathComponent(),configuration:config) { instance,error in
            Task { @MainActor in
                guard let instance,instance.bundleIdentifier == identifier,
                      instance.bundleURL?.resolvingSymlinksInPath() == contents.deletingLastPathComponent().resolvingSymlinksInPath()
                else { print("Background fixture not available",String(describing:error));exit(2) }
                await wait(0.65)
                await measure(instance)
                if instance.isActive { original.activate(options:[]) }
                instance.terminate()
                for _ in 0..<80 where !instance.isTerminated { await wait(0.02) }
                if !instance.isTerminated { failed = true }
                print("Fixture complete",String(format:"%.2fs",Date().timeIntervalSince(started)),failed ? "FAIL":"PASS")
                exit(failed ? 1:0)
            }
        }
        app.run()
    }

    @MainActor private static func makeWindows() {
        if !CommandLine.arguments.contains("--resources") { NSApp.setActivationPolicy(.accessory) }
        DispatchQueue.main.async {
            guard let frame = NSScreen.screens.first?.visibleFrame else { exit(2) }
            let root = NSMenu()
            let item = NSMenuItem(title:"Window",action:nil,keyEquivalent:"")
            let menu = NSMenu(title:"Window")
            item.submenu = menu
            root.addItem(NSMenuItem())
            root.addItem(item)
            NSApp.mainMenu = root
            NSApp.windowsMenu = menu
            for (index,title) in letters.enumerated().reversed() {
                let box = CGRect(x:frame.minX-620,y:frame.minY-230,width:628,height:285)
                let window = InactiveDocument(contentRect:box,
                    styleMask:[.closable,.miniaturizable,.resizable,.titled],backing:.buffered,defer:false)
                window.isReleasedWhenClosed = false
                window.tabbingMode = .disallowed
                window.title = title
                window.backgroundColor = [.systemOrange,.systemTeal,.systemIndigo,.systemBlue][index%4]
                window.collectionBehavior = [.transient,.ignoresCycle]
                window.ignoresMouseEvents = true
                window.setFrameOrigin(box.origin)
                let label = NSTextField(labelWithString:title)
                label.frame.origin = CGPoint(x:24,y:120)
                label.sizeToFit()
                window.contentView?.addSubview(label)
                window.order(.below,relativeTo:0)
                NSApp.addWindowsItem(window,title:title,filename:false)
                windows.append(window)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+90) { NSApp.terminate(nil) }
        NSApp.run()
    }

    static func wait(_ duration:Double) async { try? await Task.sleep(nanoseconds:UInt64(duration*1e9)) }

    private static var now:Double { ProcessInfo.processInfo.systemUptime * 1000 }

    private static func result(_ key:String,_ values:[Double]) {
        let v = values.sorted()
        guard !v.isEmpty else { print(key,"no samples"); failed = true; return }
        let p95 = v[(v.count * 95 + 99)/100-1]
        let median = (v[v.count/2] + v[(v.count-1)/2])/2
        print(key,"n",v.count,String(format:"median %.2f p95 %.2f max %.2f ms",median,p95,v.last!))
        fflush(stdout)
    }

    @MainActor private static func until(_ end:Double,_ done:()->Bool) async -> Bool {
        while !done() {
            if now > end { return false }
            await wait(0.001)
        }
        return true
    }

    @MainActor static func measure(_ owner:NSRunningApplication) async {
        let groups = Set(CommandLine.arguments.dropFirst(2))
        guard !owner.isActive else { print("Unexpected sample activation");failed = true;return }
        guard !groups.isEmpty,groups.isSubset(of:["dock","sources","priority","tab","memory","panel","resources","policies"]),
              let screen = NSScreen.screens.first else {
            print("Use --run followed by dock, sources, priority, tab, memory, resources, policies or panel"); failed = true;return
        }
        let suite = "local.stageleft.timing.\(getpid())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = Preferences(defaults:defaults)
        prefs.value.onboarded = true
        prefs.value.keyboard.enabled = true
        prefs.value.applicationShortcut = .option
        let engine = Switcher(prefs)
        defer { engine.cancel() }
        let panel = engine.picker
        panel.panel.ignoresMouseEvents = true
        panel.panel.alphaValue = 0
        let anchor = Anchor(edge:.bottom,icon:CGRect(x:screen.frame.midX,y:0,width:40,height:40),display:screen)
        let rows:[Candidate] = await withCheckedContinuation { reply in
            engine.catalog.queue.async(execute:DispatchWorkItem {
                reply.resume(returning:engine.catalog.scan(owner,forPicker:.grid).windows)
            })
        }
        guard rows.count == letters.count,rows.allSatisfy({ $0.app == owner && $0.window != nil }) else {
            print("Invalid fixture",rows.count,rows.filter { $0.window != nil }.count); failed = true; return
        }
        print("Fixture windows",rows.count,"direct identifiers",rows.filter { $0.captureID != nil }.count)
        if groups.contains("resources") { await backgroundResources(owner,rows) }
        if groups.contains("policies") { await checkPolicies(owner,engine,anchor) }
        if groups.contains("dock") {
            prefs.value.dock.style = .list
            for n in [1,4] {
                var samples = [Double]()
                for _ in 0..<20 {
                    // Simulate a busy catalog. Measure only work AFTER the gate opens.
                    let gate = DispatchSemaphore(value:0)
                    engine.catalog.queue.async { gate.wait() }
                    for _ in 0..<n { engine.hover(owner,at:anchor,preparing:true) }
                    let start = now
                    gate.signal()
                    guard await until(start+3000,{ panel.model.cards.count == rows.count }),
                          panel.model.cards.map(\.id) == rows.map(\.id),!panel.shown else {
                        print("Dock lost target");failed = true;return
                    }
                    samples.append(now-start)
                    engine.cancel()
                }
                result("catalog x\(n)",samples)
            }
            prefs.value.dock.style = .strip
        }
        if groups == ["dock"] { return }
        guard CGPreflightScreenCaptureAccess() else { print("Screen access unavailable"); failed = true;return }
        if groups.contains("sources") {
            let sources = WindowSources()
            var samples = [Double]()
            var stable = [CGWindowID]()
            var fresh = 0
            var firstTarget = [Double]()
            for i in 0...20 {
                sources.clear()
                let start = now
                var ids = [CGWindowID]()
                for row in rows {
                    guard let source = try? await sources.window(for:row.id,among:rows),
                          source.owningApplication?.processID == owner.processIdentifier,
                          source.title == row.rawTitle else {
                        print("Source mismatch",i,ids.count);failed = true;return
                    }
                    ids.append(source.windowID)
                    if ids.count == 1 && i > 0 { firstTarget.append(now-start) }
                }
                let elapsed = now-start
                if i == 0 { stable = ids; print("First lookup ms",Int(elapsed),"bindings",sources.bindingCount) }
                else {
                    if sources.freshEnumeration { fresh += 1 }
                    samples.append(elapsed)
                }
                guard stable == ids,Set(ids).count == rows.count else { failed = true;return }
                await wait(0.05)
            }
            result("repeat sources",samples)
            result("first source in repeat",firstTarget)
            print("full enumerations in repeats",fresh)
            if !(await sources.testIdentity(rows)) { print("Metadata identity or invalidation failure");failed = true }
        }
        if groups.contains("priority") { await queueTiming(rows) }
        if groups.contains("tab") {
            guard engine.seed(owner) else { print("No app pair");failed = true;return }
            let previous = panel.thumbnails.captureCount
            engine.keyboard.send(.application(1))
            await wait(0.030)
            engine.keyboard.send(.cancel)
            await wait(0.150)
            guard !panel.shown,panel.model.cards.isEmpty,panel.thumbnails.captureCount == previous
            else { print("Unexpected capture for a tap");failed = true;return }
            prefs.value.keyboard.delay = 500
            prefs.value.keyboard.style = .list
            engine.keyboard.send(.application(1))
            await wait(0.37)
            guard panel.model.applications == nil,panel.thumbnails.captureCount == previous
            else { print("List prepared images");failed = true;return }
            engine.keyboard.send(.cancel)
            prefs.value.keyboard.style = .strip
            engine.keyboard.send(.application(1))
            guard await until(now+455,{ !panel.model.cards.isEmpty }),!panel.shown
            else { print("Held Tab did not prepare before reveal");failed = true;return }
            engine.keyboard.send(.cancel)
            await wait(0.220)
            guard !panel.shown,panel.model.cards.isEmpty,panel.model.applications == nil
            else { print("Late Tab response");failed = true;return }
            prefs.value.keyboard.delay = 150
        }
        if groups.contains("tab") || groups.contains("panel") {
            for tab in [true,false] where groups.contains(tab ? "tab":"panel") {
                var starts = [Double](), lag = [Double](), first = [Double](), shown = [Double]()
                var ready = 0
                let runs = 20
                for run in 0...runs {
                    if tab && !engine.seed(owner) { print("No app pair");failed = true;return }
                    let start = now
                    if tab { engine.keyboard.send(.application(1)) }
                    else { engine.hover(owner,at:anchor,preparing:true) }
                    var reveal:Double?, picture:Double?, delivered = false
                    var primed = false
                    var completed = false
                    var reported = false
                    while now-start < 4000 {
                        if !tab && !delivered && now-start >= 210 {
                            delivered = true
                            engine.showHover(owner,at:anchor)
                        }
                        let cards = panel.model.cards.prefix(3)
                        if picture == nil,cards.first?.image != nil { picture = now }
                        if panel.shown,reveal == nil {
                            reveal = now
                            primed = cards.count == 3 && cards.allSatisfy { $0.image != nil }
                        }
                        if let reveal, cards.count == 3 && cards.allSatisfy({ $0.image != nil }) {
                            completed = true
                            if run > 0 {
                                starts.append(now-start)
                                lag.append(now-reveal)
                                first.append((picture ?? now)-start)
                                shown.append(reveal-start)
                                if primed { ready += 1 }
                            }
                            break
                        }
                        if !reported,now-start > 950 {
                            print("Slow pass",tab ? "tab":"hover",run,panel.thumbnails.progress(cards))
                            reported = true
                        }
                        await wait(0.001)
                    }
                    if !completed || starts.count != run || !panel.shown || panel.model.cards.count != rows.count {
                        print("Panel failed",tab,run,panel.model.cards.count,panel.model.cards.filter{$0.image != nil}.count)
                        print("At deadline",panel.thumbnails.progress(panel.model.cards.prefix(3)))
                        failed = true;engine.cancel();return
                    }
                    engine.cancel()
                    await wait(0.07)
                }
                let mode = tab ? "tab":"hover"
                print(mode,"ready at reveal",ready,"/",runs)
                result(mode+" reveal",shown)
                result(mode+" first",first)
                result(mode+" three",starts)
                result(mode+" after reveal",lag)
            }
        }
        if groups.contains("memory") { await memoryTiming(owner,rows) }
        if owner.isActive || engine.keyboard.enabled { print("Unexpected activation");failed = true }
    }

    @MainActor private static func checkPolicies(_ app:NSRunningApplication,_ engine:Switcher,_ anchor:Anchor) async {
        let panel = engine.picker
        let model = panel.model
        let original = engine.prefs.value
        defer { engine.cancel();engine.prefs.value = original }
        engine.prefs.value.keyboard.style = .auto
        engine.prefs.value.dock.style = .auto
        for rule in [WindowPrivacy.private,.titlesOnly,.normal] {
            engine.prefs.value.setPrivacy(rule,for:identifier)
            for keys in [false,true] {
                guard engine.seed(app) else { print("Lost foreground"); failed = true;return }
                let count = panel.thumbnails.captureCount
                if keys { engine.keyboard.send(.application(1)) }
                else { engine.hover(app,at:anchor) }
                guard await until(now+1800,{ panel.shown && model.cards.count == letters.count }) else {
                    print("Missing panel",rule,keys);failed = true;return
                }
                if rule == .normal {
                    guard model.style == .grid, model.profile.size == 0,
                          await until(now+1500,{ model.cards.contains { $0.image != nil } })
                    else { print("No normal images",keys);failed = true;return }
                } else {
                    if keys { engine.keyboard.send(.window(1)) }
                    guard let row = model.cards.last else { failed = true;return }
                    model.point(at:row.id,inside:true)
                    await wait(0.52)
                    let hidden = rule == .private
                    guard model.style == .list, !panel.peek.shown, panel.thumbnails.captureCount == count,
                          model.cards.allSatisfy({ card in
                              card.image == nil && card.liveFrame == nil && !card.loading &&
                              model.announcement(card).contains("Sample ") != hidden &&
                              (!hidden || card.status.isEmpty)
                          }) else { print("Private data exposed",rule,keys);failed = true;return }
                    if !keys && hidden {
                        guard await until(now+1200,{ model.cards.last?.actions.canPin == true }) else {
                            print("Pin disabled");failed = true;return
                        }
                        model.act(row.id,.pin)
                        guard model.pinned.contains(row.id),model.cards.last?.id == row.id
                        else { print("Pin moved current session");failed = true;return }
                        engine.cancel()
                        engine.hover(app,at:anchor)
                        guard await until(now+1200,{ panel.shown && model.cards.first?.id == row.id }),
                              model.pinned.contains(row.id)
                        else { print("Pinned window lost");failed = true;return }
                    }
                }
                engine.cancel()
                guard !panel.shown,model.cards.isEmpty else { failed = true;return }
            }
        }
        print("PASS Dock + Tab private labels, titles only, no reads, no Peek, pin ordering and automatic grid")
    }

    @MainActor private static func queueTiming(_ rows:[Candidate]) async {
        let model = PickerState()
        model.profile.style = .grid
        model.layout = PickerLayout(profile:model.profile,count:rows.count,available:CGSize(width:2100,height:1500))
        guard model.layout.capacity >= rows.count,let last = rows.last else { failed = true;return }
        let pixels = bitmap(0)
        var calls = 0, targetCall = 0, active = 0, peak = 0
        let thumbnails = Thumbnails { window,_,_ in
            calls += 1
            if window.title == last.rawTitle { targetCall = calls }
            active += 1
            peak = max(active,peak)
            defer { active -= 1 }
            try await Task.sleep(nanoseconds:50_000_000)
            return pixels
        }
        var times = [Double](), totals = [Double]()
        for _ in 0..<12 {
            calls = 0
            targetCall = 0
            model.cards = rows.map { Card(id:$0.id,title:$0.title,status:"",current:false,loading:true) }
            model.selected = rows.first?.id
            thumbnails.begin(rows,model:model)
            guard await until(now+4000,{ calls >= 3 }) else { print("No first wave");failed = true;return }
            let start = now
            model.point(at:last.id,inside:true)
            guard await until(start+2000,{ model.cards.last?.image != nil }) else { failed = true;return }
            times.append(now-start)
            guard await until(start+2000,{ model.cards.allSatisfy{ $0.image != nil } }),
                  calls == rows.count,peak == 3,(4...6).contains(targetCall)
            else { print("Unexpected capture order",targetCall,calls,peak);failed = true;return }
            totals.append(now-start)
            model.clearPointer()
            thumbnails.clear()
        }
        print("queue position",targetCall,"of",rows.count,"peak",peak)
        result("hovered queued (50 ms per capture)",times)
        result("all queued",totals)
        // The last card is selected before the panel opens. A newer hover
        // then supersedes one that has not yet started a capture.
        calls = 0
        targetCall = 0
        model.cards = rows.map { Card(id:$0.id,title:$0.title,status:"",current:false,loading:true) }
        model.selected = last.id
        thumbnails.begin(rows,model:model)
        guard await until(now+4000,{ calls >= 3 }),(1...3).contains(targetCall)
        else { print("Selected card missed first wave",targetCall);failed = true;return }
        model.point(at:rows[8].id,inside:true)
        model.point(at:rows[10].id,inside:true)
        guard await until(now+2000,{ model.cards[10].image != nil }),model.cards[8].image == nil,
              peak == 3 else { print("Stale hover won");failed = true;return }
        thumbnails.clear()
    }

    // Repeatable 1024x640 BGRA surfaces. Each contains regions with a flat
    // fill, short repeated patterns and a quarter of seeded visual noise.
    private static func bitmap(_ seed:Int) -> CGImage {
        let width = 1024, height = 640
        let c = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:4*width,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue |
                CGBitmapInfo.byteOrder32Little.rawValue)!
        let bytes = c.data!.assumingMemoryBound(to:UInt32.self)
        var value = UInt32(seed+11)
        for i in 0..<(width*height) {
            value = value &* 1664525 &+ 1013904223
            let x = i%width, y = i/width
            let tone = x < 256 ? value >> 8 : UInt32((y/17 + x/310 + seed) % 40) &* 0x020303
            bytes[i] = 0xff000000 | tone
        }
        return c.makeImage()!
    }

    // Measure the verifier in a steady state. Only the test process and the
    // named fixture are inspected. The timer never samples image contents.
    private struct Usage {
        let cpu:Double
        let memory:UInt64
        let wakeups:UInt64
        init?() {
            var info = rusage_info_v4()
            let code = withUnsafeMutablePointer(to:&info) { p in
                p.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
                    proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)
                }
            }
            var r = rusage()
            guard code == 0,getrusage(RUSAGE_SELF,&r) == 0 else { return nil }
            func seconds(_ t:timeval) -> Double { Double(t.tv_sec)+Double(t.tv_usec)/1e6 }
            cpu = seconds(r.ru_utime)+seconds(r.ru_stime)
            memory = info.ri_phys_footprint
            wakeups = info.ri_interrupt_wkups
        }
    }

    @MainActor private static func backgroundResources(_ owner:NSRunningApplication,_ rows:[Candidate]) async {
        guard owner.activationPolicy == .regular, !owner.isActive else {
            print("No inactive regular fixture");failed = true;return
        }
        var settings = Options()
        settings.onboarded = true
        settings.rememberPreviews = true
        let cache = FocusedPreviews()
        cache.configure(settings:settings,running:true,apps:[owner])
        defer { cache.configure(settings:settings,running:false) }
        let sources = WindowSources()
        for (i,row) in rows.enumerated() {
            guard let target = row.handle,let source = try? await sources.window(for:row.id,among:rows),
                  source.title == row.rawTitle else { failed = true;return }
            cache.insert(bitmap(i),for:PreviewWindow(target:target,id:source.windowID))
        }
        await wait(1.5)
        guard cache.count == rows.count,let start = Usage() else {
            print("Unexpected sample count",cache.count);failed = true;return
        }
        let t = now
        await wait(10)
        let elapsed = (now-t)/1000
        guard cache.count == rows.count,let end = Usage(), !owner.isActive else {
            print("Fixture changed");failed = true;return
        }
        print(String(format:"resources %.2fs process CPU %.3f%%, interrupt wakeups %.2f/s, footprint %.2f -> %.2f MiB",
            elapsed,(end.cpu-start.cpu)*100/elapsed,Double(end.wakeups-start.wakeups)/elapsed,
            Double(start.memory)/1048576,Double(end.memory)/1048576))
    }

    @MainActor private static func memoryTiming(_ owner:NSRunningApplication,_ rows:[Candidate]) async {
        var settings = Options()
        settings.onboarded = true
        settings.rememberPreviews = true
        let cache = FocusedPreviews()
        cache.configure(settings:settings,running:true,apps:[owner])
        let sources = WindowSources()
        var bytes = 0
        for (i,row) in rows.enumerated() {
            guard let target = row.handle,let source = try? await sources.window(for:row.id,among:rows),
                  source.title == row.rawTitle else { failed = true;return }
            let image = bitmap(i)
            bytes += image.bytesPerRow * image.height
            cache.insert(image,for:PreviewWindow(target:target,id:source.windowID))
            cache.isolate()
        }
        await wait(1)
        print("memory images",cache.count,"input bytes",bytes,"retained payload",cache.payload)
        guard cache.count == rows.count,cache.payload < bytes else { failed = true;return }
        var samples = [Double]()
        var ids = [CGWindowID]()
        for (i,row) in rows.enumerated() {
            let start = now
            guard let id = cache.storedWindow(for:row)?.id,let saved = await cache.pixels(id) else {
                print("Missing cache entry",i);failed = true;return
            }
            samples.append(now-start)
            ids.append(id)
            let input = bitmap(i)
            guard let expected = input.dataProvider?.data, let actual = saved.dataProvider?.data,
                  CFEqual(expected,actual),input.width == saved.width,input.height == saved.height,
                  input.colorSpace == saved.colorSpace,input.bitmapInfo == saved.bitmapInfo,
                  input.bytesPerRow == saved.bytesPerRow else { print("Changed pixels",i);failed = true;return }
        }
        result("cache pixel access",samples)
        guard cache.immediate == Array(ids.suffix(4)),
              let first = cache.storedWindow(for:rows[0]),
              let source = try? await sources.window(for:rows[0].id,among:rows),
              source.windowID == first.id,source.owningApplication?.processID == owner.processIdentifier,
              let capture = try? await Thumbnails.snapshot(source,PreviewWindow.savedPixels) else {
            print("No sample frame for lossless check");failed = true;return
        }
        guard let card = try? await Thumbnails.snapshot(source,PreviewWindow.savedPixels,ordinaryCard:true),
              card.width == capture.width,card.height == capture.height,
              Thumbnails.hasContent(card,minimumSamples:48),
              let sample = card.dataProvider?.data,let reference = capture.dataProvider?.data else {
            print("Incomplete visible frame");failed = true;return
        }
        print("sample dimensions",card.width,card.height,"identical visible pixels",CFEqual(sample,reference))
        let frame = PreviewPixels(capture)
        let size = frame.byteCount
        frame.compact()
        guard await until(now+1500,{ frame.byteCount < size }),let decoded = await frame.read(),
              let original = capture.dataProvider?.data,let actual = decoded.dataProvider?.data,
              CFEqual(original,actual),capture.bitmapInfo == decoded.bitmapInfo,
              capture.colorSpace == decoded.colorSpace else {
            print("Capture round trip failed",size,capture.bitsPerPixel,capture.bytesPerRow);failed = true;return
        }
        print("sample frame lossless",size,"to",frame.byteCount,"bytes")
        // Replace a cold item and clear while its displaced neighbor is encoding.
        cache.insert(capture,for:first)
        guard cache.count == rows.count,cache.immediate.last == first.id,
              await cache.pixels(first.id) === capture else { failed = true;return }
        cache.configure(settings:settings,running:false)
        await wait(0.05)
        if cache.count != 0 || cache.payload != 0 || !cache.immediate.isEmpty { failed = true }
    }
}
