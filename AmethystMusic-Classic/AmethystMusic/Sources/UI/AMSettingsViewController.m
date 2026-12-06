#import "AMSettingsViewController.h"
#import "AMMainTabController.h"
#import "AMSheets.h"
#import "AMEqualizer.h"

static UIColor *AMGreen(void) { return [UIColor colorWithRed:0.2 green:0.78 blue:0.35 alpha:1]; }
static UIColor *AMRed(void) { return [UIColor colorWithRed:1 green:0.28 blue:0.34 alpha:1]; }

/// A rainbow disc for the Dynamic preset (an angular gradient drawn as thin wedges).
static UIImage *AMRainbowDisc(CGFloat size) {
    static UIImage *cached;
    if (cached) return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGPoint c = CGPointMake(size / 2, size / 2);
    NSArray *stops = @[[UIColor purpleColor], [UIColor blueColor], [UIColor colorWithRed:0.19 green:0.69 blue:0.78 alpha:1],
                       [UIColor colorWithRed:1 green:0.18 blue:0.33 alpha:1], [UIColor orangeColor], [UIColor purpleColor]];
    int steps = 180;
    for (int i = 0; i < steps; i++) {
        CGFloat f = (CGFloat)i / steps * (stops.count - 1);
        NSUInteger k = MIN((NSUInteger)f, stops.count - 2);
        CGFloat t = f - k, r1, g1, b1, a1, r2, g2, b2, a2;
        [stops[k] getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
        [stops[k + 1] getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
        CGContextSetRGBFillColor(ctx, r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t, 1);
        CGFloat a0 = (CGFloat)i / steps * 2 * M_PI - M_PI_2, a1x = (CGFloat)(i + 1.5) / steps * 2 * M_PI - M_PI_2;
        CGContextMoveToPoint(ctx, c.x, c.y);
        CGContextAddArc(ctx, c.x, c.y, size / 2, a0, a1x, 0);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    }
    cached = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return cached;
}

#pragma mark - Theme swatches

@interface AMSwatchRowCell : UITableViewCell
- (void)setPresets:(NSArray<AMThemePreset *> *)presets selected:(BOOL (^)(AMThemePreset *))selected
          onSelect:(void (^)(AMThemePreset *))onSelect theme:(AMTheme *)theme;
@end

@implementation AMSwatchRowCell {
    UIScrollView *_scroll;
    NSArray *_presets;
    void (^_onSelect)(AMThemePreset *);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _scroll = [UIScrollView new];
        _scroll.showsHorizontalScrollIndicator = NO;
        _scroll.scrollsToTop = NO;
        [self.contentView addSubview:_scroll];
    }
    return self;
}

- (void)setPresets:(NSArray<AMThemePreset *> *)presets selected:(BOOL (^)(AMThemePreset *))selected
          onSelect:(void (^)(AMThemePreset *))onSelect theme:(AMTheme *)theme {
    CGPoint offset = _scroll.contentOffset;
    for (UIView *v in _scroll.subviews.copy) [v removeFromSuperview];
    _presets = presets;
    _onSelect = [onSelect copy];
    CGFloat x = 12;
    for (NSUInteger i = 0; i < presets.count; i++) {
        AMThemePreset *p = presets[i];
        BOOL on = selected(p);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 6, 72, 80);
        b.tag = i;
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        b.accessibilityLabel = p.name;
        b.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
        UIView *disc = [[UIView alloc] initWithFrame:CGRectMake(10, 0, 52, 52)];
        disc.userInteractionEnabled = NO;
        disc.layer.cornerRadius = 26;
        disc.clipsToBounds = YES;
        AMRGB bg = AMRGBFromARGB(p.background);
        if (p.isDynamic) {
            UIImageView *img = [[UIImageView alloc] initWithImage:AMRainbowDisc(52)];
            img.frame = disc.bounds;
            [disc addSubview:img];
        } else disc.backgroundColor = AMRGBColor(bg);
        disc.layer.borderWidth = on ? 3 : 1;
        disc.layer.borderColor = (on ? theme.accent : theme.border).CGColor;
        if (on) {
            UIImageView *check = [[UIImageView alloc] initWithImage:AMIcon(@"check")];
            check.tintColor = p.isDynamic ? [UIColor whiteColor] : [AMTheme themeWithBackground:bg harmony:p.useHarmony].accent;
            check.center = CGPointMake(26, 26);
            [disc addSubview:check];
        }
        [b addSubview:disc];
        UILabel *l = AMMakeLabel(AMFont(11, on ? AMWeightBold : AMWeightRegular), on ? theme.accent : theme.textMuted, 1);
        l.text = p.name;
        l.textAlignment = NSTextAlignmentCenter;
        l.frame = CGRectMake(0, 58, 72, 16);
        [b addSubview:l];
        [_scroll addSubview:b];
        x += 72 + 14;
    }
    _scroll.contentSize = CGSizeMake(x, 92);
    _scroll.contentOffset = offset;
}

