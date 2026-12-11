import AppKit

func L(_ cs: String, _ en: String) -> String {
    Preferences.interfaceLanguage == "cs" ? cs : en
}

/// Czech has three count forms: 1 znak, 2-4 znaky, 5+ znaků.
func plural(_ count: Int, cs: (String, String, String), en: (String, String)) -> String {
    if Preferences.interfaceLanguage == "cs" { return "\(count) " + (count == 1 ? cs.0 : (2...4).contains(count) ? cs.1 : cs.2) }
    return "\(count) " + (count == 1 ? en.0 : en.1)
}

enum Preferences {
    static var history: Bool {
        get { UserDefaults.standard.bool(forKey: "versionHistory") }
        set { UserDefaults.standard.set(newValue, forKey: "versionHistory") }
    }
    static var interfaceLanguage: String {
        let language = UserDefaults.standard.string(forKey: "language") ?? Locale.preferredLanguages.first ?? "en"
        return language.hasPrefix("cs") ? "cs" : "en"
    }
    static var interfaceLocale: Locale { Locale(identifier: interfaceLanguage) }
    static var restore: Bool {
        get { UserDefaults.standard.object(forKey: "restore") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "restore") }
    }
    static var autoUpdate: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdate") }
    }
    /// Download and verify updates in the background and install them at the next quit, without asking.
    static var autoInstallUpdates: Bool {
        get { UserDefaults.standard.bool(forKey: "autoInstallUpdates") }
        set { UserDefaults.standard.set(newValue, forKey: "autoInstallUpdates") }
    }
    static var lastUpdateCheck: Date? {
        get { UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastUpdateCheck") }
    }
    /// Ctrl+C, Ctrl+S and similar in the editor; off restores the macOS Ctrl text keys such as Ctrl+A.
    static var windowsShortcuts: Bool {
        get { UserDefaults.standard.object(forKey: "windowsShortcuts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "windowsShortcuts") }
    }
    static var wrap: Bool {
        get { UserDefaults.standard.object(forKey: "wrap") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "wrap") }
    }
    static var fontSize: CGFloat {
        get { let size = UserDefaults.standard.double(forKey: "fontSize"); return size == 0 ? 14 : size }
        set { UserDefaults.standard.set(min(48, max(8, newValue)), forKey: "fontSize") }
    }
    static var font: NSFont {
        let name = UserDefaults.standard.string(forKey: "fontName") ?? ""
        return NSFont(name: name, size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
    /// The system monospaced font has a private name such as ".SF NS Mono Light".
    static var fontLabel: String {
        let font = self.font
        if font.fontName.hasPrefix(".") { return L("Systémové neproporcionální", "System monospaced") }
        return font.displayName ?? font.fontName
    }
    static func applyAppearance() {
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
