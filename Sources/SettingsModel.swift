import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable, Identifiable {
    case general, appDock, dock, keyboard, appearance, exclusions, updates
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return tr("Основные","General")
        case .appDock: return tr("Панель","App Dock")
        case .dock: return tr("Превью Dock","Dock Previews")
        case .keyboard: return tr("Клавиатура","Keyboard")
        case .appearance: return tr("Оформление","Appearance")
        case .exclusions: return tr("Исключения","Exclusions")
        case .updates: return tr("Обновления","Updates")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .appDock: return "dock.rectangle"
        case .dock: return "rectangle.on.rectangle"
        case .keyboard: return "keyboard"
        case .appearance: return "paintpalette"
        case .exclusions: return "nosign"
        case .updates: return "arrow.triangle.2.circlepath"
        }
    }
}

struct AccessState: Equatable {
    enum Availability { case disabled, needsAccess, partial, ready }
    var control = false
    var finder = Access.Readiness.missing
    var dock = Access.Readiness.missing
    var full = false
    var images = false
    var keyboard = false
    var otherTarget = false
    var replacesSystemDock = false

    // macOS can allow a keyboard filter while every window target still
    // requires a separate consent. The global trust bit is not sufficient.
    var hasWindowTarget: Bool { full || finder == .allowed || otherTarget }

    func readiness(_ target:String) -> Access.Readiness {
        target == "com.apple.dock" ? dock : finder
    }

    func missingTargets(for options:Options) -> [String] {
        guard options.keyboard.enabled || options.dock.enabled else { return [] }
        var result = [String]()
        if !hasWindowTarget { result.append("com.apple.finder") }
        if options.dock.enabled && !replacesSystemDock && dock != .allowed { result.append("com.apple.dock") }
        return result
    }

    // An unresponsive target or a missing per-app grant doesn't mean the
    // whole Accessibility entry is stale. Never suggest replacing it then.
    func recovery(for options:Options) -> (windows:Bool,images:Bool) {
        guard options.onboarded,options.keyboard.enabled || options.dock.enabled else { return (false,false) }
        return (!control && !hasWindowTarget,options.requestsImages && !images)
    }

    // Selecting an app replaces the suggested Finder grant. Dock is a
    // separate target only when hover is enabled and still needs access.
    func requestTargets(for options:Options, selected:[String]? = nil) -> [String] {
        guard options.keyboard.enabled || options.dock.enabled else { return [] }
        let missing = missingTargets(for:options).filter { readiness($0) != .unavailable }
        guard let selected else { return missing }
        var result = [String]()
        for id in selected where !id.isEmpty && id != "com.apple.dock" && !result.contains(id) {
            result.append(id)
        }
        if missing.contains("com.apple.dock") { result.append("com.apple.dock") }
        return result
    }

    func availability(for options:Options) -> Availability {
        guard options.keyboard.enabled || options.dock.enabled else { return .disabled }
        guard hasWindowTarget else { return .needsAccess }
        let keys = options.keyboard.enabled && (keyboard || !options.onboarded)
        let hover = options.dock.enabled && (replacesSystemDock || dock == .allowed)
        guard keys || hover else { return .needsAccess }
        if keys != options.keyboard.enabled || hover != options.dock.enabled { return .partial }
        return .ready
    }

    static func read(for options:Options,replacesSystemDock:Bool = false) -> Self {
        guard options.dock.enabled || options.keyboard.enabled else { return Self() }
        let control = AXIsProcessTrusted()
        var state = Self(control:control,images:options.requestsImages && CGPreflightScreenCaptureAccess(),
                         replacesSystemDock:replacesSystemDock)
        guard control else { return state }
        if #available(macOS 27.3, *) {
            state.full = Access.allowed(Access.PerApp.allApplications())
        } else { state.full = control }
        if options.dock.enabled && !replacesSystemDock { state.dock = Access.readiness("com.apple.dock") }
        guard !state.full else { return state }
        state.finder = Access.readiness("com.apple.finder")
        guard !state.hasWindowTarget else { return state }
        state.otherTarget = NSWorkspace.shared.runningApplications.contains { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let id = app.bundleIdentifier,
                  id != "com.apple.finder", id != "com.apple.dock", id != Bundle.main.bundleIdentifier else { return false }
            return (options.allows(.keyboard,id) || options.allows(.dock,id)) && Access.readiness(id) == .allowed
        }
        return state
    }

    static var limitedAccess: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }
}

