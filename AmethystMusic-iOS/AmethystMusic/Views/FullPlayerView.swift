import AVKit
import SwiftUI

/// Port of `FullPlayerScreen.kt`: artwork, title/artist, seek bar, shuffle/prev/play/next/loop,
/// lyrics toggle, more menu (playback speed + add to playlist), Up Next queue. AirPlay's route
/// picker replaces the Google Cast button.
struct FullPlayerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var scrubbing: Double?

    var body: some View {
        let theme = model.playerTheme
        let player = model.player
        ZStack {
            LinearGradient(colors: [theme.gradientTop, theme.background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: theme)

            if let track = player.currentTrack {
                if model.showLyrics {
                    LyricsView(track: track, theme: theme)
                        .transition(.opacity)
                } else {
                    playerBody(track, theme)
                        .transition(.opacity)
                }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .environment(\.theme, theme)
        .tint(theme.accent)
        .preferredColorScheme(theme.isLight ? .light : .dark)
        .animation(.easeInOut(duration: 0.25), value: model.showLyrics)
        .sheet(isPresented: $showQueue) {
            QueueSheet().environmentObject(model).environment(\.theme, theme).handlesArtistLinks(model)
        }
        .sheet(item: Binding(get: { model.trackToAddToPlaylist }, set: { model.trackToAddToPlaylist = $0 })) { track in
            AddToPlaylistSheet(track: track).environmentObject(model).environment(\.theme, theme)
        }
        .gesture(DragGesture(minimumDistance: 40).onEnded { v in
            if v.translation.height > 120 && abs(v.translation.width) < 80 { close() }
        })
    }

    private func close() {
        model.showLyrics = false
        dismiss()
    }

    @ViewBuilder
    private func playerBody(_ track: Track, _ theme: AppTheme) -> some View {
        let player = model.player
        VStack(spacing: 0) {
            // Top bar
            HStack {
                Button(action: close) {
                    Image(systemName: "chevron.down").font(.title2.weight(.semibold))
                }
                .accessibilityLabel(tr("close_player"))
                Spacer()
                Text(tr("now_playing")).font(.caption.weight(.bold)).kerning(1.5).foregroundStyle(theme.textMuted)
                Spacer()
                AirPlayButton(tint: UIColor(theme.text)).frame(width: 32, height: 32)
                Button { model.toggleLyrics() } label: {
                    Image(systemName: "quote.bubble").font(.title3)
                        .foregroundStyle(model.showLyrics ? theme.accent : theme.text)
                }
                .accessibilityLabel(tr("lyrics"))
                Menu {
                    Menu {
                        Picker(tr("playback_speed"), selection: Binding(get: { player.playbackSpeed }, set: { player.setPlaybackSpeed($0) })) {
                            ForEach(playbackSpeeds, id: \.self) { Text(formatSpeed($0)).tag($0) }
                        }
                    } label: {
                        Label("\(tr("playback_speed")) · \(formatSpeed(player.playbackSpeed))", systemImage: SFSymbol.compat("gauge.with.dots.needle.67percent", fallback: "speedometer"))
                    }
                    if !model.offlineOnlyMode {
                        Button { model.trackToAddToPlaylist = track } label: { Label(tr("add_to_playlist"), systemImage: "text.badge.plus") }
                    }
                    if let album = track.album {
                        Button { model.openAlbum(album) } label: { Label(album, systemImage: "square.stack") }
                    }
                    TrackMenuItems(track: track, showQueueActions: false)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel(tr("more_options"))
            }
            .foregroundStyle(theme.text)
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Spacer(minLength: 16)

            CoverImage(url: model.coverUrl(track))
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.88)
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: player.isPlaying)
                .padding(.horizontal, 28)
                .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                    if v.translation.width < -60 { model.nextTrack() } else if v.translation.width > 60 { player.previous() }
                })

            Spacer(minLength: 16)

            // Title / artist
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.title2.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                ArtistNameText(artist: track.artist, color: theme.accent, font: .body, enabled: model.artistLinksEnabled)
                if let album = track.album {
                    Button { model.openAlbum(album) } label: {
                        Text(album).font(.subheadline).foregroundStyle(theme.textMuted).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)

            // Seek bar
            ClockObserver(clock: player.clock) {
                let duration = max(Double(player.durationMs), 1)
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { scrubbing ?? Double(player.positionMs) },
                                          set: { scrubbing = $0 }),
                           in: 0...duration) { editing in
                        if !editing, let s = scrubbing {
                            player.seek(to: Int(s))
                            scrubbing = nil
                        }
                    }
                    HStack {
                        Text(formatTime(Int(scrubbing ?? Double(player.positionMs))))
                        Spacer()
                        Text(formatTime(player.durationMs))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.textMuted)
                }
                .padding(.horizontal, 28)
                .padding(.top, 16)
            }

            TransportControls(theme: theme)
                .padding(.horizontal, 28)
                .padding(.top, 8)

            Button { showQueue = true } label: {
                VStack(spacing: 2) {
                    Image(systemName: "chevron.up").font(.footnote.weight(.bold))
                    Text(tr("up_next")).font(.footnote.weight(.semibold))
                }
                .foregroundStyle(theme.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Shuffle / previous / play-pause / next / loop row, shared by the player and lyrics views.
struct TransportControls: View {
    @EnvironmentObject private var model: AppModel
    let theme: AppTheme

    var body: some View {
        let player = model.player
        HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.title3)
                    .foregroundStyle(player.shuffle ? theme.accent : theme.textMuted)
            }
            .accessibilityLabel(tr("shuffle"))
            Spacer()
            Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                .accessibilityLabel(tr("previous"))
            Spacer()
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .replaceSymbolTransition()
                    .foregroundStyle(theme.onAccent)
                    .frame(width: 72, height: 72)
                    .background(theme.accent, in: Circle())
            }
            .accessibilityLabel(player.isPlaying ? tr("pause") : tr("play"))
            Spacer()
            Button { model.nextTrack() } label: { Image(systemName: "forward.fill").font(.title) }
                .accessibilityLabel(tr("next"))
            Spacer()
            Button { player.toggleLoop() } label: {
                Image(systemName: player.loopMode == 2 ? "repeat.1" : "repeat").font(.title3)
                    .foregroundStyle(player.loopMode == 0 ? theme.textMuted : theme.accent)
            }
            .accessibilityLabel(tr("loop"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.text)
    }
}

