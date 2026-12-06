#import "AMAudioEngine.h"
#import "AMEqualizer.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/message.h>

#pragma mark - Audio session

NSString *const AMAudioInterruptionNotification = @"AMAudioInterruption";
NSString *const AMAudioRouteLostNotification = @"AMAudioRouteLost";

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static void AMInterruptionListener(void *client, UInt32 state) {
    BOOL began = state == kAudioSessionBeginInterruption;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AMAudioInterruptionNotification object:nil
                                                          userInfo:@{@"began": @(began), @"resume": @(!began)}];
    });
}

static void AMRouteListener(void *client, AudioSessionPropertyID inID, UInt32 size, const void *value) {
    if (inID != kAudioSessionProperty_AudioRouteChange || !value) return;
    CFDictionaryRef dict = (CFDictionaryRef)value;
    CFNumberRef reason = CFDictionaryGetValue(dict, CFSTR(kAudioSession_AudioRouteChangeKey_Reason));
    SInt32 r = 0;
    if (reason) CFNumberGetValue(reason, kCFNumberSInt32Type, &r);
    if (r == kAudioSessionRouteChangeReason_OldDeviceUnavailable) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:AMAudioRouteLostNotification object:nil];
        });
    }
}

@interface AMSessionObserver : NSObject
@end
@implementation AMSessionObserver
- (void)interruption:(NSNotification *)note {
    NSUInteger type = [note.userInfo[@"AVAudioSessionInterruptionTypeKey"] unsignedIntegerValue];
    NSUInteger options = [note.userInfo[@"AVAudioSessionInterruptionOptionKey"] unsignedIntegerValue];
    BOOL began = type == 1; // AVAudioSessionInterruptionTypeBegan
    [[NSNotificationCenter defaultCenter] postNotificationName:AMAudioInterruptionNotification object:nil
                                                      userInfo:@{@"began": @(began), @"resume": @(!began && (options & 1))}];
}
- (void)route:(NSNotification *)note {
    NSUInteger reason = [note.userInfo[@"AVAudioSessionRouteChangeReasonKey"] unsignedIntegerValue];
    if (reason == 2) { // AVAudioSessionRouteChangeReasonOldDeviceUnavailable
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:AMAudioRouteLostNotification object:nil];
        });
    }
}
@end

void AMAudioSessionSetup(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    if (AMSystemVersion() >= 6) {
        AVAudioSession *s = [AVAudioSession sharedInstance];
        [s setCategory:AVAudioSessionCategoryPlayback error:nil];
        static AMSessionObserver *observer;
        observer = [AMSessionObserver new];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:observer selector:@selector(interruption:) name:@"AVAudioSessionInterruptionNotification" object:nil];
        [nc addObserver:observer selector:@selector(route:) name:@"AVAudioSessionRouteChangeNotification" object:nil];
        return;
    }
    AudioSessionInitialize(NULL, NULL, AMInterruptionListener, NULL);
    UInt32 category = kAudioSessionCategory_MediaPlayback;
    AudioSessionSetProperty(kAudioSessionProperty_AudioCategory, sizeof(category), &category);
    AudioSessionAddPropertyListener(kAudioSessionProperty_AudioRouteChange, AMRouteListener, NULL);
}

void AMAudioSessionActivate(void) {
    AMAudioSessionSetup();
    if (AMSystemVersion() >= 6) [[AVAudioSession sharedInstance] setActive:YES error:nil];
    else AudioSessionSetActive(true);
}

#pragma clang diagnostic pop

#pragma mark - Factory

static BOOL AMForceQueue(void) {
    const char *e = getenv("AM_FORCE_AUDIOQUEUE");
    return e && e[0] == '1';
}

BOOL AMEngineSupportsRate(void) {
    return !AMForceQueue() && NSClassFromString(@"AVPlayer") != nil;
}

