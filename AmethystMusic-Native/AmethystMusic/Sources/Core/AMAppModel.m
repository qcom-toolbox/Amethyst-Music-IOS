#import "AMAppModel.h"
// The model is an app-lifetime singleton: blocks capturing it cannot leak it.
#pragma clang diagnostic ignored "-Warc-retain-cycles"
#import "AMClient.h"
#import "AMOffline.h"
#import "AMPlayer.h"
#import "AMQueueGenerator.h"
#import "AMImageLoader.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <netinet/in.h>

NSString *const AMModelDidChangeNotification = @"AMModelDidChange";
NSString *const AMThemeDidChangeNotification = @"AMThemeDidChange";
NSString *const AMScreenDidChangeNotification = @"AMScreenDidChange";
NSString *const AMToastNotification = @"AMToast";
NSString *const AMErrorNotification = @"AMError";
NSString *const AMOfflinePromptNotification = @"AMOfflinePrompt";

@interface AMAppModel ()
@property (nonatomic, readwrite) AMScreen screen;
@property (nonatomic, readwrite) BOOL offlineOnlyMode, isOnline, isCheckingConnection, isLoading;
@property (nonatomic, copy, readwrite) NSString *serverUrl, *siteName;
@property (nonatomic, copy, readwrite) NSString *loginError;
@property (nonatomic, copy, readwrite) NSArray *tracks, *offlineTracks, *playlists, *allGenres;
@property (nonatomic, copy, readwrite) NSArray *homeRecommended, *homePopular, *homeHiddenGems, *listenHistory;
@property (nonatomic, copy, readwrite) NSSet *ignoredGenres;
@property (nonatomic, copy, readwrite) NSString *language;
@property (nonatomic, readwrite) uint32_t backgroundColor, dynamicFallbackColor;
@property (nonatomic, readwrite) BOOL useHarmony, dynamicThemeEnabled, dynamicThemeFullPlayerOnly, dynamicFallbackHarmony;
@property (nonatomic, readwrite) BOOL isAdmin, adminModeEnabled, artistLinksEnabled, artistLinksInListsEnabled;
@property (nonatomic, readwrite) float defaultPlaybackSpeed;
@property (nonatomic, copy, readwrite) NSSet *downloadedIds, *downloadingIds;
@property (nonatomic, copy, readwrite) NSDictionary *downloadProgress;
@property (nonatomic, readwrite) BOOL isBulkDownloading, isBulkDownloadPaused;
@property (nonatomic, copy, readwrite) NSString *lyrics;
@property (nonatomic, copy, readwrite) NSArray *parsedLyrics;
@property (nonatomic, readwrite) BOOL isLoadingLyrics;
@property (nonatomic, copy, readwrite) NSDictionary *playlistTracks;
@end

static void AMReachabilityCallback(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info);

@implementation AMAppModel {
    AMOfflineLibrary *_offline;
    AMDownloader *_downloader;
    AMLyricsService *_lyricsService;
    SCNetworkReachabilityRef _reachability;
    BOOL _foreground, _declinedOffline, _changePending, _cancellingBulk;
    NSDictionary *_recentGenres;
    AMUserAffinity *_affinity;
    NSInteger _recommendedToken, _historyToken, _bulkToken, _loadsInFlight;
    NSInteger _lastTrackId;
    BOOL _hasDynamicColor;
    AMRGB _dynamicBg, _dynamicAccent;
    AMTheme *_cachedTheme, *_cachedPlayerTheme;
    NSMutableArray *_refreshWaiters;
}

+ (instancetype)shared {
    static AMAppModel *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ m = [AMAppModel new]; [m start]; });
    return m;
}

- (instancetype)init {
    if ((self = [super init])) {
        _prefs = [AMPreferences new];
        _offline = [AMOfflineLibrary new];
        _downloader = [AMDownloader new];
        _lyricsService = [AMLyricsService new];
        _screen = _prefs.hasServer ? AMScreenLogin : AMScreenSetup;
        _serverUrl = _prefs.serverUrl ?: @"";
        _siteName = @"Amethyst Music";
        _isOnline = YES;
        _foreground = YES;
        _tracks = @[]; _offlineTracks = @[]; _playlists = @[]; _allGenres = @[];
        _homeRecommended = @[]; _homePopular = @[]; _homeHiddenGems = @[]; _listenHistory = @[];
        _selectedGenres = [NSSet set];
        _ignoredGenres = _prefs.ignoredGenres;
        _searchQuery = @"";
        _language = _prefs.language;
        _backgroundColor = _prefs.backgroundColor;
        _useHarmony = _prefs.useHarmony;
#if AM_NATIVE_UI
        _dynamicThemeEnabled = NO;
        _dynamicThemeFullPlayerOnly = NO;
#else
        _dynamicThemeEnabled = _prefs.dynamicThemeEnabled;
        _dynamicThemeFullPlayerOnly = _prefs.dynamicThemeFullPlayerOnly;
#endif
        _dynamicFallbackColor = _prefs.dynamicFallbackColor;
        _dynamicFallbackHarmony = _prefs.dynamicFallbackHarmony;
        _isAdmin = _prefs.isAdmin;
        _adminModeEnabled = _prefs.adminModeEnabled;
        _artistLinksEnabled = _prefs.artistLinksEnabled;
        _artistLinksInListsEnabled = _prefs.artistLinksInListsEnabled;
        _defaultPlaybackSpeed = _prefs.defaultPlaybackSpeed;
        _recentGenres = _prefs.recentGenrePlays;
        _affinity = [AMUserAffinity empty];
        _downloadedIds = [NSSet set]; _downloadingIds = [NSSet set]; _downloadProgress = @{};
        _parsedLyrics = @[];
        _playlistTracks = @{};
        _lastTrackId = -1;
        _refreshWaiters = [NSMutableArray array];
        [AMLocalization applyLanguage:_language];
    }
    return self;
}

- (void)start {
    _player = [AMPlayer new];
    [_player setPlaybackSpeed:_prefs.defaultPlaybackSpeed];
    __weak AMAppModel *weakSelf = self;
    _player.streamURLProvider = ^NSURL *(AMTrack *t) { return [weakSelf playbackURL:t]; };
    _player.coverURLProvider = ^NSURL *(AMTrack *t) { return [weakSelf coverURL:t]; };
    _player.onPlaybackError = ^(AMTrack *t) { [weakSelf showToast:AMTr(@"error_load_failed")]; };
    _player.onIncrementPlay = ^(AMTrack *t) {
        AMAppModel *s = weakSelf;
        if (s && !s.offlineOnlyMode) [s.client incrementPlay:t.trackId];
    };
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerChanged)
                                                 name:AMPlayerDidChangeNotification object:_player];
    if (_prefs.serverUrl) {
        [self initClient:_prefs.serverUrl];
        [self tryRestoreSession];
    }
    [self refreshOfflineState];
    [self observeNetwork];
}

#pragma mark - Change plumbing

- (void)changed {
    if (_changePending) return;
    _changePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_changePending = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:AMModelDidChangeNotification object:self];
    });
}

- (void)themeChanged {
    _cachedTheme = nil;
    _cachedPlayerTheme = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMThemeDidChangeNotification object:self];
    [self changed];
}

