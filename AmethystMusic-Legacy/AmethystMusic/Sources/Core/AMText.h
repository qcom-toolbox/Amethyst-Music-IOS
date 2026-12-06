#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Decodes what PHP's htmlspecialchars(ENT_QUOTES) leaves behind.
NSString *AMHtmlDecode(NSString *raw);

/// SearchText.kt: punctuation in the text is optional, case is ignored, apostrophe variants match.
NSString *AMSearchPrepare(NSString *_Nullable raw);
BOOL AMSearchMatches(NSString *_Nullable text, NSString *query);

/// ArtistUtils.kt
NSString *AMAndWord(NSString *lang);
NSString *AMFixEntities(NSString *raw, NSString *lang);
NSArray<NSString *> *AMSplitArtistNames(NSString *_Nullable raw);
BOOL AMTrackBelongsToArtist(NSString *trackArtist, NSString *artistName, NSString *lang);

NSString *AMFormatTime(NSInteger ms);
NSString *AMFormatSpeed(float speed);
NSArray<NSNumber *> *AMPlaybackSpeeds(void);

/// In-app language switching. An empty language means "follow the system".
@interface AMLocalization : NSObject
+ (NSArray<NSArray<NSString *> *> *)supported; // @[code, key]
+ (void)applyLanguage:(NSString *)language;
+ (NSString *)effectiveCode;
+ (NSString *)string:(NSString *)key;
@end

/// tr("key")
NSString *AMTr(NSString *key);
/// tr("key", args…) — format with positional specifiers.
NSString *AMTrf(NSString *key, ...);
/// "%1$d tracks"
NSString *AMTracksCount(NSInteger count);

NS_ASSUME_NONNULL_END
