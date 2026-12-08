#import <Foundation/Foundation.h>
#import "AMModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^AMErrorBlock)(NSError *_Nullable error);
typedef void (^AMTracksBlock)(NSArray<AMTrack *> *_Nullable tracks, NSError *_Nullable error);

/// Port of PurpleClient.kt — talks to the Amethyst Music api.php backend. Every completion runs
/// on the main queue. Cookies use the shared cookie storage.
@interface AMClient : NSObject
@property (nonatomic, copy, readonly) NSString *baseUrl;
@property (nonatomic, strong, readonly) NSURLSession *session;

+ (NSArray<NSString *> *)defaultGenres;

- (instancetype)initWithBaseUrl:(NSString *)baseUrl;
- (void)setUsername:(nullable NSString *)username password:(nullable NSString *)password;
- (BOOL)hasCredentials;
- (void)clearSession;
- (BOOL)hasValidSession;

- (NSURL *)musicURL:(NSInteger)trackId;
- (NSURL *)coverURL:(NSInteger)trackId;

- (void)validateServer:(void (^)(NSString *_Nullable siteName, NSError *_Nullable error))done;
- (void)login:(NSString *)user password:(NSString *)pass done:(void (^)(BOOL isAdmin, NSError *_Nullable error))done;
- (void)registerUser:(NSString *)user password:(NSString *)pass done:(AMErrorBlock)done;
- (void)fetchTracks:(AMTracksBlock)done;
- (void)incrementPlay:(NSInteger)trackId;
- (void)fetchRecommendations:(NSInteger)limit done:(AMTracksBlock)done;
- (void)fetchHistory:(NSInteger)limit done:(AMTracksBlock)done;
- (void)fetchUserAffinity:(void (^)(AMUserAffinity *_Nullable affinity))done;
- (void)fetchGenres:(void (^)(NSArray<NSString *> *genres))done;

- (void)uploadTitle:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
              music:(NSData *)music musicName:(NSString *)musicName cover:(nullable NSData *)cover
          coverName:(nullable NSString *)coverName done:(AMErrorBlock)done;
- (void)editTrack:(NSInteger)trackId title:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre
            album:(NSString *)album cover:(nullable NSData *)cover coverName:(nullable NSString *)coverName done:(AMErrorBlock)done;
- (void)deleteTrack:(NSInteger)trackId done:(AMErrorBlock)done;

- (void)fetchPlaylists:(void (^)(NSArray<AMPlaylist *> *_Nullable playlists, NSError *_Nullable error))done;
- (void)fetchPlaylistTracks:(NSArray<NSNumber *> *)ids done:(AMTracksBlock)done;
- (void)createPlaylist:(NSString *)name isPublic:(BOOL)isPublic done:(AMErrorBlock)done;
- (void)renamePlaylist:(NSInteger)playlistId name:(NSString *)name done:(AMErrorBlock)done;
- (void)setPlaylist:(NSInteger)playlistId public:(BOOL)isPublic done:(AMErrorBlock)done;
- (void)reorderPlaylist:(NSInteger)playlistId songIds:(NSArray<NSNumber *> *)ids done:(AMErrorBlock)done;
- (void)addToPlaylist:(NSInteger)playlistId trackId:(NSInteger)trackId done:(AMErrorBlock)done;
- (void)removeFromPlaylist:(NSInteger)playlistId trackId:(NSInteger)trackId done:(AMErrorBlock)done;
- (void)deletePlaylist:(NSInteger)playlistId done:(AMErrorBlock)done;
@end

/// The challenge handler shared with the downloader: trusts the configured host's certificate
/// (self-hosted servers often use self-signed ones).
BOOL AMHandleServerTrust(NSURLAuthenticationChallenge *challenge, NSString *_Nullable host,
                         void (^completion)(NSURLSessionAuthChallengeDisposition, NSURLCredential *_Nullable));

NS_ASSUME_NONNULL_END