- (void)tapped:(UIButton *)b { if (_onSelect && b.tag < (NSInteger)_presets.count) _onSelect(_presets[b.tag]); }

- (void)layoutSubviews {
    [super layoutSubviews];
    _scroll.frame = self.contentView.bounds;
}
@end

#pragma mark - Genre chips

@interface AMChipsCell : UITableViewCell
+ (CGFloat)heightForGenres:(NSArray<NSString *> *)genres width:(CGFloat)width;
- (void)setGenres:(NSArray<NSString *> *)genres ignored:(NSSet<NSString *> *)ignored theme:(AMTheme *)theme
          onToggle:(void (^)(NSString *genre, BOOL ignore))onToggle;
@end

static NSString *AMChipLabel(NSString *g) { return [g isEqualToString:AMUntaggedGenre] ? AMTr(@"genre_other") : g; }
static CGFloat AMChipWidth(NSString *g) {
    return ceil([AMChipLabel(g) sizeWithAttributes:@{NSFontAttributeName: AMFont(13, AMWeightRegular)}].width) + 24 + 16;
}

@implementation AMChipsCell {
    NSArray *_genres;
    NSSet *_ignored;
    void (^_onToggle)(NSString *, BOOL);
}

+ (CGFloat)heightForGenres:(NSArray<NSString *> *)genres width:(CGFloat)width {
    CGFloat x = 0, y = 0, inner = width - 32;
    for (NSString *g in genres) {
        CGFloat w = MIN(AMChipWidth(g), inner);
        if (x + w > inner && x > 0) { x = 0; y += 32 + 8; }
        x += w + 8;
    }
    return y + 32 + 20;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) self.selectionStyle = UITableViewCellSelectionStyleNone;
    return self;
}

- (void)setGenres:(NSArray<NSString *> *)genres ignored:(NSSet<NSString *> *)ignored theme:(AMTheme *)theme
          onToggle:(void (^)(NSString *, BOOL))onToggle {
    _genres = genres;
    _ignored = ignored;
    _onToggle = [onToggle copy];
    for (UIView *v in self.contentView.subviews.copy) [v removeFromSuperview];
    for (NSUInteger i = 0; i < genres.count; i++) {
        NSString *g = genres[i];
        BOOL on = [ignored containsObject:g];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = i;
        b.titleLabel.font = AMFont(13, AMWeightRegular);
        [b setTitle:AMChipLabel(g) forState:UIControlStateNormal];
        [b setTitleColor:on ? theme.accent : theme.text forState:UIControlStateNormal];
        if (on) {
            [b setImage:AMIcon(@"eye_slash") forState:UIControlStateNormal];
            b.tintColor = theme.accent;
            b.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 0);
        }
        b.backgroundColor = on ? [theme.accent colorWithAlphaComponent:0.2] : [UIColor clearColor];
        b.layer.cornerRadius = 16;
        b.layer.borderWidth = 1;
        b.layer.borderColor = (on ? theme.accent : theme.border).CGColor;
        b.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:b];
    }
    [self setNeedsLayout];
}

- (void)tapped:(UIButton *)b {
    NSString *g = _genres[b.tag];
    if (_onToggle) _onToggle(g, ![_ignored containsObject:g]);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat inner = self.contentView.bounds.size.width - 32, x = 0, y = 0;
    NSArray *buttons = self.contentView.subviews;
    for (NSUInteger i = 0; i < buttons.count && i < _genres.count; i++) {
        UIButton *b = buttons[i];
        CGFloat w = MIN(AMChipWidth(_genres[b.tag]) + ([_ignored containsObject:_genres[b.tag]] ? 16 : 0), inner);
        if (x + w > inner && x > 0) { x = 0; y += 32 + 8; }
        b.frame = CGRectMake(16 + x, 10 + y, w, 32);
        x += w + 8;
    }
}
@end

