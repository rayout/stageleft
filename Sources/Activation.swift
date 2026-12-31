import AppKit

// Two consecutive samples must agree after the transition. A delayed Space
// notification invalidates the first sample, even for an ordinary AX window.
struct FocusCheck {
    enum Step { case wait, restore, success, failure }
    static let restoreDeadline = 2.1
    private var earliest: TimeInterval
    private(set) var lastFocused = false
    private var restored = false
    private(set) var spaceChanged = false

    init(crossing:Bool) { earliest = crossing ? 0.72 : 0.20 }

    mutating func moved(at age:TimeInterval) {
        spaceChanged = true
        earliest = max(earliest,age+0.22,0.72)
        lastFocused = false
    }

    mutating func sample(at age:TimeInterval, focused:Bool, canRestore:Bool) -> Step {
        defer { lastFocused = focused }
        if focused && lastFocused && age >= earliest { return .success }
        if age >= 2.65 { return .failure }
        if !focused && !restored && canRestore && age >= max(0.72,earliest) && age < Self.restoreDeadline {
            restored = true
            return .restore
        }
        return .wait
    }
}

// A second quick invocation during a Space transition is one pending return, not
// a second independent request that could reclaim focus seconds later.
final class Activation {
    private let catalog: Catalog
    private var serial = 0
    private var active: Candidate?
    private var previous: Candidate?
    private var appAtStart: pid_t?
    private var pending: Candidate?
    private var successfulToken: Int?
    private var check = FocusCheck(crossing:false)
    private var started: TimeInterval = 0
    private var keyCount: UInt32 = 0
    private var dragGeneration:Int?
    private var age: TimeInterval { ProcessInfo.processInfo.systemUptime-started }
    // A counter suffices even in Dock-only mode. No key contents are read.
    private let keys: () -> UInt32
    var error: ((AppNotice) -> Void)?
    var finished: (() -> Void)?

    init(catalog:Catalog, keys:@escaping ()->UInt32 = {
        CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown)
    }) {
        self.catalog = catalog
        self.keys = keys
    }

    func cancel() {
        dragGeneration = nil
        serial += 1
        successfulToken = nil
        active = nil
        previous = nil
        pending = nil
        appAtStart = nil
    }
    var busy: Bool { active != nil }
    var targetID:WindowID? { active?.id }
    func crossingSpace(to app:NSRunningApplication?) -> Bool {
        guard let active,active.app == app else { return false }
        return active.isOtherSpace && !check.spaceChanged
    }
    func canReturn(to bundle:String) -> Bool {
        active?.app.bundleIdentifier == bundle && previous?.app.bundleIdentifier == bundle
    }
    // The second focus sample guards against a Space animation. Once an
    // ordinary local window already has focus, new user input takes priority.
    func reachedLocalWindow(in app:NSRunningApplication) -> Bool {
        guard let active,active.app == app,!active.fullScreen,!active.isOtherSpace else { return false }
        return check.lastFocused && !check.spaceChanged
    }
    func movedToSpace() {
        if busy { check.moved(at:age) }
    }
    func outside(_ app: NSRunningApplication) {
        guard let active else { return }
        // The destination desktop may temporarily activate its previous app.
        if (active.isOtherSpace || active.fullScreen || check.spaceChanged) && keys() == keyCount { return }
        if app != active.app && app.processIdentifier != appAtStart &&
            app.bundleIdentifier != active.app.bundleIdentifier { cancel() }
    }
    // The animation can finish while the user is still holding Command.
    // Capture the pair on key-down and resolve the intent only on release.
    func returnAction() -> (() -> Void)? {
        guard let previous, let active else { return nil }
        keyCount = keys()
        let token = serial
        return { [weak self] in
            guard let self else { return }
            if self.serial == token {
                self.pending = previous
            } else if self.successfulToken == token {
                self.catalog.queue.async {
                    guard active.focused else { return }
                    DispatchQueue.main.async {
                        if self.successfulToken == token && self.keys() == self.keyCount { self.open(previous,from:active) }
                    }
                }
            }
        }
    }
    func open(_ choice: Candidate, from origin: Candidate?,duringDrag generation:Int? = nil) {
        guard choice.selectable else { return }
        cancel()
        dragGeneration = generation
        active = choice
        previous = origin
        appAtStart = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let token = serial
        started = ProcessInfo.processInfo.systemUptime
        keyCount = keys()
        check = FocusCheck(crossing:choice.isOtherSpace || choice.fullScreen)
        catalog.queue.async { [weak self] in
            guard let self, DispatchQueue.main.sync(execute: { self.current(token) }) else { return }
            let valid = choice.app.bundleIdentifier.map(Access.allowed) == true && choice.activate {
                DispatchQueue.main.sync { self.current(token) && self.age < FocusCheck.restoreDeadline }
            }
            if valid { self.catalog.noteActivation(choice) }
            let first = valid ? self.catalog.target(for:choice) : nil
            DispatchQueue.main.async {
                guard self.current(token) else { return }
                if !valid { self.complete(false); return }
                self.verify(choice,token:token,target:first,delay:first == nil ? 0.04:0.09)
            }
        }
    }

    private func current(_ token:Int) -> Bool {
        guard serial == token else { return false }
        if let change = dragGeneration, NSEvent.pressedMouseButtons != 1 || NSPasteboard(name:.drag).changeCount != change {
            cancel()
            return false
        }
        guard keys() == keyCount else { cancel();return false }
        return true
    }

    private func verify(_ choice:Candidate,token:Int,target:WindowTarget?,delay:TimeInterval = 0.17) {
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self, self.current(token) else { return }
            self.catalog.queue.async {
                guard DispatchQueue.main.sync(execute:{ self.current(token) }) else { return }
                let resolved = target ?? self.catalog.target(for:choice)
                let focused = resolved?.hasFocus == true
                DispatchQueue.main.async {
                    guard self.current(token) else { return }
                    let front = NSWorkspace.shared.frontmostApplication == choice.app
                    let eligible = self.pending == nil && resolved != nil && (front || self.check.spaceChanged)
                    switch self.check.sample(at:self.age,focused:front && focused,canRestore:eligible) {
                    case .success: self.complete(true)
                    case .failure: self.complete(false)
                    case .wait:
                        let interval = resolved == nil && self.age < 0.7 ? 0.06:0.17
                        self.verify(choice,token:token,target:resolved,delay:interval)
                    case .restore:
                        self.catalog.queue.async {
                            resolved?.restoreFocus {
                                DispatchQueue.main.sync {
                                    self.current(token) && self.pending == nil && self.age < FocusCheck.restoreDeadline &&
                                        (self.check.spaceChanged || NSWorkspace.shared.frontmostApplication == choice.app)
                                }
                            }
                            DispatchQueue.main.async {
                                if self.current(token) { self.verify(choice,token:token,target:resolved,delay:0.09) }
                            }
                        }
                    }
                }
            }
        }
    }
    private func complete(_ success: Bool) {
        let next = pending, current = active
        let token = serial
        cancel()
        if success { successfulToken = token }
        if success, let next { open(next,from:current);return }
        if !success && next == nil { error?(AppNotice("Не удалось переключиться на выбранное окно","Could not switch to this window")) }
        finished?()
    }
}
