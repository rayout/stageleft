import Foundation

enum Invocation: String, Codable, CaseIterable {
    case dock, keyboard
}
enum Presentation: String, Codable, CaseIterable, Identifiable {
    case strip, grid, fan, stack, list
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .strip: return "rectangle.split.3x1"
        case .grid: return "square.grid.2x2"
        case .fan: return "fanblades"
        case .stack: return "square.stack.3d.up"
        case .list: return "list.bullet"
        }
    }
}

struct Profile: Codable, Equatable {
    var enabled = true
    var style = Presentation.strip
    var size = 1
    var delay = 250.0
    var dismiss = 180.0
    // Missing from older profiles. This only ever applies to a visible tile.
    var peek: Bool?
    var showsPeek: Bool { style != .list && peek != false }
    mutating func normalize() {
        size = min(2, max(0, size))
        delay = min(1000, max(0, delay))
        dismiss = min(1000, max(0, dismiss))
    }
}
enum Appearance: String, Codable, CaseIterable {
    case system, dark, light
}
enum Accent: String, Codable, CaseIterable {
    case lime, honey, lilac, sea, coral, sky, rose
    var pair: (UInt32,UInt32) {
        switch self {
        case .lime: return (0xC9F745, 0x4B690D)
        case .honey: return (0xFFD397, 0xAE5C26)
        case .lilac: return (0xC2B3FF, 0x56409D)
        case .sea: return (0x80DFCC, 0x136F65)
        case .coral: return (0xFFA887, 0xAD422D)
        case .sky: return (0x91CEFF, 0x275EA1)
        case .rose: return (0xFFABD0, 0x993660)
        }
    }
}
struct Shortcut: Codable, Equatable {
    static let shift: UInt64 = 1 << 17
    static let control: UInt64 = 1 << 18
    static let option: UInt64 = 1 << 19
    static let command: UInt64 = 1 << 20
    static let mask = command | control | option | shift
    var key: UInt16 = 50
    var modifiers: UInt64 = command
    var label = "\u{60}"
    var display: String {
        [(Self.control, "⌃"),(Self.option,"⌥"),(Self.command,"⌘")]
            .filter { modifiers & $0.0 != 0 }.map { $0.1 }.joined() + "  " + (key == 49 ? tr("Пробел","Space"):label)
    }
    var valid: Bool {
        guard modifiers != 0, modifiers & (Self.mask & ~Self.shift) == modifiers,
              ![36,48,53,54,55,56,57,58,59,60,61,62,63,76,123,124,125,126].contains(key)
        else { return false }
        if modifiers == Self.command && [0,6,7,8,9,12,13,35,46,49].contains(key) { return false }
        return !label.isEmpty
    }
    func matches(_ code: UInt16, _ flags: UInt64) -> Bool {
        key == code && (flags & Self.mask & ~Self.shift) == modifiers
    }
}
enum AppShortcut: String, Codable, CaseIterable {
    case off, option, command

    var modifier: UInt64 {
        switch self {
        case .off: return 0
        case .option: return Shortcut.option
        case .command: return Shortcut.command
        }
    }

    var symbol: String {
        switch self {
        case .off: return ""
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }
}

struct Options: Codable, Equatable {
    var keyboard = Profile(enabled: false, delay: 150)
    var dock = Profile()
    var theme = Appearance.system
    var accent = Accent.lime
    var opacity = 0.90
    var glass = false
    var motion = true
    var shortcut = Shortcut()
    // 0.2.1 stored a Boolean. Upgrading must never take over Command-Tab.
    var switchApps: Bool?
    private var tabShortcut: AppShortcut?
    var applicationShortcut: AppShortcut {
        get { tabShortcut ?? (switchApps == true ? .option:.off) }
        set {
            tabShortcut = newValue
            switchApps = nil
        }
    }
    var switchesApps: Bool { keyboard.enabled && applicationShortcut != .off }
    var excluded = [String:Set<Invocation>]()
    var onboarded = false
    // Missing in existing preferences. Upgrading must never opt a user in.
    var rememberPreviews: Bool?
    var preloadAtLaunch: Bool?
    var requestsImages:Bool {
        (dock.enabled && dock.style != .list) || (keyboard.enabled && keyboard.style != .list)
    }

    var usesImages:Bool { onboarded && requestsImages }