final class SettingsModel: ObservableObject {
    let prefs: Preferences
    let updates: UpdateChecker
    let engine: Switcher
    @Published var page = SectionID.general
    @Published var dockSection = AppDockSection.general
    @Published var requestedGroup:UUID?
    @Published private(set) var copiedDiagnostics = false
    @Published var menuIssue:Diagnostics.Event?
    @Published var unavailableNumbers = [Int]()
    var restoreMenu:()->Void = {}
    private var copyReset:DispatchWorkItem?
    @Published var access = AccessState()
    @Published var showingAccessHelp = false
    @Published var paused = false
    @Published var login = SMAppService.Status.notRegistered
    @Published private var notice: AppNotice?
    var message: String { notice?.description ?? "" }
    @Published var recording = false {
        didSet {
            engine.keyboard.recording = recording
            if oldValue != recording { engine.appDock.refreshNumberKeys() }
        }
    }
    weak var window: NSWindow?
    var onStatus: (() -> Void)?
    private var recorder: Any?
    private let checks = DispatchQueue(label:"local.stageleft.access",qos:.userInitiated)
    private var revision = 0
    private var checkedDock = false
    private var checkedKeyboard = false
    private var checkedImages = false

    @MainActor init(_ prefs:Preferences,updates:UpdateChecker? = nil) {
        self.prefs = prefs
        self.updates = updates ?? UpdateChecker(defaults:prefs.defaults)
        engine = Switcher(prefs)
        engine.appDock.numberKeys.changed = { [weak self] in self?.unavailableNumbers = $0 }
        engine.notice = { [weak self] message in
            self?.notice = message
            self?.onStatus?()
        }
    }

    @MainActor func acknowledgeUpdateIfVisible() {
        guard page == .updates, prefs.value.onboarded, window?.isKeyWindow == true,
              window?.isVisible == true, window?.isMiniaturized == false else { return }
        updates.markSeen()
    }

    func connectSystemDock(_ dock:SystemDock) {
        engine.systemDock = dock
        dock.failed = { [weak self] problem in
            Diagnostics.current?.record(.dockFailed)
            self?.engine.notice(problem)
        }
        dock.changed = { [weak self] in self?.refresh() }
    }

    func start() {
        engine.start()
        Diagnostics.current?.record(.engineReady)
        prefs.changed = { [weak self] in self?.changed() }
        Diagnostics.current?.record(.checkingAccess)
        refresh()
    }

    func copyDiagnostics() {
        guard Diagnostics.current?.copy() == true else { NSSound.beep();return }
        copyReset?.cancel()
        copiedDiagnostics = true
        let work = DispatchWorkItem { [weak self] in self?.copiedDiagnostics = false }
        copyReset = work
        DispatchQueue.main.asyncAfter(deadline:.now()+2,execute:work)
    }

    func changed() {
        notice = nil
        engine.configure()
        // Moving a slider does not change macOS permissions. Recheck them on
        // activation or on demand, not once per intermediate preference value.
        access.keyboard = engine.keyboard.enabled
        if checkedDock != prefs.value.dock.enabled || checkedKeyboard != prefs.value.keyboard.enabled ||
            checkedImages != prefs.value.requestsImages {
            refresh()
            return
        }
        onStatus?()
    }

