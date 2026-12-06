#import "AMPlayer.h"
#import "AMImageLoader.h"
#import <MediaPlayer/MediaPlayer.h>
#import <objc/message.h>

// Plain-struct versions of CMTimeMake / CMTimeGetSeconds / kCMTimeZero. Newer SDKs bind those
// symbols to a Swift overlay dylib that old iOS doesn't have; these keep the binary loadable on iOS 7.
static inline CMTime AMTime(int64_t value, int32_t timescale) {
    CMTime t = {value, timescale, kCMTimeFlags_Valid, 0};
    return t;
}
static inline double AMSeconds(CMTime t) {
    return CMTIME_IS_NUMERIC(t) && t.timescale ? (double)t.value / (double)t.timescale : 0;
}
#define AMTimeZero AMTime(0, 1)

NSString *const AMPlayerDidChangeNotification = @"AMPlayerDidChange";
NSString *const AMPlayerDidTickNotification = @"AMPlayerDidTick";

static const NSInteger kTargetUpcoming = 150;
static const NSInteger kLowWatermark = 30;

@implementation AMPlayer {
    AVPlayer *_player;
    NSMutableArray<AMTrack *> *_queue, *_shuffledQueue;
    NSInteger _queueIndex, _shuffleIndex, _boundaryIndex;
    BOOL _canGrow, _toppingUp, _wantsPlay, _changePending;
    AMQueueGeneratorBlock _generator;
    id _timeObserver;
    AVPlayerItem *_observedItem;
    NSInteger _artworkTrackId;
    MPMediaItemArtwork *_artwork;
}

- (instancetype)init {
    if ((self = [super init])) {
        _equalizer = [AMEqualizer new];
        _queue = [NSMutableArray array];
        _shuffledQueue = [NSMutableArray array];
        _activeQueue = @[];
        _playbackSpeed = 1;
        _artworkTrackId = -1;
        _player = [AVPlayer new];
        _player.allowsExternalPlayback = YES;
        // iOS 10+: let AVPlayer wait for enough data instead of stalling.
        if ([_player respondsToSelector:NSSelectorFromString(@"setAutomaticallyWaitsToMinimizeStalling:")]) {
            [_player setValue:@YES forKey:@"automaticallyWaitsToMinimizeStalling"];
        }
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
        [self setupRemoteCommands];
        __weak AMPlayer *weakSelf = self;
        _timeObserver = [_player addPeriodicTimeObserverForInterval:AMTime(1, 4) queue:dispatch_get_main_queue()
                                                         usingBlock:^(CMTime time) { [weakSelf tick:time]; }];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(handleInterruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:self selector:@selector(handleRouteChange:) name:AVAudioSessionRouteChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self observeItem:nil];
}

#pragma mark - Change notifications

- (void)changed {
    if (_changePending) return;
    _changePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_changePending = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:AMPlayerDidChangeNotification object:self];
    });
}

- (void)setPlayingFlag:(BOOL)playing {
    if (_isPlaying == playing) return;
    _isPlaying = playing;
    [self changed];
}

#pragma mark - Queue helpers

- (NSMutableArray<AMTrack *> *)activeList { return _shuffle ? _shuffledQueue : _queue; }

- (NSInteger)activeIndex { return _shuffle ? _shuffleIndex : _queueIndex; }

- (void)setActiveIndex:(NSInteger)i {
    if (_shuffle) {
        _shuffleIndex = i;
        if (i >= 0 && i < (NSInteger)_shuffledQueue.count) {
            NSInteger idx = [self indexOfId:_shuffledQueue[i].trackId in:_queue];
            _queueIndex = idx == NSNotFound ? 0 : idx;
        }
    } else {
        _queueIndex = i;
    }
}

- (NSInteger)indexOfId:(NSInteger)trackId in:(NSArray<AMTrack *> *)list {
    for (NSUInteger i = 0; i < list.count; i++) if (list[i].trackId == trackId) return i;
    return NSNotFound;
}

- (void)publishQueue {
    _activeQueue = [[self activeList] copy];
    [self changed];
}

#pragma mark - Audio session

