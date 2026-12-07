import SwiftUI

/// Port of `SettingsScreen.kt` as a native grouped Form, in the same section order. Like
/// Android, the shared search also filters the settings sections and shows matching songs below.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var showUpload = false
    @State private var confirmLogout = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2"
    }

    private var query: String { SearchText.prepareQuery(model.searchQuery) }

    private func matches(_ keys: [String]) -> Bool {
        query.isEmpty || keys.contains { SearchText.matches($0, query) }
    }

    var body: some View {
        let searching = !query.isEmpty
        let includeSettings = !searching || model.searchScope == .all
        let offline = model.offlineOnlyMode

        List {
            if includeSettings { settingsSections(offline: offline) }
            if searching {
                let tracks = offline ? model.filteredOfflineTracks : model.filteredTracks
                let artists = offline ? model.filteredOfflineArtists : model.filteredArtists
                let albums = offline ? model.filteredOfflineAlbums : model.filteredAlbums
                let playlists = offline ? [] : model.filteredPlaylists
                if !artists.isEmpty {
                    Section { ForEach(artists) { ArtistResultRow(artist: $0) } } header: { ResultSectionHeader(text: tr("search_artists_header")) }
                }
                if !albums.isEmpty {
                    Section { ForEach(albums) { AlbumResultRow(album: $0) } } header: { ResultSectionHeader(text: tr("search_albums_header")) }
                }
                if !playlists.isEmpty {
                    Section { ForEach(playlists) { PlaylistResultRow(playlist: $0) } } header: { ResultSectionHeader(text: tr("tab_playlists")) }
                }
                if !tracks.isEmpty {
                    Section {
                        ForEach(tracks) { t in TrackRow(track: t, artistLinks: model.listArtistLinksEnabled) { model.playTrack(t) } }
                    } header: { ResultSectionHeader(text: tr("search_songs_header")) }
                }
                if tracks.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty && !anySettingMatches(offline: offline) {
                    Text(tr("search_no_results", model.searchQuery.trimmingCharacters(in: .whitespaces)))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground(theme)
        .navigationTitle(tr("tab_settings"))
        .toolbar { MainHeaderToolbar(model: model) }
        .appSearchable(model, includePlaylists: !offline)
        .refreshable {
            model.recheckConnection()
            while model.isCheckingConnection { try? await sleep(seconds: Double(150) / 1000) }
        }
        .sheet(isPresented: $showUpload) { UploadSheet().environmentObject(model).environment(\.theme, theme) }
        .confirmationDialog(tr("logout"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(tr("logout"), role: .destructive) { model.logout() }
        }
    }

    private func anySettingMatches(offline: Bool) -> Bool {
        matches([tr("upload"), tr("language"), tr("theme_selection"), tr("audio"), tr("equalizer"), tr("default_playback_speed"),
                 tr("cache"), tr("refresh_cache"), tr("bulk_download"), tr("header_history"), tr("recently_played"),
                 tr("tab_library"), tr("artist_links"), tr("artist_links_lists"), tr("ignored_genres"), tr("connection"),
                 tr("check_connection"), tr("admin"), tr("account"), tr("logout"), tr("version"), version]
                + L10n.supported.map { tr($0.key) })
    }

    @ViewBuilder
    private func settingsSections(offline: Bool) -> some View {
        let row = theme.panel

        if !offline && matches([tr("upload")]) {
            Section {
                Button { showUpload = true } label: { Label(tr("upload"), systemImage: "square.and.arrow.up") }
            }
            .listRowBackground(row)
        }

        if matches([tr("language")] + L10n.supported.map { tr($0.key) }) {
            Section(tr("language")) {
                Picker(selection: Binding(get: { model.language }, set: { model.setLanguage($0) })) {
                    Text("System").tag("")
                    ForEach(L10n.supported, id: \.code) { lang in
                        Text(tr(lang.key)).tag(lang.code)
                    }
                } label: {
                    Label(tr("language"), systemImage: "globe")
                }
            }
            .listRowBackground(row)
        }

        if matches([tr("theme_selection"), tr("dynamic_theme_full_player_only"), tr("dynamic_theme_full_player_only_hint")] + ThemePreset.all.map(\.name)) {
            Section(tr("theme_selection")) {
                ThemeSwatchRow(selected: { preset in
                    if model.dynamicThemeEnabled { return preset.isDynamic }
                    return !preset.isDynamic && preset.background == model.backgroundColor && preset.useHarmony == model.useHarmony
                }) { preset in
                    withAnimation { model.setTheme(background: preset.background, harmony: preset.useHarmony, dynamic: preset.isDynamic) }
                }
                if model.dynamicThemeEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("dynamic_theme_fallback"))
                        Text(tr("dynamic_theme_fallback_hint")).font(.caption).foregroundStyle(theme.textMuted)
                    }
                    ThemeSwatchRow(presets: ThemePreset.all.filter { !$0.isDynamic }, selected: { preset in
                        preset.background == model.dynamicFallbackColor && preset.useHarmony == model.dynamicFallbackHarmony
                    }) { preset in
                        withAnimation { model.setDynamicFallback(preset.background, preset.useHarmony) }
                    }
                } else {
                    Toggle(isOn: Binding(get: { model.dynamicThemeFullPlayerOnly }, set: { model.setDynamicThemeFullPlayerOnly($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("dynamic_theme_full_player_only"))
                            Text(tr("dynamic_theme_full_player_only_hint")).font(.caption).foregroundStyle(theme.textMuted)
                        }
                    }
                }
            }
            .listRowBackground(row)
        }

        if matches([tr("lyrics"), tr("lyrics_blur_background"), tr("lyrics_blur_background_hint"), tr("lyrics_alignment")]) {
            Section(tr("lyrics")) {
                Toggle(isOn: Binding(get: { model.lyricsBlurBackground }, set: { model.setLyricsBlurBackground($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("lyrics_blur_background"))
                        Text(tr("lyrics_blur_background_hint")).font(.caption).foregroundStyle(theme.textMuted)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("lyrics_alignment"))
                    Picker(tr("lyrics_alignment"), selection: Binding(get: { model.lyricsAlignment }, set: { model.setLyricsAlignment($0) })) {
                        Image(systemName: "text.alignleft").accessibilityLabel(tr("align_left")).tag(0)
                        Image(systemName: "text.aligncenter").accessibilityLabel(tr("align_center")).tag(1)
                        Image(systemName: "text.alignright").accessibilityLabel(tr("align_right")).tag(2)
                        Image(systemName: "text.justify").accessibilityLabel(tr("align_justify")).tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .listRowBackground(row)
        }

        if matches([tr("audio"), tr("equalizer"), tr("default_playback_speed"), tr("default_playback_speed_description")]) {
            Section(tr("audio")) {
                RouteRow(route: .equalizer) { Label(tr("equalizer"), systemImage: "slider.vertical.3") }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("default_playback_speed"))
                            Text(tr("default_playback_speed_description")).font(.caption).foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        Text(formatSpeed(model.defaultPlaybackSpeed)).foregroundStyle(theme.accent).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(speedIndex) }, set: { model.setDefaultPlaybackSpeed(playbackSpeeds[Int($0.rounded())]) }),
                           in: 0...Double(playbackSpeeds.count - 1), step: 1)
                }
            }
            .listRowBackground(row)
        }

        if matches([tr("cache"), tr("refresh_cache"), tr("bulk_download")]) {
            Section(tr("cache")) {
                if !offline {
                    Button { model.refreshCache() } label: { Label(tr("refresh_cache"), systemImage: "arrow.clockwise") }
                }
                RouteRow(route: .bulkDownload) { Label(tr("bulk_download"), systemImage: "square.and.arrow.down.on.square") }
            }
            .listRowBackground(row)
        }

        if !offline && matches([tr("header_history"), tr("recently_played")]) {
            Section(tr("header_history")) {
                Button { model.openHistory() } label: { Label(tr("recently_played"), systemImage: "clock.arrow.circlepath") }
            }
            .listRowBackground(row)
        }

        if matches([tr("tab_library"), tr("artist_links"), tr("artist_links_hint"), tr("artist_links_lists"), tr("artist_links_lists_hint")]) {
            Section(tr("tab_library")) {
                Toggle(isOn: Binding(get: { model.artistLinksEnabled }, set: { model.setArtistLinks($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("artist_links"))
                        Text(tr("artist_links_hint")).font(.caption).foregroundStyle(theme.textMuted)
                    }
                }
                Toggle(isOn: Binding(get: { model.artistLinksInListsEnabled }, set: { model.setArtistLinksInLists($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("artist_links_lists"))
                        Text(tr("artist_links_lists_hint")).font(.caption).foregroundStyle(theme.textMuted)
                    }
                }
                .disabled(!model.artistLinksEnabled)
            }
            .listRowBackground(row)
        }

        if matches([tr("ignored_genres"), tr("ignored_genres_hint")] + model.ignorableGenres) {
            Section {
                let genres = model.ignorableGenres
                if genres.isEmpty {
                    Text(tr("ignored_genres_none_available")).foregroundStyle(theme.textMuted)
                } else {
                    GenreChips(genres: genres)
                    if !model.ignoredGenres.isEmpty {
                        Button(tr("ignored_genres_clear")) { model.clearIgnoredGenres() }
                    }
                }
            } header: {
                Text(tr("ignored_genres"))
            } footer: {
                Text(tr("ignored_genres_hint"))
            }
            .listRowBackground(row)
        }

        if matches([tr("connection"), tr("check_connection"), tr("connection_online"), tr("connection_offline")]) {
            Section(tr("connection")) {
                Button { model.recheckConnection() } label: {
                    HStack {
                        Label(tr("check_connection"), systemImage: model.isOnline ? "wifi" : "wifi.slash")
                        Spacer()
                        if model.isCheckingConnection {
                            ProgressView()
                        } else {
                            Text(tr(model.isOnline ? "connection_online" : "connection_offline"))
                                .font(.footnote)
                                .foregroundStyle(model.isOnline ? .green : .red)
                        }
                    }
                }
                .disabled(model.isCheckingConnection)
            }
            .listRowBackground(row)
        }

        if model.isAdmin && matches([tr("admin"), tr("admin_mode"), tr("admin_mode_hint")]) {
            Section(tr("admin")) {
                Toggle(isOn: Binding(get: { model.adminModeEnabled }, set: { model.setAdminMode($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("admin_mode"))
                        Text(tr("admin_mode_hint")).font(.caption).foregroundStyle(theme.textMuted)
                    }
                }
            }
            .listRowBackground(row)
        }

        if !offline && matches([tr("account"), tr("logout")]) {
            Section(tr("account")) {
                if let user = model.prefs.savedUsername {
                    KeyValueRow(tr("username"), value: user)
                }
                Button(role: .destructive) { confirmLogout = true } label: {
                    Label(tr("logout"), systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            .listRowBackground(row)
        }

        if matches([tr("version"), version]) {
            Section {
                KeyValueRow(tr("version"), value: version)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("about_made_by"))
                    Text(tr("about_backend"))
                    Text(tr("about_mysql"))
                    Text(tr("about_copyright"))
                }
                .font(.caption)
                .foregroundStyle(theme.textMuted)
            } header: {
                Text(tr("version"))
            }
            .listRowBackground(row)
        }
    }

    private var speedIndex: Int {
        playbackSpeeds.firstIndex(of: model.defaultPlaybackSpeed) ?? 2
    }
}

/// Horizontal row of round theme swatches (port of ThemePresetSwatch).
struct ThemeSwatchRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    var presets: [ThemePreset] = ThemePreset.all
    let selected: (ThemePreset) -> Bool
    let onSelect: (ThemePreset) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(presets) { preset in
                    let isSelected = selected(preset)
                    let accent = AppTheme.make(background: RGB(argb: preset.background), useHarmony: preset.useHarmony).accent
                    Button { onSelect(preset) } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                if preset.isDynamic {
                                    Circle().fill(AngularGradient(colors: [.purple, .blue, .teal, .pink, .orange, .purple], center: .center))
                                } else {
                                    Circle().fill(RGB(argb: preset.background).color)
                                }
                                Circle().strokeBorder(isSelected ? theme.accent : theme.border, lineWidth: isSelected ? 3 : 1)
                                if isSelected {
                                    Image(systemName: "checkmark").font(.headline.weight(.bold))
                                        .foregroundStyle(preset.isDynamic ? .white : accent)
                                }
                            }
                            .frame(width: 52, height: 52)
                            Text(preset.name)
                                .font(.caption2.weight(isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? theme.accent : theme.textMuted)
                                .lineLimit(1)
                        }
                        .frame(width: 72)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

/// Wrapping chips for the ignored-genres list.
struct GenreChips: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let genres: [String]

    var body: some View {
        ChipFlow(spacing: 8) {
            ForEach(genres, id: \.self) { genre in
                let ignored = model.ignoredGenres.contains(genre)
                Button { model.setGenreIgnored(genre, !ignored) } label: {
                    HStack(spacing: 4) {
                        if ignored { Image(systemName: "eye.slash").font(.caption2) }
                        Text(genre == Track.untaggedGenre ? tr("genre_other") : genre).font(.footnote)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(ignored ? theme.accent : theme.text)
                    .background(ignored ? theme.accent.opacity(0.2) : Color.clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(ignored ? theme.accent : theme.border))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

@available(iOS 16.0, *)
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Equalizer (port of EqualizerScreen.kt)

struct EqualizerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let eq = model.player.equalizer
        Form {
            Section {
                Toggle(tr("equalizer"), isOn: Binding(get: { eq.isEnabled }, set: { eq.setEnabled($0) }))
            }
            .listRowBackground(theme.panel)
            Section(tr("presets")) {
                Picker(tr("presets"), selection: Binding(get: { eq.currentPreset }, set: { if $0 >= 0 { eq.usePreset($0) } })) {
                    Text(tr("custom")).tag(-1)
                    ForEach(EqualizerManager.presets.indices, id: \.self) { i in
                        Text(EqualizerManager.presets[i].name).tag(i)
                    }
                }
            }
            .listRowBackground(theme.panel)
            .disabled(!eq.isEnabled)
            Section {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<5, id: \.self) { band in
                        VStack(spacing: 8) {
                            Text(String(format: "%+.1f dB", Double(eq.bandLevels[band]) / 100))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(theme.textMuted)
                            VerticalSlider(value: Binding(
                                get: { Double(eq.bandLevels[band]) },
                                set: { eq.setBandLevel(band, Int($0.rounded())) }),
                                range: Double(EqualizerManager.levelRange.lowerBound)...Double(EqualizerManager.levelRange.upperBound))
                                .frame(height: 220)
                            Text(frequencyLabel(EqualizerManager.bandFrequencies[band]))
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 12)
                Button { eq.reset() } label: { Label(tr("reset"), systemImage: "arrow.counterclockwise") }
            }
            .listRowBackground(theme.panel)
            .disabled(!eq.isEnabled)
        }
        .themedBackground(theme)
        .navigationTitle(tr("equalizer"))
    }

    private func frequencyLabel(_ hz: Float) -> String {
        hz >= 1000 ? String(format: "%gkHz", hz / 1000) : String(format: "%gHz", hz)
    }
}

struct VerticalSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            Slider(value: $value, in: range)
                .frame(width: geo.size.height)
                .rotationEffect(.degrees(-90))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(width: 44)
    }
}

// MARK: - Bulk download (port of BulkDownloadScreen.kt)

struct BulkDownloadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let tracks = model.offlineOnlyMode ? model.offlineTracks : model.tracks.sorted { $0.title.lowercased() < $1.title.lowercased() }
        List {
            Section {
                Text(tr("bulk_download_hint")).font(.footnote).foregroundStyle(theme.textMuted)
                if !model.offlineOnlyMode {
                    HStack {
                        Button { model.downloadAllTracks() } label: { Label(tr("download_all"), systemImage: "arrow.down.circle") }
                            .buttonStyle(.borderedProminent)
                        Button { model.refreshAllDownloads() } label: { Label(tr("refresh_all_downloads"), systemImage: "arrow.clockwise") }
                            .buttonStyle(.bordered)
                    }
                    .disabled(model.isBulkDownloading)
                }
                if model.isBulkDownloading {
                    HStack {
                        Button { model.toggleBulkDownloadPause() } label: {
                            Label(tr(model.isBulkDownloadPaused ? "resume_downloads" : "pause_downloads"),
                                  systemImage: model.isBulkDownloadPaused ? "play.fill" : "pause.fill")
                        }
                        .buttonStyle(.bordered)
                        Button(role: .destructive) { model.cancelBulkDownload() } label: {
                            Label(tr("cancel_all_downloads"), systemImage: "xmark")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if tracks.isEmpty {
                Text(tr("no_tracks_found")).foregroundStyle(theme.textMuted).listRowBackground(Color.clear)
            }
            ForEach(tracks) { track in
                let downloaded = model.downloadedIds.contains(track.id)
                let downloading = model.downloadingIds.contains(track.id)
                Button {
                    if downloaded { model.removeDownload(track) } else { model.downloadTrack(track) }
                } label: {
                    HStack(spacing: 12) {
                        CoverImage(url: model.coverUrl(track))
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.body.weight(.semibold)).foregroundStyle(theme.text).lineLimit(1)
                            Text(track.artist).font(.caption).foregroundStyle(theme.textMuted).lineLimit(1)
                            if downloading, let p = model.downloadProgress[track.id] {
                                ProgressView(value: p).tint(theme.accent)
                            }
                        }
                        Spacer()
                        if downloading {
                            ProgressView()
                        } else {
                            Image(systemName: downloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                                .font(.title3)
                                .foregroundStyle(downloaded ? theme.accent : theme.textMuted)
                                .accessibilityLabel(tr(downloaded ? "remove_download" : "download"))
                        }
                    }
                }
                .disabled(downloading)
                .listRowBackground(downloaded ? theme.accent.opacity(0.15) : Color.clear)
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .navigationTitle(tr("bulk_download"))
    }
}
