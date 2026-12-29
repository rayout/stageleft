import AppKit

// The flat pin order survives grouping and changing the visibility of
// separate running icons. A group only changes how shortcuts are displayed.
struct AppDockGroup:Codable,Equatable,Identifiable {
    var id = UUID()
    var name = ""
    var apps:[String]

    static func clean(_ name:String) -> String {
        String(name.components(separatedBy:.controlCharacters).joined(separator:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
    }

    func title(names:[String:String]) -> String {
        if !name.isEmpty { return name }
        let first = apps.prefix(2).compactMap { names[$0] }
        return first.isEmpty ? tr("Группа","Group"):first.joined(separator:" + ")
    }

    // Keep the saved order as a stable fallback for apps not used yet.
    // The window shortcut always starts with the foreground app.
    func ordered(by recent:Recency<String>?,first:String? = nil) -> [String] {
        if let recent { return recent.sorted(apps,active:first) }
        guard let first,apps.contains(first) else { return apps }
        return [first]+apps.filter { $0 != first }
    }
}

extension AppDockOptions {
    var individualPins:[String] {
        favoriteOrder.compactMap(\.identifier)
    }

    func group(for id:String) -> AppDockGroup? {
        groups.first { $0.apps.contains(id) }
    }

    mutating func normalizeGroups() {
        let allowed = Set(pinned)
        var used = Set<String>(), seen = Set<UUID>()
        groups = groups.compactMap { original in
            var group = original
            group.apps = Self.identifiers(group.apps).filter { allowed.contains($0) && !used.contains($0) }
            guard group.apps.count >= 2,seen.insert(group.id).inserted else { return nil }
            used.formUnion(group.apps)
            group.name = AppDockGroup.clean(group.name)
            return group
        }
    }

    mutating func unpin(_ id:String) {
        detach(id)
        pinned.removeAll { $0 == id }
        saveOrder(favoriteOrder)
    }

    mutating func detach(_ id:String) {
        guard let i = groups.firstIndex(where:{ $0.apps.contains(id) }) else { return }
        let group = groups[i]
        let order = favoriteOrder
        groups[i].apps.removeAll { $0 == id }
        if groups[i].apps.count < 2 { groups.remove(at:i) }
        let replacement:[AppDockItem] = group.apps.count == 2 ? group.apps.map(AppDockItem.app):[.group(group.id),.app(id)]
        saveOrder(order.flatMap { $0 == .group(group.id) ? replacement:[$0] })
    }

    mutating func dissolve(_ key:UUID) {
        guard let group = groups.first(where:{ $0.id == key }) else { return }
        let order = favoriteOrder
        groups.removeAll { $0.id == key }
        saveOrder(order.flatMap { $0 == .group(key) ? group.apps.map(AppDockItem.app):[$0] })
    }

    mutating func makeGroup(_ ids:[String],name:String = "") {
        let clean = Self.identifiers(ids)
        guard clean.count > 1,clean.allSatisfy({ group(for:$0) == nil }) else { return }
        for id in clean { pin(id) }
        var order = favoriteOrder
        let group = AppDockGroup(name:AppDockGroup.clean(name),apps:clean)
        if let index = order.firstIndex(of:.app(clean[0])) { order[index] = .group(group.id) }
        groups.append(group)
        saveOrder(order)
    }

    mutating func add(_ id:String,to key:UUID) {
        guard !Self.identifiers([id]).isEmpty,groups.contains(where:{ $0.id == key }),
              group(for:id)?.id != key else { return }
        detach(id)
        pin(id)
        if let index = groups.firstIndex(where:{ $0.id == key }) { groups[index].apps.append(id) }
        saveOrder(favoriteOrder)
    }

    mutating func moveIndividual(_ id:String,to index:Int) {
        detach(id)
        let remaining = individualPins.filter { $0 != id }
        let next = remaining.dropFirst(max(0,index)).first
        pin(id)
        place([.app(id)],before:next.map(AppDockItem.app))
    }
}

// Only changes to these options need to invalidate a strip with the same cells.
struct AppDockStyle:Equatable {
    let surface:AppDockOptions.Surface
    let indicator:AppDockOptions.Indicator
    let zoom:AppDockOptions.Zoom
    let middle:AppDockOptions.Middle
    let reveal:TimeInterval
    let hide:TimeInterval
    let groups:[AppDockGroup]
    let folders:[AppDockFolder]

    init(_ options:AppDockOptions) {
        surface = options.surface
        indicator = options.indicator
        zoom = options.zoom
        middle = options.middleClick
        reveal = Double(options.revealDelay)/1000
        hide = Double(options.hideDelay)/1000
        groups = options.groups
        folders = options.folders
    }
}
