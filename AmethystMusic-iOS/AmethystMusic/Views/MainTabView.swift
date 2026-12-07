import SwiftUI

/// Port of `MainScreen.kt` + `AppBottomBar`: five native tabs (Home, Library, Playlists,
/// Offline, Settings — only Offline/Settings in offline-only mode), each with its own
/// NavigationStack, a shared search query, and the mini player above the tab bar.
struct MainTabView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let tabs = TabView(selection: tabSelection) {
            if !model.offlineOnlyMode {
                tabRoot(.home) { HomeView() }
                    .tabItem { Label(tr("tab_home"), systemImage: "music.note") }
                    .tag(AppTab.home)
                tabRoot(.library) { LibraryView() }
                    .tabItem { Label(tr("tab_library"), systemImage: SFSymbol.compat("music.note.square.stack", fallback: "square.stack")) }
                    .tag(AppTab.library)
                tabRoot(.playlists) { PlaylistsView() }
                    .tabItem { Label(tr("tab_playlists"), systemImage: "music.note.list") }
                    .tag(AppTab.playlists)
            }
            tabRoot(.offline) { OfflineView() }
                .tabItem { Label(tr("tab_offline"), systemImage: "arrow.down.circle") }
                .tag(AppTab.offline)
            tabRoot(.settings) { SettingsView() }
                .tabItem { Label(tr("tab_settings"), systemImage: "gearshape") }
                .tag(AppTab.settings)
        }

        Group {
            if #available(iOS 26.1, *) {
                // Only shown while something is loaded, like the Android mini player.
                tabs.tabViewBottomAccessory(isEnabled: model.player.currentTrack != nil) {
                    MiniPlayerBar()
                }
            } else {
                tabs
            }
        }
        .handlesArtistLinks(model)
        .fullScreenCover(isPresented: $model.showFullPlayer) {
            FullPlayerView()
                .environmentObject(model)
                .handlesArtistLinks(model)
        }
        .sheet(item: $model.trackToAddToPlaylist) { track in
            AddToPlaylistSheet(track: track).environmentObject(model).environment(\.theme, theme)
        }
        .sheet(item: $model.trackToEdit) { track in
            EditTrackSheet(track: track).environmentObject(model).environment(\.theme, theme)
        }
        .alert(tr("connection_lost"), isPresented: $model.showOfflineConfirmation) {
            Button(tr("switch_offline")) { model.confirmOfflineMode() }
            Button(tr("stay_here"), role: .cancel) { model.dismissOfflineConfirmation() }
        }
        .alert(tr("app_name"), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(tr("close"), role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .overlay(alignment: .top) { ToastView() }
    }

    /// Re-selecting the current tab pops it to its root and closes the search, like Android.
    private var tabSelection: Binding<AppTab> {
        Binding(get: { model.selectedTab }, set: { tab in
            if tab == model.selectedTab {
                model.paths[tab] = []
                model.searchQuery = ""
            }
            model.selectedTab = tab
        })
    }

    @ViewBuilder
    private func tabRoot<Content: View>(_ tab: AppTab, @ViewBuilder content: @escaping () -> Content) -> some View {
        RouteStack(path: model.path(tab)) {
            content()
                .modifier(TabSwitchFade(tab: tab, selected: model.selectedTab))
                .safeAreaInset(edge: .bottom) { LegacyMiniPlayerInset() }
        }
    }
}

/// The native tab bar switches tabs with no animation. This fades a tab's content in (with a
/// small lift) whenever that tab becomes selected. Only opacity/offset are animated, which is
/// cheap even on old iPhones, and going back within a tab doesn't trigger it.
private struct TabSwitchFade: ViewModifier {
    let tab: AppTab
    let selected: AppTab
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
            .onValueChange(of: selected) { newTab in
                guard newTab == tab else { return }
                var noAnimation = Transaction()
                noAnimation.disablesAnimations = true
                withTransaction(noAnimation) { shown = false }
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.22)) { shown = true }
                }
            }
    }
}