#pragma mark - Speed slider

@interface AMSpeedCell : UITableViewCell
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *title, *hint, *value;
@property (nonatomic, copy) void (^onChange)(NSInteger index);
@end

@implementation AMSpeedCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _title = AMMakeLabel(AMFont(17, AMWeightRegular), [UIColor whiteColor], 1);
        _hint = AMMakeLabel(AMFont(12, AMWeightRegular), [UIColor grayColor], 0);
        _value = AMMakeLabel(AMMonoDigitsFont(17), [UIColor whiteColor], 1);
        _value.textAlignment = NSTextAlignmentRight;
        _slider = [UISlider new];
        [_slider addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        for (UIView *v in @[_title, _hint, _value, _slider]) [self.contentView addSubview:v];
    }
    return self;
}
- (void)changed {
    NSInteger i = lroundf(_slider.value);
    if (self.onChange) self.onChange(i);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    _value.frame = CGRectMake(w - 16 - 60, 12, 60, 22);
    _title.frame = CGRectMake(16, 10, w - 32 - 64, 22);
    CGFloat hh = AMTextHeight(_hint.text, _hint.font, w - 32 - 64);
    _hint.frame = CGRectMake(16, 34, w - 32 - 64, hh);
    _slider.frame = CGRectMake(16, 34 + hh + 8, w - 32, 34);
}
@end

#pragma mark - Settings

@implementation AMSettingsViewController

- (instancetype)init {
    if ((self = [super initGrouped:YES])) {
        self.showsSearch = YES;
        self.refreshable = YES;
        self.includePlaylistScope = ![AMAppModel shared].offlineOnlyMode;
        self.title = AMTr(@"tab_settings");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    AMInstallHeaderItems(self, NO);
}

- (void)refreshPulled:(void (^)(void))done {
    AMAppModel *m = [AMAppModel shared];
    [m recheckConnection];
    __block void (^poll)(void);
    __block int tries = 0;
    void (^p)(void) = ^{
        if (m.isCheckingConnection && tries++ < 100) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
        } else { done(); poll = nil; }
    };
    poll = p;
    p();
}

- (NSString *)version {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.2";
}

- (BOOL)query:(NSString *)q matches:(NSArray<NSString *> *)keys {
    if (!q.length) return YES;
    for (NSString *k in keys) if (AMSearchMatches(k, q)) return YES;
    return NO;
}

- (NSArray<NSString *> *)languageNames {
    NSMutableArray *a = [NSMutableArray array];
    for (NSArray *l in [AMLocalization supported]) [a addObject:AMTr(l[1])];
    return a;
}

- (BOOL)anySettingMatches:(NSString *)q {
    NSMutableArray *keys = [NSMutableArray array];
    for (NSString *k in @[@"upload", @"language", @"theme_selection", @"audio", @"equalizer", @"default_playback_speed", @"cache",
                          @"refresh_cache", @"bulk_download", @"header_history", @"recently_played", @"tab_library", @"artist_links",
                          @"artist_links_lists", @"ignored_genres", @"connection", @"check_connection", @"admin", @"account",
                          @"logout", @"version"]) [keys addObject:AMTr(k)];
    [keys addObject:[self version]];
    [keys addObjectsFromArray:[self languageNames]];
    return [self query:q matches:keys];
}

#pragma mark Row helpers

- (AMRow *)iconRow:(NSString *)title icon:(NSString *)icon accessory:(BOOL)chevron color:(UIColor *)color action:(void (^)(void))action {
    __weak AMSettingsViewController *weakSelf = self;
    return [AMRow reuse:@"Default" height:44 configure:^(UITableViewCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.textLabel.text = title;
        c.textLabel.textColor = color ?: t.text;
        c.imageView.image = AMIcon(icon);
        c.imageView.tintColor = color ?: t.accent;
        if (chevron) c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } select:action];
}

