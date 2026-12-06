#import <UIKit/UIKit.h>
#import "AMModels.h"
#import "AMTheme.h"
#import "AMPreferences.h"
#import "AMText.h"

NS_ASSUME_NONNULL_BEGIN

@class AMPlayer, AMClient;

/// Posted (coalesced, main queue) whenever any published state changes.
extern NSString *const AMModelDidChangeNotification;
/// Posted when the resolved theme changes (theme settings, or the album art in Dynamic mode).
extern NSString *const AMThemeDidChangeNotification;
/// Posted when the screen (setup/login/main) or the language changes: the root rebuilds the UI.
extern NSString *const AMScreenDidChangeNotification;
/// userInfo[@"message"]
extern NSString *const AMToastNotification;
extern NSString *const AMErrorNotification;
extern NSString *const AMOfflinePromptNotification;

typedef NS_ENUM(NSInteger, AMTab) { AMTabHome = 0, AMTabLibrary, AMTabPlaylists, AMTabOffline, AMTabSettings };

typedef NS_ENUM(NSInteger, AMRouteKind) {
    AMRouteArtist, AMRouteAlbum, AMRoutePlaylist, AMRouteHistory, AMRouteEqualizer, AMRouteBulkDownload
};

/// Implemented by the main tab controller.
@protocol AMRouter <NSObject>
- (void)pushRoute:(AMRouteKind)kind argument:(nullable id)argument;
- (void)selectTab:(AMTab)tab;
- (void)dismissFullPlayer;
- (void)presentAddToPlaylist:(AMTrack *)track;
- (void)presentEditTrack:(AMTrack *)track;
@end

/// Port of AppViewModel.kt / the iOS 15+ AppModel.
@interface AMAppModel : NSObject

+ (instancetype)shared;

@property (nonatomic, strong, readonly) AMPreferences *prefs;
@property (nonatomic, strong, readonly) AMPlayer *player;
@property (nonatomic, strong, readonly, nullable) AMClient *client;
@property (nonatomic, weak, nullable) id<AMRouter> router;

@property (nonatomic, readonly) AMScreen screen;
@property (nonatomic, readonly) BOOL offlineOnlyMode;
@property (nonatomic, readonly) BOOL isOnline;
@property (nonatomic, readonly) BOOL isCheckingConnection;
@property (nonatomic, copy, readonly) NSString *serverUrl;
@property (nonatomic, copy, readonly) NSString *siteName;
@property (nonatomic, readonly) BOOL isLoading;
@property (nonatomic, copy, readonly, nullable) NSString *loginError;

@property (nonatomic, copy, readonly) NSArray<AMTrack *> *tracks;
@property (nonatomic, copy, readonly) NSArray<AMTrack *> *offlineTracks;
@property (nonatomic, copy, readonly) NSArray<AMPlaylist *> *playlists;
@property (nonatomic, copy, readonly) NSArray<NSString *> *allGenres;
@property (nonatomic, copy, readonly) NSArray<AMTrack *> *homeRecommended, *homePopular, *homeHiddenGems, *listenHistory;

@property (nonatomic, copy) NSSet<NSString *> *selectedGenres;
@property (nonatomic, copy, readonly) NSSet<NSString *> *ignoredGenres;
@property (nonatomic) AMSortOrder sortOrder;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic) AMSearchScope searchScope;

@property (nonatomic, copy, readonly) NSString *language;
@property (nonatomic, readonly) uint32_t backgroundColor;
@property (nonatomic, readonly) BOOL useHarmony, dynamicThemeEnabled, dynamicThemeFullPlayerOnly, dynamicFallbackHarmony;
@property (nonatomic, readonly) uint32_t dynamicFallbackColor;
@property (nonatomic, readonly) BOOL isAdmin, adminModeEnabled, artistLinksEnabled, artistLinksInListsEnabled;
@property (nonatomic, readonly) float defaultPlaybackSpeed;

@property (nonatomic, copy, readonly) NSSet<NSNumber *> *downloadedIds, *downloadingIds;
@property (nonatomic, copy, readonly) NSDictionary<NSNumber *, NSNumber *> *downloadProgress;
@property (nonatomic, readonly) BOOL isBulkDownloading, isBulkDownloadPaused;

@property (nonatomic, copy, readonly, nullable) NSString *lyrics;
@property (nonatomic, copy, readonly) NSArray<AMLyricLine *> *parsedLyrics;
@property (nonatomic, readonly) BOOL isLoadingLyrics;
@property (nonatomic) BOOL showLyrics;
@property (nonatomic, copy, readonly) NSDictionary<NSNumber *, NSArray<AMTrack *> *> *playlistTracks;

// Theme
- (AMTheme *)theme;
- (AMTheme *)playerTheme;

