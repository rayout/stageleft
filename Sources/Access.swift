import AppKit
import ApplicationServices

enum Access {
    // Both constants are weak imports. With whole-module optimization a
    // loop can load them before an inlined availability check, dereferencing
    // a null symbol on older macOS releases. Keep the loads out of callers.
    @available(macOS 27.3, *)
    enum PerApp {
        @inline(never) static func targetKey() -> String {
            kAXTrustedCheckOptionTargetBundleIdentifier as String
        }

        @inline(never) static func allApplications() -> String {
            kAXTrustedCheckTargetAllApplications as String
        }
    }

    enum Readiness: Equatable {
        case allowed, missing, refused, unavailable

        static func check(trusted:Bool, read:()->AXError) -> Self {
            guard trusted else { return .missing }
            switch read() {
            case .success: return .allowed
            case .apiDisabled: return .refused
            default: return .unavailable
            }
        }
    }

    static func allowed(_ bundle: String) -> Bool {
        if #available(macOS 27.3, *) {
            return AXIsProcessTrustedWithOptions([PerApp.targetKey():bundle] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    static func element(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return app
    }

    // The trust check is advisory on macOS 27.3. The receiving process
    // can still refuse the actual AX request. Never read names or images here.
    static func readiness(_ bundle:String) -> Readiness {
        Readiness.check(trusted:allowed(bundle)) {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier:bundle)
            let attribute = bundle == "com.apple.dock" ? kAXChildrenAttribute : kAXWindowsAttribute
            var status = AXError.cannotComplete
            for app in apps where !app.isTerminated {
                let target = element(app.processIdentifier)
                var list: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(target,attribute as CFString,&list)
                if result == .success, let list, CFGetTypeID(list) == CFArrayGetTypeID() { return .success }
                if result == .apiDisabled { status = result }
            }
            return status
        }
    }
}

extension AXUIElement {
    func read<T>(_ attribute: String, as type: T.Type = T.self) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &result) == .success
        else { return nil }
        return result as? T
    }

    func child(_ key: String) -> AXUIElement? {
        guard let value = read(key, as: AnyObject.self),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    var children: [AXUIElement] { read(kAXChildrenAttribute) ?? [] }
    var name: String { read(kAXTitleAttribute) ?? "" }
    var role: String { read(kAXRoleAttribute) ?? "" }
    var subrole: String { read(kAXSubroleAttribute) ?? "" }
    var minimized: Bool { read(kAXMinimizedAttribute) ?? false }
    var focused: AXUIElement? { child(kAXFocusedWindowAttribute) }
    var windows: [AXUIElement] { read(kAXWindowsAttribute) ?? [] }

    func value<T>(_ key: String, _ type: AXValueType, _ target: inout T) -> Bool {
        guard let value = read(key, as: AnyObject.self), CFGetTypeID(value) == AXValueGetTypeID(),
            AXValueGetType(value as! AXValue) == type
        else { return false }
        return withUnsafeMutablePointer(to: &target) { AXValueGetValue(value as! AXValue, type, $0) }
    }

    var rect: CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard value(kAXPositionAttribute, .cgPoint, &point), value(kAXSizeAttribute, .cgSize, &size)
        else { return nil }
        return CGRect(origin: point, size: size)
    }

    @discardableResult
    func set(_ key: String, _ flag: Bool) -> AXError {
        AXUIElementSetAttributeValue(self, key as CFString, flag ? kCFBooleanTrue : kCFBooleanFalse)
    }

    @discardableResult
    func perform(_ action: String) -> AXError {
        AXUIElementPerformAction(self, action as CFString)
    }

    func matches(_ other: AXUIElement?) -> Bool {
        guard let other else { return false }
        return CFEqual(self, other)
    }
}
