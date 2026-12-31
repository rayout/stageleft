import AppKit
import Carbon.HIToolbox

enum KeyCommand: Equatable {
    case step(Int), application(Int), window(Int), arrow(UInt16), finish, cancel
}

// The filter returns immediately. It never asks another application for its windows.
struct KeyFilter {
    var shortcut = Shortcut()
    var applications = AppShortcut.off
    private enum Mode { case windows, applications }
    private var mode: Mode?
    var selecting: Bool { mode != nil }
    private var swallowed = Set<UInt16>()

    mutating func clear() {
        cancel()
        swallowed.removeAll()
    }

    mutating func cancel() { mode = nil }

    func appShortcut(_ key: UInt16,_ flags: UInt64) -> Bool {
        applications != .off && key == 48 && flags & Shortcut.mask & ~Shortcut.shift == applications.modifier
    }

    mutating func handle(type: CGEventType, key: UInt16, flags: UInt64, repeatKey: Bool,
                         eligible: Bool) -> (Bool, KeyCommand?) {
        if type == .keyUp { return (swallowed.remove(key) != nil, nil) }
        if type == .flagsChanged {
            let held = mode == .applications ? applications.modifier : shortcut.modifiers
            if selecting && flags & held == 0 {
                cancel()
                return (false,.finish)
            }
            return (false,nil)
        }
        guard type == .keyDown else { return (false,nil) }
        if repeatKey, swallowed.contains(key) { return (true,nil) }
        let delta = flags & Shortcut.shift == 0 ? 1 : -1
        let nestedTab = mode == .applications && applications == .option && key == 48 &&
            flags & Shortcut.mask & ~Shortcut.shift == Shortcut.option | Shortcut.command
        if (appShortcut(key,flags) || nestedTab), mode == .applications || eligible, !repeatKey {
            swallowed.insert(key)
            mode = .applications
            return (true,.application(delta))
        }
        // The chosen modifier holds both rows. A nested grave always goes
        // to the highlighted app before the standalone window shortcut.
        let nestedFlags = flags & Shortcut.mask & ~Shortcut.shift
        if mode == .applications, key == 50, !repeatKey,
           nestedFlags == applications.modifier || (applications == .option && nestedFlags == Shortcut.option | Shortcut.command) {
            swallowed.insert(key)
            return (true,.window(delta))
        }
        // Highlighting doesn't move focus. Never let a quit, close, hide
        // or minimize shortcut hit the original app behind the switcher.
        if mode == .applications, applications == .command, flags & Shortcut.command != 0, [12,13,4,46].contains(key) {
            swallowed.insert(key)
            return (true,nil)
        }
        if mode != .applications, shortcut.matches(key,flags), (selecting || eligible), !repeatKey {
            swallowed.insert(key)
            mode = .windows
            return (true,.step(delta))
        }
        guard selecting else { return (false,nil) }
        switch key {
        case 53:
            swallowed.insert(key)
            cancel()
            return (true,.cancel)
        case 36,76:
            swallowed.insert(key)
            cancel()
            return (true,.finish)
        case 123...126:
            swallowed.insert(key)
            return (true,.arrow(key))
        default:
            cancel()
            return (false,.cancel)
        }
    }
}

