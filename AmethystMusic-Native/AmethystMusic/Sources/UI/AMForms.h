#import "AMNative.h"

NS_ASSUME_NONNULL_BEGIN

/// A borderless text field for a grouped-table row.
UITextField *AMMakeFormField(NSString *placeholder);
/// A grouped-table cell holding `field` across its full width (the placeholder names it).
UITableViewCell *AMFormFieldCell(UITableView *tableView, NSString *label, UITextField *field);
/// textContentType (iOS 10+, for password AutoFill); a no-op before.
void AMSetContentType(UITextField *field, NSString *type);

/// Asks for a name and creates a private playlist.
void AMPromptCreatePlaylist(UIViewController *vc);

/// Picks a playlist to add `track` to.
@interface AMAddToPlaylistViewController : UITableViewController
- (instancetype)initWithTrack:(AMTrack *)track;
@end

/// Multi-select list of the library's songs not yet in `playlist`.
@interface AMAddSongsViewController : UITableViewController
- (instancetype)initWithPlaylist:(AMPlaylist *)playlist existing:(NSSet<NSNumber *> *)existing;
@end

/// Admin: upload a song. The music comes from the Files picker on iOS 8+ and from the music
/// library (DRM-free songs, exported to .m4a) on iOS 7.
UIViewController *AMMakeUploadViewController(void);

/// Admin: edit a song's metadata and cover, or delete it (five confirmations, like Android).
UIViewController *AMMakeEditTrackViewController(AMTrack *track);

NS_ASSUME_NONNULL_END
