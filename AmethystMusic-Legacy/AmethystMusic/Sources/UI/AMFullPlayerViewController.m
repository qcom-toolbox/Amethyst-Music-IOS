#import "AMFullPlayerViewController.h"
#import "AMPlayer.h"
#import "AMSheets.h"
#import <MediaPlayer/MediaPlayer.h>

static AMTheme *AMPT(void) { return [AMAppModel shared].playerTheme; }

static UIButton *AMPlayerButton(NSString *icon, NSString *label, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setImage:AMIcon(icon) forState:UIControlStateNormal];
    b.accessibilityLabel = label;
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

#pragma mark - Seek bar

@interface AMSeekView : UIView
- (void)refresh;
@end

@implementation AMSeekView {
    UISlider *_slider;
    UILabel *_elapsed, *_total;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _slider = [UISlider new];
        _slider.accessibilityLabel = AMTr(@"seek");
        [_slider addTarget:self action:@selector(scrubbed) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(released) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self addSubview:_slider];
        _elapsed = AMMakeLabel(AMMonoDigitsFont(12), [UIColor grayColor], 1);
        _total = AMMakeLabel(AMMonoDigitsFont(12), [UIColor grayColor], 1);
        _total.textAlignment = NSTextAlignmentRight;
        [self addSubview:_elapsed];
        [self addSubview:_total];
    }
    return self;
}
- (void)scrubbed { _elapsed.text = AMFormatTime((NSInteger)_slider.value); }
- (void)released { [[AMAppModel shared].player seekTo:(NSInteger)_slider.value]; }
- (void)refresh {
    AMPlayer *p = [AMAppModel shared].player;
    AMTheme *t = AMPT();
    _slider.minimumTrackTintColor = t.accent;
    _slider.maximumTrackTintColor = [t.textMuted colorWithAlphaComponent:0.35];
    _slider.thumbTintColor = t.accent;
    _elapsed.textColor = _total.textColor = t.textMuted;
    _slider.maximumValue = MAX(1, p.durationMs);
    if (!_slider.tracking) {
        _slider.value = p.positionMs;
        _elapsed.text = AMFormatTime(p.positionMs);
    }
    _total.text = AMFormatTime(p.durationMs);
    _slider.accessibilityValue = [NSString stringWithFormat:@"%@ / %@", _elapsed.text, _total.text];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    _slider.frame = CGRectMake(0, 0, w, 34);
    _elapsed.frame = CGRectMake(0, 34, w / 2, 16);
    _total.frame = CGRectMake(w / 2, 34, w / 2, 16);
}
@end

#pragma mark - Transport

@interface AMTransportView : UIView
- (void)refresh;
@end

