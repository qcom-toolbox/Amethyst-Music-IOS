#import "AMUI.h"
#import "AMPlayer.h"
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>

CGFloat AMBottomAccessoryHeight = 0;

#pragma mark - Fonts & helpers

UIFont *AMFont(CGFloat size, AMWeight weight) {
    if ([UIFont respondsToSelector:@selector(systemFontOfSize:weight:)]) { // iOS 8.2+
        CGFloat w = UIFontWeightRegular;
        switch (weight) {
            case AMWeightRegular: w = UIFontWeightRegular; break;
            case AMWeightMedium: w = UIFontWeightMedium; break;
            case AMWeightSemibold: w = UIFontWeightSemibold; break;
            case AMWeightBold: w = UIFontWeightBold; break;
            case AMWeightHeavy: w = UIFontWeightHeavy; break;
        }
        return [UIFont systemFontOfSize:size weight:w];
    }
    switch (weight) {
        case AMWeightRegular: return [UIFont systemFontOfSize:size];
        case AMWeightMedium: return [UIFont fontWithName:@"HelveticaNeue-Medium" size:size] ?: [UIFont systemFontOfSize:size];
        case AMWeightSemibold: return [UIFont fontWithName:@"HelveticaNeue-Medium" size:size] ?: [UIFont boldSystemFontOfSize:size];
        case AMWeightBold: return [UIFont boldSystemFontOfSize:size];
        case AMWeightHeavy: return [UIFont fontWithName:@"HelveticaNeue-Bold" size:size] ?: [UIFont boldSystemFontOfSize:size];
    }
    return [UIFont systemFontOfSize:size];
}

UIFont *AMMonoDigitsFont(CGFloat size) {
    if ([UIFont respondsToSelector:@selector(monospacedDigitSystemFontOfSize:weight:)]) { // iOS 9+
        return [UIFont monospacedDigitSystemFontOfSize:size weight:UIFontWeightRegular];
    }
    return [UIFont fontWithName:@"HelveticaNeue" size:size] ?: [UIFont systemFontOfSize:size];
}

CGFloat AMTextHeight(NSString *text, UIFont *font, CGFloat width) {
    if (!text.length) return 0;
    CGRect r = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
                               attributes:@{NSFontAttributeName: font} context:nil];
    return ceil(r.size.height);
}

UILabel *AMMakeLabel(UIFont *font, UIColor *color, NSInteger lines) {
    UILabel *l = [UILabel new];
    l.font = font;
    l.textColor = color;
    l.numberOfLines = lines;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

UIButton *AMPillButton(NSString *title, NSString *icon, BOOL filled, AMTheme *theme) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = AMFont(16, AMWeightSemibold);
    b.titleLabel.adjustsFontSizeToFitWidth = YES; // "Lecture aléatoire" etc. on 320-pt screens
    b.titleLabel.minimumScaleFactor = 0.7;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.layer.cornerRadius = 12;
    b.clipsToBounds = YES;
    UIColor *fg = filled ? theme.onAccent : theme.accent;
    [b setTitleColor:fg forState:UIControlStateNormal];
    [b setTitleColor:[fg colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    [b setTitleColor:[fg colorWithAlphaComponent:0.4] forState:UIControlStateDisabled];
    b.tintColor = fg;
    if (icon) {
        [b setImage:AMIcon(icon) forState:UIControlStateNormal];
        b.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
    }
    if (filled) {
        b.backgroundColor = theme.accent;
    } else {
        b.backgroundColor = [theme.accent colorWithAlphaComponent:0.15];
    }
    return b;
}

void AMApplyBarTheme(UINavigationBar *bar, AMTheme *theme) {
    if (!bar) return;
    bar.barTintColor = theme.background;
    bar.tintColor = theme.accent;
    bar.translucent = NO;
    bar.barStyle = theme.isLight ? UIBarStyleDefault : UIBarStyleBlack;
    bar.titleTextAttributes = @{NSForegroundColorAttributeName: theme.text, NSFontAttributeName: AMFont(17, AMWeightSemibold)};
    bar.shadowImage = [UIImage new];
    [bar setBackgroundImage:nil forBarMetrics:UIBarMetricsDefault];
}

void AMApplyTabBarTheme(UITabBar *bar, AMTheme *theme) {
    bar.barTintColor = theme.panel;
    bar.tintColor = theme.accent;
    bar.translucent = NO;
    bar.barStyle = theme.isLight ? UIBarStyleDefault : UIBarStyleBlack;
    if ([bar respondsToSelector:@selector(setUnselectedItemTintColor:)]) { // iOS 10+
        [bar setValue:theme.textMuted forKey:@"unselectedItemTintColor"];
    }
}

void AMApplyWindowStyle(UIWindow *window, AMTheme *theme) {
    if (!window) return;
    window.tintColor = theme.accent;
    // iOS 13+: alerts and action sheets follow the theme's light/dark style.
    if ([window respondsToSelector:NSSelectorFromString(@"setOverrideUserInterfaceStyle:")]) {
        [window setValue:@(theme.isLight ? 1 : 2) forKey:@"overrideUserInterfaceStyle"];
    }
}

UIBarButtonItem *AMIconButton(NSString *icon, id target, SEL action) {
    return [[UIBarButtonItem alloc] initWithImage:AMIcon(icon) style:UIBarButtonItemStylePlain target:target action:action];
}

void AMBlurredImage(UIImage *image, void (^done)(UIImage *)) {
    static NSCache *cache;
    static CIContext *ctx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 20; ctx = [CIContext contextWithOptions:nil]; });
    UIImage *hit = [cache objectForKey:[NSValue valueWithNonretainedObject:image]];
    if (hit) { done(hit); return; }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // Downscale first: blurring a small image is fast even on an iPhone 4.
        CGFloat side = 120;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
        CGSize s = image.size;
        CGFloat scale = MAX(side / MAX(s.width, 1), side / MAX(s.height, 1));
        [image drawInRect:CGRectMake((side - s.width * scale) / 2, (side - s.height * scale) / 2, s.width * scale, s.height * scale)];
        UIImage *small = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        CIImage *input = [CIImage imageWithCGImage:small.CGImage];
        CIFilter *clamp = [CIFilter filterWithName:@"CIAffineClamp"];
        [clamp setValue:input forKey:kCIInputImageKey];
        [clamp setValue:[NSValue valueWithCGAffineTransform:CGAffineTransformIdentity] forKey:@"inputTransform"];
        CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
        [blur setValue:clamp.outputImage ?: input forKey:kCIInputImageKey];
        [blur setValue:@10 forKey:kCIInputRadiusKey];
        CGImageRef cg = [ctx createCGImage:blur.outputImage fromRect:input.extent];
        UIImage *out = cg ? [UIImage imageWithCGImage:cg] : nil;
        if (cg) CGImageRelease(cg);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (out) [cache setObject:out forKey:[NSValue valueWithNonretainedObject:image]];
            done(out);
        });
    });
}

