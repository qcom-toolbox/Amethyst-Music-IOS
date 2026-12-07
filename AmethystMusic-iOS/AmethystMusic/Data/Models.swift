import Foundation

/// Port of `Track.kt`. Decoded leniently from the backend's JSON (ints may arrive as strings,
/// nulls are common) and re-encoded in the same shape for the offline index.
struct Track: Identifiable, Hashable, Codable {
    var id: Int
    var filename: String
    var title: String
    var artist: String
    var cover: String
    var genre: String
    var playCount: Int
    var duration: Int
    var uploaderId: Int
    var albumId: Int?
    var album: String?

    /// Genre a track falls back to when the server sends it without one. It's a real value
    /// the backend's own `genres` table uses, displayed via "genre_other" where it matters.
    static let untaggedGenre = "Autre"

    enum CodingKeys: String, CodingKey {
        case id, filename, title, artist, cover, genre, duration, album
        case playCount = "play_count"
        case uploaderId = "uploader_id"
        case albumId = "album_id"
    }

    init(id: Int, filename: String, title: String, artist: String, cover: String, genre: String,
         playCount: Int, duration: Int, uploaderId: Int, albumId: Int?, album: String?) {
        self.id = id; self.filename = filename; self.title = title; self.artist = artist
        self.cover = cover; self.genre = genre; self.playCount = playCount; self.duration = duration
        self.uploaderId = uploaderId; self.albumId = albumId; self.album = album
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientInt(.id) ?? 0
        filename = c.lenientString(.filename) ?? ""
        title = HtmlEntities.decode(c.lenientString(.title) ?? "").nonBlank ?? "Unknown"
        artist = HtmlEntities.decode(c.lenientString(.artist) ?? "").nonBlank ?? "Unknown"
        cover = (c.lenientString(.cover) ?? "").nonBlank ?? "default.png"
        genre = HtmlEntities.decode(c.lenientString(.genre) ?? "").nonBlank ?? Track.untaggedGenre
        playCount = c.lenientInt(.playCount) ?? 0
        duration = c.lenientInt(.duration) ?? 0
        uploaderId = c.lenientInt(.uploaderId) ?? 0
        albumId = c.lenientInt(.albumId)
        album = c.lenientString(.album).map(HtmlEntities.decode)?.nonBlank
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(filename, forKey: .filename)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encode(cover, forKey: .cover)
        try c.encode(genre, forKey: .genre)
        try c.encode(playCount, forKey: .playCount)
        try c.encode(duration, forKey: .duration)
        try c.encode(uploaderId, forKey: .uploaderId)
        try c.encode(albumId, forKey: .albumId)
        try c.encode(album, forKey: .album)
    }

    var fileExtension: String {
        let ext = (filename as NSString).pathExtension
        return ext.isEmpty ? "mp3" : ext
    }

    var coverExtension: String {
        let ext = (cover as NSString).pathExtension
        return ext.isEmpty ? "png" : ext
    }
}

/// Port of `Playlist` (in `Track.kt`).
struct Playlist: Identifiable, Hashable, Decodable {
    var id: Int
    var name: String
    var songIds: [Int]
    var creatorName: String
    var isPublic: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, creator, username
        case songIds = "song_ids"
        case isPublic = "is_public"
    }

    init(id: Int, name: String, songIds: [Int], creatorName: String, isPublic: Bool) {
        self.id = id; self.name = name; self.songIds = songIds; self.creatorName = creatorName; self.isPublic = isPublic
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientInt(.id) ?? 0
        name = HtmlEntities.decode(c.lenientString(.name) ?? "")
        songIds = (c.lenientString(.songIds) ?? "")
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let creator = c.lenientString(.creator)?.nonBlank ?? c.lenientString(.username) ?? ""
        creatorName = HtmlEntities.decode(creator)
        // MySQL returns TINYINT(1) as an integer over JSON, not a JSON boolean.
        isPublic = c.lenientBool(.isPublic) ?? true
    }
}

/// Derived client-side by grouping tracks that share `Track.album`.
struct AlbumSummary: Hashable, Identifiable {
    var name: String
    var trackCount: Int
    var coverTrack: Track
    var id: String { name }
}

/// Derived client-side by grouping tracks whose (possibly multi-name) artist field includes this name.
struct ArtistSummary: Hashable, Identifiable {
    var name: String
    var trackCount: Int
    var coverTrack: Track
    var id: String { name }
}

/// The user's taste profile from action=user_affinity.
struct UserAffinity {
    var genre: [String: Double]
    var artist: [String: Double]
    var album: [Int: Double]

    static let empty = UserAffinity(genre: [:], artist: [:], album: [:])

    static func from(json: [String: Any]) -> UserAffinity {
        func doubles(_ any: Any?) -> [String: Double] {
            guard let dict = any as? [String: Any] else { return [:] }
            var out: [String: Double] = [:]
            for (k, v) in dict {
                if let d = v as? Double { out[k] = d }
                else if let n = v as? NSNumber { out[k] = n.doubleValue }
                else if let s = v as? String, let d = Double(s) { out[k] = d }
            }
            return out
        }
        var album: [Int: Double] = [:]
        for (k, v) in doubles(json["album"]) { if let i = Int(k) { album[i] = v } }
        return UserAffinity(genre: doubles(json["genre"]), artist: doubles(json["artist"]), album: album)
    }
}

struct LyricLine: Hashable {
    var timeMs: Int
    var text: String
}

struct ArtistBio {
    var extract: String
    var pageUrl: String
}

enum SortOrder: String, CaseIterable {
    case popularity, titleAsc, artistAsc, dateUploadDesc, dateUploadAsc
}

/// Which kind of result the search shows — the scope chips under the search bar.
enum SearchScope: String, CaseIterable, Hashable {
    case all, songs, artists, albums, playlists

    var labelKey: String {
        switch self {
        case .all: return "search_scope_all"
        case .songs: return "search_songs_header"
        case .artists: return "search_artists_header"
        case .albums: return "search_albums_header"
        case .playlists: return "tab_playlists"
        }
    }
}

enum AppScreen {
    /// Saved credentials are being used to sign in: a launch screen instead of the login form.
    case launching
    case setup, login, main
}

// MARK: - Lenient decoding helpers

extension KeyedDecodingContainer {
    func lenientInt(_ key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s.trimmingCharacters(in: .whitespaces)) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b ? 1 : 0 }
        return nil
    }

    func lenientString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }

    func lenientBool(_ key: Key) -> Bool? {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = lenientInt(key) { return i == 1 }
        return nil
    }
}

extension String {
    /// nil when blank, mirroring Kotlin's `ifBlank { … }` idiom.
    var nonBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}

struct PurpleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
