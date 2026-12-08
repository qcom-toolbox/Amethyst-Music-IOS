#import "AMMainTabController.h"
#import "AMNative.h"
#import "AMForms.h"
#import "AMBrowse.h"
#import "AMDetail.h"
#import "AMSettings.h"
#import "AMNowPlaying.h"

static __weak AMMainTabController *gTabs;

void AMOpenNowPlaying(void) {
    AMMainTabController *tabs = gTabs;
    if (!tabs || ![AMAppModel shared].player.currentTrack) return;
    if (tabs.presentedViewController) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[AMNowPlayingViewController new]];
    [tabs presentViewController:nav animated:YES completion:nil];
}

const CGFloat AMMiniPlayerHeight = 48;

BOOL AMMiniPlayerShown(void) {
    AMMainTabController *tabs = gTabs;
    return tabs && [AMAppModel shared].player.currentTrack != nil && !tabs.tabBar.hidden;
}

#pragma mark - Mini player

/// The bar above the tab bar while a track is loaded: cover, title, artist, play/pause, next.
/// Its background is a stock UIToolbar on iOS 7–10, so it gets the same translucent blur as the
/// tab bar under it (newer iOS draws toolbars without a background, so a plain bar is used there).
@interface AMMiniPlayer : UIView
- (void)refresh;
@end

@implementation AMMiniPlayer {
    UIImageView *_cover;
    UILabel *_title, *_artist;
    UIButton *_play, *_next;
    UIView *_backdrop, *_hairline;
    NSURL *_coverURL;
}

static UIButton *AMMiniButton(NSString *icon, NSString *fallback, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *img = AMIcon(icon);
    if (img) [b setImage:img forState:UIControlStateNormal];
    else [b setTitle:fallback forState:UIControlStateNormal];
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        BOOL modern = [UIView instancesRespondToSelector:NSSelectorFromString(@"safeAreaInsets")]; // iOS 11+
        if (modern) {
            _backdrop = [UIView new];
            _backdrop.backgroundColor = [UIColor colorWithWhite:0.97 alpha:0.97];
        } else {
            _backdrop = [UIToolbar new];
        }
        _backdrop.userInteractionEnabled = NO;
        [self addSubview:_backdrop];
        _hairline = [UIView new];
        _hairline.backgroundColor = [UIColor colorWithWhite:0 alpha:0.2];
        [self addSubview:_hairline];
        _cover = [UIImageView new];
        _cover.contentMode = UIViewContentModeScaleAspectFill;
        _cover.clipsToBounds = YES;
        _cover.layer.cornerRadius = 4;
        _cover.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.2];
        _title = [UILabel new];
        _title.font = [UIFont boldSystemFontOfSize:15];
        _artist = [UILabel new];
        _artist.font = [UIFont systemFontOfSize:13];
        _artist.textColor = [UIColor grayColor];
        for (UILabel *l in @[_title, _artist]) {
            l.backgroundColor = [UIColor clearColor];
            l.adjustsFontSizeToFitWidth = YES;
            l.minimumScaleFactor = 0.85;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
        }
        _play = AMMiniButton(@"play", @"▶", self, @selector(playTapped));
        _next = AMMiniButton(@"next_small", @"⏭", self, @selector(nextTapped));
        _next.accessibilityLabel = AMTr(@"next");
        for (UIView *v in @[_cover, _title, _artist, _play, _next]) [self addSubview:v];
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(open)]];
        UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(open)];
        up.direction = UISwipeGestureRecognizerDirectionUp;
        [self addGestureRecognizer:up];
        self.isAccessibilityElement = NO;
    }
    return self;
}

- (void)open { AMOpenNowPlaying(); }
- (void)playTapped { [[AMAppModel shared].player togglePlayPause]; }
- (void)nextTapped { [[AMAppModel shared].player next]; }