id<AMAudioEngine> AMMakeAudioEngine(AMEqualizer *equalizer) {
    if (AMEngineSupportsRate()) return [[AMAVEngine alloc] initWithEqualizer:equalizer];
    return [AMQueueEngine new];
}

#pragma mark - AVPlayer engine

// Plain-struct CMTime helpers: newer SDKs bind CMTimeMake & co. to a Swift overlay old iOS lacks.
static inline CMTime AMTime(int64_t value, int32_t timescale) {
    CMTime t = {value, timescale, kCMTimeFlags_Valid, 0};
    return t;
}
static inline double AMSeconds(CMTime t) {
    return CMTIME_IS_NUMERIC(t) && t.timescale ? (double)t.value / (double)t.timescale : 0;
}

@implementation AMAVEngine {
    AVPlayer *_player;
    AVPlayerItem *_observedItem;
    AMEqualizer *_equalizer;
    BOOL _wantsPlay;
    float _rate;
}
@synthesize onEnded = _onEnded, onFailed = _onFailed;

- (instancetype)initWithEqualizer:(AMEqualizer *)equalizer {
    if ((self = [super init])) {
        _equalizer = equalizer;
        _rate = 1;
        _player = [AVPlayer new];
        if ([_player respondsToSelector:@selector(setAllowsExternalPlayback:)]) _player.allowsExternalPlayback = YES; // iOS 6
        if ([_player respondsToSelector:NSSelectorFromString(@"setAutomaticallyWaitsToMinimizeStalling:")]) {
            [_player setValue:@YES forKey:@"automaticallyWaitsToMinimizeStalling"];
        }
    }
    return self;
}

- (void)dealloc { [self observeItem:nil]; }

- (void)observeItem:(AVPlayerItem *)item {
    if (_observedItem) {
        [_observedItem removeObserver:self forKeyPath:@"status"];
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:_observedItem];
    }
    _observedItem = item;
    if (item) {
        [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(itemEnded:)
                                                     name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    AVPlayerItem *item = object;
    if (item.status != AVPlayerItemStatusFailed) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_player.currentItem != item) return;
        [self->_player pause];
        self->_wantsPlay = NO;
        if (self.onFailed) self.onFailed();
    });
}

- (void)itemEnded:(NSNotification *)note {
    if (note.object != _player.currentItem) return;
    if (self.onEnded) self.onEnded();
}

- (void)loadURL:(NSURL *)url {
    AVPlayerItem *item = nil;
    if (url) {
        NSMutableDictionary *options = [NSMutableDictionary dictionary];
        if (!url.isFileURL) {
            NSArray *cookies = [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url];
            if (cookies.count) options[@"AVURLAssetHTTPCookiesKey"] = cookies;
        }
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:options];
        item = [AVPlayerItem playerItemWithAsset:asset];
        if ([item respondsToSelector:@selector(setAudioTimePitchAlgorithm:)]) { // iOS 7
            [item setValue:@"Spectral" forKey:@"audioTimePitchAlgorithm"];
        }
        [_equalizer attachToItem:item];
    }
    [self observeItem:item];
    [_player replaceCurrentItemWithPlayerItem:item];
    _wantsPlay = NO;
}

- (BOOL)hasItem { return _player.currentItem != nil; }

- (void)playAtRate:(float)rate {
    _rate = rate;
    _wantsPlay = YES;
    SEL immediately = NSSelectorFromString(@"playImmediatelyAtRate:");
    if ([_player respondsToSelector:immediately]) ((void (*)(id, SEL, float))objc_msgSend)(_player, immediately, rate);
    else _player.rate = rate;
}

- (void)pause {
    _wantsPlay = NO;
    [_player pause];
}

- (void)setRate:(float)rate {
    _rate = rate;
    if ([self isRunning]) _player.rate = rate;
}