#pragma mark - Artist helpers

NSString *AMJoinedArtists(NSString *artistField) {
    NSString *lang = [AMAppModel shared].currentLangCode;
    NSArray *names = AMSplitArtistNames(AMFixEntities(artistField, lang));
    if (!names.count) return artistField;
    return [names componentsJoinedByString:[NSString stringWithFormat:@" %@ ", AMAndWord(lang)]];
}

void AMOpenArtistField(UIViewController *vc, NSString *artistField, UIView *source) {
    AMAppModel *m = [AMAppModel shared];
    if (!m.artistLinksEnabled) return;
    NSArray *names = AMSplitArtistNames(AMFixEntities(artistField, m.currentLangCode));
    if (names.count == 1) { [m openArtist:names[0]]; return; }
    if (!names.count) return;
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *n in names) [buttons addObject:[AMAlertButton title:n handler:^{ [m openArtist:n]; }]];
    [buttons addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:nil message:nil buttons:buttons sourceView:source];
}

void AMShowTrackMenu(UIViewController *vc, AMTrack *track, UIView *source, BOOL showDownloadActions, BOOL showQueueActions,
                     void (^removeFromPlaylist)(void)) {
    AMAppModel *m = [AMAppModel shared];
    NSMutableArray *b = [NSMutableArray array];
    if (showQueueActions) {
        [b addObject:[AMAlertButton title:AMTr(@"play_next") handler:^{ [m playNext:track]; }]];
        [b addObject:[AMAlertButton title:AMTr(@"add_to_queue") handler:^{ [m addToQueue:track]; }]];
    }
    if (!m.offlineOnlyMode) [b addObject:[AMAlertButton title:AMTr(@"add_to_playlist") handler:^{ [m.router presentAddToPlaylist:track]; }]];
    if (removeFromPlaylist) [b addObject:[AMAlertButton destructive:AMTr(@"remove_from_playlist") handler:removeFromPlaylist]];
    if (m.adminModeEnabled && m.isAdmin && !m.offlineOnlyMode) {
        [b addObject:[AMAlertButton title:AMTr(@"edit_metadata") handler:^{ [m.router presentEditTrack:track]; }]];
    }
    if (showDownloadActions) {
        if ([m.downloadedIds containsObject:@(track.trackId)]) {
            [b addObject:[AMAlertButton destructive:AMTr(@"remove_download") handler:^{ [m removeDownload:track]; }]];
        } else if (![m.downloadingIds containsObject:@(track.trackId)] && !m.offlineOnlyMode) {
            [b addObject:[AMAlertButton title:AMTr(@"download") handler:^{ [m downloadTrack:track]; }]];
        }
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:vc title:track.title message:AMJoinedArtists(track.artist) buttons:b sourceView:source];
}

#pragma mark - Row model

@implementation AMRow
+ (instancetype)reuse:(NSString *)reuse height:(CGFloat)height configure:(void (^)(id))configure select:(void (^)(void))select {
    AMRow *r = [AMRow new];
    r.reuse = reuse; r.height = height; r.configure = configure; r.select = select;
    r.showDownloadActions = YES;
    return r;
}
@end

@implementation AMSection
+ (instancetype)title:(NSString *)title {
    AMSection *s = [AMSection new];
    s.title = title;
    s.rows = [NSMutableArray array];
    return s;
}
@end

#pragma mark - Playing bars

@implementation AMPlayingBars {
    NSArray<CALayer *> *_bars;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        NSMutableArray *bars = [NSMutableArray array];
        for (int i = 0; i < 3; i++) {
            CALayer *l = [CALayer layer];
            l.anchorPoint = CGPointMake(0.5, 1);
            l.cornerRadius = 1.5;
            [self.layer addSublayer:l];
            [bars addObject:l];
        }
        _bars = bars;
        self.barColor = [UIColor whiteColor];
    }
    return self;
}
- (void)setBarColor:(UIColor *)barColor {
    _barColor = barColor;
    for (CALayer *l in _bars) l.backgroundColor = barColor.CGColor;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = 3, gap = 3, h = 16, total = 3 * w + 2 * gap;
    CGFloat x0 = (self.bounds.size.width - total) / 2, y = (self.bounds.size.height + h) / 2;
    for (NSUInteger i = 0; i < _bars.count; i++) {
        _bars[i].bounds = CGRectMake(0, 0, w, h);
        _bars[i].position = CGPointMake(x0 + i * (w + gap) + w / 2, y);
    }
}
- (void)setAnimating:(BOOL)animating {
    NSArray *durations = @[@0.45, @0.6, @0.5];
    for (NSUInteger i = 0; i < _bars.count; i++) {
        CALayer *l = _bars[i];
        if (!animating) { [l removeAllAnimations]; continue; }
        if ([l animationForKey:@"bounce"]) continue;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
        a.fromValue = @0.25; a.toValue = @1.0;
        a.duration = [durations[i] doubleValue];
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.removedOnCompletion = NO;
        [l addAnimation:a forKey:@"bounce"];
    }
}
@end

#pragma mark - Track cell

