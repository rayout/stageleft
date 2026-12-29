import AppKit

struct AppDockFolder:Identifiable,Equatable,Codable {
    var id = UUID()
    let url:URL
    var name:String { url.lastPathComponent.isEmpty ? url.path:url.lastPathComponent }
    var valid:Bool { url.isFileURL && url.path.hasPrefix("/") && (url.host ?? "").isEmpty }
}

extension AppDockOptions {
    // Older versions saved two lists. A mixed order only needs storing
    // when it differs from the original groups-then-apps arrangement.
    private var defaultOrder:[AppDockItem] {
        let grouped = Set(groups.flatMap(\.apps))
        return groups.map { .group($0.id) } +
            pinned.filter { !grouped.contains($0) }.map(AppDockItem.app) + folders.map { .folder($0.id) }
    }
    private func resolvedOrder(_ order:[AppDockItem],valid:[AppDockItem]) -> [AppDockItem] {
        var unused = Set(valid)
        return (order+valid).filter { unused.remove($0) != nil }
    }
    var favoriteOrder:[AppDockItem] {
        let valid = defaultOrder
        return resolvedOrder(savedOrder ?? [],valid:valid)
    }
    mutating func saveOrder(_ order:[AppDockItem]) {
        let valid = defaultOrder
        let result = resolvedOrder(order,valid:valid)
        savedOrder = result == valid ? nil:result
    }
    mutating func normalizeFavorites() {
        var ids = Set<UUID>(),paths = Set<String>()
        folders = folders.filter {
            $0.valid && ids.insert($0.id).inserted && paths.insert($0.url.standardizedFileURL.path).inserted
        }
        saveOrder(savedOrder ?? [])
    }
    mutating func place(_ items:[AppDockItem],before next:AppDockItem?) {
        let moved = Set(items)
        var order = favoriteOrder.filter { !moved.contains($0) }
        order.insert(contentsOf:items,at:next.flatMap { order.firstIndex(of:$0) } ?? order.count)
        saveOrder(order)
    }
    mutating func pinFolder(_ url:URL) -> AppDockItem? {
        let shortcut = AppDockFolder(url:url.standardizedFileURL)
        guard shortcut.valid else { return nil }
        if let old = folders.first(where:{ $0.url.standardizedFileURL.path == shortcut.url.path }) {
            return .folder(old.id)
        }
        folders.append(shortcut)
        return .folder(shortcut.id)
    }
    mutating func removeFolder(_ key:UUID) {
        folders.removeAll { $0.id == key }
        saveOrder(favoriteOrder)
    }
    mutating func moveMember(_ id:String,of key:UUID,to index:Int,displayed:[String]? = nil) {
        guard let i = groups.firstIndex(where:{ $0.id == key }) else { return }
        var apps = displayed ?? groups[i].apps
        guard apps.count == groups[i].apps.count,Set(apps) == Set(groups[i].apps),
              let old = apps.firstIndex(of:id),apps.indices.contains(index),old != index else { return }
        apps.remove(at:old)
        apps.insert(id,at:index)
        groups[i].apps = apps
    }

    // A Finder shortcut dropped between two temporary icons stays there
    // for the lifetime of its neighbour. Never persist a running app's ID.
    func displayOrder(_ ids:[String],inlineAfter:[AppDockItem:String]) -> [AppDockItem] {
        let shown = Set(ids)
        let pins = favoriteOrder.filter { $0.identifier.map(shown.contains) ?? true }
        let fixed = Set(pins.compactMap(\.identifier))
        let temporary = ids.filter { !fixed.contains($0) }
        if inlineAfter.isEmpty { return pins + temporary.map(AppDockItem.app) }
        let live = Set(temporary)
        var inline = [String:[AppDockItem]]()
        var items = [AppDockItem]()
        for pin in pins {
            if let anchor = inlineAfter[pin],live.contains(anchor) { inline[anchor,default:[]].append(pin) }
            else { items.append(pin) }
        }
        for id in temporary {
            items.append(.app(id))
            if let extra = inline[id] { items += extra }
        }
        return items
    }
}

// Use stable centres for hit testing even while the neighbours make room.
// All coordinates except the input pointer are local to the strip.
struct AppDockSlot:Equatable {
    let inFavorites:Bool
    let before:AppDockItem?
    let nextRunning:String?
    let afterRunning:String?
    let index:Int
    let line:CGRect
}

extension AppDockLayout {
    func slot(at point:CGPoint,removing moving:AppDockItem? = nil) -> AppDockSlot? {
        guard frame.insetBy(dx:-10,dy:-10).contains(point) else { return nil }
        let p = vertical ? frame.maxY-point.y:point.x-frame.minX
        func start(_ box:CGRect) -> CGFloat { vertical ? frame.height-box.maxY:box.minX }
        let content = cells.filter { $0.item.movable }
        let firstTemporary = content.first { !favorites.contains($0.item) }
        let end = content.last.map { start($0.rect)+$0.rect.width } ?? 0
        let divider = firstTemporary.map { start($0.rect)-5.5 } ?? end+5.5
        let inPins = content.isEmpty || p < divider
        let others = content.filter { $0.item != moving }
        let index = others.prefix { start($0.rect)+$0.rect.width/2 <= p }.count
        let right = others.dropFirst(index)
        let left = others.prefix(index)
        let before = right.first { favorites.contains($0.item) }?.item
        let next = right.first { !favorites.contains($0.item) }?.item.identifier
        let after = left.last { !favorites.contains($0.item) }?.item.identifier
        let side = vertical ? frame.width:frame.height
        let cut:CGFloat
        if let box = right.first?.rect { cut = start(box) }
        else if let box = left.last?.rect { cut = start(box)+box.width }
        else { cut = cells[0].rect.width+18 }
        let line = vertical ? CGRect(x:11,y:frame.height-cut-1.5,width:side-22,height:3):
            CGRect(x:cut-1.5,y:11,width:3,height:side-22)
        return AppDockSlot(inFavorites:inPins,before:before,nextRunning:next,afterRunning:after,index:index,line:line)
    }
}
