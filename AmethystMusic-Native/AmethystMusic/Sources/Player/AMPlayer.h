#import <AVFoundation/AVFoundation.h>
#import "AMModels.h"
#import "AMEqualizer.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted (coalesced, main queue) when track / play state / queue / modes change.
extern NSString *const AMPlayerDidChangeNotification;
/// Posted 4× a second while something is loaded (position/duration).
extern NSString *const AMPlayerDidTickNotification;

typedef NSArray<AMTrack *> *_Nonnull (^AMQueueGeneratorBlock)(AMTrack *seed, NSSet<NSNumber *> *exclude, NSArray<NSString *> *recentArtists, NSInteger size);

/// Port of MusicPlayer.kt on AVPlayer: canonical queue, pre-shuffled queue, bounded vs generated
/// queues that top themselves up, and a boundary so repeat-all on an artist/album loops just
/// that page's tracks. Lock screen controls replace the Android MediaSession; AirPlay replaces Cast.
@interface AMPlayer : NSObject
@property (nonatomic, strong, readonly) AMEqualizer *equalizer;
@property (nonatomic, strong, readonly, nullable) AMTrack *currentTrack;
@property (nonatomic, readonly) BOOL isPlaying;
@property (nonatomic, readonly) NSInteger positionMs;
@property (nonatomic, readonly) NSInteger durationMs;
@property (nonatomic, copy, readonly) NSArray<AMTrack *> *activeQueue;
@property (nonatomic, readonly) NSInteger loopMode; // 0 off, 1 all, 2 one
@property (nonatomic, readonly) BOOL shuffle;
@property (nonatomic, readonly) float playbackSpeed;

@property (nonatomic, copy, nullable) NSURL *_Nullable (^streamURLProvider)(AMTrack *track);
@property (nonatomic, copy, nullable) NSURL *_Nullable (^coverURLProvider)(AMTrack *track);
@property (nonatomic, copy, nullable) void (^onIncrementPlay)(AMTrack *track);
@property (nonatomic, copy, nullable) void (^onPlaybackError)(AMTrack *track);

- (void)playQueue:(NSArray<AMTrack *> *)tracks startIndex:(NSInteger)index;
- (void)playGenerated:(NSArray<AMTrack *> *)prefix startIndex:(NSInteger)index generator:(AMQueueGeneratorBlock)generator;
- (void)addToQueue:(AMTrack *)track;
- (void)playNext:(AMTrack *)track;
- (void)playTrackAt:(NSInteger)index;
- (void)pause;
- (void)togglePlayPause;
- (void)seekTo:(NSInteger)ms;
- (void)next;
- (void)previous;
- (void)toggleLoop;
- (void)setPlaybackSpeed:(float)speed;
- (void)toggleShuffle;
- (void)stop;
/// iOS 7.0 lock screen controls arrive as UIEvents (MPRemoteCommandCenter needs 7.1).
- (void)handleRemoteControlEvent:(UIEvent *)event;
@end

NS_ASSUME_NONNULL_END
