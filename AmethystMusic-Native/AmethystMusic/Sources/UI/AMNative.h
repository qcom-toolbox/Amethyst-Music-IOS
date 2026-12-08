// Shared pieces of the native UI: stock UIKit tables, cells and bars, the system tint, no custom
// drawing. Built for 32-bit devices (iPhone 4/4S/5/5c, iPad 2–4, iPad mini 1, iPod touch 5) on
// iOS 7–10, from 3.5" screens up.
#import <UIKit/UIKit.h>
#import "AMAppModel.h"
#import "AMPlayer.h"
#import "AMImageLoader.h"
#import "AMText.h"

NS_ASSUME_NONNULL_BEGIN

/// The one accent colour of the native UI (purple), used as the window tint.
UIColor *AMNativeTint(void);

/// A 4:3-safe cover thumbnail size for table rows.
extern const CGFloat AMThumbSize;

/// Sets `imageView`'s image to a cached, pre-scaled thumbnail of the cover at `url` (loading it in
/// the background), keeping a placeholder of the right size meanwhile so rows don't jump.
void AMSetThumbnail(UITableViewCell *cell, NSURL *_Nullable url, BOOL round);
/// `image` drawn as a row thumbnail (aspect fill, rounded corners or a circle).
UIImage *AMScaledThumb(UIImage *image, BOOL round, CGFloat screenScale);

/// Base class for every list: a stock UITableViewController that rebuilds its rows whenever the
/// model or the player changes, and shows a "Now Playing" button while something is loaded.
@interface AMTableController : UITableViewController
/// Override: recompute the data the table shows. Called before every reload.
- (void)rebuild;
/// Rebuilds and reloads (coalesced to once per run-loop turn).
- (void)setNeedsReload;
/// YES (default) to listen to the player too (playing-track highlight).
@property (nonatomic) BOOL observesPlayer;
/// NO to hide the Now Playing button (e.g. inside the player's own screens).
@property (nonatomic) BOOL showsNowPlaying;
/// Sets the screen's own right bar buttons, keeping the Now Playing button.
- (void)setOwnRightItems:(NSArray<UIBarButtonItem *> *)own;
@end

/// Presents the full-screen player (implemented by the tab controller).
void AMOpenNowPlaying(void);

/// Height of the mini player shown above the tab bar while a track is loaded.
extern const CGFloat AMMiniPlayerHeight;
/// YES while the mini player is on screen (lists inside the tabs leave room for it).
BOOL AMMiniPlayerShown(void);

/// Subtitle cell for a track: cover thumbnail, title, artist, a "…" button, download state.
@interface AMTrackCell : UITableViewCell
@property (nonatomic, copy, nullable) void (^onMore)(UIView *sender);
- (void)setTrack:(AMTrack *)track;
+ (CGFloat)height;
@end

/// Subtitle cell with a thumbnail and a disclosure chevron (artists, albums, playlists).
@interface AMSubtitleCell : UITableViewCell
@end

/// The track action sheet: play next, add to queue, add to playlist, artist/album pages, remove
/// from playlist, edit (admin), download / remove download.
void AMShowTrackMenu(UIViewController *vc, AMTrack *track, UIView *_Nullable source, void (^_Nullable removeFromPlaylist)(void));

/// Opens the artist page; with several artists in the field, asks which one.
void AMOpenArtistField(UIViewController *vc, NSString *artistField, UIView *_Nullable source);

/// "A and B" in the UI language.
NSString *AMJoinedArtists(NSString *artistField);

/// Presents `root` in a navigation controller (form sheet on iPad) over the top-most screen.
void AMPresentSheet(UIViewController *root);

/// A header view with a centered cover (artist / album / playlist pages), sized to the width.
UIView *AMCoverHeader(NSURL *_Nullable cover, NSString *title, NSString *_Nullable subtitle, BOOL round, CGFloat width);

/// A row of "Play" and "Shuffle" buttons for the top of a track list.
UIView *AMPlayShuffleBar(CGFloat width, void (^play)(void), void (^shuffle)(void));

/// Label of a genre (the untagged genre is shown as "Other").
NSString *AMGenreLabel(NSString *genre);

/// Small screens (3.5", 480 pt tall) get tighter layouts.
BOOL AMIsShortScreen(void);

NS_ASSUME_NONNULL_END
