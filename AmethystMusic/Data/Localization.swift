import Foundation

/// In-app language switching, matching the Android app's per-app locale picker. Strings come
/// from `<code>.lproj/Localizable.strings` (converted from the Android `values-*` resources);
/// an empty language means "follow the system".
enum L10n {
    static let supported: [(code: String, key: String)] = [
        ("en", "language_english"), ("fr", "language_french"), ("de", "language_german"),
        ("it", "language_italian"), ("es", "language_spanish"), ("rm", "language_romansh"),
        ("ru", "language_russian"), ("zh", "language_chinese"), ("ja", "language_japanese"),
        ("hi", "language_hindi"), ("mn", "language_mongolian"),
    ]

    private static var bundle: Bundle = .main
    private static let englishBundle: Bundle = {
        Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }()
    private(set) static var effectiveCode: String = "en"

    static func apply(language: String) {
        let code: String
        if language.isEmpty {
            let preferred = Locale.preferredLanguages.first ?? "en"
            let prefix = String(preferred.prefix(2)).lowercased()
            code = supported.contains { $0.code == prefix } ? prefix : "en"
        } else {
            code = language
        }
        effectiveCode = code
        bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? englishBundle
    }

    static func string(_ key: String) -> String {
        let missing = "\u{0}missing"
        let value = bundle.localizedString(forKey: key, value: missing, table: nil)
        if value != missing { return value }
        let en = englishBundle.localizedString(forKey: key, value: missing, table: nil)
        return en != missing ? en : key
    }
}

/// Shorthand used by every view: `tr("tab_home")`, `tr("tracks_count", 4)`.
func tr(_ key: String, _ args: CVarArg...) -> String {
    let format = L10n.string(key)
    return args.isEmpty ? format : String(format: format, arguments: args)
}