- (void)seekToSeconds:(double)seconds {
    CMTime t = AMTime((int64_t)llround(seconds * 1000), 1000);
    if ([_player respondsToSelector:@selector(seekToTime:toleranceBefore:toleranceAfter:)]) { // iOS 5
        [_player seekToTime:t toleranceBefore:AMTime(0, 1) toleranceAfter:AMTime(0, 1)];
    } else {
        [_player seekToTime:t];
    }
}

- (double)currentSeconds { return AMSeconds(_player.currentTime); }

- (double)durationSeconds {
    AVPlayerItem *item = _player.currentItem;
    if (!item) return 0;
    // AVPlayerItem.duration is iOS 4.3+; before that ask the asset.
    CMTime d = [item respondsToSelector:@selector(duration)] ? item.duration : item.asset.duration;
    return AMSeconds(d);
}

- (BOOL)isRunning {
    if ([_player respondsToSelector:NSSelectorFromString(@"timeControlStatus")]) {
        return [[_player valueForKey:@"timeControlStatus"] integerValue] != 0;
    }
    return _wantsPlay;
}

- (void)tick {
    // Before iOS 10 a stalled AVPlayer drops to rate 0 and stays there: restart it once buffered.
    if (![_player respondsToSelector:NSSelectorFromString(@"timeControlStatus")] && _wantsPlay && _player.rate == 0 &&
        _player.currentItem.playbackLikelyToKeepUp) {
        _player.rate = _rate;
    }
}

@end

#pragma mark - AudioQueue engine

enum { kAMBufferCount = 4, kAMBufferSize = 32 * 1024 };
static const NSUInteger kAMFifoHigh = 1024 * 1024, kAMFifoLow = 256 * 1024, kAMFileChunk = 64 * 1024;

@interface AMQueueEngine () <NSURLConnectionDataDelegate>
- (void)handleProperty:(AudioFileStreamPropertyID)prop;
- (void)handlePackets:(UInt32)bytes count:(UInt32)count data:(const void *)data descs:(AudioStreamPacketDescription *)descs;
- (void)bufferDone:(AudioQueueBufferRef)buffer;
- (void)runningChanged;
@end

static void AMStreamPropertyProc(void *client, AudioFileStreamID stream, AudioFileStreamPropertyID prop, UInt32 *flags) {
    [(__bridge AMQueueEngine *)client handleProperty:prop];
}

static void AMStreamPacketsProc(void *client, UInt32 bytes, UInt32 count, const void *data, AudioStreamPacketDescription *descs) {
    [(__bridge AMQueueEngine *)client handlePackets:bytes count:count data:data descs:descs];
}

static void AMQueueOutputProc(void *client, AudioQueueRef queue, AudioQueueBufferRef buffer) {
    [(__bridge AMQueueEngine *)client bufferDone:buffer];
}

static void AMQueueRunningProc(void *client, AudioQueueRef queue, AudioQueuePropertyID prop) {
    [(__bridge AMQueueEngine *)client runningChanged];
}

@implementation AMQueueEngine {
    NSURL *_url;
    NSURLConnection *_connection;
    BOOL _connectionPaused, _sourceDone;
    NSFileHandle *_file;
    long long _skipBytes;          // response ignored our Range header: drop this many bytes
    long long _contentLength;      // whole file, -1 unknown
    long long _requestOffset;      // byte offset of the current request

    AudioFileStreamID _stream;
    BOOL _discontinuity;
    AudioStreamBasicDescription _format;
    SInt64 _dataOffset;
    UInt64 _audioBytes;
    UInt32 _bitRate;

    AudioQueueRef _queue;
    AudioQueueBufferRef _buffers[kAMBufferCount];
    BOOL _inUse[kAMBufferCount];
    BOOL _queueStarted, _queuePaused;

    NSMutableData *_fifo;          // parsed packets waiting for a buffer
    NSMutableData *_fifoDescs;     // AudioStreamPacketDescription, offsets into _fifo
    NSUInteger _fifoRead, _fifoDescRead;

    double _seekBase;              // seconds at the start of the current queue timeline
    double _lastPosition;
    BOOL _wantsPlay, _ended, _failed, _gotAudio;
}
@synthesize onEnded = _onEnded, onFailed = _onFailed;

