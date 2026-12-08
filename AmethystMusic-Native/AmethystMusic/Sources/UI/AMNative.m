#import "AMNative.h"
#import <objc/runtime.h>


UIColor *AMNativeTint(void) { return [UIColor colorWithRed:0.56 green:0.27 blue:0.85 alpha:1]; }

const CGFloat AMThumbSize = 44;

BOOL AMIsShortScreen(void) {
    CGSize s = [UIScreen mainScreen].bounds.size;
    return MAX(s.width, s.height) < 500;
}

NSString *AMGenreLabel(NSString *genre) {
    return (!genre.length || [genre isEqualToString:AMUntaggedGenre]) ? AMTr(@"genre_other") : genre;
}

#pragma mark - Thumbnails

/// Small pre-scaled covers for rows: drawing a 44 pt image instead of a 600 px one keeps
/// scrolling smooth on A5/A6 devices.
static NSCache *AMThumbCache(void) {
    static NSCache *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 300; });
    return c;
}

static UIImage *AMPlaceholder(BOOL round) {
    static UIImage *square, *circle;
    UIImage *__strong *slot = round ? &circle : &square;
    if (!*slot) {
        CGFloat s = AMThumbSize;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, 0);
        UIBezierPath *p = round ? [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, s, s)]
                                : [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s, s) cornerRadius:4];
        [[UIColor colorWithWhite:0.9 alpha:1] setFill];
        [p fill];
        UIImage *note = AMIcon(round ? @"person" : @"note_big");
        if (note) {
            CGFloat n = s * 0.5;
            [[UIColor colorWithWhite:0.65 alpha:1] set];
            [note drawInRect:CGRectMake((s - n) / 2, (s - n) / 2, n, n)];
        }
        *slot = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    return *slot;
}

UIImage *AMScaledThumb(UIImage *image, BOOL round, CGFloat screenScale) {
    CGFloat s = AMThumbSize;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, screenScale);
    UIBezierPath *p = round ? [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, s, s)]
                            : [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s, s) cornerRadius:4];
    [p addClip];
    CGSize is = image.size;
    CGFloat k = MAX(s / MAX(is.width, 1), s / MAX(is.height, 1)); // aspect fill
    CGSize d = CGSizeMake(is.width * k, is.height * k);
    [image drawInRect:CGRectMake((s - d.width) / 2, (s - d.height) / 2, d.width, d.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

static char kThumbURLKey;

void AMSetThumbnail(UITableViewCell *cell, NSURL *url, BOOL round) {
    NSString *key = url ? [NSString stringWithFormat:@"%d|%@", round, url.absoluteString] : nil;
    objc_setAssociatedObject(cell, &kThumbURLKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UIImage *thumb = key ? [AMThumbCache() objectForKey:key] : nil;
    cell.imageView.image = thumb ?: AMPlaceholder(round);
    if (thumb || !url) return;
    CGFloat scale = [UIScreen mainScreen].scale;
    __weak UITableViewCell *weakCell = cell;
    [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
        if (!image) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            UIImage *t = AMScaledThumb(image, round, scale);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!t) return;
                [AMThumbCache() setObject:t forKey:key];
                UITableViewCell *c = weakCell;
                if (c && [objc_getAssociatedObject(c, &kThumbURLKey) isEqual:key]) c.imageView.image = t;
            });
        });
    }];
}

#pragma mark - Base table controller

@implementation AMTableController {
    BOOL _reloadPending;
    CGFloat _miniInset; // bottom space added for the mini player
}

- (instancetype)initWithStyle:(UITableViewStyle)style {
    if ((self = [super initWithStyle:style])) {
        _observesPlayer = YES;
        _showsNowPlaying = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(setNeedsReload) name:AMModelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(playerChanged) name:AMPlayerDidChangeNotification object:nil];
    [self rebuild];
    [self updateNowPlayingButton];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateNowPlayingButton];
    [self updateMiniPlayerInset];
    if (_reloadPending) { _reloadPending = NO; [self rebuild]; [self.tableView reloadData]; }
}

- (void)rebuild {}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMiniPlayerInset];
}

