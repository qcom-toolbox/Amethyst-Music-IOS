#import "AMDetailViewControllers.h"
#import "AMPlayer.h"
#import "AMOffline.h"
#import "AMSheets.h"

/// Declared in AMUI.m.
@interface AMHeroCell : UITableViewCell
@property (nonatomic, strong) AMHeroView *hero;
@end

static UILabel *AMHeroLabel(NSString *text, UIFont *font, CGFloat alpha) {
    UILabel *l = AMMakeLabel(font, [UIColor colorWithWhite:1 alpha:alpha], 0);
    l.text = text;
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

/// A full-width blurred hero row whose height fits its stacked views.
static AMRow *AMHeroRow(UIViewController *vc, NSURL *backdrop, NSArray<UIView *> *stack) {
    AMHeroView *measure = [AMHeroView new];
    measure.stack = stack;
    CGFloat h = [measure heightForWidth:MAX(320, vc.view.bounds.size.width)];
    measure.stack = @[];
    return [AMRow reuse:@"AMHeroCell" height:h configure:^(AMHeroCell *c) {
        c.backgroundColor = [UIColor clearColor];
        c.hero.backdrop = backdrop;
        c.hero.stack = stack;
    } select:nil];
}

static AMCoverView *AMHeroCover(NSURL *url, NSString *placeholder, CGFloat size, CGFloat radius) {
    AMCoverView *c = [[AMCoverView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    c.placeholderIcon = placeholder;
    [c applyTheme];
    c.url = url;
    c.layer.cornerRadius = radius;
    c.clipsToBounds = YES;
    return c;
}

static AMTrack *AMMostRecent(NSArray<AMTrack *> *tracks) {
    AMTrack *best = nil;
    for (AMTrack *t in tracks) if (!best || t.trackId > best.trackId) best = t;
    return best;
}

#pragma mark - Artist

@implementation AMArtistViewController {
    NSString *_name;
    AMArtistBio *_bio;
    BOOL _loadingBio;
    NSString *_bioKey;
}

- (instancetype)initWithName:(NSString *)name {
    if ((self = [super initGrouped:NO])) {
        _name = [name copy];
        self.title = name;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self loadBio];
}

- (void)loadBio {
    AMAppModel *m = [AMAppModel shared];
    NSString *key = [_name stringByAppendingString:m.currentLangCode];
    if ([key isEqualToString:_bioKey]) return;
    _bioKey = key;
    _loadingBio = YES;
    __weak AMArtistViewController *weakSelf = self;
    [AMWikipedia fetchBio:_name lang:m.currentLangCode done:^(AMArtistBio *bio) {
        AMArtistViewController *s = weakSelf;
        if (!s || ![key isEqualToString:s->_bioKey]) return;
        s->_bio = bio;
        s->_loadingBio = NO;
        [s reload];
    }];
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    if (_bioKey) [self loadBio];
    NSArray<AMTrack *> *tracks = [m artistTracks:_name];
    NSURL *banner = [m coverURL:AMMostRecent(tracks)];
    AMSection *s = [AMSection title:nil];
    [s.rows addObject:AMHeroRow(self, banner, @[
        AMHeroCover(banner, @"person", 96, 48),
        AMHeroLabel(_name, AMFont(28, AMWeightHeavy), 1),
        AMHeroLabel(AMTracksCount(tracks.count), AMFont(13, AMWeightRegular), 0.8)])];
    if (tracks.count) {
        [s.rows addObject:[self playControlsRowPlay:^{ [m playAllGenerated:tracks shuffled:NO]; }
                                            shuffle:^{ [m playAllGenerated:tracks shuffled:YES]; }]];
    }
    __weak AMArtistViewController *weakSelf = self;
    NSString *bioText = _loadingBio ? AMTr(@"loading_biography") : (_bio.extract ?: AMTr(@"no_description_available"));
    BOOL muted = _loadingBio || !_bio;
    UIFont *font = AMFont(15, AMWeightRegular);
    CGFloat w = MAX(280, self.view.bounds.size.width - 40);
    [s.rows addObject:[AMRow reuse:@"Bio" height:AMTextHeight(bioText, font, w) + 24 configure:^(UITableViewCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.textLabel.text = bioText;
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = font;
        c.textLabel.textColor = muted ? t.textMuted : t.text;
    } select:nil]];
    if (_bio.pageUrl.length) {
        NSURL *url = [NSURL URLWithString:_bio.pageUrl];
        AMRow *link = [AMRow reuse:@"Link" height:36 configure:^(UITableViewCell *c) {
            c.textLabel.text = AMTr(@"view_on_wikipedia");
            c.textLabel.font = AMFont(13, AMWeightBold);
            c.textLabel.textColor = [weakSelf currentTheme].accent;
        } select:^{ if (url) [[UIApplication sharedApplication] openURL:url]; }];
        [s.rows addObject:link];
    }
    if (!tracks.count) {
        [s.rows addObject:[self messageRow:AMTr(@"no_tracks_found")]];
    } else {
        for (AMTrack *t in tracks) {
            [s.rows addObject:[self trackRow:t artistLinks:NO tap:^{ [m playGeneratedTrack:t inList:tracks]; }]];
        }
    }
    return @[s];
}

@end

#pragma mark - Album

@implementation AMAlbumViewController {
    NSString *_name;
}

- (instancetype)initWithName:(NSString *)name {
    if ((self = [super initGrouped:NO])) {
        _name = [name copy];
        self.title = name;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    NSArray<AMTrack *> *tracks = [m albumTracks:_name];
    AMTrack *recent = AMMostRecent(tracks);
    NSURL *cover = [m coverURL:recent];
    NSMutableArray *stack = [NSMutableArray arrayWithObjects:AMHeroCover(cover, @"album", 120, 12),
                             AMHeroLabel(_name, AMFont(28, AMWeightHeavy), 1), nil];
    if (recent.artist.length) {
        UILabel *artist = AMHeroLabel(AMJoinedArtists(recent.artist), AMFont(15, AMWeightRegular), 0.9);
        if (m.artistLinksEnabled) {
            artist.userInteractionEnabled = YES;
            artist.accessibilityTraits = UIAccessibilityTraitLink;
            AMAddTap(artist, self, @selector(artistTapped:));
        }
        [stack addObject:artist];
    }
    [stack addObject:AMHeroLabel(AMTracksCount(tracks.count), AMFont(13, AMWeightRegular), 0.8)];
    AMSection *s = [AMSection title:nil];
    [s.rows addObject:AMHeroRow(self, cover, stack)];
    if (tracks.count) {
        [s.rows addObject:[self playControlsRowPlay:^{ [m playAllGenerated:tracks shuffled:NO]; }
                                            shuffle:^{ [m playAllGenerated:tracks shuffled:YES]; }]];
        BOOL links = m.listArtistLinksEnabled;
        for (AMTrack *t in tracks) [s.rows addObject:[self trackRow:t artistLinks:links tap:^{ [m playGeneratedTrack:t inList:tracks]; }]];
    } else {
        [s.rows addObject:[self messageRow:AMTr(@"no_tracks_found")]];
    }
    return @[s];
}

- (void)artistTapped:(id)sender {
    // A tap recognizer (iOS 3.2+) or AMAddTap's button (below), sitting inside the label.
    UIView *view = [sender isKindOfClass:[UIView class]] ? [(UIView *)sender superview] : [(UITapGestureRecognizer *)sender view];
    AMTrack *recent = AMMostRecent([[AMAppModel shared] albumTracks:_name]);
    if (recent) AMOpenArtistField(self, recent.artist, view);
}

@end

#pragma mark - Playlist

@implementation AMPlaylistViewController {
    NSInteger _playlistId;
    BOOL _editing;
    BOOL _requested;
}

- (instancetype)initWithPlaylistId:(NSInteger)playlistId {
    if ((self = [super initGrouped:NO])) {
        _playlistId = playlistId;
        self.refreshable = YES;
    }
    return self;
}

- (AMPlaylist *)playlist { return [[AMAppModel shared] playlistWithId:_playlistId]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.allowsSelectionDuringEditing = YES;
    AMPlaylist *p = [self playlist];
    AMAppModel *m = [AMAppModel shared];
    if (p && !m.playlistTracks[@(p.playlistId)]) [m loadPlaylistTracks:p];
}

- (void)refreshPulled:(void (^)(void))done {
    AMPlaylist *p = [self playlist];
    if (p) [[AMAppModel shared] loadPlaylistTracks:p];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), done);
}

- (void)toggleEdit {
    _editing = !_editing;
    [self.tableView setEditing:_editing animated:YES];
    [self reload];
}

- (void)rename {
    AMPlaylist *p = [self playlist];
    if (!p || !_editing) return;
    [AMAlert promptFrom:self title:AMTr(@"playlist_name") text:p.name placeholder:AMTr(@"playlist_name")
                okTitle:AMTr(@"done") cancelTitle:AMTr(@"close") done:^(NSString *text) {
        if (AMTrim(text).length) [[AMAppModel shared] renamePlaylist:p name:AMTrim(text)];
    }];
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    AMPlaylist *p = [self playlist];
    if (!p) {
        self.navigationItem.rightBarButtonItem = nil;
        AMSection *s = [AMSection title:nil];
        AMRow *r = [self messageRow:AMTr(@"no_playlists")];
        r.height = 200;
        [s.rows addObject:r];
        return @[s];
    }
    self.title = p.name;
    BOOL canEdit = [m canEditPlaylist:p];
    if (canEdit) {
        UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:_editing ? AMTr(@"done") : AMTr(@"edit")
                                                              style:_editing ? UIBarButtonItemStyleDone : UIBarButtonItemStylePlain
                                                             target:self action:@selector(toggleEdit)];
        self.navigationItem.rightBarButtonItem = b;
    } else {
        self.navigationItem.rightBarButtonItem = nil;
        if (_editing) { _editing = NO; [self.tableView setEditing:NO animated:NO]; }
    }
    NSArray<AMTrack *> *tracks = m.playlistTracks[@(p.playlistId)] ?: @[];

    AMSection *head = [AMSection title:nil];
    UILabel *name = AMHeroLabel(_editing ? [p.name stringByAppendingString:@" ✎"] : p.name, AMFont(28, AMWeightHeavy), 1);
    if (_editing) {
        name.userInteractionEnabled = YES;
        name.accessibilityTraits = UIAccessibilityTraitButton;
        AMAddTap(name, self, @selector(rename));
    }
    AMMosaicView *mosaic = [[AMMosaicView alloc] initWithFrame:CGRectMake(0, 0, 120, 120)];
    mosaic.layer.cornerRadius = 12;
    mosaic.clipsToBounds = YES;
    mosaic.backgroundColor = [self currentTheme].panel;
    [mosaic setCovers:[m playlistCovers:p limit:4]];
    NSString *meta = [NSString stringWithFormat:@"%@ • %@", AMTracksCount(p.songIds.count),
                      AMTr(p.isPublic ? @"public_playlist" : @"private_playlist")];
    if (p.creatorName.length) meta = [meta stringByAppendingFormat:@" · %@", p.creatorName];
    [head.rows addObject:AMHeroRow(self, [m playlistCovers:p limit:1].firstObject,
                                   @[mosaic, name, AMHeroLabel(meta, AMFont(13, AMWeightRegular), 0.8)])];
    if (tracks.count && !_editing) {
        [head.rows addObject:[self playControlsRowPlay:^{ [m playAllBounded:tracks shuffled:NO]; }
                                               shuffle:^{ [m playAllBounded:tracks shuffled:YES]; }]];
    }
    __weak AMPlaylistViewController *weakSelf = self;
    if (_editing) {
        NSSet *existing = [NSSet setWithArray:[tracks valueForKey:@"trackId"]];
        [head.rows addObject:[self plainButtonRow:AMTr(@"add_song") icon:@"plus_circle" destructive:NO action:^{
            AMPresentSheet([[AMAddSongsViewController alloc] initWithPlaylist:p existing:existing]);
        }]];
        [head.rows addObject:[self plainButtonRow:AMTr(p.isPublic ? @"make_private" : @"make_public")
                                             icon:p.isPublic ? @"lock_open" : @"globe" destructive:NO action:^{
            [m setPlaylist:p public:!p.isPublic];
        }]];
    }
    AMSection *list = [AMSection title:nil];
    if (!tracks.count) {
        if (!p.songIds.count) [list.rows addObject:[self messageRow:AMTr(@"empty_playlist")]];
        else {
            [list.rows addObject:[AMRow reuse:@"Spinner" height:80 configure:^(UITableViewCell *c) {
                UIActivityIndicatorView *spin = (UIActivityIndicatorView *)[c.contentView viewWithTag:99];
                if (!spin) {
                    spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
                    spin.tag = 99;
                    spin.center = CGPointMake(c.contentView.bounds.size.width / 2, 40);
                    spin.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
                    [c.contentView addSubview:spin];
                }
                spin.color = [weakSelf currentTheme].textMuted;
                [spin startAnimating];
            } select:nil]];
        }
    } else {
        BOOL links = m.listArtistLinksEnabled;
        BOOL editing = _editing;
        for (AMTrack *t in tracks) {
            AMRow *r = [self trackRow:t artistLinks:links tap:^{ if (!editing) [m playBoundedTrack:t inList:tracks]; }];
            if (canEdit) {
                r.removeFromPlaylist = ^{ [m removeFromPlaylist:p track:t]; };
                r.movable = editing;
                r.deletable = editing;
            }
            [list.rows addObject:r];
        }
    }
    return @[head, list];
}

- (void)rowsMovedInSection:(AMSection *)section {
    AMPlaylist *p = [self playlist];
    if (!p) return;
    NSMutableArray *tracks = [NSMutableArray array];
    for (AMRow *r in section.rows) if (r.track) [tracks addObject:r.track];
    [[AMAppModel shared] reorderPlaylist:p tracks:tracks];
}

@end

#pragma mark - History

@implementation AMHistoryViewController

- (instancetype)init {
    if ((self = [super initGrouped:NO])) self.title = AMTr(@"recently_played");
    return self;
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    NSArray *history = m.listenHistory;
    AMSection *s = [AMSection title:nil];
    if (!history.count) {
        AMRow *r = [self messageRow:AMTr(@"history_empty")];
        r.height = 120;
        [s.rows addObject:r];
        return @[s];
    }
    [s.rows addObject:[self playControlsRowPlay:^{ [m playAllBounded:history shuffled:NO]; }
                                        shuffle:^{ [m playAllBounded:history shuffled:YES]; }]];
    BOOL links = m.listArtistLinksEnabled;
    for (AMTrack *t in history) [s.rows addObject:[self trackRow:t artistLinks:links tap:^{ [m playBoundedTrack:t inList:history]; }]];
    return @[s];
}

@end

#pragma mark - Equalizer

/// Five vertical sliders with their dB value and frequency.
@interface AMBandsCell : UITableViewCell
@property (nonatomic, copy) void (^onChange)(NSInteger band, NSInteger level);
- (void)updateWithLevels:(NSArray<NSNumber *> *)levels enabled:(BOOL)enabled theme:(AMTheme *)theme;
@end

@implementation AMBandsCell {
    NSMutableArray<UISlider *> *_sliders;
    NSMutableArray<UILabel *> *_values, *_freqs;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:style reuseIdentifier:r])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _sliders = [NSMutableArray array];
        _values = [NSMutableArray array];
        _freqs = [NSMutableArray array];
        NSArray *freqs = [AMEqualizer bandFrequencies];
        for (NSUInteger i = 0; i < 5; i++) {
            UISlider *s = [UISlider new];
            s.minimumValue = [AMEqualizer minLevel];
            s.maximumValue = [AMEqualizer maxLevel];
            s.transform = CGAffineTransformMakeRotation(-M_PI_2);
            s.tag = i;
            [s addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
            [self.contentView addSubview:s];
            [_sliders addObject:s];
            UILabel *v = AMMakeLabel(AMMonoDigitsFont(11), [UIColor grayColor], 1);
            v.textAlignment = NSTextAlignmentCenter;
            [self.contentView addSubview:v];
            [_values addObject:v];
            float hz = [freqs[i] floatValue];
            UILabel *f = AMMakeLabel(AMFont(12, AMWeightSemibold), [UIColor whiteColor], 1);
            f.textAlignment = NSTextAlignmentCenter;
            f.text = hz >= 1000 ? [NSString stringWithFormat:@"%gkHz", hz / 1000] : [NSString stringWithFormat:@"%gHz", hz];
            s.accessibilityLabel = f.text;
            [self.contentView addSubview:f];
            [_freqs addObject:f];
        }
    }
    return self;
}

