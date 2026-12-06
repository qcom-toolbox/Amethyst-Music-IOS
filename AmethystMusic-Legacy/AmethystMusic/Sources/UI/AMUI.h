#import <UIKit/UIKit.h>
#import "AMAppModel.h"
#import "AMImageLoader.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AMWeight) { AMWeightRegular, AMWeightMedium, AMWeightSemibold, AMWeightBold, AMWeightHeavy };
UIFont *AMFont(CGFloat size, AMWeight weight);
UIFont *AMMonoDigitsFont(CGFloat size);

/// Applies the theme to bars and (iOS 13+) the window's light/dark style.
void AMApplyBarTheme(UINavigationBar *_Nullable bar, AMTheme *theme);
void AMApplyTabBarTheme(UITabBar *bar, AMTheme *theme);
void AMApplyWindowStyle(UIWindow *_Nullable window, AMTheme *theme);
UIBarButtonItem *AMIconButton(NSString *icon, id target, SEL action);

/// Blurred, darkened copy of an image for hero headers (Core Image; works on iOS 7).
void AMBlurredImage(UIImage *image, void (^done)(UIImage *_Nullable blurred));

#pragma mark - Row model

@interface AMRow : NSObject
@property (nonatomic, copy) NSString *reuse;
@property (nonatomic) CGFloat height;
@property (nonatomic, copy, nullable) void (^configure)(__kindof UITableViewCell *cell);
@property (nonatomic, copy, nullable) void (^select)(void);
@property (nonatomic, strong, nullable) AMTrack *track;    // enables swipe actions (iOS 8+) and long-press menu
@property (nonatomic, copy, nullable) void (^removeFromPlaylist)(void);
@property (nonatomic) BOOL showDownloadActions;
@property (nonatomic) BOOL movable;
@property (nonatomic) BOOL deletable;
@property (nonatomic, strong, nullable) id payload;
+ (instancetype)reuse:(NSString *)reuse height:(CGFloat)height configure:(nullable void (^)(id cell))configure select:(nullable void (^)(void))select;
@end

typedef NS_ENUM(NSInteger, AMHeaderStyle) { AMHeaderAccent, AMHeaderGrouped };

@interface AMSection : NSObject
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *footer;
@property (nonatomic) AMHeaderStyle headerStyle;
@property (nonatomic, strong) NSMutableArray<AMRow *> *rows;
+ (instancetype)title:(nullable NSString *)title;
@end

#pragma mark - List controller

/// A themed table driven by -buildSections, rebuilt whenever the model changes. Optionally shows
/// the shared search bar (with scope buttons once a query is typed) as the table header.
@interface AMListViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong, readonly) UITableView *tableView;
@property (nonatomic, strong, readonly) NSArray<AMSection *> *sections;
@property (nonatomic) BOOL showsSearch;
@property (nonatomic) BOOL includePlaylistScope;
@property (nonatomic) BOOL grouped;
@property (nonatomic) BOOL refreshable;
@property (nonatomic) BOOL usesPlayerTheme;
- (instancetype)initGrouped:(BOOL)grouped;
- (NSArray<AMSection *> *)buildSections;
- (void)reload;
- (void)applyTheme;
- (AMTheme *)currentTheme;
- (void)refreshPulled:(void (^)(void))done;
/// Rows for search results (artists, albums, playlists, songs) — shared by several tabs.
- (NSArray<AMSection *> *)resultSectionsWithTracks:(NSArray<AMTrack *> *)tracks artists:(NSArray<AMSummary *> *)artists
                                            albums:(NSArray<AMSummary *> *)albums playlists:(NSArray<AMPlaylist *> *)playlists
                                    browsingList:(nullable NSArray<AMTrack *> *)browsingList showEmpty:(BOOL)showEmpty;
