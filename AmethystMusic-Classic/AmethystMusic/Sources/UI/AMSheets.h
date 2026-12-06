#import "AMUI.h"

/// Presents `root` in a themed navigation controller (form sheet on iPad) over the top-most screen.
void AMPresentSheet(UIViewController *root);

/// Port of CreatePlaylistDialog.
@interface AMCreatePlaylistViewController : AMListViewController
@end

/// Port of AddToPlaylistDialog.
@interface AMAddToPlaylistViewController : AMListViewController
- (instancetype)initWithTrack:(AMTrack *)track;
@end

/// Port of AddSongsToPlaylistDialog (multi-select with its own search field).
@interface AMAddSongsViewController : AMListViewController
- (instancetype)initWithPlaylist:(AMPlaylist *)playlist existing:(NSSet<NSNumber *> *)existing;
@end

/// Port of UploadDialog. The music picker is the Files picker on iOS 8+ and the music library
/// (DRM-free songs, exported to .m4a) on iOS 7.
@interface AMUploadViewController : AMListViewController
@end

/// Port of EditTrackDialog.kt, including the 5-step delete confirmation.
@interface AMEditTrackViewController : AMListViewController
- (instancetype)initWithTrack:(AMTrack *)track;
@end