@implementation AMTrackCell {
    UIView *_dim;
    AMPlayingBars *_bars;
    UIProgressView *_progress;
    UIActivityIndicatorView *_spinner;
    UIImageView *_check;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        _cover = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
        _cover.layer.cornerRadius = 10;
        [self.contentView addSubview:_cover];
        _dim = [[UIView alloc] initWithFrame:_cover.bounds];
        _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
        _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_cover addSubview:_dim];
        _bars = [[AMPlayingBars alloc] initWithFrame:_cover.bounds];
        _bars.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_cover addSubview:_bars];
        _titleLabel = AMMakeLabel(AMFont(16, AMWeightBold), [UIColor whiteColor], 1);
        _artistLabel = AMMakeLabel(AMFont(13, AMWeightRegular), [UIColor grayColor], 1);
        [_artistLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artistTapped)]];
        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:_artistLabel];
        _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        [self.contentView addSubview:_progress];
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        [self.contentView addSubview:_spinner];
        _check = [[UIImageView alloc] initWithImage:AMIcon(@"check_circle")];
        [self.contentView addSubview:_check];
        _moreButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_moreButton setImage:AMIcon(@"ellipsis") forState:UIControlStateNormal];
        [_moreButton addTarget:self action:@selector(moreTapped) forControlEvents:UIControlEventTouchUpInside];
        _moreButton.accessibilityLabel = AMTr(@"more_options");
        [self.contentView addSubview:_moreButton];
    }
    return self;
}

- (void)artistTapped { if (self.onArtist) self.onArtist(); }
- (void)moreTapped { if (self.onMore) self.onMore(self.moreButton); }

- (void)setTrack:(AMTrack *)track artistLinks:(BOOL)links theme:(AMTheme *)theme {
    AMAppModel *m = [AMAppModel shared];
    BOOL isCurrent = m.player.currentTrack.trackId == track.trackId && m.player.currentTrack != nil;
    BOOL playing = isCurrent && m.player.isPlaying;
    BOOL downloading = [m.downloadingIds containsObject:@(track.trackId)];
    BOOL downloaded = [m.downloadedIds containsObject:@(track.trackId)];
    [_cover applyTheme];
    _cover.url = [m coverURL:track];
    _dim.hidden = !playing;
    _bars.hidden = !playing;
    [_bars setAnimating:playing];
    _titleLabel.text = track.title;
    _titleLabel.textColor = isCurrent ? theme.accent : theme.text;
    _artistLabel.text = [NSString stringWithFormat:@"%@ • %@", AMJoinedArtists(track.artist), track.genre];
    _artistLabel.textColor = theme.textMuted;
    _artistLabel.userInteractionEnabled = links && m.artistLinksEnabled;
    NSNumber *p = m.downloadProgress[@(track.trackId)];
    _progress.hidden = !(downloading && p);
    _progress.progress = p.floatValue;
    _progress.progressTintColor = theme.accent;
    _progress.trackTintColor = theme.border;
    _spinner.color = theme.accent;
    if (downloading) [_spinner startAnimating]; else [_spinner stopAnimating];
    _check.hidden = downloading || !downloaded;
    _check.tintColor = theme.accent;
    _moreButton.tintColor = theme.textMuted;
    self.backgroundColor = isCurrent ? [theme.panel colorWithAlphaComponent:0.5] : [UIColor clearColor];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    CGFloat x = self.editing ? 8 : 16;
    _cover.frame = CGRectMake(x, (h - 50) / 2, 50, 50);
    CGFloat right = w - (self.editing ? 8 : 4);
    if (!self.editing) { _moreButton.frame = CGRectMake(right - 40, 0, 40, h); right -= 40; }
    _moreButton.hidden = self.editing;
    if (!_spinner.hidden && _spinner.isAnimating) { _spinner.center = CGPointMake(right - 14, h / 2); right -= 30; }
    if (!_check.hidden) { _check.center = CGPointMake(right - 12, h / 2); right -= 30; }
    CGFloat tx = x + 50 + 14, tw = MAX(10, right - tx);
    BOOL showProgress = !_progress.hidden;
    CGFloat block = 20 + 2 + 17 + (showProgress ? 8 : 0);
    CGFloat y = (h - block) / 2;
    _titleLabel.frame = CGRectMake(tx, y, tw, 20);
    _artistLabel.frame = CGRectMake(tx, y + 22, tw, 17);
    _progress.frame = CGRectMake(tx, y + 44, tw, 2);
}

@end

#pragma mark - Result cell

@implementation AMResultCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        _coverSize = 50;
        _cover = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
        [self.contentView addSubview:_cover];
        _titleLabel = AMMakeLabel(AMFont(16, AMWeightBold), [UIColor whiteColor], 1);
        _subtitleLabel = AMMakeLabel(AMFont(13, AMWeightRegular), [UIColor grayColor], 1);
        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:_subtitleLabel];
    }
    return self;
}

- (void)setTrailingIcon:(UIImageView *)trailingIcon {
    [_trailingIcon removeFromSuperview];
    _trailingIcon = trailingIcon;
    if (trailingIcon) [self.contentView addSubview:trailingIcon];
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.trailingIcon = nil;
    self.accessoryType = UITableViewCellAccessoryNone;
    self.accessoryView = nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height, s = _coverSize;
    _cover.frame = CGRectMake(16, (h - s) / 2, s, s);
    _cover.layer.cornerRadius = _roundCover ? s / 2 : 8;
    CGFloat right = w - 12;
    if (_trailingIcon) {
        [_trailingIcon sizeToFit];
        _trailingIcon.center = CGPointMake(right - _trailingIcon.bounds.size.width / 2, h / 2);
        right -= _trailingIcon.bounds.size.width + 10;
    }
    CGFloat tx = 16 + s + 14;
    BOOL hasSub = _subtitleLabel.text.length > 0;
    CGFloat block = hasSub ? 39 : 20;
    _titleLabel.frame = CGRectMake(tx, (h - block) / 2, right - tx, 20);
    _subtitleLabel.frame = CGRectMake(tx, (h - block) / 2 + 22, right - tx, 17);
}

@end

#pragma mark - Mosaic