- (void)setScreen:(AMScreen)screen {
    BOOL different = _screen != screen;
    _screen = screen;
    if (different) [[NSNotificationCenter defaultCenter] postNotificationName:AMScreenDidChangeNotification object:self];
    [self changed];
}

- (void)setIsLoading:(BOOL)isLoading {
    _isLoading = isLoading;
    if (!isLoading) {
        NSArray *waiters = [_refreshWaiters copy];
        [_refreshWaiters removeAllObjects];
        for (void (^b)(void) in waiters) b();
    }
    [self changed];
}

- (void)showToast:(NSString *)message {
    if (!message.length) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMToastNotification object:self userInfo:@{@"message": message}];
}

- (void)showError:(NSString *)message {
    if (!message.length) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMErrorNotification object:self userInfo:@{@"message": message}];
}

- (void)setSearchQuery:(NSString *)searchQuery {
    _searchQuery = [searchQuery copy] ?: @"";
    if (!AMTrim(_searchQuery).length) _searchScope = AMSearchScopeAll;
    [self changed];
}

- (void)setSearchScope:(AMSearchScope)searchScope { _searchScope = searchScope; [self changed]; }
- (void)setSortOrder:(AMSortOrder)sortOrder { _sortOrder = sortOrder; [self changed]; }
- (void)setSelectedGenres:(NSSet *)selectedGenres { _selectedGenres = [selectedGenres copy]; [self changed]; }

#pragma mark - Theme

- (AMTheme *)theme {
    if (_cachedTheme) return _cachedTheme;
    AMTheme *t;
    if (_dynamicThemeEnabled && !_dynamicThemeFullPlayerOnly && _hasDynamicColor) {
        t = [[AMTheme themeWithBackground:_dynamicBg harmony:YES] themeWithAccent:_dynamicAccent];
    } else if (_dynamicThemeEnabled) {
        t = [AMTheme themeWithBackground:AMRGBFromARGB(_dynamicFallbackColor) harmony:_dynamicFallbackHarmony];
    } else {
        t = [AMTheme themeWithBackground:AMRGBFromARGB(_backgroundColor) harmony:_useHarmony];
    }
    _cachedTheme = t;
    return t;
}

/// The full player is tinted by the album art when Dynamic or "full player only" is on.
- (AMTheme *)playerTheme {
    if (_cachedPlayerTheme) return _cachedPlayerTheme;
    if ((_dynamicThemeEnabled || _dynamicThemeFullPlayerOnly) && _hasDynamicColor) {
        _cachedPlayerTheme = [[AMTheme themeWithBackground:_dynamicBg harmony:YES] themeWithAccent:_dynamicAccent];
    } else {
        _cachedPlayerTheme = [self theme];
    }
    return _cachedPlayerTheme;
}

#pragma mark - Network (SCNetworkReachability: every iOS version)

- (void)observeNetwork {
    struct sockaddr_in zero;
    memset(&zero, 0, sizeof(zero));
    zero.sin_len = sizeof(zero);
    zero.sin_family = AF_INET;
    _reachability = SCNetworkReachabilityCreateWithAddress(kCFAllocatorDefault, (const struct sockaddr *)&zero);
    if (!_reachability) return;
    SCNetworkReachabilityContext ctx = {0, (__bridge void *)self, NULL, NULL, NULL};
    SCNetworkReachabilitySetCallback(_reachability, AMReachabilityCallback, &ctx);
    SCNetworkReachabilityScheduleWithRunLoop(_reachability, CFRunLoopGetMain(), kCFRunLoopCommonModes);
    SCNetworkReachabilityFlags flags;
    if (SCNetworkReachabilityGetFlags(_reachability, &flags)) _isOnline = [AMAppModel online:flags];
}

+ (BOOL)online:(SCNetworkReachabilityFlags)flags {
    return (flags & kSCNetworkReachabilityFlagsReachable) && !(flags & kSCNetworkReachabilityFlagsConnectionRequired);
}

- (void)networkChanged:(BOOL)online {
    self.isOnline = online;
    [self changed];
    if (online) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.isOnline || self.screen != AMScreenMain || self.offlineOnlyMode || self->_declinedOffline) return;
        if (self->_foreground || self.player.isPlaying) [self promptOffline];
    });
}

- (void)promptOffline {
    [[NSNotificationCenter defaultCenter] postNotificationName:AMOfflinePromptNotification object:self];
}

- (void)recheckConnection {
    if (_isCheckingConnection) return;
    self.isCheckingConnection = YES;
    [self changed];
    SCNetworkReachabilityFlags flags = 0;
    BOOL online = _reachability ? (SCNetworkReachabilityGetFlags(_reachability, &flags) && [AMAppModel online:flags]) : YES;
    void (^finish)(BOOL) = ^(BOOL ok) {
        self.isOnline = ok;
        [self showToast:ok ? AMTr(@"connection_restored") : AMTr(@"still_offline")];
        self.isCheckingConnection = NO;
        [self changed];
    };
    if (!online) { finish(NO); return; }
    // Plain-HTTP captive-portal probe: works on old iOS whose TLS stack can't reach modern hosts.
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"http://captive.apple.com/hotspot-detect.html"]
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:6];
    req.HTTPMethod = @"HEAD";
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{ finish(e == nil); });
    }] resume];
}

- (void)setAppInForeground:(BOOL)foreground {
    _foreground = foreground;
    if (foreground && !_isOnline && _screen == AMScreenMain && !_offlineOnlyMode && !_declinedOffline) [self promptOffline];
}

- (void)confirmOfflineMode {
    self.offlineOnlyMode = YES;
    [self refreshOfflineState];
    [[NSNotificationCenter defaultCenter] postNotificationName:AMScreenDidChangeNotification object:self];
    [self.router selectTab:AMTabOffline];
    [self changed];
}

- (void)dismissOfflineConfirmation { _declinedOffline = YES; }

#pragma mark - Track changes (lyrics + dynamic colour)

- (void)playerChanged {
    AMTrack *track = _player.currentTrack;
    NSInteger tid = track ? track.trackId : -1;
    if (tid != _lastTrackId) {
        _lastTrackId = tid;
        _lyrics = nil;
        _parsedLyrics = @[];
        if (_showLyrics && track) [self fetchLyrics:track];
        NSURL *url = track ? [self coverURL:track] : nil;
#if AM_NATIVE_UI
        url = nil; // stock UIKit look: no album-colour theming, so skip the extraction work
#endif
        if (!url) {
            if (_hasDynamicColor) { _hasDynamicColor = NO; [self themeChanged]; }
        } else {
            [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
                if (!image || self.player.currentTrack.trackId != track.trackId) return;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    AMRGB bg, accent;
                    BOOL ok = AMExtractAlbumColors(image, &bg, &accent);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (!ok || self.player.currentTrack.trackId != track.trackId) return;
                        self->_dynamicBg = bg;
                        self->_dynamicAccent = accent;
                        self->_hasDynamicColor = YES;
                        [self themeChanged];
                    });
                });
            }];
        }
    }
    [self changed];
}

#pragma mark - Helpers

- (NSString *)currentLangCode { return [AMLocalization effectiveCode]; }

- (NSArray *)withoutIgnored:(NSArray<AMTrack *> *)list {
    if (!_ignoredGenres.count) return list;
    NSMutableArray *out = [NSMutableArray array];
    for (AMTrack *t in list) if (![_ignoredGenres containsObject:t.genre]) [out addObject:t];
    return out;
}

