import Combine
import Foundation
import Network
import SwiftUI

enum Route: Hashable {
    case artist(String)
    case album(String)
    case playlist(Int)
    case history
    case equalizer
    case bulkDownload
}

enum AppTab: Int, Hashable {
    case home = 0, library, playlists, offline, settings
}

/// Port of `AppViewModel.kt`.
@MainActor
final class AppModel: ObservableObject {
    let prefs = Preferences()
    private let offlineLibrary = OfflineLibrary()
    private let downloader = TrackDownloader()
    private let lyricsService = LyricsService()
    private let monitor = NWPathMonitor()
    private(set) var client: PurpleClient? { didSet { coverUrlCache.removeAll() } }
    /// Cover URL per track id. Looking one up checks the disk for a downloaded cover, which
    /// every visible row did on every redraw; now it's done once per track.
    private var coverUrlCache: [Int: URL?] = [:]
    let player = MusicPlayer()
    private var forwarders = Set<AnyCancellable>()

    @Published var screen: AppScreen
    @Published var offlineOnlyMode = false
    @Published var isOnline = true
    @Published var isCheckingConnection = false
    @Published var isAppInForeground = true
    @Published var showOfflineConfirmation = false
    @Published var toast: String?
    private var hasDeclinedOfflineThisSession = false

    @Published var serverUrl: String
    @Published var siteName = "Amethyst Music"
    @Published var isLoading = false
    @Published var error: String?

    @Published var tracks: [Track] = [] { didSet { resultsVersion &+= 1; libraryVersion &+= 1 } }
    @Published var offlineTracks: [Track] = [] { didSet { resultsVersion &+= 1; libraryVersion &+= 1 } }
    @Published var playlists: [Playlist] = [] { didSet { resultsVersion &+= 1 } }
    @Published var allGenres: [String] = []
    @Published var homeRecommended: [Track] = []
    @Published var homePopular: [Track] = []
    @Published var homeHiddenGems: [Track] = []
    @Published var listenHistory: [Track] = []

