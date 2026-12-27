import AppKit

// Keep only live AX identities. Titles, file names and positions do not
// identify a document, and pinning never persists across launches.
struct WindowPins {
    private var targets = [WindowID:WindowTarget]()
    private var order = [WindowID]()

    mutating func remove(_ id:WindowID) {
        targets[id] = nil
        order.removeAll { $0 == id }
    }

    mutating func forget(_ pid:pid_t) {
        for id in order where id.pid == pid { remove(id) }
    }

    mutating func restrict(to settings:Options) {
        for (id,target) in targets {
            guard let bundle = target.owner.bundleIdentifier, !target.owner.isTerminated,
                  settings.allows(.keyboard,bundle) || settings.allows(.dock,bundle),
                  Access.allowed(bundle) else { remove(id);continue }
        }
    }

    mutating func toggle(_ id:WindowID,target:WindowTarget) {
        if targets[id] != nil { remove(id);return }
        targets[id] = target
        order.append(id)
    }

    mutating func matching(_ rows:[Candidate]) -> [WindowID] {
        guard !order.isEmpty else { return [] }
        let pids = Set(rows.map(\.id.pid))
        var matches = [WindowID]()
        for id in order where pids.contains(id.pid) {
            guard let original = targets[id],let row = rows.first(where:{ $0.id == id }),
                  row.app == original.owner,original.element.matches(row.window) else { remove(id);continue }
            if row.selectable { matches.append(id) }
        }
        return matches
    }
}