/// Before iOS 26.1 (no tabViewBottomAccessory(isEnabled:)) the mini player sits just above the tab bar.
struct LegacyMiniPlayerInset: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let visible = model.player.currentTrack != nil
        if #unavailable(iOS 26.1) {
            // Slides up when the first song starts instead of appearing abruptly.
            Group {
                if visible {
                    VStack(spacing: 0) {
                        Divider()
                        MiniPlayerBar().padding(.vertical, 2)
                    }
                    .background(.bar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.25), value: visible)
        }
    }
}

struct ToastView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if let message = model.toast {
            Text(message)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: message) {
                    try? await sleep(seconds: 2.5)
                    withAnimation { model.toast = nil }
                }
        }
    }
}

// MARK: - Shared header toolbar

/// The header row from MainScreen.kt: site name (or "Offline"), the Offline / Go Online chip,
/// and the Library filter menu.
///
/// The model is passed in rather than read with @EnvironmentObject: on iOS 15, toolbar content
/// doesn't receive the view's environment objects, and reading one crashed the app
/// ("No ObservableObject of type AppModel found") as soon as the main screen appeared.
struct MainHeaderToolbar: ToolbarContent {
    @ObservedObject var model: AppModel
    var showFilter = false

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if model.offlineOnlyMode {
                if model.isOnline {
                    Button { model.exitOfflineMode() } label: { Label(tr("go_online"), systemImage: "wifi") }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            } else {
                if !model.isOnline {
                    Button { model.confirmOfflineMode() } label: { Label(tr("tab_offline"), systemImage: "icloud.slash") }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if showFilter { FilterSortMenu().environmentObject(model) }
            }
        }
    }
}

/// Port of `FilterSortMenu` — sort order plus multi-select genre filter.
struct FilterSortMenu: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Menu {
            Picker("Sort by", selection: $model.sortOrder) {
                Text(tr("sort_popularity")).tag(SortOrder.popularity)
                Text(tr("sort_title")).tag(SortOrder.titleAsc)
                Text(tr("sort_artist")).tag(SortOrder.artistAsc)
                Text(tr("sort_newest")).tag(SortOrder.dateUploadDesc)
                Text(tr("sort_oldest")).tag(SortOrder.dateUploadAsc)
            }
            .pickerStyle(.inline)
            Section(tr("label_genre")) {
                Button {
                    model.selectedGenres = []
                } label: {
                    if model.selectedGenres.isEmpty { Label(tr("genre_all"), systemImage: "checkmark") } else { Text(tr("genre_all")) }
                }
                ForEach(model.genres, id: \.self) { genre in
                    Button { model.toggleGenre(genre) } label: {
                        if model.selectedGenres.contains(genre) { Label(genre, systemImage: "checkmark") } else { Text(genre) }
                    }
                }
            }
        } label: {
            Image(systemName: model.selectedGenres.isEmpty
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .keepMenuOpenOnSelection()
        .accessibilityLabel(tr("filter_sort"))
    }
}

// MARK: - Search

