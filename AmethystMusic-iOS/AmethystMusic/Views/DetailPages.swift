import SwiftUI

// MARK: - Artist page (port of ArtistScreen.kt)

struct ArtistView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let name: String
    @State private var bio: ArtistBio?
    @State private var loadingBio = true

    var body: some View {
        let tracks = model.artistTracks(name)
        let banner = tracks.max { $0.id < $1.id }.flatMap(model.coverUrl)
        List {
            BlurredHero(backdrop: banner) {
                CoverImage(url: banner, placeholder: "person.fill")
                    .frame(width: 96, height: 96)
                    .clipShape(Circle())
                Text(name).font(.title.weight(.heavy)).foregroundStyle(.white).multilineTextAlignment(.center)
                Text(tr("tracks_count", tracks.count)).font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            .heroRow()
            if !tracks.isEmpty {
                PlayControlsRow(onPlayAll: { model.playAllGenerated(tracks, shuffled: false) },
                                onShuffle: { model.playAllGenerated(tracks, shuffled: true) })
                    .plainRow()
            }
            VStack(alignment: .leading, spacing: 8) {
                if loadingBio {
                    Text(tr("loading_biography")).font(.subheadline).foregroundStyle(theme.textMuted)
                } else if let bio {
                    Text(bio.extract).font(.subheadline).foregroundStyle(theme.text)
                    if let url = URL(string: bio.pageUrl) {
                        Link(tr("view_on_wikipedia"), destination: url).font(.footnote.weight(.bold)).foregroundStyle(theme.accent)
                    }
                } else {
                    Text(tr("no_description_available")).font(.subheadline).foregroundStyle(theme.textMuted)
                }
            }
            .plainRow()
            if tracks.isEmpty {
                Text(tr("no_tracks_found")).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity).plainRow()
            } else {
                ForEach(tracks) { track in
                    TrackRow(track: track, artistLinks: false) { model.playArtistTrack(track, in: tracks) }
                }
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .hiddenNavigationBarBackground()
        .task(id: name + model.currentLangCode) {
            loadingBio = true
            bio = await WikipediaClient.fetchBio(name, lang: model.currentLangCode)
            loadingBio = false
        }
    }
}

// MARK: - Album page (port of AlbumScreen.kt)

struct AlbumView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let name: String

    var body: some View {
        let tracks = model.albumTracks(name)
        let mostRecent = tracks.max { $0.id < $1.id }
        let cover = mostRecent.flatMap(model.coverUrl)
        List {
            BlurredHero(backdrop: cover) {
                CoverImage(url: cover, placeholder: "square.stack")
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.3)).shadow(radius: 12))
                Text(name).font(.title.weight(.heavy)).foregroundStyle(.white).multilineTextAlignment(.center)
                if let artist = mostRecent?.artist {
                    ArtistNameText(artist: artist, color: .white.opacity(0.9), font: .subheadline, enabled: model.artistLinksEnabled)
                }
                Text(tr("tracks_count", tracks.count)).font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            .heroRow()
            if !tracks.isEmpty {
                PlayControlsRow(onPlayAll: { model.playAllGenerated(tracks, shuffled: false) },
                                onShuffle: { model.playAllGenerated(tracks, shuffled: true) })
                    .plainRow()
                ForEach(tracks) { track in
                    TrackRow(track: track, artistLinks: model.listArtistLinksEnabled) { model.playAlbumTrack(track, in: tracks) }
                }
            } else {
                Text(tr("no_tracks_found")).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity).plainRow()
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .hiddenNavigationBarBackground()
    }
}

// MARK: - Playlist page (port of PlaylistScreen.kt)

