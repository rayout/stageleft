import AppKit
import ScreenCaptureKit

// ScreenCaptureKit is the portable path and the fallback for a missing or
// unusable native frame. Each pass is shared by all cards of the open panel.
final class WindowSources {
    private enum Pass: CaseIterable { case recent, visible, cached, retryVisible, all }
    private var lookups = [Pass:Task<Void,Error>]()
    private var targets = [WindowID:SCWindow]()
    private var sources = [SCWindow]()
    // Keep only short-lived metadata for repeat hovers. A source must still
    // match both the current AX object and a fresh WindowServer description.
    private struct Binding {
        let window:PreviewWindow
        let source:SCWindow
        let created = ProcessInfo.processInfo.systemUptime
    }
    private var recent = [WindowID:Binding]()
    private var reused = Set<WindowID>()
    private var expiry:DispatchWorkItem?
    private static let lifetime:TimeInterval = 5

    func clear() {
        for task in lookups.values { task.cancel() }
        lookups.removeAll()
        targets.removeAll()
        reused.removeAll()
    }

    func reset() {
        clear()
        expiry?.cancel()
        expiry = nil
        recent.removeAll()
        sources.removeAll()
    }

    func forget(_ pid:pid_t) {
        recent = recent.filter { $0.key.pid != pid }
        sources.removeAll { $0.owningApplication?.processID == pid }
    }

    // A window can move while a still is in flight. Spend the next normal
    // retry on a new description instead of retrying an expired one.
    func invalidateReuse(_ id:WindowID,source:SCWindow) -> Bool {
        guard targets[id] === source,reused.remove(id) != nil else { return false }
        // A sibling may have needed a fresh list during this capture. Use
        // its verified description instead of paying for a third lookup.
        if let latest = recent[id],latest.source !== source,latest.window.id == source.windowID,
           latest.window.owner.processIdentifier == id.pid {
            targets[id] = latest.source
            return true
        }
        targets[id] = nil
        recent[id] = nil
        return true
    }

    func visibleSource(for id:WindowID) -> SCWindow? {
        guard let target = targets[id], target.isOnScreen else { return nil }
        return target
    }

    func sourceID(for id:WindowID) -> CGWindowID? {
        guard let source = targets[id], source.owningApplication?.processID == id.pid else { return nil }
        return source.windowID
    }

