import AppKit
import Carbon.HIToolbox

enum KeyCommand {
    case step(Int), arrow(UInt16), finish, cancel
}

// The filter returns immediately. It never asks another application for its windows.
struct KeyFilter {
    var shortcut = Shortcut()
    private(set) var selecting = false
    private var swallowed = Set<UInt16>()

    mutating func clear() {
        selecting = false
        swallowed.removeAll()
    }

    mutating func cancel() { selecting = false }

    mutating func handle(type: CGEventType, key: UInt16, flags: UInt64, repeatKey: Bool,
                         eligible: Bool) -> (Bool, KeyCommand?) {
        if type == .keyUp { return (swallowed.remove(key) != nil, nil) }
        if type == .flagsChanged {
            if selecting && flags & shortcut.modifiers == 0 {
                selecting = false
                return (false,.finish)
            }
            return (false,nil)
        }
        guard type == .keyDown else { return (false,nil) }
        if repeatKey, swallowed.contains(key) { return (true,nil) }
        if shortcut.matches(key,flags), (selecting || eligible), !repeatKey {
            swallowed.insert(key)
            selecting = true
            return (true,.step(flags & Shortcut.shift == 0 ? 1 : -1))
        }
        guard selecting else { return (false,nil) }
        switch key {
        case 53:
            swallowed.insert(key)
            selecting = false
            return (true,.cancel)
        case 36,76:
            swallowed.insert(key)
            selecting = false
            return (true,.finish)
        case 123...126:
            swallowed.insert(key)
            return (true,.arrow(key))
        default:
            selecting = false
            return (false,.cancel)
        }
    }
}

final class Keyboard {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var filter = KeyFilter()
    private var generation = 0
    var enabled: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        return CGEvent.tapIsEnabled(tap:tap)
    }
    var selecting: Bool { filter.selecting }
    var accept: () -> Bool = { false }
    var send: (KeyCommand) -> Void = { _ in }
    var failed: () -> Void = {}

    func resetSelection() { filter.cancel() }
    func stop() {
        generation &+= 1
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        filter.clear()
    }

    @discardableResult
    func start(_ shortcut: Shortcut) -> Bool {
        if enabled && filter.shortcut == shortcut { return true }
        stop()
        guard shortcut.valid, !ShortcutConflict.unavailable(shortcut) else { return false }
        filter.shortcut = shortcut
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

    private func event(_ type: CGEventType,_ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stop()
            send(.cancel)
            failed()
            return false
        }
        if IsSecureEventInputEnabled() {
            if filter.selecting { filter.clear(); send(.cancel) }
            return false
        }
        let code = UInt16(truncatingIfNeeded:event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        return route(type, code, flags, repeatKey:event.getIntegerValueField(.keyboardEventAutorepeat) != 0,deferred:true)
    }

    func route(_ type: CGEventType, _ code: UInt16, _ flags: UInt64, repeatKey: Bool = false,deferred:Bool = false) -> Bool {
        if !filter.selecting && type == .keyDown && code != filter.shortcut.key { return false }
        let eligible = type == .keyDown && filter.shortcut.matches(code,flags) && accept()
        let (consume,command) = filter.handle(type:type,key:code,flags:flags,
            repeatKey:repeatKey,eligible:eligible)
        if let command {
            if deferred {
                let token = generation
                DispatchQueue.main.async { [weak self] in
                    if self?.generation == token { self?.send(command) }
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
    var onChange: ((String)->Void)?
    var onDestroyed: ((AXUIElement)->Void)?
    var pid: pid_t?
    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
        }
        observer = nil
        pid = nil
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
            if notification as String == kAXUIElementDestroyedNotification {
                owner.onDestroyed?(element)
            }
            owner.onChange?(notification as String)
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
