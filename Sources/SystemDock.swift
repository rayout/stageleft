import AppKit
import Darwin

// Absence is significant. Restore missing keys by removing our overrides.
struct SystemDockSettings:Codable,Equatable {
    var autoHide:Bool?
    var delay:Double?
    var noBouncing:Bool?
    // Older backups omitted this setting even if the user had set it.
    private(set) var capturedBouncing:Bool? = true

    // Keep an already longer delay. Merely switching on autohide would let
    // both Docks slide out when the pointer touches their shared edge.
    var hidden:SystemDockSettings {
        Self(autoHide:true,delay:max(1000,delay ?? 0),noBouncing:true)
    }

    // Undo only the changes that are still ours. A manual change to one
    // preference must not prevent restoration of the others.
    func restoring(_ saved:Self) -> Self {
        let applied = saved.hidden
        var next = self
        if autoHide == applied.autoHide { next.autoHide = saved.autoHide }
        if delay == applied.delay { next.delay = saved.delay }
        if saved.capturedBouncing == true,noBouncing == applied.noBouncing { next.noBouncing = saved.noBouncing }
        return next
    }
}

// Created by the application delegate only. Preview renderers and isolated
// Switcher instances must never change the user's Dock.
final class SystemDock {
    private static let key = "StageLeft.systemDockRestore.1"
    private let defaults:UserDefaults
    private let read:()->SystemDockSettings?
    private let apply:(SystemDockSettings,SystemDockSettings)->Bool
    private var requested:Bool?
    private(set) var replaced = false
    var changed:()->Void = {}
    var failed:(AppNotice)->Void = { _ in }

    init(defaults:UserDefaults,read:@escaping ()->SystemDockSettings? = SystemDockPreferences.read,
         apply:@escaping (SystemDockSettings,SystemDockSettings)->Bool = SystemDockPreferences.apply) {
        self.defaults = defaults
        self.read = read
        self.apply = apply
    }

    func setHidden(_ hide:Bool) {
        guard requested != hide else { return }
        requested = hide
        let previous = replaced
        let ok = transition(hide)
        replaced = ok && hide
        if previous != replaced { changed() }
        if !ok {
            failed(hide ? AppNotice("Не удалось скрыть Dock macOS. Проверьте раздел «Рабочий стол и Dock».",
                                   "Couldn’t hide the macOS Dock. Check Desktop & Dock settings."):
                          AppNotice("Не удалось вернуть настройки Dock. Повторите попытку в разделе «Панель».",
                                   "Couldn’t restore your Dock settings. Try again in App Dock."))
        }
    }

    // A previous restore (e.g. on pause) may have failed transiently.
    // Retry once on exit without retrying on every layout change.
    func restoreOnExit() {
        requested = nil
        setHidden(false)
    }

    private func transition(_ hide:Bool) -> Bool {
        let data = defaults.data(forKey:Self.key)
        guard hide || data != nil else { return true }
        guard let current = read() else { return false }
        let saved = data.flatMap { try? PropertyListDecoder().decode(SystemDockSettings.self,from:$0) }
        guard data == nil || saved != nil else { return false }

        // If a previous process exited unexpectedly, keep its original
        // values instead of treating our own hidden Dock as the baseline.
        let original = saved.map { current.restoring($0) } ?? current
        let target = hide ? original.hidden:original
        if hide && target != original {
            guard let backup = try? PropertyListEncoder().encode(original) else { return false }
            if data != backup {
                defaults.set(backup,forKey:Self.key)
                guard defaults.synchronize() else { return false }
            }
        }
        if current != target && !apply(current,target) {
            // Recover from a partial write without forgetting the backup
            // if the preference service is still unavailable.
            if hide,let partial = read() {
                let rollback = partial.restoring(original)
                if partial == rollback || apply(partial,rollback) { clear() }
            }
            return false
        }
        if (!hide || original == target) && data != nil { clear() }
        return true
    }

    private func clear() {
        defaults.removeObject(forKey:Self.key)
        defaults.synchronize()
    }
}

private enum SystemDockPreferences {
    static let domain = "com.apple.dock" as CFString
    static let user = kCFPreferencesCurrentUser
    static let host = kCFPreferencesAnyHost
    static let keys = ["autohide","autohide-delay","no-bouncing"]

    static func read() -> SystemDockSettings? {
        guard CFPreferencesSynchronize(domain,user,host),
              let values = CFPreferencesCopyMultiple(keys as CFArray,domain,user,host) as? [String:NSNumber]
        else { return nil }
        let delay = values["autohide-delay"]?.doubleValue
        guard delay?.isFinite != false else { return nil }
        return SystemDockSettings(autoHide:values["autohide"]?.boolValue,delay:delay,
                                  noBouncing:values["no-bouncing"]?.boolValue)
    }

    static func apply(_ old:SystemDockSettings,_ new:SystemDockSettings) -> Bool {
        guard read() == old else { return false }
        guard old != new else { return true }
        var updates = [String:Any]()
        var removals = [String]()
        if old.autoHide != new.autoHide {
            if let value = new.autoHide { updates["autohide"] = value }
            else { removals.append("autohide") }
        }
        if old.delay != new.delay {
            if let value = new.delay { updates["autohide-delay"] = value }
            else { removals.append("autohide-delay") }
        }
        if old.noBouncing != new.noBouncing {
            if let value = new.noBouncing { updates["no-bouncing"] = value }
            else { removals.append("no-bouncing") }
        }
        guard !(Array(updates.keys)+removals).contains(where:{ CFPreferencesAppValueIsForced($0 as CFString,domain) }),
              !CFPreferencesGetAppBooleanValue("autohide-immutable" as CFString,domain,nil) else { return false }
        CFPreferencesSetMultiple(updates as CFDictionary,removals as CFArray,domain,user,host)
        guard read() == new else { return false }

        // Live autohide toggles leave the old reveal delay in effect. Let
        // macOS relaunch only the current session's system Dock, once after
        // saving all keys. A Dock still launching will read the new values.
        let bundle = "/System/Library/CoreServices/Dock.app"
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock")
            .first(where:{ !$0.isTerminated && $0.bundleURL?.path == bundle }) else { return true }
        let pid = dock.processIdentifier
        guard pid > 1,dock.executableURL?.path == bundle+"/Contents/MacOS/Dock" else { return false }
        return dock.isTerminated || Darwin.kill(pid,SIGTERM) == 0 || errno == ESRCH
    }
}