    // Enumeration is a snapshot. WindowServer can withdraw sharing before
    // capture finishes, even when ScreenCaptureKit still lists this ID.
    static func canRead(_ source:SCWindow) -> Bool {
        guard !Task.isCancelled,CGPreflightScreenCaptureAccess(),
              let pid = source.owningApplication?.processID,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow,source.windowID) as? [[String:Any]]
        else { return false }
        return PreviewWindow.cachedState(rows,id:source.windowID,pid:pid,minimized:false,original:nil) != .invalid
    }

    @MainActor func window(for id:WindowID,among candidates:[Candidate],includeAll:Bool = true) async throws -> SCWindow? {
        for pass in Pass.allCases {
            // Returning an existing descriptor reads no pixels. Each new lookup
            // checks access once for the batch. The capture checks it again
            // before and after reading every window.
            guard !Task.isCancelled else { return nil }
            if let target = targets[id] { return target }
            if pass == .recent && recent.isEmpty { continue }
            if pass == .all && !includeAll { return nil }
            if lookups[pass] == nil {
                let pids = Set(candidates.map { $0.id.pid })
                lookups[pass] = Task { @MainActor [weak self] in
                    if pass == .retryVisible { try await Task.sleep(nanoseconds:120_000_000) }
                    try Task.checkCancellation()
                    guard let self else { throw CancellationError() }
                    if pass == .recent {
                        let matches = await Self.revalidate(self.recent,among:candidates)
                        try Task.checkCancellation()
                        guard CGPreflightScreenCaptureAccess() else { throw CancellationError() }
                        for (id,source) in matches where self.recent[id]?.source === source {
                            self.targets[id] = source
                            self.reused.insert(id)
                        }
                        return
                    }
                    let windows:[SCWindow]
                    if pass == .cached { windows = await self.cached(for:pids) }
                    else { windows = try await Self.enumerate(pids,visible:pass != .all) }
                    try Task.checkCancellation()
                    guard CGPreflightScreenCaptureAccess() else { throw CancellationError() }
                    if pass == .all { self.remember(windows) }
                    self.resolve(candidates,in:windows)
                    if pass == .visible || pass == .retryVisible { self.keepVisible(candidates,from:windows) }
                }
            }
            do { try await lookups[pass]?.value }
            catch { if !Thumbnails.retryable(error) { throw error } }
        }
        return targets[id]
    }

    private func keepVisible(_ candidates:[Candidate],from windows:[SCWindow]) {
        let fresh = Dictionary(grouping:windows,by:\.windowID)
        var added = false
        for item in candidates {
            guard let target = item.handle,let number = targets[item.id]?.windowID,
                  let matching = fresh[number],matching.count == 1,let source = matching.first,
                  source.owningApplication?.processID == item.id.pid,source.isOnScreen,
                  !item.minimized,!item.isOtherSpace,!item.rawTitle.isEmpty,
                  let name = source.title,WindowMenu.titleKey(name) == WindowMenu.titleKey(item.rawTitle),
                  WindowImageRef.sameFrame(source.frame,item.bounds) else { continue }
            recent[item.id] = Binding(window:PreviewWindow(target:target,id:source.windowID),source:source)
            added = true
        }
        guard added else { return }
        let cutoff = ProcessInfo.processInfo.systemUptime - Self.lifetime
        recent = recent.filter { $0.value.created > cutoff }
        if recent.count > 32 {
            recent = Dictionary(uniqueKeysWithValues:recent.sorted { $0.value.created > $1.value.created }
                .prefix(32).map { ($0.key,$0.value) })
        }
        expiry?.cancel()
        let drop = DispatchWorkItem { [weak self] in self?.recent.removeAll() }
        expiry = drop
        DispatchQueue.main.asyncAfter(deadline:.now()+Self.lifetime,execute:drop)
    }

    // One inexpensive list of visible records for the entire picker. A miss
    // (including an ambiguous or renamed window) takes the normal fresh path.
    private static func revalidate(_ bindings:[WindowID:Binding],among candidates:[Candidate]) async -> [WindowID:SCWindow] {
        let now = ProcessInfo.processInfo.systemUptime
        var current = [CGWindowID:(WindowID,Binding)]()
        for item in candidates {
            guard !Task.isCancelled,item.selectable,!item.minimized,!item.isOtherSpace,
                  !item.app.isTerminated,!item.app.isHidden,
                  let binding = bindings[item.id],now-binding.created < lifetime,
                  binding.window.owner == item.app,
                  binding.window.matches(item),binding.source.owningApplication?.processID == item.id.pid,
                  let title = binding.source.title, WindowMenu.titleKey(title) == WindowMenu.titleKey(item.rawTitle),
                  WindowImageRef.sameFrame(item.bounds,binding.source.frame) else { continue }
            current[binding.window.id] = (item.id,binding)
        }
        guard !current.isEmpty,!Task.isCancelled,CGPreflightScreenCaptureAccess(),
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                    kCGNullWindowID) as? [[String:Any]] else { return [:] }
        var result = [WindowID:SCWindow]()
        for row in rows {
            guard let number = row[kCGWindowNumber as String] as? CGWindowID,
                  let (id,binding) = current[number],
                  row[kCGWindowName as String] as? String == binding.source.title,
                  let bounds = row[kCGWindowBounds as String] as? [String:Any],
                  let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary),
                  WindowImageRef.sameFrame(frame,binding.source.frame),
                  PreviewWindow.cachedState([row],id:number,pid:id.pid,minimized:false,original:nil) == .visible
            else { continue }
            result[id] = binding.source
        }
        return result
    }

    private func resolve(_ candidates:[Candidate],in windows:[SCWindow]) {
        var used = Set(targets.values.map(\.windowID))
        let reserved = Set(candidates.compactMap(\.captureID))
        let groups = Dictionary(grouping:candidates,by:\.id.pid)
        for entry in candidates where entry.selectable && !entry.app.isTerminated && targets[entry.id] == nil {
            guard entry.id.pid == entry.app.processIdentifier,let siblings = groups[entry.id.pid] else { continue }
            let rows = windows.filter { $0.owningApplication?.processID == entry.id.pid }
            if let exact = entry.captureID {
                if let w = rows.first(where:{ $0.windowID == exact }),used.insert(exact).inserted {
                    targets[entry.id] = w
                }
                continue
            }
            let refs = rows.map { WindowImageRef(id:$0.windowID,title:$0.title ?? "",bounds:$0.frame) }
            let key = WindowMenu.titleKey(entry.rawTitle)
            let named = siblings.filter { WindowMenu.titleKey($0.rawTitle) == key }
            // Refuse ambiguous frame matches, even when the OS exposes a single image.
            guard named.count == 1 || named.filter({ WindowImageRef.sameFrame($0.bounds,entry.bounds) }).count == 1 else { continue }
            guard let match = WindowImageRef.match(title:entry.rawTitle,bounds:entry.bounds,unique:named.count == 1,rows:refs),
                  !reserved.contains(match.id),!used.contains(match.id),
                  let window = rows.first(where:{ $0.windowID == match.id }) else { continue }
            if entry.rawTitle.isEmpty || match.title.isEmpty {
                // A missing name is never enough to bind a hidden window.
                // Check the reverse mapping too, including nonselected cards.
                guard entry.window != nil,!entry.minimized,!entry.isOtherSpace,!entry.app.isHidden,
                      window.isOnScreen,!siblings.contains(where:{ other in
                          other.id != entry.id && (WindowImageRef.sameFrame(other.bounds,match.bounds) ||
                              (!match.title.isEmpty && WindowMenu.titleKey(other.rawTitle) == WindowMenu.titleKey(match.title)))
                      }) else { continue }
            }
            used.insert(match.id)
            targets[entry.id] = window
        }
    }

    // Run the large enumeration and filtering outside the UI actor.
    private static func enumerate(_ pids:Set<pid_t>,visible:Bool) async throws -> [SCWindow] {
        try Task.checkCancellation()
        guard CGPreflightScreenCaptureAccess() else { return [] }
        let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:visible)
        try Task.checkCancellation()
        return content.windows.filter { w in
            guard w.windowLayer == 0, w.frame.width > 4, w.frame.height > 4,
                  let owner = w.owningApplication else { return false }
            return pids.contains(owner.processID)
        }
    }

    // Only fallback requests for hidden windows need this metadata. No warming,
    // pixel cache or background captures. Drop it on permission/config changes.
    private func remember(_ windows:[SCWindow]) {
        let hidden = windows.filter { !$0.isOnScreen && $0.title?.isEmpty == false }
        let ids = Set(hidden.map(\.windowID))
        sources = Array((hidden + sources.filter { !ids.contains($0.windowID) }).prefix(128))
    }

    @MainActor func cached(for pids:Set<pid_t>) async -> [SCWindow] {
        guard !Task.isCancelled,CGPreflightScreenCaptureAccess() else { return [] }
        let candidates = sources.filter { pids.contains($0.owningApplication?.processID ?? -1) }
        guard !candidates.isEmpty else { return [] }
        return await Self.validate(candidates)
    }

    // An AX/SC name alone cannot identify a closed or reused window. Verify
    // its live server record, owner and geometry before each new screenshot.
    private static func validate(_ windows:[SCWindow]) async -> [SCWindow] {
        windows.filter { w in
            guard !Task.isCancelled, let owner = w.owningApplication,
                  let records = CGWindowListCopyWindowInfo(.optionIncludingWindow,w.windowID) as? [[String:Any]],
                  let r = records.first, r[kCGWindowNumber as String] as? CGWindowID == w.windowID,
                  r[kCGWindowOwnerPID as String] as? pid_t == owner.processID,
                  r[kCGWindowLayer as String] as? Int == 0,
                  r[kCGWindowIsOnscreen as String] as? Bool != true,
                  r[kCGWindowName as String] as? String == w.title,
                  let bounds = r[kCGWindowBounds as String] as? [String:Any],
                  let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
            return rect == w.frame
        }
    }
}
