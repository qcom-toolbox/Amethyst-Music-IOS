#import "AMBrowse.h"
#import "AMForms.h"

#pragma mark - Filter & sort

static void AMShowGenreMenu(UIViewController *vc);

/// Sort order, then the multi-select genre list (re-opened after each pick so several can be chosen).
static void AMShowFilterMenu(UIViewController *vc) {
    AMAppModel *m = [AMAppModel shared];
    NSArray *sorts = @[@[@(AMSortPopularity), @"sort_popularity"], @[@(AMSortTitleAsc), @"sort_title"], @[@(AMSortArtistAsc), @"sort_artist"],
                       @[@(AMSortDateUploadDesc), @"sort_newest"], @[@(AMSortDateUploadAsc), @"sort_oldest"]];
    NSMutableArray *b = [NSMutableArray array];
    for (NSArray *s in sorts) {
        AMSortOrder order = [s[0] integerValue];
        NSString *title = AMTr(s[1]);
        if (m.sortOrder == order) title = [@"✓ " stringByAppendingString:title];
        [b addObject:[AMAlertButton title:title handler:^{ m.sortOrder = order; }]];
    }
    NSString *genreTitle = AMTr(@"label_genre");
    if (m.selectedGenres.count) genreTitle = [NSString stringWithFormat:@"%@ (%lu)", genreTitle, (unsigned long)m.selectedGenres.count];
    __weak UIViewController *weakVC = vc;
    [b addObject:[AMAlertButton title:[genreTitle stringByAppendingString:@" …"] handler:^{ if (weakVC) AMShowGenreMenu(weakVC); }]];
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:AMTr(@"filter_sort") message:nil buttons:b sourceView:nil];
}

static void AMShowGenreMenu(UIViewController *vc) {
    AMAppModel *m = [AMAppModel shared];
    __weak UIViewController *weakVC = vc;
    NSMutableArray *b = [NSMutableArray array];
    NSString *all = AMTr(@"genre_all");
    [b addObject:[AMAlertButton title:m.selectedGenres.count ? all : [@"✓ " stringByAppendingString:all] handler:^{ m.selectedGenres = [NSSet set]; }]];
    for (NSString *g in m.genres) {
        BOOL on = [m.selectedGenres containsObject:g];
        NSString *label = AMGenreLabel(g);
        [b addObject:[AMAlertButton title:on ? [@"✓ " stringByAppendingString:label] : label handler:^{
            [m toggleGenre:g];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (weakVC) AMShowGenreMenu(weakVC);
            });
        }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"done") handler:nil]];
    [AMAlert showSheetFrom:vc title:AMTr(@"label_genre") message:nil buttons:b sourceView:nil];
}

static UIBarButtonItem *AMFilterItem(id target, SEL action) {
    AMAppModel *m = [AMAppModel shared];
    UIImage *icon = AMIcon(m.selectedGenres.count ? @"filter_on" : @"filter");
    UIBarButtonItem *b = icon ? [[UIBarButtonItem alloc] initWithImage:icon style:UIBarButtonItemStylePlain target:target action:action]
                              : [[UIBarButtonItem alloc] initWithTitle:AMTr(@"filter_sort") style:UIBarButtonItemStylePlain target:target action:action];
    b.accessibilityLabel = AMTr(@"filter_sort");
    return b;
}

/// "Offline" button while the server is unreachable (outside offline mode).
static UIBarButtonItem *AMConnectionItem(id target, SEL action) {
    AMAppModel *m = [AMAppModel shared];
    if (m.offlineOnlyMode || m.isOnline) return nil;
    return [[UIBarButtonItem alloc] initWithTitle:AMTr(@"tab_offline") style:UIBarButtonItemStylePlain target:target action:action];
}

static void AMSetLeftItems(UIViewController *vc, UIBarButtonItem *filter, UIBarButtonItem *connection) {
    NSMutableArray *items = [NSMutableArray array];
    if (filter) [items addObject:filter];
    if (connection) [items addObject:connection];
    [vc.navigationItem setLeftBarButtonItems:items animated:NO];
}

#pragma mark - Home

@implementation AMHomeViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.showsSearch = YES;
        self.includePlaylistScope = YES;
        self.refreshable = YES;
        self.title = AMTr(@"tab_home");
    }
    return self;
}

- (void)filter { AMShowFilterMenu(self); }
- (void)goOffline { [[AMAppModel shared] confirmOfflineMode]; }

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.title = AMNonBlank(m.siteName) ?: AMTr(@"tab_home");
    AMSetLeftItems(self, AMFilterItem(self, @selector(filter)), AMConnectionItem(self, @selector(goOffline)));
    if (m.isSearching) {
        return [self resultsWithTracks:m.filteredTracks artists:m.filteredArtists albums:m.filteredAlbums
                             playlists:m.filteredPlaylists browsingList:nil];
    }
    NSMutableArray *sections = [NSMutableArray array];
    NSArray *groups = @[@[@"home_for_you", m.homeRecommended], @[@"home_popular", m.homePopular], @[@"home_hidden_gems", m.homeHiddenGems]];
    // Ten per group keeps the screen short on a 3.5" display; the Library tab has everything.
    for (NSArray *g in groups) {
        NSArray<AMTrack *> *tracks = g[1];
        if (!tracks.count) continue;
        AMListSection *s = [AMListSection title:AMTr(g[0])];
        for (AMTrack *t in [tracks subarrayWithRange:NSMakeRange(0, MIN(10, tracks.count))]) {
            [s.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playTrack:t browsingList:nil]; }]];
        }
        [sections addObject:s];
    }
    AMListSection *recent = [AMListSection title:AMTr(@"recently_played")];
    for (AMTrack *t in [m.listenHistory subarrayWithRange:NSMakeRange(0, MIN(5, m.listenHistory.count))]) {
        NSArray *history = m.listenHistory;
        [recent.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playBoundedTrack:t inList:history]; }]];
    }
    [recent.items addObject:[AMItem link:AMTr(@"header_history") subtitle:nil cover:nil round:NO tap:^{ [[AMAppModel shared] openHistory]; }]];
    recent.items.lastObject.kind = AMItemValue;
    [sections addObject:recent];
    if (sections.count == 1 && m.isLoading) {
        AMListSection *s = [AMListSection title:nil];
        [s.items addObject:[AMItem message:AMTr(@"logging_in")]];
        [sections insertObject:s atIndex:0];
    }
    return sections;
}