    func refresh(retry:Bool = false) {
        if retry {
            notice = nil
            engine.configure()
        }
        login = SMAppService.mainApp.status
        let options = prefs.value
        let replacesSystemDock = engine.replacesSystemDock
        checkedDock = options.dock.enabled
        checkedKeyboard = options.keyboard.enabled
        checkedImages = options.requestsImages
        revision &+= 1
        let token = revision
        // Never block the key filter or the menu on a target's AX response.
        checks.async { [weak self] in
            let result = AccessState.read(for:options,replacesSystemDock:replacesSystemDock)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == token else { return }
                var state = result
                state.keyboard = self.engine.keyboard.enabled
                if options.dock.enabled || options.keyboard.enabled {
                    Diagnostics.current?.record(state.full ? .accessAllowed:state.hasWindowTarget ? .accessLimited:.accessMissing)
                    Diagnostics.current?.record(!options.requestsImages ? .titlesOnly:state.images ? .captureAllowed:.captureMissing)
                }
                self.access = state
                self.onStatus?()
            }
        }
    }

    func togglePause() {
        paused.toggle()
        engine.paused = paused
        changed()
    }

    func setLogin(_ enabled:Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            notice = nil
        } catch {
            notice = AppNotice("Не удалось изменить запуск при входе. Проверьте раздел «Объекты входа».",
                "Could not change login settings. Check Login Items in System Settings.")
        }
        refresh()
    }

    func askControl(_ bundles:[String]? = nil) {
        guard prefs.value.keyboard.enabled || prefs.value.dock.enabled else { return }
        var request: [String:Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true]
        if #available(macOS 27.3, *) {
            let ids = access.requestTargets(for:prefs.value,selected:bundles)
            guard !ids.isEmpty else { return }
            request[Access.PerApp.targetKey()] = ids
        }
        _ = AXIsProcessTrustedWithOptions(request as CFDictionary)
        refresh(retry:true)
        // A request can end up only under "+" in System Settings. Leave an
        // actual system prompt in front when it has already taken focus.
        if AccessState.limitedAccess {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { [weak self] in
                guard let self, self.window?.isKeyWindow == true, NSApp.isActive,
                      !self.prefs.value.onboarded || self.page == .general else { return }
                if let bundles {
                    if bundles.contains(where:{ !Access.allowed($0) }) { self.openPrivacy() }
                } else {
                    let targets = self.access.missingTargets(for:self.prefs.value)
                    if targets.contains(where:{ self.access.readiness($0) != .unavailable }) { self.openPrivacy() }
                }
            }
        }
    }

    func revealDock() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first
        guard let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.dock"),
              Bundle(url:url)?.bundleIdentifier == "com.apple.dock" else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealStageLeft() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func askImages() {
        guard prefs.value.requestsImages, !access.images else { return }
        _ = CGRequestScreenCaptureAccess()
        refresh()
    }

    func openPrivacy(images:Bool = false) {
        let pane = images ? "Privacy_ScreenCapture":"Privacy_Accessibility"
        guard let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    enum ApplicationPurpose { case access, exclude, protect, pin, dockClick(AppDockOptions.Click) }

    func chooseDockFolders() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = tr("Закрепить","Pin")
        panel.beginSheetModal(for:window) { [weak self] result in
            guard let self,result == .OK else { return }
            var bar = self.prefs.appDock
            for url in panel.urls where AppDockTile.isFolder(url) { _ = bar.pinFolder(url) }
            self.prefs.appDock = bar
        }
    }

    func chooseApplication(_ purpose:ApplicationPurpose) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        switch purpose {
        case .access: panel.prompt = tr("Запросить доступ","Request access")
        case .exclude: panel.prompt = tr("Исключить","Exclude")
        case .protect: panel.prompt = tr("Скрыть содержимое","Hide content")
        case .pin: panel.prompt = tr("Закрепить","Pin")
        case .dockClick(let choice):
            panel.message = tr("Для каких приложений использовать действие «\(choice.title)»?",
                               "Which apps should use “\(choice.title)”?")
            panel.prompt = tr("Применить","Apply")
        }
        panel.beginSheetModal(for:window) { [weak self] result in
            guard let self, result == .OK else { return }
            let ids = panel.urls.compactMap { Bundle(url:$0)?.bundleIdentifier }.filter { $0 != Bundle.main.bundleIdentifier }
            guard !ids.isEmpty else { return }
            var value = self.prefs.value
            switch purpose {
            case .access:
                self.askControl(ids)
                return
            case .exclude:
                for id in ids where value.excluded[id] == nil { value.excluded[id] = [.dock,.keyboard] }
            case .protect:
                for id in ids where value.privacy(for:id) == .normal { value.setPrivacy(.private,for:id) }
            case .pin:
                var bar = self.prefs.appDock
                for id in ids { bar.pin(id) }
                self.prefs.appDock = bar
                return
            case .dockClick(let choice):
                self.applyDockClick(choice,to:ids)
                return
            }
            self.prefs.value = value
        }
    }

    func applyDockClick(_ choice:AppDockOptions.Click,to ids:[String]) {
        let valid = AppDockOptions.identifiers(ids)
        let allowed = valid.filter { prefs.value.allowsDockClick($0) }
        var bar = prefs.appDock
        for id in allowed { bar.setClick(choice,for:id) }
        if bar != prefs.appDock { prefs.appDock = bar }
        notice = allowed.count == valid.count ? nil:AppNotice(
            "Пропущены приложения, для которых отключены действия панели.",
            "Skipped apps with Dock actions disabled.")
    }

    func recordShortcut() {
        if recording { stopRecording();return }
        notice = nil
        recording = true
        recorder = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.recording else { return event }
            guard !event.isARepeat else { return nil }
            self.stopRecording()
            if event.keyCode == 53 { return nil }
            let flags = UInt64(event.modifierFlags.rawValue) & Shortcut.mask
            let label = event.keyCode == 50 ? "\u{60}" :
                event.keyCode == 49 ? tr("Пробел","Space") : (event.charactersIgnoringModifiers ?? "").uppercased()
            let choice = Shortcut(key:event.keyCode,modifiers:flags,label:label)
            guard flags != 0, flags & Shortcut.shift == 0 else {
                self.notice = AppNotice("Нужна клавиша с ⌘, ⌥ или ⌃. ⇧ оставлен для обратного шага.",
                    "Use a key with ⌘, ⌥ or ⌃. Shift is reserved for the reverse step.")
                return nil
            }
            guard choice.valid, !event.modifierFlags.contains(.function),
                choice.label.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else {
                self.notice = AppNotice("Эта комбинация зарезервирована. Прежнее сочетание сохранено.",
                    "That combination is reserved. Your previous shortcut is unchanged.")
                return nil
            }
            if ShortcutConflict.unavailable(choice) {
                self.notice = AppNotice("Сочетание занято. Прежнее сохранено.","Shortcut in use. Your previous shortcut is unchanged.")
            } else { self.prefs.value.shortcut = choice }
            return nil
        }
    }

    func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder); self.recorder = nil }
        recording = false
    }
}

