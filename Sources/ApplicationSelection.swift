import AppKit

// The app order is immutable during navigation. Each change of app invalidates
// the previous AX scan, even if Tab brings us back to the same bundle.
struct ApplicationSelection {
    enum Target: Equatable {
        case application(String), window(WindowID), waiting, unavailable
    }

    private(set) var order: [String]
    private(set) var app: String
    private(set) var revision = 0
    private(set) var windows: Selection<WindowID>?
    private(set) var inWindows = false
    private var offset = 0

    init?(running:[String], recent:Recency<String>, active:String, delta:Int, empty:Set<String> = []) {
        let ids = recent.sorted(running,active:active)
        guard ids.first == active else { return nil }
        order = ids.filter { !empty.contains($0) }
        guard order.contains(where:{ $0 != active }) else { return nil }
        app = active
        // A click on the desktop makes Finder active, even with no windows.
        // Start just before the first eligible app without putting Finder back.
        if empty.contains(active) {
            focus(delta < 0 ? order[order.count-1]:order[0])
        } else { step(delta) }
    }

    var index: Int { order.firstIndex(of:app) ?? 0 }
    var target: Target {
        guard inWindows else { return .application(app) }
        guard let windows else { return .waiting }
        return windows.chosen.map(Target.window) ?? .unavailable
    }

    mutating func navigate(_ command:KeyCommand) {
        switch command {
        case .application(let delta): step(delta)
        case .window(let delta): selectWindow(delta)
        case .arrow(126): up()
        case .arrow(125): selectWindow(1)
        case .arrow(let key):
            let delta = key == 123 ? -1 : 1
            if inWindows { selectWindow(delta) }
            else { step(delta) }
        default: break
        }
    }

    mutating func step(_ delta:Int) {
        focus(order[((index + delta) % order.count + order.count) % order.count])
    }

    mutating func focus(_ bundle:String) {
        guard order.contains(bundle) else { return }
        up()
        if app == bundle { return }
        app = bundle
        revision &+= 1
        windows = nil
    }

    mutating func forget(_ bundle:String) {
        guard bundle != app else { return }
        order.removeAll { $0 == bundle }
    }

    mutating func up() {
        inWindows = false
        offset = 0
        if let windows { self.windows = Selection(windows.order,current:nil) }
    }

    mutating func selectWindow(_ delta:Int) {
        if inWindows {
            if windows == nil { offset += delta }
            else { windows?.step(delta) }
            return
        }
        inWindows = true
        // The first step enters the row at its first (or last) window.
        offset = delta < 0 ? -1 : 0
        applyOffset()
    }

    @discardableResult
    mutating func load(_ ids:[WindowID], revision:Int) -> Bool {
        guard self.revision == revision, windows == nil else { return false }
        windows = Selection(ids,current:nil)
        if inWindows { applyOffset() }
        return true
    }

    mutating func remove(_ id:WindowID) {
        windows?.remove(id)
    }

    private mutating func applyOffset() {
        guard let order = windows?.order, !order.isEmpty else { return }
        windows?.highlight(order[(offset % order.count + order.count) % order.count])
    }
}

// Updated from workspace notifications. No window enumeration, captures or
// permission prompts are needed for a quick application switch.
struct ApplicationHistory {
    private(set) var apps = [String:NSRunningApplication]()
    private(set) var windowCandidates = [NSRunningApplication]()
    private var running = [String]()
    private var recent = Recency<String>()
    private(set) var seed = UUID()
    private var initial = [String]()

    // Called in the keyboard event tap. Use only counts already in memory.
    func accepts(_ bundle:String,count:(NSRunningApplication)->Int? = { _ in nil }) -> Bool {
        guard apps[bundle] != nil,apps.count > 1 else { return false }
        return windowCandidates.isEmpty || windowCandidates.contains {
            $0.bundleIdentifier != bundle && count($0) != 0
        }
    }

    mutating func refresh(active:NSRunningApplication?, options:Options, enabled:Bool,
                          runningApps:@autoclosure ()->[NSRunningApplication] = NSWorkspace.shared.runningApplications) {
        guard enabled, options.switchesApps else { self = Self(); return }
        let candidates = runningApps().filter {
            guard $0.activationPolicy == .regular, !$0.isTerminated, $0.processIdentifier != getpid(),
                  let id = $0.bundleIdentifier, !id.isEmpty, id != Bundle.main.bundleIdentifier else { return false }
            return options.allows(.keyboard,id)
        }
        windowCandidates = options.appsWithWindowsOnly == true ? candidates:[]
        let previous = apps
        apps.removeAll(keepingCapacity:true)
        running.removeAll(keepingCapacity:true)
        for candidate in candidates {
            guard let id = candidate.bundleIdentifier else { continue }
            if apps[id] == nil { running.append(id) }
            if apps[id] == nil || candidate == active || (candidate == previous[id] && apps[id] != active) {
                apps[id] = candidate
            }
        }
        let live = Set(running)
        recent.removeAll { !live.contains($0) }
        initial.removeAll { !live.contains($0) }
        if let id = active?.bundleIdentifier, live.contains(id) { recent.focus(id) }
    }

    // At launch there is no activation history yet. Use only the owning PIDs
    // of ordinary on-screen windows as a fallback behind observed focus events.
    static func visibleOwners() -> [pid_t] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
            kCGNullWindowID) as? [[String:Any]] ?? []
        return rows.compactMap { row -> pid_t? in
            guard row[kCGWindowLayer as String] as? Int == 0 else { return nil }
            return row[kCGWindowOwnerPID as String] as? pid_t
        }
    }

    mutating func seedOrder(_ owners:[pid_t],token:UUID) {
        guard token == seed else { return }
        let ids = Dictionary(uniqueKeysWithValues:apps.map { ($0.value.processIdentifier,$0.key) })
        initial = owners.compactMap { ids[$0] }
    }

    mutating func selection(active:String,delta:Int,count:(NSRunningApplication)->Int? = { _ in nil }) -> ApplicationSelection? {
        var empty = Set<String>()
        if !windowCandidates.isEmpty {
            // A bundle can have several processes. Hide it only when every
            // instance is known empty. Prefer a confirmed window to an unknown.
            for candidate in windowCandidates {
                guard let id = candidate.bundleIdentifier,let current = apps[id],current != candidate else { continue }
                let currentCount = count(current),nextCount = count(candidate)
                if nextCount != 0 && (currentCount == 0 || (currentCount == nil && nextCount != nil)) {
                    apps[id] = candidate
                }
            }
            for (id,app) in apps where count(app) == 0 { empty.insert(id) }
        }
        return ApplicationSelection(running:initial+running,recent:recent,active:active,delta:delta,empty:empty)
    }

    func activate(_ bundle:String) -> Bool {
        guard let app = apps[bundle], !app.isTerminated else { return false }
        if app.isHidden { app.unhide() }
        return app.isActive || app.activate(options:[])
    }
}