@end

#pragma mark - Library

@implementation AMLibraryViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.showsSearch = YES;
        self.includePlaylistScope = YES;
        self.refreshable = YES;
        self.title = AMTr(@"tab_library");
    }
    return self;
}

- (void)filter { AMShowFilterMenu(self); }
- (void)goOffline { [[AMAppModel shared] confirmOfflineMode]; }

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMSetLeftItems(self, AMFilterItem(self, @selector(filter)), AMConnectionItem(self, @selector(goOffline)));
    if (m.isLoading && !m.tracks.count) {
        AMListSection *s = [AMListSection title:nil];
        [s.items addObject:[AMItem message:AMTr(@"logging_in")]];
        return @[s];
    }
    NSArray *list = m.filteredTracks;
    return [self resultsWithTracks:list artists:m.filteredArtists albums:m.filteredAlbums playlists:m.filteredPlaylists
                      browsingList:m.isSearching ? nil : list];
}

@end

#pragma mark - Playlists

@implementation AMPlaylistsViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.refreshable = YES;
        self.title = AMTr(@"tab_playlists");
        self.observesPlayer = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(create)];
    add.accessibilityLabel = AMTr(@"create_playlist");
    [self setOwnRightItems:@[add]];
}

- (void)create { AMPromptCreatePlaylist(self); }

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMListSection *mine = [AMListSection title:nil];
    AMListSection *others = [AMListSection title:nil];
    for (AMPlaylist *p in m.playlists) [([m canEditPlaylist:p] ? mine : others).items addObject:[self playlistItem:p]];
    NSMutableArray *sections = [NSMutableArray array];
    if (mine.items.count) [sections addObject:mine];
    if (others.items.count) {
        if (mine.items.count) others.title = AMTr(@"public_playlist");
        [sections addObject:others];
    }
    if (!sections.count) {
        AMListSection *s = [AMListSection title:nil];
        [s.items addObject:[AMItem message:m.isLoading ? AMTr(@"logging_in") : AMTr(@"no_playlists")]];
        __weak AMPlaylistsViewController *weakSelf = self;
        [s.items addObject:[AMItem button:AMTr(@"create_playlist") destructive:NO tap:^{ if (weakSelf) AMPromptCreatePlaylist(weakSelf); }]];
        [sections addObject:s];
    }
    return sections;
}

@end

#pragma mark - Offline

@implementation AMOfflineViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.showsSearch = YES;
        self.includePlaylistScope = NO;
        self.refreshable = YES;
        self.title = AMTr(@"tab_offline");
    }
    return self;
}

- (void)goOnline { [[AMAppModel shared] exitOfflineMode]; }

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.leftBarButtonItem = (m.offlineOnlyMode && m.isOnline)
        ? [[UIBarButtonItem alloc] initWithTitle:AMTr(@"go_online") style:UIBarButtonItemStyleDone target:self action:@selector(goOnline)]
        : nil;
    NSMutableArray *sections = [NSMutableArray array];
    if (m.offlineOnlyMode && !m.isSearching) {
        AMListSection *s = [AMListSection title:nil];
        s.footer = m.isOnline ? AMTr(@"back_online") : AMTr(@"offline_mode_active");
        [sections addObject:s];
    } else if (!m.offlineOnlyMode && !m.isSearching) {
        AMListSection *s = [AMListSection title:nil];
        [s.items addObject:[AMItem value:AMTr(@"bulk_download") value:nil tap:^{ [[AMAppModel shared] push:AMRouteBulkDownload]; }]];
        [sections addObject:s];
    }
    NSArray *list = m.filteredOfflineTracks;
    [sections addObjectsFromArray:[self resultsWithTracks:list artists:m.filteredOfflineArtists albums:m.filteredOfflineAlbums
                                                playlists:@[] browsingList:m.isSearching ? nil : list]];
    return sections;
}

/// Pull to refresh re-checks the connection (in offline mode) or reloads the library.
- (void)refreshPulled:(void (^)(void))done {
    AMAppModel *m = [AMAppModel shared];
    if (!m.offlineOnlyMode) { [m refresh:done]; return; }
    [m recheckConnection];
    __block int tries = 0;
    __block void (^poll)(void);
    __weak __block void (^weakPoll)(void);
    weakPoll = poll = ^{
        if (m.isCheckingConnection && tries++ < 100) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), weakPoll);
        } else {
            done();
        }
    };
    void (^start)(void) = poll;
    poll = nil;
    start();
}

@end
