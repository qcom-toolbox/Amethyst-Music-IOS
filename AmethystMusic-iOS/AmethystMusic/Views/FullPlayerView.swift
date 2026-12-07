import AVKit
import SwiftUI
import CoreImage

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
                // Shadow cast by a plain shape behind the cover: much cheaper than shadowing
                // the image itself, which re-renders the blur from the picture's pixels.
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(0.4)).shadow(color: .black.opacity(0.4), radius: 24, y: 12))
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
/// plain text when there are no timestamps. Like Android, it sits on a blurred copy of the
/// cover under a dark gradient, with white text and the current line in the cover's accent.
struct LyricsView: View {
    @EnvironmentObject private var model: AppModel
    let track: Track
    let baseTheme: AppTheme

    init(track: Track, theme: AppTheme) {
        self.track = track
        self.baseTheme = theme
    }

    /// White text over the darkened cover; the accent is lightened until it reads on black.
    /// With the blur turned off in Settings, the player's own colours are used as they are.
    private var theme: AppTheme {
        guard model.lyricsBlurBackground else { return baseTheme }
        var t = baseTheme
        let dark = RGB(r: 0.08, g: 0.08, b: 0.08)
        let (h, sat, startL) = baseTheme.accentRGB.hsl
        var l = startL
        var accent = baseTheme.accentRGB
        while RGB.contrast(accent, dark) < 7, l < 0.9 {
            l += 0.03
            accent = RGB.fromHSL(h, sat, l)
        }
        t.accent = accent.color
        t.accentRGB = accent
        t.onAccent = ThemeUtils.readableOn(accent).color
        t.text = .white
        t.textMuted = Color.white.opacity(0.7)
        return t
    }

    var body: some View {
        ZStack {
            // The background is attached with .background so it can never change the layout
            // of the lyrics and buttons (as a ZStack sibling, a wide blurred cover widened the
            // whole screen on iOS 15 and pushed the exit button off the edge).
            ClockObserver(clock: model.player.clock) { content }
                .background {
                    if model.lyricsBlurBackground {
                        BlurredCoverBackground(url: model.coverUrl(track))
                            .transition(.opacity)
                    }
                }
        }
    }

    private var content: some View {
        let player = model.player
        return         VStack(spacing: 0) {
            // Android's LRC header: exit on the left, centred title/artist, "LRC" badge on the right.
            HStack(spacing: 8) {
                Button { model.toggleLyrics() } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.title3.weight(.semibold)).foregroundStyle(theme.text)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(tr("exit_fullscreen"))
                VStack(spacing: 2) {
                    Text(track.title).font(.system(size: 16, weight: .bold)).foregroundStyle(theme.text).lineLimit(1)
                    Text(track.artist).font(.system(size: 13)).foregroundStyle(theme.text.opacity(0.7)).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                Text("LRC")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(theme.accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(width: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Group {
                if model.isLoadingLyrics {
                    VStack(spacing: 8) {
                        ProgressView().tint(theme.accent)
                        Text(tr("loading_lyrics")).foregroundStyle(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !model.parsedLyrics.isEmpty {
                    let lines = model.parsedLyrics
                    let current = max(0, (lines.lastIndex { $0.timeMs <= player.positionMs }) ?? 0)
                    SyncedLyricsList(lines: lines, current: current, theme: theme,
                                     alignment: LyricsAlignment(rawValue: model.lyricsAlignment) ?? .center) { player.seek(to: $0) }
                        .equatable()
                } else {
                    GeometryReader { geo in
                        ScrollView {
                            LyricText(text: model.lyrics ?? tr("no_lyrics"), size: 20, weight: .medium, lineSpacing: 8,
                                      color: theme.text, alignment: LyricsAlignment(rawValue: model.lyricsAlignment) ?? .center,
                                      width: max(geo.size.width - 48, 1))
                                .padding(24)
                        }
                    }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))

            VStack(spacing: 2) {
                Slider(value: Binding(get: { Double(player.positionMs) }, set: { player.seek(to: Int($0)) }),
                       in: 0...max(Double(player.durationMs), 1))
                    .tint(theme.accent)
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
    let alignment: LyricsAlignment
    let seek: (Int) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.lines.count == b.lines.count && a.lines.first?.timeMs == b.lines.first?.timeMs
            && a.theme == b.theme && a.alignment == b.alignment
    }

    var body: some View {
        // scrollTo also scrolls sideways on iOS 15, to line the row up with the anchor's x. Every
        // row is exactly as wide as the scroll view (padding inside the row), so there is
        // nothing to shift; before, text sat offset to the left until the list was touched.
        let anchor = UnitPoint(x: 0.5, y: 0.3)
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 20) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            let isCurrent = i == current
                            LyricText(text: line.text.isEmpty ? "♪" : line.text,
                                      size: isCurrent ? 24 : 18, weight: isCurrent ? .heavy : .regular,
                                      lineSpacing: isCurrent ? 6 : 4,
                                      color: isCurrent ? theme.accent : theme.text, alignment: alignment,
                                      width: max(geo.size.width - 48, 1))
                                .opacity(isCurrent ? 1 : 0.45)
                                .padding(.horizontal, 24)
                                .frame(width: geo.size.width)
                                .contentShape(Rectangle())
                                .id(i)
                                .onTapGesture { seek(line.timeMs) }
                        }
                    }
                    .frame(width: geo.size.width)
                    .padding(.top, 32)
                    .padding(.bottom, geo.size.height * 0.7)
                }
                .hideScrollIndicators()
                .onValueChange(of: current) { idx in
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(idx, anchor: anchor) }
                }
                .onAppear { proxy.scrollTo(current, anchor: anchor) }
            }
        }
    }
}

/// Lyrics alignment picked in Settings.
enum LyricsAlignment: Int {
    case left = 0, center, right, justified
}

/// One block of lyric text with the chosen alignment. SwiftUI's Text can't justify on iOS 15,
/// so justified text is drawn by a UILabel whose height is measured up front (a plain
/// UIViewRepresentable label doesn't size itself reliably inside a ScrollView there).
private struct LyricText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let lineSpacing: CGFloat
    let color: Color
    let alignment: LyricsAlignment
    let width: CGFloat

