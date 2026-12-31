import AppKit

// Only explicit shortcuts are persisted. Window titles, icons, running
// applications and the order of temporary tiles belong to this session.
struct AppDockOptions: Codable, Equatable {
    enum Visibility:String,Codable,CaseIterable { case smart, always, edge }
    enum Click:String,Codable,CaseIterable { case minimizeOrPreviews, focusOrPreviews, cycle }
    enum Surface:String,Codable,CaseIterable { case glass, solid, minimal }
    enum Indicator:String,Codable,CaseIterable { case dots, number, line }
    enum Zoom:String,Codable,CaseIterable { case off, lift, wave }
    enum Alignment:String,Codable,CaseIterable { case start, middle, end }
    enum Middle:String,Codable,CaseIterable { case choose, hide, finder, none }
    var enabled = false
    var edge = Edge.bottom
    var visibility = Visibility.smart
    var click = Click.cycle
    var allDisplays = false
    var size = 52
    var showFolders = true
    var windowsOnly = true
    var pinned = [String]()
    var hidden = [String]()
    // Keep 0.3.0 profiles intact and leave wheel gestures opt-in.
    private var gridButton:AppDockLauncher?
    private var scrollWindows:Bool?
    private var previewGroups:Bool?
    var groupPreviews:Bool {
        get { previewGroups == true }
        set { previewGroups = newValue ? true:nil }
    }
    // Missing in older profiles. Keep separate running icons until the
    // user chooses to access these apps through the group alone.
    private var separateGroupIcons:Bool?
    var showGroupedAppsSeparately:Bool {
        get { separateGroupIcons != false }
        set { separateGroupIcons = newValue ? nil:false }
    }
    private var recentGroupApps:Bool?
    var recentGroupsFirst:Bool {
        get { recentGroupApps == true }
        set { recentGroupApps = newValue ? true:nil }
    }
    private var switchGroupWindows:Bool?
    var keyboardGroupWindows:Bool {
        get { switchGroupWindows == true }
        set { switchGroupWindows = newValue ? true:nil }
    }
    // Older profiles have no override. The system Dock is only touched
    // while the user has actually enabled the StageLeft Dock.
    private var keepSystemDock:Bool?
    var hideSystemDock:Bool {
        get { keepSystemDock != true }
        set { keepSystemDock = newValue ? nil:true }
    }
    private var coverDockOnZoom:Bool?
    var fitOnZoom:Bool {
        get { coverDockOnZoom != true }
        set { coverDockOnZoom = newValue ? nil:true }
    }
    var reservesSpace:Bool { enabled && visibility == .always && fitOnZoom }
    // Missing keys in a saved profile take the same values as a new install.
    private var surfaceChoice:Surface?
    private var indicatorChoice:Indicator?
    private var zoomChoice:Zoom?
    private var alignmentChoice:Alignment?
    private var middleChoice:Middle?
    private var gapPoints:Int?
    private var revealMilliseconds:Int?
    private var hideMilliseconds:Int?
    private var savedGroups:[AppDockGroup]?
    private var savedFolders:[AppDockFolder]?
    var savedOrder:[AppDockItem]?
    private var savedNumbers:DockNumberKeys?
    // Older builds reject the entire Dock profile on an unknown enum case.
    // Keep Command-only in a separate optional key so downgrades keep pins.
    private var commandNumbers:Bool?
    var numberKeys:DockNumberKeys {
        get { commandNumbers == true ? .command:(savedNumbers ?? .off) }
        set {
            commandNumbers = newValue == .command ? true:nil
            savedNumbers = newValue == .off || newValue == .command ? nil:newValue
        }
    }
    var folders:[AppDockFolder] {
        get { savedFolders ?? [] }
        set { savedFolders = newValue.isEmpty ? nil:newValue }
    }
    private var customClicks:[String:Click]?
    var clickApps:[String] { (customClicks ?? [:]).keys.sorted() }
    func override(for id:String) -> Click? { customClicks?[id] }
    func click(for id:String) -> Click { customClicks?[id] ?? click }
    mutating func setClick(_ action:Click?,for id:String) {
        guard Self.identifiers([id]).count == 1 else { return }
        var choices = customClicks ?? [:]
        choices[id] = action
        customClicks = choices.isEmpty ? nil:choices
    }
    var surface:Surface {
        get { surfaceChoice ?? .glass }
        set { surfaceChoice = newValue == .glass ? nil:newValue }
    }
    var indicator:Indicator {
        get { indicatorChoice ?? .dots }
        set { indicatorChoice = newValue == .dots ? nil:newValue }
    }
    var zoom:Zoom {
        get { zoomChoice ?? .wave }
        set { zoomChoice = newValue == .wave ? nil:newValue }
    }
    var alignment:Alignment {
        get { alignmentChoice ?? .middle }
        set { alignmentChoice = newValue == .middle ? nil:newValue }
    }
    var middleClick:Middle {
        get { middleChoice ?? .choose }
        set { middleChoice = newValue == .choose ? nil:newValue }
    }
    var gap:Int {
        get { min(32,max(0,gapPoints ?? 8)) }
        set { gapPoints = newValue == 8 ? nil:min(32,max(0,newValue)) }
    }
    var revealDelay:Int {
        get { min(800,max(0,revealMilliseconds ?? 110)) }
        set { revealMilliseconds = newValue == 110 ? nil:min(800,max(0,newValue)) }
    }
    var hideDelay:Int {
        get { min(1500,max(100,hideMilliseconds ?? 360)) }
        set { hideMilliseconds = newValue == 360 ? nil:min(1500,max(100,newValue)) }
    }
    var groups:[AppDockGroup] {
        get { savedGroups ?? [] }
        set { savedGroups = newValue.isEmpty ? nil:newValue }
    }
    var launcher:AppDockLauncher {
        get { gridButton ?? .automatic }
        set { gridButton = newValue == .automatic ? nil:newValue }
    }
    var scrollToCycle:Bool {
        get { scrollWindows == true }
        set { scrollWindows = newValue ? true:nil }
    }