/// Adds (or removes) the mini player's height to the bottom inset. UIKit only ever shifts the
/// insets by the change of the bars' size, so the extra space survives its own adjustments.
- (void)updateMiniPlayerInset {
    if (!self.isViewLoaded) return;
    CGFloat want = (self.tabBarController && AMMiniPlayerShown()) ? AMMiniPlayerHeight : 0;
    if (want == _miniInset) return;
    CGFloat delta = want - _miniInset;
    _miniInset = want;
    UIEdgeInsets i = self.tableView.contentInset, si = self.tableView.scrollIndicatorInsets;
    i.bottom += delta; si.bottom += delta;
    self.tableView.contentInset = i;
    self.tableView.scrollIndicatorInsets = si;
}

- (void)playerChanged {
    [self updateMiniPlayerInset];
    [self updateNowPlayingButton];
    if (_observesPlayer) [self setNeedsReload];
}

- (void)setNeedsReload {
    if (!self.isViewLoaded) return;
    // Off-screen lists reload when they come back: saves work on slow devices.
    if (!self.view.window) { _reloadPending = YES; return; }
    if (_reloadPending) return;
    _reloadPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_reloadPending) return;
        self->_reloadPending = NO;
        [self rebuild];
        [self.tableView reloadData];
    });
}

- (void)updateNowPlayingButton {
    // Inside the tabs the mini player opens the player; the button stays for sheets shown on top.
    if (!_showsNowPlaying || self.tabBarController) return;
    BOOL has = [AMAppModel shared].player.currentTrack != nil;
    NSMutableArray *items = [NSMutableArray array];
    UIBarButtonItem *existing = nil;
    for (UIBarButtonItem *i in self.navigationItem.rightBarButtonItems ?: @[]) {
        if (i.tag == 4242) existing = i; else [items addObject:i];
    }
    if (has == (existing != nil)) return;
    if (has) {
        // Rightmost, like the iOS 7 Music app; an icon so it fits beside a screen's own buttons.
        UIImage *icon = AMIcon(@"waveform");
        UIBarButtonItem *b = icon ? [[UIBarButtonItem alloc] initWithImage:icon style:UIBarButtonItemStylePlain target:self action:@selector(openNowPlaying)]
                                  : [[UIBarButtonItem alloc] initWithTitle:AMTr(@"now_playing_short") style:UIBarButtonItemStylePlain target:self action:@selector(openNowPlaying)];
        b.tag = 4242;
        b.accessibilityLabel = AMTr(@"now_playing_short");
        [items insertObject:b atIndex:0];
    }
    [self.navigationItem setRightBarButtonItems:items animated:NO];
}

/// Subclasses set their own right buttons through this so the Now Playing button is kept.
- (void)setOwnRightItems:(NSArray<UIBarButtonItem *> *)own {
    UIBarButtonItem *np = nil;
    for (UIBarButtonItem *i in self.navigationItem.rightBarButtonItems ?: @[]) if (i.tag == 4242) np = i;
    NSMutableArray *items = [NSMutableArray array];
    if (np) [items addObject:np];
    [items addObjectsFromArray:own];
    [self.navigationItem setRightBarButtonItems:items animated:NO];
}

- (void)openNowPlaying { AMOpenNowPlaying(); }

@end

#pragma mark - Cells

@implementation AMTrackCell {
    UIButton *_more;
    UIProgressView *_progress;
    UIImageView *_downloaded;
}

+ (CGFloat)height { return 60; }

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier])) {
        self.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        self.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.detailTextLabel.textColor = [UIColor grayColor];
        _more = [UIButton buttonWithType:UIButtonTypeSystem];
        [_more setImage:AMIcon(@"ellipsis") forState:UIControlStateNormal];
        if (![_more imageForState:UIControlStateNormal]) [_more setTitle:@"•••" forState:UIControlStateNormal];
        _more.frame = CGRectMake(0, 0, 44, 44);
        _more.accessibilityLabel = AMTr(@"more_options");
        [_more addTarget:self action:@selector(moreTapped) forControlEvents:UIControlEventTouchUpInside];
        self.accessoryView = _more;
        _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _progress.hidden = YES;
        [self.contentView addSubview:_progress];
        _downloaded = [[UIImageView alloc] initWithImage:AMIcon(@"check_circle")];
        _downloaded.frame = CGRectMake(0, 0, 12, 12);
        _downloaded.hidden = YES;
        [self.contentView addSubview:_downloaded];
    }
    return self;
}