- (void)dealloc { [self teardown]; }

#pragma mark Lifecycle

- (void)teardown {
    [_connection cancel];
    _connection = nil;
    [_file closeFile];
    _file = nil;
    if (_queue) { AudioQueueDispose(_queue, true); _queue = NULL; }
    if (_stream) { AudioFileStreamClose(_stream); _stream = NULL; }
    memset(_inUse, 0, sizeof(_inUse));
    _queueStarted = _queuePaused = NO;
    _fifo = [NSMutableData data];
    _fifoDescs = [NSMutableData data];
    _fifoRead = _fifoDescRead = 0;
    _sourceDone = _connectionPaused = NO;
}

- (void)loadURL:(NSURL *)url {
    [self teardown];
    _url = url;
    _wantsPlay = _ended = _failed = _gotAudio = NO;
    _seekBase = _lastPosition = 0;
    _dataOffset = 0;
    _audioBytes = 0;
    _bitRate = 0;
    _contentLength = -1;
    memset(&_format, 0, sizeof(_format));
    if (url) [self openSourceAt:0];
}

- (BOOL)hasItem { return _url != nil; }

static BOOL AMHas(NSString *s, NSString *part) { return s && [s rangeOfString:part].location != NSNotFound; }
static AudioFileTypeID AMTypeHint(NSURL *url, NSString *mime) {
    NSString *ext = url.path.pathExtension.lowercaseString;
    mime = mime.lowercaseString ?: @"";
    if ([ext isEqualToString:@"mp3"] || AMHas(mime, @"mpeg") || AMHas(mime, @"mp3")) return kAudioFileMP3Type;
    if ([ext isEqualToString:@"wav"] || AMHas(mime, @"wav")) return kAudioFileWAVEType;
    if ([ext isEqualToString:@"aac"] || AMHas(mime, @"aac")) return kAudioFileAAC_ADTSType;
    if ([ext isEqualToString:@"m4a"] || [ext isEqualToString:@"mp4"] || AMHas(mime, @"mp4") || AMHas(mime, @"m4a")) return kAudioFileM4AType;
    if ([ext isEqualToString:@"aif"] || [ext isEqualToString:@"aiff"] || AMHas(mime, @"aiff")) return kAudioFileAIFFType;
    return kAudioFileMP3Type; // the server's default; AudioFileStream checks the bytes anyway
}

/// Starts reading the source from `offset` (0 = beginning, else a seek).
- (void)openSourceAt:(long long)offset {
    _requestOffset = offset;
    _skipBytes = 0;
    _sourceDone = NO;
    _discontinuity = offset > 0;
    if (_url.isFileURL) {
        _file = [NSFileHandle fileHandleForReadingAtPath:_url.path];
        if (!_file) { [self fail]; return; }
        if (!_stream) [self openStream:AMTypeHint(_url, nil)];
        [_file seekToFileOffset:(unsigned long long)offset];
        _contentLength = (long long)[[[NSFileManager defaultManager] attributesOfItemAtPath:_url.path error:nil] fileSize];
        [self feedFromFile];
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:_url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    if (offset > 0) [req setValue:[NSString stringWithFormat:@"bytes=%lld-", offset] forHTTPHeaderField:@"Range"];
    _connection = [[NSURLConnection alloc] initWithRequest:req delegate:self startImmediately:NO];
    [_connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [_connection start];
}

- (void)openStream:(AudioFileTypeID)hint {
    OSStatus err = AudioFileStreamOpen((__bridge void *)self, AMStreamPropertyProc, AMStreamPacketsProc, hint, &_stream);
    if (err) [self fail];
}

- (void)fail {
    if (_failed) return;
    _failed = YES;
    _wantsPlay = NO;
    [self teardown];
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.onFailed) self.onFailed(); });
}

