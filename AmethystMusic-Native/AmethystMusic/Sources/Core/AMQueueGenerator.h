#import <Foundation/Foundation.h>
#import "AMModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Port of QueueGenerator.kt — the client-side "DJ continuation" filling a queue after its seed:
/// same-artist / same-genre / discovery / random picks by weighted sampling, threaded so the
/// same artist never repeats back-to-back.
@interface AMQueueGenerator : NSObject
+ (NSArray<AMTrack *> *)batchForSeed:(AMTrack *)seed pool:(NSArray<AMTrack *> *)pool exclude:(NSSet<NSNumber *> *)exclude
                            affinity:(AMUserAffinity *)affinity recentArtists:(NSArray<NSString *> *)recent size:(NSInteger)size;
@end

NS_ASSUME_NONNULL_END