- (void)moreTapped { if (self.onMore) self.onMore(_more); }

- (void)setTrack:(AMTrack *)track {
    AMAppModel *m = [AMAppModel shared];
    self.textLabel.text = track.title;
    self.detailTextLabel.text = AMJoinedArtists(track.artist);
    BOOL playing = m.player.currentTrack.trackId == track.trackId && m.player.currentTrack != nil;
    self.textLabel.textColor = playing ? AMNativeTint() : [UIColor darkTextColor];
    AMSetThumbnail(self, [m coverURL:track], NO);
    NSNumber *progress = m.downloadProgress[@(track.trackId)];
    BOOL downloading = [m.downloadingIds containsObject:@(track.trackId)];
    _progress.hidden = !downloading;
    _progress.progress = progress.floatValue;
    _downloaded.hidden = m.offlineOnlyMode || ![m.downloadedIds containsObject:@(track.trackId)];
    _downloaded.tintColor = AMNativeTint();
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect t = self.textLabel.frame, d = self.detailTextLabel.frame;
    if (!_downloaded.hidden) {
        _downloaded.frame = CGRectMake(d.origin.x, CGRectGetMidY(d) - 6, 12, 12);
        d.origin.x += 16;
        d.size.width = MAX(0, d.size.width - 16);
        self.detailTextLabel.frame = d;
    }
    _progress.frame = CGRectMake(t.origin.x, self.contentView.bounds.size.height - 6, MAX(0, self.contentView.bounds.size.width - t.origin.x - 8), 2);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onMore = nil;
}

@end

@implementation AMSubtitleCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier])) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        self.detailTextLabel.textColor = [UIColor grayColor];
    }
    return self;
}
@end

#pragma mark - Menus

NSString *AMJoinedArtists(NSString *artistField) {
    NSString *lang = [AMAppModel shared].currentLangCode;
    NSArray *names = AMSplitArtistNames(AMFixEntities(artistField ?: @"", lang));
    if (!names.count) return artistField ?: @"";
    return [names componentsJoinedByString:[NSString stringWithFormat:@" %@ ", AMAndWord(lang)]];
}

void AMOpenArtistField(UIViewController *vc, NSString *artistField, UIView *source) {
    AMAppModel *m = [AMAppModel shared];
    NSArray *names = AMSplitArtistNames(AMFixEntities(artistField ?: @"", m.currentLangCode));
    if (names.count == 1) { [m openArtist:names[0]]; return; }
    if (!names.count) return;
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *n in names) [buttons addObject:[AMAlertButton title:n handler:^{ [m openArtist:n]; }]];
    [buttons addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:nil message:nil buttons:buttons sourceView:source];
}