- (BOOL)isSearching { return AMTrim(_searchQuery).length > 0; }

- (NSArray *)matching:(NSArray<AMTrack *> *)list query:(NSString *)q scope:(AMSearchScope)scope {
    if (!q.length) return list;
    NSMutableArray *out = [NSMutableArray array];
    switch (scope) {
        case AMSearchScopeAll:
            for (AMTrack *t in list) if (AMSearchMatches(t.title, q) || AMSearchMatches(t.artist, q) || AMSearchMatches(t.genre, q)) [out addObject:t];
            return out;
        case AMSearchScopeSongs:
            for (AMTrack *t in list) if (AMSearchMatches(t.title, q)) [out addObject:t];
            return out;
        default: return @[];
    }
}

- (NSArray *)sorted:(NSArray<AMTrack *> *)list {
    AMSortOrder order = _sortOrder;
    return [list sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(AMTrack *a, AMTrack *b) {
        switch (order) {
            case AMSortPopularity: return a.playCount > b.playCount ? NSOrderedAscending : (a.playCount < b.playCount ? NSOrderedDescending : NSOrderedSame);
            case AMSortTitleAsc: return [a.title.lowercaseString compare:b.title.lowercaseString];
            case AMSortArtistAsc: return [a.artist.lowercaseString compare:b.artist.lowercaseString];
            case AMSortDateUploadDesc: return a.trackId > b.trackId ? NSOrderedAscending : (a.trackId < b.trackId ? NSOrderedDescending : NSOrderedSame);
            case AMSortDateUploadAsc: return a.trackId < b.trackId ? NSOrderedAscending : (a.trackId > b.trackId ? NSOrderedDescending : NSOrderedSame);
        }
        return NSOrderedSame;
    }];
}

- (AMSearchScope)offlineScope { return _searchScope == AMSearchScopePlaylists ? AMSearchScopeAll : _searchScope; }

- (NSArray *)filtered:(NSArray *)source scope:(AMSearchScope)scope {
    NSArray *list = [self matching:[self withoutIgnored:source] query:AMSearchPrepare(_searchQuery) scope:scope];
    if (_selectedGenres.count) {
        NSMutableArray *g = [NSMutableArray array];
        for (AMTrack *t in list) if ([_selectedGenres containsObject:t.genre]) [g addObject:t];
        list = g;
    }
    return [self sorted:list];
}

- (NSArray *)filteredTracks { return [self filtered:_tracks scope:_searchScope]; }
- (NSArray *)filteredOfflineTracks { return [self filtered:_offlineTracks scope:[self offlineScope]]; }

static NSComparisonResult AMByName(AMSummary *a, AMSummary *b) { return [a.name.lowercaseString compare:b.name.lowercaseString]; }

- (NSArray *)albumsIn:(NSArray<AMTrack *> *)list scope:(AMSearchScope)scope {
    NSString *q = AMSearchPrepare(_searchQuery);
    if (!q.length || (scope != AMSearchScopeAll && scope != AMSearchScopeAlbums)) return @[];
    NSMutableDictionary<NSString *, NSMutableArray *> *groups = [NSMutableDictionary dictionary];
    for (AMTrack *t in list) {
        if (!AMNonBlank(t.album)) continue;
        if (!groups[t.album]) groups[t.album] = [NSMutableArray array];
        [groups[t.album] addObject:t];
    }
    NSMutableArray *out = [NSMutableArray array];
    [groups enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSArray<AMTrack *> *ts, BOOL *stop) {
        if (!AMSearchMatches(name, q)) return;
        AMSummary *s = [AMSummary new];
        s.name = name; s.trackCount = ts.count; s.coverTrack = [self newest:ts];
        [out addObject:s];
    }];
    [out sortUsingComparator:^NSComparisonResult(id a, id b) { return AMByName(a, b); }];
    return out;
}

- (AMTrack *)newest:(NSArray<AMTrack *> *)ts {
    AMTrack *best = ts.firstObject;
    for (AMTrack *t in ts) if (t.trackId > best.trackId) best = t;
    return best;
}

- (NSArray *)artistsIn:(NSArray<AMTrack *> *)list scope:(AMSearchScope)scope {
    NSString *q = AMSearchPrepare(_searchQuery);
    if (!q.length || (scope != AMSearchScopeAll && scope != AMSearchScopeArtists)) return @[];
    NSString *lang = [self currentLangCode];
    NSMutableDictionary<NSString *, NSMutableArray *> *byKey = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableDictionary *> *nameCounts = [NSMutableDictionary dictionary];
    for (AMTrack *t in list) {
        for (NSString *name in AMSplitArtistNames(AMFixEntities(t.artist, lang))) {
            NSString *key = name.lowercaseString;
            if (!byKey[key]) { byKey[key] = [NSMutableArray array]; nameCounts[key] = [NSMutableDictionary dictionary]; [order addObject:key]; }
            [byKey[key] addObject:t];
            nameCounts[key][name] = @([nameCounts[key][name] integerValue] + 1);
        }
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *key in order) {
        if (!AMSearchMatches(key, q)) continue;
        __block NSString *display = key; __block NSInteger best = -1;
        [nameCounts[key] enumerateKeysAndObjectsUsingBlock:^(NSString *n, NSNumber *c, BOOL *stop) {
            if (c.integerValue > best) { best = c.integerValue; display = n; }
        }];
        AMSummary *s = [AMSummary new];
        s.name = display; s.trackCount = byKey[key].count; s.coverTrack = [self newest:byKey[key]];
        [out addObject:s];
    }
    [out sortUsingComparator:^NSComparisonResult(id a, id b) { return AMByName(a, b); }];
    return out;
}

- (NSArray *)filteredAlbums { return [self albumsIn:[self withoutIgnored:_tracks] scope:_searchScope]; }
- (NSArray *)filteredOfflineAlbums { return [self albumsIn:[self withoutIgnored:_offlineTracks] scope:[self offlineScope]]; }
- (NSArray *)filteredArtists { return [self artistsIn:[self withoutIgnored:_tracks] scope:_searchScope]; }
- (NSArray *)filteredOfflineArtists { return [self artistsIn:[self withoutIgnored:_offlineTracks] scope:[self offlineScope]]; }

- (NSArray *)filteredPlaylists {
    NSString *q = AMSearchPrepare(_searchQuery);
    if (!q.length || (_searchScope != AMSearchScopeAll && _searchScope != AMSearchScopePlaylists)) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (AMPlaylist *p in _playlists) if (AMSearchMatches(p.name, q) || AMSearchMatches(p.creatorName, q)) [out addObject:p];
    return out;
}

- (NSArray *)genres {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *g in _allGenres) if (![_ignoredGenres containsObject:g]) [out addObject:g];
    return out;
}

- (NSArray *)ignorableGenres {
    NSMutableOrderedSet *set = [NSMutableOrderedSet orderedSet];
    for (NSString *g in _allGenres) if (AMTrim(g).length) [set addObject:g];
    for (AMTrack *t in _tracks) if (AMTrim(t.genre).length) [set addObject:t.genre];
    for (AMTrack *t in _offlineTracks) if (AMTrim(t.genre).length) [set addObject:t.genre];
    return [set.array sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [a.lowercaseString compare:b.lowercaseString]; }];
}