@implementation AMMosaicView {
    NSArray<AMCoverView *> *_tiles;
    AMCoverView *_single;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        NSMutableArray *t = [NSMutableArray array];
        for (int i = 0; i < 4; i++) { AMCoverView *c = [AMCoverView new]; [self addSubview:c]; [t addObject:c]; }
        _tiles = t;
        _single = [AMCoverView new];
        _single.placeholderIcon = @"playlist_big";
        [self addSubview:_single];
    }
    return self;
}
- (void)setCovers:(NSArray<NSURL *> *)covers {
    BOOL grid = covers.count >= 4;
    for (NSUInteger i = 0; i < 4; i++) {
        _tiles[i].hidden = !grid;
        [_tiles[i] applyTheme];
        if (grid) _tiles[i].url = covers[i];
    }
    _single.hidden = grid;
    [_single applyTheme];
    _single.url = grid ? nil : covers.firstObject;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width / 2, h = self.bounds.size.height / 2;
    for (NSUInteger i = 0; i < 4; i++) _tiles[i].frame = CGRectMake((i % 2) * w, (i / 2) * h, w, h);
    _single.frame = self.bounds;
}
@end

#pragma mark - Hero

@implementation AMHeroView {
    UIImageView *_backdropView;
    UIView *_shade;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1];
        _backdropView = [UIImageView new];
        _backdropView.contentMode = UIViewContentModeScaleAspectFill;
        [self addSubview:_backdropView];
        _shade = [UIView new];
        _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
        [self addSubview:_shade];
        _stack = @[];
    }
    return self;
}
- (void)setStack:(NSArray<UIView *> *)stack {
    for (UIView *v in _stack) [v removeFromSuperview];
    _stack = [stack copy];
    for (UIView *v in _stack) [self addSubview:v];
    [self setNeedsLayout];
}
- (void)setBackdrop:(NSURL *)backdrop {
    if ([backdrop isEqual:_backdrop] && _backdropView.image) return;
    _backdrop = [backdrop copy];
    _backdropView.image = nil;
    if (!backdrop) return;
    __weak AMHeroView *weakSelf = self;
    [[AMImageLoader shared] loadURL:backdrop done:^(UIImage *image) {
        if (!image || ![weakSelf.backdrop isEqual:backdrop]) return;
        AMBlurredImage(image, ^(UIImage *blurred) {
            AMHeroView *s = weakSelf;
            if (!s || ![s.backdrop isEqual:backdrop]) return;
            s->_backdropView.image = blurred ?: image;
        });
    }];
}
- (CGSize)sizeOf:(UIView *)v width:(CGFloat)width {
    if (!CGSizeEqualToSize(v.bounds.size, CGSizeZero) && ![v isKindOfClass:[UILabel class]]) return v.bounds.size;
    CGSize s = [v sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    return CGSizeMake(MIN(width, ceil(s.width)), ceil(s.height));
}
- (CGFloat)heightForWidth:(CGFloat)width {
    CGFloat inner = width - 40, h = 28 + 24;
    for (NSUInteger i = 0; i < _stack.count; i++) h += [self sizeOf:_stack[i] width:inner].height + (i ? 10 : 0);
    return ceil(h);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _backdropView.frame = CGRectInset(b, -b.size.width * 0.15, -b.size.height * 0.15);
    _shade.frame = b;
    CGFloat inner = b.size.width - 40, y = 28;
    for (NSUInteger i = 0; i < _stack.count; i++) {
        UIView *v = _stack[i];
        CGSize s = [self sizeOf:v width:inner];
        if (i) y += 10;
        v.frame = CGRectMake(floor((b.size.width - s.width) / 2), y, s.width, s.height);
        y += s.height;
    }
}
@end

#pragma mark - Generic cells

@interface AMHeroCell : UITableViewCell
@property (nonatomic, strong) AMHeroView *hero;
@end
@implementation AMHeroCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        _hero = [AMHeroView new];
        _hero.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _hero.frame = self.contentView.bounds;
        [self.contentView addSubview:_hero];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return self;
}
@end

@interface AMPlayControlsCell : UITableViewCell
@property (nonatomic, copy) void (^play)(void), (^shuffle)(void);
@end
@implementation AMPlayControlsCell {
    UIButton *_playButton, *_shuffleButton;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) self.selectionStyle = UITableViewCellSelectionStyleNone;
    return self;
}
- (void)applyTheme:(AMTheme *)theme {
    [_playButton removeFromSuperview];
    [_shuffleButton removeFromSuperview];
    _playButton = AMPillButton(AMTr(@"play_all"), @"play_small", YES, theme);
    _shuffleButton = AMPillButton(AMTr(@"shuffle"), @"shuffle_small", NO, theme);
    [_playButton addTarget:self action:@selector(doPlay) forControlEvents:UIControlEventTouchUpInside];
    [_shuffleButton addTarget:self action:@selector(doShuffle) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_playButton];
    [self.contentView addSubview:_shuffleButton];
    [self setNeedsLayout];
}
- (void)doPlay { if (self.play) self.play(); }
- (void)doShuffle { if (self.shuffle) self.shuffle(); }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, bw = (w - 40 - 12) / 2;
    _playButton.frame = CGRectMake(20, 12, bw, 46);
    _shuffleButton.frame = CGRectMake(20 + bw + 12, 12, bw, 46);
}
@end

@interface AMMessageCell : UITableViewCell
@property (nonatomic, strong) UILabel *label;
@end
@implementation AMMessageCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        _label = AMMakeLabel(AMFont(15, AMWeightRegular), [UIColor grayColor], 0);
        _label.textAlignment = NSTextAlignmentCenter;
        [self.contentView addSubview:_label];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = CGRectInset(self.contentView.bounds, 20, 8);
}
@end

#pragma mark - List controller

@interface AMListViewController ()
@property (nonatomic, strong, readwrite) UITableView *tableView;
@property (nonatomic, strong, readwrite) NSArray<AMSection *> *sections;
@end

@implementation AMListViewController {
    UISearchBar *_searchBar;
    UIRefreshControl *_refresh;
    BOOL _visible, _dirty;
    CGFloat _keyboardInset;
}

- (instancetype)initGrouped:(BOOL)grouped {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _grouped = grouped;
        _includePlaylistScope = YES;
        _sections = @[];
    }
    return self;
}

- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b { return [self initGrouped:NO]; }

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _tableView.delegate = nil;
    _tableView.dataSource = nil;
}