- (AMRow *)trackRow:(AMTrack *)track artistLinks:(BOOL)links tap:(void (^)(void))tap;
- (AMRow *)messageRow:(NSString *)text;
- (AMRow *)artistRow:(AMSummary *)artist;
- (AMRow *)albumRow:(AMSummary *)album;
- (AMRow *)playlistRow:(AMPlaylist *)playlist;
- (AMRow *)playControlsRowPlay:(void (^)(void))play shuffle:(void (^)(void))shuffle;
/// Called after the user drags a movable row (rows already reordered in `section`).
- (void)rowsMovedInSection:(AMSection *)section;
- (AMRow *)plainButtonRow:(NSString *)title icon:(nullable NSString *)icon destructive:(BOOL)destructive action:(void (^)(void))action;
@end

#pragma mark - Cells & views

@interface AMTrackCell : UITableViewCell
@property (nonatomic, strong, readonly) AMCoverView *cover;
@property (nonatomic, strong, readonly) UILabel *titleLabel, *artistLabel;
@property (nonatomic, strong, readonly) UIButton *moreButton;
@property (nonatomic, copy, nullable) void (^onMore)(UIView *sender);
@property (nonatomic, copy, nullable) void (^onArtist)(void);
- (void)setTrack:(AMTrack *)track artistLinks:(BOOL)links theme:(AMTheme *)theme;
@end

/// Image + title + subtitle (+ chevron). Used for artist/album/playlist results and pickers.
@interface AMResultCell : UITableViewCell
@property (nonatomic, strong, readonly) AMCoverView *cover;
@property (nonatomic, strong, readonly) UILabel *titleLabel, *subtitleLabel;
@property (nonatomic) BOOL roundCover;
@property (nonatomic) CGFloat coverSize;
@property (nonatomic, strong, nullable) UIImageView *trailingIcon;
@end

/// Up-to-4 cover mosaic for playlists.
@interface AMMosaicView : UIView
- (void)setCovers:(NSArray<NSURL *> *)covers;
@end

/// Blurred cover backdrop + a centered vertical stack (sized by its content, never cropped).
@interface AMHeroView : UIView
@property (nonatomic, copy, nullable) NSURL *backdrop;
@property (nonatomic, copy) NSArray<UIView *> *stack;
- (CGFloat)heightForWidth:(CGFloat)width;
@end

/// Height of the mini player shown above the tab bar (0 when nothing is loaded).
extern CGFloat AMBottomAccessoryHeight;
CGFloat AMTextHeight(NSString *_Nullable text, UIFont *font, CGFloat width);
UILabel *AMMakeLabel(UIFont *font, UIColor *color, NSInteger lines);
/// A filled (accent) or outlined pill button with an optional template icon.
UIButton *AMPillButton(NSString *title, NSString *_Nullable icon, BOOL filled, AMTheme *theme);

/// The track overflow menu: play next, add to queue, add to playlist, remove, edit, download.
void AMShowTrackMenu(UIViewController *vc, AMTrack *track, UIView *_Nullable source, BOOL showDownloadActions,
                     BOOL showQueueActions, void (^_Nullable removeFromPlaylist)(void));
/// Tapping a multi-artist field: opens the single artist or lets the user pick one.
void AMOpenArtistField(UIViewController *vc, NSString *artistField, UIView *_Nullable source);
/// "A and B" in the UI language.
NSString *AMJoinedArtists(NSString *artistField);

/// A grouped-table cell holding one text field.
@interface AMTextFieldCell : UITableViewCell
@property (nonatomic, strong, readonly) UITextField *field;
@end

/// A cell with a title/subtitle and a UISwitch.
@interface AMSwitchCell : UITableViewCell
@property (nonatomic, strong, readonly) UISwitch *toggle;
@property (nonatomic, strong, readonly) UILabel *titleLabel, *hintLabel;
@property (nonatomic, copy, nullable) void (^onChange)(BOOL on);
+ (CGFloat)heightForTitle:(NSString *)title hint:(nullable NSString *)hint width:(CGFloat)width;
@end

/// Equalizer-like animated bars shown over the playing track's cover.
@interface AMPlayingBars : UIView
@property (nonatomic, strong) UIColor *barColor;
- (void)setAnimating:(BOOL)animating;
@end

NS_ASSUME_NONNULL_END