- (NSArray *)artistTracks:(NSString *)name {
    NSString *lang = [self currentLangCode];
    NSMutableArray *out = [NSMutableArray array];
    for (AMTrack *t in (_offlineOnlyMode ? _offlineTracks : _tracks)) if (AMTrackBelongsToArtist(t.artist, name, lang)) [out addObject:t];
    return out;
}

- (NSArray *)albumTracks:(NSString *)name {
    NSMutableArray *out = [NSMutableArray array];
    for (AMTrack *t in (_offlineOnlyMode ? _offlineTracks : _tracks)) if ([t.album isEqualToString:name]) [out addObject:t];
    return out;
}

- (BOOL)hasOfflineLibrary { return [_offline hasTracksForServer:_prefs.serverUrl]; }

- (NSURL *)playbackURL:(AMTrack *)track {
    NSString *server = _prefs.serverUrl;
    NSURL *local = server ? [_offline musicURLForServer:server trackId:track.trackId] : nil;
    return local ?: [_client musicURL:track.trackId];
}

- (NSURL *)coverURL:(AMTrack *)track {
    if (!track) return nil;
    NSString *server = _prefs.serverUrl;
    NSURL *local = server ? [_offline coverURLForServer:server trackId:track.trackId] : nil;
    return local ?: [_client coverURL:track.trackId];
}

- (NSArray<NSURL *> *)playlistCovers:(AMPlaylist *)playlist limit:(NSInteger)limit {
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (AMTrack *t in _tracks) if (!byId[@(t.trackId)]) byId[@(t.trackId)] = t;
    NSMutableOrderedSet *urls = [NSMutableOrderedSet orderedSet];
    NSInteger n = 0;
    for (NSNumber *i in playlist.songIds) {
        if (n++ >= limit) break;
        NSURL *u = [self coverURL:byId[i]];
        if (u) [urls addObject:u];
    }
    return urls.array;
}

- (BOOL)listArtistLinksEnabled { return _artistLinksEnabled && _artistLinksInListsEnabled; }

- (AMPlaylist *)playlistWithId:(NSInteger)playlistId {
    for (AMPlaylist *p in _playlists) if (p.playlistId == playlistId) return p;
    return nil;
}

- (BOOL)canEditPlaylist:(AMPlaylist *)p {
    return _isAdmin || (p.creatorName.length && [p.creatorName isEqualToString:_prefs.savedUsername ?: @""]);
}

#pragma mark - Navigation

- (void)push:(AMRouteKind)kind { [self.router pushRoute:kind argument:nil]; }

- (void)openArtist:(NSString *)name {
    if (!_artistLinksEnabled) return;
    [self.router dismissFullPlayer];
    [self.router pushRoute:AMRouteArtist argument:name];
}

- (void)openAlbum:(NSString *)name {
    [self.router dismissFullPlayer];
    [self.router pushRoute:AMRouteAlbum argument:name];
}

- (void)openPlaylist:(AMPlaylist *)playlist {
    [self.router pushRoute:AMRoutePlaylist argument:@(playlist.playlistId)];
    [self loadPlaylistTracks:playlist];
}

- (void)openHistory {
    [self.router pushRoute:AMRouteHistory argument:nil];
    [self fetchListenHistory];
}

#pragma mark - Session

- (void)initClient:(NSString *)url {
    _client = [[AMClient alloc] initWithBaseUrl:url];
    [_client setUsername:_prefs.savedUsername password:_prefs.savedPassword];
}

- (void)clearLoginError { _loginError = nil; [self changed]; }

- (NSString *)describe:(NSError *)e fallback:(NSString *)fallback {
    return AMNonBlank(e.localizedDescription) ?: fallback;
}

- (void)enterMainAsAdmin:(BOOL)admin user:(NSString *)user password:(NSString *)pass save:(BOOL)save {
    [_client setUsername:user password:pass];
    _prefs.isAdmin = admin;
    self.isAdmin = admin;
    self.adminModeEnabled = _prefs.adminModeEnabled;
    if (save) [_prefs saveUsername:user password:pass];
    self.offlineOnlyMode = NO;
    [self loadLibrary];
    [self refreshUserAffinity];
    self.screen = AMScreenMain;
}

- (void)tryRestoreSession { [self tryRestoreSessionAttempt:0]; }

- (void)tryRestoreSessionAttempt:(NSInteger)attempt {
    AMClient *client = _client;
    if (!client) return;
    NSString *u = AMNonBlank(_prefs.savedUsername), *p = AMNonBlank(_prefs.savedPassword);
    NSLog(@"[AMAppModel] restore session: username %@, password %@", u ? @"saved" : @"missing", p ? @"saved" : @"missing");
    if (u && p) {
        self.isLoading = YES;
        [client login:u password:p done:^(BOOL admin, NSError *error) {
            if (client != self.client || self.screen == AMScreenMain) { self.isLoading = NO; return; }
            if (error) {
                // A network failure right after launch (radio still waking up, server slow) is not a
                // rejected password: retry a few times, then leave the saved password on the login form.
                BOOL network = [error.domain isEqualToString:NSURLErrorDomain];
                NSLog(@"[AMAppModel] restore login failed (attempt %ld): %@", (long)attempt + 1, error);
                if (network && attempt < 2) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((attempt + 1) * 2 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{ [self tryRestoreSessionAttempt:attempt + 1]; });
                    return;
                }
                self.isLoading = NO;
                [client clearSession];
                if (network) { self.loginError = AMTrf(@"error_connection_failed", error.localizedDescription ?: @""); [self changed]; }
                return;
            }
            self.isLoading = NO;
            [self enterMainAsAdmin:admin user:u password:p save:NO];
        }];
    } else if ([client hasValidSession]) {
        [self enterMainAsAdmin:_prefs.isAdmin user:_prefs.savedUsername password:_prefs.savedPassword save:NO];
    }
}

- (void)saveServer:(NSString *)url {
    self.isLoading = YES;
    _loginError = nil;
    NSString *normalized = [AMPreferences normalizeServerUrl:url];
    _prefs.serverUrl = normalized;
    self.serverUrl = normalized;
    [self initClient:normalized];
    [_client validateServer:^(NSString *siteName, NSError *error) {
        self.isLoading = NO;
        if (error) {
            BOOL ours = [error.domain isEqualToString:@"AmethystMusic"];
            self.loginError = ours ? error.localizedDescription : AMTrf(@"error_connection_failed", error.localizedDescription ?: @"");
            [self changed];
            return;
        }
        self.siteName = siteName;
        [self refreshOfflineState];
        self.screen = AMScreenLogin;
    }];
}

