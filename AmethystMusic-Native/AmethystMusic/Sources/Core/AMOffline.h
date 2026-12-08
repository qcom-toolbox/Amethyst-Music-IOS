#import <Foundation/Foundation.h>
#import "AMModels.h"

NS_ASSUME_NONNULL_BEGIN

@class AMClient;

/// Port of OfflineLibrary.kt — downloaded tracks under Application Support/offline, indexed by
/// (serverUrl, trackId) in index.json (same shape as the Android and iOS 15+ apps).
@interface AMOfflineLibrary : NSObject
@property (nonatomic, copy, readonly) NSString *rootDir;
- (NSArray<AMTrack *> *)tracksForServer:(NSString *)server;
- (NSSet<NSNumber *> *)downloadedIdsForServer:(NSString *)server;
- (BOOL)hasTracksForServer:(nullable NSString *)server;
- (nullable NSURL *)musicURLForServer:(NSString *)server trackId:(NSInteger)trackId;
- (nullable NSURL *)coverURLForServer:(NSString *)server trackId:(NSInteger)trackId;
- (NSString *)musicFileForTrack:(AMTrack *)track;
- (NSString *)coverFileForTrack:(AMTrack *)track;
- (void)addEntryForServer:(NSString *)server track:(AMTrack *)track music:(NSString *)musicRel cover:(nullable NSString *)coverRel;
- (BOOL)updateMetadataForServer:(NSString *)server track:(AMTrack *)track cover:(nullable NSString *)coverRel;
- (void)removeServer:(NSString *)server trackId:(NSInteger)trackId;
- (void)reload;
@end

/// Port of TrackDownloader.kt — file downloads with progress, cancellable.
@interface AMDownloader : NSObject
- (void)downloadTrack:(AMTrack *)track client:(AMClient *)client server:(NSString *)server library:(AMOfflineLibrary *)library
             progress:(void (^)(double fraction))progress done:(void (^)(NSError *_Nullable error, BOOL cancelled))done;
- (void)downloadCoverOf:(AMTrack *)track client:(AMClient *)client to:(NSString *)path done:(void (^)(NSError *_Nullable error))done;
- (void)cancelAll;
@end

typedef NS_ENUM(NSInteger, AMLyricsResult) { AMLyricsFound, AMLyricsNotFound, AMLyricsFailed };

/// Port of LyricsCache.kt + the lrclib fetch/parse.
@interface AMLyricsService : NSObject
- (nullable NSString *)cached:(NSInteger)trackId;
- (void)put:(NSInteger)trackId lyrics:(NSString *)lyrics;
- (void)clear;
- (void)fetchTitle:(NSString *)title artist:(NSString *)artist done:(void (^)(AMLyricsResult result, NSString *_Nullable lrc))done;
+ (NSArray<AMLyricLine *> *)parseLrc:(NSString *)lrc;
@end

/// Port of WikipediaClient.kt — artist bios, falling back to English.
@interface AMWikipedia : NSObject
+ (void)fetchBio:(NSString *)artist lang:(NSString *)lang done:(void (^)(AMArtistBio *_Nullable bio))done;
@end

NS_ASSUME_NONNULL_END