- (AMTheme *)currentTheme { return self.usesPlayerTheme ? [AMAppModel shared].playerTheme : [AMAppModel shared].theme; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.automaticallyAdjustsScrollViewInsets = NO;
    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:_grouped ? UITableViewStyleGrouped : UITableViewStylePlain];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
    if ([_tableView respondsToSelector:NSSelectorFromString(@"setContentInsetAdjustmentBehavior:")]) { // iOS 11+
        [_tableView setValue:@2 forKey:@"contentInsetAdjustmentBehavior"]; // never: insets are set by hand
    }
    if ([_tableView respondsToSelector:@selector(setCellLayoutMarginsFollowReadableWidth:)]) _tableView.cellLayoutMarginsFollowReadableWidth = NO;
    [self.view addSubview:_tableView];
    [_tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)]];

    if (_showsSearch) {
        _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
        _searchBar.searchBarStyle = UISearchBarStyleMinimal;
        _searchBar.placeholder = AMTr(@"search_placeholder");
        _searchBar.delegate = self;
        _searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
        _searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self updateScopeBar];
    }
    if (_refreshable) {
        _refresh = [UIRefreshControl new];
        [_refresh addTarget:self action:@selector(pulled) forControlEvents:UIControlEventValueChanged];
        if ([_tableView respondsToSelector:NSSelectorFromString(@"setRefreshControl:")]) [_tableView setValue:_refresh forKey:@"refreshControl"];
        else [_tableView addSubview:_refresh];
    }
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(modelChanged) name:AMModelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:AMThemeDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillHideNotification object:nil];
    [self applyTheme];
    [self reload];
}

/// Keeps text fields above the keyboard, which covers almost half of a 3.5" screen.
- (void)keyboardWillChange:(NSNotification *)n {
    if (!self.isViewLoaded || !self.view.window) return;
    CGFloat overlap = 0;
    if (![n.name isEqualToString:UIKeyboardWillHideNotification]) {
        CGRect kb = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        kb = [self.view convertRect:[self.view.window convertRect:kb fromWindow:nil] fromView:nil];
        overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(kb));
    }
    if (overlap == _keyboardInset) return;
    _keyboardInset = overlap;
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (overlap <= 0) return;
    UIView *responder = [self findFirstResponderIn:_tableView];
    if (!responder) return;
    CGRect r = [_tableView convertRect:responder.bounds fromView:responder];
    // Also reveal the next row (the "Log in" button under the password field), even across a section gap.
    NSIndexPath *ip = [_tableView indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r))];
    if (ip) {
        NSIndexPath *next = nil;
        if (ip.row + 1 < [_tableView numberOfRowsInSection:ip.section]) next = [NSIndexPath indexPathForRow:ip.row + 1 inSection:ip.section];
        else for (NSInteger sec = ip.section + 1; sec < _tableView.numberOfSections && !next; sec++) {
            if ([_tableView numberOfRowsInSection:sec]) next = [NSIndexPath indexPathForRow:0 inSection:sec];
        }
        if (next) r = CGRectUnion(r, [_tableView rectForRowAtIndexPath:next]);
    }
    [_tableView scrollRectToVisible:r animated:YES];
}

- (UIView *)findFirstResponderIn:(UIView *)v {
    if (v.isFirstResponder) return v;
    for (UIView *sub in v.subviews) {
        UIView *found = [self findFirstResponderIn:sub];
        if (found) return found;
    }
    return nil;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _visible = YES;
    [self syncSearchBar];
    if (_dirty) [self reload];
    [self.navigationController.navigationBar setNeedsLayout];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    _visible = NO;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top = self.topLayoutGuide.length;
    CGFloat bottom = self.bottomLayoutGuide.length + (self.tabBarController ? AMBottomAccessoryHeight : 0);
    bottom = MAX(bottom, _keyboardInset);
    UIEdgeInsets insets = UIEdgeInsetsMake(top, 0, bottom, 0);
    if (!UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, insets) && !_refresh.refreshing) {
        BOOL atTop = _tableView.contentOffset.y <= -_tableView.contentInset.top + 1;
        _tableView.contentInset = insets;
        _tableView.scrollIndicatorInsets = insets;
        if (atTop) _tableView.contentOffset = CGPointMake(0, -top);
    }
}

- (void)modelChanged {
    [self.view setNeedsLayout];
    if (!_visible && self.view.window == nil) { _dirty = YES; return; }
    [self syncSearchBar];
    [self reload];
}

- (void)themeChanged { [self applyTheme]; [self reload]; }

- (void)applyTheme {
    AMTheme *t = [self currentTheme];
    self.view.backgroundColor = t.background;
    _tableView.backgroundColor = t.background;
    _tableView.backgroundView = nil;
    _tableView.separatorColor = t.border;
    _tableView.tintColor = t.accent;
    _tableView.indicatorStyle = t.isLight ? UIScrollViewIndicatorStyleBlack : UIScrollViewIndicatorStyleWhite;
    _refresh.tintColor = t.textMuted;
    if (_searchBar) {
        _searchBar.tintColor = t.accent;
        _searchBar.barTintColor = t.background;
        _searchBar.keyboardAppearance = t.isLight ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
        UITextField *field = [self findTextField:_searchBar];
        field.textColor = t.text;
        field.keyboardAppearance = _searchBar.keyboardAppearance;
        [_searchBar setScopeBarButtonTitleTextAttributes:@{NSForegroundColorAttributeName: t.text} forState:UIControlStateNormal];
    }
    AMApplyBarTheme(self.navigationController.navigationBar, t);
}

- (UITextField *)findTextField:(UIView *)v {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:[UITextField class]]) return (UITextField *)s;
        UITextField *f = [self findTextField:s];
        if (f) return f;
    }
    return nil;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [self currentTheme].isLight ? UIStatusBarStyleDefault : UIStatusBarStyleLightContent;
}

- (NSArray<AMSection *> *)buildSections { return @[]; }

- (NSIndexPath *)editingIndexPath {
    for (UITableViewCell *cell in _tableView.visibleCells) {
        if ([self firstResponderIn:cell]) return [_tableView indexPathForCell:cell];
    }
    return nil;
}

- (BOOL)firstResponderIn:(UIView *)v {
    if (v.isFirstResponder) return YES;
    for (UIView *s in v.subviews) if ([self firstResponderIn:s]) return YES;
    return NO;
}