- (void)handleInterruption:(NSNotification *)note {
    NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    if (type == AVAudioSessionInterruptionTypeBegan) {
        _wantsPlay = NO;
        [self setPlayingFlag:NO];
    } else {
        NSUInteger options = [note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
        if (options & AVAudioSessionInterruptionOptionShouldResume) [self resume];
    }
    [self updateNowPlaying];
}

/// Pause when headphones are unplugged (ExoPlayer's handleAudioBecomingNoisy).
- (void)handleRouteChange:(NSNotification *)note {
    NSUInteger reason = [note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pause]; });
    }
}

#pragma mark - Loading

- (AVPlayerItem *)makeItem:(AMTrack *)track {
    NSURL *url = self.streamURLProvider ? self.streamURLProvider(track) : nil;
    if (!url) return nil;
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (!url.isFileURL) {
        NSArray *cookies = [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url];
        // Public from iOS 8 (honoured earlier too); unknown keys are ignored.
        if (cookies.count) options[@"AVURLAssetHTTPCookiesKey"] = cookies;
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:options];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
    [self.equalizer attachToItem:item];
    return item;
}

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
        [self setPlayingFlag:NO];
        [self updateNowPlaying];
        AMTrack *t = self.currentTrack;
        if (t && self.onPlaybackError) self.onPlaybackError(t);
    });
}

- (void)loadIndex:(NSInteger)index autoplay:(BOOL)autoplay {
    NSArray *list = [self activeList];
    if (!list.count) return;
    NSInteger safe = MIN(MAX(index, 0), (NSInteger)list.count - 1);
    [self setActiveIndex:safe];
    AMTrack *track = list[safe];
    _currentTrack = track;
    _positionMs = 0;
    _durationMs = track.duration * 1000;
    AVPlayerItem *item = [self makeItem:track];
    [self observeItem:item];
    [_player replaceCurrentItemWithPlayerItem:item];
    if (!item) { [self changed]; return; }
    if (autoplay) [self resume];
    else { _wantsPlay = NO; [self setPlayingFlag:NO]; }
    [self changed];
    [self updateNowPlaying];
    [self maybeTopUp];
}

- (BOOL)playerIsRunning {
    // iOS 10+: timeControlStatus (0 = paused). Older: what we asked for.
    if ([_player respondsToSelector:NSSelectorFromString(@"timeControlStatus")]) {
        return [[_player valueForKey:@"timeControlStatus"] integerValue] != 0;
    }
    return _wantsPlay;
}

- (void)tick:(CMTime)time {
    if (!_currentTrack) return;
    if (CMTIME_IS_NUMERIC(time)) _positionMs = (NSInteger)(AMSeconds(time) * 1000);
    CMTime d = _player.currentItem.duration;
    if (CMTIME_IS_NUMERIC(d) && AMSeconds(d) > 0) _durationMs = (NSInteger)(AMSeconds(d) * 1000);
    // Before iOS 10 a stalled AVPlayer drops to rate 0 and stays there: restart it once buffered.
    if (![_player respondsToSelector:NSSelectorFromString(@"timeControlStatus")] && _wantsPlay && _player.rate == 0 &&
        _player.currentItem.playbackLikelyToKeepUp) {
        _player.rate = _playbackSpeed;
    }
    BOOL playing = [self playerIsRunning];
    if (playing != _isPlaying) { [self setPlayingFlag:playing]; [self updateNowPlaying]; }
    [[NSNotificationCenter defaultCenter] postNotificationName:AMPlayerDidTickNotification object:self];
}

- (void)itemEnded:(NSNotification *)note {
    if (note.object != _player.currentItem) return;
    if (_loopMode == 2) {
        [_player seekToTime:AMTimeZero];
        [self resume];
        if (_currentTrack && self.onIncrementPlay) self.onIncrementPlay(_currentTrack);
        return;
    }
    [self advance:NO];
}

- (void)advance:(BOOL)userInitiated {
    NSArray *list = [self activeList];
    if (!list.count) return;
    NSInteger next = [self activeIndex] + 1;
    // Repeat-all on a bounded context (artist/album) that grew a generated continuation: loop just the bounded part.
    if (!_shuffle && _loopMode == 1 && _boundaryIndex > 0 && next == _boundaryIndex) next = 0;
    if (next < (NSInteger)list.count) {
        [self loadIndex:next autoplay:YES];
        if (self.onIncrementPlay) self.onIncrementPlay(list[next]);
    } else if (_loopMode == 1) {
        [self loadIndex:0 autoplay:YES];
        if (self.onIncrementPlay) self.onIncrementPlay(list[0]);
    } else {
        [_player pause];
        if (!userInitiated) [_player seekToTime:AMTimeZero];
        _wantsPlay = NO;
        [self setPlayingFlag:NO];
        [self updateNowPlaying];
    }
}