- (AMRow *)switchRow:(NSString *)title hint:(NSString *)hint on:(BOOL)on enabled:(BOOL)enabled change:(void (^)(BOOL))change {
    __weak AMSettingsViewController *weakSelf = self;
    CGFloat h = [AMSwitchCell heightForTitle:title hint:hint width:self.view.bounds.size.width];
    return [AMRow reuse:@"AMSwitchCell" height:h configure:^(AMSwitchCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.titleLabel.text = title;
        c.titleLabel.textColor = enabled ? t.text : t.textMuted;
        c.hintLabel.text = hint;
        c.hintLabel.textColor = t.textMuted;
        c.toggle.on = on;
        c.toggle.enabled = enabled;
        c.toggle.onTintColor = t.accent;
        c.onChange = change;
    } select:nil];
}

- (AMRow *)valueRow:(NSString *)title value:(NSString *)value {
    return [AMRow reuse:@"Value1" height:44 configure:^(UITableViewCell *c) {
        c.textLabel.text = title;
        c.detailTextLabel.text = value;
    } select:nil];
}

- (AMRow *)textRow:(NSString *)text font:(UIFont *)font muted:(BOOL)muted {
    __weak AMSettingsViewController *weakSelf = self;
    CGFloat w = MAX(260, self.view.bounds.size.width - 32);
    return [AMRow reuse:@"MultiLine" height:AMTextHeight(text, font, w) + 20 configure:^(UITableViewCell *c) {
        c.textLabel.text = text;
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = font;
        c.textLabel.textColor = muted ? [weakSelf currentTheme].textMuted : [weakSelf currentTheme].text;
    } select:nil];
}

- (AMSection *)section:(NSString *)title {
    AMSection *s = [AMSection title:title];
    s.headerStyle = AMHeaderGrouped;
    return s;
}

#pragma mark Sections

