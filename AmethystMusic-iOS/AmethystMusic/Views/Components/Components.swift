import SwiftUI

// MARK: - Artist names (port of ArtistNameText.kt)

/// Renders a (possibly multi-artist) field with each name individually tappable, joined by the
/// UI language's word for "and". Taps arrive as `amethyst-artist://` links and are routed to the
/// artist page by the `.handlesArtistLinks()` modifier installed at the root.
struct ArtistNameText: View, Equatable {
    // No @EnvironmentObject: one per list row used to re-render on every app-state change.
    // A language change rebuilds the whole UI anyway (RootView's .id(model.language)).
    @Environment(\.theme) private var theme
    let artist: String
    var suffix: String? = nil
    var color: Color? = nil
    var font: Font = .subheadline
    var enabled: Bool = true

    static func == (a: Self, b: Self) -> Bool {
        a.artist == b.artist && a.suffix == b.suffix && a.color == b.color && a.enabled == b.enabled
    }

    var body: some View {
        let lang = L10n.effectiveCode
        let names = ArtistUtils.splitArtistNames(ArtistUtils.fixEntities(artist, lang: lang))
        var text = AttributedString()
        for (i, name) in names.enumerated() {
            var part = AttributedString(name)
            if enabled, let url = ArtistLink.url(for: name) { part.link = url }
            text += part
            if i != names.count - 1 { text += AttributedString(" \(ArtistUtils.andWord(lang)) ") }
        }
        if let suffix { text += AttributedString(suffix) }
        return Text(text)
            .font(font)
            .foregroundStyle(color ?? theme.textMuted)
            .tint(color ?? theme.textMuted)
            .lineLimit(1)
    }
}

enum ArtistLink {
    static func url(for name: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "amethyst-artist"
        comps.host = "open"
        comps.queryItems = [URLQueryItem(name: "name", value: name)]
        return comps.url
    }

    static func name(from url: URL) -> String? {
        guard url.scheme == "amethyst-artist" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
    }
}

extension View {
    func handlesArtistLinks(_ model: AppModel) -> some View {
        environment(\.openURL, OpenURLAction { url in
            if let name = ArtistLink.name(from: url) {
                model.openArtist(name)
                return .handled
            }
            return .systemAction
        })
    }
}

// MARK: - Playing visualizer (port of PlayingVisualizer.kt)

struct PlayingVisualizer: View {
    var color: Color = .white
    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(color)
            .variableColorEffect()
    }
}

// MARK: - Track actions menu

/// The overflow menu shared by track rows, home cards and the queue — same items and order as
/// the Android DropdownMenu in TrackItem.kt / HomeScreen.kt.
struct TrackMenuItems: View {
    @EnvironmentObject private var model: AppModel
    let track: Track
    var showDownloadActions = true
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var showQueueActions = true

    var body: some View {
        if showQueueActions {
            Button { model.playNext(track) } label: { Label(tr("play_next"), systemImage: SFSymbol.compat("text.line.first.and.arrowtriangle.forward", fallback: "text.insert")) }
            Button { model.addToQueue(track) } label: { Label(tr("add_to_queue"), systemImage: "text.badge.plus") }
        }
        if !model.offlineOnlyMode {
            Button { model.trackToAddToPlaylist = track } label: { Label(tr("add_to_playlist"), systemImage: "music.note.list") }
        }
        if let onRemoveFromPlaylist {
            Button(role: .destructive, action: onRemoveFromPlaylist) { Label(tr("remove_from_playlist"), systemImage: "minus.circle") }
        }
        if model.adminModeEnabled && model.isAdmin && !model.offlineOnlyMode {
            Button { model.trackToEdit = track } label: { Label(tr("edit_metadata"), systemImage: "pencil") }
        }
        if showDownloadActions {
            if model.downloadedIds.contains(track.id) {
                Button(role: .destructive) { model.removeDownload(track) } label: { Label(tr("remove_download"), systemImage: "trash") }
            } else if !model.downloadingIds.contains(track.id) && !model.offlineOnlyMode {
                Button { model.downloadTrack(track) } label: { Label(tr("download"), systemImage: "arrow.down.circle") }
            }
        }
    }
}