- (void)reload {
    if (!self.isViewLoaded) return;
    _dirty = NO;
    NSArray<AMSection *> *old = self.sections;
    self.sections = [self buildSections];
    // Keep the keyboard up: when a text field in the table is being edited and the shape of the
    // table is unchanged, refresh every other visible row instead of reloading the whole table.
    NSIndexPath *editing = [self editingIndexPath];
    BOOL sameShape = editing && old.count == self.sections.count;
    for (NSUInteger i = 0; sameShape && i < old.count; i++) sameShape = old[i].rows.count == self.sections[i].rows.count;
    if (sameShape) {
        NSMutableArray *others = [NSMutableArray array];
        for (NSIndexPath *ip in _tableView.indexPathsForVisibleRows) if (![ip isEqual:editing]) [others addObject:ip];
        [UIView performWithoutAnimation:^{
            [self->_tableView reloadRowsAtIndexPaths:others withRowAnimation:UITableViewRowAnimationNone];
        }];
        return;
    }
    [_tableView reloadData];
}

#pragma mark Pull to refresh

- (void)pulled {
    [self refreshPulled:^{ [self->_refresh endRefreshing]; }];
}

- (void)refreshPulled:(void (^)(void))done { [[AMAppModel shared] refresh:done]; }

#pragma mark Search

- (NSArray *)scopes {
    NSMutableArray *s = [NSMutableArray arrayWithObjects:@(AMSearchScopeAll), @(AMSearchScopeSongs), @(AMSearchScopeArtists), @(AMSearchScopeAlbums), nil];
    if (_includePlaylistScope) [s addObject:@(AMSearchScopePlaylists)];
    return s;
}

- (void)updateScopeBar {
    if (!_searchBar) return;
    AMAppModel *m = [AMAppModel shared];
    BOOL show = m.searchQuery.length > 0;
    NSMutableArray *titles = [NSMutableArray array];
    for (NSNumber *s in [self scopes]) [titles addObject:AMTr(AMSearchScopeLabelKey(s.integerValue))];
    _searchBar.scopeButtonTitles = titles;
    NSUInteger idx = [[self scopes] indexOfObject:@(m.searchScope)];
    _searchBar.selectedScopeButtonIndex = idx == NSNotFound ? 0 : idx;
    if (_searchBar.showsScopeBar != show || !_tableView.tableHeaderView) {
        _searchBar.showsScopeBar = show;
        [_searchBar sizeToFit];
        _tableView.tableHeaderView = nil;
        _tableView.tableHeaderView = _searchBar;
    }
}

- (void)syncSearchBar {
    if (!_searchBar) return;
    NSString *q = [AMAppModel shared].searchQuery;
    if (![_searchBar.text isEqualToString:q] && !_searchBar.isFirstResponder) _searchBar.text = q;
    if (!q.length && _searchBar.isFirstResponder && !_searchBar.text.length) {} // keep typing state
    [self updateScopeBar];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [AMAppModel shared].searchQuery = searchText;
    [self updateScopeBar];
    [searchBar becomeFirstResponder];
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar { [searchBar setShowsCancelButton:YES animated:YES]; }
- (void)searchBarTextDidEndEditing:(UISearchBar *)searchBar { [searchBar setShowsCancelButton:NO animated:YES]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = @"";
    [searchBar resignFirstResponder];
    [AMAppModel shared].searchQuery = @"";
    [self updateScopeBar];
}

- (void)searchBar:(UISearchBar *)searchBar selectedScopeButtonIndexDidChange:(NSInteger)selectedScope {
    NSArray *scopes = [self scopes];
    if (selectedScope >= 0 && selectedScope < (NSInteger)scopes.count) [AMAppModel shared].searchScope = [scopes[selectedScope] integerValue];
}

#pragma mark Data source

- (AMRow *)rowAt:(NSIndexPath *)ip {
    if (ip.section >= (NSInteger)_sections.count) return nil;
    AMSection *s = _sections[ip.section];
    return ip.row < (NSInteger)s.rows.count ? s.rows[ip.row] : nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _sections[section].rows.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    return r ? r.height : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *row = [self rowAt:indexPath];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:row.reuse];
    if (!cell) {
        UITableViewCellStyle style = UITableViewCellStyleDefault;
        Class cls = NSClassFromString(row.reuse);
        if ([row.reuse isEqualToString:@"Value1"]) { cls = [UITableViewCell class]; style = UITableViewCellStyleValue1; }
        else if ([row.reuse isEqualToString:@"Subtitle"]) { cls = [UITableViewCell class]; style = UITableViewCellStyleSubtitle; }
        else if (!cls || ![cls isSubclassOfClass:[UITableViewCell class]]) cls = [UITableViewCell class];
        cell = [[cls alloc] initWithStyle:style reuseIdentifier:row.reuse];
    }
    AMTheme *t = [self currentTheme];
    cell.backgroundColor = _grouped ? t.panel : [UIColor clearColor];
    cell.tintColor = t.accent;
    cell.textLabel.textColor = t.text;
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.textLabel.font = AMFont(17, AMWeightRegular);
    cell.detailTextLabel.textColor = t.textMuted;
    cell.imageView.image = nil;
    cell.imageView.tintColor = t.accent;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = row.select ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    UIView *sel = [UIView new];
    sel.backgroundColor = [t.border colorWithAlphaComponent:0.6];
    cell.selectedBackgroundView = sel;
    if ([cell isKindOfClass:[AMMessageCell class]]) ((AMMessageCell *)cell).label.textColor = t.textMuted;
    if ([cell isKindOfClass:[AMPlayControlsCell class]]) [(AMPlayControlsCell *)cell applyTheme:t];
    if ([cell isKindOfClass:[AMResultCell class]]) {
        AMResultCell *rc = (AMResultCell *)cell;
        rc.titleLabel.textColor = t.text;
        rc.subtitleLabel.textColor = t.textMuted;
        [rc.cover applyTheme];
    }
    if (row.configure) row.configure(cell);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AMRow *r = [self rowAt:indexPath];
    if (r.select && !tableView.editing) r.select();
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    AMSection *s = _sections[section];
    if (!s.title.length) return nil;
    AMTheme *t = [self currentTheme];
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 34)];
    v.backgroundColor = _grouped ? [UIColor clearColor] : t.background;
    UILabel *l = AMMakeLabel(AMFont(13, s.headerStyle == AMHeaderAccent ? AMWeightBold : AMWeightRegular),
                             s.headerStyle == AMHeaderAccent ? t.accent : t.textMuted, 1);
    l.text = s.headerStyle == AMHeaderGrouped ? s.title.uppercaseString : s.title;
    l.frame = CGRectMake(_grouped ? 16 : 20, 10, v.bounds.size.width - 40, 20);
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [v addSubview:l];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return _sections[section].title.length ? 34 : (_grouped ? 18 : 0.01);
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    AMSection *s = _sections[section];
    if (!s.footer.length) return [UIView new];
    UILabel *l = AMMakeLabel(AMFont(13, AMWeightRegular), [self currentTheme].textMuted, 0);
    l.text = s.footer;
    UIView *v = [UIView new];
    l.frame = CGRectMake(16, 6, tableView.bounds.size.width - 32, AMTextHeight(s.footer, l.font, tableView.bounds.size.width - 32));
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [v addSubview:l];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    AMSection *s = _sections[section];
    if (s.footer.length) return AMTextHeight(s.footer, AMFont(13, AMWeightRegular), tableView.bounds.size.width - 32) + 14;
    return _grouped ? 8 : 0.01;
}