@implementation AMTransportView {
    UIButton *_shuffle, *_prev, *_play, *_next, *_loop;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _shuffle = AMPlayerButton(@"shuffle", AMTr(@"shuffle"), self, @selector(shuffleTapped));
        _prev = AMPlayerButton(@"previous", AMTr(@"previous"), self, @selector(prevTapped));
        _play = AMPlayerButton(@"play_big", AMTr(@"play"), self, @selector(playTapped));
        _play.layer.cornerRadius = 36;
        _next = AMPlayerButton(@"next", AMTr(@"next"), self, @selector(nextTapped));
        _loop = AMPlayerButton(@"repeat", AMTr(@"loop"), self, @selector(loopTapped));
        for (UIView *v in @[_shuffle, _prev, _play, _next, _loop]) [self addSubview:v];
    }
    return self;
}
- (AMPlayer *)player { return [AMAppModel shared].player; }
- (void)shuffleTapped { [[self player] toggleShuffle]; }
- (void)prevTapped { [[self player] previous]; }
- (void)playTapped { [[self player] togglePlayPause]; }
- (void)nextTapped { [[self player] next]; }
- (void)loopTapped { [[self player] toggleLoop]; }
- (void)refresh {
    AMPlayer *p = [self player];
    AMTheme *t = AMPT();
    _shuffle.tintColor = p.shuffle ? t.accent : t.textMuted;
    _shuffle.accessibilityTraits = UIAccessibilityTraitButton | (p.shuffle ? UIAccessibilityTraitSelected : 0);
    _prev.tintColor = _next.tintColor = t.text;
    [_play setImage:AMIcon(p.isPlaying ? @"pause_big" : @"play_big") forState:UIControlStateNormal];
    _play.accessibilityLabel = p.isPlaying ? AMTr(@"pause") : AMTr(@"play");
    _play.backgroundColor = t.accent;
    _play.tintColor = t.onAccent;
    [_loop setImage:AMIcon(p.loopMode == 2 ? @"repeat_one" : @"repeat") forState:UIControlStateNormal];
    _loop.tintColor = p.loopMode == 0 ? t.textMuted : t.accent;
    _loop.accessibilityTraits = UIAccessibilityTraitButton | (p.loopMode ? UIAccessibilityTraitSelected : 0);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, cy = h / 2;
    // The play button follows the height the player gives this view (72 pt, 60 pt on 3.5" screens).
    CGFloat r = floor(MIN(72, MAX(48, h - 8)) / 2);
    _shuffle.frame = CGRectMake(0, cy - 22, 44, 44);
    _loop.frame = CGRectMake(w - 44, cy - 22, 44, 44);
    _play.frame = CGRectMake(w / 2 - r, cy - r, r * 2, r * 2);
    _play.layer.cornerRadius = r;
    CGFloat gap = (w / 2 - r - 44) / 2;
    _prev.frame = CGRectMake(44 + gap - 22, cy - 22, 44, 44);
    _next.frame = CGRectMake(w / 2 + r + gap - 22, cy - 22, 44, 44);
}
@end

#pragma mark - Queue

@interface AMQueueViewController : AMListViewController
@end

@implementation AMQueueViewController {
    BOOL _scrolled;
}
- (instancetype)init {
    if ((self = [super initGrouped:NO])) {
        self.usesPlayerTheme = YES;
        self.title = AMTr(@"queue");
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"done") style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(done)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:AMPlayerDidChangeNotification object:nil];
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_scrolled) return;
    _scrolled = YES;
    AMPlayer *p = [AMAppModel shared].player;
    NSUInteger i = 0;
    for (AMTrack *t in p.activeQueue) { if (t.trackId == p.currentTrack.trackId) break; i++; }
    if (i < p.activeQueue.count && self.sections.count) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    }
}
- (NSArray<AMSection *> *)buildSections {
    AMPlayer *p = [AMAppModel shared].player;
    NSArray *queue = p.activeQueue;
    AMSection *s = [AMSection title:nil];
    if (!queue.count) [s.rows addObject:[self messageRow:AMTr(@"no_tracks_found")]];
    __weak AMQueueViewController *weakSelf = self;
    NSInteger currentId = p.currentTrack.trackId;
    for (NSUInteger i = 0; i < queue.count; i++) {
        AMTrack *t = queue[i];
        AMRow *r = [self trackRow:t artistLinks:NO tap:^{
            [p playTrackAt:i];
            [weakSelf done];
        }];
        r.showDownloadActions = YES;
        if (t.trackId == currentId) {
            void (^base)(id) = r.configure;
            r.configure = ^(UITableViewCell *c) {
                base(c);
                c.backgroundColor = [[weakSelf currentTheme].accent colorWithAlphaComponent:0.15];
            };
        }
        [s.rows addObject:r];
    }
    return @[s];
}
@end

#pragma mark - Full player

