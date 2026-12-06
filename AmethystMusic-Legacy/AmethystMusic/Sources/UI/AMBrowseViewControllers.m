#import "AMBrowseViewControllers.h"
#import "AMMainTabController.h"
#import "AMSheets.h"

#pragma mark - Home carousel

/// One 140 pt card: cover (tap plays), "…" menu, title and artist.
@interface AMHomeCard : UIView
@property (nonatomic, strong) AMTrack *track;
@property (nonatomic, weak) UIViewController *host;
- (void)setTrack:(AMTrack *)track theme:(AMTheme *)theme;
- (void)setPlaceholderWithTheme:(AMTheme *)theme;
@end

@implementation AMHomeCard {
    AMCoverView *_cover;
    UIButton *_more;
    UILabel *_title, *_artist;
    UIView *_ph1, *_ph2;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _cover = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, 140, 140)];
        _cover.layer.cornerRadius = 12;
        _cover.clipsToBounds = YES;
        _cover.placeholderIcon = @"note_big";
        _cover.userInteractionEnabled = YES;
        [_cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(play)]];
        [_cover addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)]];
        [self addSubview:_cover];
        _more = [UIButton buttonWithType:UIButtonTypeCustom];
        _more.frame = CGRectMake(140 - 34, 6, 28, 28);
        _more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        _more.layer.cornerRadius = 14;
        _more.tintColor = [UIColor whiteColor];
        [_more setImage:AMIcon(@"ellipsis") forState:UIControlStateNormal];
        _more.accessibilityLabel = AMTr(@"more_options");
        [_more addTarget:self action:@selector(menu) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_more];
        _title = AMMakeLabel(AMFont(15, AMWeightBold), [UIColor whiteColor], 1);
        _title.frame = CGRectMake(0, 148, 140, 19);
        [self addSubview:_title];
        _artist = AMMakeLabel(AMFont(12, AMWeightRegular), [UIColor grayColor], 1);
        _artist.frame = CGRectMake(0, 168, 140, 16);
        _artist.userInteractionEnabled = YES;
        [_artist addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artistTapped)]];
        [self addSubview:_artist];
        _ph1 = [[UIView alloc] initWithFrame:CGRectMake(0, 150, 112, 14)];
        _ph2 = [[UIView alloc] initWithFrame:CGRectMake(0, 170, 70, 12)];
        _ph1.layer.cornerRadius = _ph2.layer.cornerRadius = 4;
        [self addSubview:_ph1];
        [self addSubview:_ph2];
    }
    return self;
}

- (void)setTrack:(AMTrack *)track theme:(AMTheme *)theme {
    AMAppModel *m = [AMAppModel shared];
    _track = track;
    [_cover.layer removeAllAnimations];
    _cover.alpha = 1;
    [_cover applyTheme];
    _cover.url = [m coverURL:track];
    _more.hidden = NO;
    _title.hidden = _artist.hidden = NO;
    _ph1.hidden = _ph2.hidden = YES;
    _title.text = track.title;
    _title.textColor = theme.text;
    _artist.text = AMJoinedArtists(track.artist);
    _artist.textColor = m.artistLinksEnabled ? theme.accent : theme.textMuted;
    self.isAccessibilityElement = NO;
    _cover.isAccessibilityElement = YES;
    _cover.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", track.title, _artist.text];
    _cover.accessibilityTraits = UIAccessibilityTraitButton;
}

- (void)setPlaceholderWithTheme:(AMTheme *)theme {
    _track = nil;
    _cover.url = nil;
    _cover.imageView.image = nil;
    _cover.backgroundColor = [theme.border colorWithAlphaComponent:0.8];
    _more.hidden = YES;
    _title.hidden = _artist.hidden = YES;
    _ph1.hidden = _ph2.hidden = NO;
    _ph1.backgroundColor = _ph2.backgroundColor = _cover.backgroundColor;
    for (UIView *v in @[_cover, _ph1, _ph2]) {
        v.alpha = 1;
        [UIView animateWithDuration:0.7 delay:0 options:UIViewAnimationOptionRepeat | UIViewAnimationOptionAutoreverse | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ v.alpha = 0.45; } completion:nil];
    }
}

