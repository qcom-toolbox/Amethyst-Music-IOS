#import <Foundation/Foundation.h>
#import "AMModels.h"

NS_ASSUME_NONNULL_BEGIN

@class AMEqualizer;

/// What AMPlayer needs from a playback back end. Everything runs on the main thread.
@protocol AMAudioEngine <NSObject>
@property (nonatomic, copy, nullable) void (^onEnded)(void);
@property (nonatomic, copy, nullable) void (^onFailed)(void);
/// nil clears the current item.
- (void)loadURL:(nullable NSURL *)url;
- (BOOL)hasItem;
- (void)playAtRate:(float)rate;
- (void)pause;
- (void)setRate:(float)rate;
- (void)seekToSeconds:(double)seconds;
- (double)currentSeconds;
/// 0 when not known yet.
- (double)durationSeconds;
/// YES while audio is actually advancing (or, where that can't be told, while play was asked for).
- (BOOL)isRunning;
/// Called four times a second by AMPlayer.
- (void)tick;
@end

/// AVPlayer (iOS 4+), with the equalizer tap from iOS 6.
@interface AMAVEngine : NSObject <AMAudioEngine>
- (instancetype)initWithEqualizer:(AMEqualizer *)equalizer;
@end

/// iPhone OS 2–3: AudioFileStream + AudioQueue fed by NSURLConnection (or the file, offline).
/// No speed change (the queue's play-rate parameter is iOS 7+). AM_FORCE_AUDIOQUEUE=1 uses it
/// everywhere, for testing.
@interface AMQueueEngine : NSObject <AMAudioEngine>
@end

/// The right engine for the running system.
id<AMAudioEngine> AMMakeAudioEngine(AMEqualizer *equalizer);
/// NO when only AMQueueEngine is available (no playback speed).
BOOL AMEngineSupportsRate(void);

/// Audio session: playback category, interruptions and "headphones unplugged", on every version
/// (AVAudioSession notifications on iOS 6+, the C AudioSession API before).
extern NSString *const AMAudioInterruptionNotification;   // userInfo @"began": NSNumber(BOOL), @"resume": NSNumber(BOOL)
extern NSString *const AMAudioRouteLostNotification;      // the previous output device went away
void AMAudioSessionSetup(void);
void AMAudioSessionActivate(void);

NS_ASSUME_NONNULL_END
