import Combine
import AVFoundation
import MediaPlayer
import UIKit
import os

/// Port of `MusicPlayer.kt` on top of AVPlayer. Keeps the Android queue model: a canonical
/// `queue`, a pre-generated `shuffledQueue` when shuffle is on, bounded queues (library,
/// playlists) vs. generated queues that top themselves up, and a `boundaryIndex` so repeat-all on
/// an artist/album loops just that page's own tracks. Lock screen / Control Center controls
/// replace the Android MediaSession notification; AirPlay replaces Google Cast.
@MainActor
final class MusicPlayer: ObservableObject {
    let equalizer = EqualizerManager()
    private var forwarders = Set<AnyCancellable>()

    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    /// Position/duration live in their own object so the 4 Hz ticks only redraw the views that
    /// show progress (seek bars, synced lyrics), not every screen observing the player.
    let clock = PlaybackClock()
    private(set) var positionMs: Int {
        get { clock.positionMs }
        set { if clock.positionMs != newValue { clock.positionMs = newValue } }
    }
    private(set) var durationMs: Int {
        get { clock.durationMs }
        set { if clock.durationMs != newValue { clock.durationMs = newValue } }
    }
    @Published private(set) var queue: [Track] = []
    /// The active playback order: shuffledQueue when shuffle is on, queue otherwise.
    @Published private(set) var activeQueue: [Track] = []
    /// 0 = off, 1 = repeat all, 2 = repeat one.
    @Published private(set) var loopMode = 0
    @Published private(set) var shuffle = false
    @Published private(set) var playbackSpeed: Float = 1

    private let player = AVPlayer()
    private var queueIndex = 0
    private var shuffledQueue: [Track] = []
    private var shuffleIndex = 0
    private var canGrow = false
    private var boundaryIndex = 0
    private var generator: ((Track, Set<Int>, [String], Int) -> [Track])?
    private var toppingUp = false
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var failObserver: NSObjectProtocol?
    private static let log = Logger(subsystem: "com.amethyst-music.ios", category: "player")
    /// Bumped on every load so async work (fallback downloads) for a replaced item is dropped.
    private var loadToken = 0
    /// When the current item was created / became ready, to spot items that "end" instantly.
    private var itemLoadedAt = Date()
    private var itemReadyAt: Date?
    private var seekedSinceLoad = false
    /// True while the current item is the downloaded-file fallback for a stream that failed.
    private var playingFallback = false
    private var fallbackFile: URL?
    /// Downloads a stream to a local file with a proper extension; used when AVPlayer can't
    /// stream a URL directly (set by AppModel to go through PurpleClient's URLSession).
    var fallbackDownloader: ((URL) async throws -> URL)?
    enum PlaybackFailure {
        /// Bad stream, server down, unsupported format.
        case loadFailed
        /// The device has no audio output at all (e.g. some iOS virtual machines): nothing can play.
        case noAudioOutput
    }
    /// Called when the current item can't be played; playback stops on that track.
    var onPlaybackError: ((Track, PlaybackFailure) -> Void)?
    private var artworkTask: Task<Void, Never>?
    private var artworkCache: (Int, MPMediaItemArtwork)?

    var streamUrlProvider: ((Track) -> URL?)?
    var coverUrlProvider: ((Track) -> URL?)?
    var onIncrementPlay: ((Track) -> Void)?

    private static let targetUpcoming = 150
    private static let lowWatermark = 30

