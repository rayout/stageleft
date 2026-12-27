import AppKit

// Preserve the flat pin order. A group changes only how shortcuts are
// displayed. Running apps still have their own tile for previews and drags.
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
}

extension AppDockOptions {
    var individualPins:[String] {
        let grouped = Set(groups.flatMap(\.apps))
        return pinned.filter { !grouped.contains($0) }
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
        pinned.removeAll { $0 == id }
        normalizeGroups()
    }

    mutating func detach(_ id:String) {
        guard let i = groups.firstIndex(where:{ $0.apps.contains(id) }) else { return }
        groups[i].apps.removeAll { $0 == id }
        if groups[i].apps.count < 2 { groups.remove(at:i) }
    }

    mutating func dissolve(_ key:UUID) { groups.removeAll { $0.id == key } }

    mutating func makeGroup(_ ids:[String],name:String = "") {
        let clean = Self.identifiers(ids)
        guard clean.count > 1,clean.allSatisfy({ group(for:$0) == nil }) else { return }
        for id in clean { pin(id) }
        groups.append(AppDockGroup(name:AppDockGroup.clean(name),apps:clean))
    }

    mutating func add(_ id:String,to key:UUID) {
        guard !Self.identifiers([id]).isEmpty,groups.contains(where:{ $0.id == key }),
              group(for:id)?.id != key else { return }
        detach(id)
        pin(id)
        if let index = groups.firstIndex(where:{ $0.id == key }) { groups[index].apps.append(id) }
    }

    mutating func moveIndividual(_ id:String,to index:Int) {
        detach(id)
        let remaining = individualPins.filter { $0 != id }
        let next = remaining.dropFirst(max(0,index)).first
        pinned.removeAll { $0 == id }
        pin(id,at:next.flatMap { pinned.firstIndex(of:$0) } ?? pinned.count)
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

    init(_ options:AppDockOptions) {
        surface = options.surface
        indicator = options.indicator
        zoom = options.zoom
        middle = options.middleClick
        reveal = Double(options.revealDelay)/1000
        hide = Double(options.hideDelay)/1000
        groups = options.groups
    }
}
