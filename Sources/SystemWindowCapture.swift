import AppKit
import ScreenCaptureKit

// ScreenCaptureKit does not hand out AX handles. Bind them only while a
// full-size window is visible. A hidden window cannot create a new binding.
actor PreviewCapture {
    static let shared = PreviewCapture()
    static let supported = true
    private var initialSources:[SCWindow]?

    private static func permitted(_ app:NSRunningApplication) -> Bool {
        guard !Task.isCancelled,app.activationPolicy == .regular,!app.isTerminated,
              app.processIdentifier != getpid(),let bundle = app.bundleIdentifier,
              CGPreflightScreenCaptureAccess(),Access.allowed(bundle) else { return false }
        return (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool != true
    }

    // Both sides must agree on geometry, owner and window layer. Never
    // choose arbitrarily between two windows at the same position.
    static func match(_ bounds:CGRect,title:String,rows:[WindowImageRef]) -> CGWindowID? {
        WindowImageRef.match(title:title,bounds:bounds,unique:false,rows:rows)?.id
    }

    private static func surfaces(_ owner:pid_t) -> [WindowImageRef] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
                as? [[String:Any]] else { return [] }
        return rows.compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == owner,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let sharing = row[kCGWindowSharingState as String] as? Int,sharing == 1 || sharing == 2,
                  let data = row[kCGWindowBounds as String] as? [String:Any],
                  let frame = CGRect(dictionaryRepresentation:data as CFDictionary) else { return nil }
            return WindowImageRef(id:id,title:row[kCGWindowName as String] as? String ?? "",bounds:frame)
        }
    }

    private func identify(_ element:AXUIElement,owner:NSRunningApplication,rows:[WindowImageRef]) -> PreviewWindow? {
        var pid:pid_t = 0
        guard !Task.isCancelled, element.role == kAXWindowRole,element.subrole == kAXStandardWindowSubrole,
              !element.minimized,AXUIElementGetPid(element,&pid) == .success,pid == owner.processIdentifier,
              let bounds = element.rect else { return nil }
        let title = element.name
        var number = Self.match(bounds,title:title,rows:rows)
        if number == nil,!title.isEmpty,rows.contains(where:{ WindowMenu.titleKey($0.title).hasSuffix(": "+WindowMenu.titleKey(title)) }) {
            let menu = WindowMenu.items(of:Access.element(pid)).map(\.name)
            let numbered = WindowMenu.numberedTitles(menu:menu,windows:[title])[0]
            if numbered != title { number = Self.match(bounds,title:numbered,rows:rows) }
        }
        guard let id = number,let row = rows.first(where:{ $0.id == id }) else { return nil }
        if title.isEmpty || row.title.isEmpty {
            guard let siblings = Access.element(pid).read(kAXWindowsAttribute,as:[AXUIElement].self),
                  siblings.contains(where:element.matches),
                  !siblings.contains(where:{ other in
                      !element.matches(other) && (WindowImageRef.sameFrame(bounds,other.rect) ||
                          (!row.title.isEmpty && WindowMenu.titleKey(other.name) == WindowMenu.titleKey(row.title)))
                  }) else { return nil }
        }
        return PreviewWindow(target:WindowTarget(owner:owner,element:element),id:id)
    }

    func focusedWindow(_ app:NSRunningApplication) -> PreviewWindow? {
        guard Self.permitted(app),app.isActive,!app.isHidden,
              let element = Access.element(app.processIdentifier).focused else { return nil }
        return identify(element,owner:app,rows:Self.surfaces(app.processIdentifier))
    }

    func launchWindows(_ app:NSRunningApplication) -> [PreviewWindow] {
        guard Self.permitted(app),!app.isHidden else { return [] }
        let ax = Access.element(app.processIdentifier)
        var elements = ax.windows
        if let focus = ax.focused,!elements.contains(where:{ focus.matches($0) }) { elements.append(focus) }
        let rows = Self.surfaces(app.processIdentifier)
        let windows = elements.compactMap { identify($0,owner:app,rows:rows) }
        let counts = Dictionary(grouping:windows,by:\.id)
        return windows.filter { counts[$0.id]?.count == 1 }
    }

    func invalidated(_ windows:[PreviewWindow]) -> [PreviewWindow] {
        PreviewWindow.invalidated(windows)
    }

    func availability(_ window:PreviewWindow,original:CGSize? = nil) -> PreviewWindow.Availability {
        let element = window.target.element
        var pid:pid_t = 0
        guard Self.permitted(window.owner),AXUIElementGetPid(element,&pid) == .success,
              pid == window.owner.processIdentifier,element.role == kAXWindowRole,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow,window.id) as? [[String:Any]]
        else { return .invalid }
        return PreviewWindow.cachedState(rows,id:window.id,pid:pid,minimized:rows.isEmpty && element.minimized,
                                         original:original ?? element.rect?.size)
    }

    private func ready(_ window:PreviewWindow,focus:Bool) -> Bool {
        let app = window.owner
        guard Self.permitted(app),!app.isHidden,let rect = window.target.element.rect,
              availability(window,original:rect.size) == .visible else { return false }
        if focus {
            guard app.isActive,let active = Access.element(app.processIdentifier).focused,
                  window.target.element.matches(active) else { return false }
        }
        return identify(window.target.element,owner:app,rows:Self.surfaces(app.processIdentifier))?.id == window.id
    }

    func readyForFocus(_ window:PreviewWindow) -> Bool { ready(window,focus:true) }

    func launchSnapshot(_ window:PreviewWindow) async -> CGImage? {
        await snapshot(window,focus:false)
    }

    func focusedSnapshot(_ window:PreviewWindow) async -> CGImage? {
        await snapshot(window,focus:true)
    }

    private func snapshot(_ window:PreviewWindow,focus:Bool) async -> CGImage? {
        guard ready(window,focus:focus) else { return nil }
        let sources:[SCWindow]
        if !focus,let initialSources { sources = initialSources }
        else {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            else { return nil }
            sources = content.windows
            // Only the single launch pass shares metadata. This instance
            // and its list are discarded as soon as the pass completes.
            if !focus { initialSources = sources }
        }
        guard !Task.isCancelled,let source = sources.first(where:{ $0.windowID == window.id }),
              source.owningApplication?.processID == window.owner.processIdentifier,source.windowLayer == 0,
              source.isOnScreen,let size = window.target.element.rect?.size,
              PreviewWindow.fullSize(source.frame.size,original:size),ready(window,focus:focus),
              let image = try? await Thumbnails.snapshot(source,PreviewWindow.savedPixels,size),
              ready(window,focus:focus),PreviewWindow.usable(image,original:size),
              Thumbnails.hasContent(image,minimumSamples:32) else { return nil }
        return image
    }
}