- (void)play { if (_track) [[AMAppModel shared] playTrack:_track browsingList:nil]; }
- (void)menu { if (_track && self.host) AMShowTrackMenu(self.host, _track, _more, YES, YES, nil); }
- (void)longPress:(UILongPressGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateBegan) [self menu]; }
- (void)artistTapped {
    if (_track && self.host && [AMAppModel shared].artistLinksEnabled) AMOpenArtistField(self.host, _track.artist, _artist);
}
@end

@interface AMCarouselCell : UITableViewCell
@property (nonatomic, strong, readonly) UIScrollView *scroll;
@property (nonatomic, strong, readonly) UILabel *header;
- (void)setTracks:(NSArray<AMTrack *> *)tracks loading:(BOOL)loading theme:(AMTheme *)theme host:(UIViewController *)host;
@end

@implementation AMCarouselCell {
    NSMutableArray<AMHomeCard *> *_cards;
    NSArray *_shown;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        _header = AMMakeLabel(AMFont(22, AMWeightBold), [UIColor whiteColor], 1);
        _header.accessibilityTraits = UIAccessibilityTraitHeader;
        [self.contentView addSubview:_header];
        _scroll = [UIScrollView new];
        _scroll.showsHorizontalScrollIndicator = NO;
        _scroll.scrollsToTop = NO;
        _scroll.decelerationRate = UIScrollViewDecelerationRateFast;
        [self.contentView addSubview:_scroll];
        _cards = [NSMutableArray array];
    }
    return self;
}

- (void)setTracks:(NSArray<AMTrack *> *)tracks loading:(BOOL)loading theme:(AMTheme *)theme host:(UIViewController *)host {
    BOOL placeholders = tracks.count == 0;
    NSUInteger n = placeholders ? 6 : tracks.count;
    BOOL sameList = !placeholders && [_shown isEqualToArray:tracks];
    while (_cards.count < n) {
        AMHomeCard *c = [[AMHomeCard alloc] initWithFrame:CGRectMake(0, 0, 140, 186)];
        [_scroll addSubview:c];
        [_cards addObject:c];
    }
    for (NSUInteger i = 0; i < _cards.count; i++) {
        AMHomeCard *c = _cards[i];
        c.hidden = i >= n;
        if (i >= n) continue;
        c.host = host;
        c.frame = CGRectMake(16 + i * 152, 0, 140, 186);
        if (placeholders) [c setPlaceholderWithTheme:theme];
        else [c setTrack:tracks[i] theme:theme];
    }
    _shown = placeholders ? nil : [tracks copy];
    _scroll.contentSize = CGSizeMake(16 + n * 152 - 12 + 16, 186);
    if (!sameList) _scroll.contentOffset = CGPointZero;
    _header.textColor = theme.text;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    _header.frame = CGRectMake(20, 16, w - 40, 28);
    _scroll.frame = CGRectMake(0, 56, w, 190);
}
@end

#pragma mark - Home

@implementation AMHomeViewController

