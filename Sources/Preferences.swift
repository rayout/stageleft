import AppKit
import SwiftUI
import os

enum InterfaceLanguage: String, CaseIterable {
    case system, en, ru

    func resolved(preferred:[String] = Locale.preferredLanguages) -> Self {
        guard self == .system else { return self }
        for identifier in preferred {
            let code = Locale.Language(identifier:identifier).languageCode?.identifier
            if code == "en" { return .en }
            if code == "ru" { return .ru }
        }
        return .en
    }

    var title: String {
        switch self {
        case .system: return tr("Как в macOS","Use macOS language")
        case .en: return "English"
        case .ru: return "Русский"
        }
    }

    // The AX queue also reads translated window labels. Publish just the
    // resolved language, without consulting defaults on every lookup.
    private static let active = OSAllocatedUnfairLock(initialState:Self.system.resolved())
    static var current: Self { active.withLock { $0 } }
    static var locale: Locale {
        let code = current.rawValue
        let locale = Locale.autoupdatingCurrent
        return locale.language.languageCode?.identifier == code ? locale : Locale(identifier:code)
    }

    fileprivate func apply() {
        let next = resolved()
        Self.active.withLock { $0 = next }
    }
}

func tr(_ ru: String, _ en: String) -> String {
    InterfaceLanguage.current == .ru ? ru : en
}

// A warning can remain visible while the user changes languages.
struct AppNotice: CustomStringConvertible {
    let ru: String
    let en: String
    init(_ ru:String,_ en:String) { self.ru = ru; self.en = en }
    var description: String { tr(ru,en) }
}

final class Preferences: ObservableObject {
    static let key = "StageLeft.preferences.1"
    static let languageKey = "interfaceLanguage"
    static let dockKey = "StageLeft.appDock.1"
    let defaults: UserDefaults
    var changed: (() -> Void)?
    var languageChanged: (() -> Void)?
    var dockChanged: ((AppDockOptions) -> Void)?
    // Ordering a shortcut must not reset the keyboard filter or preview cache.
    @Published var appDock: AppDockOptions {
        didSet {
            guard oldValue != appDock else { return }
            if let data = try? JSONEncoder().encode(appDock) { defaults.set(data,forKey:Self.dockKey) }
            dockChanged?(oldValue)
        }
    }
    // Keep language independent of the window switcher's options. Switching
    // languages must not restart event monitors or clear cached previews.
    @Published var language: InterfaceLanguage {
        didSet {
            guard language != oldValue else { return }
            if language == .system { defaults.removeObject(forKey:Self.languageKey) }
            else { defaults.set(language.rawValue,forKey:Self.languageKey) }
            language.apply()
            languageChanged?()
        }
    }
    @Published var value: Options {
        didSet {
            guard oldValue != value else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data,forKey:Self.key) }
            changed?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var bar = defaults.data(forKey:Self.dockKey).flatMap {
            try? JSONDecoder().decode(AppDockOptions.self,from:$0)
        } ?? AppDockOptions()
        bar.normalize()
        appDock = bar
        language = InterfaceLanguage(rawValue:defaults.string(forKey:Self.languageKey) ?? "") ?? .system
        var stored = defaults.data(forKey:Self.key).flatMap { try? JSONDecoder().decode(Options.self,from:$0) } ?? Options()
        stored.normalize()
        value = stored
        language.apply()
    }

    func refreshSystemLanguage() {
        guard language == .system, language.resolved() != InterfaceLanguage.current else { return }
        objectWillChange.send()
        language.apply()
        languageChanged?()
    }
}

extension AppShortcut {
    var title: String { self == .off ? tr("Выкл.","Off") : symbol + "Tab" }

    var hint: String {
        switch self {
        case .off:
            return tr("⌘Tab переключает приложения средствами macOS.",
                      "macOS handles ⌘Tab.")
        case .option:
            return tr("Удерживайте ⌥. Для выбора окна нажмите \u{60}, ⌘\u{60} или ↓. ⌘Tab остаётся у macOS.",
                      "Hold ⌥. Press \u{60}, ⌘\u{60} or ↓ to pick a window. macOS keeps ⌘Tab.")
        case .command:
            return tr("Заменяет системный ⌘Tab. Удерживайте ⌘ и нажмите \u{60} или ↓ для выбора окна. Пауза вернёт системный ⌘Tab.",
                      "Replaces the macOS switcher. Hold ⌘ and press \u{60} or ↓ to pick a window. Pause to restore ⌘Tab.")
        }
    }
}

extension Invocation {
    var title: String { self == .dock ? "Dock" : tr("Клавиатура","Keyboard") }
}

extension Presentation {
    var title: String {
        switch self {
        case .strip: return tr("Лента","Strip")
        case .grid: return tr("Сетка","Grid")
        case .fan: return tr("Веер","Fan")
        case .stack: return tr("Стопка","Stack")
        case .list: return tr("Список","List")
        case .auto: return tr("Авто","Auto")
        }
    }
}
