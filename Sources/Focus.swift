import AppKit
import ApplicationServices

struct WindowTarget {
    let owner: NSRunningApplication
    let element: AXUIElement

    var isValid: Bool {
        !owner.isTerminated && element.role == kAXWindowRole
    }

    var hasFocus: Bool {
        guard owner.isActive, !owner.isHidden, !owner.isTerminated,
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
    func requestFocus(ifCurrent current:()->Bool = { true }) -> Bool {
        guard isValid, current() else { return false }
        if owner.isHidden { owner.unhide() }
        if element.minimized && (!current() || element.set(kAXMinimizedAttribute, false) != .success) { return false }
        if !owner.isActive && current() { owner.activate(options: []) }
        guard current() else { return false }
        let raised = element.perform(kAXRaiseAction)
        return raised == .success || raised == .cannotComplete || hasFocus
    }

    // A Space change can reorder the window after an initially successful
    // menu action. Only a live, enumerated AX window is safe to raise again.
    func restoreFocus(ifCurrent current:()->Bool) {
        guard isValid, !owner.isHidden, !element.minimized,
              let bundle = owner.bundleIdentifier, Access.allowed(bundle) else { return }
        let ax = Access.element(owner.processIdentifier)
        guard ax.windows.contains(where:{ element.matches($0) }), !hasFocus else { return }
        if let top = ax.focused, top.role == kAXSheetRole || top.read(kAXModalAttribute,as:Bool.self) == true {
            return
        }
        guard current() else { return }
        element.set(kAXMainAttribute,true)
        if !owner.isActive && current() { owner.activate(options:[]) }
        if current() { element.perform(kAXRaiseAction) }
    }
}