- (void)login:(NSString *)username password:(NSString *)password {
    AMClient *client = _client;
    if (!client) { self.loginError = AMTr(@"error_no_server"); [self changed]; return; }
    self.isLoading = YES;
    _loginError = nil;
    NSString *user = [username stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [client login:user password:password done:^(BOOL admin, NSError *error) {
        self.isLoading = NO;
        if (error) {
            BOOL ours = [error.domain isEqualToString:@"AmethystMusic"];
            self.loginError = ours ? error.localizedDescription : AMTrf(@"error_connection_failed", error.localizedDescription ?: @"");
            [self changed];
            return;
        }
        [self enterMainAsAdmin:admin user:user password:password save:YES];
    }];
}

- (void)registerUser:(NSString *)username password:(NSString *)password {
    AMClient *client = _client;
    if (!client) return;
    self.isLoading = YES;
    _loginError = nil;
    NSString *user = [username stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [client registerUser:user password:password done:^(NSError *error) {
        if (error) {
            self.isLoading = NO;
            self.loginError = [self describe:error fallback:AMTr(@"create_account_error")];
            [self changed];
            return;
        }
        [client login:user password:password done:^(BOOL admin, NSError *e2) {
            self.isLoading = NO;
            if (e2) { self.loginError = [self describe:e2 fallback:AMTr(@"create_account_error")]; [self changed]; return; }
            [self enterMainAsAdmin:admin user:user password:password save:YES];
        }];
    }];
}

- (void)openOfflineLibrary {
    NSString *server = _prefs.serverUrl;
    if (!server) { self.loginError = AMTr(@"error_no_server"); [self changed]; return; }
    if (![_offline hasTracksForServer:server]) { self.loginError = AMTr(@"error_no_offline"); [self changed]; return; }
    self.offlineOnlyMode = YES;
    [self refreshOfflineState];
    self.screen = AMScreenMain;
    [self.router selectTab:AMTabOffline];
}

- (void)logout {
    [_client clearSession];
    [_client setUsername:nil password:nil];
    _prefs.isAdmin = NO;
    _prefs.adminModeEnabled = NO;
    self.isAdmin = NO;
    self.adminModeEnabled = NO;
    [_prefs clearCredentials];
    [_lyricsService clear];
    [_player stop];
    self.tracks = @[]; self.playlists = @[]; self.listenHistory = @[];
    self.offlineOnlyMode = NO;
    _affinity = [AMUserAffinity empty];
    _searchQuery = @"";
    self.screen = AMScreenLogin;
}

- (void)changeServer {
    [_client clearSession];
    [_player stop];
    self.offlineOnlyMode = NO;
    self.screen = AMScreenSetup;
}

- (void)exitOfflineMode {
    self.offlineOnlyMode = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMScreenDidChangeNotification object:self];
    [self.router selectTab:AMTabHome];
    [self loadLibrary];
}

#pragma mark - Library

- (void)refreshOfflineState {
    NSString *server = _prefs.serverUrl;
    if (!server) return;
    [_offline reload];
    self.offlineTracks = [_offline tracksForServer:server];
    self.downloadedIds = [_offline downloadedIdsForServer:server];
    [self changed];
}

- (void)refreshUserAffinity {
    if (!_client) { _affinity = [AMUserAffinity empty]; return; }
    [_client fetchUserAffinity:^(AMUserAffinity *a) { self->_affinity = a ?: [AMUserAffinity empty]; }];
}

- (void)loadLibrary { [self loadLibraryRefreshingMetadata:NO]; }

- (void)loadLibraryRefreshingMetadata:(BOOL)refreshMetadata {
    if (_offlineOnlyMode) { [self refreshOfflineState]; self.isLoading = NO; return; }
    AMClient *client = _client;
    if (!client) return;
    self.isLoading = YES;
    [client fetchPlaylists:^(NSArray *p, NSError *e) { if (p) { self.playlists = p; [self changed]; } }];
    [client fetchGenres:^(NSArray *g) { self.allGenres = g; [self changed]; }];
    [self refreshRecommended];
    [self fetchListenHistory];
    [client fetchTracks:^(NSArray<AMTrack *> *list, NSError *error) {
        if (error) {
            self.isLoading = NO;
            [self showError:[self describe:error fallback:AMTr(@"error_load_failed")]];
            return;
        }
        self.tracks = list;
        if (refreshMetadata) [self refreshDownloadedMetadata:list];
        [self refreshHomeSections];
        [self refreshOfflineState];
        if (!self.homeRecommended.count) self.homeRecommended = [self localRecommendedGuess:list];
        self.isLoading = NO;
    }];
}

- (void)refresh:(void (^)(void))done {
    [self loadLibrary];
    if (!done) return;
    if (_isLoading) [_refreshWaiters addObject:[done copy]]; else done();
}

- (void)refreshHomeSections {
    if (!_tracks.count) return;
    NSArray *all = [self withoutIgnored:_tracks];
    NSArray *byPlays = [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(AMTrack *a, AMTrack *b) {
        return a.playCount > b.playCount ? NSOrderedAscending : (a.playCount < b.playCount ? NSOrderedDescending : NSOrderedSame);
    }];
    self.homePopular = [byPlays subarrayWithRange:NSMakeRange(0, MIN(10, byPlays.count))];
    NSArray *reversed = byPlays.reverseObjectEnumerator.allObjects;
    NSArray *least = [reversed subarrayWithRange:NSMakeRange(0, MIN(30, reversed.count))];
    NSArray *gems = AMShuffled(least);
    self.homeHiddenGems = [gems subarrayWithRange:NSMakeRange(0, MIN(10, gems.count))];
    [self changed];
}

- (NSArray *)take:(NSArray *)a n:(NSInteger)n { return [a subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)MAX(n, 0), a.count))]; }

- (NSArray *)localRecommendedGuess:(NSArray *)list {
    NSArray *all = [self withoutIgnored:list];
    if (!all.count) return @[];
    NSMutableDictionary *recent = [NSMutableDictionary dictionary];
    [_recentGenres enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSNumber *v, BOOL *stop) {
        if (![self->_ignoredGenres containsObject:k]) recent[k] = v;
    }];
    if (!recent.count) return [self take:AMShuffled(all) n:10];
    NSArray *keys = [recent keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [b compare:a]; }];
    NSSet *top = [NSSet setWithArray:[self take:keys n:3]];
    NSMutableArray *inTop = [NSMutableArray array], *others = [NSMutableArray array];
    for (AMTrack *t in all) [([top containsObject:t.genre] ? inTop : others) addObject:t];
    NSArray *rec = [self take:AMShuffled(inTop) n:10];
    if (rec.count < 5) {
        NSMutableArray *out = [rec mutableCopy];
        NSMutableSet *seen = [NSMutableSet set];
        for (AMTrack *t in rec) [seen addObject:@(t.trackId)];
        for (AMTrack *t in [self take:AMShuffled(others) n:10 - rec.count]) if (![seen containsObject:@(t.trackId)]) [out addObject:t];
        return out;
    }
    return rec;
}

/// Writes Recommended once per load; a newer request supersedes an older one.
- (void)refreshRecommended {
    NSInteger token = ++_recommendedToken;
    AMClient *client = _client;
    if (!client || _offlineOnlyMode) {
        if (_tracks.count) self.homeRecommended = [self localRecommendedGuess:_tracks];
        [self changed];
        return;
    }
    [client fetchRecommendations:15 done:^(NSArray *fetched, NSError *error) {
        if (token != self->_recommendedToken) return;
        NSArray *f = fetched ? [self withoutIgnored:fetched] : @[];
        if (f.count) self.homeRecommended = f;
        else if (self.tracks.count) self.homeRecommended = [self localRecommendedGuess:self.tracks];
        [self changed];
    }];
}