extension View {
    /// The shared search bar + scope chips used by every tab.
    @ViewBuilder
    func appSearchable(_ model: AppModel, includePlaylists: Bool = true) -> some View {
        let field = model.searchField
        let query = Binding(get: { field.text }, set: { field.text = $0 })
        let scope = Binding(get: { model.searchScope }, set: { model.searchScope = $0 })
        let scopes = SearchScope.allCases.filter { includePlaylists || $0 != .playlists }
        let base = searchable(text: query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: tr("search_placeholder"))
        if #available(iOS 16.4, *) {
            base.searchScopes(scope, activation: .onTextEntry) {
                ForEach(scopes, id: \.self) { Text(tr($0.labelKey)).tag($0) }
            }
        } else {
            // Native scope bar isn't available: a segmented control under the search field instead.
            base.safeAreaInset(edge: .top) {
                if !model.searchQuery.isEmpty {
                    Picker("", selection: scope) {
                        ForEach(scopes, id: \.self) { Text(tr($0.labelKey)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(.bar)
                }
            }
        }
    }
}

/// Port of the `TrackList` composable used for search results, the Library and Offline lists:
/// artist / album / playlist result sections above the songs.
struct TrackResultsList<Header: View>: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let tracks: [Track]
    var artists: [ArtistSummary] = []
    var albums: [AlbumSummary] = []
    var playlists: [Playlist] = []
    var showEmptyState = true
    /// Non-nil for plain Library/Offline browsing: the visible list becomes the queue.
    var browsingList: [Track]? = nil
    var refresh: (() async -> Void)? = nil
    @ViewBuilder var header: () -> Header

    var body: some View {
        let hasSections = !artists.isEmpty || !albums.isEmpty || !playlists.isEmpty
        let linkArtists = model.listArtistLinksEnabled
        List {
            header()
            if !artists.isEmpty {
                Section { ForEach(artists) { ArtistResultRow(artist: $0) } } header: { ResultSectionHeader(text: tr("search_artists_header")) }
            }
            if !albums.isEmpty {
                Section { ForEach(albums) { AlbumResultRow(album: $0) } } header: { ResultSectionHeader(text: tr("search_albums_header")) }
            }
            if !playlists.isEmpty {
                Section { ForEach(playlists) { PlaylistResultRow(playlist: $0) } } header: { ResultSectionHeader(text: tr("tab_playlists")) }
            }
            if showEmptyState && tracks.isEmpty && !hasSections {
                Text(tr("no_tracks_found"))
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(tracks) { track in
                    TrackRow(track: track, artistLinks: linkArtists) {
                        model.playTrack(track, browsingList: browsingList)
                    }
                }
            } header: {
                if !tracks.isEmpty && hasSections { ResultSectionHeader(text: tr("search_songs_header")) }
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .refreshable { await refresh?() }
    }
}

extension TrackResultsList where Header == EmptyView {
    init(tracks: [Track], artists: [ArtistSummary] = [], albums: [AlbumSummary] = [], playlists: [Playlist] = [],
         showEmptyState: Bool = true, browsingList: [Track]? = nil, refresh: (() async -> Void)? = nil) {
        self.init(tracks: tracks, artists: artists, albums: albums, playlists: playlists, showEmptyState: showEmptyState,
                  browsingList: browsingList, refresh: refresh, header: { EmptyView() })
    }
}

/// Search results shown by Home and Playlists while a query is typed.
struct OnlineSearchResults: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        TrackResultsList(tracks: model.filteredTracks, artists: model.filteredArtists, albums: model.filteredAlbums,
                         playlists: model.filteredPlaylists, refresh: { await model.refresh() })
    }
}

// MARK: - Tabs

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let searching = !model.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let list = model.filteredTracks
        TrackResultsList(tracks: list, artists: model.filteredArtists, albums: model.filteredAlbums,
                         playlists: model.filteredPlaylists,
                         browsingList: searching ? nil : list,
                         refresh: { await model.refresh() })
            .overlay { if model.isLoading && model.tracks.isEmpty { ProgressView() } }
            .navigationTitle(model.siteName)
            .toolbar { MainHeaderToolbar(model: model, showFilter: true) }
            .appSearchable(model)
    }
}

struct OfflineView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let searching = !model.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
        let list = model.filteredOfflineTracks
        TrackResultsList(tracks: list, artists: model.filteredOfflineArtists, albums: model.filteredOfflineAlbums,
                         browsingList: searching ? nil : list,
                         refresh: {
                             model.recheckConnection()
                             while model.isCheckingConnection { try? await sleep(seconds: Double(150) / 1000) }
                         })
            .navigationTitle(model.offlineOnlyMode ? tr("tab_offline") : model.siteName)
            .toolbar { MainHeaderToolbar(model: model) }
            .appSearchable(model, includePlaylists: false)
    }
}
