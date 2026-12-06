import Foundation

/// Port of `OfflineLibrary.kt` — downloaded tracks under Application Support/offline,
/// indexed by (serverUrl, trackId) in index.json, in the same JSON shape as Android.
final class OfflineLibrary {
    struct Entry: Codable {
        var serverUrl: String
        var track: Track
        var musicRelativePath: String
        var coverRelativePath: String?
    }

    private struct Index: Codable { var entries: [Entry] }

    let rootDir: URL
    private let musicDir: URL
    private let coverDir: URL
    private let indexFile: URL
    private let lock = NSLock()
    private var entries: [Entry] = []

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootDir = base.appendingPathComponent("offline", isDirectory: true)
        musicDir = rootDir.appendingPathComponent("music", isDirectory: true)
        coverDir = rootDir.appendingPathComponent("covers", isDirectory: true)
        indexFile = rootDir.appendingPathComponent("index.json")
        for dir in [rootDir, musicDir, coverDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var root = rootDir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        entries = loadIndex()
    }

    private func key(_ server: String, _ id: Int) -> Entry? {
        entries.first { $0.serverUrl == server && $0.track.id == id }
    }

    func tracks(server: String) -> [Track] {
        lock.lock(); defer { lock.unlock() }
        return entries.filter { $0.serverUrl == server }.map(\.track)
    }

    func downloadedIds(server: String) -> [Int] {
        lock.lock(); defer { lock.unlock() }
        return entries.filter { $0.serverUrl == server }.map(\.track.id)
    }

    func hasTracks(server: String?) -> Bool {
        guard let server else { return false }
        lock.lock(); defer { lock.unlock() }
        return entries.contains { $0.serverUrl == server }
    }

    func musicURL(server: String, trackId: Int) -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard let e = key(server, trackId) else { return nil }
        let url = rootDir.appendingPathComponent(e.musicRelativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func coverURL(server: String, trackId: Int) -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard let rel = key(server, trackId)?.coverRelativePath else { return nil }
        let url = rootDir.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func musicFile(for track: Track) -> URL { musicDir.appendingPathComponent("\(track.id).\(track.fileExtension.lowercased())") }
    func coverFile(for track: Track) -> URL { coverDir.appendingPathComponent("\(track.id).\(track.coverExtension)") }

    func addEntry(server: String, track: Track, musicRelativePath: String, coverRelativePath: String?) {
        lock.lock()
        entries.removeAll { $0.serverUrl == server && $0.track.id == track.id }
        entries.append(Entry(serverUrl: server, track: track, musicRelativePath: musicRelativePath, coverRelativePath: coverRelativePath))
        lock.unlock()
        saveIndex()
    }

    @discardableResult
    func updateMetadata(server: String, track: Track, coverRelativePath: String? = nil) -> Bool {
        lock.lock()
        guard let idx = entries.firstIndex(where: { $0.serverUrl == server && $0.track.id == track.id }) else {
            lock.unlock(); return false
        }
        entries[idx].track = track
        if let coverRelativePath { entries[idx].coverRelativePath = coverRelativePath }
        lock.unlock()
        saveIndex()
        return true
    }

    func remove(server: String, trackId: Int) {
        lock.lock()
        guard let idx = entries.firstIndex(where: { $0.serverUrl == server && $0.track.id == trackId }) else {
            lock.unlock(); return
        }
        let e = entries.remove(at: idx)
        lock.unlock()
        try? FileManager.default.removeItem(at: rootDir.appendingPathComponent(e.musicRelativePath))
        if let c = e.coverRelativePath { try? FileManager.default.removeItem(at: rootDir.appendingPathComponent(c)) }
        saveIndex()
    }

    func reload() {
        let loaded = loadIndex()
        lock.lock(); entries = loaded; lock.unlock()
    }

    private func loadIndex() -> [Entry] {
        guard let data = try? Data(contentsOf: indexFile),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [] }
        return index.entries
    }

    private func saveIndex() {
        lock.lock()
        let snapshot = Index(entries: entries)
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: indexFile, options: .atomic)
        }
    }
}

/// Port of `TrackDownloader.kt` — streams a file to disk with throttled progress callbacks.
final class TrackDownloader: NSObject {
    private var currentTask: Task<Void, Error>?

    func cancelCurrent() { currentTask?.cancel() }

    func download(client: PurpleClient, track: Track, server: String, library: OfflineLibrary,
                  onProgress: @escaping (Double) -> Void) async throws {
        let musicFile = library.musicFile(for: track)
        try await downloadToFile(session: client.session, url: client.musicUrl(track.id), dest: musicFile, onProgress: onProgress)
        let coverFile = library.coverFile(for: track)
        do {
            try await downloadToFile(session: client.session, url: client.coverUrl(track.id), dest: coverFile, onProgress: { _ in })
        } catch {
            try? FileManager.default.removeItem(at: coverFile)
        }
        let coverSize = (try? FileManager.default.attributesOfItem(atPath: coverFile.path)[.size] as? Int) ?? 0
        library.addEntry(server: server, track: track,
                         musicRelativePath: "music/\(musicFile.lastPathComponent)",
                         coverRelativePath: coverSize > 0 ? "covers/\(coverFile.lastPathComponent)" : nil)
    }