    init() {
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        equalizer.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &forwarders)
        // Items are created without the EQ tap while the EQ is off; add it when it's turned on.
        equalizer.$isEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard enabled, let self, let item = self.player.currentItem, item.audioMix == nil else { return }
                self.equalizer.attach(to: item)
            }
            .store(in: &forwarders)
        configureAudioSession()
        setupRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleRouteChange(note) }
        }
    }

    private func activeList() -> [Track] { shuffle ? shuffledQueue : queue }
    private var activeIndex: Int {
        get { shuffle ? shuffleIndex : queueIndex }
        set {
            if shuffle {
                shuffleIndex = newValue
                if shuffledQueue.indices.contains(newValue) {
                    let id = shuffledQueue[newValue].id
                    queueIndex = queue.firstIndex { $0.id == id } ?? 0
                }
            } else {
                queueIndex = newValue
            }
        }
    }

    // MARK: Audio session

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            isPlaying = false
        } else if let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
            resume()
        }
        updateNowPlaying()
    }

    /// Mirrors ExoPlayer's handleAudioBecomingNoisy: pause when headphones are unplugged.
    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        pause()
    }

    // MARK: Loading

    private func makeItem(url: URL) -> AVPlayerItem {
        var options: [String: Any] = [:]
        if !url.isFileURL, let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            options[AVURLAssetHTTPCookiesKey] = cookies
        }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        // The EQ tap is only inserted when the EQ is on: a tap in the render chain is one more
        // thing that can break playback, and it does nothing while the EQ is off anyway.
        if equalizer.isEnabled { equalizer.attach(to: item) }
        return item
    }

    private func load(index: Int, autoplay: Bool, startMs: Int = 0) {
        let list = activeList()
        guard !list.isEmpty else { return }
        let safe = min(max(index, 0), list.count - 1)
        activeIndex = safe
        let track = list[safe]
        currentTrack = track
        positionMs = startMs
        durationMs = track.duration * 1000
        guard let url = streamUrlProvider?(track) else { return }
        start(url: url, track: track, autoplay: autoplay, startMs: startMs, isFallback: false)
        maybeTopUp()
    }

    private func start(url: URL, track: Track, autoplay: Bool, startMs: Int, isFallback: Bool) {
        loadToken += 1
        let token = loadToken
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        if !isFallback, let old = fallbackFile {
            try? FileManager.default.removeItem(at: old)
            fallbackFile = nil
        }
        playingFallback = isFallback
        itemLoadedAt = Date()
        itemReadyAt = nil
        seekedSinceLoad = startMs > 0
        let item = makeItem(url: url)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.loadToken == token else { return }
                self.handleTrackEnded(item: item, track: track)
            }
        }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self, self.loadToken == token else { return }
                self.handleLoadFailure(track: track, item: item, reason: "failed to play to end: \(error.map { "\($0)" } ?? "unknown")")
            }
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.loadToken == token, self.player.currentItem === item else { return }
                    if status == .readyToPlay {
                        if self.itemReadyAt == nil { self.itemReadyAt = Date() }
                    } else if status == .failed {
                        self.handleLoadFailure(track: track, item: item, reason: "item failed: \(item.error.map { "\($0)" } ?? "unknown")")
                    }
                }
            }
        }
        Self.log.info("loading track \(track.id, privacy: .public) from \(isFallback ? "downloaded file" : "stream", privacy: .public)")
        player.replaceCurrentItem(with: item)
        if startMs > 0 { player.seek(to: CMTime(value: CMTimeValue(startMs), timescale: 1000)) }
        if autoplay { resume() } else { isPlaying = false }
        updateNowPlaying()
    }

    /// An item that "ends" almost as soon as it started didn't really play: the stream couldn't
    /// be decoded or rendered. Advancing would just burn through the whole queue.
    private func endedTooEarly(item: AVPlayerItem, track: Track) -> Bool {
        if seekedSinceLoad { return false }
        let expected = track.duration > 0 ? Double(track.duration) : (item.duration.isNumeric ? item.duration.seconds : 0)
        guard expected >= 3 else { return false } // genuinely tiny files can end fast
        let rate = Double(max(playbackSpeed, 0.25))
        let wall = Date().timeIntervalSince(itemReadyAt ?? itemLoadedAt)
        if wall < min(1.0, expected / rate / 2) { return true }
        // Played position far short of the track length (decoder gave up early).
        let played = item.currentTime().isNumeric ? item.currentTime().seconds : 0
        if played < min(1.0, expected / 4) { return true }
        // Media clock running far faster than real time: nothing is actually being rendered
        // (e.g. no usable audio output), the item just races to its end.
        return played > 5 && wall > 0 && played / wall > rate * 4
    }

    /// First failure of a remote stream: download the file through our own URLSession (server
    /// cookies, self-signed certificates, a real file extension) and play it from disk. Second
    /// failure, or a local file failing: stop on the current track and tell the user.
    private func handleLoadFailure(track: Track, item: AVPlayerItem, reason: String) {
        let errorLog = item.errorLog()?.events.map { "\($0.errorStatusCode) \($0.errorDomain) \($0.errorComment ?? "")" }.joined(separator: "; ") ?? ""
        Self.log.error("track \(track.id, privacy: .public) \(reason, privacy: .public) [\(errorLog, privacy: .public)]")
        let token = loadToken
        player.pause()
        if Self.hasNoAudioOutput {
            // Retrying from a downloaded file can't help: there's nowhere to play the sound.
            Self.log.error("no audio output route on this device")
            stopOnError(track, .noAudioOutput)
            return
        }
        if !playingFallback, let url = streamUrlProvider?(track), !url.isFileURL, let downloader = fallbackDownloader {
            playingFallback = true // don't retry twice if several failure signals arrive
            Task { @MainActor in
                do {
                    let file = try await downloader(url)
                    guard self.loadToken == token else { try? FileManager.default.removeItem(at: file); return }
                    self.fallbackFile = file
                    Self.log.info("track \(track.id, privacy: .public) retrying from \(file.lastPathComponent, privacy: .public)")
                    self.start(url: file, track: track, autoplay: true, startMs: 0, isFallback: true)
                } catch {
                    guard self.loadToken == token else { return }
                    Self.log.error("track \(track.id, privacy: .public) download fallback failed: \(String(describing: error), privacy: .public)")
                    self.stopOnError(track, .loadFailed)
                }
            }
            return
        }
        stopOnError(track, .loadFailed)
    }

    /// True when the audio session reports no output port (no speaker, headphones, AirPlay...).
    private static var hasNoAudioOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.isEmpty
    }

    private func stopOnError(_ track: Track, _ failure: PlaybackFailure) {
        loadToken += 1 // ignore any further signals from the dead item
        player.pause()
        isPlaying = false
        updateNowPlaying()
        onPlaybackError?(track, failure)
    }

    private func tick(_ time: CMTime) {
        guard currentTrack != nil else { return }
        if time.isNumeric { positionMs = Int(time.seconds * 1000) }
        if let d = player.currentItem?.duration, d.isNumeric, d.seconds > 0 {
            durationMs = Int(d.seconds * 1000)
        }
        let playing = player.timeControlStatus != .paused
        if playing != isPlaying { isPlaying = playing; updateNowPlaying() }
    }

    private func handleTrackEnded(item: AVPlayerItem, track: Track) {
        if endedTooEarly(item: item, track: track) {
            handleLoadFailure(track: track, item: item, reason: "ended after \(String(format: "%.2f", Date().timeIntervalSince(itemReadyAt ?? itemLoadedAt)))s")
            return
        }
        seekedSinceLoad = false
        if loopMode == 2 {
            player.seek(to: .zero)
            resume()
            if let t = currentTrack { onIncrementPlay?(t) }
            return
        }
        advance(userInitiated: false)
    }

    private func advance(userInitiated: Bool) {
        let list = activeList()
        guard !list.isEmpty else { return }
        var next = activeIndex + 1
        // Repeat-all on a bounded context (artist/album) that has grown a generated
        // continuation: loop just the bounded content.
        if !shuffle && loopMode == 1 && boundaryIndex > 0 && next == boundaryIndex { next = 0 }
        if next < list.count {
            load(index: next, autoplay: true)
            onIncrementPlay?(list[next])
        } else if loopMode == 1 {
            load(index: 0, autoplay: true)
            onIncrementPlay?(list[0])
        } else {
            // Bounded queue exhausted with repeat off: stop at the end.
            player.pause()
            if !userInitiated { player.seek(to: .zero) }
            isPlaying = false
            updateNowPlaying()
        }
    }

    // MARK: Queue entry points

    /// Plays a bounded queue (plain library/offline browsing, or a playlist) — never grows.
    func playQueue(_ tracks: [Track], startIndex: Int) {
        canGrow = false
        boundaryIndex = 0
        generator = nil
        startQueue(tracks, startIndex: startIndex)
    }

    /// Plays [prefix] then keeps the queue topped up with generated batches.
    func playGenerated(_ prefix: [Track], startIndex: Int, generator: @escaping (Track, Set<Int>, [String], Int) -> [Track]) {
        canGrow = true
        boundaryIndex = prefix.count > 1 ? prefix.count : 0
        self.generator = generator
        startQueue(prefix, startIndex: startIndex)
    }

    private func startQueue(_ tracks: [Track], startIndex: Int) {
        queue = tracks
        guard !tracks.isEmpty else { return }
        queueIndex = min(max(startIndex, 0), tracks.count - 1)
        if shuffle {
            let start = tracks[queueIndex]
            var rest = tracks
            rest.remove(at: queueIndex)
            shuffledQueue = [start] + rest.shuffled()
            shuffleIndex = 0
            activeQueue = shuffledQueue
            load(index: 0, autoplay: true)
        } else {
            shuffledQueue = []
            shuffleIndex = 0
            activeQueue = tracks
            load(index: queueIndex, autoplay: true)
        }
    }

    /// Tops up a generated queue once fewer than `lowWatermark` tracks remain.
    private func maybeTopUp() {
        guard canGrow, !toppingUp, let generator else { return }
        if loopMode == 1 && boundaryIndex > 0 { return }
        let remaining = activeList().count - 1 - activeIndex
        guard remaining < Self.lowWatermark, let seed = queue.last else { return }
        toppingUp = true
        let exclude = Set(queue.map(\.id))
        let recent = queue.suffix(3).map(\.artist)
        let batch = max(Self.targetUpcoming - remaining, Self.lowWatermark)
        Task.detached(priority: .userInitiated) {
            let more = generator(seed, exclude, recent, batch)
            await MainActor.run {
                self.toppingUp = false
                guard self.canGrow, !more.isEmpty else { return }
                self.queue += more
                if self.shuffle { self.shuffledQueue += more.shuffled() }
                self.activeQueue = self.activeList()
            }
        }
    }

    /// Places [track] at the very end of the queue (or plays it if nothing is playing).
    func addToQueue(_ track: Track) {
        guard currentTrack != nil else { playQueue([track], startIndex: 0); return }
        removeFutureDuplicates(track.id)
        queue.append(track)
        if shuffle { shuffledQueue.append(track) }
        activeQueue = activeList()
    }

    /// Inserts [track] right after the current one (or plays it if nothing is playing).
    func playNext(_ track: Track) {
        guard let current = currentTrack else { playQueue([track], startIndex: 0); return }
        removeFutureDuplicates(track.id)
        let qInsert = min(max((queue.firstIndex { $0.id == current.id } ?? -1) + 1, 0), queue.count)
        queue.insert(track, at: qInsert)
        if shuffle {
            shuffledQueue.insert(track, at: min(shuffleIndex + 1, shuffledQueue.count))
        } else {
            queueIndex = queue.firstIndex { $0.id == current.id } ?? queueIndex
        }
        activeQueue = activeList()
    }

    private func removeFutureDuplicates(_ trackId: Int) {
        let currentId = currentTrack?.id
        let qCur = queue.firstIndex { $0.id == currentId } ?? -1
        queue = queue.enumerated().filter { !($0.element.id == trackId && $0.offset > qCur) }.map(\.element)
        if shuffle {
            shuffledQueue = shuffledQueue.enumerated().filter { !($0.element.id == trackId && $0.offset > shuffleIndex) }.map(\.element)
        } else if qCur >= 0 {
            queueIndex = qCur
        }
        activeQueue = activeList()
    }

    func playTrackAt(_ index: Int) {
        let list = activeList()
        guard !list.isEmpty else { return }
        let target = min(max(index, 0), list.count - 1)
        load(index: target, autoplay: true)
        onIncrementPlay?(list[target])
    }

    // MARK: Transport

    private func resume() {
        try? AVAudioSession.sharedInstance().setActive(true)
        player.playImmediately(atRate: playbackSpeed)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func togglePlayPause() {
        if player.timeControlStatus != .paused || isPlaying {
            pause()
        } else if currentTrack != nil {
            if player.currentItem == nil || player.currentItem?.status == .failed {
                load(index: activeIndex, autoplay: true)
            } else { resume() }
        }
    }

    func seek(to ms: Int) {
        player.seek(to: CMTime(value: CMTimeValue(ms), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        seekedSinceLoad = true
        positionMs = ms
        updateNowPlaying()
    }

    func next() {
        advance(userInitiated: true)
    }

    func previous() {
        let list = activeList()
        guard !list.isEmpty else { return }
        if positionMs > 3000 { seek(to: 0); return }
        let prev = activeIndex - 1
        let target = prev >= 0 ? prev : list.count - 1 // wrap to the end at the very start
        load(index: target, autoplay: true)
        onIncrementPlay?(list[target])
    }

    @discardableResult
    func toggleLoop() -> Int {
        loopMode = (loopMode + 1) % 3
        if loopMode != 1 { maybeTopUp() }
        return loopMode
    }

    func setPlaybackSpeed(_ speed: Float) {
        playbackSpeed = speed
        if #available(iOS 16.0, *) { player.defaultRate = speed }
        if player.timeControlStatus != .paused { player.rate = speed }
        updateNowPlaying()
    }

    func toggleShuffle() { setShuffle(!shuffle) }

    /// Only reorders what hasn't played yet: everything up to and including the current track
    /// stays put; on a bounded context with a generated continuation each side of the boundary
    /// is shuffled separately.
    func setShuffle(_ enabled: Bool) {
        shuffle = enabled
        guard !queue.isEmpty, let current = currentTrack else {
            activeQueue = activeList()
            return
        }
        let cur = queue.firstIndex { $0.id == current.id } ?? 0
        if enabled {
            let prefix = Array(queue[0...cur])
            let tail: [Track]
            if boundaryIndex > cur + 1 && boundaryIndex < queue.count {
                tail = Array(queue[(cur + 1)..<boundaryIndex]).shuffled() + Array(queue[boundaryIndex...]).shuffled()
            } else {
                tail = Array(queue[(cur + 1)...]).shuffled()
            }
            shuffledQueue = prefix + tail
            shuffleIndex = cur
            queueIndex = cur
        } else {
            queueIndex = cur
            shuffledQueue = []
            shuffleIndex = 0
        }
        activeQueue = activeList()
    }

    func stop() {
        loadToken += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        currentTrack = nil
        positionMs = 0
        durationMs = 0
        canGrow = false
        boundaryIndex = 0
        generator = nil
        queue = []
        shuffledQueue = []
        activeQueue = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Now Playing / remote commands

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { if self?.isPlaying == false { self?.togglePlayPause() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: Int(e.positionTime * 1000)) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album ?? track.genre,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackSpeed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackSpeed),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let (id, art) = artworkCache, id == track.id {
            info[MPMediaItemPropertyArtwork] = art
        } else {
            loadArtwork(for: track)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        guard let url = coverUrlProvider?(track) else { return }
        artworkTask = Task {
            guard let image = await ImageLoader.shared.image(for: url), !Task.isCancelled else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.artworkCache = (track.id, art)
            if self.currentTrack?.id == track.id { self.updateNowPlaying() }
        }
    }
}

@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var positionMs = 0
    @Published fileprivate(set) var durationMs = 0
}