    // At first launch the two profiles share the choice, even if the second
    // one is enabled later. Existing per-profile layouts remain independent.
    mutating func setPreviews(_ enabled:Bool) {
        if !onboarded || dock.enabled {
            if !enabled { dock.style = .list }
            else if dock.style == .list { dock.style = .strip }
        }
        if !onboarded || keyboard.enabled {
            if !enabled { keyboard.style = .list }
            else if keyboard.style == .list { keyboard.style = .strip }
        }
    }

    private func canRemember(_ bundle:String) -> Bool {
        usesImages && !bundle.isEmpty && excluded[bundle]?.isEmpty != false
    }

    func preloadAllowed(_ bundle:String) -> Bool {
        preloadAtLaunch == true && canRemember(bundle)
    }

    func rememberAllowed(_ bundle:String) -> Bool {
        rememberPreviews == true && canRemember(bundle)
    }
    func allows(_ source: Invocation, _ bundle: String) -> Bool {
        (source == .dock ? dock : keyboard).enabled && excluded[bundle]?.contains(source) != true
    }
    mutating func normalize() {
        dock.normalize()
        keyboard.normalize()
        opacity = min(1, max(0.65,opacity))
        if !shortcut.valid { shortcut = Shortcut() }
    }
    mutating func resetStyle() {
        theme = .system
        accent = .lime
        opacity = 0.9
        glass = false
        motion = true
        dock.style = .strip
        keyboard.style = .strip
        dock.size = 1
        keyboard.size = 1
    }
}

// One session freezes the order. The current highlight is never a focus event.
struct Selection<ID: Hashable> {
    private(set) var order: [ID]
    private(set) var chosen: ID?
    private(set) var open = true
    private(set) var visible = false
    private var removedAt: Int?
    init(_ order: [ID], current: ID?) {
        self.order = order
        self.chosen = current.flatMap { order.contains($0) ? $0 : nil }
    }
    mutating func show() {
        if open { visible = true }
    }
    mutating func highlight(_ id: ID) {
        guard open, order.contains(id) else { return }
        chosen = id
        removedAt = nil
    }
    mutating func step(_ delta: Int) {
        guard open, !order.isEmpty else { return }
        let count = order.count
        let previous = chosen.flatMap { order.firstIndex(of:$0) } ?? ((removedAt ?? 0) - (delta > 0 ? 1 : 0))
        let index = ((previous + delta) % count + count) % count
        highlight(order[index])
    }
    mutating func remove(_ id: ID) {
        guard let index = order.firstIndex(of:id), open else { return }
        order.remove(at:index)
        if chosen == id {
            chosen = nil
            removedAt = index
        }
        if order.isEmpty { cancel() }
    }
    mutating func cancel() {
        open = false
        visible = false
        chosen = nil
    }
    mutating func finish() -> ID? {
        guard open else { return nil }
        let result = chosen
        cancel()
        return result
    }
}

struct Recency<ID: Hashable> {
    private(set) var latest = [ID]()
    mutating func focus(_ id: ID) {
        if latest.first == id { return }
        latest.removeAll { $0 == id }
        latest.insert(id, at:0)
        if latest.count > 256 { latest.removeLast() }
    }
    mutating func removeAll(where matches:(ID)->Bool) {
        latest.removeAll(where:matches)
    }
    func sorted(_ candidates: [ID], active: ID?) -> [ID] {
        let ids = Set(candidates)
        var seen = Set<ID>()
        return ([active].compactMap { $0 } + latest + candidates).filter { ids.contains($0) && seen.insert($0).inserted }
    }
}

enum Navigation {
    static func shouldReveal(heldMS: Double, delay: Double, steps: Int) -> Bool {
        steps > 1 || heldMS >= delay
    }
    static func index(from index: Int, key: UInt16, count: Int, columns: Int) -> Int {
        guard count > 0 else { return 0 }
        let vertical = key == 125 || key == 126
        let forward = key == 124 || key == 125
        let stride = vertical ? max(1, columns) : 1
        var next = index + (forward ? stride : -stride)
        if vertical && stride > 1 {
            if next >= count { next = index % stride }
            else if next < 0 { next = index + ((count - 1 - index) / stride) * stride }
        }
        return ((next % count) + count) % count
    }
}