final class Keyboard {
    static var protectedInput:Bool { IsSecureEventInputEnabled() }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var filter: KeyFilter
    private var generation = 0
    private var secureInput = false
    private var timedOut = false
    var enabled: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        return CGEvent.tapIsEnabled(tap:tap)
    }
    var selecting: Bool { filter.selecting }
    var switchesApps: Bool { enabled && filter.applications != .off }
    var recording = false
    // The tap may receive a new key before the main queue processes the
    // previous release. Only an ordinal is needed, never the typed character.
    private var inputRevision = 0
    private var delivering: Int?
    private var pendingWindow: Int?
    var awaitingWindow: Bool { pendingWindow == inputRevision }
    var accept: () -> Bool = { false }
    var acceptApps: () -> Bool = { false }
    var send: (KeyCommand) -> Void = { _ in }
    var failed: () -> Void = {}

    init(filter:KeyFilter = KeyFilter()) { self.filter = filter }

    func waitForWindow() {
        pendingWindow = delivering ?? inputRevision
    }

    func resetSelection() {
        pendingWindow = nil
        if let delivering, delivering != inputRevision { return }
        filter.cancel()
    }
    func stop() {
        generation &+= 1
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        timedOut = false
        secureInput = false
        pendingWindow = nil
        filter.clear()
    }

    @discardableResult
    func start(_ shortcut: Shortcut, applications:AppShortcut = .off) -> Bool {
        if enabled && filter.shortcut == shortcut && applications == filter.applications { return true }
        stop()
        guard shortcut.valid, !ShortcutConflict.unavailable(shortcut) else { return false }
        filter.shortcut = shortcut
        filter.applications = ShortcutConflict.appSwitcherUnavailable(applications) ? .off : applications
        let bits = [CGEventType.keyDown,.keyUp,.flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _,type,event,info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let keyboard = Unmanaged<Keyboard>.fromOpaque(info).takeUnretainedValue()
            return keyboard.event(type,event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
            eventsOfInterest:bits,callback:callback,userInfo:Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil,tap,0) else { return false }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        return true
    }

    // macOS keeps a timed-out port valid. Only recover that same port,
    // never an explicit user disable, a stopped session or a revoked grant.
    func recoverTimeout() {
        guard timedOut,!Self.protectedInput else { return }
        timedOut = false
        if let tap,CFMachPortIsValid(tap),AXIsProcessTrusted() {
            CGEvent.tapEnable(tap:tap,enable:true)
            if enabled {
                Diagnostics.current?.record(.keyboardResumed)
                return
            }
        }
        stop()
        failed()
    }

    func interrupted(_ type:CGEventType) {
        if type == .tapDisabledByTimeout {
            generation &+= 1
            pendingWindow = nil
            filter.clear()
            timedOut = true
            Diagnostics.current?.record(.keyboardTimeout)
            let token = generation
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation == token else { return }
                self.send(.cancel)
                self.recoverTimeout()
            }
        } else if type == .tapDisabledByUserInput {
            stop()
            send(.cancel)
            failed()
        }
    }

    private func event(_ type: CGEventType,_ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interrupted(type)
            return false
        }
        if Self.protectedInput {
            guard !secureInput else { return false }
            secureInput = true
            generation &+= 1
            pendingWindow = nil
            filter.clear()
            send(.cancel)
            return false
        }
        secureInput = false
        let code = UInt16(truncatingIfNeeded:event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        return route(type, code, flags, repeatKey:event.getIntegerValueField(.keyboardEventAutorepeat) != 0,deferred:true)
    }

    func route(_ type: CGEventType, _ code: UInt16, _ flags: UInt64, repeatKey: Bool = false,deferred:Bool = false) -> Bool {
        if type == .keyDown && !repeatKey { inputRevision &+= 1 }
        var eligible = false
        if type == .keyDown && !recording && !repeatKey {
            if filter.appShortcut(code,flags) { eligible = acceptApps() }
            else if !filter.selecting {
                guard filter.shortcut.matches(code,flags) else { return false }
                eligible = accept()
            }
        }
        let (consume,command) = filter.handle(type:type,key:code,flags:flags,
            repeatKey:repeatKey,eligible:eligible)
        if let command {
            if deferred {
                let token = generation, revision = inputRevision
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    let previous = self.delivering
                    self.delivering = revision
                    defer { self.delivering = previous }
                    self.send(command)
                }
            } else { send(command) }
        }
        return consume
    }
    deinit { stop() }
}

// Track focus changes in the active app without polling inactive processes.
final class FocusObserver {
    private var observer: AXObserver?
    private var destruction:DispatchWorkItem?
    var onChange: ((String)->Void)?
    var onDestroyed: ((AXUIElement)->Void)?
    var pid: pid_t?
    func stop() {
        destruction?.cancel()
        destruction = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        }
        observer = nil
        pid = nil
    }

    func notify(_ name:String,_ element:AXUIElement) {
        guard name == kAXUIElementDestroyedNotification else { onChange?(name);return }
        // The application observer also sees individual controls disappear.
        // Drop a destroyed window's saved image immediately, but validate a
        // whole picker only once per burst, even during continuous AX traffic.
        onDestroyed?(element)
        guard onChange != nil,destruction == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            self?.destruction = nil
            self?.onChange?(name)
        }
        destruction = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:task)
    }

    func attach(_ app: NSRunningApplication,destructionOnly:Bool = false) {
        if pid == app.processIdentifier { return }
        stop()
        let process = app.processIdentifier
        let element = Access.element(process)
        var new: AXObserver?
        let callback: AXObserverCallback = { _,element,notification,info in
            guard let info else { return }
            let owner = Unmanaged<FocusObserver>.fromOpaque(info).takeUnretainedValue()
            owner.notify(notification as String,element)
        }
        guard AXObserverCreate(process,callback,&new) == .success, let new else { return }
        self.observer = new
        pid = process
        let events = destructionOnly ? [kAXUIElementDestroyedNotification] :
            [kAXFocusedWindowChangedNotification,kAXWindowCreatedNotification,kAXUIElementDestroyedNotification,
            kAXWindowMiniaturizedNotification,kAXWindowDeminiaturizedNotification]
        for name in events {
            AXObserverAddNotification(new,element,name as CFString,Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(new),.commonModes)
    }
    deinit { stop() }
}
