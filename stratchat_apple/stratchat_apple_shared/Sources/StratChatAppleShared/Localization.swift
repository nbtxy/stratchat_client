import Foundation

public enum AppLanguage: String, CaseIterable, Sendable {
    case system, simplified = "zh-Hans", traditional = "zh-Hant", english = "en"

    static let preferenceKey = "StratChat.Language"
    public static var selected: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .system
    }

    public var title: String {
        switch self {
        case .system: tr("ui.systemDefault")
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "English"
        }
    }

    public var resolved: Self {
        guard self == .system else { return self }
        for tag in Locale.preferredLanguages {
            let language = Locale.Language(identifier: tag)
            switch language.languageCode?.identifier {
            case "zh": return language.script?.identifier == "Hant" ? .traditional : .simplified
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    public static var locale: Locale { Locale(identifier: selected.resolved.rawValue) }
}

private enum Catalog {
    static let bundles: [String: Bundle] = {
        var result = [String: Bundle]()
        for name in Bundle.module.localizations {
            if let url = Bundle.module.url(forResource: name, withExtension: "lproj") {
                result[name.lowercased()] = Bundle(url: url)
            }
        }
        return result
    }()
}

public func tr(_ key: String, _ argument: String? = nil) -> String {
    let language = AppLanguage.selected.resolved.rawValue
    let text = Catalog.bundles[language.lowercased()]?.localizedString(forKey: key, value: nil, table: nil)
        ?? key
    guard let argument else { return text }
    return text.replacingOccurrences(of: "%@", with: argument)
}

func localizedFailure(_ code: String?) -> String {
    let key = "error." + (code ?? "")
    let message = tr(key)
    if message != key { return message }
    return tr(code?.lowercased().contains("network") == true ? "error.network_error" : "error.operation_failed")
}