    static func identifiers(_ values:[String]) -> [String] {
        var unique = Set<String>()
        return values.filter { id in
            !id.isEmpty && id.utf8.count <= 255 && id != Bundle.main.bundleIdentifier &&
                id != "com.apple.dock" && !id.contains("/") &&
                id.rangeOfCharacter(from:.controlCharacters) == nil && unique.insert(id).inserted
        }
    }

    mutating func normalize() {
        size = min(72,max(32,size))
        hidden = Self.identifiers(hidden)
        let omitted = Set(hidden)
        pinned = Self.identifiers(pinned).filter { !omitted.contains($0) }
        if let customClicks {
            let valid = Set(Self.identifiers(Array(customClicks.keys)))
            self.customClicks = valid.isEmpty ? nil:customClicks.filter { valid.contains($0.key) }
        }
        normalizeGroups()
        normalizeFavorites()
    }

    mutating func pin(_ id:String,at index:Int? = nil) {
        guard Self.identifiers([id]).count == 1 else { return }
        hidden.removeAll { $0 == id }
        if pinned.contains(id) && index == nil { return }
        pinned.removeAll { $0 == id }
        pinned.insert(id,at:min(pinned.count,max(0,index ?? pinned.count)))
        if index != nil,savedOrder != nil,group(for:id) == nil {
            let next = pinned.drop(while:{ $0 != id }).dropFirst().first { group(for:$0) == nil }
            place([.app(id)],before:next.map(AppDockItem.app))
        }
    }

    mutating func hide(_ id:String) {
        unpin(id)
        if !hidden.contains(id) { hidden.append(id) }
    }

    // Positions of ordinary running apps remain stable across focus changes.
    func items(running:[String],installed:Set<String>,counts:[String:Int],attention:Set<String> = []) -> [String] {
        let active = Set(running)
        var omitted = Set(hidden)
        if !showGroupedAppsSeparately { omitted.formUnion(groups.flatMap(\.apps)) }
        let favorites = individualPins.filter { active.contains($0) || installed.contains($0) }
        // An unavailable AX list is not proof that the app has zero windows.
        let live = running.filter { !windowsOnly || counts[$0] != 0 || attention.contains($0) }
        return Self.identifiers(favorites + live).filter { !omitted.contains($0) }
    }

    static func systemPins(_ tiles:[[String:Any]]) -> [String] {
        identifiers(["com.apple.finder"] + tiles.compactMap { tile in
            guard tile["tile-type"] as? String == "file-tile",
                  let data = tile["tile-data"] as? [String:Any] else { return nil }
            return data["bundle-identifier"] as? String
        })
    }

    static var systemPins:[String] {
        let tiles = UserDefaults(suiteName:"com.apple.dock")?.array(forKey:"persistent-apps") as? [[String:Any]]
        return systemPins(tiles ?? [])
    }
}

// The focus changes after every click. Freeze one complete round so an MRU
// reorder cannot trap the user alternating between the same two windows.
struct AppDockCycle {
    private var order = [WindowID]()
    private(set) var last:WindowID?
    private var time:TimeInterval = 0