@interface AMFullPlayerViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation AMFullPlayerViewController {
    CAGradientLayer *_gradient;
    // Player body
    UIView *_body;
    UIButton *_close, *_lyricsButton, *_more, *_album, *_upNext;
    UILabel *_nowPlaying, *_title, *_artist;
    MPVolumeView *_airplay;
    UIView *_coverShadow;
    AMCoverView *_cover;
    AMSeekView *_seek;
    AMTransportView *_transport;
    // Lyrics
    UIView *_lyricsView;
    AMCoverView *_lyricsCover;
    UILabel *_lyricsTitle, *_lyricsArtist, *_lyricsStatus;
    UIButton *_collapse;
    UIActivityIndicatorView *_lyricsSpinner;
    UITableView *_lyricsTable;
    UITextView *_plainLyrics;
    CAGradientLayer *_lyricsMask;
    AMSeekView *_lyricsSeek;
    AMTransportView *_lyricsTransport;
    NSArray<AMLyricLine *> *_lines;
    NSInteger _currentLine;
    NSInteger _shownTrackId;
    BOOL _wasPlaying, _showingLyrics;
}

- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        self.modalPresentationStyle = UIModalPresentationFullScreen;
        self.modalPresentationCapturesStatusBarAppearance = YES;
        _currentLine = -1;
        _shownTrackId = NSIntegerMin;
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (UIStatusBarStyle)preferredStatusBarStyle { return AMPT().isLight ? UIStatusBarStyleDefault : UIStatusBarStyleLightContent; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _gradient = [CAGradientLayer layer];
    [self.view.layer addSublayer:_gradient];

    _body = [UIView new];
    [self.view addSubview:_body];
    _close = AMPlayerButton(@"chevron_down", AMTr(@"close_player"), self, @selector(closeTapped));
    _nowPlaying = AMMakeLabel(AMFont(12, AMWeightBold), [UIColor grayColor], 1);
    _nowPlaying.textAlignment = NSTextAlignmentCenter;
    _nowPlaying.adjustsFontSizeToFitWidth = YES;
    _nowPlaying.minimumScaleFactor = 0.6;
    _nowPlaying.attributedText = [[NSAttributedString alloc] initWithString:AMTr(@"now_playing").uppercaseString attributes:@{NSKernAttributeName: @1.5}];
    _airplay = [[MPVolumeView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)];
    _airplay.showsVolumeSlider = NO;
    _airplay.showsRouteButton = YES;
    _airplay.accessibilityLabel = @"AirPlay";
    _lyricsButton = AMPlayerButton(@"lyrics", AMTr(@"lyrics"), self, @selector(lyricsTapped));
    _more = AMPlayerButton(@"more", AMTr(@"more_options"), self, @selector(moreTapped));
    _coverShadow = [UIView new];
    _coverShadow.layer.shadowColor = [UIColor blackColor].CGColor;
    _coverShadow.layer.shadowOpacity = 0.4;
    _coverShadow.layer.shadowRadius = 24;
    _coverShadow.layer.shadowOffset = CGSizeMake(0, 12);
    _cover = [AMCoverView new];
    _cover.layer.cornerRadius = 24;
    _cover.clipsToBounds = YES;
    _cover.placeholderIcon = @"note_big";
    [_coverShadow addSubview:_cover];
    UISwipeGestureRecognizer *left = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedCover:)];
    left.direction = UISwipeGestureRecognizerDirectionLeft;
    UISwipeGestureRecognizer *right = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedCover:)];
    right.direction = UISwipeGestureRecognizerDirectionRight;
    [_coverShadow addGestureRecognizer:left];
    [_coverShadow addGestureRecognizer:right];
    _title = AMMakeLabel(AMFont(22, AMWeightBold), [UIColor whiteColor], 1);
    _artist = AMMakeLabel(AMFont(17, AMWeightRegular), [UIColor whiteColor], 1);
    // Long titles shrink a little before they truncate, which matters on 320-pt-wide screens.
    for (UILabel *l in @[_title, _artist]) { l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.75; }
    _artist.userInteractionEnabled = YES;
    [_artist addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artistTapped:)]];
    _album = [UIButton buttonWithType:UIButtonTypeCustom];
    _album.titleLabel.font = AMFont(15, AMWeightRegular);
    _album.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _album.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [_album addTarget:self action:@selector(albumTapped) forControlEvents:UIControlEventTouchUpInside];
    _seek = [AMSeekView new];
    _transport = [AMTransportView new];
    _upNext = [UIButton buttonWithType:UIButtonTypeCustom];
    [_upNext setImage:AMIcon(@"chevron_up") forState:UIControlStateNormal];
    [_upNext setTitle:AMTr(@"up_next") forState:UIControlStateNormal];
    _upNext.titleLabel.font = AMFont(13, AMWeightSemibold);
    [_upNext addTarget:self action:@selector(queueTapped) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *v in @[_close, _nowPlaying, _airplay, _lyricsButton, _more, _coverShadow, _title, _artist, _album, _seek, _transport, _upNext]) {
        [_body addSubview:v];
    }

    _lyricsView = [UIView new];
    _lyricsView.alpha = 0;
    _lyricsView.hidden = YES;
    [self.view addSubview:_lyricsView];
    _lyricsCover = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, 48, 48)];
    _lyricsCover.layer.cornerRadius = 8;
    _lyricsCover.clipsToBounds = YES;
    _lyricsCover.placeholderIcon = @"note_big";
    _lyricsTitle = AMMakeLabel(AMFont(17, AMWeightSemibold), [UIColor whiteColor], 1);
    _lyricsArtist = AMMakeLabel(AMFont(15, AMWeightRegular), [UIColor whiteColor], 1);
    _collapse = AMPlayerButton(@"collapse", AMTr(@"exit_fullscreen"), self, @selector(lyricsTapped));
    _lyricsSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _lyricsStatus = AMMakeLabel(AMFont(15, AMWeightRegular), [UIColor grayColor], 1);
    _lyricsStatus.textAlignment = NSTextAlignmentCenter;
    _lyricsStatus.text = AMTr(@"loading_lyrics");
    _lyricsTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _lyricsTable.dataSource = self;
    _lyricsTable.delegate = self;
    _lyricsTable.backgroundColor = [UIColor clearColor];
    _lyricsTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    _lyricsTable.showsVerticalScrollIndicator = NO;
    _lyricsTable.contentInset = UIEdgeInsetsMake(200, 0, 200, 0);
    if ([_lyricsTable respondsToSelector:NSSelectorFromString(@"setContentInsetAdjustmentBehavior:")]) [_lyricsTable setValue:@2 forKey:@"contentInsetAdjustmentBehavior"];
    _plainLyrics = [UITextView new];
    _plainLyrics.editable = NO;
    _plainLyrics.backgroundColor = [UIColor clearColor];
    _plainLyrics.font = AMFont(20, AMWeightSemibold);
    _plainLyrics.textContainerInset = UIEdgeInsetsMake(24, 20, 24, 20);
    _lyricsMask = [CAGradientLayer layer];
    _lyricsMask.colors = @[(id)[UIColor clearColor].CGColor, (id)[UIColor blackColor].CGColor, (id)[UIColor blackColor].CGColor, (id)[UIColor clearColor].CGColor];
    _lyricsMask.locations = @[@0, @0.08, @0.92, @1];
    UIView *lyricsBody = [UIView new];
    lyricsBody.tag = 5;
    lyricsBody.layer.mask = _lyricsMask;
    [lyricsBody addSubview:_lyricsTable];
    [lyricsBody addSubview:_plainLyrics];
    _lyricsSeek = [AMSeekView new];
    _lyricsTransport = [AMTransportView new];
    for (UIView *v in @[_lyricsCover, _lyricsTitle, _lyricsArtist, _collapse, lyricsBody, _lyricsSpinner, _lyricsStatus, _lyricsSeek, _lyricsTransport]) {
        [_lyricsView addSubview:v];
    }

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    pan.cancelsTouchesInView = NO;
    [_body addGestureRecognizer:pan];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(refresh) name:AMPlayerDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(tick) name:AMPlayerDidTickNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:AMThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:AMModelDidChangeNotification object:nil];
    [self refresh];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.frame = b;
    [CATransaction commit];
    CGFloat top = self.topLayoutGuide.length, bottom = self.bottomLayoutGuide.length;
    CGRect content = CGRectMake(0, top, b.size.width, b.size.height - top - bottom);
    _body.frame = content;
    _lyricsView.frame = content;
    [self layoutBody];
    [self layoutLyrics];
}