#pragma mark - Queue entry points

- (void)playQueue:(NSArray<AMTrack *> *)tracks startIndex:(NSInteger)index {
    _canGrow = NO;
    _boundaryIndex = 0;
    _generator = nil;
    [self startQueue:tracks startIndex:index];
}

- (void)playGenerated:(NSArray<AMTrack *> *)prefix startIndex:(NSInteger)index generator:(AMQueueGeneratorBlock)generator {
    _canGrow = YES;
    _boundaryIndex = prefix.count > 1 ? prefix.count : 0;
    _generator = [generator copy];
    [self startQueue:prefix startIndex:index];
}

- (void)startQueue:(NSArray<AMTrack *> *)tracks startIndex:(NSInteger)index {
    _queue = [tracks mutableCopy];
    if (!tracks.count) { [self publishQueue]; return; }
    _queueIndex = MIN(MAX(index, 0), (NSInteger)tracks.count - 1);
    if (_shuffle) {
        AMTrack *start = tracks[_queueIndex];
        NSMutableArray *rest = [tracks mutableCopy];
        [rest removeObjectAtIndex:_queueIndex];
        _shuffledQueue = [NSMutableArray arrayWithObject:start];
        [_shuffledQueue addObjectsFromArray:AMShuffled(rest)];
        _shuffleIndex = 0;
        [self publishQueue];
        [self loadIndex:0 autoplay:YES];
    } else {
        _shuffledQueue = [NSMutableArray array];
        _shuffleIndex = 0;
        [self publishQueue];
        [self loadIndex:_queueIndex autoplay:YES];
    }
}

/// Tops up a generated queue once fewer than kLowWatermark tracks remain.
- (void)maybeTopUp {
    if (!_canGrow || _toppingUp || !_generator) return;
    if (_loopMode == 1 && _boundaryIndex > 0) return;
    NSInteger remaining = (NSInteger)[self activeList].count - 1 - [self activeIndex];
    AMTrack *seed = _queue.lastObject;
    if (remaining >= kLowWatermark || !seed) return;
    _toppingUp = YES;
    NSMutableSet *exclude = [NSMutableSet set];
    for (AMTrack *t in _queue) [exclude addObject:@(t.trackId)];
    NSMutableArray *recent = [NSMutableArray array];
    for (NSUInteger i = _queue.count > 3 ? _queue.count - 3 : 0; i < _queue.count; i++) [recent addObject:_queue[i].artist];
    NSInteger batch = MAX(kTargetUpcoming - remaining, kLowWatermark);
    AMQueueGeneratorBlock gen = _generator;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSArray *more = gen(seed, exclude, recent, batch);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_toppingUp = NO;
            if (!self->_canGrow || !more.count || self->_generator != gen) return;
            [self->_queue addObjectsFromArray:more];
            if (self->_shuffle) [self->_shuffledQueue addObjectsFromArray:AMShuffled(more)];
            [self publishQueue];
        });
    });
}

- (void)addToQueue:(AMTrack *)track {
    if (!_currentTrack) { [self playQueue:@[track] startIndex:0]; return; }
    [self removeFutureDuplicates:track.trackId];
    [_queue addObject:track];
    if (_shuffle) [_shuffledQueue addObject:track];
    [self publishQueue];
}

- (void)playNext:(AMTrack *)track {
    AMTrack *current = _currentTrack;
    if (!current) { [self playQueue:@[track] startIndex:0]; return; }
    [self removeFutureDuplicates:track.trackId];
    NSInteger cur = [self indexOfId:current.trackId in:_queue];
    NSInteger insert = MIN(MAX((cur == NSNotFound ? -1 : cur) + 1, 0), (NSInteger)_queue.count);
    [_queue insertObject:track atIndex:insert];
    if (_shuffle) {
        [_shuffledQueue insertObject:track atIndex:MIN(_shuffleIndex + 1, (NSInteger)_shuffledQueue.count)];
    } else {
        NSInteger idx = [self indexOfId:current.trackId in:_queue];
        if (idx != NSNotFound) _queueIndex = idx;
    }
    [self publishQueue];
}