    mutating func next(_ ids:[WindowID],current:WindowID?,now:TimeInterval,direction:Int = 1,presses:Int = 1) -> WindowID? {
        guard !ids.isEmpty else { self = AppDockCycle();return nil }
        let fresh = now-time > 3 || current == nil || current != last || Set(ids) != Set(order)
        if fresh { order = ids }
        time = now
        let position = current.flatMap { order.firstIndex(of:$0) }
        let delta = direction < 0 ? -1:1
        let start = position.map { ($0+order.count+delta)%order.count } ?? 0
        let extra = (max(1,presses)-1)%order.count
        let selected = order[(start+order.count+delta*extra)%order.count]
        last = selected
        return selected
    }
}

enum AppDockLauncher:String,Codable,CaseIterable {
    case automatic, system, folder

    var title:String {
        switch self {
        case .automatic: return tr("Авто","Automatic")
        case .system: return tr("Приложения macOS","macOS launcher")
        case .folder: return tr("Папка «Программы»","Applications folder")
        }
    }
}

// Resolve known installations at click time. A development build on a disk
// image or in Downloads must not win merely by registering with Launch Services.
struct AppDockLaunchers {
    static let apsioID = "local.projectresume.launcher"
    let apsio:URL?
    let system:URL?
    static let folder = URL(fileURLWithPath:"/Applications",isDirectory:true)

    static func installed() -> Self {
        let places = FileManager.default.urls(for:.applicationDirectory,in:.localDomainMask) +
            FileManager.default.urls(for:.applicationDirectory,in:.userDomainMask)
        let apsio = places.map { $0.appendingPathComponent("Apsio.app",isDirectory:true) }.first {
            Bundle(url:$0)?.bundleIdentifier == apsioID && FileManager.default.fileExists(atPath:$0.path)
        }
        let system = ["Apps","Launchpad"].map {
            URL(fileURLWithPath:"/System/Applications/\($0).app",isDirectory:true)
        }.first { Bundle(url:$0)?.bundleIdentifier?.hasPrefix("com.apple.") == true }
        return Self(apsio:apsio,system:system)
    }

    func targets(_ mode:AppDockLauncher) -> [URL] {
        var result = [URL]()
        if mode == .automatic,let apsio { result.append(apsio) }
        if mode != .folder,let system { result.append(system) }
        return result + [Self.folder]
    }
    func name(_ mode:AppDockLauncher) -> String {
        if mode == .automatic,apsio != nil { return "Apsio" }
        if mode != .folder,let system {
            return system.lastPathComponent == "Launchpad.app" ? "Launchpad":tr("Приложения macOS","macOS Apps")
        }
        return AppDockLauncher.folder.title
    }
}

enum AppDockGesture:Equatable {
    case click, choose, scroll(Int), finder, hide, number
    var scrolling:Bool { if case .scroll = self { return true };return false }
}

struct AppDockScroll {
    private var distance:CGFloat = 0
    private var lastStep:TimeInterval = -1
    private var lastEvent:TimeInterval = -1

    mutating func step(x:CGFloat,y:CGFloat,precise:Bool,phase:NSEvent.Phase,momentum:Bool,
                       now:TimeInterval) -> Int? {
        if phase.contains(.began) || now-lastEvent > 0.25 { distance = 0 }
        lastEvent = now
        guard !momentum,phase.intersection([.ended,.cancelled,.mayBegin]).isEmpty,
              y.isFinite,abs(y) > abs(x) else { distance = 0;return nil }
        if distance*y < 0 { distance = 0 }
        distance += y
        guard abs(distance) >= (precise ? 40:0.2) else { return nil }
        distance = 0
        guard now-lastStep >= 0.16 else { return nil }
        lastStep = now
        return y < 0 ? 1:-1
    }
}

enum AppDockItem:Hashable,Codable {
    case launcher, app(String), group(UUID), folder(UUID), more, downloads, trash
    var identifier:String? {
        guard case .app(let id) = self else { return nil }
        return id
    }
    var movable:Bool {
        switch self {
        case .app,.group,.folder: return true
        default: return false
        }
    }
}

// One geometry for drawing, hit testing, drag insertion and preview anchoring.
// Account for the OS menu bar and the real Dock via visibleFrame on each display.
struct AppDockLayout {
    let edge:Edge
    let area:CGRect
    let launcherName:String
    let scrollEnabled:Bool
    let style:AppDockStyle
    let frame:CGRect
    let cells:[(item:AppDockItem,rect:CGRect)]
    let favorites:Set<AppDockItem>
    let separators:[CGRect]
    let overflow:[AppDockItem]
    let iconSize:CGFloat
    var vertical:Bool { edge != .bottom }
    var numberedItems:[AppDockItem] {
        Array(cells.lazy.map(\.item).filter { item in
            switch item {
            case .app,.group: return true
            case .folder,.launcher,.downloads,.trash,.more: return false
            }
        }.prefix(9))
    }