// MARK: - Track row (port of TrackRow in TrackItem.kt)

struct TrackRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let track: Track
    var artistLinks: Bool = true
    var showDownloadActions = true
    var onRemoveFromPlaylist: (() -> Void)? = nil
    let onTap: () -> Void

    var body: some View {
        let isCurrent = model.player.currentTrack?.id == track.id
        let downloading = model.downloadingIds.contains(track.id)
        HStack(spacing: 14) {
            // Everything drawn for the row lives in an Equatable view built from plain values,
            // so the row only redraws when its own state changes (not on every app update).
            // Play is a real (plain-style) button over the song info only, next to the ⋯ Menu.
            // As an onTapGesture on the row, iOS 15 let it win over the Menu: tapping ⋯ played
            // the song (and sometimes didn't open the menu at all).
            Button(action: onTap) {
                TrackRowLabel(track: track, coverUrl: model.coverUrl(track), isCurrent: isCurrent,
                              isPlaying: isCurrent && model.player.isPlaying, downloading: downloading,
                              downloaded: model.downloadedIds.contains(track.id),
                              progress: downloading ? model.downloadProgress[track.id] : nil,
                              artistLinks: artistLinks, theme: theme)
                    .equatable()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                TrackMenuItems(track: track, showDownloadActions: showDownloadActions, onRemoveFromPlaylist: onRemoveFromPlaylist)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            TrackMenuItems(track: track, showDownloadActions: showDownloadActions, onRemoveFromPlaylist: onRemoveFromPlaylist)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { model.playNext(track) } label: { Label(tr("play_next"), systemImage: SFSymbol.compat("text.line.first.and.arrowtriangle.forward", fallback: "text.insert")) }
                .tint(theme.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { model.addToQueue(track) } label: { Label(tr("add_to_queue"), systemImage: "text.badge.plus") }
                .tint(.indigo)
        }
        .listRowBackground(isCurrent ? theme.panel.opacity(0.5) : Color.clear)
    }
}

private struct TrackRowLabel: View, Equatable {
    let track: Track
    let coverUrl: URL?
    let isCurrent: Bool
    let isPlaying: Bool
    let downloading: Bool
    let downloaded: Bool
    let progress: Double?
    let artistLinks: Bool
    let theme: AppTheme

    static func == (a: Self, b: Self) -> Bool {
        a.track.id == b.track.id && a.track.title == b.track.title && a.track.artist == b.track.artist
            && a.track.genre == b.track.genre && a.coverUrl == b.coverUrl && a.isCurrent == b.isCurrent
            && a.isPlaying == b.isPlaying && a.downloading == b.downloading && a.downloaded == b.downloaded
            && a.progress == b.progress && a.artistLinks == b.artistLinks && a.theme == b.theme
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                CoverImage(url: coverUrl)
                if isPlaying {
                    Color.black.opacity(0.4)
                    PlayingVisualizer()
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(.bold))
                    .foregroundStyle(isCurrent ? theme.accent : theme.text)
                    .lineLimit(1)
                ArtistNameText(artist: track.artist, suffix: " • \(track.genre)", font: .footnote, enabled: artistLinks)
                if downloading, let progress {
                    ProgressView(value: progress).tint(theme.accent).padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if downloading {
                ProgressView().tint(theme.accent)
            } else if downloaded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(theme.accent)
            }
        }
    }
}

// MARK: - Artist / album / playlist result rows