- (instancetype)init {
    if ((self = [super initGrouped:NO])) {
        self.showsSearch = YES;
        self.refreshable = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    AMInstallHeaderItems(self, YES);
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.title = m.siteName;
    if (m.isSearching) {
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
        return [self resultSectionsWithTracks:m.filteredTracks artists:m.filteredArtists albums:m.filteredAlbums
                                    playlists:m.filteredPlaylists browsingList:nil showEmpty:YES];
    }
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    AMSection *s = [AMSection title:nil];
    NSArray *rows = @[@[@"home_for_you", m.homeRecommended], @[@"home_popular", m.homePopular], @[@"home_hidden_gems", m.homeHiddenGems]];
    __weak AMHomeViewController *weakSelf = self;
    for (NSArray *r in rows) {
        NSArray *tracks = r[1];
        if (!tracks.count && !m.isLoading) continue;
        NSString *title = AMTr(r[0]);
        BOOL loading = m.isLoading;
        AMRow *row = [AMRow reuse:@"AMCarouselCell" height:262 configure:^(AMCarouselCell *c) {
            c.header.text = title;
            [c setTracks:tracks loading:loading theme:[weakSelf currentTheme] host:weakSelf];
        } select:nil];
        [s.rows addObject:row];
    }
    return @[s];
}

@end

#pragma mark - Library

@implementation AMLibraryViewController {
    UIActivityIndicatorView *_spinner;
}

- (instancetype)init {
    if ((self = [super initGrouped:NO])) {
        self.showsSearch = YES;
        self.refreshable = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    _spinner.hidesWhenStopped = YES;
    [self.view addSubview:_spinner];
    AMInstallHeaderItems(self, YES);
    [self reload];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _spinner.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.title = m.siteName;
    _spinner.color = [self currentTheme].textMuted;
    if (m.isLoading && !m.tracks.count) [_spinner startAnimating]; else [_spinner stopAnimating];
    NSArray *list = m.filteredTracks;
    if (m.isLoading && !m.tracks.count) return @[];
    return [self resultSectionsWithTracks:list artists:m.filteredArtists albums:m.filteredAlbums playlists:m.filteredPlaylists
                             browsingList:m.isSearching ? nil : list showEmpty:YES];
}

@end

#pragma mark - Offline

@implementation AMOfflineViewController

- (instancetype)init {
    if ((self = [super initGrouped:NO])) {
        self.showsSearch = YES;
        self.includePlaylistScope = NO;
        self.refreshable = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMInstallHeaderItems(self, NO);
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.title = m.offlineOnlyMode ? AMTr(@"tab_offline") : m.siteName;
    NSArray *list = m.filteredOfflineTracks;
    return [self resultSectionsWithTracks:list artists:m.filteredOfflineArtists albums:m.filteredOfflineAlbums playlists:@[]
                             browsingList:m.isSearching ? nil : list showEmpty:YES];
}

/// Pull to refresh re-checks the connection, like Android's offline screen.
- (void)refreshPulled:(void (^)(void))done {
    AMAppModel *m = [AMAppModel shared];
    [m recheckConnection];
    __block void (^poll)(void);
    __block int tries = 0;
    void (^p)(void) = ^{
        if (m.isCheckingConnection && tries++ < 100) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
        } else {
            done();
            poll = nil;
        }
    };
    poll = p;
    p();
}

@end

#pragma mark - Playlists

@interface AMPlaylistCard : UIView
@property (nonatomic, strong) AMPlaylist *playlist;
@property (nonatomic, weak) UIViewController *host;
- (void)setPlaylist:(AMPlaylist *)playlist theme:(AMTheme *)theme;
+ (CGFloat)heightForWidth:(CGFloat)w;
@end

@implementation AMPlaylistCard {
    AMMosaicView *_mosaic;
    UILabel *_name, *_count;
    UIImageView *_lock;
}

+ (CGFloat)heightForWidth:(CGFloat)w { return 8 + (w - 16) + 8 + 19 + 2 + 16 + 8; }

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _mosaic = [AMMosaicView new];
        _mosaic.layer.cornerRadius = 12;
        _mosaic.clipsToBounds = YES;
        [self addSubview:_mosaic];
        _name = AMMakeLabel(AMFont(15, AMWeightBold), [UIColor whiteColor], 1);
        _count = AMMakeLabel(AMFont(12, AMWeightRegular), [UIColor grayColor], 1);
        [self addSubview:_name];
        [self addSubview:_count];
        _lock = [[UIImageView alloc] initWithImage:AMIcon(@"lock")];
        _lock.isAccessibilityElement = YES;
        _lock.accessibilityLabel = AMTr(@"private_playlist");
        [self addSubview:_lock];
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(open)]];
        [self addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)]];
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)setPlaylist:(AMPlaylist *)playlist theme:(AMTheme *)theme {
    AMAppModel *m = [AMAppModel shared];
    _playlist = playlist;
    _mosaic.backgroundColor = theme.panel;
    [_mosaic setCovers:[m playlistCovers:playlist limit:4]];
    _name.text = playlist.name;
    _name.textColor = theme.text;
    _count.text = AMTracksCount(playlist.songIds.count);
    _count.textColor = theme.textMuted;
    _lock.hidden = playlist.isPublic;
    _lock.tintColor = theme.textMuted;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@%@", playlist.name, _count.text,
                               playlist.isPublic ? @"" : [@", " stringByAppendingString:AMTr(@"private_playlist")]];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, s = w - 16;
    _mosaic.frame = CGRectMake(8, 8, s, s);
    CGFloat y = 8 + s + 8;
    CGFloat lockW = _lock.hidden ? 0 : 16;
    _name.frame = CGRectMake(8, y, s - lockW, 19);
    _count.frame = CGRectMake(8, y + 21, s - lockW, 16);
    _lock.frame = CGRectMake(w - 8 - 12, y + 2, 12, 14);
    _lock.contentMode = UIViewContentModeScaleAspectFit;
}