- (void)refresh {
    AMAppModel *m = [AMAppModel shared];
    AMPlayer *p = m.player;
    AMTrack *t = p.currentTrack;
    if (!t) return;
    _title.text = t.title;
    _artist.text = AMJoinedArtists(t.artist);
    UIImage *icon = AMIcon(p.isPlaying ? @"pause" : @"play");
    if (icon) [_play setImage:icon forState:UIControlStateNormal];
    else [_play setTitle:p.isPlaying ? @"❚❚" : @"▶" forState:UIControlStateNormal];
    _play.accessibilityLabel = AMTr(p.isPlaying ? @"pause" : @"play");
    NSURL *url = [m coverURL:t];
    if (![url isEqual:_coverURL]) {
        _coverURL = url;
        _cover.image = url ? [[AMImageLoader shared] cachedImageForURL:url] : nil;
        if (url && !_cover.image) {
            __weak AMMiniPlayer *weakSelf = self;
            [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
                AMMiniPlayer *s = weakSelf;
                if (s && image && [url isEqual:s->_coverURL]) s->_cover.image = image;
            }];
        }
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _backdrop.frame = self.bounds;
    _hairline.frame = CGRectMake(0, 0, w, 1.0 / [UIScreen mainScreen].scale);
    CGFloat side = 36;
    _cover.frame = CGRectMake(10, (h - side) / 2, side, side);
    _next.frame = CGRectMake(w - 4 - 44, 0, 44, h);
    _play.frame = CGRectMake(w - 4 - 88, 0, 44, h);
    CGFloat tx = 10 + side + 10, tw = w - 4 - 88 - 4 - tx;
    _title.frame = CGRectMake(tx, h / 2 - 18, tw, 19);
    _artist.frame = CGRectMake(tx, h / 2 + 1, tw, 16);
}

@end

@interface AMMainTabController () <UITabBarControllerDelegate>
@end

@implementation AMMainTabController {
    NSArray<NSNumber *> *_tabs;
    AMTab _pendingTab;
    BOOL _hasPending;
    AMMiniPlayer *_mini;
}

- (instancetype)init {
    if ((self = [super init])) {
        AMAppModel *m = [AMAppModel shared];
        m.router = self;
        gTabs = self;
        NSMutableArray *vcs = [NSMutableArray array];
        NSMutableArray *tabs = [NSMutableArray array];
        void (^add)(AMTab, UIViewController *, NSString *, NSString *) = ^(AMTab tab, UIViewController *root, NSString *titleKey, NSString *icon) {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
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
    _mini = [[AMMiniPlayer alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, AMMiniPlayerHeight)];
    [self.view addSubview:_mini];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerChanged)
                                                 name:AMPlayerDidChangeNotification object:nil];
    [self playerChanged];
    if (_hasPending) { _hasPending = NO; [self selectTab:_pendingTab]; }
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)playerChanged {
    [_mini refresh];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bar = self.tabBar.frame;
    _mini.frame = CGRectMake(0, bar.origin.y - AMMiniPlayerHeight, self.view.bounds.size.width, AMMiniPlayerHeight);
    _mini.hidden = !AMMiniPlayerShown();
    [self.view bringSubviewToFront:_mini];
    [self.view bringSubviewToFront:self.tabBar];
}

- (UIViewController *)childViewControllerForStatusBarStyle { return self.selectedViewController; }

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

/// Re-selecting the current tab pops it to its root and clears the search.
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
    if (self.presentedViewController) {
        // Opened from the player (artist / album): close it first, then push.
        [self dismissViewControllerAnimated:YES completion:^{ [[self currentNav] pushViewController:vc animated:YES]; }];
        return;
    }
    [[self currentNav] pushViewController:vc animated:YES];
}

- (void)dismissFullPlayer {
    [AMAppModel shared].showLyrics = NO;
    if (self.presentedViewController) [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)presentAddToPlaylist:(AMTrack *)track { AMPresentSheet([[AMAddToPlaylistViewController alloc] initWithTrack:track]); }
- (void)presentEditTrack:(AMTrack *)track { AMPresentSheet(AMMakeEditTrackViewController(track)); }

@end
