import Foundation

/// Port of `HtmlEntities.kt` — decodes what PHP's htmlspecialchars(ENT_QUOTES) leaves behind.
enum HtmlEntities {
    static func decode(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
    }
}

/// Port of `SearchText.kt`. Punctuation in the text is optional, punctuation in the query is
/// required; case is ignored and apostrophe variants are treated as one character.
enum SearchText {
    private static let apostrophes: Set<Character> = ["'", "’", "‘", "ʼ", "`", "´"]

    static func prepareQuery(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func matches(_ text: String, _ query: String) -> Bool {
        if query.isEmpty { return true }
        if text.isEmpty { return false }
        // Fold case and apostrophes once per string, not once per compared character.
        let t = fold(text)
        let q = fold(query)
        if t.count < q.count && !t.contains(where: isSkippable) { return false }
        for start in 0..<t.count where t[start] == q[0] && matchesAt(t, start, q) { return true }
        return false
    }

    private static func fold(_ s: String) -> [Character] {
        s.lowercased().map { apostrophes.contains($0) ? "'" : $0 }
    }

    private static func matchesAt(_ text: [Character], _ start: Int, _ query: [Character]) -> Bool {
        var qi = 0
        var ti = start
        while qi < query.count {
            if ti >= text.count { return false }
            if query[qi] == text[ti] {
                qi += 1; ti += 1
            } else if isSkippable(text[ti]) {
                ti += 1
            } else {
                return false
            }
        }
        return true
    }

    private static func isSkippable(_ c: Character) -> Bool {
        !(c.isLetter || c.isNumber) && !c.isWhitespace
    }
}

/// Port of `ArtistUtils.kt` — client-side splitting of the free-text artist field.
enum ArtistUtils {
    private static let andWords: [String: String] = [
        "en": "and", "fr": "et", "de": "und", "it": "e", "es": "y", "rm": "e",
        "ru": "и", "zh": "和", "ja": "と", "hi": "और", "mn": "ба",
    ]

    private static let splitRegex: NSRegularExpression = {
        let words = Array(Set(andWords.values)).sorted()
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern = "\\s*,\\s*|\\s*&amp;\\s*|\\s*&\\s*|\\s+feat\\.?\\s+|\\s+ft\\.?\\s+|\\s+featuring\\s+|\\s+vs\\.?\\s+|\\s+x\\s+|\\s+(?:\(words))\\s+"
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    static func fixEntities(_ raw: String, lang: String) -> String {
        raw.replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&amp;", with: andWord(lang))
    }

    static func andWord(_ lang: String) -> String {
        andWords[String(lang.prefix(2)).lowercased()] ?? "and"
    }

    static func splitArtistNames(_ raw: String?) -> [String] {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let ns = raw as NSString
        var parts: [String] = []
        var last = 0
        for m in splitRegex.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        parts.append(ns.substring(from: last))
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func trackBelongsToArtist(_ trackArtist: String, _ artistName: String, lang: String) -> Bool {
        let target = artistName.trimmingCharacters(in: .whitespaces).lowercased()
        return splitArtistNames(fixEntities(trackArtist, lang: lang)).contains { $0.lowercased() == target }
    }
}

func formatTime(_ ms: Int) -> String {
    let total = max(0, ms / 1000)
    return String(format: "%d:%02d", total / 60, total % 60)
}

func formatSpeed(_ speed: Float) -> String {
    let trimmed = speed == Float(Int(speed)) ? String(Int(speed)) : String(speed)
    return "\(trimmed)x"
}

let playbackSpeeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