- (void)layoutBody {
    CGFloat w = _body.bounds.size.width, h = _body.bounds.size.height;
    // 3.5" screens (480 pt, ~460 pt below the status bar) get tighter spacing and smaller controls so
    // the cover keeps a usable size; 4" and up keep the original metrics.
    BOOL compact = h < 520;
    CGFloat side = w < 350 ? 20 : 28;
    CGFloat barY = compact ? 2 : 8;
    _close.frame = CGRectMake(12, barY, 44, 44);
    _more.frame = CGRectMake(w - 12 - 44, barY, 44, 44);
    _lyricsButton.frame = CGRectMake(w - 12 - 88, barY, 44, 44);
    [_airplay sizeToFit];
    CGSize ap = _airplay.bounds.size;
    if (ap.width < 1) ap = CGSizeMake(32, 32);
    CGFloat apX = w - 12 - 88 - 6 - ap.width;
    _airplay.frame = CGRectMake(apX, barY + (44 - ap.height) / 2, ap.width, ap.height);
    // "Now playing" sits between the close button and the AirPlay button, shrinking if needed.
    CGFloat npLeft = 60, npRight = (_airplay.hidden ? w - 12 - 88 : apX) - 4;
    CGFloat npW = MIN(w - 2 * npLeft, npRight - npLeft);
    CGFloat npX = MIN((w - npW) / 2, npRight - npW);
    _nowPlaying.frame = CGRectMake(npX, barY + 12, npW, 20);
    // Letter-spaced text does not auto-shrink, so pick the spacing and size that fit (French and
    // German labels are long on 320-pt screens).
    NSString *np = AMTr(@"now_playing").uppercaseString;
    CGFloat kern = 1.5, pt = 12;
    while (pt > 9) {
        NSDictionary *attrs = @{NSFontAttributeName: AMFont(pt, AMWeightBold), NSKernAttributeName: @(kern)};
        if ([np sizeWithAttributes:attrs].width <= npW) break;
        if (kern > 0.5) kern -= 0.5; else pt -= 0.5;
    }
    _nowPlaying.attributedText = [[NSAttributedString alloc] initWithString:np attributes:@{
        NSFontAttributeName: AMFont(pt, AMWeightBold), NSKernAttributeName: @(kern),
        NSForegroundColorAttributeName: _nowPlaying.textColor ?: [UIColor grayColor]}];

    // Bottom-up: up next, transport, seek, texts; the cover takes what remains.
    CGFloat upNextH = compact ? 40 : 48, gap = compact ? 4 : 8;
    CGFloat transportH = compact ? 64 : 80;
    CGFloat y = h - upNextH - (compact ? 0 : 4);
    _upNext.frame = CGRectMake(0, y, w, upNextH);
    y -= gap + transportH;
    _transport.frame = CGRectMake(side, y, w - side * 2, transportH);
    y -= gap + 52;
    _seek.frame = CGRectMake(side, y, w - side * 2, 52);
    y -= compact ? 8 : 16;
    BOOL hasAlbum = !_album.hidden;
    CGFloat lineGap = compact ? 2 : 4;
    if (hasAlbum) { y -= 20; _album.frame = CGRectMake(side, y, w - side * 2, 20); y -= lineGap; }
    y -= 22; _artist.frame = CGRectMake(side, y, w - side * 2, 22); y -= lineGap;
    y -= 28; _title.frame = CGRectMake(side, y, w - side * 2, 28);
    CGFloat coverTop = barY + 48, coverBottom = y - (compact ? 10 : 16);
    CGFloat size = MAX(80, MIN(w - side * 2, coverBottom - coverTop));
    CGFloat radius = MIN(24, size / 8);
    _coverShadow.transform = CGAffineTransformIdentity;
    _coverShadow.frame = CGRectMake((w - size) / 2, coverTop + (coverBottom - coverTop - size) / 2, size, size);
    _cover.frame = _coverShadow.bounds;
    _cover.layer.cornerRadius = radius;
    _coverShadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_coverShadow.bounds cornerRadius:radius].CGPath;
    [self applyCoverScale:NO];
    // Up next: icon above title.
    [_upNext layoutIfNeeded];
    CGSize img = _upNext.imageView.bounds.size, txt = _upNext.titleLabel.bounds.size;
    _upNext.imageEdgeInsets = UIEdgeInsetsMake(-txt.height - 2, 0, 0, -txt.width);
    _upNext.titleEdgeInsets = UIEdgeInsetsMake(0, -img.width, -img.height - 2, 0);
}

