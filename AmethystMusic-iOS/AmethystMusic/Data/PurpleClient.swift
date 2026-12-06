import Foundation

/// Port of `PurpleClient.kt` — talks to the Purple Music / Amethyst Music `api.php` backend.
/// Cookies are handled by URLSession's shared cookie storage (persisted by iOS between launches),
/// replacing the Android PersistentCookieJar.
final class PurpleClient: NSObject, URLSessionDelegate {
    private(set) var baseUrl: String
    private var username: String?
    private var password: String?
    private(set) lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Fallback if index.php is unreachable or the genres table is empty.
    static let defaultGenres = ["Autre", "Phonk/Funk", "Rap", "Pop", "Rock", "Electro",
                                "Hyperpop", "Nightcore", "Qualité inférieure"]

    init(baseUrl: String) {
        self.baseUrl = Preferences.normalizeServerUrl(baseUrl)
    }

    func setCredentials(_ user: String?, _ pass: String?) {
        username = user
        password = pass
    }

    var host: String? { URL(string: baseUrl)?.host }

    func clearSession() {
        guard let url = URL(string: baseUrl), let cookies = HTTPCookieStorage.shared.cookies(for: url) else { return }
        cookies.forEach(HTTPCookieStorage.shared.deleteCookie)
    }

    func hasValidSession() -> Bool {
        guard let url = URL(string: baseUrl) else { return false }
        return !(HTTPCookieStorage.shared.cookies(for: url) ?? []).isEmpty
    }

    // Self-signed certificate support: trust whatever certificate the configured server presents
    // (the Android build allowed bypassing HTTPS errors for self-hosted backends).
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           challenge.protectionSpace.host == host,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    // MARK: URLs

    private func apiUrl(_ action: String, extra: [URLQueryItem] = []) -> URL {
        var comps = URLComponents(string: "\(baseUrl)/api.php")!
        comps.queryItems = [URLQueryItem(name: "action", value: action)] + extra
        return comps.url!
    }

    func musicUrl(_ trackId: Int) -> URL { apiUrl("stream", extra: [URLQueryItem(name: "q", value: String(trackId))]) }
    func coverUrl(_ trackId: Int) -> URL { apiUrl("cover", extra: [URLQueryItem(name: "q", value: String(trackId))]) }