// Derived lists
- (BOOL)isSearching;
- (NSArray<AMTrack *> *)filteredTracks;
- (NSArray<AMTrack *> *)filteredOfflineTracks;
- (NSArray<AMSummary *> *)filteredAlbums;
- (NSArray<AMSummary *> *)filteredOfflineAlbums;
- (NSArray<AMSummary *> *)filteredArtists;
- (NSArray<AMSummary *> *)filteredOfflineArtists;
- (NSArray<AMPlaylist *> *)filteredPlaylists;
- (NSArray<NSString *> *)genres;
- (NSArray<NSString *> *)ignorableGenres;
- (NSArray<AMTrack *> *)artistTracks:(NSString *)name;
- (NSArray<AMTrack *> *)albumTracks:(NSString *)name;
- (BOOL)hasOfflineLibrary;
- (nullable NSURL *)coverURL:(AMTrack *)track;
- (NSArray<NSURL *> *)playlistCovers:(AMPlaylist *)playlist limit:(NSInteger)limit;
- (NSString *)currentLangCode;
- (BOOL)listArtistLinksEnabled;
- (nullable AMPlaylist *)playlistWithId:(NSInteger)playlistId;
- (BOOL)canEditPlaylist:(AMPlaylist *)playlist;

// Navigation
- (void)openArtist:(NSString *)name;
- (void)openAlbum:(NSString *)name;
- (void)openPlaylist:(AMPlaylist *)playlist;
- (void)openHistory;
- (void)push:(AMRouteKind)kind;

// Connection / session
- (void)setAppInForeground:(BOOL)foreground;
- (void)recheckConnection;
- (void)confirmOfflineMode;
- (void)dismissOfflineConfirmation;
- (void)saveServer:(NSString *)url;
- (void)login:(NSString *)username password:(NSString *)password;
- (void)registerUser:(NSString *)username password:(NSString *)password;
- (void)openOfflineLibrary;
- (void)logout;
- (void)changeServer;
- (void)exitOfflineMode;
- (void)loadLibrary;
- (void)refresh:(nullable void (^)(void))done;
- (void)refreshCache;
- (void)clearLoginError;

// Settings
- (void)setLanguageCode:(NSString *)lang;
- (void)setThemeBackground:(uint32_t)bg harmony:(BOOL)harmony dynamic:(BOOL)dynamic;
- (void)setDynamicFullPlayerOnly:(BOOL)v;
- (void)setDynamicFallback:(uint32_t)color harmony:(BOOL)harmony;
- (void)setAdminMode:(BOOL)v;
- (void)setArtistLinks:(BOOL)v;
- (void)setArtistLinksInLists:(BOOL)v;
- (void)setDefaultSpeed:(float)v;
- (void)setGenre:(NSString *)genre ignored:(BOOL)ignored;
- (void)clearIgnoredGenres;
- (void)toggleGenre:(NSString *)genre;

// Lyrics
- (void)toggleLyrics;

// Playback
- (void)playTrack:(AMTrack *)track browsingList:(nullable NSArray<AMTrack *> *)list;
- (void)playGeneratedTrack:(AMTrack *)track inList:(NSArray<AMTrack *> *)list;
- (void)playAllGenerated:(NSArray<AMTrack *> *)list shuffled:(BOOL)shuffled;
- (void)playBoundedTrack:(AMTrack *)track inList:(NSArray<AMTrack *> *)list;
- (void)playAllBounded:(NSArray<AMTrack *> *)list shuffled:(BOOL)shuffled;
- (void)addToQueue:(AMTrack *)track;
- (void)playNext:(AMTrack *)track;

// Downloads
- (void)downloadTrack:(AMTrack *)track;
- (void)downloadAllTracks;
- (void)refreshAllDownloads;
- (void)toggleBulkDownloadPause;
- (void)cancelBulkDownload;
- (void)removeDownload:(AMTrack *)track;

// Admin
- (void)uploadTitle:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
              music:(NSData *)music musicName:(NSString *)musicName cover:(nullable NSData *)cover coverName:(nullable NSString *)coverName;
- (void)editTrack:(NSInteger)trackId title:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
            cover:(nullable NSData *)cover coverName:(nullable NSString *)coverName;
- (void)deleteTrack:(NSInteger)trackId;

// Playlists
- (void)loadPlaylistTracks:(AMPlaylist *)playlist;
- (void)createPlaylist:(NSString *)name isPublic:(BOOL)isPublic;
- (void)renamePlaylist:(AMPlaylist *)playlist name:(NSString *)name;
- (void)setPlaylist:(AMPlaylist *)playlist public:(BOOL)isPublic;
- (void)reorderPlaylist:(AMPlaylist *)playlist tracks:(NSArray<AMTrack *> *)tracks;
- (void)addToPlaylist:(AMPlaylist *)playlist track:(AMTrack *)track;
- (void)addTracks:(NSArray<AMTrack *> *)tracks toPlaylist:(AMPlaylist *)playlist;
- (void)removeFromPlaylist:(AMPlaylist *)playlist track:(AMTrack *)track;
- (void)deletePlaylist:(AMPlaylist *)playlist;

- (void)showToast:(NSString *)message;
- (void)showError:(NSString *)message;
@end

NS_ASSUME_NONNULL_END
