import AppKit
import SwiftUI

func tr(_ ru: String, _ en: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("ru") ? ru : en
}

final class Preferences: ObservableObject {
    static let key = "StageLeft.preferences.1"
    private let defaults: UserDefaults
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