- (void)removeFutureDuplicates:(NSInteger)trackId {
    NSInteger qCur = _currentTrack ? [self indexOfId:_currentTrack.trackId in:_queue] : NSNotFound;
    if (qCur == NSNotFound) qCur = -1;
    NSMutableArray *q = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)_queue.count; i++) {
        if (!(_queue[i].trackId == trackId && i > qCur)) [q addObject:_queue[i]];
    }
    _queue = q;
    if (_shuffle) {
        NSMutableArray *s = [NSMutableArray array];
        for (NSInteger i = 0; i < (NSInteger)_shuffledQueue.count; i++) {
            if (!(_shuffledQueue[i].trackId == trackId && i > _shuffleIndex)) [s addObject:_shuffledQueue[i]];
        }
        _shuffledQueue = s;
    } else if (qCur >= 0) {
        _queueIndex = qCur;
    }
    [self publishQueue];
}

- (void)playTrackAt:(NSInteger)index {
    NSArray *list = [self activeList];
    if (!list.count) return;
    NSInteger target = MIN(MAX(index, 0), (NSInteger)list.count - 1);
    [self loadIndex:target autoplay:YES];
    if (self.onIncrementPlay) self.onIncrementPlay(list[target]);
}

#pragma mark - Transport

- (void)resume {
    [[AVAudioSession sharedInstance] setActive:YES error:nil];
    _wantsPlay = YES;
    SEL immediately = NSSelectorFromString(@"playImmediatelyAtRate:");
    if ([_player respondsToSelector:immediately]) {
        ((void (*)(id, SEL, float))objc_msgSend)(_player, immediately, _playbackSpeed);
    } else {
        _player.rate = _playbackSpeed;
    }
    [self setPlayingFlag:YES];
    [self updateNowPlaying];
}

- (void)pause {
    [_player pause];
    _wantsPlay = NO;
    [self setPlayingFlag:NO];
    [self updateNowPlaying];
}

- (void)togglePlayPause {
    if ([self playerIsRunning] || _isPlaying) {
        [self pause];
    } else if (_currentTrack) {
        if (!_player.currentItem) [self loadIndex:[self activeIndex] autoplay:YES];
        else [self resume];
    }
}

- (void)seekTo:(NSInteger)ms {
    [_player seekToTime:AMTime(ms, 1000) toleranceBefore:AMTimeZero toleranceAfter:AMTimeZero];
    _positionMs = ms;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMPlayerDidTickNotification object:self];
    [self updateNowPlaying];
}

- (void)next { [self advance:YES]; }

- (void)previous {
    NSArray *list = [self activeList];
    if (!list.count) return;
    if (_positionMs > 3000) { [self seekTo:0]; return; }
    NSInteger prev = [self activeIndex] - 1;
    NSInteger target = prev >= 0 ? prev : (NSInteger)list.count - 1; // wrap to the end at the very start
    [self loadIndex:target autoplay:YES];
    if (self.onIncrementPlay) self.onIncrementPlay(list[target]);
}

- (void)toggleLoop {
    _loopMode = (_loopMode + 1) % 3;
    if (_loopMode != 1) [self maybeTopUp];
    [self changed];
}

- (void)setPlaybackSpeed:(float)speed {
    _playbackSpeed = speed;
    if ([self playerIsRunning]) _player.rate = speed;
    [self changed];
    [self updateNowPlaying];
}

- (void)toggleShuffle { [self setShuffleEnabled:!_shuffle]; }

/// Only reorders what hasn't played yet; on a bounded context with a generated continuation
/// each side of the boundary is shuffled separately.
- (void)setShuffleEnabled:(BOOL)enabled {
    _shuffle = enabled;
    if (!_queue.count || !_currentTrack) { [self publishQueue]; return; }
    NSInteger cur = [self indexOfId:_currentTrack.trackId in:_queue];
    if (cur == NSNotFound) cur = 0;
    if (enabled) {
        NSMutableArray *list = [[_queue subarrayWithRange:NSMakeRange(0, cur + 1)] mutableCopy];
        NSInteger n = _queue.count;
        if (_boundaryIndex > cur + 1 && _boundaryIndex < n) {
            [list addObjectsFromArray:AMShuffled([_queue subarrayWithRange:NSMakeRange(cur + 1, _boundaryIndex - cur - 1)])];
            [list addObjectsFromArray:AMShuffled([_queue subarrayWithRange:NSMakeRange(_boundaryIndex, n - _boundaryIndex)])];
        } else {
            [list addObjectsFromArray:AMShuffled([_queue subarrayWithRange:NSMakeRange(cur + 1, n - cur - 1)])];
        }
        _shuffledQueue = list;
        _shuffleIndex = cur;
        _queueIndex = cur;
    } else {
        _queueIndex = cur;
        _shuffledQueue = [NSMutableArray array];
        _shuffleIndex = 0;
    }
    [self publishQueue];
}

