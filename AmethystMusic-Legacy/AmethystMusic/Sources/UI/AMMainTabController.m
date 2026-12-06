#import "AMMainTabController.h"
#import <objc/runtime.h>
#import "AMPlayer.h"
#import "AMBrowseViewControllers.h"
#import "AMDetailViewControllers.h"
#import "AMSettingsViewController.h"
#import "AMFullPlayerViewController.h"
#import "AMSheets.h"

#pragma mark - Header items

@interface AMHeaderTarget : NSObject
@property (nonatomic, weak) UIViewController *vc;
@end

@implementation AMHeaderTarget
- (void)goOnline { [[AMAppModel shared] exitOfflineMode]; }
- (void)goOffline { [[AMAppModel shared] confirmOfflineMode]; }
- (void)filter:(UIBarButtonItem *)sender { [self showFilterMenu]; }

/// Port of FilterSortMenu: sort order, then the multi-select genre filter (re-opened after each
/// toggle so several genres can be picked, like the iOS 16.4+ menu that stays open).
- (void)showFilterMenu {
    AMAppModel *m = [AMAppModel shared];
    UIViewController *vc = self.vc;
    if (!vc) return;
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
    __weak AMHeaderTarget *weakSelf = self;
    [b addObject:[AMAlertButton title:[genreTitle stringByAppendingString:@" …"] handler:^{ [weakSelf showGenreMenu]; }]];
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:AMTr(@"filter_sort") message:nil buttons:b sourceView:nil];
}

- (void)showGenreMenu {
    AMAppModel *m = [AMAppModel shared];
    UIViewController *vc = self.vc;
    if (!vc) return;
    __weak AMHeaderTarget *weakSelf = self;
    NSMutableArray *b = [NSMutableArray array];
    NSString *all = AMTr(@"genre_all");
    [b addObject:[AMAlertButton title:m.selectedGenres.count ? all : [@"✓ " stringByAppendingString:all] handler:^{
        m.selectedGenres = [NSSet set];
    }]];
    for (NSString *g in m.genres) {
        BOOL on = [m.selectedGenres containsObject:g];
        NSString *label = [g isEqualToString:AMUntaggedGenre] ? AMTr(@"genre_other") : g;
        [b addObject:[AMAlertButton title:on ? [@"✓ " stringByAppendingString:label] : label handler:^{
            [m toggleGenre:g];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf showGenreMenu]; });
        }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"done") handler:nil]];
    [AMAlert showSheetFrom:vc title:AMTr(@"label_genre") message:nil buttons:b sourceView:nil];
}
@end

static char kHeaderTargetKey;

void AMInstallHeaderItems(UIViewController *vc, BOOL showFilter) {
    AMAppModel *m = [AMAppModel shared];
    AMHeaderTarget *target = objc_getAssociatedObject(vc, &kHeaderTargetKey);
    if (!target) {
        target = [AMHeaderTarget new];
        target.vc = vc;
        objc_setAssociatedObject(vc, &kHeaderTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray *items = [NSMutableArray array];
    if (m.offlineOnlyMode) {
        if (m.isOnline) [items addObject:[[UIBarButtonItem alloc] initWithTitle:AMTr(@"go_online") style:UIBarButtonItemStyleDone target:target action:@selector(goOnline)]];
    } else {
        if (showFilter) {
            UIBarButtonItem *f = AMIconButton(m.selectedGenres.count ? @"filter_on" : @"filter", target, @selector(filter:));
            f.accessibilityLabel = AMTr(@"filter_sort");
            [items addObject:f];
        }
        if (!m.isOnline) [items addObject:[[UIBarButtonItem alloc] initWithTitle:AMTr(@"tab_offline") style:UIBarButtonItemStylePlain target:target action:@selector(goOffline)]];
    }
    NSArray *extra = vc.navigationItem.rightBarButtonItems ?: @[];
    // Keep a screen's own primary item (e.g. "+") first.
    NSMutableArray *own = [NSMutableArray array];
    for (UIBarButtonItem *i in extra) if (i.tag == 77) [own addObject:i];
    [own addObjectsFromArray:items];
    [vc.navigationItem setRightBarButtonItems:own animated:NO];
}

#pragma mark - Mini player

@interface AMMiniPlayerView : UIView
@property (nonatomic, copy) void (^onOpen)(void);
- (void)refresh;
@end

@implementation AMMiniPlayerView {
    AMCoverView *_cover;
    UIView *_dim, *_line;
    AMPlayingBars *_bars;
    UILabel *_title, *_artist;
    UIButton *_prev, *_play, *_next;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _line = [UIView new];
        [self addSubview:_line];
        _cover = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
        _cover.layer.cornerRadius = 8;
        [self addSubview:_cover];
        _dim = [[UIView alloc] initWithFrame:_cover.bounds];
        _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
        [_cover addSubview:_dim];
        _bars = [[AMPlayingBars alloc] initWithFrame:_cover.bounds];
        _bars.transform = CGAffineTransformMakeScale(0.8, 0.8);
        [_cover addSubview:_bars];
        _title = AMMakeLabel(AMFont(15, AMWeightBold), [UIColor whiteColor], 1);
        _artist = AMMakeLabel(AMFont(13, AMWeightRegular), [UIColor grayColor], 1);
        [self addSubview:_title];
        [self addSubview:_artist];
        _prev = [self button:@"previous_small" action:@selector(prevTapped) label:AMTr(@"previous")];
        _play = [self button:@"play" action:@selector(playTapped) label:AMTr(@"play")];
        _next = [self button:@"next_small" action:@selector(nextTapped) label:AMTr(@"next")];
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(open)]];
        UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(open)];
        up.direction = UISwipeGestureRecognizerDirectionUp;
        [self addGestureRecognizer:up];
    }
    return self;
}