- (void)changed:(UISlider *)s {
    NSInteger level = (NSInteger)lroundf(s.value);
    _values[s.tag].text = [NSString stringWithFormat:@"%+.1f dB", level / 100.0];
    if (self.onChange) self.onChange(s.tag, level);
}

- (void)updateWithLevels:(NSArray<NSNumber *> *)levels enabled:(BOOL)enabled theme:(AMTheme *)theme {
    for (NSUInteger i = 0; i < 5; i++) {
        UISlider *s = _sliders[i];
        if (!s.tracking) s.value = [levels[i] floatValue];
        s.enabled = enabled;
        s.minimumTrackTintColor = theme.accent;
        s.maximumTrackTintColor = theme.border;
        _values[i].text = [NSString stringWithFormat:@"%+.1f dB", [levels[i] integerValue] / 100.0];
        _values[i].textColor = theme.textMuted;
        _freqs[i].textColor = enabled ? theme.text : theme.textMuted;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width / 5;
    for (NSUInteger i = 0; i < 5; i++) {
        CGFloat cx = w * i + w / 2;
        _values[i].frame = CGRectMake(w * i, 12, w, 16);
        UISlider *s = _sliders[i];
        s.bounds = CGRectMake(0, 0, 220, 34);
        s.center = CGPointMake(cx, 36 + 110);
        _freqs[i].frame = CGRectMake(w * i, 36 + 220 + 8, w, 16);
    }
}
@end

@implementation AMEqualizerViewController

- (instancetype)init {
    if ((self = [super initGrouped:YES])) self.title = AMTr(@"equalizer");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(eqChanged) name:AMEqualizerDidChangeNotification object:nil];
}