#pragma mark Source

- (void)parse:(const void *)bytes length:(NSUInteger)length {
    if (!_stream || length == 0) return;
    UInt32 flags = _discontinuity ? kAudioFileStreamParseFlag_Discontinuity : 0;
    _discontinuity = NO;
    OSStatus err = AudioFileStreamParseBytes(_stream, (UInt32)length, bytes, flags);
    if (err && !_gotAudio) [self fail];
}

- (void)feedFromFile {
    while (_file && !_sourceDone && [self fifoBytes] < kAMFifoLow) {
        NSData *chunk = [_file readDataOfLength:kAMFileChunk];
        if (chunk.length == 0) { _sourceDone = YES; [_file closeFile]; _file = nil; break; }
        [self parse:chunk.bytes length:chunk.length];
        if (_failed) return;
    }
    [self pump];
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (connection != _connection) return;
    NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
    if (code >= 400) { [self fail]; return; }
    if (_requestOffset > 0 && code != 206) _skipBytes = _requestOffset; // Range ignored: skip ahead by hand
    long long expected = response.expectedContentLength;
    if (expected > 0) _contentLength = code == 206 ? _requestOffset + expected : expected;
    if (!_stream) [self openStream:AMTypeHint(_url, response.MIMEType)];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (connection != _connection) return;
    const uint8_t *bytes = data.bytes;
    NSUInteger length = data.length;
    if (_skipBytes > 0) {
        NSUInteger skip = (NSUInteger)MIN((long long)length, _skipBytes);
        _skipBytes -= skip;
        bytes += skip;
        length -= skip;
    }
    [self parse:bytes length:length];
    if (_failed) return;
    if ([self fifoBytes] > kAMFifoHigh && !_connectionPaused) {
        // Plenty buffered: stop reading until the queue catches up (keeps memory flat on 128 MB devices).
        [_connection unscheduleFromRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        _connectionPaused = YES;
    }
    [self pump];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    if (connection != _connection) return;
    _connection = nil;
    _sourceDone = YES;
    if (!_gotAudio) { [self fail]; return; }
    [self pump];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (connection != _connection) return;
    _connection = nil;
    if (!_gotAudio) { [self fail]; return; }
    _sourceDone = YES; // play what we have
    [self pump];
}

- (BOOL)connection:(NSURLConnection *)connection canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space {
    return [space.authenticationMethod isEqualToString:@"NSURLAuthenticationMethodServerTrust"];
}

- (void)connection:(NSURLConnection *)connection didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    if ([space respondsToSelector:@selector(serverTrust)] && space.serverTrust && [space.host isEqualToString:_url.host]) {
        [challenge.sender useCredential:[NSURLCredential credentialForTrust:space.serverTrust] forAuthenticationChallenge:challenge];
    } else {
        [challenge.sender continueWithoutCredentialForAuthenticationChallenge:challenge];
    }
}

- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)cachedResponse {
    return nil;
}