- (void)layoutLyrics {
    CGFloat w = _lyricsView.bounds.size.width, h = _lyricsView.bounds.size.height;
    _lyricsCover.frame = CGRectMake(20, 12, 48, 48);
    _collapse.frame = CGRectMake(w - 20 - 44, 14, 44, 44);
    _lyricsTitle.frame = CGRectMake(80, 14, w - 80 - 72, 22);
    _lyricsArtist.frame = CGRectMake(80, 38, w - 80 - 72, 20);
    BOOL compact = h < 520;
    CGFloat side = w < 350 ? 20 : 28, transportH = compact ? 64 : 80, pad = compact ? 8 : 16;
    CGFloat bottomH = 52 + pad + transportH + pad;
    _lyricsTransport.frame = CGRectMake(side, h - pad - transportH, w - side * 2, transportH);
    _lyricsSeek.frame = CGRectMake(side, h - bottomH, w - side * 2, 52);
    UIView *body = [_lyricsView viewWithTag:5];
    body.frame = CGRectMake(0, 72, w, h - bottomH - 72 - 8);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _lyricsMask.frame = body.bounds;
    [CATransaction commit];
    _lyricsTable.frame = body.bounds;
    _plainLyrics.frame = body.bounds;
    CGFloat inset = MAX(40, body.bounds.size.height / 2 - 30);
    _lyricsTable.contentInset = UIEdgeInsetsMake(inset, 0, inset, 0);
    _lyricsSpinner.center = CGPointMake(w / 2, CGRectGetMidY(body.frame) - 16);
    _lyricsStatus.frame = CGRectMake(20, CGRectGetMidY(body.frame) + 4, w - 40, 20);
}