- (void)eqChanged {
    // While a slider is being dragged only refresh its value label (rebuilding would cancel the drag).
    for (UITableViewCell *c in self.tableView.visibleCells) {
        if ([c isKindOfClass:[AMBandsCell class]]) {
            for (UIView *v in c.contentView.subviews) if ([v isKindOfClass:[UISlider class]] && ((UISlider *)v).tracking) return;
        }
    }
    [self reload];
}

- (NSArray<AMSection *> *)buildSections {
    AMEqualizer *eq = [AMAppModel shared].player.equalizer;
    __weak AMEqualizerViewController *weakSelf = self;
    BOOL enabled = eq.isEnabled;

    AMSection *toggle = [AMSection title:nil];
    NSString *title = AMTr(@"equalizer");
    [toggle.rows addObject:[AMRow reuse:@"AMSwitchCell" height:[AMSwitchCell heightForTitle:title hint:nil width:self.view.bounds.size.width]
                              configure:^(AMSwitchCell *c) {
        AMTheme *t = [weakSelf currentTheme];
        c.titleLabel.text = title;
        c.titleLabel.textColor = t.text;
        c.hintLabel.text = nil;
        c.toggle.on = enabled;
        c.toggle.onTintColor = t.accent;
        c.onChange = ^(BOOL on) { [eq setEnabled:on]; };
    } select:nil]];

    AMSection *presets = [AMSection title:AMTr(@"presets")];
    presets.headerStyle = AMHeaderGrouped;
    NSArray *names = [AMEqualizer presetNames];
    NSInteger current = eq.currentPreset;
    NSMutableArray *options = [NSMutableArray arrayWithObject:@[@(-1), AMTr(@"custom")]];
    for (NSUInteger i = 0; i < names.count; i++) [options addObject:@[@(i), names[i]]];
    for (NSArray *o in options) {
        NSInteger idx = [o[0] integerValue];
        NSString *name = o[1];
        [presets.rows addObject:[AMRow reuse:@"Default" height:44 configure:^(UITableViewCell *c) {
            AMTheme *t = [weakSelf currentTheme];
            c.textLabel.text = name;
            c.textLabel.textColor = enabled ? t.text : t.textMuted;
            c.accessoryType = current == idx ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } select:enabled && idx >= 0 ? ^{ [eq usePreset:idx]; } : nil]];
    }

    AMSection *bands = [AMSection title:nil];
    NSArray *levels = eq.bandLevels;
    [bands.rows addObject:[AMRow reuse:@"AMBandsCell" height:300 configure:^(AMBandsCell *c) {
        [c updateWithLevels:levels enabled:enabled theme:[weakSelf currentTheme]];
        c.onChange = ^(NSInteger band, NSInteger level) { [eq setBand:band level:level]; };
    } select:nil]];
    AMRow *reset = [self plainButtonRow:AMTr(@"reset") icon:@"reset" destructive:NO action:^{ [eq reset]; }];
    if (!enabled) reset.select = nil;
    [bands.rows addObject:reset];
    return @[toggle, presets, bands];
}