#pragma mark Editing, swipe actions, long press

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    if (tableView.editing) return r.deletable || r.movable;
    // Swipe actions need UITableViewRowAction (iOS 8+); on iOS 7 the ⋯ menu covers them.
    return r.track != nil && NSClassFromString(@"UITableViewRowAction") != nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    if (tableView.editing) return r.deletable ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
    return UITableViewCellEditingStyleDelete;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    return r.deletable;
}

- (NSArray *)tableView:(UITableView *)tableView editActionsForRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    AMTheme *t = [self currentTheme];
    if (tableView.editing && r.deletable) {
        UITableViewRowAction *del = [UITableViewRowAction rowActionWithStyle:UITableViewRowActionStyleDestructive title:AMTr(@"remove_from_playlist")
                                                                     handler:^(UITableViewRowAction *a, NSIndexPath *ip) { if (r.removeFromPlaylist) r.removeFromPlaylist(); }];
        return @[del];
    }
    if (!r.track) return @[];
    AMTrack *track = r.track;
    UITableViewRowAction *queue = [UITableViewRowAction rowActionWithStyle:UITableViewRowActionStyleNormal title:AMTr(@"add_to_queue")
                                                                   handler:^(UITableViewRowAction *a, NSIndexPath *ip) {
        [[AMAppModel shared] addToQueue:track];
        [tableView setEditing:NO animated:YES];
    }];
    queue.backgroundColor = [UIColor colorWithRed:0.35 green:0.34 blue:0.84 alpha:1];
    UITableViewRowAction *next = [UITableViewRowAction rowActionWithStyle:UITableViewRowActionStyleNormal title:AMTr(@"play_next")
                                                                  handler:^(UITableViewRowAction *a, NSIndexPath *ip) {
        [[AMAppModel shared] playNext:track];
        [tableView setEditing:NO animated:YES];
    }];
    next.backgroundColor = t.accent;
    return @[queue, next];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    AMRow *r = [self rowAt:indexPath];
    if (style == UITableViewCellEditingStyleDelete && r.deletable && r.removeFromPlaylist) r.removeFromPlaylist();
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return [self rowAt:indexPath].movable; }

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section != from.section) return from;
    AMRow *target = [self rowAt:to];
    return target.movable ? to : from;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    AMSection *s = _sections[from.section];
    AMRow *row = s.rows[from.row];
    [s.rows removeObjectAtIndex:from.row];
    [s.rows insertObject:row atIndex:to.row];
    [self rowsMovedInSection:s];
}

- (void)rowsMovedInSection:(AMSection *)section {}

- (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || _tableView.editing) return;
    NSIndexPath *ip = [_tableView indexPathForRowAtPoint:[g locationInView:_tableView]];
    AMRow *r = ip ? [self rowAt:ip] : nil;
    if (!r.track) return;
    AMShowTrackMenu(self, r.track, [_tableView cellForRowAtIndexPath:ip], r.showDownloadActions, YES, r.removeFromPlaylist);
}

#pragma mark Row factories

- (AMRow *)trackRow:(AMTrack *)track artistLinks:(BOOL)links tap:(void (^)(void))tap {
    __weak AMListViewController *weakSelf = self;
    AMRow *row = [AMRow reuse:@"AMTrackCell" height:70 configure:nil select:tap];
    row.track = track;
    __weak AMRow *weakRow = row;
    row.configure = ^(AMTrackCell *cell) {
        AMListViewController *s = weakSelf;
        [cell setTrack:track artistLinks:links theme:[s currentTheme]];
        AMRow *r = weakRow;
        BOOL downloads = r ? r.showDownloadActions : YES;
        void (^remove)(void) = r.removeFromPlaylist;
        cell.onMore = ^(UIView *sender) { AMShowTrackMenu(weakSelf, track, sender, downloads, YES, remove); };
        __weak AMTrackCell *weakCell = cell;
        cell.onArtist = ^{ AMOpenArtistField(weakSelf, track.artist, weakCell.artistLabel); };
    };
    return row;
}

- (AMRow *)messageRow:(NSString *)text {
    CGFloat w = MAX(200, self.view.bounds.size.width - 40);
    return [AMRow reuse:@"AMMessageCell" height:MAX(60, AMTextHeight(text, AMFont(15, AMWeightRegular), w) + 40)
              configure:^(AMMessageCell *c) { c.label.text = text; c.backgroundColor = [UIColor clearColor]; } select:nil];
}

- (AMRow *)artistRow:(AMSummary *)artist {
    return [AMRow reuse:@"AMResultCell" height:66 configure:^(AMResultCell *c) {
        c.roundCover = YES;
        c.cover.placeholderIcon = @"person";
        c.cover.url = [[AMAppModel shared] coverURL:artist.coverTrack];
        c.titleLabel.text = artist.name;
        c.subtitleLabel.text = AMTracksCount(artist.trackCount);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } select:^{ [[AMAppModel shared] openArtist:artist.name]; }];
}

