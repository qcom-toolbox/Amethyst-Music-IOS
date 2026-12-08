#import "AMList.h"

/// Artist page: Wikipedia bio, albums, songs.
@interface AMArtistViewController : AMListController
- (instancetype)initWithName:(NSString *)name;
@end

/// Album page.
@interface AMAlbumViewController : AMListController
- (instancetype)initWithName:(NSString *)name;
@end

/// Playlist page: play, reorder / remove (Edit), rename, public / private, add songs, delete.
@interface AMPlaylistViewController : AMListController
- (instancetype)initWithPlaylistId:(NSInteger)playlistId;
@end

/// Everything the user listened to.
@interface AMHistoryViewController : AMListController
@end

/// Five bands and the presets (iOS 7+, the tap runs on every supported version).
@interface AMEqualizerViewController : AMListController
@end

/// Download or remove many songs at once.
@interface AMBulkDownloadViewController : AMListController
@end