@end

#pragma mark - Bulk download

@implementation AMBulkDownloadViewController

- (instancetype)init {
    if ((self = [super initGrouped:NO])) self.title = AMTr(@"bulk_download");
    return self;
}

- (NSArray<AMSection *> *)buildSections {
    AMAppModel *m = [AMAppModel shared];
    __weak AMBulkDownloadViewController *weakSelf = self;
    NSArray<AMTrack *> *tracks = m.offlineOnlyMode ? m.offlineTracks
        : [m.tracks sortedArrayUsingComparator:^NSComparisonResult(AMTrack *a, AMTrack *b) {
            return [a.title.lowercaseString compare:b.title.lowercaseString];
        }];

    AMSection *head = [AMSection title:nil];
    NSString *hint = AMTr(@"bulk_download_hint");
    CGFloat w = MAX(280, self.view.bounds.size.width - 40);
    [head.rows addObject:[AMRow reuse:@"Bio" height:AMTextHeight(hint, AMFont(13, AMWeightRegular), w) + 20 configure:^(UITableViewCell *c) {
        c.textLabel.text = hint;
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = AMFont(13, AMWeightRegular);
        c.textLabel.textColor = [weakSelf currentTheme].textMuted;
    } select:nil]];
    if (!m.offlineOnlyMode && !m.isBulkDownloading) {
        [head.rows addObject:[self plainButtonRow:AMTr(@"download_all") icon:@"download" destructive:NO action:^{ [m downloadAllTracks]; }]];
        [head.rows addObject:[self plainButtonRow:AMTr(@"refresh_all_downloads") icon:@"refresh" destructive:NO action:^{ [m refreshAllDownloads]; }]];
    }
    if (m.isBulkDownloading) {
        BOOL paused = m.isBulkDownloadPaused;
        [head.rows addObject:[self plainButtonRow:AMTr(paused ? @"resume_downloads" : @"pause_downloads") icon:paused ? @"play" : @"pause"
                                      destructive:NO action:^{ [m toggleBulkDownloadPause]; }]];
        [head.rows addObject:[self plainButtonRow:AMTr(@"cancel_all_downloads") icon:@"xmark" destructive:YES action:^{ [m cancelBulkDownload]; }]];
    }

    AMSection *list = [AMSection title:nil];
    if (!tracks.count) [list.rows addObject:[self messageRow:AMTr(@"no_tracks_found")]];
    NSSet *downloadedIds = m.downloadedIds, *downloadingIds = m.downloadingIds;
    NSDictionary *progress = m.downloadProgress;
    for (AMTrack *t in tracks) {
        BOOL downloaded = [downloadedIds containsObject:@(t.trackId)];
        BOOL downloading = [downloadingIds containsObject:@(t.trackId)];
        NSNumber *p = progress[@(t.trackId)];
        [list.rows addObject:[AMRow reuse:@"AMResultCell" height:66 configure:^(AMResultCell *c) {
            AMTheme *th = [weakSelf currentTheme];
            c.roundCover = NO;
            c.coverSize = 44;
            c.cover.placeholderIcon = @"note_big";
            c.cover.url = [m coverURL:t];
            c.titleLabel.text = t.title;
            c.subtitleLabel.text = downloading && p ? [NSString stringWithFormat:@"%@ · %d%%", t.artist, (int)lround(p.doubleValue * 100)] : t.artist;
            c.backgroundColor = downloaded ? [th.accent colorWithAlphaComponent:0.15] : [UIColor clearColor];
            if (downloading) {
                UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
                spin.color = th.textMuted;
                [spin startAnimating];
                c.accessoryView = spin;
                c.trailingIcon = nil;
            } else {
                UIImageView *icon = [[UIImageView alloc] initWithImage:AMIcon(downloaded ? @"check_circle" : @"download")];
                icon.tintColor = downloaded ? th.accent : th.textMuted;
                icon.isAccessibilityElement = YES;
                icon.accessibilityLabel = AMTr(downloaded ? @"remove_download" : @"download");
                c.trailingIcon = icon;
            }
        } select:downloading ? nil : ^{
            if (downloaded) [m removeDownload:t]; else [m downloadTrack:t];
        }]];
    }
    return @[head, list];
}

@end