- (AMRow *)albumRow:(AMSummary *)album {
    return [AMRow reuse:@"AMResultCell" height:66 configure:^(AMResultCell *c) {
        c.roundCover = NO;
        c.cover.placeholderIcon = @"album";
        c.cover.url = [[AMAppModel shared] coverURL:album.coverTrack];
        c.titleLabel.text = album.name;
        c.subtitleLabel.text = [NSString stringWithFormat:@"%@ · %@", AMTracksCount(album.trackCount), album.coverTrack.artist];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } select:^{ [[AMAppModel shared] openAlbum:album.name]; }];
}

- (AMRow *)playlistRow:(AMPlaylist *)playlist {
    return [AMRow reuse:@"AMResultCell" height:66 configure:^(AMResultCell *c) {
        AMAppModel *m = [AMAppModel shared];
        c.roundCover = NO;
        c.cover.placeholderIcon = @"playlist_big";
        c.cover.url = [m playlistCovers:playlist limit:1].firstObject;
        c.titleLabel.text = playlist.name;
        NSString *count = AMTracksCount(playlist.songIds.count);
        c.subtitleLabel.text = playlist.creatorName.length ? [NSString stringWithFormat:@"%@ · %@", count, playlist.creatorName] : count;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } select:^{ [[AMAppModel shared] openPlaylist:playlist]; }];
}

- (AMRow *)playControlsRowPlay:(void (^)(void))play shuffle:(void (^)(void))shuffle {
    return [AMRow reuse:@"AMPlayControlsCell" height:70 configure:^(AMPlayControlsCell *c) {
        c.backgroundColor = [UIColor clearColor];
        c.play = play;
        c.shuffle = shuffle;
    } select:nil];
}

- (AMRow *)plainButtonRow:(NSString *)title icon:(NSString *)icon destructive:(BOOL)destructive action:(void (^)(void))action {
    __weak AMListViewController *weakSelf = self;
    return [AMRow reuse:@"Default" height:48 configure:^(UITableViewCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.textLabel.text = title;
        c.textLabel.textColor = destructive ? [UIColor colorWithRed:1 green:0.28 blue:0.34 alpha:1] : t.accent;
        c.imageView.image = icon ? AMIcon(icon) : nil;
        c.imageView.tintColor = c.textLabel.textColor;
    } select:action];
}

- (NSArray<AMSection *> *)resultSectionsWithTracks:(NSArray<AMTrack *> *)tracks artists:(NSArray<AMSummary *> *)artists
                                            albums:(NSArray<AMSummary *> *)albums playlists:(NSArray<AMPlaylist *> *)playlists
                                      browsingList:(NSArray<AMTrack *> *)browsingList showEmpty:(BOOL)showEmpty {
    NSMutableArray *sections = [NSMutableArray array];
    BOOL hasSections = artists.count || albums.count || playlists.count;
    if (artists.count) {
        AMSection *s = [AMSection title:AMTr(@"search_artists_header")];
        for (AMSummary *a in artists) [s.rows addObject:[self artistRow:a]];
        [sections addObject:s];
    }
    if (albums.count) {
        AMSection *s = [AMSection title:AMTr(@"search_albums_header")];
        for (AMSummary *a in albums) [s.rows addObject:[self albumRow:a]];
        [sections addObject:s];
    }
    if (playlists.count) {
        AMSection *s = [AMSection title:AMTr(@"tab_playlists")];
        for (AMPlaylist *p in playlists) [s.rows addObject:[self playlistRow:p]];
        [sections addObject:s];
    }
    if (showEmpty && !tracks.count && !hasSections) {
        AMSection *s = [AMSection title:nil];
        [s.rows addObject:[self messageRow:AMTr(@"no_tracks_found")]];
        [sections addObject:s];
    }
    if (tracks.count) {
        AMSection *s = [AMSection title:hasSections ? AMTr(@"search_songs_header") : nil];
        AMAppModel *m = [AMAppModel shared];
        BOOL links = m.listArtistLinksEnabled;
        for (AMTrack *t in tracks) {
            [s.rows addObject:[self trackRow:t artistLinks:links tap:^{ [[AMAppModel shared] playTrack:t browsingList:browsingList]; }]];
        }
        [sections addObject:s];
    }
    return sections;
}

@end

#pragma mark - Form cells

@implementation AMTextFieldCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:r])) {
        _field = [UITextField new];
        _field.font = AMFont(17, AMWeightRegular);
        _field.clearButtonMode = UITextFieldViewModeWhileEditing;
        [self.contentView addSubview:_field];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _field.frame = CGRectInset(self.contentView.bounds, 16, 4);
}
@end

@implementation AMSwitchCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:r])) {
        _toggle = [UISwitch new];
        [_toggle addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_toggle];
        _titleLabel = AMMakeLabel(AMFont(17, AMWeightRegular), [UIColor whiteColor], 0);
        _hintLabel = AMMakeLabel(AMFont(12, AMWeightRegular), [UIColor grayColor], 0);
        [self.contentView addSubview:_titleLabel];
        [self.contentView addSubview:_hintLabel];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return self;
}
- (void)changed { if (self.onChange) self.onChange(self.toggle.on); }
+ (CGFloat)heightForTitle:(NSString *)title hint:(NSString *)hint width:(CGFloat)width {
    CGFloat w = width - 32 - 51 - 12;
    CGFloat h = AMTextHeight(title, AMFont(17, AMWeightRegular), w) + (hint.length ? 3 + AMTextHeight(hint, AMFont(12, AMWeightRegular), w) : 0);
    return MAX(48, h + 22);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGSize ts = _toggle.bounds.size;
    _toggle.frame = CGRectMake(b.size.width - 16 - ts.width, (b.size.height - ts.height) / 2, ts.width, ts.height);
    CGFloat w = b.size.width - 32 - ts.width - 12;
    CGFloat th = AMTextHeight(_titleLabel.text, _titleLabel.font, w);
    CGFloat hh = _hintLabel.text.length ? AMTextHeight(_hintLabel.text, _hintLabel.font, w) : 0;
    CGFloat y = (b.size.height - th - (hh ? hh + 3 : 0)) / 2;
    _titleLabel.frame = CGRectMake(16, y, w, th);
    _hintLabel.frame = CGRectMake(16, y + th + 3, w, hh);
}
@end
