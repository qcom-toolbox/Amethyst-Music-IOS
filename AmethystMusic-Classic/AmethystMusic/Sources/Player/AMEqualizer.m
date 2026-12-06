#import "AMEqualizer.h"
#import <MediaToolbox/MediaToolbox.h>
#import <pthread.h>
#import <math.h>

NSString *const AMEqualizerDidChangeNotification = @"AMEqualizerDidChange";

#define AM_BANDS 5
#define AM_MAX_CH 8
static const float kFreqs[AM_BANDS] = {60, 230, 910, 3600, 14000};
static const int kPresets[10][AM_BANDS] = {
    {300, 0, 0, 0, 300}, {500, 300, -200, 400, 400}, {600, 0, 200, 400, 100}, {0, 0, 0, 0, 0},
    {300, 0, 0, 200, -100}, {400, 100, 900, 300, 0}, {500, 300, 0, 100, 300}, {400, 200, -200, 200, 500},
    {-100, 200, 500, 100, -200}, {500, 300, -100, 300, 500}};

/// Settings shared with the audio thread (one global instance, like the Android effect).
typedef struct {
    pthread_mutex_t lock;
    int enabled;
    float gains[AM_BANDS];
    int version;
} AMEQShared;

static AMEQShared gShared = {PTHREAD_MUTEX_INITIALIZER, 0, {0, 0, 0, 0, 0}, 0};

/// Per-item processing state: five RBJ peaking biquads per channel.
typedef struct {
    double sampleRate;
    int channels;
    int isFloat;
    float coeffs[AM_BANDS][5];
    float state[AM_MAX_CH][AM_BANDS][4];
    int appliedVersion;
    int active;
} AMEQProcessor;

static void AMEQRecompute(AMEQProcessor *p, const float *gains) {
    for (int i = 0; i < AM_BANDS; i++) {
        double freq = MIN((double)kFreqs[i], p->sampleRate * 0.45);
        double a = pow(10, gains[i] / 40.0);
        double w0 = 2 * M_PI * freq / p->sampleRate;
        double alpha = sin(w0) / 2.0;
        double cw = cos(w0);
        double a0 = 1 + alpha / a;
        p->coeffs[i][0] = (float)((1 + alpha * a) / a0);
        p->coeffs[i][1] = (float)(-2 * cw / a0);
        p->coeffs[i][2] = (float)((1 - alpha * a) / a0);
        p->coeffs[i][3] = (float)(-2 * cw / a0);
        p->coeffs[i][4] = (float)((1 - alpha / a) / a0);
    }
}

static void AMEQProcess(AMEQProcessor *p, AudioBufferList *buffers, CMItemCount frames) {
    if (!p->isFloat) return;
    int enabled, version;
    float gains[AM_BANDS];
    pthread_mutex_lock(&gShared.lock);
    enabled = gShared.enabled; version = gShared.version;
    memcpy(gains, gShared.gains, sizeof(gains));
    pthread_mutex_unlock(&gShared.lock);
    if (!enabled) {
        if (p->active) { memset(p->state, 0, sizeof(p->state)); p->active = 0; }
        return;
    }
    if (version != p->appliedVersion) { AMEQRecompute(p, gains); p->appliedVersion = version; }
    p->active = 1;
    for (UInt32 b = 0; b < buffers->mNumberBuffers; b++) {
        AudioBuffer *buf = &buffers->mBuffers[b];
        if (!buf->mData) continue;
        float *samples = (float *)buf->mData;
        int interleaved = MAX(1, (int)buf->mNumberChannels);
        long count = buf->mDataByteSize / sizeof(float);
        for (int sub = 0; sub < interleaved; sub++) {
            int channel = MIN((int)b + sub, MIN(p->channels, AM_MAX_CH) - 1);
            for (int band = 0; band < AM_BANDS; band++) {
                const float *c = p->coeffs[band];
                float *s = p->state[channel][band];
                long idx = sub, n = 0;
                while (idx < count && n < frames) {
                    float x = samples[idx];
                    float y = c[0] * x + c[1] * s[0] + c[2] * s[1] - c[3] * s[2] - c[4] * s[3];
                    s[1] = s[0]; s[0] = x; s[3] = s[2]; s[2] = y;
                    samples[idx] = y;
                    idx += interleaved;
                    n++;
                }
            }
        }
    }
}

static void AMTapInit(MTAudioProcessingTapRef tap, void *clientInfo, void **tapStorageOut) {
    AMEQProcessor *p = calloc(1, sizeof(AMEQProcessor));
    p->sampleRate = 44100; p->channels = 2; p->isFloat = 1; p->appliedVersion = -1;
    *tapStorageOut = p;
}

static void AMTapFinalize(MTAudioProcessingTapRef tap) {
    free(MTAudioProcessingTapGetStorage(tap));
}

static void AMTapPrepare(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *format) {
    AMEQProcessor *p = MTAudioProcessingTapGetStorage(tap);
    p->sampleRate = format->mSampleRate > 0 ? format->mSampleRate : 44100;
    p->channels = MAX(1, (int)format->mChannelsPerFrame);
    p->isFloat = (format->mFormatFlags & kAudioFormatFlagIsFloat) && format->mBitsPerChannel == 32;
    memset(p->state, 0, sizeof(p->state));
    p->appliedVersion = -1;
}

static void AMTapUnprepare(MTAudioProcessingTapRef tap) {}

