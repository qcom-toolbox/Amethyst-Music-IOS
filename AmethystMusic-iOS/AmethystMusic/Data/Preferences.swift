import Foundation
import Security

/// Port of `ServerPreferences.kt` + `SessionPersistence.kt`. Plain settings live in
/// UserDefaults; the saved password goes in the Keychain instead of plain preferences.
final class Preferences {
    private let d = UserDefaults.standard

    var serverUrl: String? {
        get { d.string(forKey: "server_url")?.nonBlank }
        set { d.set(newValue.map(Preferences.normalizeServerUrl), forKey: "server_url") }
    }
    var savedUsername: String? {
        get { d.string(forKey: "username") }
        set { d.set(newValue, forKey: "username") }
    }
    var isAdmin: Bool {
        get { d.bool(forKey: "is_admin") }
        set { d.set(newValue, forKey: "is_admin") }
    }
    var adminModeEnabled: Bool {
        get { d.bool(forKey: "admin_mode_enabled") }
        set { d.set(newValue, forKey: "admin_mode_enabled") }
    }
    var artistLinksEnabled: Bool {
        get { d.object(forKey: "artist_links_enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "artist_links_enabled") }
    }
    var artistLinksInListsEnabled: Bool {
        get { d.object(forKey: "artist_links_in_lists_enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "artist_links_in_lists_enabled") }
    }
    var backgroundColor: UInt32 {
        get { (d.object(forKey: "bg_color") as? NSNumber)?.uint32Value ?? 0xFF0F0C1D }
        set { d.set(NSNumber(value: newValue), forKey: "bg_color") }
    }
    var useHarmony: Bool {
        get { d.object(forKey: "use_harmony") as? Bool ?? false }
        set { d.set(newValue, forKey: "use_harmony") }
    }
    var dynamicThemeEnabled: Bool {
        get { d.bool(forKey: "dynamic_theme_enabled") }
        set { d.set(newValue, forKey: "dynamic_theme_enabled") }
    }
    var dynamicThemeFullPlayerOnly: Bool {
        get { d.bool(forKey: "dynamic_theme_full_player_only") }
        set { d.set(newValue, forKey: "dynamic_theme_full_player_only") }
    }
    /// Blurred album-cover background behind the full-screen lyrics (on by default).
    var lyricsBlurBackground: Bool {
        get { d.object(forKey: "lyrics_blur_background") as? Bool ?? true }
        set { d.set(newValue, forKey: "lyrics_blur_background") }
    }
    /// 0 left, 1 centre (default, like Android), 2 right, 3 justified.
    var lyricsAlignment: Int {
        get { d.object(forKey: "lyrics_alignment") as? Int ?? 1 }
        set { d.set(newValue, forKey: "lyrics_alignment") }
    }
    var dynamicFallbackColor: UInt32 {
        get { (d.object(forKey: "dynamic_fallback_color") as? NSNumber)?.uint32Value ?? 0xFF0F0C1D }
        set { d.set(NSNumber(value: newValue), forKey: "dynamic_fallback_color") }
    }
    var dynamicFallbackHarmony: Bool {
        get { d.object(forKey: "dynamic_fallback_harmony") as? Bool ?? true }
        set { d.set(newValue, forKey: "dynamic_fallback_harmony") }
    }
    var defaultPlaybackSpeed: Float {
        get { d.object(forKey: "default_playback_speed") as? Float ?? 1 }
        set { d.set(newValue, forKey: "default_playback_speed") }
    }
    /// Empty string means "no explicit choice" — follow the system locale.
    var language: String {
        get { d.string(forKey: "language") ?? "" }
        set { d.set(newValue, forKey: "language") }
    }
    var ignoredGenres: Set<String> {
        get { Set(d.stringArray(forKey: "ignored_genres") ?? []) }
        set { d.set(Array(newValue), forKey: "ignored_genres") }
    }
    var recentGenrePlays: [String: Int] {
        get { d.dictionary(forKey: "genre_plays") as? [String: Int] ?? [:] }
        set { d.set(newValue, forKey: "genre_plays") }
    }

    func recordGenrePlay(_ genre: String) {
        var current = recentGenrePlays
        current[genre, default: 0] += 1
        recentGenrePlays = current
    }

    var hasServer: Bool { serverUrl != nil }

    // MARK: Credentials (Keychain)

    var savedPassword: String? {
        get { Keychain.get("password") }
        set { if let newValue { Keychain.set(newValue, for: "password") } else { Keychain.delete("password") } }
    }

    func saveCredentials(username: String, password: String) {
        savedUsername = username
        savedPassword = password
    }

    func clearCredentials() {
        savedUsername = nil
        savedPassword = nil
    }

    static func normalizeServerUrl(_ raw: String) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") { url = "https://" + url }
        while url.hasSuffix("/") { url.removeLast() }
        return url
    }
}

enum Keychain {
    private static let service = "com.amethyst-music.ios"

    static func set(_ value: String, for key: String) {
        delete(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
