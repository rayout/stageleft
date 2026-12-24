import AppKit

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
    var error: ((String) -> Void)?
    var finished: (() -> Void)?

    init(catalog: Catalog) { self.catalog = catalog }

    func cancel() {
        serial += 1
        successfulToken = nil
        active = nil
        previous = nil
        pending = nil
        appAtStart = nil
    }
    var busy: Bool { active != nil }
    func canReturn(to bundle:String) -> Bool {
        active?.app.bundleIdentifier == bundle && previous?.app.bundleIdentifier == bundle
    }
    func outside(_ app: NSRunningApplication) {
        guard let active else { return }
        if app != active.app && app.processIdentifier != appAtStart &&
            app.bundleIdentifier != active.app.bundleIdentifier { cancel() }
    }
    // The animation can finish while the user is still holding Command.
    // Capture the pair on key-down and resolve the intent only on release.
    func returnAction() -> (() -> Void)? {
        guard let previous, let active else { return nil }
        let token = serial
        return { [weak self] in
            guard let self else { return }
            if self.serial == token {
                self.pending = previous
            } else if self.successfulToken == token {
                self.catalog.queue.async {
                    guard active.focused else { return }
                    DispatchQueue.main.async {
                        if self.successfulToken == token { self.open(previous,from:active) }
                    }
                }
            }
        }
    }
    func open(_ choice: Candidate, from origin: Candidate?) {
        guard choice.selectable else { return }
        cancel()
        active = choice
        previous = origin
        appAtStart = NSWorkspace.shared.frontmostApplication?.processIdentifier
        request(choice,token:serial,retry:false)
    }
    private func request(_ choice: Candidate, token: Int, retry: Bool) {
        catalog.queue.async { [weak self] in
            guard let self, DispatchQueue.main.sync(execute: { self.serial == token }) else { return }
            let valid = choice.app.bundleIdentifier.map(Access.allowed) == true && choice.activate(retry:retry)
            if valid { self.catalog.noteActivation(choice) }
            DispatchQueue.main.async {
                guard self.serial == token else { return }
                if !valid { self.complete(false); return }
                self.verify(choice,token:token,attempt:0, retry:retry)
            }
        }
    }
    private func verify(_ choice: Candidate,token:Int,attempt:Int,retry:Bool) {
        let crossesSpace = choice.isOtherSpace || choice.fullScreen
        let intervals = crossesSpace ? [0.09,0.19,0.36,0.52,0.65,0.72] : [0.09,0.19,0.36,0.52]
        DispatchQueue.main.asyncAfter(deadline:.now()+intervals[attempt]) { [weak self] in
            guard let self, self.serial == token else { return }
            self.catalog.queue.async {
                let focused = choice.focused
                DispatchQueue.main.async {
                    guard self.serial == token else { return }
                    if focused && attempt >= (crossesSpace ? 2 : 1) {
                        self.complete(true)
                    } else if attempt + 1 < intervals.count {
                        self.verify(choice,token:token,attempt:attempt+1,retry:retry)
                    } else if !retry && self.pending == nil && choice.window != nil && !choice.isOtherSpace &&
                              NSWorkspace.shared.frontmostApplication == choice.app {
                        self.request(choice,token:token,retry:true)
                    } else { self.complete(false) }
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
        if !success && next == nil { error?(tr("Не удалось переключиться на выбранное окно","Could not switch to this window")) }
        finished?()
    }
}
