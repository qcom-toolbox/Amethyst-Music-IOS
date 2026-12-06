import Combine
import AVFoundation
import MediaToolbox
import os

/// iOS stand-in for Android's `android.media.audiofx.Equalizer` (+ `EqualizerManager.kt` and
/// `EqualizerPreferences.kt`): the same five bands, ±15 dB range (in millibels, like Android),
/// and the stock AOSP presets. Audio is filtered in an MTAudioProcessingTap attached to each
/// AVPlayerItem, so it works for both streamed and downloaded tracks.
final class EqualizerManager: ObservableObject {
    static let bandFrequencies: [Float] = [60, 230, 910, 3600, 14000]
    static let levelRange: ClosedRange<Int> = -1500...1500

    /// AOSP's default preset table (millibels per band).
    static let presets: [(name: String, levels: [Int])] = [
        ("Normal", [300, 0, 0, 0, 300]),
        ("Classical", [500, 300, -200, 400, 400]),
        ("Dance", [600, 0, 200, 400, 100]),
        ("Flat", [0, 0, 0, 0, 0]),
        ("Folk", [300, 0, 0, 200, -100]),
        ("Heavy Metal", [400, 100, 900, 300, 0]),
        ("Hip Hop", [500, 300, 0, 100, 300]),
        ("Jazz", [400, 200, -200, 200, 500]),
        ("Pop", [-100, 200, 500, 100, -200]),
        ("Rock", [500, 300, -100, 300, 500]),
    ]

    @Published private(set) var isEnabled: Bool
    @Published private(set) var bandLevels: [Int]
    /// -1 means custom.
    @Published private(set) var currentPreset: Int

    let shared = EQSharedState()
    private let defaults = UserDefaults(suiteName: "equalizer_prefs") ?? .standard

    init() {
        isEnabled = defaults.bool(forKey: "enabled")
        currentPreset = defaults.object(forKey: "preset_index") as? Int ?? -1
        bandLevels = (0..<5).map { UserDefaults(suiteName: "equalizer_prefs")?.integer(forKey: "band_\($0)") ?? 0 }
        if currentPreset >= 0 && currentPreset < Self.presets.count {
            bandLevels = Self.presets[currentPreset].levels
        }
        sync()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: "enabled")
        sync()
    }

    func setBandLevel(_ band: Int, _ level: Int) {
        bandLevels[band] = level
        defaults.set(level, forKey: "band_\(band)")
        currentPreset = -1 // Moving a band breaks the preset
        defaults.set(-1, forKey: "preset_index")
        sync()
    }

    func usePreset(_ index: Int) {
        guard Self.presets.indices.contains(index) else { return }
        bandLevels = Self.presets[index].levels
        currentPreset = index
        defaults.set(index, forKey: "preset_index")
        sync()
    }

    func reset() {
        for i in 0..<5 { defaults.set(0, forKey: "band_\(i)") }
        bandLevels = [0, 0, 0, 0, 0]
        currentPreset = -1
        defaults.set(-1, forKey: "preset_index")
        sync()
    }

    private func sync() {
        shared.update(enabled: isEnabled, gainsDb: bandLevels.map { Float($0) / 100 })
    }

    /// Attaches an EQ tap to [item] once its audio track is known.
    func attach(to item: AVPlayerItem) {
        let shared = self.shared
        Task { @MainActor in
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  let tap = EQTap.make(shared: shared) else { return }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]
            item.audioMix = mix
        }
    }
}

/// os_unfair_lock with a stable address (OSAllocatedUnfairLock needs iOS 16).
final class UnfairLock: @unchecked Sendable {
    private let pointer: os_unfair_lock_t = {
        let p = os_unfair_lock_t.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()

    deinit {
        pointer.deinitialize(count: 1)
        pointer.deallocate()
    }

    func lock() { os_unfair_lock_lock(pointer) }
    func unlock() { os_unfair_lock_unlock(pointer) }
}

/// Settings read from the audio thread.
final class EQSharedState: @unchecked Sendable {
    private let lock = UnfairLock()
    private var enabled = false
    private var gains: [Float] = [0, 0, 0, 0, 0]
    private var version = 0