- (void)open { if (_playlist) [[AMAppModel shared] openPlaylist:_playlist]; }

- (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !_playlist || !self.host) return;
    AMAppModel *m = [AMAppModel shared];
    if (![m canEditPlaylist:_playlist]) return;
    AMPlaylist *p = _playlist;
    UIViewController *host = self.host;
    [AMAlert showSheetFrom:host title:p.name message:nil buttons:@[
        [AMAlertButton destructive:AMTr(@"delete_playlist") handler:^{
            [AMAlert showAlertFrom:host title:AMTr(@"delete_playlist") message:p.name buttons:@[
                [AMAlertButton cancel:AMTr(@"cancel") handler:nil],
                [AMAlertButton destructive:AMTr(@"delete_playlist") handler:^{ [m deletePlaylist:p]; }]]];
        }],
        [AMAlertButton cancel:AMTr(@"cancel") handler:nil]] sourceView:self];
}
@end

@interface AMPlaylistPairCell : UITableViewCell
@property (nonatomic, strong, readonly) AMPlaylistCard *left, *right;
@end

@implementation AMPlaylistPairCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        _left = [AMPlaylistCard new];
        _right = [AMPlaylistCard new];
        [self.contentView addSubview:_left];
        [self.contentView addSubview:_right];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = (self.contentView.bounds.size.width - 24 - 4) / 2, h = self.contentView.bounds.size.height;
    _left.frame = CGRectMake(12, 0, w, h - 4);
    _right.frame = CGRectMake(12 + w + 4, 0, w, h - 4);
}
@end

@implementation AMPlaylistsViewController

- (instancetype)init {
    if ((self = [super initGrouped:NO])) {
        self.showsSearch = YES;
        self.refreshable = YES;
    }
    return self;
}

- (void)viewDidLoad {
    UIBarButtonItem *plus = AMIconButton(@"plus", self, @selector(create));
    plus.tag = 77;
    plus.accessibilityLabel = AMTr(@"create_playlist");
    self.navigationItem.rightBarButtonItems = @[plus];
    [super viewDidLoad];
    AMInstallHeaderItems(self, NO);
}

- (void)create {
    AMPresentSheet([AMCreatePlaylistViewController new]);
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    self.navigationItem.title = m.siteName;
    if (m.isSearching) {
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
        return [self resultSectionsWithTracks:m.filteredTracks artists:m.filteredArtists albums:m.filteredAlbums
                                    playlists:m.filteredPlaylists browsingList:nil showEmpty:YES];
    }
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    AMSection *s = [AMSection title:nil];
    NSArray *lists = m.playlists;
    if (!lists.count) {
        AMRow *r = [self messageRow:AMTr(@"no_playlists")];
        r.height = 200;
        [s.rows addObject:r];
        return @[s];
    }
    CGFloat cardW = (MAX(320, self.view.bounds.size.width) - 24 - 4) / 2;
    CGFloat h = [AMPlaylistCard heightForWidth:cardW] + 4;
    __weak AMPlaylistsViewController *weakSelf = self;
    for (NSUInteger i = 0; i < lists.count; i += 2) {
        AMPlaylist *a = lists[i];
        AMPlaylist *b = i + 1 < lists.count ? lists[i + 1] : nil;
        [s.rows addObject:[AMRow reuse:@"AMPlaylistPairCell" height:h configure:^(AMPlaylistPairCell *c) {
            AMTheme *t = [weakSelf currentTheme];
            c.left.host = c.right.host = weakSelf;
            [c.left setPlaylist:a theme:t];
            c.right.hidden = b == nil;
            if (b) [c.right setPlaylist:b theme:t];
        } select:nil]];
    }
    return @[s];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    dispatch_async(dispatch_get_main_queue(), ^{ [self reload]; });
}

/// iOS 7 has no -viewWillTransitionToSize:.
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from {
    [super didRotateFromInterfaceOrientation:from];
    [self reload];
}

@end