    func downloadCover(client: PurpleClient, track: Track, dest: URL) async throws {
        try await downloadToFile(session: client.session, url: client.coverUrl(track.id), dest: dest, onProgress: { _ in })
    }

    private func downloadToFile(session: URLSession, url: URL, dest: URL, onProgress: @escaping (Double) -> Void) async throws {
        let task = Task<Void, Error> {
            let (bytes, response) = try await session.bytes(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw PurpleError("Téléchargement échoué (\(http.statusCode))")
            }
            let total = response.expectedContentLength
            let tmp = dest.appendingPathExtension("part")
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tmp)
            defer { try? handle.close() }
            var buffer = Data()
            buffer.reserveCapacity(65536)
            var downloaded: Int64 = 0
            var lastUpdate = Date.distantPast
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 65536 {
                    try Task.checkCancellation()
                    try handle.write(contentsOf: buffer)
                    downloaded += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if total > 0, Date().timeIntervalSince(lastUpdate) > 0.2 {
                        onProgress(min(1, Double(downloaded) / Double(total)))
                        lastUpdate = Date()
                    }
                }
            }
            if !buffer.isEmpty { try handle.write(contentsOf: buffer) }
            try handle.close()
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            onProgress(1)
        }
        currentTask = task
        defer { currentTask = nil }
        try await task.value
    }
}

/// Port of `LyricsCache.kt` + the lrclib fetch/parse in AppViewModel.
final class LyricsService {
    private let cacheDir: URL
    private var memory: [Int: String] = [:]

    init() {
        cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("lyrics")
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func cached(_ id: Int) -> String? {
        if let m = memory[id] { return m }
        let file = cacheDir.appendingPathComponent(String(id))
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        memory[id] = s
        return s
    }

    func put(_ id: Int, _ lyrics: String) {
        memory[id] = lyrics
        try? lyrics.write(to: cacheDir.appendingPathComponent(String(id)), atomically: true, encoding: .utf8)
    }

    func clear() {
        memory.removeAll()
        (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil))?
            .forEach { try? FileManager.default.removeItem(at: $0) }
    }

    enum Result { case found(String), notFound, failed }

    /// Queries lrclib with the primary (first-split) artist name — it doesn't match joined names.
    func fetch(title: String, artist: String) async -> Result {
        let primary = ArtistUtils.splitArtistNames(artist).first ?? artist
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [URLQueryItem(name: "artist_name", value: primary), URLQueryItem(name: "track_name", value: title)]
        var req = URLRequest(url: comps.url!)
        req.setValue("AmethystMusic/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 { return .notFound }
            guard (200..<300).contains(code), let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
            let synced = (json["syncedLyrics"] as? String) ?? ""
            let plain = (json["plainLyrics"] as? String) ?? ""
            let lrc = synced.nonBlank ?? plain
            return lrc.nonBlank == nil ? .notFound : .found(lrc)
        } catch {
            return .failed
        }
    }

    static func parseLrc(_ lrc: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: "\\[(\\d{2}):(\\d{2})\\.(\\d{2,3})](.*)")
        var lines: [LyricLine] = []
        for line in lrc.components(separatedBy: "\n") {
            let ns = line as NSString
            guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let min = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let sec = Int(ns.substring(with: m.range(at: 2))) ?? 0
            var ms = Int(ns.substring(with: m.range(at: 3))) ?? 0
            if ms < 100 && m.range(at: 3).length == 2 { ms *= 10 }
            let text = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
            lines.append(LyricLine(timeMs: (min * 60 + sec) * 1000 + ms, text: text))
        }
        return lines.sorted { $0.timeMs < $1.timeMs }
    }
}

/// Port of `WikipediaClient.kt` — live artist bio lookups, falling back to English.
enum WikipediaClient {
    static func fetchBio(_ artist: String, lang: String) async -> ArtistBio? {
        if let bio = await fetchIn(artist, lang) { return bio }
        if lang.lowercased() != "en" { return await fetchIn(artist, "en") }
        return nil
    }

    private static func fetchIn(_ artist: String, _ lang: String) async -> ArtistBio? {
        if let s = await summary(artist, lang) { return s }
        for title in await search(artist, lang) where title.lowercased() != artist.lowercased() {
            if let s = await summary(title, lang) { return s }
        }
        return nil
    }

    private static func encode(_ title: String) -> String {
        title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? title
    }

    private static func get(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("AmethystMusic/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func summary(_ title: String, _ lang: String) async -> ArtistBio? {
        guard let url = URL(string: "https://\(lang).wikipedia.org/api/rest_v1/page/summary/\(encode(title))"),
              let json = await get(url) else { return nil }
        if (json["type"] as? String) == "disambiguation" { return nil }
        guard let extract = (json["extract"] as? String)?.nonBlank else { return nil }
        let page = ((json["content_urls"] as? [String: Any])?["desktop"] as? [String: Any])?["page"] as? String
        return ArtistBio(extract: extract, pageUrl: page?.nonBlank ?? "https://\(lang).wikipedia.org/wiki/\(encode(title))")
    }

    private static func search(_ query: String, _ lang: String) async -> [String] {
        var comps = URLComponents(string: "https://\(lang).wikipedia.org/w/rest.php/v1/search/page")!
        comps.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "5")]
        guard let url = comps.url, let json = await get(url), let pages = json["pages"] as? [[String: Any]] else { return [] }
        return pages.compactMap { $0["title"] as? String }
    }
}
