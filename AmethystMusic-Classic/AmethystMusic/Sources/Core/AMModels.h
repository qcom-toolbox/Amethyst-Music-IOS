#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const AMUntaggedGenre; // "Autre"

/// Port of Track.kt — decoded leniently (ints may arrive as strings, nulls are common).
@interface AMTrack : NSObject <NSCopying>
@property (nonatomic) NSInteger trackId;
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *cover;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic) NSInteger playCount;
@property (nonatomic) NSInteger duration;
@property (nonatomic) NSInteger uploaderId;
@property (nonatomic, strong, nullable) NSNumber *albumId;
@property (nonatomic, copy, nullable) NSString *album;

+ (nullable instancetype)trackWithJSON:(id)json;
+ (NSArray<AMTrack *> *)tracksWithJSONArray:(id)json;
- (NSDictionary *)JSONObject;
- (NSString *)fileExtension;
- (NSString *)coverExtension;
@end

/// Port of Playlist.
@interface AMPlaylist : NSObject <NSCopying>
@property (nonatomic) NSInteger playlistId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSArray<NSNumber *> *songIds;
@property (nonatomic, copy) NSString *creatorName;
@property (nonatomic) BOOL isPublic;
+ (nullable instancetype)playlistWithJSON:(id)json;
- (BOOL)containsTrackId:(NSInteger)trackId;
@end

/// Album / artist search results, grouped client-side.
@interface AMSummary : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSInteger trackCount;
@property (nonatomic, strong) AMTrack *coverTrack;
@end

/// The user's taste profile from action=user_affinity.
@interface AMUserAffinity : NSObject
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *genre;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *artist;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSNumber *> *album;
+ (instancetype)empty;
+ (instancetype)affinityWithJSON:(NSDictionary *)json;
@end

@interface AMLyricLine : NSObject
@property (nonatomic) NSInteger timeMs;
@property (nonatomic, copy) NSString *text;
@end

@interface AMArtistBio : NSObject
@property (nonatomic, copy) NSString *extract;
@property (nonatomic, copy) NSString *pageUrl;
@end

typedef NS_ENUM(NSInteger, AMSortOrder) {
    AMSortPopularity, AMSortTitleAsc, AMSortArtistAsc, AMSortDateUploadDesc, AMSortDateUploadAsc
};

typedef NS_ENUM(NSInteger, AMSearchScope) {
    AMSearchScopeAll, AMSearchScopeSongs, AMSearchScopeArtists, AMSearchScopeAlbums, AMSearchScopePlaylists
};
NSString *AMSearchScopeLabelKey(AMSearchScope scope);

typedef NS_ENUM(NSInteger, AMScreen) { AMScreenSetup, AMScreenLogin, AMScreenMain };

/// Lenient JSON helpers.
NSInteger AMJSONInt(id _Nullable value, NSInteger fallback);
NSNumber *_Nullable AMJSONNumber(id _Nullable value);
NSString *_Nullable AMJSONString(id _Nullable value);
BOOL AMJSONFlag(id _Nullable value);

NSError *AMError(NSString *message);

NS_ASSUME_NONNULL_END