    var body: some View {
        if alignment == .justified {
            let attributed = JustifiedLabel.attributed(text, size: size, weight: weight, lineSpacing: lineSpacing)
            JustifiedLabel(attributed: attributed, color: UIColor(color))
                .frame(width: width, height: JustifiedLabel.height(of: attributed, width: width))
        } else {
            Text(text)
                .font(.system(size: size, weight: weight))
                .lineSpacing(lineSpacing)
                .multilineTextAlignment(alignment == .center ? .center : (alignment == .right ? .trailing : .leading))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
                // A fixed width (not maxWidth: .infinity) so a line always wraps to the screen.
                .frame(width: width,
                       alignment: alignment == .center ? .center : (alignment == .right ? .trailing : .leading))
        }
    }
}

private struct JustifiedLabel: UIViewRepresentable {
    let attributed: NSAttributedString
    let color: UIColor

    static func attributed(_ text: String, size: CGFloat, weight: Font.Weight, lineSpacing: CGFloat) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .justified
        style.lineSpacing = lineSpacing
        let uiWeight: UIFont.Weight = weight == .heavy ? .heavy : (weight == .medium ? .medium : (weight == .bold ? .bold : .regular))
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: uiWeight),
            .paragraphStyle: style,
        ])
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 1
    }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let text = NSMutableAttributedString(attributedString: attributed)
        text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: text.length))
        label.attributedText = text
    }
}

/// Full-screen blurred cover under a dark gradient (Android's `blur(50.dp)` + overlay). The blur
/// is rendered once per cover from a small copy with Core Image, so nothing is blurred live
/// while the lyrics scroll; that would be far too slow on older iPhones.
private struct BlurredCoverBackground: View {
    let url: URL?
    @State private var blurred: UIImage?

    var body: some View {
        // Sized by the black rectangle only; the aspect-filled cover is an overlay that's clipped.
        Color.black
            .overlay {
                if let blurred {
                    Image(uiImage: blurred).resizable().scaledToFill()
                        .transition(.opacity)
                }
            }
            .overlay {
                LinearGradient(colors: [Color.black.opacity(0.65), Color.black.opacity(0.45), Color.black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: url) {
            guard let url else { blurred = nil; return }
            if let hit = CoverBlur.cached(url) { blurred = hit; return }
            let result = await CoverBlur.image(for: url)
            withAnimation(.easeInOut(duration: 0.4)) { blurred = result }
        }
    }
}
