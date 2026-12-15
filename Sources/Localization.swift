import Foundation

enum AppLanguage: String, CaseIterable {
    case system, chinese = "zh-Hans", english = "en", french = "fr", japanese = "ja", german = "de", spanish = "es"

    static let preferenceKey = "interfaceLanguage"

    static var saved: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    func title(in ui: InterfaceText) -> String {
        switch self {
        case .system: ui("language.system")
        case .chinese: "简体中文"
        case .english: "English"
        case .french: "Français"
        case .japanese: "日本語"
        case .german: "Deutsch"
        case .spanish: "Español"
        }
    }
}

// Resolve one native .lproj bundle per selection. Never override AppleLanguages
// or recreate the workspace, even while a queue is running.
struct InterfaceText {
    private let bundle: Bundle
    let locale: Locale

    init(_ language: AppLanguage, resources: Bundle = .main) {
        if language != .system,
           let url = resources.url(forResource: language.rawValue, withExtension: "lproj"),
           let localized = Bundle(url: url) {
            bundle = localized
            locale = Locale(identifier: language.rawValue)
        } else {
            bundle = resources
            locale = .autoupdatingCurrent
        }
    }

    func callAsFunction(_ key: String, _ arguments: String...) -> String {
        format(key, arguments)
    }

    func format(_ key: String, _ arguments: [String]) -> String {
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? template : String(format: template, locale: locale, arguments: arguments)
    }
}

// Keep app errors translatable after a language change. Never interpret
// subprocess diagnostics or system messages as format strings.
struct ToolError: LocalizedError {
    private let key: String?
    private let arguments: [String]

    init(_ key: String, _ arguments: String...) {
        self.key = key
        self.arguments = arguments
    }

    init(verbatim: String) {
        key = nil
        arguments = [verbatim]
    }

    init(_ error: Error) {
        self = error as? ToolError ?? ToolError(verbatim: error.localizedDescription)
    }

    func message(in ui: InterfaceText) -> String {
        guard let key else { return arguments[0] }
        return ui.format(key, arguments)
    }

    var errorDescription: String? { message(in: InterfaceText(.saved)) }
}