- (void)stop {
    [_player pause];
    [self observeItem:nil];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _wantsPlay = NO;
    _isPlaying = NO;
    _currentTrack = nil;
    _positionMs = 0;
    _durationMs = 0;
    _canGrow = NO;
    _boundaryIndex = 0;
    _generator = nil;
    _queue = [NSMutableArray array];
    _shuffledQueue = [NSMutableArray array];
    [self publishQueue];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
}

#pragma mark - Now Playing / remote commands

- (void)setupRemoteCommands {
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
    Class centerClass = NSClassFromString(@"MPRemoteCommandCenter"); // iOS 7.1+
    if (!centerClass) return;
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    __weak AMPlayer *weakSelf = self;
    [center.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        if (!weakSelf.isPlaying) [weakSelf togglePlayPause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [center.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        [weakSelf pause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [center.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        [weakSelf togglePlayPause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [center.nextTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        [weakSelf next];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [center.previousTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        [weakSelf previous];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    // Lock-screen scrubbing: iOS 9.1+.
    if ([center respondsToSelector:@selector(changePlaybackPositionCommand)]) {
        [center.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
            if (![e isKindOfClass:NSClassFromString(@"MPChangePlaybackPositionCommandEvent")]) return MPRemoteCommandHandlerStatusCommandFailed;
            [weakSelf seekTo:(NSInteger)([(MPChangePlaybackPositionCommandEvent *)e positionTime] * 1000)];
            return MPRemoteCommandHandlerStatusSuccess;
        }];
    }
}

- (void)handleRemoteControlEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlPlay: if (!_isPlaying) [self togglePlayPause]; break;
        case UIEventSubtypeRemoteControlPause: [self pause]; break;
        case UIEventSubtypeRemoteControlTogglePlayPause: [self togglePlayPause]; break;
        case UIEventSubtypeRemoteControlNextTrack: [self next]; break;
        case UIEventSubtypeRemoteControlPreviousTrack: [self previous]; break;
        default: break;
    }
}

- (void)updateNowPlaying {
    AMTrack *track = _currentTrack;
    MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
    if (!track) { center.nowPlayingInfo = nil; return; }
    NSMutableDictionary *info = [@{MPMediaItemPropertyTitle: track.title,
                                   MPMediaItemPropertyArtist: track.artist,
                                   MPMediaItemPropertyAlbumTitle: track.album ?: track.genre,
                                   MPMediaItemPropertyPlaybackDuration: @(_durationMs / 1000.0),
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: @(_positionMs / 1000.0),
                                   MPNowPlayingInfoPropertyPlaybackRate: @(_isPlaying ? _playbackSpeed : 0)} mutableCopy];
    if (AMSystemAtLeast(8, 0)) info[@"MPNowPlayingInfoPropertyDefaultPlaybackRate"] = @(_playbackSpeed);
    if (AMSystemAtLeast(10, 0)) info[@"MPNowPlayingInfoPropertyMediaType"] = @1; // audio
    if (_artwork && _artworkTrackId == track.trackId) info[MPMediaItemPropertyArtwork] = _artwork;
    else [self loadArtwork:track];
    center.nowPlayingInfo = info;
}

- (void)loadArtwork:(AMTrack *)track {
    NSURL *url = self.coverURLProvider ? self.coverURLProvider(track) : nil;
    if (!url) return;
    [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
        if (!image || self.currentTrack.trackId != track.trackId || self->_artworkTrackId == track.trackId) return;
        self->_artwork = [[MPMediaItemArtwork alloc] initWithImage:image];
        self->_artworkTrackId = track.trackId;
        [self updateNowPlaying];
    }];
}

@end