static void AMTapProcess(MTAudioProcessingTapRef tap, CMItemCount numberFrames, MTAudioProcessingTapFlags flags,
                         AudioBufferList *bufferList, CMItemCount *numberFramesOut, MTAudioProcessingTapFlags *flagsOut) {
    OSStatus status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, NULL, numberFramesOut);
    if (status != noErr) return;
    AMEQProcess(MTAudioProcessingTapGetStorage(tap), bufferList, *numberFramesOut);
}

@implementation AMEqualizer {
    NSUserDefaults *_defaults;
    NSMutableArray *_levels;
}

+ (NSArray<NSNumber *> *)bandFrequencies { return @[@60, @230, @910, @3600, @14000]; }
+ (NSInteger)minLevel { return -1500; }
+ (NSInteger)maxLevel { return 1500; }
+ (NSArray<NSString *> *)presetNames {
    return @[@"Normal", @"Classical", @"Dance", @"Flat", @"Folk", @"Heavy Metal", @"Hip Hop", @"Jazz", @"Pop", @"Rock"];
}

- (instancetype)init {
    if ((self = [super init])) {
        _defaults = [NSUserDefaults instancesRespondToSelector:@selector(initWithSuiteName:)]
            ? ([[NSUserDefaults alloc] initWithSuiteName:@"equalizer_prefs"] ?: [NSUserDefaults standardUserDefaults])
            : [NSUserDefaults standardUserDefaults];
        _isEnabled = [_defaults boolForKey:@"enabled"];
        id preset = [_defaults objectForKey:@"preset_index"];
        _currentPreset = preset ? [preset integerValue] : -1;
        _levels = [NSMutableArray array];
        for (int i = 0; i < AM_BANDS; i++) [_levels addObject:@([_defaults integerForKey:[NSString stringWithFormat:@"band_%d", i]])];
        if (_currentPreset >= 0 && _currentPreset < 10) [self loadPresetLevels:_currentPreset];
        [self sync];
    }
    return self;
}

- (NSArray<NSNumber *> *)bandLevels { return [_levels copy]; }

- (void)loadPresetLevels:(NSInteger)index {
    for (int i = 0; i < AM_BANDS; i++) _levels[i] = @(kPresets[index][i]);
}

- (void)sync {
    pthread_mutex_lock(&gShared.lock);
    gShared.enabled = _isEnabled;
    for (int i = 0; i < AM_BANDS; i++) gShared.gains[i] = [_levels[i] floatValue] / 100.0f;
    gShared.version++;
    pthread_mutex_unlock(&gShared.lock);
    [[NSNotificationCenter defaultCenter] postNotificationName:AMEqualizerDidChangeNotification object:self];
}

- (void)setEnabled:(BOOL)enabled {
    _isEnabled = enabled;
    [_defaults setBool:enabled forKey:@"enabled"];
    [self sync];
}

- (void)setBand:(NSInteger)band level:(NSInteger)level {
    if (band < 0 || band >= AM_BANDS) return;
    _levels[band] = @(level);
    [_defaults setInteger:level forKey:[NSString stringWithFormat:@"band_%ld", (long)band]];
    _currentPreset = -1; // Moving a band breaks the preset
    [_defaults setInteger:-1 forKey:@"preset_index"];
    [self sync];
}

- (void)usePreset:(NSInteger)index {
    if (index < 0 || index >= 10) return;
    [self loadPresetLevels:index];
    _currentPreset = index;
    [_defaults setInteger:index forKey:@"preset_index"];
    [self sync];
}

- (void)reset {
    for (int i = 0; i < AM_BANDS; i++) {
        [_defaults setInteger:0 forKey:[NSString stringWithFormat:@"band_%d", i]];
        _levels[i] = @0;
    }
    _currentPreset = -1;
    [_defaults setInteger:-1 forKey:@"preset_index"];
    [self sync];
}

/// Attaches an EQ tap once the item's audio track is known.
+ (BOOL)isSupported {
    // MTAudioProcessingTap: iOS 6+.
    return AMSystemVersion() >= 6 && &MTAudioProcessingTapCreate != NULL && NSClassFromString(@"AVMutableAudioMixInputParameters");
}

- (void)attachToItem:(AVPlayerItem *)item {
    if (![AMEqualizer isSupported]) return;
    AVAsset *asset = item.asset;
    __weak AVPlayerItem *weakItem = item;
    [asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
        if ([asset statusOfValueForKey:@"tracks" error:nil] != AVKeyValueStatusLoaded) return;
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        if (!track) return;
        MTAudioProcessingTapCallbacks callbacks;
        callbacks.version = kMTAudioProcessingTapCallbacksVersion_0;
        callbacks.clientInfo = NULL;
        callbacks.init = AMTapInit;
        callbacks.finalize = AMTapFinalize;
        callbacks.prepare = AMTapPrepare;
        callbacks.unprepare = AMTapUnprepare;
        callbacks.process = AMTapProcess;
        MTAudioProcessingTapRef tap = NULL;
        OSStatus status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap);
        if (status != noErr || !tap) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            AVPlayerItem *it = weakItem;
            if (it) {
                AVMutableAudioMixInputParameters *params = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
                params.audioTapProcessor = tap;
                AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
                mix.inputParameters = @[params];
                it.audioMix = mix;
            }
            CFRelease(tap);
        });
    }];
}

@end