- (void)resumeSourceIfNeeded {
    if (_connectionPaused && [self fifoBytes] < kAMFifoLow && _connection) {
        _connectionPaused = NO;
        [_connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    if (_file && !_sourceDone && [self fifoBytes] < kAMFifoLow) {
        // Called from pump: defer to avoid deep recursion.
        dispatch_async(dispatch_get_main_queue(), ^{ [self feedFromFile]; });
    }
}

#pragma mark Parsing

- (void)handleProperty:(AudioFileStreamPropertyID)prop {
    UInt32 size;
    switch (prop) {
        case kAudioFileStreamProperty_DataOffset:
            size = sizeof(_dataOffset);
            AudioFileStreamGetProperty(_stream, prop, &size, &_dataOffset);
            break;
        case kAudioFileStreamProperty_AudioDataByteCount:
            size = sizeof(_audioBytes);
            AudioFileStreamGetProperty(_stream, prop, &size, &_audioBytes);
            break;
        case kAudioFileStreamProperty_BitRate:
            size = sizeof(_bitRate);
            AudioFileStreamGetProperty(_stream, prop, &size, &_bitRate);
            break;
        case kAudioFileStreamProperty_ReadyToProducePackets:
            if (!_queue) [self createQueue];
            break;
        default:
            break;
    }
}

- (void)createQueue {
    UInt32 size = sizeof(_format);
    if (AudioFileStreamGetProperty(_stream, kAudioFileStreamProperty_DataFormat, &size, &_format)) { [self fail]; return; }
    OSStatus err = AudioQueueNewOutput(&_format, AMQueueOutputProc, (__bridge void *)self, CFRunLoopGetMain(), kCFRunLoopCommonModes, 0, &_queue);
    if (err) { _queue = NULL; [self fail]; return; }
    UInt32 cookieSize = 0;
    Boolean writable;
    if (AudioFileStreamGetPropertyInfo(_stream, kAudioFileStreamProperty_MagicCookieData, &cookieSize, &writable) == noErr && cookieSize > 0) {
        void *cookie = malloc(cookieSize);
        if (AudioFileStreamGetProperty(_stream, kAudioFileStreamProperty_MagicCookieData, &cookieSize, cookie) == noErr) {
            AudioQueueSetProperty(_queue, kAudioQueueProperty_MagicCookie, cookie, cookieSize);
        }
        free(cookie);
    }
    for (int i = 0; i < kAMBufferCount; i++) {
        if (AudioQueueAllocateBuffer(_queue, kAMBufferSize, &_buffers[i])) { [self fail]; return; }
        _inUse[i] = NO;
    }
    AudioQueueAddPropertyListener(_queue, kAudioQueueProperty_IsRunning, AMQueueRunningProc, (__bridge void *)self);
}

- (void)handlePackets:(UInt32)bytes count:(UInt32)count data:(const void *)data descs:(AudioStreamPacketDescription *)descs {
    if (!_queue) [self createQueue];
    if (!_queue) return;
    _gotAudio = YES;
    if (descs) {
        for (UInt32 i = 0; i < count; i++) {
            AudioStreamPacketDescription d = descs[i];
            if (d.mDataByteSize == 0 || d.mStartOffset + d.mDataByteSize > bytes) continue;
            AudioStreamPacketDescription stored = d;
            stored.mStartOffset = _fifo.length;
            [_fifo appendBytes:(const uint8_t *)data + d.mStartOffset length:d.mDataByteSize];
            [_fifoDescs appendBytes:&stored length:sizeof(stored)];
        }
    } else {
        [_fifo appendBytes:data length:bytes]; // constant bit rate (PCM): packets are fixed-size
    }
}

- (NSUInteger)fifoBytes { return _fifo.length - _fifoRead; }

- (BOOL)isVBR { return _format.mBytesPerPacket == 0; }

#pragma mark Queue

/// Moves parsed packets into free buffers, starts or ends playback as needed.
- (void)pump {
    if (!_queue || _failed) return;
    for (int i = 0; i < kAMBufferCount; i++) {
        if (_inUse[i]) continue;
        if (![self fillBuffer:i]) break;
    }
    // Compact the FIFO once mostly consumed.
    if (_fifoRead > 512 * 1024 && _fifoRead > _fifo.length / 2) {
        NSUInteger remaining = _fifo.length - _fifoRead;
        NSMutableData *rest = [NSMutableData dataWithBytes:(const uint8_t *)_fifo.bytes + _fifoRead length:remaining];
        if ([self isVBR]) {
            NSUInteger n = _fifoDescs.length / sizeof(AudioStreamPacketDescription);
            NSMutableData *descs = [NSMutableData data];
            const AudioStreamPacketDescription *all = _fifoDescs.bytes;
            for (NSUInteger k = _fifoDescRead; k < n; k++) {
                AudioStreamPacketDescription d = all[k];
                d.mStartOffset -= _fifoRead;
                [descs appendBytes:&d length:sizeof(d)];
            }
            _fifoDescs = descs;
            _fifoDescRead = 0;
        }
        _fifo = rest;
        _fifoRead = 0;
    }
    [self resumeSourceIfNeeded];
    int queued = 0;
    for (int i = 0; i < kAMBufferCount; i++) if (_inUse[i]) queued++;
    BOOL enough = queued >= 2 || (_sourceDone && queued > 0);
    if (_wantsPlay && enough && (!_queueStarted || _queuePaused)) [self startQueue];
    if (queued == 0 && _queueStarted && !_queuePaused) {
        if (_sourceDone && [self fifoBytes] == 0) [self finishedPlaying];
        else { AudioQueuePause(_queue); _queuePaused = YES; } // starved: wait for data
    }
}

- (BOOL)fillBuffer:(int)i {
    AudioQueueBufferRef buf = _buffers[i];
    UInt32 used = 0;
    if ([self isVBR]) {
        NSUInteger total = _fifoDescs.length / sizeof(AudioStreamPacketDescription);
        const AudioStreamPacketDescription *all = _fifoDescs.bytes;
        AudioStreamPacketDescription local[512];
        UInt32 n = 0;
        while (_fifoDescRead < total && n < 512) {
            AudioStreamPacketDescription d = all[_fifoDescRead];
            if (used + d.mDataByteSize > kAMBufferSize) break;
            memcpy((uint8_t *)buf->mAudioData + used, (const uint8_t *)_fifo.bytes + d.mStartOffset, d.mDataByteSize);
            local[n] = d;
            local[n].mStartOffset = used;
            used += d.mDataByteSize;
            n++;
            _fifoDescRead++;
        }
        if (n == 0) return NO;
        _fifoRead = (NSUInteger)(all[_fifoDescRead - 1].mStartOffset + all[_fifoDescRead - 1].mDataByteSize);
        buf->mAudioDataByteSize = used;
        if (AudioQueueEnqueueBuffer(_queue, buf, n, local)) return NO;
    } else {
        UInt32 packet = MAX((UInt32)1, _format.mBytesPerPacket);
        NSUInteger avail = [self fifoBytes];
        UInt32 n = (UInt32)MIN((NSUInteger)(kAMBufferSize / packet * packet), avail / packet * packet);
        if (n == 0) return NO;
        memcpy(buf->mAudioData, (const uint8_t *)_fifo.bytes + _fifoRead, n);
        _fifoRead += n;
        buf->mAudioDataByteSize = n;
        if (AudioQueueEnqueueBuffer(_queue, buf, 0, NULL)) return NO;
    }
    _inUse[i] = YES;
    return YES;
}

- (void)startQueue {
    AMAudioSessionActivate();
    if (AudioQueueStart(_queue, NULL) == noErr) {
        _queueStarted = YES;
        _queuePaused = NO;
    }
}

- (void)bufferDone:(AudioQueueBufferRef)buffer {
    for (int i = 0; i < kAMBufferCount; i++) if (_buffers[i] == buffer) _inUse[i] = NO;
    [self pump];
}

- (void)runningChanged {
    if (!_queue) return;
    UInt32 running = 0, size = sizeof(running);
    AudioQueueGetProperty(_queue, kAudioQueueProperty_IsRunning, &running, &size);
    if (!running) _queueStarted = NO;
}

- (void)finishedPlaying {
    if (_ended) return;
    _ended = YES;
    _lastPosition = [self durationSeconds];
    AudioQueueStop(_queue, false);
    _queueStarted = NO;
    _wantsPlay = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.onEnded) self.onEnded(); });
}

