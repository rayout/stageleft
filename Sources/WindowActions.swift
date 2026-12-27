import AppKit
import ApplicationServices

enum WindowAction { case minimize, zoom, pin }

// Bound to one AX window. Collect after presentation, on the catalog queue.
struct WindowActions {
    private var original: WindowTarget?
    private var sourceID: CGWindowID?
    private var minimizeButton: AXUIElement?
    private var zoom: (button:AXUIElement, action:String)?
    private(set) var minimized = false
    private(set) var restoreBySelection = false
    private(set) var canMinimize = false
    var canZoom: Bool { zoom != nil }
    var canPin: Bool { original != nil }

    init() {}

    init(target:WindowTarget,sourceID:CGWindowID? = nil) {
        guard let bundle = target.owner.bundleIdentifier, Access.allowed(bundle),
              Self.owned(target.element,by:target.owner), target.isValid else { return }
        original = target
        self.sourceID = sourceID
        let window = target.element
        guard window.read("AXFullScreen",as:Bool.self) != true else { return }

        func button(_ key:String) -> AXUIElement? {
            guard let control = window.child(key), Self.owned(control,by:target.owner),
                  control.role == kAXButtonRole, control.read(kAXEnabledAttribute,as:Bool.self) == true,
                  window.matches(control.child(kAXWindowAttribute)) else { return nil }
            return control
        }

        if let state:Bool = window.read(kAXMinimizedAttribute) {
            minimized = state
            // In Stage Manager an exact miniature can replace the full
            // window while AXMinimized remains false. An ordinary covered
            // window or an off-screen frame alone is not evidence of this.
            if !state, let id = sourceID, !target.owner.isHidden,
               let original = window.rect?.size, let rows = Self.metadata(id),
               Self.projected(rows,id:id,pid:target.owner.processIdentifier,original:original),
               !target.hasFocus {
                restoreBySelection = true
                canMinimize = true
                minimized = true
                return
            }
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(window,kAXMinimizedAttribute as CFString,&settable) == .success,
               settable.boolValue {
                if state {
                    canMinimize = true
                } else if let control = button(kAXMinimizeButtonAttribute), control.subrole == kAXMinimizeButtonSubrole {
                    minimizeButton = control
                    canMinimize = true
                }
            }
        }
        guard !minimized, let control = button(kAXZoomButtonAttribute) else { return }
        var names:CFArray?
        guard AXUIElementCopyActionNames(control,&names) == .success, let actions = names as? [String],
              let action = Self.zoomAction(subrole:control.subrole,actions:actions) else { return }
        zoom = (control,action)
    }

    static func metadata(_ id:CGWindowID) -> [[String:Any]]? {
        guard id != kCGNullWindowID else { return nil }
        return CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]]
    }

    static func projected(_ rows:[[String:Any]],id:CGWindowID,pid:pid_t,original:CGSize) -> Bool {
        guard rows.count == 1, original.width > 4, original.height > 4,
              PreviewWindow.cachedState(rows,id:id,pid:pid,minimized:false,original:original) == .hidden,
              let bounds = rows[0][kCGWindowBounds as String] as? [String:Any],
              let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
        return WindowPerspective.projected(frame.size,original:original)
    }

    private static func owned(_ element:AXUIElement,by app:NSRunningApplication) -> Bool {
        var pid:pid_t = 0
        return AXUIElementGetPid(element,&pid) == .success && pid == app.processIdentifier
    }

    // On fullscreen-capable windows AXZoomButton can point to the green
    // fullscreen control. AXPress there changes Spaces. Only zoom explicitly.
    static func zoomAction(subrole:String,actions:[String]) -> String? {
        guard subrole == kAXZoomButtonSubrole || subrole == kAXFullScreenButtonSubrole else { return nil }
        if actions.contains("AXZoomWindow") { return "AXZoomWindow" }
        return subrole == kAXZoomButtonSubrole && actions.contains(kAXPressAction) ? kAXPressAction:nil
    }

    enum Request:Equatable {
        case invalidTarget, unavailable, stateChanged, controlChanged, resized, dispatched(AXError)

        var accepted:Bool {
            // AX can time out during an animation after accepting the request.
            // A second press would reverse the zoom or affect a new state.
            self == .resized || self == .dispatched(.success) || self == .dispatched(.cannotComplete)
        }
    }

    func perform(_ action:WindowAction,on target:WindowTarget) -> Bool {
        request(action,on:target).accepted
    }

    func request(_ action:WindowAction,on target:WindowTarget) -> Request {
        guard action != .pin, let original, original.owner == target.owner,
              original.element.matches(target.element) else { return .invalidTarget }
        let current = Self(target:target,sourceID:sourceID)
        guard current.canPin else { return .invalidTarget }
        switch action {
        case .minimize:
            guard minimized == current.minimized, restoreBySelection == current.restoreBySelection else { return .stateChanged }
            guard !restoreBySelection else { return .unavailable }
            guard canMinimize, current.canMinimize else { return .unavailable }
            guard minimized || minimizeButton?.matches(current.minimizeButton) == true else { return .controlChanged }
            return .dispatched(target.element.set(kAXMinimizedAttribute,!minimized))
        case .zoom:
            guard let zoom, let active = current.zoom else { return .unavailable }
            guard zoom.button.matches(active.button), zoom.action == active.action else { return .controlChanged }
            let before = active.action == "AXZoomWindow" ? target.element.rect?.size:nil
            let result = active.button.perform(active.action)
            // Some AppKit green buttons return attributeUnsupported after
            // zooming. Observe this exact window, never press it a second time.
            if result == .attributeUnsupported, let before {
                let until = ProcessInfo.processInfo.systemUptime + 0.30
                repeat {
                    guard target.isValid, let size = target.element.rect?.size else { break }
                    if abs(size.width-before.width) > 1 || abs(size.height-before.height) > 1 {
                        if target.element.read("AXFullScreen",as:Bool.self) == false { return .resized }
                        break
                    }
                    Thread.sleep(forTimeInterval:0.03)
                } while ProcessInfo.processInfo.systemUptime < until
            }
            return .dispatched(result)
        case .pin:
            return .unavailable
        }
    }
}