struct ArtistResultRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let artist: ArtistSummary

    var body: some View {
        Button { model.openArtist(artist.name) } label: {
            HStack(spacing: 14) {
                CoverImage(url: model.coverUrl(artist.coverTrack), placeholder: "person.fill")
                    .frame(width: 50, height: 50)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).font(.body.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Text(tr("tracks_count", artist.trackCount)).font(.footnote).foregroundStyle(theme.textMuted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.textMuted)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

struct AlbumResultRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let album: AlbumSummary

    var body: some View {
        Button { model.openAlbum(album.name) } label: {
            HStack(spacing: 14) {
                CoverImage(url: model.coverUrl(album.coverTrack), placeholder: "square.stack")
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.name).font(.body.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Text("\(tr("tracks_count", album.trackCount)) · \(album.coverTrack.artist)")
                        .font(.footnote).foregroundStyle(theme.textMuted).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.textMuted)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

struct PlaylistResultRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let playlist: Playlist

    var body: some View {
        Button { model.openPlaylist(playlist) } label: {
            HStack(spacing: 14) {
                CoverImage(url: model.playlistCovers(playlist, limit: 1).first, placeholder: "music.note.list")
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).font(.body.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    let count = tr("tracks_count", playlist.songIds.count)
                    Text(playlist.creatorName.isEmpty ? count : "\(count) · \(playlist.creatorName)")
                        .font(.footnote).foregroundStyle(theme.textMuted).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.textMuted)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}

// MARK: - Playlist mosaic (port of PlaylistMosaic)

struct PlaylistMosaic: View {
    @Environment(\.theme) private var theme
    let covers: [URL]

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            ZStack {
                theme.border
                if covers.count >= 4 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            CoverImage(url: covers[0]).frame(width: half, height: half)
                            CoverImage(url: covers[1]).frame(width: half, height: half)
                        }
                        HStack(spacing: 0) {
                            CoverImage(url: covers[2]).frame(width: half, height: half)
                            CoverImage(url: covers[3]).frame(width: half, height: half)
                        }
                    }
                } else if let first = covers.first {
                    CoverImage(url: first)
                } else {
                    Image(systemName: "music.note.list")
                        .font(.system(size: geo.size.width * 0.3))
                        .foregroundStyle(theme.textMuted)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Section header (port of SectionHeader in MainScreen.kt)

struct ResultSectionHeader: View {
    @Environment(\.theme) private var theme
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(theme.accent)
            .textCase(nil)
    }
}

// MARK: - Mini player (port of MiniPlayerBar.kt)

struct MiniPlayerBar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if let track = model.player.currentTrack {
            HStack(spacing: 12) {
                ZStack {
                    CoverImage(url: model.coverUrl(track))
                    if model.player.isPlaying {
                        Color.black.opacity(0.4)
                        PlayingVisualizer().scaleEffect(0.8)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Text(track.artist).font(.footnote).foregroundStyle(theme.accent).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button { model.player.previous() } label: {
                    Image(systemName: "backward.fill").font(.body)
                }
                .accessibilityLabel(tr("previous"))
                Button { model.player.togglePlayPause() } label: {
                    Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .replaceSymbolTransition()
                        .frame(width: 32)
                }
                .accessibilityLabel(model.player.isPlaying ? tr("pause") : tr("play"))
                Button { model.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.body)
                }
                .accessibilityLabel(tr("next"))
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { model.showFullPlayer = true }
        }
    }
}

// MARK: - Play all / shuffle (port of PlayControlsRow)

struct PlayControlsRow: View {
    @Environment(\.theme) private var theme
    let onPlayAll: () -> Void
    let onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlayAll) {
                Label(tr("play_all"), systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.accent)
            .foregroundStyle(theme.onAccent)
            Button(action: onShuffle) {
                Label(tr("shuffle"), systemImage: "shuffle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(theme.accent)
        }
        .controlSize(.large)
    }
}

// MARK: - Blurred hero header (artist / album / playlist pages)

struct BlurredHero<Center: View>: View {
    let backdrop: URL?
    @ViewBuilder let center: () -> Center

    var body: some View {
        // Sized by its content so titles and metadata are never cropped; the blurred cover
        // fills whatever height that ends up being.
        VStack(spacing: 10) { center() }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 24)
            .background {
                BlurredCoverImage(url: backdrop)
                    .overlay(Color.black.opacity(0.5))
            }
            .clipped()
    }
}

extension View {
    /// Applies the app's background behind lists/forms so native components pick up the theme.
    func themedBackground(_ theme: AppTheme) -> some View {
        hideScrollContentBackground()
            .background(theme.background.ignoresSafeArea())
    }
}
