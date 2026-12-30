import Foundation

/// English first, German on top. Both texts stand next to each other in the code: `L("Upload", "Hochladen")`.
public enum Language: String, CaseIterable, Sendable {
    case system, en, de

    public var title: String {
        switch self {
        case .system: L("Same as macOS", "Wie macOS")
        case .en: "English"
        case .de: "Deutsch"
        }
    }

    /// The app and the MCP part share this setting, so Claude's questions follow the choice in the app.
    public static var choice: Language {
        get { UserDefaults.standard.string(forKey: "language").flatMap(Language.init) ?? .system }
        set {
            UserDefaults.standard.set(newValue == .system ? nil : newValue.rawValue, forKey: "language")
            // The parts of the menus that macOS writes itself. They follow at the next start.
            UserDefaults.standard.set(newValue == .system ? nil : [newValue.rawValue], forKey: "AppleLanguages")
        }
    }

    public static var isGerman: Bool {
        if let test { return test == "de" }
        let choice = choice
        return choice == .system ? UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first?.hasPrefix("de") == true : choice == .de
    }

    /// For checks and pictures.
    nonisolated(unsafe) public static var test = ProcessInfo.processInfo.environment["FTPTOOL_LANG"]
}

public func L(_ english: @autoclosure () -> String, _ german: @autoclosure () -> String) -> String {
    Language.isGerman ? german() : english()
}

/// "1 file", "3 files".
public func L(_ number: Int, _ english: (String, String), _ german: (String, String)) -> String {
    let words = Language.isGerman ? german : english
    return "\(number) \(number == 1 ? words.0 : words.1)"
}