struct PlaylistDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let playlistId: Int
    @State private var editMode: EditMode = .inactive
    @State private var renaming = false
    @State private var newName = ""
    @State private var showAddSongs = false

    var body: some View {
        if let playlist = model.playlist(playlistId) {
            content(playlist)
        } else {
            EmptyStateView(title: tr("no_playlists"), systemImage: "music.note.list")
                .themedBackground(theme)
        }
    }

    private func content(_ playlist: Playlist) -> some View {
        let tracks = model.playlistTracks[playlist.id] ?? []
        let canEdit = model.canEditPlaylist(playlist)
        let editing = editMode.isEditing
        return List {
            BlurredHero(backdrop: model.playlistCovers(playlist, limit: 1).first) {
                PlaylistMosaic(covers: model.playlistCovers(playlist))
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.3)).shadow(radius: 12))
                Button {
                    guard editing else { return }
                    newName = playlist.name
                    renaming = true
                } label: {
                    HStack(spacing: 6) {
                        Text(playlist.name).font(.title.weight(.heavy))
                        if editing { Image(systemName: "pencil").font(.headline) }
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(editing)
                HStack(spacing: 4) {
                    Text(tr("tracks_count", playlist.songIds.count))
                    Text("•")
                    Image(systemName: playlist.isPublic ? "globe" : "lock.fill")
                    Text(tr(playlist.isPublic ? "public_playlist" : "private_playlist"))
                    if !playlist.creatorName.isEmpty { Text("· \(playlist.creatorName)") }
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
            }
            .heroRow()

            if !tracks.isEmpty && !editing {
                PlayControlsRow(onPlayAll: { model.playAllBounded(tracks, shuffled: false) },
                                onShuffle: { model.playAllBounded(tracks, shuffled: true) })
                    .plainRow()
            }
            if editing {
                Button { showAddSongs = true } label: { Label(tr("add_song"), systemImage: "plus.circle.fill") }
                    .plainRow()
                Button {
                    model.setPlaylistVisibility(playlist, !playlist.isPublic)
                } label: {
                    Label(tr(playlist.isPublic ? "make_private" : "make_public"),
                          systemImage: playlist.isPublic ? "lock" : "globe")
                }
                .plainRow()
            }

            if tracks.isEmpty {
                Text(playlist.songIds.isEmpty ? tr("empty_playlist") : "")
                    .foregroundStyle(theme.textMuted)
                    .frame(maxWidth: .infinity)
                    .plainRow()
                    .overlay { if !playlist.songIds.isEmpty { ProgressView() } }
            } else {
                ForEach(tracks) { track in
                    TrackRow(track: track, artistLinks: model.listArtistLinksEnabled,
                             onRemoveFromPlaylist: canEdit ? { model.removeFromPlaylist(playlist, track) } : nil) {
                        if !editing { model.playPlaylistTrack(track, in: tracks) }
                    }
                }
                .onMove(perform: canEdit ? { from, to in
                    var reordered = tracks
                    reordered.move(fromOffsets: from, toOffset: to)
                    model.reorderPlaylist(playlist, reordered)
                } : nil)
                .onDelete(perform: canEdit ? { offsets in
                    offsets.map { tracks[$0] }.forEach { model.removeFromPlaylist(playlist, $0) }
                } : nil)
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .environment(\.editMode, $editMode)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .hiddenNavigationBarBackground()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if canEdit {
                    Button {
                        withAnimation { editMode = editing ? .inactive : .active }
                    } label: {
                        Text(editing ? tr("done") : tr("edit")).fontWeight(editing ? .bold : .regular)
                    }
                }
            }
        }
        .refreshable { model.loadPlaylistTracks(playlist) }
        .task { if model.playlistTracks[playlist.id] == nil { model.loadPlaylistTracks(playlist) } }
        .alert(tr("playlist_name"), isPresented: $renaming) {
            TextField(tr("playlist_name"), text: $newName)
            Button(tr("done")) { model.renamePlaylist(playlist, newName) }
            Button(tr("close"), role: .cancel) {}
        }
        .sheet(isPresented: $showAddSongs) {
            AddSongsSheet(playlist: playlist, existing: Set(tracks.map(\.id)))
                .environmentObject(model)
                .environment(\.theme, theme)
        }
    }
}

// MARK: - History page (port of HistoryScreen.kt)

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let history = model.listenHistory
        List {
            if history.isEmpty {
                Text(tr("history_empty")).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity).padding(.top, 40).plainRow()
            } else {
                PlayControlsRow(onPlayAll: { model.playAllBounded(history, shuffled: false) },
                                onShuffle: { model.playAllBounded(history, shuffled: true) })
                    .plainRow()
                ForEach(history) { track in
                    TrackRow(track: track, artistLinks: model.listArtistLinksEnabled) { model.playHistoryTrack(track) }
                }
            }
        }
        .listStyle(.plain)
        .themedBackground(theme)
        .navigationTitle(tr("recently_played"))
    }
}

extension View {
    func plainRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
    }

    func heroRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
    }
}