enum ShortcutConflict {
    static func appSwitcherUnavailable(_ shortcut:AppShortcut) -> Bool {
        // Command-Tab is intentionally shared with the system. Never
        // register or change a macOS shortcut to enable that mode.
        shortcut == .option && reserved(key:48,flags:UInt32(optionKey))
    }

    static func unavailable(_ choice:Shortcut) -> Bool {
        guard choice.valid else { return true }
        // The default intentionally replaces Next Window while the filter is active.
        if choice.key == 50 && choice.modifiers == Shortcut.command { return false }
        var flags: UInt32 = 0
        if choice.modifiers & Shortcut.command != 0 { flags |= UInt32(cmdKey) }
        if choice.modifiers & Shortcut.option != 0 { flags |= UInt32(optionKey) }
        if choice.modifiers & Shortcut.control != 0 { flags |= UInt32(controlKey) }
        return reserved(key:choice.key,flags:flags)
    }

    private static func reserved(key:UInt16,flags:UInt32) -> Bool {
        var keys: Unmanaged<CFArray>?
        let status = CopySymbolicHotKeys(&keys)
        let system = keys?.takeRetainedValue() as? [[String:Any]] ?? []
        guard status == noErr else { return true }
        for mods in [flags, flags | UInt32(shiftKey)] {
            if system.contains(where:{ row in
                row[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
                row[kHISymbolicHotKeyCode as String] as? UInt16 == key &&
                row[kHISymbolicHotKeyModifiers as String] as? UInt32 == mods
            }) { return true }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature:0x534C4654,id:1)
            let result = RegisterEventHotKey(UInt32(key),mods,id,GetApplicationEventTarget(),
                OptionBits(kEventHotKeyExclusive),&reference)
            guard result == noErr, let reference else { return true }
            UnregisterEventHotKey(reference)
        }
        return false
    }
}