- (void)fetchListenHistory {
    if (!_client || _offlineOnlyMode) return;
    NSInteger token = ++_historyToken;
    [_client fetchHistory:100 done:^(NSArray *h, NSError *e) {
        if (token != self->_historyToken) return;
        self.listenHistory = h ?: @[];
        [self changed];
    }];
}

- (void)refreshCache {
    [_lyricsService clear];
    [[AMImageLoader shared] clear];
    [self loadLibraryRefreshingMetadata:YES];
}

- (void)refreshDownloadedMetadata:(NSArray<AMTrack *> *)fresh {
    NSString *server = _prefs.serverUrl;
    AMClient *client = _client;
    if (!server || !client) return;
    NSSet *ids = [_offline downloadedIdsForServer:server];
    for (AMTrack *track in fresh) {
        if (![ids containsObject:@(track.trackId)]) continue;
        NSString *coverFile = [_offline coverFileForTrack:track];
        [_downloader downloadCoverOf:track client:client to:coverFile done:^(NSError *error) {
            [self->_offline updateMetadataForServer:server track:track
                                              cover:error ? nil : [@"covers/" stringByAppendingString:coverFile.lastPathComponent]];
        }];
    }
}

#pragma mark - Settings

- (void)setLanguageCode:(NSString *)lang {
    _prefs.language = lang;
    [AMLocalization applyLanguage:lang];
    self.language = lang;
    [[NSNotificationCenter defaultCenter] postNotificationName:AMScreenDidChangeNotification object:self];
    [self changed];
}

- (void)setThemeBackground:(uint32_t)bg harmony:(BOOL)harmony dynamic:(BOOL)dynamic {
    _backgroundColor = bg; _prefs.backgroundColor = bg;
    _useHarmony = harmony; _prefs.useHarmony = harmony;
    _dynamicThemeEnabled = dynamic; _prefs.dynamicThemeEnabled = dynamic;
    [self themeChanged];
}

- (void)setDynamicFullPlayerOnly:(BOOL)v { _dynamicThemeFullPlayerOnly = v; _prefs.dynamicThemeFullPlayerOnly = v; [self themeChanged]; }

- (void)setDynamicFallback:(uint32_t)color harmony:(BOOL)harmony {
    _dynamicFallbackColor = color; _prefs.dynamicFallbackColor = color;
    _dynamicFallbackHarmony = harmony; _prefs.dynamicFallbackHarmony = harmony;
    [self themeChanged];
}

- (void)setAdminMode:(BOOL)v { _adminModeEnabled = v; _prefs.adminModeEnabled = v; [self changed]; }
- (void)setArtistLinks:(BOOL)v { _artistLinksEnabled = v; _prefs.artistLinksEnabled = v; [self changed]; }
- (void)setArtistLinksInLists:(BOOL)v { _artistLinksInListsEnabled = v; _prefs.artistLinksInListsEnabled = v; [self changed]; }
- (void)setDefaultSpeed:(float)v { _defaultPlaybackSpeed = v; _prefs.defaultPlaybackSpeed = v; [self changed]; }

- (void)setGenre:(NSString *)genre ignored:(BOOL)ignored {
    NSMutableSet *updated = [_ignoredGenres mutableCopy];
    if (ignored) [updated addObject:genre]; else [updated removeObject:genre];
    if ([updated isEqualToSet:_ignoredGenres]) return;
    _prefs.ignoredGenres = updated;
    self.ignoredGenres = updated;
    if (ignored && [_selectedGenres containsObject:genre]) {
        NSMutableSet *s = [_selectedGenres mutableCopy]; [s removeObject:genre]; _selectedGenres = s;
    }
    [self refreshHomeSections];
    [self refreshRecommended];
    [self changed];
}

- (void)clearIgnoredGenres {
    if (!_ignoredGenres.count) return;
    _prefs.ignoredGenres = [NSSet set];
    self.ignoredGenres = [NSSet set];
    [self refreshHomeSections];
    [self refreshRecommended];
    [self changed];
}

- (void)toggleGenre:(NSString *)genre {
    NSMutableSet *s = [_selectedGenres mutableCopy];
    if ([s containsObject:genre]) [s removeObject:genre]; else [s addObject:genre];
    self.selectedGenres = s;
}

#pragma mark - Lyrics

- (void)setShowLyrics:(BOOL)showLyrics { _showLyrics = showLyrics; [self changed]; }

- (void)toggleLyrics {
    self.showLyrics = !_showLyrics;
    if (_showLyrics && _player.currentTrack) [self fetchLyrics:_player.currentTrack];
}

- (void)fetchLyrics:(AMTrack *)track {
    NSString *cached = [_lyricsService cached:track.trackId];
    if (cached) {
        self.lyrics = cached;
        self.parsedLyrics = [AMLyricsService parseLrc:cached];
        self.isLoadingLyrics = NO;
        [self changed];
        return;
    }
    self.isLoadingLyrics = YES;
    self.lyrics = nil;
    [self changed];
    [_lyricsService fetchTitle:track.title artist:track.artist done:^(AMLyricsResult result, NSString *lrc) {
        if (self.player.currentTrack.trackId != track.trackId) return;
        switch (result) {
            case AMLyricsFound:
                [self->_lyricsService put:track.trackId lyrics:lrc];
                self.lyrics = lrc;
                self.parsedLyrics = [AMLyricsService parseLrc:lrc];
                break;
            case AMLyricsNotFound: self.lyrics = AMTr(@"no_lyrics"); self.parsedLyrics = @[]; break;
            case AMLyricsFailed: self.lyrics = AMTr(@"error_lyrics"); self.parsedLyrics = @[]; break;
        }
        self.isLoadingLyrics = NO;
        [self changed];
    }];
}

#pragma mark - Playback

- (void)recordPlay:(AMTrack *)track {
    [_prefs recordGenrePlay:track.genre];
    _recentGenres = _prefs.recentGenrePlays;
    if (!_offlineOnlyMode) [_client incrementPlay:track.trackId];
}

- (NSInteger)indexOf:(AMTrack *)track in:(NSArray<AMTrack *> *)list {
    for (NSUInteger i = 0; i < list.count; i++) if (list[i].trackId == track.trackId) return i;
    return 0;
}

- (void)playFromQueue:(NSArray *)base track:(AMTrack *)track {
    if (!base.count) return;
    [_player playQueue:base startIndex:[self indexOf:track in:base]];
    [self recordPlay:track];
}

- (AMQueueGeneratorBlock)generator {
    NSArray *full = _offlineOnlyMode ? _offlineTracks : _tracks;
    NSArray *filtered = [self withoutIgnored:full];
    NSArray *pool = filtered.count ? filtered : full;
    AMUserAffinity *affinity = _affinity;
    return ^NSArray *(AMTrack *seed, NSSet *exclude, NSArray *recent, NSInteger size) {
        return [AMQueueGenerator batchForSeed:seed pool:pool exclude:exclude affinity:affinity recentArtists:recent size:size];
    };
}

- (void)playGenerated:(NSArray *)prefix track:(AMTrack *)track {
    if (!prefix.count) return;
    [_player playGenerated:prefix startIndex:[self indexOf:track in:prefix] generator:[self generator]];
    [self recordPlay:track];
}

