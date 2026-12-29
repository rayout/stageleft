import AppKit
import Carbon.HIToolbox

enum DockNumberKeys:String,Codable,CaseIterable {
    case off, command, controlCommand, optionCommand, controlOptionCommand

    static let codes:[UInt16] = [18,19,20,21,23,22,26,28,25] // physical 1…9
    var mask:UInt64 {
        switch self {
        case .off: return 0
        case .command: return Shortcut.command
        case .controlCommand: return Shortcut.control | Shortcut.command
        case .optionCommand: return Shortcut.option | Shortcut.command
        case .controlOptionCommand: return Shortcut.control | Shortcut.option | Shortcut.command
        }
    }
    var carbon:UInt32 {
        var result:UInt32 = 0
        if mask & Shortcut.control != 0 { result |= UInt32(controlKey) }
        if mask & Shortcut.option != 0 { result |= UInt32(optionKey) }
        if mask & Shortcut.command != 0 { result |= UInt32(cmdKey) }
        return result
    }
    var label:String {
        switch self {
        case .off: return tr("Выключено","Off")
        case .command: return "⌘"
        case .controlCommand: return "⌃⌘"
        case .optionCommand: return "⌥⌘"
        case .controlOptionCommand: return "⌃⌥⌘"
        }
    }
}

// Register only occupied positions. Carbon delivers a hot-key identifier,
// so this works with the keyboard switcher off, without a second event tap.
final class AppDockHotKeys {
    private static let signature:OSType = 0x534C4E4D
    private var handler:EventHandlerRef?
    private var registered = [Int:EventHotKeyRef]()
    private var mode = DockNumberKeys.off
    private var count = 0
    private var reserved:UInt16?
    private var generation:UInt32 = 0
    private var blocked = [Int]()
    var changed:([Int])->Void = { _ in }
    var invoke:(Int)->Void = { _ in }

    func hint(_ index:Int) -> String? {
        registered[index] == nil ? nil:mode.label+String(index+1)
    }

    private func receive(_ event:EventRef) -> OSStatus {
        var key = EventHotKeyID()
        guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
            nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,key.signature == Self.signature,
              key.id >> 4 == generation else { return OSStatus(eventNotHandledErr) }
        let index = Int(key.id & 15)
        guard registered[index] != nil else { return OSStatus(eventNotHandledErr) }
        if !IsSecureEventInputEnabled() { invoke(index) }
        return noErr
    }

    private func install() -> Bool {
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let callback:EventHandlerUPP = { _,event,data in
            guard let data,let event else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<AppDockHotKeys>.fromOpaque(data).takeUnretainedValue().receive(event)
        }
        return InstallEventHandler(GetApplicationEventTarget(),callback,1,&spec,
                                   Unmanaged.passUnretained(self).toOpaque(),&handler) == noErr
    }

    func configure(_ next:DockNumberKeys,count requested:Int,avoiding window:Shortcut?) {
        let n = next == .off ? 0:min(9,max(0,requested))
        let avoid = window?.modifiers == next.mask ? window?.key:nil
        guard next != mode || count != n || reserved != avoid else { return }
        clear()
        guard next != .off,n > 0 else { report([]);return }
        mode = next
        count = n
        reserved = avoid
        var symbolic:Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&symbolic) == noErr,
              let system = symbolic?.takeRetainedValue() as? [[String:Any]],install() else {
            report(Array(1...n))
            return
        }
        var unavailable = [Int]()
        for (i,key) in DockNumberKeys.codes.prefix(n).enumerated() {
            if key == avoid || system.contains(where:{ row in
                row[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
                row[kHISymbolicHotKeyCode as String] as? UInt16 == key &&
                row[kHISymbolicHotKeyModifiers as String] as? UInt32 == next.carbon
            }) {
                unavailable.append(i+1)
                continue
            }
            var reference:EventHotKeyRef?
            let id = EventHotKeyID(signature:Self.signature,id:(generation << 4)|UInt32(i))
            let status = RegisterEventHotKey(UInt32(key),next.carbon,id,GetApplicationEventTarget(),
                                             OptionBits(kEventHotKeyExclusive),&reference)
            if status == noErr,let reference { registered[i] = reference }
            else { unavailable.append(i+1) }
        }
        report(unavailable)
    }

    private func report(_ numbers:[Int]) {
        guard blocked != numbers else { return }
        blocked = numbers
        if !numbers.isEmpty { Diagnostics.current?.record(.shortcutBusy) }
        changed(numbers)
    }

    private func clear() {
        for ref in registered.values { UnregisterEventHotKey(ref) }
        registered.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        mode = .off
        count = 0
        reserved = nil
        generation = (generation &+ 1) & 0x0FFFFFFF
    }
    func stop() { clear();report([]) }
    deinit { clear() }
}

extension AppDock {
    func refreshNumberKeys() {
        guard enabled,let engine,!engine.keyboard.recording,let layout = hosts.first?.layout,
              engine.prefs.appDock.numberKeys != .off else { numberKeys.stop();return }
        let settings = engine.prefs.value
        numberKeys.invoke = { [weak self] index in self?.activateNumber(index) }
        numberKeys.configure(engine.prefs.appDock.numberKeys,count:layout.numberedItems.count,
                             avoiding:settings.keyboard.enabled ? settings.shortcut:nil)
    }

    func activateNumber(_ index:Int) {
        guard enabled,let engine,!engine.keyboardBusy,!engine.keyboard.recording,engine.prefs.appDock.numberKeys != .off,
              !hosts.contains(where:\.engaged),let first = hosts.first else { return }
        let items = first.layout.numberedItems
        guard items.indices.contains(index) else { return }
        if case .group(let key) = items[index] {
            engine.cycleNumberedGroup(key,slot:index)
            return
        }
        guard case .app(let id) = items[index],!engine.activation.busy,let box = first.layout.rect(for:.app(id)) else { return }
        engine.cancel()
        engine.dock.suppress()
        if let app = running[id],!app.isTerminated {
            let anchor = Anchor(edge:first.layout.edge,icon:box,display:first.screen,appDock:true)
            engine.clickAppDock(app,at:anchor,gesture:.number)
        } else if engine.prefs.appDock.individualPins.contains(id) { launch(id) }
    }
}