    func update(enabled: Bool, gainsDb: [Float]) {
        lock.lock()
        self.enabled = enabled
        self.gains = gainsDb
        version += 1
        lock.unlock()
    }

    func snapshot() -> (Bool, [Float], Int) {
        lock.lock(); defer { lock.unlock() }
        return (enabled, gains, version)
    }
}

/// Per-item processing state: five RBJ peaking biquads per channel.
final class EQProcessor {
    let shared: EQSharedState
    var sampleRate: Double = 44100
    var channels = 2
    var isFloat = true
    var coeffs: [[Float]] = [] // per band: b0 b1 b2 a1 a2 (normalized)
    var state: [[Float]] = []  // per channel*band: x1 x2 y1 y2
    var appliedVersion = -1
    var active = false

    init(shared: EQSharedState) { self.shared = shared }

    func prepare(sampleRate: Double, channels: Int, isFloat: Bool) {
        self.sampleRate = sampleRate
        self.channels = max(1, channels)
        self.isFloat = isFloat
        state = Array(repeating: [0, 0, 0, 0], count: self.channels * 5)
        appliedVersion = -1
    }

    private func recompute(_ gains: [Float]) {
        coeffs = EqualizerManager.bandFrequencies.enumerated().map { i, f in
            let freq = min(Double(f), sampleRate * 0.45)
            let a = pow(10, Double(gains[i]) / 40)
            let w0 = 2 * Double.pi * freq / sampleRate
            let alpha = sin(w0) / (2 * 1.0)
            let cw = cos(w0)
            let a0 = 1 + alpha / a
            return [Float((1 + alpha * a) / a0), Float(-2 * cw / a0), Float((1 - alpha * a) / a0),
                    Float(-2 * cw / a0), Float((1 - alpha / a) / a0)]
        }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard isFloat else { return }
        let (enabled, gains, version) = shared.snapshot()
        if !enabled {
            if active { for i in state.indices { state[i] = [0, 0, 0, 0] }; active = false }
            return
        }
        if version != appliedVersion { recompute(gains); appliedVersion = version }
        active = true
        for (ch, buffer) in buffers.enumerated() {
            guard let raw = buffer.mData else { continue }
            let samples = raw.assumingMemoryBound(to: Float.self)
            let interleaved = Int(buffer.mNumberChannels)
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            for sub in 0..<max(1, interleaved) {
                let channel = min(ch + sub, channels - 1)
                for band in 0..<5 {
                    let c = coeffs[band]
                    var s = state[channel * 5 + band]
                    var idx = sub
                    let step = max(1, interleaved)
                    var n = 0
                    while idx < count && n < frames {
                        let x = samples[idx]
                        let y = c[0] * x + c[1] * s[0] + c[2] * s[1] - c[3] * s[2] - c[4] * s[3]
                        s[1] = s[0]; s[0] = x; s[3] = s[2]; s[2] = y
                        samples[idx] = y
                        idx += step
                        n += 1
                    }
                    state[channel * 5 + band] = s
                }
            }
        }
    }
}

enum EQTap {
    static func make(shared: EQSharedState) -> MTAudioProcessingTap? {
        let processor = EQProcessor(shared: shared)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(processor).toOpaque()),
            init: { _, clientInfo, storageOut in
                storageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let p = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let asbd = format.pointee
                let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && asbd.mBitsPerChannel == 32
                p.prepare(sampleRate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame), isFloat: isFloat)
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferList, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let p = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                p.process(UnsafeMutableAudioBufferListPointer(bufferList), frames: Int(numberFramesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        return status == noErr ? tap : nil
    }
}