/// Plain library/offline browsing (no search) queues the visible list rotated to the tapped song;
/// everything else gets a generated queue seeded on the tapped song.
- (void)playTrack:(AMTrack *)track browsingList:(NSArray *)list {
    if (list.count && ![self isSearching]) {
        NSInteger idx = [self indexOf:track in:list];
        NSMutableArray *rotated = [[list subarrayWithRange:NSMakeRange(idx, list.count - idx)] mutableCopy];
        [rotated addObjectsFromArray:[list subarrayWithRange:NSMakeRange(0, idx)]];
        [self playFromQueue:rotated track:track];
    } else {
        [self playGenerated:@[track] track:track];
    }
}

- (void)playGeneratedTrack:(AMTrack *)track inList:(NSArray *)list { [self playGenerated:list track:track]; }

- (void)playAllGenerated:(NSArray *)list shuffled:(BOOL)shuffled {
    if (!list.count) return;
    NSArray *ordered = shuffled ? AMShuffled(list) : list;
    [self playGenerated:ordered track:ordered[0]];
}

- (void)playBoundedTrack:(AMTrack *)track inList:(NSArray *)list { [self playFromQueue:list track:track]; }

- (void)playAllBounded:(NSArray *)list shuffled:(BOOL)shuffled {
    if (!list.count) return;
    NSArray *ordered = shuffled ? AMShuffled(list) : list;
    [self playFromQueue:ordered track:ordered[0]];
}

- (void)addToQueue:(AMTrack *)track { [_player addToQueue:track]; }
- (void)playNext:(AMTrack *)track { [_player playNext:track]; }

#pragma mark - Downloads

- (void)setDownloading:(NSInteger)trackId on:(BOOL)on {
    NSMutableSet *s = [_downloadingIds mutableCopy];
    NSMutableDictionary *p = [_downloadProgress mutableCopy];
    if (on) { [s addObject:@(trackId)]; p[@(trackId)] = @0; }
    else { [s removeObject:@(trackId)]; [p removeObjectForKey:@(trackId)]; }
    self.downloadingIds = s;
    self.downloadProgress = p;
    [self changed];
}

- (void)downloadInternal:(AMTrack *)track done:(void (^)(void))done {
    NSString *server = _prefs.serverUrl;
    AMClient *client = _client;
    if (!server || !client) { if (done) done(); return; }
    [self setDownloading:track.trackId on:YES];
    [_downloader downloadTrack:track client:client server:server library:_offline progress:^(double fraction) {
        if (![self.downloadingIds containsObject:@(track.trackId)]) return;
        NSMutableDictionary *p = [self.downloadProgress mutableCopy];
        p[@(track.trackId)] = @(fraction);
        self.downloadProgress = p;
        [self changed];
    } done:^(NSError *error, BOOL cancelled) {
        [self setDownloading:track.trackId on:NO];
        if (!error) [self refreshOfflineState];
        else if (!cancelled && !self->_cancellingBulk) {
            BOOL ours = [error.domain isEqualToString:@"AmethystMusic"];
            [self showError:ours ? error.localizedDescription : AMTrf(@"error_download_failed", error.localizedDescription ?: @"")];
        }
        if (done) done();
    }];
}

- (void)downloadTrack:(AMTrack *)track {
    if (!_client) { [self showError:AMTr(@"error_login_required_download")]; return; }
    if ([_downloadedIds containsObject:@(track.trackId)] || [_downloadingIds containsObject:@(track.trackId)]) return;
    [self downloadInternal:track done:nil];
}

- (void)downloadAllTracks {
    if (!_client) { [self showError:AMTr(@"error_login_required_download")]; return; }
    if (_isBulkDownloading) return;
    NSMutableArray *todo = [NSMutableArray array];
    for (AMTrack *t in [self withoutIgnored:_tracks]) {
        if (![_downloadedIds containsObject:@(t.trackId)] && ![_downloadingIds containsObject:@(t.trackId)]) [todo addObject:t];
    }
    if (todo.count) [self runBulk:todo skipDownloaded:YES];
}

- (void)refreshAllDownloads {
    if (!_client) { [self showError:AMTr(@"error_login_required_download")]; return; }
    NSString *server = _prefs.serverUrl;
    if (_isBulkDownloading || !server) return;
    NSArray *list = [_offline tracksForServer:server];
    if (list.count) [self runBulk:list skipDownloaded:NO];
}

- (void)runBulk:(NSArray<AMTrack *> *)list skipDownloaded:(BOOL)skip {
    self.isBulkDownloadPaused = NO;
    self.isBulkDownloading = YES;
    NSInteger token = ++_bulkToken;
    [self changed];
    [self bulkStep:list index:0 skip:skip token:token];
}

- (void)bulkStep:(NSArray<AMTrack *> *)list index:(NSUInteger)i skip:(BOOL)skip token:(NSInteger)token {
    if (token != _bulkToken) return; // cancelled
    if (_isBulkDownloadPaused) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self bulkStep:list index:i skip:skip token:token];
        });
        return;
    }
    if (i >= list.count) {
        _cancellingBulk = NO;
        self.isBulkDownloading = NO;
        self.isBulkDownloadPaused = NO;
        [self changed];
        return;
    }
    AMTrack *t = list[i];
    BOOL skipIt = [_downloadingIds containsObject:@(t.trackId)] || (skip && [_downloadedIds containsObject:@(t.trackId)]);
    if (skipIt) { [self bulkStep:list index:i + 1 skip:skip token:token]; return; }
    [self downloadInternal:t done:^{ [self bulkStep:list index:i + 1 skip:skip token:token]; }];
}

- (void)toggleBulkDownloadPause {
    if (!_isBulkDownloading) return;
    self.isBulkDownloadPaused = !_isBulkDownloadPaused;
    [self changed];
}

- (void)cancelBulkDownload {
    if (!_isBulkDownloading) return;
    _cancellingBulk = YES;
    _bulkToken++;
    [_downloader cancelAll];
    self.isBulkDownloading = NO;
    self.isBulkDownloadPaused = NO;
    self.downloadingIds = [NSSet set];
    self.downloadProgress = @{};
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ self->_cancellingBulk = NO; });
    [self changed];
}

- (void)removeDownload:(AMTrack *)track {
    NSString *server = _prefs.serverUrl;
    if (!server) return;
    [_offline removeServer:server trackId:track.trackId];
    [self refreshOfflineState];
}

#pragma mark - Admin

- (void)uploadTitle:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
              music:(NSData *)music musicName:(NSString *)musicName cover:(NSData *)cover coverName:(NSString *)coverName {
    if (!_client) return;
    self.isLoading = YES;
    [_client uploadTitle:title artist:artist genre:genre album:album music:music musicName:musicName cover:cover coverName:coverName
                    done:^(NSError *error) {
        self.isLoading = NO;
        if (error) [self showError:[self describe:error fallback:@"Upload failed"]];
        else [self loadLibrary];
    }];
}

- (void)editTrack:(NSInteger)trackId title:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
            cover:(NSData *)cover coverName:(NSString *)coverName {
    if (!_client) return;
    self.isLoading = YES;
    [_client editTrack:trackId title:title artist:artist genre:genre album:album cover:cover coverName:coverName done:^(NSError *error) {
        self.isLoading = NO;
        if (error) [self showError:error.localizedDescription];
        else { [[AMImageLoader shared] clear]; [self loadLibrary]; }
    }];
}

