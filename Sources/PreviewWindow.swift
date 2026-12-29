import AppKit

// The AX handle identifies the card across focus and geometry changes.
// Keep only its owner and the validated WindowServer number, never a title.
struct PreviewWindow {
    let target:WindowTarget
    let id:CGWindowID
    var owner:NSRunningApplication { target.owner }

    func matches(_ other:WindowTarget) -> Bool {
        owner == other.owner && target.element.matches(other.element)
    }

    func matches(_ candidate:Candidate) -> Bool {
        // A Space can hide a retained, live AX handle. A bare menu item
        // never qualifies, even when its title is unique.
        guard let handle = candidate.handle,
              candidate.captureID.map({ $0 == id }) ?? true else { return false }
        return matches(handle)
    }

    enum Availability { case invalid, hidden, visible }

    // Quartz expects raw, pointer-sized window numbers in this CFArray, not
    // NSNumber objects. Never request all desktop windows for cache upkeep.
    static func auditIDs(_ ids:[CGWindowID]) -> CFArray? {
        guard !ids.isEmpty,let request = CFArrayCreateMutable(nil,ids.count,nil) else { return nil }
        for id in ids {
            guard let raw = UnsafeRawPointer(bitPattern:UInt(id)) else { return nil }
            CFArrayAppendValue(request,raw)
        }
        return request
    }

    // A closed window may be omitted and the remaining results reordered.
    // A missing surface only qualifies while the same AX element is minimized.
    static func retainable(_ batch:[[String:Any]],id:CGWindowID,pid:pid_t,minimized:@autoclosure ()->Bool) -> Bool {
        let rows = batch.filter { $0[kCGWindowNumber as String] as? CGWindowID == id }
        guard rows.count <= 1 else { return false }
        return cachedState(rows,id:id,pid:pid,minimized:rows.isEmpty && minimized(),original:nil) != .invalid
    }

    // Metadata only, for the current tick's owners already checked by the
    // cache. This is never sufficient authorization to display or read pixels.
    static func invalidated(_ windows:[Self],matchesID:(Self)->Bool = { _ in true }) -> [Self] {
        guard !Task.isCancelled,let request = auditIDs(windows.map(\.id)),
              let rows = CGWindowListCreateDescriptionFromArray(request) as? [[String:Any]]
        else { return windows }
        return windows.filter { window in
            var pid:pid_t = 0
            let element = window.target.element
            guard !Task.isCancelled,!window.owner.isTerminated,
                  AXUIElementGetPid(element,&pid) == .success,pid == window.owner.processIdentifier,
                  matchesID(window),element.role == kAXWindowRole else { return true }
            return !retainable(rows,id:window.id,pid:pid,minimized:element.minimized)
        }
    }

    // A hidden window cannot supply a second still on hover. The one
    // retained bitmap must cover the same 2x target as a visible window.
    static let savedPixels = PeekLayout.maximumPixels

    // During a stage animation a window may have left the strip but still
    // be far smaller than its AX bounds. Wait for a full-size surface.
    static func fullSize(_ surface:CGSize,original:CGSize) -> Bool {
        original.width > 4 && original.height > 4 &&
            surface.width >= original.width*0.95 && surface.height >= original.height*0.95
    }

    // A transient strip image cannot be kept as a full-window snapshot.
    static func usable(_ image:CGImage,original:CGSize) -> Bool {
        let expected = min(CGFloat(savedPixels),max(original.width,original.height))
        return CGFloat(max(image.width,image.height)) >= expected*0.95
    }

    static func canReplace(_ image:CGImage,original:CGSize,previous:Int) -> Bool {
        guard original.width > 4,original.height > 4,
              usable(image,original:original),max(image.width,image.height)*100 >= previous*95,
              abs(CGFloat(image.width)*original.height/(CGFloat(image.height)*original.width)-1) < 0.035
        else { return false }
        return Thumbnails.hasContent(image,minimumSamples:48)
    }

    // The full-size, non-activating launch path already verifies this AX
    // handle and WindowServer ID before and after the single frame request.
    // Use a fresh provider so its source list belongs to this transition.
    func departingSnapshot(previous:Int) async -> CGImage? {
        let capture = PreviewCapture()
        guard await canRefresh(using:capture),let original = target.element.rect?.size,
              let image = await capture.launchSnapshot(self),
              await canRefresh(using:capture),Self.canReplace(image,original:original,previous:previous)
        else { return nil }
        return image
    }

    private func canRefresh(using capture:PreviewCapture) async -> Bool {
        guard !Task.isCancelled,!owner.isHidden,
              (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true,
              await capture.availability(self) == .visible,!target.element.minimized else { return false }
        if !owner.isActive { return true }
        guard let focused = Access.element(owner.processIdentifier).focused,
              focused.role == kAXWindowRole else { return false }
        return !target.element.matches(focused)
    }

    // A minimized AX window can temporarily lack a drawable surface. Only
    // retain its already captured image with the same live AX handle and ID.
    // Never use this path to read pixels or to ignore an explicit denial.
    static func cachedState(_ rows:[[String:Any]],id:CGWindowID,pid:pid_t,minimized:Bool,
                            original:CGSize?) -> Availability {
        guard let row = rows.first else { return minimized ? .hidden:.invalid }
        guard row[kCGWindowNumber as String] as? CGWindowID == id,
              row[kCGWindowOwnerPID as String] as? pid_t == pid,
              let share = row[kCGWindowSharingState as String] as? Int, share == 1 || share == 2
        else { return .invalid }
        guard row[kCGWindowLayer as String] as? Int == 0,
              let bounds = row[kCGWindowBounds as String] as? [String:Any],
              let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return .invalid }
        if row[kCGWindowIsOnscreen as String] as? Bool != true ||
            WindowPerspective.projected(rect.size,original:original) { return .hidden }
        return .visible
    }
}
