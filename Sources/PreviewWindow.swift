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

    // The largest stack tile needs 868 physical pixels at 2x. Keep just
    // one reduced bitmap per window, never its full Retina surface.
    static let savedPixels = 1024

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
