#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const AMEqualizerDidChangeNotification;

/// Stand-in for android.media.audiofx.Equalizer: five bands, ±15 dB (millibels, like Android),
/// the AOSP presets, filtered in an MTAudioProcessingTap (iOS 6+) on each AVPlayerItem.
@interface AMEqualizer : NSObject
@property (nonatomic, readonly) BOOL isEnabled;
@property (nonatomic, readonly) NSArray<NSNumber *> *bandLevels; // millibels
@property (nonatomic, readonly) NSInteger currentPreset;          // -1 = custom

/// NO before iOS 6 (no MTAudioProcessingTap): the settings screen explains it instead.
+ (BOOL)isSupported;
+ (NSArray<NSNumber *> *)bandFrequencies;
+ (NSInteger)minLevel;
+ (NSInteger)maxLevel;
+ (NSArray<NSString *> *)presetNames;

- (void)setEnabled:(BOOL)enabled;
- (void)setBand:(NSInteger)band level:(NSInteger)level;
- (void)usePreset:(NSInteger)index;
- (void)reset;
- (void)attachToItem:(AVPlayerItem *)item;
@end

NS_ASSUME_NONNULL_END