void AMShowTrackMenu(UIViewController *vc, AMTrack *track, UIView *source, void (^removeFromPlaylist)(void)) {
    AMAppModel *m = [AMAppModel shared];
    NSMutableArray *b = [NSMutableArray array];
    [b addObject:[AMAlertButton title:AMTr(@"play_next") handler:^{ [m playNext:track]; }]];
    [b addObject:[AMAlertButton title:AMTr(@"add_to_queue") handler:^{ [m addToQueue:track]; }]];
    if (!m.offlineOnlyMode) [b addObject:[AMAlertButton title:AMTr(@"add_to_playlist") handler:^{ [m.router presentAddToPlaylist:track]; }]];
    if (m.artistLinksEnabled) {
        [b addObject:[AMAlertButton title:AMTr(@"go_to_artist") handler:^{ AMOpenArtistField(vc, track.artist, source); }]];
        if (track.album.length) [b addObject:[AMAlertButton title:AMTr(@"go_to_album") handler:^{ [m openAlbum:track.album]; }]];
    }
    if (removeFromPlaylist) [b addObject:[AMAlertButton destructive:AMTr(@"remove_from_playlist") handler:removeFromPlaylist]];
    if (m.adminModeEnabled && m.isAdmin && !m.offlineOnlyMode) {
        [b addObject:[AMAlertButton title:AMTr(@"edit_metadata") handler:^{ [m.router presentEditTrack:track]; }]];
    }
    if ([m.downloadedIds containsObject:@(track.trackId)]) {
        [b addObject:[AMAlertButton destructive:AMTr(@"remove_download") handler:^{ [m removeDownload:track]; }]];
    } else if (![m.downloadingIds containsObject:@(track.trackId)] && !m.offlineOnlyMode) {
        [b addObject:[AMAlertButton title:AMTr(@"download") handler:^{ [m downloadTrack:track]; }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:track.title message:AMJoinedArtists(track.artist) buttons:b sourceView:source];
}

void AMPresentSheet(UIViewController *root) {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    UIViewController *top = AMTopViewController();
    [top presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Headers

UIView *AMCoverHeader(NSURL *cover, NSString *title, NSString *subtitle, BOOL round, CGFloat width) {
    CGFloat side = AMIsShortScreen() ? 120 : 160;
    UIFont *tf = [UIFont boldSystemFontOfSize:AMIsShortScreen() ? 18 : 20];
    UIFont *sf = [UIFont systemFontOfSize:14];
    CGFloat textW = width - 32;
    CGFloat th = ceil([title boundingRectWithSize:CGSizeMake(textW, 60) options:NSStringDrawingUsesLineFragmentOrigin
                                       attributes:@{NSFontAttributeName: tf} context:nil].size.height);
    CGFloat sh = subtitle.length ? ceil(sf.lineHeight) : 0;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 16 + side + 10 + th + (sh ? 4 + sh : 0) + 12)];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIImageView *img = [[UIImageView alloc] initWithFrame:CGRectMake((width - side) / 2, 16, side, side)];
    img.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    img.contentMode = UIViewContentModeScaleAspectFill;
    img.clipsToBounds = YES;
    img.layer.cornerRadius = round ? side / 2 : 6;
    img.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    img.image = AMIcon(round ? @"person" : @"note_big");
    img.tintColor = [UIColor colorWithWhite:0.65 alpha:1];
    if (cover) {
        img.contentMode = UIViewContentModeCenter;
        __weak UIImageView *weakImg = img;
        [[AMImageLoader shared] loadURL:cover done:^(UIImage *image) {
            if (!image) return;
            weakImg.contentMode = UIViewContentModeScaleAspectFill;
            weakImg.image = image;
        }];
    } else {
        img.contentMode = UIViewContentModeCenter;
    }
    [v addSubview:img];
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(16, CGRectGetMaxY(img.frame) + 10, textW, th)];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    t.font = tf;
    t.numberOfLines = 2;
    t.textAlignment = NSTextAlignmentCenter;
    t.text = title;
    [v addSubview:t];
    if (sh) {
        UILabel *s = [[UILabel alloc] initWithFrame:CGRectMake(16, CGRectGetMaxY(t.frame) + 4, textW, sh)];
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        s.font = sf;
        s.textColor = [UIColor grayColor];
        s.textAlignment = NSTextAlignmentCenter;
        s.text = subtitle;
        [v addSubview:s];
    }
    return v;
}

@interface AMBlockButton : UIButton
@property (nonatomic, copy) void (^action)(void);
@end
@implementation AMBlockButton
- (void)fire { if (self.action) self.action(); }
@end

static AMBlockButton *AMBarButton(NSString *title, NSString *icon, void (^action)(void)) {
    AMBlockButton *b = [AMBlockButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    UIImage *i = AMIcon(icon);
    if (i) {
        [b setImage:i forState:UIControlStateNormal];
        b.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
    }
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    b.layer.borderWidth = 1;
    b.layer.cornerRadius = 6;
    b.layer.borderColor = AMNativeTint().CGColor;
    b.action = action;
    [b addTarget:b action:@selector(fire) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

UIView *AMPlayShuffleBar(CGFloat width, void (^play)(void), void (^shuffle)(void)) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 52)];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    CGFloat w = (width - 16 * 2 - 12) / 2;
    AMBlockButton *p = AMBarButton(AMTr(@"play"), @"play_small", play);
    p.frame = CGRectMake(16, 8, w, 36);
    p.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleRightMargin;
    AMBlockButton *s = AMBarButton(AMTr(@"shuffle"), @"shuffle_small", shuffle);
    s.frame = CGRectMake(16 + w + 12, 8, w, 36);
    s.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin;
    [v addSubview:p];
    [v addSubview:s];
    return v;
}