- (void)applyCoverScale:(BOOL)animated {
    BOOL playing = [AMAppModel shared].player.isPlaying;
    CGAffineTransform t = playing ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.88, 0.88);
    if (!animated) { _coverShadow.transform = t; return; }
    void (^anim)(void) = ^{ self->_coverShadow.transform = t; };
    if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:anim completion:nil];
    } else {
        [UIView animateWithDuration:0.3 animations:anim];
    }
}

#pragma mark State

- (void)refresh {
    if (!self.isViewLoaded) return;
    AMAppModel *m = [AMAppModel shared];
    AMPlayer *p = m.player;
    AMTrack *track = p.currentTrack;
    if (!track) {
        if (self.presentingViewController && !self.isBeingDismissed) [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    AMTheme *t = AMPT();
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.6];
    _gradient.colors = @[(id)t.gradientTop.CGColor, (id)t.background.CGColor];
    [CATransaction commit];
    self.view.backgroundColor = t.background;
    for (UIButton *b in @[_close, _more]) b.tintColor = t.text;
    _lyricsButton.tintColor = m.showLyrics ? t.accent : t.text;
    _airplay.tintColor = t.text;
    _nowPlaying.textColor = t.textMuted;
    _title.text = track.title;
    _title.textColor = t.text;
    _artist.text = AMJoinedArtists(track.artist);
    _artist.textColor = t.accent;
    _artist.accessibilityTraits = m.artistLinksEnabled ? UIAccessibilityTraitLink : UIAccessibilityTraitStaticText;
    BOOL hadAlbum = !_album.hidden;
    _album.hidden = !track.album.length;
    [_album setTitle:track.album forState:UIControlStateNormal];
    [_album setTitleColor:t.textMuted forState:UIControlStateNormal];
    [_cover applyTheme];
    _cover.url = [m coverURL:track];
    _upNext.tintColor = t.textMuted;
    [_upNext setTitleColor:t.textMuted forState:UIControlStateNormal];
    [_seek refresh];
    [_transport refresh];
    if (p.isPlaying != _wasPlaying) { _wasPlaying = p.isPlaying; [self applyCoverScale:YES]; }
    if (hadAlbum == _album.hidden) [self.view setNeedsLayout];

    // Lyrics
    _lyricsCover.url = _cover.url;
    [_lyricsCover applyTheme];
    _lyricsTitle.text = track.title;
    _lyricsTitle.textColor = t.text;
    _lyricsArtist.text = track.artist;
    _lyricsArtist.textColor = t.accent;
    _collapse.tintColor = t.text;
    _lyricsSpinner.color = t.textMuted;
    _lyricsStatus.textColor = t.textMuted;
    [_lyricsSeek refresh];
    [_lyricsTransport refresh];
    BOOL loading = m.isLoadingLyrics;
    if (loading) [_lyricsSpinner startAnimating]; else [_lyricsSpinner stopAnimating];
    _lyricsStatus.hidden = !loading;
    NSArray *lines = m.parsedLyrics;
    BOOL synced = !loading && lines.count > 0;
    _lyricsTable.hidden = !synced;
    _plainLyrics.hidden = loading || synced;
    _plainLyrics.text = m.lyrics ?: AMTr(@"no_lyrics");
    _plainLyrics.textColor = t.text;
    if (lines != _lines || track.trackId != _shownTrackId) {
        _lines = lines;
        _shownTrackId = track.trackId;
        _currentLine = -1;
        [_lyricsTable reloadData];
        [self tick];
    }
    if (m.showLyrics != _showingLyrics) {
        _showingLyrics = m.showLyrics;
        UIView *show = _showingLyrics ? _lyricsView : _body, *hide = _showingLyrics ? _body : _lyricsView;
        show.hidden = NO;
        [UIView animateWithDuration:0.25 animations:^{ show.alpha = 1; hide.alpha = 0; }
                         completion:^(BOOL f) { if (hide.alpha == 0) hide.hidden = YES; }];
        if (_showingLyrics) { _currentLine = -1; [self tick]; }
    }
    [self setNeedsStatusBarAppearanceUpdate];
}

- (void)tick {
    if (!self.isViewLoaded) return;
    [_seek refresh];
    [_lyricsSeek refresh];
    if (!_lines.count || _lyricsTable.hidden) return;
    NSInteger pos = [AMAppModel shared].player.positionMs, current = 0;
    for (NSInteger i = (NSInteger)_lines.count - 1; i >= 0; i--) if (_lines[i].timeMs <= pos) { current = i; break; }
    if (current == _currentLine) return;
    NSInteger old = _currentLine;
    _currentLine = current;
    NSMutableArray *ips = [NSMutableArray arrayWithObject:[NSIndexPath indexPathForRow:current inSection:0]];
    if (old >= 0 && old < (NSInteger)_lines.count) [ips addObject:[NSIndexPath indexPathForRow:old inSection:0]];
    [UIView performWithoutAnimation:^{ [self->_lyricsTable reloadData]; }];
    if (!_lyricsTable.tracking && !_lyricsTable.decelerating) {
        [_lyricsTable scrollToRowAtIndexPath:ips[0] atScrollPosition:UITableViewScrollPositionMiddle animated:old >= 0];
    }
}

#pragma mark Lyrics table

- (UIFont *)lineFont { return AMFont(22, AMWeightBold); }
- (NSString *)lineText:(NSInteger)i { NSString *s = _lines[i].text; return s.length ? s : @"♪"; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _lines.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return AMTextHeight([self lineText:indexPath.row], [self lineFont], tableView.bounds.size.width - 48) + 18;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"line"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"line"];
        c.backgroundColor = [UIColor clearColor];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = [self lineFont];
        c.indentationWidth = 0;
    }
    AMTheme *t = AMPT();
    NSInteger i = indexPath.row;
    c.textLabel.text = [self lineText:i];
    c.textLabel.textColor = i == _currentLine ? t.text : [t.textMuted colorWithAlphaComponent:i < _currentLine ? 0.5 : 0.8];
    c.contentView.transform = i == _currentLine ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.96, 0.96);
    c.separatorInset = UIEdgeInsetsZero;
    return c;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    CGRect f = cell.textLabel.frame;
    f.origin.x = 24;
    cell.textLabel.frame = f;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < (NSInteger)_lines.count) [[AMAppModel shared].player seekTo:_lines[indexPath.row].timeMs];
}

