#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Port of ServerPreferences.kt + SessionPersistence.kt. Same UserDefaults keys and Keychain
/// service as the iOS 15+ app, so settings carry over when a device moves between the two.
@interface AMPreferences : NSObject
@property (nonatomic, copy, nullable) NSString *serverUrl;
@property (nonatomic, copy, nullable) NSString *savedUsername;
@property (nonatomic, copy, nullable) NSString *savedPassword; // Keychain
@property (nonatomic) BOOL isAdmin;
@property (nonatomic) BOOL adminModeEnabled;
@property (nonatomic) BOOL artistLinksEnabled;
@property (nonatomic) BOOL artistLinksInListsEnabled;
@property (nonatomic) uint32_t backgroundColor;
@property (nonatomic) BOOL useHarmony;
@property (nonatomic) BOOL dynamicThemeEnabled;
@property (nonatomic) BOOL dynamicThemeFullPlayerOnly;
@property (nonatomic) uint32_t dynamicFallbackColor;
@property (nonatomic) BOOL dynamicFallbackHarmony;
@property (nonatomic) float defaultPlaybackSpeed;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, copy) NSSet<NSString *> *ignoredGenres;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *recentGenrePlays;

- (void)recordGenrePlay:(NSString *)genre;
- (BOOL)hasServer;
- (void)saveUsername:(NSString *)username password:(NSString *)password;
- (void)clearCredentials;
+ (NSString *)normalizeServerUrl:(NSString *)raw;
@end

NS_ASSUME_NONNULL_END