- (UIButton *)button:(NSString *)icon action:(SEL)action label:(NSString *)label {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setImage:AMIcon(icon) forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    b.accessibilityLabel = label;
    [self addSubview:b];
    return b;
}

- (void)open { if (self.onOpen) self.onOpen(); }
- (void)prevTapped { [[AMAppModel shared].player previous]; }
- (void)playTapped { [[AMAppModel shared].player togglePlayPause]; }
- (void)nextTapped { [[AMAppModel shared].player next]; }

- (void)refresh {
    AMAppModel *m = [AMAppModel shared];
    AMTheme *t = m.theme;
    AMTrack *track = m.player.currentTrack;
    self.backgroundColor = t.panel;
    _line.backgroundColor = t.border;
    [_cover applyTheme];
    _cover.url = track ? [m coverURL:track] : nil;
    BOOL playing = m.player.isPlaying;
    _dim.hidden = _bars.hidden = !playing;
    [_bars setAnimating:playing];
    _title.text = track.title;
    _title.textColor = t.text;
    _artist.text = track ? AMJoinedArtists(track.artist) : nil;
    _artist.textColor = t.accent;
    [_play setImage:AMIcon(playing ? @"pause" : @"play") forState:UIControlStateNormal];
    _play.accessibilityLabel = playing ? AMTr(@"pause") : AMTr(@"play");
    for (UIButton *b in @[_prev, _play, _next]) b.tintColor = t.text;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _line.frame = CGRectMake(0, 0, w, 1.0 / [UIScreen mainScreen].scale);
    _cover.frame = CGRectMake(12, (h - 40) / 2, 40, 40);
    _dim.frame = _cover.bounds;
    _bars.center = CGPointMake(20, 20);
    _next.frame = CGRectMake(w - 8 - 40, 0, 40, h);
    _play.frame = CGRectMake(w - 8 - 84, 0, 44, h);
    _prev.frame = CGRectMake(w - 8 - 124, 0, 40, h);
    CGFloat tx = 64, tw = w - 8 - 124 - tx - 4;
    _title.frame = CGRectMake(tx, h / 2 - 19, tw, 19);
    _artist.frame = CGRectMake(tx, h / 2 + 1, tw, 17);
}

@end

#pragma mark - Nav controller following the theme for its status bar

@implementation AMNavigationController
- (UIStatusBarStyle)preferredStatusBarStyle {
    return [AMAppModel shared].theme.isLight ? UIStatusBarStyleDefault : UIStatusBarStyleLightContent;
}
- (UIViewController *)childViewControllerForStatusBarStyle { return nil; }
@end

#pragma mark - Tab controller

@interface AMMainTabController () <UITabBarControllerDelegate>
@end

@implementation AMMainTabController {
    AMMiniPlayerView *_mini;
    NSArray<NSNumber *> *_tabs; // AMTab per index
    AMTab _pendingTab;
    BOOL _hasPending;
}

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        AMAppModel *m = [AMAppModel shared];
        m.router = self;
        NSMutableArray *vcs = [NSMutableArray array];
        NSMutableArray *tabs = [NSMutableArray array];
        void (^add)(AMTab, UIViewController *, NSString *, NSString *) = ^(AMTab tab, UIViewController *root, NSString *titleKey, NSString *icon) {
            AMNavigationController *nav = [[AMNavigationController alloc] initWithRootViewController:root];
            nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:AMTr(titleKey) image:AMIcon(icon) tag:tab];
            [vcs addObject:nav];
            [tabs addObject:@(tab)];
        };
        if (!m.offlineOnlyMode) {
            add(AMTabHome, [AMHomeViewController new], @"tab_home", @"tab_home");
            add(AMTabLibrary, [AMLibraryViewController new], @"tab_library", @"tab_library");
            add(AMTabPlaylists, [AMPlaylistsViewController new], @"tab_playlists", @"tab_playlists");
        }
        add(AMTabOffline, [AMOfflineViewController new], @"tab_offline", @"tab_offline");
        add(AMTabSettings, [AMSettingsViewController new], @"tab_settings", @"tab_settings");
        _tabs = tabs;
        self.viewControllers = vcs;
        self.delegate = self;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _mini = [AMMiniPlayerView new];
    __weak AMMainTabController *weakSelf = self;
    _mini.onOpen = ^{ [weakSelf openFullPlayer]; };
    [self.view addSubview:_mini];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(playerChanged) name:AMPlayerDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:AMThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(modelChanged) name:AMModelDidChangeNotification object:nil];
    [self themeChanged];
    [self playerChanged];
    if (_hasPending) [self selectTab:_pendingTab];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (UIViewController *)childViewControllerForStatusBarStyle { return self.selectedViewController; }