#pragma mark Actions

- (void)closeTapped { [[AMAppModel shared].router dismissFullPlayer]; }
- (void)lyricsTapped { [[AMAppModel shared] toggleLyrics]; }

- (void)artistTapped:(UITapGestureRecognizer *)g {
    AMTrack *t = [AMAppModel shared].player.currentTrack;
    if (t && [AMAppModel shared].artistLinksEnabled) AMOpenArtistField(self, t.artist, _artist);
}

- (void)albumTapped {
    AMTrack *t = [AMAppModel shared].player.currentTrack;
    if (t.album.length) [[AMAppModel shared] openAlbum:t.album];
}

- (void)swipedCover:(UISwipeGestureRecognizer *)g {
    AMPlayer *p = [AMAppModel shared].player;
    if (g.direction == UISwipeGestureRecognizerDirectionLeft) [p next]; else [p previous];
}

- (void)queueTapped {
    AMQueueViewController *q = [AMQueueViewController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:q];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    AMApplyBarTheme(nav.navigationBar, AMPT());
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)showSpeeds {
    AMPlayer *p = [AMAppModel shared].player;
    NSMutableArray *b = [NSMutableArray array];
    for (NSNumber *s in AMPlaybackSpeeds()) {
        float v = s.floatValue;
        NSString *title = AMFormatSpeed(v);
        if (fabsf(v - p.playbackSpeed) < 0.001f) title = [@"✓ " stringByAppendingString:title];
        [b addObject:[AMAlertButton title:title handler:^{ [p setPlaybackSpeed:v]; }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:self title:AMTr(@"playback_speed") message:nil buttons:b sourceView:_more];
}

- (void)moreTapped {
    AMAppModel *m = [AMAppModel shared];
    AMTrack *track = m.player.currentTrack;
    if (!track) return;
    __weak AMFullPlayerViewController *weakSelf = self;
    NSMutableArray *b = [NSMutableArray array];
    [b addObject:[AMAlertButton title:[NSString stringWithFormat:@"%@ · %@", AMTr(@"playback_speed"), AMFormatSpeed(m.player.playbackSpeed)]
                              handler:^{ dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf showSpeeds]; }); }]];
    if (track.album.length) [b addObject:[AMAlertButton title:track.album handler:^{ [m openAlbum:track.album]; }]];
    [b addObject:[AMAlertButton title:[AMTr(@"more_options") stringByAppendingString:@" …"] handler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            AMFullPlayerViewController *s = weakSelf;
            if (s) AMShowTrackMenu(s, track, s->_more, YES, NO, nil);
        });
    }]];
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:self title:track.title message:nil buttons:b sourceView:_more];
}

/// Drag down to close, like the Android sheet.
- (void)panned:(UIPanGestureRecognizer *)g {
    CGPoint tr = [g translationInView:self.view];
    switch (g.state) {
        case UIGestureRecognizerStateChanged:
            if (tr.y > 0 && fabs(tr.x) < 80) self.view.transform = CGAffineTransformMakeTranslation(0, tr.y * 0.6);
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
            if (tr.y > 120 && fabs(tr.x) < 80) {
                self.view.transform = CGAffineTransformIdentity;
                [self closeTapped];
            } else {
                [UIView animateWithDuration:0.25 animations:^{ self.view.transform = CGAffineTransformIdentity; }];
            }
            break;
        default: break;
    }
}

@end
