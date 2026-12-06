#import "AMUI.h"

/// Port of ArtistScreen.kt: blurred hero, play controls, Wikipedia bio, tracks.
@interface AMArtistViewController : AMListViewController
- (instancetype)initWithName:(NSString *)name;
@end

/// Port of AlbumScreen.kt.
@interface AMAlbumViewController : AMListViewController
- (instancetype)initWithName:(NSString *)name;
@end

/// Port of PlaylistScreen.kt: edit mode renames, toggles visibility, adds, moves and removes songs.
@interface AMPlaylistViewController : AMListViewController
- (instancetype)initWithPlaylistId:(NSInteger)playlistId;
@end

/// Port of HistoryScreen.kt.
@interface AMHistoryViewController : AMListViewController
@end

/// Port of EqualizerScreen.kt.
@interface AMEqualizerViewController : AMListViewController
@end

/// Port of BulkDownloadScreen.kt.
@interface AMBulkDownloadViewController : AMListViewController
@end
