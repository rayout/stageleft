import AppKit
import ApplicationServices

struct WindowTarget {
    let owner: NSRunningApplication
    let element: AXUIElement

    var isValid: Bool {
        !owner.isTerminated && element.role == kAXWindowRole
    }

    var hasFocus: Bool {
        guard owner.isActive, !owner.isTerminated,
              let focused = Access.element(owner.processIdentifier).focused else { return false }
        if element.matches(focused) { return !element.minimized }
        return focused.role == kAXSheetRole && element.matches(focused.child(kAXParentAttribute))
    }

    var closeButton: AXUIElement? {
        guard let button = element.child(kAXCloseButtonAttribute),button.role == kAXButtonRole,
              button.subrole == kAXCloseButtonSubrole,button.read(kAXEnabledAttribute,as:Bool.self) == true,
              element.matches(button.child(kAXWindowAttribute)) else { return nil }
        return button
    }

    // The title, focus and order may all change while the pointer is over the
    // panel. Only the original window's original close button is actionable.
    func requestClose(_ expected:AXUIElement) -> Bool {
        var pid:pid_t = 0
        guard let bundle = owner.bundleIdentifier, Access.allowed(bundle), isValid,
              let button = closeButton, button.matches(expected),
              AXUIElementGetPid(button,&pid) == .success, pid == owner.processIdentifier else { return false }
        // A save sheet can outlive an AX timeout. Never send a second press.
        let result = button.perform(kAXPressAction)
        return result == .success || result == .cannotComplete
    }

    @discardableResult
    func requestFocus() -> Bool {
        guard isValid else { return false }
        if owner.isHidden { owner.unhide() }
        if element.minimized && element.set(kAXMinimizedAttribute, false) != .success { return false }
        if !owner.isActive { owner.activate(options: []) }
        let raised = element.perform(kAXRaiseAction)
        return raised == .success || hasFocus
    }
}
