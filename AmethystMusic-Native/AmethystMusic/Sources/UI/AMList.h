#import "AMNative.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AMItemKind) {
    AMItemTrack,     // AMTrackCell
    AMItemLink,      // subtitle cell with thumbnail and chevron
    AMItemMessage,   // grey centered text, not selectable
    AMItemButton,    // tinted (or red) text button
    AMItemValue,     // title + value on the right (+ chevron when it has a tap)
    AMItemSwitch,    // title (+ subtitle) + UISwitch
    AMItemCheck,     // title with a checkmark when `on`
};

@interface AMItem : NSObject
@property (nonatomic) AMItemKind kind;
@property (nonatomic, copy, nullable) NSString *title, *subtitle;
@property (nonatomic, strong, nullable) AMTrack *track;
@property (nonatomic, copy, nullable) NSURL *cover;
@property (nonatomic) BOOL round, destructive, on, enabled;
@property (nonatomic, copy, nullable) void (^tap)(void);
@property (nonatomic, copy, nullable) void (^toggle)(BOOL on);
/// Track rows: adds "Remove from playlist" to the menu and enables swipe-to-delete.
@property (nonatomic, copy, nullable) void (^remove)(void);
+ (instancetype)track:(AMTrack *)track tap:(void (^)(void))tap;
+ (instancetype)link:(NSString *)title subtitle:(nullable NSString *)subtitle cover:(nullable NSURL *)cover round:(BOOL)round tap:(void (^)(void))tap;
+ (instancetype)message:(NSString *)text;
+ (instancetype)button:(NSString *)title destructive:(BOOL)destructive tap:(void (^)(void))tap;
+ (instancetype)value:(NSString *)title value:(nullable NSString *)value tap:(nullable void (^)(void))tap;
+ (instancetype)switchItem:(NSString *)title hint:(nullable NSString *)hint on:(BOOL)on toggle:(void (^)(BOOL on))toggle;
+ (instancetype)check:(NSString *)title on:(BOOL)on tap:(void (^)(void))tap;
@end

@interface AMListSection : NSObject
@property (nonatomic, copy, nullable) NSString *title, *footer;
@property (nonatomic, strong) NSMutableArray<AMItem *> *items;
/// Rows of this section can be reordered in editing mode; called with the new order.
@property (nonatomic, copy, nullable) void (^moved)(NSArray<AMItem *> *items);
+ (instancetype)title:(nullable NSString *)title;
@end

/// A table described by sections of items, rebuilt by -sections on every model / player change.
@interface AMListController : AMTableController <UISearchBarDelegate>
@property (nonatomic, copy, readonly) NSArray<AMListSection *> *listSections;
/// Override: the sections to show.
- (NSArray<AMListSection *> *)sections;
/// Puts the shared library search bar (model.searchQuery / searchScope) at the top.
@property (nonatomic) BOOL showsSearch;
@property (nonatomic) BOOL includePlaylistScope;
/// Adds pull to refresh; override -refreshPulled: (default: model refresh).
@property (nonatomic) BOOL refreshable;
- (void)refreshPulled:(void (^)(void))done;

/// Search results / library listing: artists, albums, playlists, then songs.
- (NSArray<AMListSection *> *)resultsWithTracks:(NSArray<AMTrack *> *)tracks artists:(NSArray<AMSummary *> *)artists
                                         albums:(NSArray<AMSummary *> *)albums playlists:(NSArray<AMPlaylist *> *)playlists
                                   browsingList:(nullable NSArray<AMTrack *> *)browsingList;
- (AMItem *)artistItem:(AMSummary *)artist;
- (AMItem *)albumItem:(AMSummary *)album;
- (AMItem *)playlistItem:(AMPlaylist *)playlist;
@end

NS_ASSUME_NONNULL_END