    @Published var selectedGenres: Set<String> = [] { didSet { resultsVersion &+= 1 } }
    @Published var ignoredGenres: Set<String> { didSet { resultsVersion &+= 1; libraryVersion &+= 1 } }
    @Published var sortOrder: SortOrder = .popularity { didSet { resultsVersion &+= 1 } }
    /// The query the result lists use. Typing goes to `searchField` and reaches this after a
    /// short pause, so a keystroke doesn't redraw every screen and re-filter the library (that
    /// made typing crawl on older phones like the iPhone 6S).
    @Published var searchQuery = "" {
        didSet {
            resultsVersion &+= 1
            if searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                searchScope = .all
                if !searchField.text.isEmpty { searchField.text = "" } // cleared from code (tab re-tap)
            }
        }
    }
    let searchField = SearchFieldState()
    private var searchDebounce: DispatchWorkItem?
    /// Bumped whenever an input of the filtered lists changes; cached results carry the version.
    private var resultsVersion = 0
    /// Bumped only when the track lists themselves change (not the query): for the artist index.
    private var libraryVersion = 0
    private var resultsCache: [String: (version: Int, value: Any)] = [:]
    @Published var searchScope: SearchScope = .all { didSet { resultsVersion &+= 1 } }
    @Published var selectedTab: AppTab = .home
    @Published var paths: [AppTab: [Route]] = [:]

    @Published var language: String { didSet { resultsVersion &+= 1; libraryVersion &+= 1 } }
    @Published var backgroundColor: UInt32
    @Published var useHarmony: Bool
    @Published var dynamicThemeEnabled: Bool
    @Published var dynamicThemeFullPlayerOnly: Bool
    @Published var dynamicFallbackColor: UInt32
    @Published var lyricsBlurBackground: Bool
    @Published var lyricsAlignment: Int
    @Published var dynamicFallbackHarmony: Bool
    @Published var dynamicAlbumColor: RGB?
    @Published var dynamicAccentColor: RGB?

    @Published var isAdmin: Bool
    @Published var adminModeEnabled: Bool
    @Published var artistLinksEnabled: Bool
    @Published var artistLinksInListsEnabled: Bool
    @Published var defaultPlaybackSpeed: Float

    @Published var showFullPlayer = false
    @Published var downloadedIds: Set<Int> = [] { didSet { if downloadedIds != oldValue { coverUrlCache.removeAll() } } }
    @Published var downloadingIds: Set<Int> = []
    @Published var downloadProgress: [Int: Double] = [:]
    @Published var isBulkDownloading = false
    @Published var isBulkDownloadPaused = false
    private var bulkDownloadTask: Task<Void, Never>?
    private var isCancellingBulkDownload = false

    @Published var lyrics: String?
    @Published var parsedLyrics: [LyricLine] = []
    @Published var isLoadingLyrics = false
    @Published var showLyrics = false

    @Published var trackToAddToPlaylist: Track?
    @Published var trackToEdit: Track?
    @Published var playlistTracks: [Int: [Track]] = [:]

    private var recentGenres: [String: Int]
    private var userAffinity = UserAffinity.empty
    private var recommendedTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var lastTrackId: Int?

    init() {
        // With saved credentials (or a session cookie) we sign in by ourselves, so show the launch
        // screen rather than flashing the login form first.
        if prefs.hasServer {
            let hasSaved = prefs.savedUsername?.nonBlank != nil && prefs.savedPassword?.nonBlank != nil
            let hasCookie = prefs.serverUrl.flatMap(URL.init(string:))
                .map { !(HTTPCookieStorage.shared.cookies(for: $0) ?? []).isEmpty } ?? false
            screen = (hasSaved || hasCookie) ? .launching : .login
        } else {
            screen = .setup
        }
        serverUrl = prefs.serverUrl ?? ""
        ignoredGenres = prefs.ignoredGenres
        language = prefs.language
        backgroundColor = prefs.backgroundColor
        useHarmony = prefs.useHarmony
        dynamicThemeEnabled = prefs.dynamicThemeEnabled
        dynamicThemeFullPlayerOnly = prefs.dynamicThemeFullPlayerOnly
        dynamicFallbackColor = prefs.dynamicFallbackColor
        lyricsBlurBackground = prefs.lyricsBlurBackground
        lyricsAlignment = prefs.lyricsAlignment
        dynamicFallbackHarmony = prefs.dynamicFallbackHarmony
        isAdmin = prefs.isAdmin
        adminModeEnabled = prefs.adminModeEnabled
        artistLinksEnabled = prefs.artistLinksEnabled
        artistLinksInListsEnabled = prefs.artistLinksInListsEnabled
        defaultPlaybackSpeed = prefs.defaultPlaybackSpeed
        recentGenres = prefs.recentGenrePlays
        L10n.apply(language: language)

        player.setPlaybackSpeed(prefs.defaultPlaybackSpeed)
        player.streamUrlProvider = { [weak self] in self?.playbackUrl($0) }
        player.coverUrlProvider = { [weak self] in self?.coverUrl($0) }
        player.onPlaybackError = { [weak self] _, failure in
            self?.toast = tr(failure == .noAudioOutput ? "error_no_audio_output" : "error_load_failed")
        }
        player.fallbackDownloader = { [weak self] url in
            guard let client = self?.client else { throw PurpleError("No server") }
            return try await client.downloadStream(url)
        }
        // Views read `model.player.…`; republish the player's (infrequent) changes through the model.
        player.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &forwarders)
        player.onIncrementPlay = { [weak self] track in
            guard let self, !self.offlineOnlyMode, let client = self.client else { return }
            Task { await client.incrementPlay(track.id) }
        }

        if let url = prefs.serverUrl {
            initClient(url)
            tryRestoreSession()
        }
        refreshOfflineState()
        observeNetwork()
        observeTrackChanges()
        searchField.owner = self
    }

    // MARK: Theme

    /// The theme for the whole app (Dynamic follows the album art unless limited to the player).
    var theme: AppTheme {
        if dynamicThemeEnabled && !dynamicThemeFullPlayerOnly {
            if let bg = dynamicAlbumColor { return AppTheme.make(background: bg, useHarmony: true).withAccent(dynamicAccentColor) }
            return AppTheme.make(background: RGB(argb: dynamicFallbackColor), useHarmony: dynamicFallbackHarmony)
        }
        if dynamicThemeEnabled {
            return AppTheme.make(background: RGB(argb: dynamicFallbackColor), useHarmony: dynamicFallbackHarmony)
        }
        return AppTheme.make(background: RGB(argb: backgroundColor), useHarmony: useHarmony)
    }

    /// The full-screen player is tinted by the album art when Dynamic or "full player only" is on.
    var playerTheme: AppTheme {
        if (dynamicThemeEnabled || dynamicThemeFullPlayerOnly), let bg = dynamicAlbumColor {
            return AppTheme.make(background: bg, useHarmony: true).withAccent(dynamicAccentColor)
        }
        return theme
    }

    // MARK: Network

    private func observeNetwork() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online) }
        }
        monitor.start(queue: DispatchQueue(label: "network-monitor"))
    }

    private func networkChanged(_ online: Bool) {
        isOnline = online
        guard !online else { return }
        Task {
            try? await sleep(seconds: 3) // Debounce network drops
            guard !isOnline, screen == .main, !offlineOnlyMode, !hasDeclinedOfflineThisSession else { return }
            if isAppInForeground || player.isPlaying { showOfflineConfirmation = true }
        }
    }

    func recheckConnection() {
        guard !isCheckingConnection else { return }
        isCheckingConnection = true
        Task {
            var online = monitor.currentPath.status == .satisfied
            if online, let url = URL(string: "https://www.apple.com/library/test/success.html") {
                var req = URLRequest(url: url, timeoutInterval: 6)
                req.httpMethod = "HEAD"
                online = (try? await URLSession.shared.data(for: req)) != nil
            }
            isOnline = online
            toast = online ? tr("connection_restored") : tr("still_offline")
            isCheckingConnection = false
        }
    }

    func setAppInForeground(_ foreground: Bool) {
        isAppInForeground = foreground
        if foreground && !isOnline && screen == .main && !offlineOnlyMode && !hasDeclinedOfflineThisSession {
            showOfflineConfirmation = true
        }
    }

    func confirmOfflineMode() {
        showOfflineConfirmation = false
        offlineOnlyMode = true
        refreshOfflineState()
        selectedTab = .offline
    }

    func dismissOfflineConfirmation() {
        showOfflineConfirmation = false
        hasDeclinedOfflineThisSession = true
    }

    // MARK: Track changes (lyrics + dynamic color)

    private func observeTrackChanges() {
        // @Published fires before the value is stored, so hop to the next main-queue turn.
        player.$currentTrack
            .map { $0?.id }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.trackDidChange() }
            .store(in: &forwarders)
    }

    private func trackDidChange() {
        let track = player.currentTrack
        guard track?.id != lastTrackId else { return }
        lastTrackId = track?.id
        lyrics = nil
        parsedLyrics = []
        if showLyrics, let track { fetchLyrics(track) }
        guard let track, let url = coverUrl(track) else {
            dynamicAlbumColor = nil
            dynamicAccentColor = nil
            return
        }
        Task {
            guard let image = await ImageLoader.shared.image(for: url), player.currentTrack?.id == track.id else { return }
            let colors = await Task.detached { AlbumArtColorExtractor.extract(from: image) }.value
            // No withAnimation: animating it made every visible view in the app re-render
            // for 0.6 s on each track change, which stuttered badly on older iPhones.
            if dynamicAlbumColor != colors?.background { dynamicAlbumColor = colors?.background }
            if dynamicAccentColor != colors?.accent { dynamicAccentColor = colors?.accent }
        }
    }

    // MARK: Search typing

    /// Called on every keystroke: clearing applies at once, anything else after typing pauses.
    fileprivate func searchFieldChanged(_ text: String) {
        searchDebounce?.cancel()
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            if searchQuery != text { searchQuery = text }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.searchQuery != text else { return }
            self.searchQuery = text
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Computes a derived list once per change of its inputs instead of on every view update.
    private func cached<T>(_ key: String, version: Int? = nil, _ compute: () -> T) -> T {
        let v = version ?? resultsVersion
        if let hit = resultsCache[key], hit.version == v, let value = hit.value as? T { return value }
        let value = compute()
        resultsCache[key] = (v, value)
        return value
    }

    // MARK: Helpers

    var currentLangCode: String { L10n.effectiveCode }

    private func withoutIgnored(_ list: [Track], _ ignored: Set<String>? = nil) -> [Track] {
        let ig = ignored ?? ignoredGenres
        return ig.isEmpty ? list : list.filter { !ig.contains($0.genre) }
    }

    private struct SearchRequest { var query: String; var scope: SearchScope }

    private var searchRequest: SearchRequest {
        SearchRequest(query: SearchText.prepareQuery(searchQuery), scope: searchScope)
    }

    private var offlineSearchRequest: SearchRequest {
        var r = searchRequest
        if r.scope == .playlists { r.scope = .all }
        return r
    }

    private func matchingSearch(_ list: [Track], _ r: SearchRequest) -> [Track] {
        let q = r.query
        if q.isEmpty { return list }
        switch r.scope {
        case .all: return list.filter { SearchText.matches($0.title, q) || SearchText.matches($0.artist, q) || SearchText.matches($0.genre, q) }
        case .songs: return list.filter { SearchText.matches($0.title, q) }
        case .artists, .albums, .playlists: return []
        }
    }

    private func sorted(_ list: [Track]) -> [Track] {
        switch sortOrder {
        case .popularity: return list.sorted { $0.playCount > $1.playCount }
        case .titleAsc: return list.sorted { $0.title.lowercased() < $1.title.lowercased() }
        case .artistAsc: return list.sorted { $0.artist.lowercased() < $1.artist.lowercased() }
        case .dateUploadDesc: return list.sorted { $0.id > $1.id }
        case .dateUploadAsc: return list.sorted { $0.id < $1.id }
        }
    }

    private func filtered(_ source: [Track], _ r: SearchRequest) -> [Track] {
        var list = matchingSearch(withoutIgnored(source), r)
        if !selectedGenres.isEmpty { list = list.filter { selectedGenres.contains($0.genre) } }
        return sorted(list)
    }

    var filteredTracks: [Track] { cached("tracks") { filtered(tracks, searchRequest) } }
    var filteredOfflineTracks: [Track] { cached("offlineTracks") { filtered(offlineTracks, offlineSearchRequest) } }

    private func matchingAlbums(_ list: [Track], _ r: SearchRequest) -> [AlbumSummary] {
        guard !r.query.isEmpty, r.scope == .all || r.scope == .albums else { return [] }
        let grouped = Dictionary(grouping: list.filter { $0.album?.nonBlank != nil }, by: { $0.album! })
        return grouped.filter { SearchText.matches($0.key, r.query) }
            .map { AlbumSummary(name: $0.key, trackCount: $0.value.count, coverTrack: $0.value.max { $0.id < $1.id }!) }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private struct ArtistIndex {
        var byKey: [String: [Track]] = [:]
        var order: [String] = []
        var nameCounts: [String: [String: Int]] = [:]
    }

    /// Splitting every artist field (regex) is the expensive part: done once per library change.
    private func artistIndex(_ list: [Track], cacheKey: String) -> ArtistIndex {
        cached(cacheKey, version: libraryVersion) {
            let lang = currentLangCode
            var idx = ArtistIndex()
            for t in list {
                for name in ArtistUtils.splitArtistNames(ArtistUtils.fixEntities(t.artist, lang: lang)) {
                    let key = name.lowercased()
                    if idx.byKey[key] == nil { idx.order.append(key) }
                    idx.byKey[key, default: []].append(t)
                    idx.nameCounts[key, default: [:]][name, default: 0] += 1
                }
            }
            return idx
        }
    }

    private func matchingArtists(_ list: [Track], _ r: SearchRequest, cacheKey: String) -> [ArtistSummary] {
        guard !r.query.isEmpty, r.scope == .all || r.scope == .artists else { return [] }
        let index = artistIndex(list, cacheKey: cacheKey)
        let byKey = index.byKey, nameCounts = index.nameCounts
        return index.order.filter { SearchText.matches($0, r.query) }
            .map { key in
                let ts = byKey[key]!
                let display = nameCounts[key]!.max { $0.value < $1.value }!.key
                return ArtistSummary(name: display, trackCount: ts.count, coverTrack: ts.max { $0.id < $1.id }!)
            }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    var filteredAlbums: [AlbumSummary] { cached("albums") { matchingAlbums(withoutIgnored(tracks), searchRequest) } }
    var filteredOfflineAlbums: [AlbumSummary] { cached("offlineAlbums") { matchingAlbums(withoutIgnored(offlineTracks), offlineSearchRequest) } }
    var filteredArtists: [ArtistSummary] {
        cached("artists") { matchingArtists(withoutIgnored(tracks), searchRequest, cacheKey: "artistIndex") }
    }
    var filteredOfflineArtists: [ArtistSummary] {
        cached("offlineArtists") { matchingArtists(withoutIgnored(offlineTracks), offlineSearchRequest, cacheKey: "offlineArtistIndex") }
    }

    var filteredPlaylists: [Playlist] {
        cached("playlists") {
            let r = searchRequest
            guard !r.query.isEmpty, r.scope == .all || r.scope == .playlists else { return [] }
            return playlists.filter { SearchText.matches($0.name, r.query) || SearchText.matches($0.creatorName, r.query) }
        }
    }

    /// Genres offered by the Library filter (ignored ones left out).
    var genres: [String] { allGenres.filter { !ignoredGenres.contains($0) } }

    /// Genres offered by the Settings ignore list: server genres plus any genre tracks carry.
    var ignorableGenres: [String] {
        var seen = Set<String>()
        return (allGenres + tracks.map(\.genre) + offlineTracks.map(\.genre))
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0).inserted }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    func artistTracks(_ name: String) -> [Track] {
        let source = offlineOnlyMode ? offlineTracks : tracks
        let lang = currentLangCode
        return source.filter { ArtistUtils.trackBelongsToArtist($0.artist, name, lang: lang) }
    }

    func albumTracks(_ name: String) -> [Track] {
        (offlineOnlyMode ? offlineTracks : tracks).filter { $0.album == name }
    }

    var hasOfflineLibrary: Bool { offlineLibrary.hasTracks(server: prefs.serverUrl) }

    func playbackUrl(_ track: Track) -> URL? {
        if let server = prefs.serverUrl, let local = offlineLibrary.musicURL(server: server, trackId: track.id) { return local }
        return client?.musicUrl(track.id)
    }

    func coverUrl(_ track: Track) -> URL? {
        if let hit = coverUrlCache[track.id] { return hit }
        let url: URL?
        if let server = prefs.serverUrl, let local = offlineLibrary.coverURL(server: server, trackId: track.id) {
            url = local
        } else {
            url = client?.coverUrl(track.id)
        }
        coverUrlCache[track.id] = url
        return url
    }

    func playlistCovers(_ playlist: Playlist, limit: Int = 8) -> [URL] {
        // Built once per library change instead of once per playlist card per redraw.
        let byId = cached("tracksById", version: libraryVersion) {
            Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        var seen = Set<URL>()
        return playlist.songIds.prefix(limit).compactMap { byId[$0] }.compactMap(coverUrl).filter { seen.insert($0).inserted }
    }

    // MARK: Navigation

    func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    func push(_ route: Route) {
        paths[selectedTab, default: []].append(route)
    }

    func openArtist(_ name: String) {
        guard artistLinksEnabled else { return }
        showFullPlayer = false
        push(.artist(name))
    }

    func openAlbum(_ name: String) {
        showFullPlayer = false
        push(.album(name))
    }

    func openPlaylist(_ playlist: Playlist) {
        push(.playlist(playlist.id))
        loadPlaylistTracks(playlist)
    }

    func openHistory() {
        push(.history)
        fetchListenHistory()
    }

    // MARK: Session

    private func initClient(_ url: String) {
        let c = PurpleClient(baseUrl: url)
        c.setCredentials(prefs.savedUsername, prefs.savedPassword)
        client = c
    }

    private func tryRestoreSession() {
        guard let client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                var admin = prefs.isAdmin
                var restored = false
                if let u = prefs.savedUsername?.nonBlank, let p = prefs.savedPassword?.nonBlank {
                    admin = try await client.login(u, p)
                    restored = true
                } else {
                    restored = client.hasValidSession()
                }
                if restored {
                    client.setCredentials(prefs.savedUsername, prefs.savedPassword)
                    prefs.isAdmin = admin
                    isAdmin = admin
                    adminModeEnabled = prefs.adminModeEnabled
                    offlineOnlyMode = false
                    loadLibrary()
                    refreshUserAffinity()
                    withAnimation(.easeInOut(duration: 0.35)) { screen = .main }
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { screen = .login }
                }
            } catch {
                client.clearSession()
                withAnimation(.easeInOut(duration: 0.35)) { screen = .login }
            }
        }
    }

    func saveServer(_ url: String) {
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            let normalized = Preferences.normalizeServerUrl(url)
            prefs.serverUrl = normalized
            serverUrl = normalized
            initClient(normalized)
            do {
                siteName = try await client!.validateServer()
                refreshOfflineState()
                screen = .login
            } catch let e as PurpleError {
                error = e.message
            } catch {
                self.error = tr("error_connection_failed", error.localizedDescription)
            }
        }
    }

    func login(_ username: String, _ password: String) {
        guard let client else { error = tr("error_no_server"); return }
        isLoading = true
        error = nil
        let user = username.trimmingCharacters(in: .whitespaces)
        Task {
            defer { isLoading = false }
            do {
                let admin = try await client.login(user, password)
                client.setCredentials(user, password)
                prefs.isAdmin = admin
                isAdmin = admin
                prefs.saveCredentials(username: user, password: password)
                offlineOnlyMode = false
                loadLibrary()
                refreshUserAffinity()
                screen = .main
            } catch let e as PurpleError {
                error = e.message
            } catch {
                self.error = tr("error_connection_failed", error.localizedDescription)
            }
        }
    }

    func register(_ username: String, _ password: String) {
        guard let client else { return }
        isLoading = true
        error = nil
        let user = username.trimmingCharacters(in: .whitespaces)
        Task {
            defer { isLoading = false }
            do {
                try await client.register(user, password)
                let admin = try await client.login(user, password)
                client.setCredentials(user, password)
                prefs.isAdmin = admin
                isAdmin = admin
                prefs.saveCredentials(username: user, password: password)
                offlineOnlyMode = false
                loadLibrary()
                screen = .main
            } catch let e as PurpleError {
                error = e.message
            } catch {
                self.error = error.localizedDescription.nonBlank ?? tr("create_account_error")
            }
        }
    }

    func openOfflineLibrary() {
        guard let server = prefs.serverUrl else { error = tr("error_no_server"); return }
        guard offlineLibrary.hasTracks(server: server) else { error = tr("error_no_offline"); return }
        offlineOnlyMode = true
        refreshOfflineState()
        selectedTab = .offline
        screen = .main
    }

    func logout() {
        client?.clearSession()
        client?.setCredentials(nil, nil)
        prefs.isAdmin = false
        prefs.adminModeEnabled = false
        isAdmin = false
        adminModeEnabled = false
        prefs.clearCredentials()
        lyricsService.clear()
        player.stop()
        tracks = []
        playlists = []
        listenHistory = []
        paths = [:]
        offlineOnlyMode = false
        userAffinity = .empty
        screen = .login
    }

    func changeServer() {
        client?.clearSession()
        player.stop()
        offlineOnlyMode = false
        screen = .setup
    }

    func exitOfflineMode() {
        offlineOnlyMode = false
        selectedTab = .home
        loadLibrary()
    }

    // MARK: Library

    private func refreshOfflineState() {
        guard let server = prefs.serverUrl else { return }
        offlineLibrary.reload()
        offlineTracks = offlineLibrary.tracks(server: server)
        downloadedIds = Set(offlineLibrary.downloadedIds(server: server))
    }

    private func refreshUserAffinity() {
        guard let client else { userAffinity = .empty; return }
        Task { userAffinity = (try? await client.fetchUserAffinity()) ?? .empty }
    }

    func loadLibrary(refreshOfflineMetadata: Bool = false) {
        if offlineOnlyMode { refreshOfflineState(); return }
        guard let client else { return }
        isLoading = true
        error = nil
        Task { if let p = try? await client.fetchPlaylists() { playlists = p } }
        Task { allGenres = await client.fetchGenres() }
        refreshRecommended()
        fetchListenHistory()
        Task {
            defer { isLoading = false }
            do {
                let list = try await client.fetchTracks()
                tracks = list
                if refreshOfflineMetadata { await refreshDownloadedMetadata(list) }
                refreshHomeSections()
                refreshOfflineState()
            } catch {
                self.error = error.localizedDescription.nonBlank ?? tr("error_load_failed")
            }
        }
    }

    /// Async variant for pull-to-refresh so the spinner tracks the real load.
    func refresh() async {
        loadLibrary()
        while isLoading { try? await sleep(seconds: Double(150) / 1000) }
    }

    private func refreshHomeSections() {
        guard !tracks.isEmpty else { return }
        let all = withoutIgnored(tracks)
        homePopular = Array(all.sorted { $0.playCount > $1.playCount }.prefix(10))
        homeHiddenGems = Array(all.sorted { $0.playCount < $1.playCount }.prefix(30).shuffled().prefix(10))
    }

    private func localRecommendedGuess(_ list: [Track]) -> [Track] {
        let all = withoutIgnored(list)
        if all.isEmpty { return [] }
        let recent = recentGenres.filter { !ignoredGenres.contains($0.key) }
        if recent.isEmpty { return Array(all.shuffled().prefix(10)) }
        let top = Set(recent.sorted { $0.value > $1.value }.prefix(3).map(\.key))
        let rec = Array(all.filter { top.contains($0.genre) }.shuffled().prefix(10))
        if rec.count < 5 {
            var seen = Set<Int>()
            return (rec + all.filter { !top.contains($0.genre) }.shuffled().prefix(10 - rec.count)).filter { seen.insert($0.id).inserted }
        }
        return rec
    }

    /// Writes Recommended exactly once per load; cancels any in-flight attempt first.
    private func refreshRecommended() {
        recommendedTask?.cancel()
        let client = self.client
        let offline = offlineOnlyMode
        recommendedTask = Task {
            var rec: [Track]?
            if let client, !offline {
                if let fetched = try? await client.fetchRecommendations(limit: 15) {
                    let f = withoutIgnored(fetched)
                    rec = f.isEmpty ? nil : f
                }
            }
            guard !Task.isCancelled else { return }
            if let rec { homeRecommended = rec }
            else if !tracks.isEmpty { homeRecommended = localRecommendedGuess(tracks) }
        }
    }

    private func fetchListenHistory() {
        guard let client, !offlineOnlyMode else { return }
        historyTask?.cancel()
        historyTask = Task {
            let h = (try? await client.fetchHistory(limit: 100)) ?? []
            if !Task.isCancelled { listenHistory = h }
        }
    }

    func refreshCache() {
        lyricsService.clear()
        Task { await ImageLoader.shared.clear() }
        loadLibrary(refreshOfflineMetadata: true)
    }

    private func refreshDownloadedMetadata(_ fresh: [Track]) async {
        guard let server = prefs.serverUrl, let client else { return }
        let ids = Set(offlineLibrary.downloadedIds(server: server))
        for track in fresh where ids.contains(track.id) {
            let coverFile = offlineLibrary.coverFile(for: track)
            do {
                try await downloader.downloadCover(client: client, track: track, dest: coverFile)
                offlineLibrary.updateMetadata(server: server, track: track, coverRelativePath: "covers/\(coverFile.lastPathComponent)")
            } catch {
                offlineLibrary.updateMetadata(server: server, track: track)
            }
        }
    }

    // MARK: Settings

    func setLanguage(_ lang: String) {
        prefs.language = lang
        L10n.apply(language: lang)
        language = lang
    }

    func setTheme(background: UInt32, harmony: Bool, dynamic: Bool) {
        backgroundColor = background; prefs.backgroundColor = background
        useHarmony = harmony; prefs.useHarmony = harmony
        dynamicThemeEnabled = dynamic; prefs.dynamicThemeEnabled = dynamic
    }

    func setDynamicThemeFullPlayerOnly(_ v: Bool) { dynamicThemeFullPlayerOnly = v; prefs.dynamicThemeFullPlayerOnly = v }
    func setLyricsBlurBackground(_ v: Bool) { lyricsBlurBackground = v; prefs.lyricsBlurBackground = v }
    func setLyricsAlignment(_ v: Int) { lyricsAlignment = v; prefs.lyricsAlignment = v }

    func setDynamicFallback(_ color: UInt32, _ harmony: Bool) {
        dynamicFallbackColor = color; prefs.dynamicFallbackColor = color
        dynamicFallbackHarmony = harmony; prefs.dynamicFallbackHarmony = harmony
    }

    func setAdminMode(_ v: Bool) { adminModeEnabled = v; prefs.adminModeEnabled = v }
    func setArtistLinks(_ v: Bool) { artistLinksEnabled = v; prefs.artistLinksEnabled = v }
    func setArtistLinksInLists(_ v: Bool) { artistLinksInListsEnabled = v; prefs.artistLinksInListsEnabled = v }
    func setDefaultPlaybackSpeed(_ v: Float) { defaultPlaybackSpeed = v; prefs.defaultPlaybackSpeed = v }

    var listArtistLinksEnabled: Bool { artistLinksEnabled && artistLinksInListsEnabled }

    func setGenreIgnored(_ genre: String, _ ignored: Bool) {
        var updated = ignoredGenres
        if ignored { updated.insert(genre) } else { updated.remove(genre) }
        guard updated != ignoredGenres else { return }
        prefs.ignoredGenres = updated
        ignoredGenres = updated
        if ignored { selectedGenres.remove(genre) }
        refreshHomeSections()
        refreshRecommended()
    }

    func clearIgnoredGenres() {
        guard !ignoredGenres.isEmpty else { return }
        prefs.ignoredGenres = []
        ignoredGenres = []
        refreshHomeSections()
        refreshRecommended()
    }

    func toggleGenre(_ genre: String) {
        if selectedGenres.contains(genre) { selectedGenres.remove(genre) } else { selectedGenres.insert(genre) }
    }

    // MARK: Lyrics

    func toggleLyrics() {
        showLyrics.toggle()
        if showLyrics, let t = player.currentTrack { fetchLyrics(t) }
    }

    private func fetchLyrics(_ track: Track) {
        if let cached = lyricsService.cached(track.id) {
            lyrics = cached
            parsedLyrics = LyricsService.parseLrc(cached)
            isLoadingLyrics = false
            return
        }
        isLoadingLyrics = true
        lyrics = nil
        Task {
            let result = await lyricsService.fetch(title: track.title, artist: track.artist)
            guard player.currentTrack?.id == track.id else { return }
            switch result {
            case .found(let lrc):
                lyricsService.put(track.id, lrc)
                lyrics = lrc
                parsedLyrics = LyricsService.parseLrc(lrc)
            case .notFound:
                lyrics = tr("no_lyrics"); parsedLyrics = []
            case .failed:
                lyrics = tr("error_lyrics"); parsedLyrics = []
            }
            isLoadingLyrics = false
        }
    }

    // MARK: Playback

    private func recordPlay(_ track: Track) {
        prefs.recordGenrePlay(track.genre)
        recentGenres = prefs.recentGenrePlays
        if !offlineOnlyMode, let client { Task { await client.incrementPlay(track.id) } }
    }

    private func playFromQueue(_ base: [Track], _ track: Track) {
        guard !base.isEmpty else { return }
        player.playQueue(base, startIndex: base.firstIndex { $0.id == track.id } ?? 0)
        recordPlay(track)
    }

    private var generator: (Track, Set<Int>, [String], Int) -> [Track] {
        let full = offlineOnlyMode ? offlineTracks : tracks
        let filteredPool = withoutIgnored(full)
        let pool = filteredPool.isEmpty ? full : filteredPool
        let affinity = userAffinity
        return { seed, exclude, recent, size in
            QueueGenerator.generateBatch(seed: seed, pool: pool, exclude: exclude, affinity: affinity, recentArtists: recent, batchSize: size)
        }
    }

    private func playGenerated(_ prefix: [Track], _ track: Track) {
        guard !prefix.isEmpty else { return }
        player.playGenerated(prefix, startIndex: prefix.firstIndex { $0.id == track.id } ?? 0, generator: generator)
        recordPlay(track)
    }

    /// Plain library/offline browsing (no search) queues exactly the visible list rotated so the
    /// tapped song is first; everything else gets a generated queue seeded on the tapped song.
    func playTrack(_ track: Track, browsingList: [Track]? = nil) {
        let searching = !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
        if let list = browsingList, !searching, !list.isEmpty {
            let idx = list.firstIndex { $0.id == track.id } ?? 0
            playFromQueue(Array(list[idx...]) + Array(list[..<idx]), track)
        } else {
            playGenerated([track], track)
        }
    }

    func playArtistTrack(_ track: Track, in list: [Track]) { playGenerated(list, track) }
    func playAlbumTrack(_ track: Track, in list: [Track]) { playGenerated(list, track) }

    func playAllGenerated(_ list: [Track], shuffled: Bool) {
        guard !list.isEmpty else { return }
        let ordered = shuffled ? list.shuffled() : list
        playGenerated(ordered, ordered[0])
    }

    func playPlaylistTrack(_ track: Track, in list: [Track]) { playFromQueue(list, track) }
    func playHistoryTrack(_ track: Track) { playFromQueue(listenHistory, track) }

    func playAllBounded(_ list: [Track], shuffled: Bool) {
        guard !list.isEmpty else { return }
        let ordered = shuffled ? list.shuffled() : list
        playFromQueue(ordered, ordered[0])
    }

    func addToQueue(_ t: Track) { player.addToQueue(t) }
    func playNext(_ t: Track) { player.playNext(t) }

    func nextTrack() {
        player.next()
    }

    // MARK: Downloads

    func downloadTrack(_ track: Track) {
        guard let client else { error = tr("error_login_required_download"); return }
        guard !downloadedIds.contains(track.id), !downloadingIds.contains(track.id) else { return }
        Task { await downloadInternal(track, client) }
    }

    func downloadAllTracks() {
        guard let client else { error = tr("error_login_required_download"); return }
        guard !isBulkDownloading else { return }
        let todo = withoutIgnored(tracks).filter { !downloadedIds.contains($0.id) && !downloadingIds.contains($0.id) }
        guard !todo.isEmpty else { return }
        runBulk(todo, client)
    }

    func refreshAllDownloads() {
        guard let client else { error = tr("error_login_required_download"); return }
        guard !isBulkDownloading, let server = prefs.serverUrl else { return }
        let list = offlineLibrary.tracks(server: server)
        guard !list.isEmpty else { return }
        runBulk(list, client, skipIfDownloaded: false)
    }

    private func runBulk(_ list: [Track], _ client: PurpleClient, skipIfDownloaded: Bool = true) {
        isBulkDownloadPaused = false
        isBulkDownloading = true
        bulkDownloadTask = Task {
            defer {
                isCancellingBulkDownload = false
                isBulkDownloading = false
                isBulkDownloadPaused = false
            }
            for track in list {
                while isBulkDownloadPaused && !Task.isCancelled { try? await sleep(seconds: Double(300) / 1000) }
                if Task.isCancelled { break }
                let skip = downloadingIds.contains(track.id) || (skipIfDownloaded && downloadedIds.contains(track.id))
                if !skip { await downloadInternal(track, client) }
            }
        }
    }

    func toggleBulkDownloadPause() {
        guard isBulkDownloading else { return }
        isBulkDownloadPaused.toggle()
    }

    func cancelBulkDownload() {
        guard isBulkDownloading || bulkDownloadTask != nil else { return }
        isCancellingBulkDownload = true
        downloader.cancelCurrent()
        bulkDownloadTask?.cancel()
        bulkDownloadTask = nil
        isBulkDownloading = false
        isBulkDownloadPaused = false
        downloadingIds = []
        downloadProgress = [:]
    }

    private func downloadInternal(_ track: Track, _ client: PurpleClient) async {
        guard let server = prefs.serverUrl else { return }
        downloadingIds.insert(track.id)
        downloadProgress[track.id] = 0
        defer {
            downloadingIds.remove(track.id)
            downloadProgress[track.id] = nil
        }
        do {
            try await downloader.download(client: client, track: track, server: server, library: offlineLibrary) { p in
                Task { @MainActor in
                    // Only publish whole-percent steps: each update redraws the visible lists.
                    guard self.downloadingIds.contains(track.id) else { return }
                    let old = self.downloadProgress[track.id] ?? 0
                    if p >= 1 || p - old >= 0.01 { self.downloadProgress[track.id] = p }
                }
            }
            refreshOfflineState()
        } catch is CancellationError {
        } catch let e as PurpleError {
            if !isCancellingBulkDownload { error = e.message }
        } catch {
            if !isCancellingBulkDownload && (error as? URLError)?.code != .cancelled {
                self.error = tr("error_download_failed", error.localizedDescription)
            }
        }
    }

    func removeDownload(_ track: Track) {
        guard let server = prefs.serverUrl else { return }
        offlineLibrary.remove(server: server, trackId: track.id)
        refreshOfflineState()
    }

    // MARK: Admin

    func uploadTrack(title: String, artist: String, genre: String, album: String,
                     music: Data, musicName: String, cover: Data?, coverName: String?) {
        guard let client else { return }
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            do {
                try await client.uploadTrack(title: title, artist: artist, genre: genre, album: album,
                                             music: music, musicName: musicName, cover: cover, coverName: coverName)
                loadLibrary()
            } catch {
                self.error = error.localizedDescription.nonBlank ?? "Upload failed"
            }
        }
    }

    func editTrack(_ id: Int, title: String, artist: String, genre: String, album: String, cover: Data?, coverName: String?) {
        guard let client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await client.editTrack(id: id, title: title, artist: artist, genre: genre, album: album, cover: cover, coverName: coverName)
                loadLibrary()
            } catch { self.error = error.localizedDescription }
        }
    }

    func deleteTrack(_ id: Int) {
        guard let client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await client.deleteTrack(id)
                loadLibrary()
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Playlists

    func canEditPlaylist(_ p: Playlist) -> Bool {
        isAdmin || (!p.creatorName.isEmpty && p.creatorName == prefs.savedUsername)
    }

    func playlist(_ id: Int) -> Playlist? { playlists.first { $0.id == id } }

    private func updatePlaylistLocally(_ updated: Playlist) {
        playlists = playlists.map { $0.id == updated.id ? updated : $0 }
    }

    func loadPlaylistTracks(_ playlist: Playlist) {
        guard let client else { return }
        Task {
            do {
                playlistTracks[playlist.id] = try await client.fetchPlaylistTracks(playlist.songIds)
            } catch { self.error = error.localizedDescription }
        }
    }

    func createPlaylist(_ name: String, isPublic: Bool) {
        guard let client else { return }
        Task {
            do {
                try await client.createPlaylist(name, isPublic: isPublic)
                loadLibrary()
            } catch { self.error = error.localizedDescription }
        }
    }

    func renamePlaylist(_ p: Playlist, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != p.name, let client else { return }
        Task {
            do {
                try await client.renamePlaylist(p.id, trimmed)
                var u = p; u.name = trimmed
                updatePlaylistLocally(u)
            } catch { self.error = error.localizedDescription }
        }
    }

    func setPlaylistVisibility(_ p: Playlist, _ isPublic: Bool) {
        guard isPublic != p.isPublic, let client else { return }
        Task {
            do {
                try await client.setPlaylistVisibility(p.id, isPublic)
                var u = p; u.isPublic = isPublic
                updatePlaylistLocally(u)
            } catch { self.error = error.localizedDescription }
        }
    }

    func reorderPlaylist(_ p: Playlist, _ newTracks: [Track]) {
        guard let client else { return }
        let ids = newTracks.map(\.id)
        playlistTracks[p.id] = newTracks
        Task {
            do {
                try await client.reorderPlaylist(p.id, ids)
                var u = p; u.songIds = ids
                updatePlaylistLocally(u)
            } catch {
                self.error = error.localizedDescription
                loadPlaylistTracks(p) // order didn't persist — reload so the UI doesn't drift
            }
        }
    }

    func addToPlaylist(_ p: Playlist, _ track: Track) {
        guard let client else { return }
        Task {
            do {
                try await client.addToPlaylist(p.id, track.id)
                if !p.songIds.contains(track.id) { var u = p; u.songIds.append(track.id); updatePlaylistLocally(u) }
                if var list = playlistTracks[p.id], !list.contains(where: { $0.id == track.id }) {
                    list.append(track); playlistTracks[p.id] = list
                }
                toast = tr("track_added")
            } catch { self.error = error.localizedDescription }
        }
    }

    func addTracksToPlaylist(_ p: Playlist, _ toAdd: [Track]) {
        guard !toAdd.isEmpty, let client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                for t in toAdd { try await client.addToPlaylist(p.id, t.id) }
                var u = p
                u.songIds += toAdd.map(\.id).filter { !p.songIds.contains($0) }
                updatePlaylistLocally(u)
                let existing = Set((playlistTracks[p.id] ?? []).map(\.id))
                playlistTracks[p.id, default: []] += toAdd.filter { !existing.contains($0.id) }
            } catch { self.error = error.localizedDescription }
        }
    }

    func removeFromPlaylist(_ p: Playlist, _ track: Track) {
        guard let client else { return }
        Task {
            do {
                try await client.removeFromPlaylist(p.id, track.id)
                var u = p; u.songIds.removeAll { $0 == track.id }
                updatePlaylistLocally(u)
                playlistTracks[p.id]?.removeAll { $0.id == track.id }
            } catch { self.error = error.localizedDescription }
        }
    }

    func deletePlaylist(_ p: Playlist) {
        guard let client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await client.deletePlaylist(p.id)
                loadLibrary()
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension AppTheme {
    func withAccent(_ accent: RGB?) -> AppTheme {
        guard let accent else { return self }
        var t = self
        t.accent = accent.color
        t.accentRGB = accent
        t.onAccent = ThemeUtils.readableOn(accent).color
        return t
    }
}

/// Live text of the search bar, kept out of AppModel's published state so typing only redraws
/// the search field itself; AppModel picks it up (debounced) as `searchQuery`.
@MainActor
final class SearchFieldState: ObservableObject {
    @Published var text = "" {
        didSet { if text != oldValue { owner?.searchFieldChanged(text) } }
    }
    fileprivate weak var owner: AppModel?
}
