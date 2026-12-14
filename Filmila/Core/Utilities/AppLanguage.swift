import SwiftUI

/// In-app language override so `String(localized:)` / `NSLocalizedString` follow Filmila’s setting,
/// not the device system language. The `en.lproj` / `ar.lproj` bundles are used directly.
enum LanguageBundleOverride {
    static let storageKey = "app_preferred_language"

    private static let lock = NSLock()
    static func initialCode(stored: String?, preferred: [String]) -> String {
        if let stored, ["ar", "en"].contains(stored) { return stored }
        for identifier in preferred {
            if let code = Locale(identifier: identifier).language.languageCode?.identifier,
               code == "ar" || code == "en" { return code }
        }
        return "en"
    }

    private static var _code = initialCode(
        stored: UserDefaults.standard.string(forKey: storageKey),
        preferred: Locale.preferredLanguages
    )

    static var activeCode: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _code
        }
        set {
            lock.lock()
            _code = newValue == "ar" ? "ar" : "en"
            lock.unlock()
        }
    }

    static func install() {
        _ = installer
    }

    private static let installer: Void = {
        object_setClass(Bundle.main, FilmilaLanguageBundle.self)
    }()
}

/// `Bundle.main` subclass used only after `object_setClass`. Lookups go to the selected lproj.
final class FilmilaLanguageBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        let code = LanguageBundleOverride.activeCode
        if let path = path(forResource: code, ofType: "lproj"),
           let languageBundle = Bundle(path: path) {
            return languageBundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// Observable source of truth for in-app locale and layout direction.
@MainActor
final class AppLanguageController: ObservableObject {
    static let shared = AppLanguageController()

    @Published private(set) var code: String

    var locale: Locale { Locale(identifier: code) }
    var layoutDirection: LayoutDirection { code == "ar" ? .rightToLeft : .leftToRight }
    var prefersArabic: Bool { code == "ar" }

    private init() {
        LanguageBundleOverride.install()
        code = LanguageBundleOverride.activeCode
    }

    func localized(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return NSLocalizedString(key, comment: "") }
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func select(_ raw: String) {
        let normalized = raw == "ar" ? "ar" : "en"
        guard normalized != code else { return }
        UserDefaults.standard.set(normalized, forKey: LanguageBundleOverride.storageKey)
        LanguageBundleOverride.activeCode = normalized
        code = normalized
    }
}

enum AppLanguage {
    static let storageKey = LanguageBundleOverride.storageKey

    static var preferredCode: String {
        LanguageBundleOverride.activeCode
    }

    static var prefersArabic: Bool {
        preferredCode == "ar"
    }

    static var locale: Locale {
        Locale(identifier: preferredCode)
    }

    static var layoutDirection: LayoutDirection {
        prefersArabic ? .rightToLeft : .leftToRight
    }
}

struct GuestLanguagePicker: View {
    @ObservedObject private var language = AppLanguageController.shared

    var body: some View {
        Picker(language.localized("profile_language"), selection: Binding(
            get: { language.code }, set: { language.select($0) }
        )) {
            Text("العربية").tag("ar")
            Text("English").tag("en")
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
        .tint(FilmilaColors.textPrimary)
    }
}
