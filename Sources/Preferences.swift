import AppKit
import SwiftUI

func tr(_ ru: String, _ en: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("ru") ? ru : en
}

final class Preferences: ObservableObject {
    static let key = "StageLeft.preferences.1"
    let defaults: UserDefaults
    var changed: (() -> Void)?
    @Published var value: Options {
        didSet {
            guard oldValue != value else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data,forKey:Self.key) }
            changed?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var stored = defaults.data(forKey:Self.key).flatMap { try? JSONDecoder().decode(Options.self,from:$0) } ?? Options()
        stored.normalize()
        value = stored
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
        }
    }
}