/// Port of `LrcGuiOverlay`: synced lyrics that follow playback (tap a line to seek), or the
/// plain text when there are no timestamps.
struct LyricsView: View {
    @EnvironmentObject private var model: AppModel
    let track: Track
    let theme: AppTheme

    var body: some View {
        ClockObserver(clock: model.player.clock) { content }
    }

    private var content: some View {
        let player = model.player
        return         VStack(spacing: 0) {
            HStack(spacing: 12) {
                CoverImage(url: model.coverUrl(track))
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.headline).foregroundStyle(theme.text).lineLimit(1)
                    Text(track.artist).font(.subheadline).foregroundStyle(theme.accent).lineLimit(1)
                }
                Spacer()
                Button { model.toggleLyrics() } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.title3).foregroundStyle(theme.text)
                }
                .accessibilityLabel(tr("exit_fullscreen"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Group {
                if model.isLoadingLyrics {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(tr("loading_lyrics")).foregroundStyle(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !model.parsedLyrics.isEmpty {
                    let lines = model.parsedLyrics
                    let current = max(0, (lines.lastIndex { $0.timeMs <= player.positionMs }) ?? 0)
                    SyncedLyricsList(lines: lines, current: current, theme: theme) { player.seek(to: $0) }
                        .equatable()
                } else {
                    ScrollView {
                        Text(model.lyrics ?? tr("no_lyrics"))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(24)
                    }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))

            VStack(spacing: 2) {
                Slider(value: Binding(get: { Double(player.positionMs) }, set: { player.seek(to: Int($0)) }),
                       in: 0...max(Double(player.durationMs), 1))
                HStack {
                    Text(formatTime(player.positionMs))
                    Spacer()
                    Text(formatTime(player.durationMs))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 28)
            TransportControls(theme: theme)
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
    }
}

/// Port of the Up Next bottom sheet.
struct QueueSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let queue = model.player.activeQueue
        let currentId = model.player.currentTrack?.id
        CompatNavigation {
            ScrollViewReader { proxy in
                List {
                    if queue.isEmpty {
                        Text(tr("no_tracks_found")).foregroundStyle(theme.textMuted)
                    }
                    ForEach(Array(queue.enumerated()), id: \.offset) { index, track in
                        TrackRow(track: track, artistLinks: false, showDownloadActions: true) {
                            model.player.playTrackAt(index)
                            dismiss()
                        }
                        .id(index)
                        .opacity(track.id == currentId ? 1 : 0.95)
                    }
                }
                .listStyle(.plain)
                .themedBackground(theme)
                .onAppear {
                    if let idx = queue.firstIndex(where: { $0.id == currentId }) { proxy.scrollTo(idx, anchor: .top) }
                }
            }
            .navigationTitle(tr("queue"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("done")) { dismiss() } } }
        }
        .mediumSheet(allowLarge: true)
        .visibleDragIndicator()
    }
}

struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = tint
        view.activeTintColor = tint
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = tint
    }
}

/// Re-renders its content whenever the playback position/duration ticks.
struct ClockObserver<Content: View>: View {
    @ObservedObject var clock: PlaybackClock
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// The synced lyric lines. Kept apart (and Equatable) so it only redraws when the current
/// line changes, not on every playback tick. The current line sits about a third of the way
/// down; the first lines start at the top instead of below a screen of empty space.
private struct SyncedLyricsList: View, Equatable {
    let lines: [LyricLine]
    let current: Int
    let theme: AppTheme
    let seek: (Int) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.lines.count == b.lines.count && a.lines.first?.timeMs == b.lines.first?.timeMs
            && a.theme == b.theme
    }

    private static let anchor = UnitPoint(x: 0, y: 0.3)

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(i == current ? theme.text : theme.textMuted.opacity(i < current ? 0.5 : 0.8))
                                .scaleEffect(i == current ? 1.0 : 0.96, anchor: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(i)
                                .onTapGesture { seek(line.timeMs) }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 32)
                    .padding(.bottom, geo.size.height * 0.7)
                }
                .hideScrollIndicators()
                .onValueChange(of: current) { idx in
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(idx, anchor: Self.anchor) }
                }
                .onAppear { proxy.scrollTo(current, anchor: Self.anchor) }
            }
        }
    }
}
