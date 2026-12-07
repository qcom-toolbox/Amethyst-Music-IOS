import SwiftUI

/// Port of `HomeScreen.kt`: Recommended / Popular / Hidden Gems carousels, swapped for search
/// results while a query is typed.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if model.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HomeSection(title: tr("home_for_you"), tracks: model.homeRecommended)
                        HomeSection(title: tr("home_popular"), tracks: model.homePopular)
                        HomeSection(title: tr("home_hidden_gems"), tracks: model.homeHiddenGems)
                    }
                    .padding(.bottom, 24)
                }
                .background(theme.background.ignoresSafeArea())
                .refreshable { await model.refresh() }
            } else {
                OnlineSearchResults()
            }
        }
        .navigationTitle(model.siteName)
        .toolbar {
            MainHeaderToolbar(model: model)
            ToolbarItem(placement: .primaryAction) { FilterSortMenu().environmentObject(model) }
        }
        .appSearchable(model)
    }
}

struct HomeSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let title: String
    let tracks: [Track]

    var body: some View {
        if !tracks.isEmpty || model.isLoading {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        if tracks.isEmpty {
                            ForEach(0..<6, id: \.self) { _ in HomeTrackCardPlaceholder() }
                                .transition(.opacity)
                        } else {
                            ForEach(tracks) { HomeTrackCard(track: $0) }
                                .transition(.opacity)
                        }
                    }
                    // Cards fade in over the placeholders instead of popping in.
                    .animation(.easeOut(duration: 0.3), value: tracks.isEmpty)
                    .padding(.horizontal, 16)
                    .scrollTargetLayoutCompat()
                }
                .viewAlignedScrolling()
            }
            .padding(.vertical, 16)
        }
    }
}

struct HomeTrackCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // ⋯ sits beside the title, not on top of the cover: on iOS 15 a Menu layered over the
            // cover's play button / long-press menu never received its taps.
            Button { model.playTrack(track) } label: {
                CoverImage(url: model.coverUrl(track))
                    .frame(width: 140, height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .contextMenuCompat { TrackMenuItems(track: track) } preview: {
                CoverImage(url: model.coverUrl(track)).frame(width: 260, height: 260)
            }
            HStack(alignment: .top, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    ArtistNameText(artist: track.artist, font: .caption, enabled: model.artistLinksEnabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    TrackMenuItems(track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 28, height: 34)
                        .contentShape(Rectangle())
                }
            }
            .padding(.top, 4)
        }
        .frame(width: 140)
    }
}

struct HomeTrackCardPlaceholder: View {
    @Environment(\.theme) private var theme
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 12).frame(width: 140, height: 140)
            RoundedRectangle(cornerRadius: 4).frame(width: 112, height: 14)
            RoundedRectangle(cornerRadius: 4).frame(width: 70, height: 12)
        }
        .foregroundStyle(theme.border.opacity(dim ? 0.35 : 0.8))
        .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { dim = true } }
    }
}

// MARK: - Playlists tab (port of PlaylistGrid / PlaylistCard)

struct PlaylistsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var showCreate = false

    var body: some View {
        Group {
            if model.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                ScrollView {
                    if model.playlists.isEmpty {
                        Text(tr("no_playlists"))
                            .foregroundStyle(theme.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 120)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                            ForEach(model.playlists) { PlaylistCard(playlist: $0) }
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .background(theme.background.ignoresSafeArea())
                .refreshable { await model.refresh() }
            } else {
                OnlineSearchResults()
            }
        }
        .navigationTitle(model.siteName)
        .toolbar {
            MainHeaderToolbar(model: model)
            ToolbarItem(placement: .primaryAction) {
                Button { showCreate = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel(tr("create_playlist"))
            }
        }
        .appSearchable(model)
        .sheet(isPresented: $showCreate) {
            CreatePlaylistSheet().environmentObject(model).environment(\.theme, theme)
        }
    }
}

struct PlaylistCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let playlist: Playlist
    @State private var confirmDelete = false

    var body: some View {
        Button { model.openPlaylist(playlist) } label: {
            VStack(alignment: .leading, spacing: 8) {
                PlaylistMosaic(covers: model.playlistCovers(playlist))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                        Text(tr("tracks_count", playlist.songIds.count)).font(.caption).foregroundStyle(theme.textMuted)
                    }
                    Spacer(minLength: 4)
                    if !playlist.isPublic {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(theme.textMuted)
                            .accessibilityLabel(tr("private_playlist"))
                    }
                }
            }
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if model.canEditPlaylist(playlist) {
                Button(role: .destructive) { confirmDelete = true } label: { Label(tr("delete_playlist"), systemImage: "trash") }
            }
        }
        .confirmationDialog(tr("delete_playlist"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("delete_playlist"), role: .destructive) { model.deletePlaylist(playlist) }
        } message: {
            Text(playlist.name)
        }
    }
}