- (void)showLanguages {
    AMAppModel *m = [AMAppModel shared];
    NSMutableArray *b = [NSMutableArray array];
    NSString *current = m.language;
    [b addObject:[AMAlertButton title:[(current.length ? @"" : @"✓ ") stringByAppendingString:@"System"] handler:^{ [m setLanguageCode:@""]; }]];
    for (NSArray *l in [AMLocalization supported]) {
        NSString *code = l[0];
        NSString *name = AMTr(l[1]);
        if ([code isEqualToString:current]) name = [@"✓ " stringByAppendingString:name];
        [b addObject:[AMAlertButton title:name handler:^{ [m setLanguageCode:code]; }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:self title:AMTr(@"language") message:nil buttons:b sourceView:nil];
}

- (NSString *)languageLabel {
    AMAppModel *m = [AMAppModel shared];
    if (!m.language.length) return @"System";
    for (NSArray *l in [AMLocalization supported]) if ([l[0] isEqualToString:m.language]) return AMTr(l[1]);
    return m.language;
}

- (void)appendSettings:(NSMutableArray *)sections query:(NSString *)q offline:(BOOL)offline {
    AMAppModel *m = [AMAppModel shared];
    AMTheme *t = [self currentTheme];
    __weak AMSettingsViewController *weakSelf = self;

    if (!offline && [self query:q matches:@[AMTr(@"upload")]]) {
        AMSection *s = [self section:nil];
        [s.rows addObject:[self iconRow:AMTr(@"upload") icon:@"upload" accessory:NO color:nil action:^{
            AMPresentSheet([AMUploadViewController new]);
        }]];
        [sections addObject:s];
    }

    NSMutableArray *langKeys = [NSMutableArray arrayWithObject:AMTr(@"language")];
    [langKeys addObjectsFromArray:[self languageNames]];
    if ([self query:q matches:langKeys]) {
        AMSection *s = [self section:AMTr(@"language")];
        NSString *label = [self languageLabel];
        [s.rows addObject:[AMRow reuse:@"Value1" height:44 configure:^(UITableViewCell *c) {
            c.textLabel.text = AMTr(@"language");
            c.detailTextLabel.text = label;
            c.imageView.image = AMIcon(@"globe");
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } select:^{ [weakSelf showLanguages]; }]];
        [sections addObject:s];
    }

    NSMutableArray *themeKeys = [NSMutableArray arrayWithObjects:AMTr(@"theme_selection"), AMTr(@"dynamic_theme_full_player_only"),
                                 AMTr(@"dynamic_theme_full_player_only_hint"), nil];
    for (AMThemePreset *p in [AMThemePreset all]) [themeKeys addObject:p.name];
    if ([self query:q matches:themeKeys]) {
        AMSection *s = [self section:AMTr(@"theme_selection")];
        BOOL dynamic = m.dynamicThemeEnabled;
        uint32_t bg = m.backgroundColor;
        BOOL harmony = m.useHarmony;
        [s.rows addObject:[AMRow reuse:@"AMSwatchRowCell" height:96 configure:^(AMSwatchRowCell *c) {
            [c setPresets:[AMThemePreset all] selected:^BOOL(AMThemePreset *p) {
                if (dynamic) return p.isDynamic;
                return !p.isDynamic && p.background == bg && p.useHarmony == harmony;
            } onSelect:^(AMThemePreset *p) {
                [m setThemeBackground:p.background harmony:p.useHarmony dynamic:p.isDynamic];
            } theme:[weakSelf currentTheme]];
        } select:nil]];
        if (dynamic) {
            [s.rows addObject:[self textRow:[NSString stringWithFormat:@"%@\n%@", AMTr(@"dynamic_theme_fallback"), AMTr(@"dynamic_theme_fallback_hint")]
                                       font:AMFont(14, AMWeightRegular) muted:NO]];
            NSMutableArray *fixed = [NSMutableArray array];
            for (AMThemePreset *p in [AMThemePreset all]) if (!p.isDynamic) [fixed addObject:p];
            uint32_t fb = m.dynamicFallbackColor;
            BOOL fbh = m.dynamicFallbackHarmony;
            [s.rows addObject:[AMRow reuse:@"AMSwatchRowCell" height:96 configure:^(AMSwatchRowCell *c) {
                [c setPresets:fixed selected:^BOOL(AMThemePreset *p) {
                    return p.background == fb && p.useHarmony == fbh;
                } onSelect:^(AMThemePreset *p) {
                    [m setDynamicFallback:p.background harmony:p.useHarmony];
                } theme:[weakSelf currentTheme]];
            } select:nil]];
        } else {
            [s.rows addObject:[self switchRow:AMTr(@"dynamic_theme_full_player_only") hint:AMTr(@"dynamic_theme_full_player_only_hint")
                                           on:m.dynamicThemeFullPlayerOnly enabled:YES change:^(BOOL on) { [m setDynamicFullPlayerOnly:on]; }]];
        }
        [sections addObject:s];
    }

    if ([self query:q matches:@[AMTr(@"audio"), AMTr(@"equalizer"), AMTr(@"default_playback_speed"), AMTr(@"default_playback_speed_description")]]) {
        AMSection *s = [self section:AMTr(@"audio")];
        if ([AMEqualizer isSupported]) { // iOS 6+
            [s.rows addObject:[self iconRow:AMTr(@"equalizer") icon:@"equalizer" accessory:YES color:nil action:^{ [m push:AMRouteEqualizer]; }]];
        }
        NSArray *speeds = AMPlaybackSpeeds();
        NSUInteger idx = [speeds indexOfObject:@(m.defaultPlaybackSpeed)];
        if (idx == NSNotFound) idx = 2;
        NSString *hint = AMTr(@"default_playback_speed_description");
        CGFloat h = 34 + AMTextHeight(hint, AMFont(12, AMWeightRegular), self.view.bounds.size.width - 32 - 64) + 8 + 34 + 10;
        float current = m.defaultPlaybackSpeed;
        [s.rows addObject:[AMRow reuse:@"AMSpeedCell" height:h configure:^(AMSpeedCell *c) {
            AMTheme *th = [weakSelf currentTheme];
            c.title.text = AMTr(@"default_playback_speed");
            c.title.textColor = th.text;
            c.hint.text = hint;
            c.hint.textColor = th.textMuted;
            c.value.text = AMFormatSpeed(current);
            c.value.textColor = th.accent;
            c.slider.minimumValue = 0;
            c.slider.maximumValue = speeds.count - 1;
            if (!c.slider.tracking) c.slider.value = idx;
            c.slider.minimumTrackTintColor = th.accent;
            c.slider.accessibilityLabel = AMTr(@"default_playback_speed");
            c.slider.accessibilityValue = AMFormatSpeed(current);
            __weak AMSpeedCell *wc = c;
            c.onChange = ^(NSInteger i) {
                i = MAX(0, MIN((NSInteger)speeds.count - 1, i));
                wc.value.text = AMFormatSpeed([speeds[i] floatValue]);
                if (!wc.slider.tracking) wc.slider.value = i;
                if ([speeds[i] floatValue] != [AMAppModel shared].defaultPlaybackSpeed) [m setDefaultSpeed:[speeds[i] floatValue]];
            };
        } select:nil]];
        [sections addObject:s];
    }

    if ([self query:q matches:@[AMTr(@"cache"), AMTr(@"refresh_cache"), AMTr(@"bulk_download")]]) {
        AMSection *s = [self section:AMTr(@"cache")];
        if (!offline) [s.rows addObject:[self iconRow:AMTr(@"refresh_cache") icon:@"refresh" accessory:NO color:nil action:^{ [m refreshCache]; }]];
        [s.rows addObject:[self iconRow:AMTr(@"bulk_download") icon:@"bulk" accessory:YES color:nil action:^{ [m push:AMRouteBulkDownload]; }]];
        [sections addObject:s];
    }

    if (!offline && [self query:q matches:@[AMTr(@"header_history"), AMTr(@"recently_played")]]) {
        AMSection *s = [self section:AMTr(@"header_history")];
        [s.rows addObject:[self iconRow:AMTr(@"recently_played") icon:@"history" accessory:YES color:nil action:^{ [m openHistory]; }]];
        [sections addObject:s];
    }

    if ([self query:q matches:@[AMTr(@"tab_library"), AMTr(@"artist_links"), AMTr(@"artist_links_hint"), AMTr(@"artist_links_lists"), AMTr(@"artist_links_lists_hint")]]) {
        AMSection *s = [self section:AMTr(@"tab_library")];
        [s.rows addObject:[self switchRow:AMTr(@"artist_links") hint:AMTr(@"artist_links_hint") on:m.artistLinksEnabled enabled:YES
                                   change:^(BOOL on) { [m setArtistLinks:on]; }]];
        [s.rows addObject:[self switchRow:AMTr(@"artist_links_lists") hint:AMTr(@"artist_links_lists_hint") on:m.artistLinksInListsEnabled
                                  enabled:m.artistLinksEnabled change:^(BOOL on) { [m setArtistLinksInLists:on]; }]];
        [sections addObject:s];
    }

    NSMutableArray *genreKeys = [NSMutableArray arrayWithObjects:AMTr(@"ignored_genres"), AMTr(@"ignored_genres_hint"), nil];
    [genreKeys addObjectsFromArray:m.ignorableGenres];
    if ([self query:q matches:genreKeys]) {
        AMSection *s = [self section:AMTr(@"ignored_genres")];
        s.footer = AMTr(@"ignored_genres_hint");
        NSArray *genres = m.ignorableGenres;
        if (!genres.count) {
            [s.rows addObject:[self textRow:AMTr(@"ignored_genres_none_available") font:AMFont(15, AMWeightRegular) muted:YES]];
        } else {
            NSSet *ignored = m.ignoredGenres;
            [s.rows addObject:[AMRow reuse:@"AMChipsCell" height:[AMChipsCell heightForGenres:genres width:self.view.bounds.size.width + 0]
                                 configure:^(AMChipsCell *c) {
                [c setGenres:genres ignored:ignored theme:[weakSelf currentTheme] onToggle:^(NSString *g, BOOL ignore) {
                    [m setGenre:g ignored:ignore];
                }];
            } select:nil]];
            if (ignored.count) {
                [s.rows addObject:[AMRow reuse:@"Default" height:44 configure:^(UITableViewCell *c) {
                    c.textLabel.text = AMTr(@"ignored_genres_clear");
                    c.textLabel.textColor = [weakSelf currentTheme].accent;
                } select:^{ [m clearIgnoredGenres]; }]];
            }
        }
        [sections addObject:s];
    }

    if ([self query:q matches:@[AMTr(@"connection"), AMTr(@"check_connection"), AMTr(@"connection_online"), AMTr(@"connection_offline")]]) {
        AMSection *s = [self section:AMTr(@"connection")];
        BOOL online = m.isOnline, checking = m.isCheckingConnection;
        [s.rows addObject:[AMRow reuse:@"Value1" height:44 configure:^(UITableViewCell *c) {
            c.textLabel.text = AMTr(@"check_connection");
            c.textLabel.textColor = t.accent;
            c.imageView.image = AMIcon(online ? @"wifi" : @"wifi_off");
            if (checking) {
                UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
                spin.color = [weakSelf currentTheme].textMuted;
                [spin startAnimating];
                c.accessoryView = spin;
                c.detailTextLabel.text = nil;
            } else {
                c.detailTextLabel.text = AMTr(online ? @"connection_online" : @"connection_offline");
                c.detailTextLabel.textColor = online ? AMGreen() : AMRed();
            }
        } select:checking ? nil : ^{ [m recheckConnection]; }]];
        [sections addObject:s];
    }

    if (m.isAdmin && [self query:q matches:@[AMTr(@"admin"), AMTr(@"admin_mode"), AMTr(@"admin_mode_hint")]]) {
        AMSection *s = [self section:AMTr(@"admin")];
        [s.rows addObject:[self switchRow:AMTr(@"admin_mode") hint:AMTr(@"admin_mode_hint") on:m.adminModeEnabled enabled:YES
                                   change:^(BOOL on) { [m setAdminMode:on]; }]];
        [sections addObject:s];
    }

    if (!offline && [self query:q matches:@[AMTr(@"account"), AMTr(@"logout")]]) {
        AMSection *s = [self section:AMTr(@"account")];
        NSString *user = m.prefs.savedUsername;
        if (user.length) [s.rows addObject:[self valueRow:AMTr(@"username") value:user]];
        [s.rows addObject:[self iconRow:AMTr(@"logout") icon:@"logout" accessory:NO color:AMRed() action:^{
            AMSettingsViewController *x = weakSelf;
            if (!x) return;
            [AMAlert showSheetFrom:x title:AMTr(@"logout") message:nil buttons:@[
                [AMAlertButton destructive:AMTr(@"logout") handler:^{ [m logout]; }],
                [AMAlertButton cancel:AMTr(@"cancel") handler:nil]] sourceView:nil];
        }]];
        [sections addObject:s];
    }

    NSString *version = [self version];
    if ([self query:q matches:@[AMTr(@"version"), version]]) {
        AMSection *s = [self section:AMTr(@"version")];
        [s.rows addObject:[self valueRow:AMTr(@"version") value:version]];
        NSString *about = [@[AMTr(@"about_made_by"), AMTr(@"about_backend"), AMTr(@"about_mysql"), AMTr(@"about_copyright")] componentsJoinedByString:@"\n"];
        [s.rows addObject:[self textRow:about font:AMFont(12, AMWeightRegular) muted:YES]];
        [sections addObject:s];
    }
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    BOOL offline = m.offlineOnlyMode;
    NSString *q = AMSearchPrepare(m.searchQuery);
    BOOL searching = q.length > 0;
    NSMutableArray *sections = [NSMutableArray array];
    if (!searching || m.searchScope == AMSearchScopeAll) [self appendSettings:sections query:q offline:offline];
    if (searching) {
        NSArray *tracks = offline ? m.filteredOfflineTracks : m.filteredTracks;
        NSArray *artists = offline ? m.filteredOfflineArtists : m.filteredArtists;
        NSArray *albums = offline ? m.filteredOfflineAlbums : m.filteredAlbums;
        NSArray *playlists = offline ? @[] : m.filteredPlaylists;
        NSArray *results = [self resultSectionsWithTracks:tracks artists:artists albums:albums playlists:playlists browsingList:nil showEmpty:NO];
        for (AMSection *s in results) {
            if (!s.title && tracks.count) s.title = AMTr(@"search_songs_header");
            s.headerStyle = AMHeaderAccent;
        }
        [sections addObjectsFromArray:results];
        if (!tracks.count && !artists.count && !albums.count && !playlists.count && ![self anySettingMatches:q]) {
            AMSection *s = [AMSection title:nil];
            [s.rows addObject:[self messageRow:AMTrf(@"search_no_results", AMTrim(m.searchQuery))]];
            [sections addObject:s];
        }
    }
    return sections;
}

@end