#pragma mark Transport

- (void)playAtRate:(float)rate {
    if (!_url) return;
    _wantsPlay = YES;
    if (_ended) { [self seekToSeconds:0]; return; }
    [self pump];
}

- (void)pause {
    _wantsPlay = NO;
    _lastPosition = [self currentSeconds];
    if (_queue && _queueStarted && !_queuePaused) { AudioQueuePause(_queue); _queuePaused = YES; }
}

- (void)setRate:(float)rate {}

- (void)seekToSeconds:(double)seconds {
    if (!_url) return;
    double duration = [self durationSeconds];
    if (duration > 0) seconds = MIN(seconds, MAX(0, duration - 0.5));
    seconds = MAX(0, seconds);
    long long offset = 0;
    if (seconds > 0 && _format.mSampleRate > 0) {
        if (![self isVBR] && _format.mBytesPerFrame > 0) {
            long long frames = (long long)(seconds * _format.mSampleRate);
            offset = _dataOffset + frames * _format.mBytesPerFrame;
        } else {
            SInt64 byteOffset = 0;
            UInt32 flags = 0;
            SInt64 packet = _format.mFramesPerPacket ? (SInt64)(seconds * _format.mSampleRate / _format.mFramesPerPacket) : 0;
            if (_stream && AudioFileStreamSeek(_stream, packet, &byteOffset, &flags) == noErr && byteOffset > 0) offset = _dataOffset + byteOffset;
            else if (_bitRate > 0) offset = _dataOffset + (long long)(seconds * _bitRate / 8);
            else if (duration > 0 && _contentLength > 0) offset = _dataOffset + (long long)((_contentLength - _dataOffset) * seconds / duration);
        }
    }
    if (_contentLength > 0) offset = MIN(offset, MAX(0, _contentLength - 1));
    BOOL resume = _wantsPlay;
    // Restart the source at the new offset; the stream parser and the queue's format stay.
    [_connection cancel];
    _connection = nil;
    [_file closeFile];
    _file = nil;
    if (_queue) {
        AudioQueueStop(_queue, true);
        AudioQueueReset(_queue);
    }
    memset(_inUse, 0, sizeof(_inUse));
    _queueStarted = _queuePaused = NO;
    _fifo = [NSMutableData data];
    _fifoDescs = [NSMutableData data];
    _fifoRead = _fifoDescRead = 0;
    _ended = NO;
    _seekBase = offset > 0 ? seconds : 0;
    _lastPosition = _seekBase;
    _wantsPlay = resume;
    if (offset == 0 && _stream) {
        // From the very start the header must be parsed again: reopen the parser.
        AudioFileStreamClose(_stream);
        _stream = NULL;
        if (_queue) { AudioQueueDispose(_queue, true); _queue = NULL; }
    }
    [self openSourceAt:offset];
}

- (double)currentSeconds {
    if (_queue && _queueStarted && _format.mSampleRate > 0) {
        AudioTimeStamp ts;
        if (AudioQueueGetCurrentTime(_queue, NULL, &ts, NULL) == noErr && (ts.mFlags & kAudioTimeStampSampleTimeValid)) {
            _lastPosition = _seekBase + MAX(0, ts.mSampleTime / _format.mSampleRate);
        }
    }
    return _lastPosition;
}

- (double)durationSeconds {
    if (_format.mSampleRate > 0 && ![self isVBR] && _format.mBytesPerFrame > 0) {
        UInt64 bytes = _audioBytes ?: (_contentLength > _dataOffset ? (UInt64)(_contentLength - _dataOffset) : 0);
        if (bytes) return (double)bytes / _format.mBytesPerFrame / _format.mSampleRate;
    }
    if (_bitRate > 0) {
        UInt64 bytes = _audioBytes ?: (_contentLength > _dataOffset ? (UInt64)(_contentLength - _dataOffset) : 0);
        if (bytes) return (double)bytes * 8 / _bitRate;
    }
    return 0;
}

- (BOOL)isRunning { return _wantsPlay && !_ended && !_failed; }

- (void)tick {}

@end