- (void)deleteTrack:(NSInteger)trackId {
    if (!_client) return;
    self.isLoading = YES;
    [_client deleteTrack:trackId done:^(NSError *error) {
        self.isLoading = NO;
        if (error) [self showError:error.localizedDescription]; else [self loadLibrary];
    }];
}

#pragma mark - Playlists

- (void)updatePlaylistLocally:(AMPlaylist *)updated {
    NSMutableArray *list = [NSMutableArray array];
    for (AMPlaylist *p in _playlists) [list addObject:p.playlistId == updated.playlistId ? updated : p];
    self.playlists = list;
    [self changed];
}

- (void)setTracks:(NSArray *)tracks forPlaylist:(NSInteger)playlistId {
    NSMutableDictionary *d = [_playlistTracks mutableCopy];
    if (tracks) d[@(playlistId)] = tracks; else [d removeObjectForKey:@(playlistId)];
    self.playlistTracks = d;
    [self changed];
}

- (void)loadPlaylistTracks:(AMPlaylist *)playlist {
    if (!_client) return;
    [_client fetchPlaylistTracks:playlist.songIds done:^(NSArray *tracks, NSError *error) {
        if (error) [self showError:error.localizedDescription];
        else [self setTracks:tracks forPlaylist:playlist.playlistId];
    }];
}

- (void)createPlaylist:(NSString *)name isPublic:(BOOL)isPublic {
    [_client createPlaylist:name isPublic:isPublic done:^(NSError *error) {
        if (error) [self showError:error.localizedDescription]; else [self loadLibrary];
    }];
}

- (void)renamePlaylist:(AMPlaylist *)p name:(NSString *)name {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!trimmed.length || [trimmed isEqualToString:p.name] || !_client) return;
    [_client renamePlaylist:p.playlistId name:trimmed done:^(NSError *error) {
        if (error) { [self showError:error.localizedDescription]; return; }
        AMPlaylist *u = [p copy]; u.name = trimmed;
        [self updatePlaylistLocally:u];
    }];
}

- (void)setPlaylist:(AMPlaylist *)p public:(BOOL)isPublic {
    if (isPublic == p.isPublic || !_client) return;
    [_client setPlaylist:p.playlistId public:isPublic done:^(NSError *error) {
        if (error) { [self showError:error.localizedDescription]; return; }
        AMPlaylist *u = [p copy]; u.isPublic = isPublic;
        [self updatePlaylistLocally:u];
    }];
}

- (void)reorderPlaylist:(AMPlaylist *)p tracks:(NSArray<AMTrack *> *)tracks {
    if (!_client) return;
    NSMutableArray *ids = [NSMutableArray array];
    for (AMTrack *t in tracks) [ids addObject:@(t.trackId)];
    [self setTracks:tracks forPlaylist:p.playlistId];
    [_client reorderPlaylist:p.playlistId songIds:ids done:^(NSError *error) {
        if (error) {
            [self showError:error.localizedDescription];
            [self loadPlaylistTracks:p]; // order didn't persist — reload so the UI doesn't drift
            return;
        }
        AMPlaylist *u = [p copy]; u.songIds = ids;
        [self updatePlaylistLocally:u];
    }];
}

- (void)addToPlaylist:(AMPlaylist *)p track:(AMTrack *)track {
    if (!_client) return;
    [_client addToPlaylist:p.playlistId trackId:track.trackId done:^(NSError *error) {
        if (error) { [self showError:error.localizedDescription]; return; }
        AMPlaylist *current = [self playlistWithId:p.playlistId] ?: p;
        if (![current containsTrackId:track.trackId]) {
            AMPlaylist *u = [current copy];
            u.songIds = [current.songIds arrayByAddingObject:@(track.trackId)];
            [self updatePlaylistLocally:u];
        }
        NSArray *list = self.playlistTracks[@(p.playlistId)];
        if (list && [self indexOfTrack:track.trackId in:list] == NSNotFound) {
            [self setTracks:[list arrayByAddingObject:track] forPlaylist:p.playlistId];
        }
        [self showToast:AMTr(@"track_added")];
    }];
}

- (NSUInteger)indexOfTrack:(NSInteger)trackId in:(NSArray<AMTrack *> *)list {
    for (NSUInteger i = 0; i < list.count; i++) if (list[i].trackId == trackId) return i;
    return NSNotFound;
}

- (void)addTracks:(NSArray<AMTrack *> *)toAdd toPlaylist:(AMPlaylist *)p {
    if (!toAdd.count || !_client) return;
    self.isLoading = YES;
    [self addNext:toAdd index:0 playlist:p];
}

- (void)addNext:(NSArray<AMTrack *> *)toAdd index:(NSUInteger)i playlist:(AMPlaylist *)p {
    if (i >= toAdd.count) {
        AMPlaylist *current = [self playlistWithId:p.playlistId] ?: p;
        NSMutableArray *ids = [current.songIds mutableCopy];
        for (AMTrack *t in toAdd) if (![ids containsObject:@(t.trackId)]) [ids addObject:@(t.trackId)];
        AMPlaylist *u = [current copy]; u.songIds = ids;
        [self updatePlaylistLocally:u];
        NSMutableArray *list = [self.playlistTracks[@(p.playlistId)] mutableCopy] ?: [NSMutableArray array];
        for (AMTrack *t in toAdd) if ([self indexOfTrack:t.trackId in:list] == NSNotFound) [list addObject:t];
        [self setTracks:list forPlaylist:p.playlistId];
        self.isLoading = NO;
        return;
    }
    [_client addToPlaylist:p.playlistId trackId:toAdd[i].trackId done:^(NSError *error) {
        if (error) { self.isLoading = NO; [self showError:error.localizedDescription]; return; }
        [self addNext:toAdd index:i + 1 playlist:p];
    }];
}

- (void)removeFromPlaylist:(AMPlaylist *)p track:(AMTrack *)track {
    if (!_client) return;
    [_client removeFromPlaylist:p.playlistId trackId:track.trackId done:^(NSError *error) {
        if (error) { [self showError:error.localizedDescription]; return; }
        AMPlaylist *current = [self playlistWithId:p.playlistId] ?: p;
        AMPlaylist *u = [current copy];
        NSMutableArray *ids = [current.songIds mutableCopy];
        [ids removeObject:@(track.trackId)];
        u.songIds = ids;
        [self updatePlaylistLocally:u];
        NSMutableArray *list = [self.playlistTracks[@(p.playlistId)] mutableCopy];
        if (list) {
            NSUInteger idx;
            while ((idx = [self indexOfTrack:track.trackId in:list]) != NSNotFound) [list removeObjectAtIndex:idx];
            [self setTracks:list forPlaylist:p.playlistId];
        }
    }];
}

- (void)deletePlaylist:(AMPlaylist *)p {
    if (!_client) return;
    self.isLoading = YES;
    [_client deletePlaylist:p.playlistId done:^(NSError *error) {
        self.isLoading = NO;
        if (error) [self showError:error.localizedDescription]; else [self loadLibrary];
    }];
}

- (void)networkCallback:(SCNetworkReachabilityFlags)flags {
    [self networkChanged:[AMAppModel online:flags]];
}

@end

static void AMReachabilityCallback(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) {
    AMAppModel *model = (__bridge AMAppModel *)info;
    [model networkCallback:flags];
}
