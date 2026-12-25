import AppKit
import ScreenCaptureKit

// ScreenCaptureKit is the portable path and the fallback for a missing or
// unusable native frame. Each pass is shared by all cards of the open panel.
final class WindowSources {
    private enum Pass: CaseIterable { case visible, cached, retryVisible, all }
    private var lookups = [Pass:Task<Void,Error>]()
    private var targets = [WindowID:SCWindow]()
    private var sources = [SCWindow]()

    func clear() {
        for task in lookups.values { task.cancel() }
        lookups.removeAll()
        targets.removeAll()
    }

    func reset() {
        clear()
        sources.removeAll()
    }

    func forget(_ pid:pid_t) {
        sources.removeAll { $0.owningApplication?.processID == pid }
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
            guard !Task.isCancelled,CGPreflightScreenCaptureAccess() else { return nil }
            if let target = targets[id] { return target }
            if pass == .all && !includeAll { return nil }
            if lookups[pass] == nil {
                let pids = Set(candidates.map { $0.id.pid })
                lookups[pass] = Task { @MainActor [weak self] in
                    if pass == .retryVisible { try await Task.sleep(nanoseconds:120_000_000) }
                    try Task.checkCancellation()
                    guard let self, CGPreflightScreenCaptureAccess() else { throw CancellationError() }
                    let windows:[SCWindow]
                    if pass == .cached { windows = await self.cached(for:pids) }
                    else { windows = try await Self.enumerate(pids,visible:pass != .all) }
                    try Task.checkCancellation()
                    guard CGPreflightScreenCaptureAccess() else { throw CancellationError() }
                    if pass == .all { self.remember(windows) }
                    self.resolve(candidates,in:windows)
                }
            }
            do { try await lookups[pass]?.value }
            catch { if !Thumbnails.retryable(error) { throw error } }
        }
        return targets[id]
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