    /// Downloads a stream URL to a temporary file named after the detected audio format, so
    /// AVFoundation can identify it from the extension. Goes through `session` (cookies,
    /// self-signed certificate trust), unlike AVPlayer's own loader.
    func downloadStream(_ url: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        let (tmp, response) = try await session.download(for: req, delegate: nil)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tmp)
            throw PurpleError("HTTP \(http.statusCode)")
        }
        let ext = Self.audioExtension(file: tmp, mime: response.mimeType)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("stream-\(UUID().uuidString)").appendingPathExtension(ext)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Sniffs the first bytes; the server labels everything audio/mpeg whatever the file is.
    static func audioExtension(file: URL, mime: String?) -> String {
        let head = (try? FileHandle(forReadingFrom: file)).flatMap { h -> Data? in
            defer { try? h.close() }
            return h.readData(ofLength: 12)
        } ?? Data()
        let b = [UInt8](head)
        func ascii(_ r: Range<Int>) -> String { b.count >= r.upperBound ? String(decoding: b[r], as: UTF8.self) : "" }
        if ascii(0..<4) == "fLaC" { return "flac" }
        if ascii(0..<4) == "RIFF" && ascii(8..<12) == "WAVE" { return "wav" }
        if ascii(0..<4) == "OggS" { return "ogg" }
        if ascii(4..<8) == "ftyp" { return "m4a" }
        if ascii(0..<3) == "ID3" || (b.count >= 2 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) { return "mp3" }
        switch mime?.lowercased() {
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/mp4", "audio/x-m4a", "audio/aac": return "m4a"
        default: return "mp3"
        }
    }

    // MARK: Requests

    private static func formEncode(_ params: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&").data(using: .utf8)!
    }

    private func post(_ action: String, _ params: [String: String] = [:]) async throws -> Data {
        var all = params.map { ($0.key, $0.value) }
        if let username { all.append(("username", username)) }
        if let password { all.append(("password", password)) }
        var req = URLRequest(url: apiUrl(action))
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode(all)
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PurpleError("HTTP \(http.statusCode)")
        }
        if data.isEmpty { throw PurpleError("Empty response") }
        return data
    }

    private func object(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PurpleError("Invalid response")
        }
        return obj
    }

    /// Throws if the server answered `{"status":"error", ...}`.
    private func checkStatus(_ data: Data, fallback: String) throws {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if (obj["status"] as? String) == "error" {
            throw PurpleError((obj["message"] as? String) ?? fallback)
        }
    }

    private static func flag(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.intValue == 1 }
        if let s = any as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    func validateServer() async throws -> String {
        if let data = try? await post("list"),
           let text = String(data: data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") {
            return "Amethyst Music"
        }
        throw PurpleError("Serveur Amethyst non détecté")
    }

    /// Returns whether the user is an admin.
    func login(_ user: String, _ pass: String) async throws -> Bool {
        let data = try await post("login", ["username": user, "password": pass])
        let json = try object(data)
        if (json["status"] as? String) == "error" {
            throw PurpleError((json["message"] as? String) ?? "Login failed")
        }
        return Self.flag(json["is_admin"])
    }

    func register(_ user: String, _ pass: String) async throws {
        let data = try await post("register", ["username": user, "password": pass])
        let json = try object(data)
        if (json["status"] as? String) == "error" {
            throw PurpleError((json["message"] as? String) ?? "Registration failed")
        }
    }

    func fetchTracks() async throws -> [Track] {
        try JSONDecoder().decode([Track].self, from: try await post("list"))
    }

    func incrementPlay(_ trackId: Int) async {
        _ = try? await post("increment_play", ["track_id": String(trackId)])
    }

    func fetchRecommendations(limit: Int = 15) async throws -> [Track] {
        try JSONDecoder().decode([Track].self, from: try await post("recommend", ["limit": String(limit)]))
    }

    func fetchHistory(limit: Int = 100) async throws -> [Track] {
        let data = try await post("history", ["limit": String(limit)])
        if let text = String(data: data, encoding: .utf8), text.trimmingCharacters(in: .whitespaces).hasPrefix("{") {
            let json = try object(data)
            throw PurpleError((json["message"] as? String) ?? "Failed to load history")
        }
        return try JSONDecoder().decode([Track].self, from: data)
    }

    func fetchUserAffinity() async throws -> UserAffinity {
        UserAffinity.from(json: try object(try await post("user_affinity")))
    }

    /// api.php has no genres endpoint; index.php renders the admin-managed genres as
    /// `<select name="genre">` options once logged in through its own form.
    func fetchGenres() async -> [String] {
        guard let username, let password else { return Self.defaultGenres }
        var req = URLRequest(url: URL(string: "\(baseUrl)/index.php")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode([("username", username), ("password", password), ("login", "1")])
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) else { return Self.defaultGenres }
            let parsed = Self.parseGenres(html)
            return parsed.isEmpty ? Self.defaultGenres : parsed
        } catch {
            return Self.defaultGenres
        }
    }

    private static func parseGenres(_ html: String) -> [String] {
        let ns = html as NSString
        guard let select = try? NSRegularExpression(pattern: "<select name=\"genre\">(.*?)</select>", options: [.dotMatchesLineSeparators]),
              let m = select.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return [] }
        let body = ns.substring(with: m.range(at: 1))
        let option = try! NSRegularExpression(pattern: "<option value=\"([^\"]*)\">")
        let bns = body as NSString
        return option.matches(in: body, range: NSRange(location: 0, length: bns.length))
            .map { HtmlEntities.decode(bns.substring(with: $0.range(at: 1))) }
    }

    // MARK: Multipart (upload / edit)

    struct FilePart {
        var field: String
        var filename: String
        var mime: String
        var data: Data
    }

    private func multipart(_ action: String, fields: [(String, String)], files: [FilePart], fallback: String) async throws {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(s.data(using: .utf8)!) }
        var allFields = fields
        if let username { allFields.append(("username", username)) }
        if let password { allFields.append(("password", password)) }
        // Text fields first for better server compatibility, files last.
        for (k, v) in allFields {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        for f in files {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(f.field)\"; filename=\"\(f.filename)\"\r\nContent-Type: \(f.mime)\r\n\r\n")
            body.append(f.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")
        var req = URLRequest(url: apiUrl(action))
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: req, from: body)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PurpleError("\(fallback) (HTTP \(http.statusCode))")
        }
        try checkStatus(data, fallback: fallback)
    }

    func uploadTrack(title: String, artist: String, genre: String, album: String,
                     music: Data, musicName: String, cover: Data?, coverName: String?) async throws {
        var files = [FilePart(field: "music", filename: musicName, mime: "application/octet-stream", data: music)]
        if let cover, let coverName { files.append(FilePart(field: "cover", filename: coverName, mime: "image/*", data: cover)) }
        try await multipart("upload",
                            fields: [("title", title), ("artist", artist), ("genre", genre), ("album", album)],
                            files: files, fallback: "Upload failed")
    }

    func editTrack(id: Int, title: String, artist: String, genre: String, album: String,
                   cover: Data?, coverName: String?) async throws {
        var files: [FilePart] = []
        if let cover, let coverName { files.append(FilePart(field: "new_cover", filename: coverName, mime: "image/*", data: cover)) }
        try await multipart("edit_track",
                            fields: [("track_id", String(id)), ("title", title), ("artist", artist),
                                     ("new_genre", genre), ("new_album", album)],
                            files: files, fallback: "Edit failed")
    }

    func deleteTrack(_ id: Int) async throws {
        try checkStatus(try await post("delete_track", ["track_id": String(id)]), fallback: "Delete failed")
    }

    // MARK: Playlists

    func fetchPlaylists() async throws -> [Playlist] {
        try JSONDecoder().decode([Playlist].self, from: try await post("playlists"))
    }

    func fetchPlaylistTracks(_ ids: [Int]) async throws -> [Track] {
        if ids.isEmpty { return [] }
        let all = Dictionary(try await fetchTracks().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { all[$0] }
    }

    func createPlaylist(_ name: String, isPublic: Bool) async throws {
        try checkStatus(try await post("playlist_create", ["name": name, "is_public": isPublic ? "1" : "0"]),
                        fallback: "Failed to create playlist")
    }

    private func playlistMod(_ id: Int, _ mode: String, _ extra: [String: String], _ fallback: String) async throws {
        var params = extra
        params["playlist_id"] = String(id)
        params["mode"] = mode
        try checkStatus(try await post("playlist_mod", params), fallback: fallback)
    }

    func renamePlaylist(_ id: Int, _ name: String) async throws {
        try await playlistMod(id, "rename", ["new_name": name], "Failed to rename playlist")
    }

    func setPlaylistVisibility(_ id: Int, _ isPublic: Bool) async throws {
        try await playlistMod(id, "visibility", ["is_public": isPublic ? "1" : "0"], "Failed to change playlist visibility")
    }

    func reorderPlaylist(_ id: Int, _ songIds: [Int]) async throws {
        try await playlistMod(id, "reorder", ["song_ids": songIds.map(String.init).joined(separator: ",")], "Failed to reorder playlist")
    }

    func addToPlaylist(_ id: Int, _ trackId: Int) async throws {
        try await playlistMod(id, "add", ["track_id": String(trackId)], "Failed to add to playlist")
    }

    func removeFromPlaylist(_ id: Int, _ trackId: Int) async throws {
        try await playlistMod(id, "remove", ["track_id": String(trackId)], "Failed to remove from playlist")
    }

    func deletePlaylist(_ id: Int) async throws {
        try await playlistMod(id, "delete", [:], "Failed to delete playlist")
    }
}