    init(_ options:AppDockOptions,ids:[String],active:String?,area:CGRect,
         launcherName:String = tr("Приложения","Applications"),inlineAfter:[AppDockItem:String] = [:]) {
        edge = options.edge
        self.area = area
        self.launcherName = launcherName
        scrollEnabled = options.scrollToCycle
        style = AppDockStyle(options)
        let upright = edge != .bottom
        let extent = max(0,(upright ? area.height:area.width)-16)
        let breadth = max(0,(upright ? area.width:area.height)-16)
        let shortcuts = Set(options.favoriteOrder)
        favorites = shortcuts
        let tools = options.showFolders && extent >= 240
        let padding:CGFloat = 7
        let split:CGFloat = 11
        let reserved = 1 + (tools ? 2:0)
        let space = max(0,extent-2*padding-3*split)
        let capacity = max(0,Int(space/38)-reserved)
        let items = options.displayOrder(ids,inlineAfter:inlineAfter)
        var visible = items
        if items.count > capacity {
            visible = Array(items.prefix(max(0,capacity-1)))
            if let active,!visible.isEmpty {
                // If the app is represented by its group, surface that group
                // when space is tight. Never reinsert a suppressed app tile.
                let target:AppDockItem
                if !options.showGroupedAppsSeparately,let group = options.group(for:active) { target = .group(group.id) }
                else { target = .app(active) }
                if items.contains(target),!visible.contains(target) { visible[visible.count-1] = target }
            }
        }
        let shown = Set(visible)
        let extra = items.filter { !shown.contains($0) }
        overflow = extra
        let more = !extra.isEmpty && capacity > 0
        var rows:[AppDockItem] = [.launcher] + visible
        if more { rows.append(.more) }
        if tools { rows += [.downloads,.trash] }
        var breaks = Set<Int>()
        if rows.count > 1 { breaks.insert(1) }
        if tools { breaks.insert(rows.count-2) }
        if let n = visible.firstIndex(where:{ !shortcuts.contains($0) }),n > 0 { breaks.insert(1+n) }
        let gaps = 2*padding + split*CGFloat(breaks.count)
        let side = max(1,min(CGFloat(options.size+8),floor((extent-gaps)/CGFloat(rows.count)),breadth-2*padding))
        iconSize = max(1,side-8)
        let thickness = min(breadth,side+2*padding)
        let length = min(extent,side*CGFloat(rows.count)+gaps)
        let margin = min(CGFloat(options.gap),max(0,breadth+16-thickness))
        let spare = max(0,extent-length)
        let offset:CGFloat = options.alignment == .start ? 0:(options.alignment == .end ? spare:(spare/2).rounded())
        if upright {
            frame = CGRect(x:edge == .left ? area.minX+margin:area.maxX-thickness-margin,
                y:area.maxY-8-offset-length,width:thickness,height:length)
        } else {
            frame = CGRect(x:area.minX+8+offset,y:area.minY+margin,width:length,height:thickness)
        }
        func box(_ position:CGFloat,_ across:CGFloat,_ width:CGFloat,_ height:CGFloat) -> CGRect {
            if upright { return CGRect(x:across,y:length-position-width,width:height,height:width) }
            return CGRect(x:position,y:across,width:width,height:height)
        }
        var cursor = padding
        var result = [(AppDockItem,CGRect)]()
        var lines = [CGRect]()
        for (index,item) in rows.enumerated() {
            if breaks.contains(index) {
                lines.append(box(cursor+5,padding+side*0.20,1,side*0.60))
                cursor += split
            }
            result.append((item,box(cursor,padding,side,side)))
            cursor += side
        }
        cells = result
        separators = lines
    }

    func item(at point:CGPoint) -> AppDockItem? {
        guard frame.contains(point) else { return nil }
        let p = CGPoint(x:point.x-frame.minX,y:point.y-frame.minY)
        return cells.first { $0.rect.contains(p) }?.item
    }

    func rect(for item:AppDockItem) -> CGRect? {
        cells.first { $0.item == item }?.rect.offsetBy(dx:frame.minX,dy:frame.minY)
    }

    // Both the trigger and the panel must use the same usable display area.
    // A cached NSScreen can still report the inset of the previous Dock.
    var revealZone:CGRect {
        switch edge {
        case .left: return CGRect(x:area.minX,y:frame.minY,width:5,height:frame.height)
        case .right: return CGRect(x:area.maxX-5,y:frame.minY,width:5,height:frame.height)
        case .bottom: return CGRect(x:frame.minX,y:area.minY,width:frame.width,height:5)
        }
    }

    // A nonzero edge inset must never leave a dead strip on the way in.
    func keepsOpen(_ point:CGPoint) -> Bool {
        frame.union(revealZone).insetBy(dx:-10,dy:-10).contains(point)
    }

}