- (void)themeChanged {
    AMTheme *t = [AMAppModel shared].theme;
    AMApplyTabBarTheme(self.tabBar, t);
    for (UINavigationController *nav in self.viewControllers) {
        AMApplyBarTheme(nav.navigationBar, t);
        [nav setNeedsStatusBarAppearanceUpdate];
    }
    [_mini refresh];
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)modelChanged {
    for (UINavigationController *nav in self.viewControllers) {
        UIViewController *root = nav.viewControllers.firstObject;
        AMInstallHeaderItems(root, [root isKindOfClass:[AMLibraryViewController class]] || [root isKindOfClass:[AMHomeViewController class]]);
    }
}

- (void)playerChanged {
    BOOL visible = [AMAppModel shared].player.currentTrack != nil;
    CGFloat height = visible ? 56 : 0;
    if (AMBottomAccessoryHeight != height) {
        AMBottomAccessoryHeight = height;
        [self.view setNeedsLayout];
        for (UINavigationController *nav in self.viewControllers) [nav.topViewController.view setNeedsLayout];
    }
    _mini.hidden = !visible;
    [_mini refresh];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bar = self.tabBar.frame;
    _mini.frame = CGRectMake(0, bar.origin.y - 56, self.view.bounds.size.width, 56);
    [self.view bringSubviewToFront:_mini];
    [self.view bringSubviewToFront:self.tabBar];
}

- (AMTab)currentTab {
    NSUInteger i = self.selectedIndex;
    return i < _tabs.count ? (AMTab)[_tabs[i] integerValue] : AMTabHome;
}

- (void)selectTab:(AMTab)tab {
    NSUInteger i = [_tabs indexOfObject:@(tab)];
    if (i == NSNotFound) return;
    if (!self.isViewLoaded) { _pendingTab = tab; _hasPending = YES; }
    self.selectedIndex = i;
}

/// Re-selecting the current tab pops it to its root and closes the search, like Android.
- (BOOL)tabBarController:(UITabBarController *)tbc shouldSelectViewController:(UIViewController *)vc {
    if (vc == self.selectedViewController) {
        [(UINavigationController *)vc popToRootViewControllerAnimated:YES];
        [AMAppModel shared].searchQuery = @"";
    }
    return YES;
}

#pragma mark Router

- (UINavigationController *)currentNav { return (UINavigationController *)self.selectedViewController; }

- (void)pushRoute:(AMRouteKind)kind argument:(id)argument {
    UIViewController *vc = nil;
    switch (kind) {
        case AMRouteArtist: vc = [[AMArtistViewController alloc] initWithName:argument]; break;
        case AMRouteAlbum: vc = [[AMAlbumViewController alloc] initWithName:argument]; break;
        case AMRoutePlaylist: vc = [[AMPlaylistViewController alloc] initWithPlaylistId:[argument integerValue]]; break;
        case AMRouteHistory: vc = [AMHistoryViewController new]; break;
        case AMRouteEqualizer: vc = [AMEqualizerViewController new]; break;
        case AMRouteBulkDownload: vc = [AMBulkDownloadViewController new]; break;
    }
    if (!vc) return;
    [self.view endEditing:YES];
    [[self currentNav] pushViewController:vc animated:YES];
}

- (void)openFullPlayer {
    if (self.presentedViewController) return;
    AMFullPlayerViewController *player = [AMFullPlayerViewController new];
    [self presentViewController:player animated:YES completion:nil];
}

- (void)dismissFullPlayer {
    [AMAppModel shared].showLyrics = NO;
    if (self.presentedViewController) [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)presentAddToPlaylist:(AMTrack *)track { AMPresentSheet([[AMAddToPlaylistViewController alloc] initWithTrack:track]); }
- (void)presentEditTrack:(AMTrack *)track { AMPresentSheet([[AMEditTrackViewController alloc] initWithTrack:track]); }

@end
