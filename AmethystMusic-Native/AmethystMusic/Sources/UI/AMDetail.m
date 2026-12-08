#import "AMDetail.h"
#import "AMForms.h"
#import "AMOffline.h"
#import "AMEqualizer.h"

/// Play / Shuffle buttons as the table's header (under an optional cover header).
static void AMSetHeader(UITableView *table, UIView *cover, NSArray<AMTrack *> *tracks, void (^play)(BOOL shuffled)) {
    CGFloat w = table.bounds.size.width;
    UIView *bar = tracks.count ? AMPlayShuffleBar(w, ^{ play(NO); }, ^{ play(YES); }) : nil;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, cover.bounds.size.height + bar.bounds.size.height)];
    if (cover) [header addSubview:cover];
    if (bar) {
        bar.frame = CGRectMake(0, cover.bounds.size.height, w, bar.bounds.size.height);
        [header addSubview:bar];
    }
    table.tableHeaderView = header;
}

#pragma mark - Artist

@implementation AMArtistViewController {
    NSString *_name;
    NSString *_bioKey;
    AMArtistBio *_bio;
    BOOL _loadingBio;
    NSUInteger _headerCount;
}

- (instancetype)initWithName:(NSString *)name {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _name = [name copy];
        self.title = _name;
        _headerCount = NSNotFound;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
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
        [s setNeedsReload];
    }];
}

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    NSArray<AMTrack *> *tracks = [m artistTracks:_name];
    if (_headerCount != tracks.count) {
        _headerCount = tracks.count;
        UIView *cover = AMCoverHeader([m coverURL:tracks.firstObject], _name, AMTracksCount(tracks.count), YES, self.tableView.bounds.size.width);
        AMSetHeader(self.tableView, cover, tracks, ^(BOOL shuffled) { [[AMAppModel shared] playAllGenerated:tracks shuffled:shuffled]; });
    }
    NSMutableArray *sections = [NSMutableArray array];

    AMListSection *bio = [AMListSection title:nil];
    NSString *text = _loadingBio ? AMTr(@"loading_biography") : (_bio.extract.length ? _bio.extract : AMTr(@"no_description_available"));
    AMItem *bioItem = [AMItem message:text];
    [bio.items addObject:bioItem];
    if (_bio.pageUrl.length) {
        NSURL *url = [NSURL URLWithString:_bio.pageUrl];
        [bio.items addObject:[AMItem button:AMTr(@"view_on_wikipedia") destructive:NO tap:^{
            if (url) [[UIApplication sharedApplication] openURL:url];
        }]];
    }
    [sections addObject:bio];

    // Albums by this artist, in the order their first song appears.
    NSMutableArray<NSString *> *albumNames = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray *> *byAlbum = [NSMutableDictionary dictionary];
    for (AMTrack *t in tracks) {
        if (!t.album.length) continue;
        if (!byAlbum[t.album]) { byAlbum[t.album] = [NSMutableArray array]; [albumNames addObject:t.album]; }
        [byAlbum[t.album] addObject:t];
    }
    if (albumNames.count) {
        AMListSection *albums = [AMListSection title:AMTr(@"search_albums_header")];
        for (NSString *a in albumNames) {
            AMSummary *s = [AMSummary new];
            s.name = a;
            s.trackCount = byAlbum[a].count;
            s.coverTrack = byAlbum[a].firstObject;
            AMItem *item = [self albumItem:s];
            item.subtitle = AMTracksCount(s.trackCount);
            [albums.items addObject:item];
        }
        [sections addObject:albums];
    }

    AMListSection *songs = [AMListSection title:AMTr(@"search_songs_header")];
    for (AMTrack *t in tracks) [songs.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playGeneratedTrack:t inList:tracks]; }]];
    if (!tracks.count) [songs.items addObject:[AMItem message:AMTr(@"no_tracks_found")]];
    [sections addObject:songs];
    return sections;
}

@end

#pragma mark - Album

@implementation AMAlbumViewController {
    NSString *_name;
    NSUInteger _headerCount;
}

- (instancetype)initWithName:(NSString *)name {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _name = [name copy];
        self.title = _name;
        _headerCount = NSNotFound;
    }
    return self;
}

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    NSArray<AMTrack *> *tracks = [m albumTracks:_name];
    if (_headerCount != tracks.count) {
        _headerCount = tracks.count;
        NSString *sub = tracks.count ? [NSString stringWithFormat:@"%@ · %@", AMJoinedArtists(tracks.firstObject.artist), AMTracksCount(tracks.count)] : nil;
        UIView *cover = AMCoverHeader([m coverURL:tracks.firstObject], _name, sub, NO, self.tableView.bounds.size.width);
        AMSetHeader(self.tableView, cover, tracks, ^(BOOL shuffled) { [[AMAppModel shared] playAllGenerated:tracks shuffled:shuffled]; });
    }
    AMListSection *s = [AMListSection title:nil];
    for (AMTrack *t in tracks) [s.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playGeneratedTrack:t inList:tracks]; }]];
    if (!tracks.count) [s.items addObject:[AMItem message:AMTr(@"no_tracks_found")]];
    return @[s];
}

@end

#pragma mark - Playlist

@implementation AMPlaylistViewController {
    NSInteger _playlistId;
    NSString *_headerKey;
}

- (instancetype)initWithPlaylistId:(NSInteger)playlistId {
    if ((self = [super initWithStyle:UITableViewStylePlain])) _playlistId = playlistId;
    return self;
}

- (AMPlaylist *)playlist { return [[AMAppModel shared] playlistWithId:_playlistId]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    AMPlaylist *p = [self playlist];
    if (p) [[AMAppModel shared] loadPlaylistTracks:p];
}

- (void)toggleEdit {
    [self.tableView setEditing:!self.tableView.editing animated:YES];
    [self setNeedsReload];
}

- (void)showOptions:(UIBarButtonItem *)sender {
    AMAppModel *m = [AMAppModel shared];
    AMPlaylist *p = [self playlist];
    if (!p) return;
    __weak AMPlaylistViewController *weakSelf = self;
    NSArray<AMTrack *> *tracks = m.playlistTracks[@(p.playlistId)] ?: @[];
    NSSet *existing = [NSSet setWithArray:[tracks valueForKey:@"trackId"]];
    [AMAlert showSheetFrom:self title:p.name message:nil buttons:@[
        [AMAlertButton title:AMTr(@"add_songs") handler:^{ AMPresentSheet([[AMAddSongsViewController alloc] initWithPlaylist:p existing:existing]); }],
        [AMAlertButton title:AMTr(@"edit") handler:^{ [weakSelf toggleEdit]; }],
        [AMAlertButton title:AMTr(@"playlist_name") handler:^{ [weakSelf rename]; }],
        [AMAlertButton title:AMTr(p.isPublic ? @"make_private" : @"make_public") handler:^{ [m setPlaylist:p public:!p.isPublic]; }],
        [AMAlertButton destructive:AMTr(@"delete_playlist") handler:^{ [weakSelf confirmDelete]; }],
        [AMAlertButton cancel:AMTr(@"close") handler:nil]] sourceView:nil];
}

- (void)rename {
    AMPlaylist *p = [self playlist];
    if (!p) return;
    [AMAlert promptFrom:self title:AMTr(@"playlist_name") text:p.name placeholder:AMTr(@"playlist_name")
                okTitle:AMTr(@"done") cancelTitle:AMTr(@"close") done:^(NSString *text) {
        if (AMTrim(text).length) [[AMAppModel shared] renamePlaylist:p name:AMTrim(text)];
    }];
}

- (void)confirmDelete {
    AMPlaylist *p = [self playlist];
    if (!p) return;
    __weak AMPlaylistViewController *weakSelf = self;
    [AMAlert showAlertFrom:self title:AMTr(@"delete_playlist") message:p.name buttons:@[
        [AMAlertButton cancel:AMTr(@"close") handler:nil],
        [AMAlertButton destructive:AMTr(@"delete_playlist") handler:^{
            [[AMAppModel shared] deletePlaylist:p];
            [weakSelf.navigationController popViewControllerAnimated:YES];
        }]]];
}

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMPlaylist *p = [self playlist];
    AMListSection *s = [AMListSection title:nil];
    if (!p) {
        [self setOwnRightItems:@[]];
        self.tableView.tableHeaderView = nil;
        [s.items addObject:[AMItem message:AMTr(@"no_playlists")]];
        return @[s];
    }
    self.title = p.name;
    BOOL canEdit = [m canEditPlaylist:p];
    BOOL editing = self.tableView.editing;
    if (!canEdit && editing) [self.tableView setEditing:NO animated:NO];
    if (canEdit) {
        UIBarButtonItem *b = editing
            ? [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(toggleEdit)]
            : [[UIBarButtonItem alloc] initWithTitle:@"•••" style:UIBarButtonItemStylePlain target:self action:@selector(showOptions:)];
        b.accessibilityLabel = AMTr(@"options");
        [self setOwnRightItems:@[b]];
    } else {
        [self setOwnRightItems:@[]];
    }
    NSArray<AMTrack *> *tracks = m.playlistTracks[@(p.playlistId)] ?: @[];
    NSString *meta = [NSString stringWithFormat:@"%@ · %@", AMTracksCount(p.songIds.count), AMTr(p.isPublic ? @"public_playlist" : @"private_playlist")];
    if (p.creatorName.length) meta = [meta stringByAppendingFormat:@" · %@", p.creatorName];
    NSURL *cover = [m playlistCovers:p limit:1].firstObject;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%lu|%@|%d", p.name, meta, (unsigned long)tracks.count, cover, editing];
    if (![key isEqualToString:_headerKey]) {
        _headerKey = key;
        UIView *coverView = AMCoverHeader(cover, p.name, meta, NO, self.tableView.bounds.size.width);
        AMSetHeader(self.tableView, coverView, editing ? @[] : tracks, ^(BOOL shuffled) { [[AMAppModel shared] playAllBounded:tracks shuffled:shuffled]; });
    }
    if (!tracks.count) {
        [s.items addObject:[AMItem message:p.songIds.count ? AMTr(@"logging_in") : AMTr(@"empty_playlist")]];
        return @[s];
    }
    for (AMTrack *t in tracks) {
        AMItem *i = [AMItem track:t tap:^{ if (!editing) [[AMAppModel shared] playBoundedTrack:t inList:tracks]; }];
        if (canEdit) i.remove = ^{ [[AMAppModel shared] removeFromPlaylist:p track:t]; };
        [s.items addObject:i];
    }
    if (canEdit) {
        s.moved = ^(NSArray<AMItem *> *items) {
            [[AMAppModel shared] reorderPlaylist:p tracks:[items valueForKey:@"track"]];
        };
    }
    return @[s];
}

@end

#pragma mark - History

@implementation AMHistoryViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) self.title = AMTr(@"header_history");
    return self;
}

- (NSArray<AMListSection *> *)sections {
    NSArray<AMTrack *> *history = [AMAppModel shared].listenHistory;
    AMSetHeader(self.tableView, nil, history, ^(BOOL shuffled) { [[AMAppModel shared] playAllBounded:history shuffled:shuffled]; });
    AMListSection *s = [AMListSection title:nil];
    for (AMTrack *t in history) [s.items addObject:[AMItem track:t tap:^{ [[AMAppModel shared] playBoundedTrack:t inList:history]; }]];
    if (!history.count) [s.items addObject:[AMItem message:AMTr(@"history_empty")]];
    return @[s];
}

@end

#pragma mark - Equalizer

/// One band: frequency, a horizontal slider, the gain. Horizontal so all five fit any width.
@interface AMBandCell : UITableViewCell
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *freq, *gain;
@end

@implementation AMBandCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _freq = [UILabel new];
        _freq.font = [UIFont systemFontOfSize:14];
        _gain = [UILabel new];
        _gain.font = [UIFont systemFontOfSize:12];
        _gain.textColor = [UIColor grayColor];
        _gain.textAlignment = NSTextAlignmentRight;
        _slider = [UISlider new];
        _slider.minimumValue = [AMEqualizer minLevel];
        _slider.maximumValue = [AMEqualizer maxLevel];
        [self.contentView addSubview:_freq];
        [self.contentView addSubview:_gain];
        [self.contentView addSubview:_slider];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    _freq.frame = CGRectMake(15, 0, 62, b.size.height);
    _gain.frame = CGRectMake(b.size.width - 15 - 64, 0, 64, b.size.height);
    _slider.frame = CGRectMake(15 + 62 + 4, (b.size.height - 34) / 2, b.size.width - (15 + 62 + 4) - (64 + 15 + 6), 34);
}
@end

@implementation AMEqualizerViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = AMTr(@"equalizer");
        self.observesPlayer = NO;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(eqChanged) name:AMEqualizerDidChangeNotification object:nil];
}

- (void)eqChanged {
    // Don't rebuild under a dragged slider (it would cancel the drag): just refresh its label.
    for (UITableViewCell *c in self.tableView.visibleCells) {
        if ([c isKindOfClass:[AMBandCell class]] && ((AMBandCell *)c).slider.tracking) { [self refreshBandLabels]; return; }
    }
    [self setNeedsReload];
}

- (void)refreshBandLabels {
    NSArray *levels = [AMAppModel shared].player.equalizer.bandLevels;
    for (UITableViewCell *c in self.tableView.visibleCells) {
        if (![c isKindOfClass:[AMBandCell class]]) continue;
        AMBandCell *b = (AMBandCell *)c;
        if (b.slider.tag < (NSInteger)levels.count) b.gain.text = [NSString stringWithFormat:@"%+.1f dB", [levels[b.slider.tag] integerValue] / 100.0];
    }
}

- (NSArray<AMListSection *> *)sections {
    AMEqualizer *eq = [AMAppModel shared].player.equalizer;
    AMListSection *toggle = [AMListSection title:nil];
    [toggle.items addObject:[AMItem switchItem:AMTr(@"equalizer") hint:nil on:eq.isEnabled toggle:^(BOOL on) { [eq setEnabled:on]; }]];
    AMListSection *bands = [AMListSection title:nil]; // drawn by -tableView:cellForRowAtIndexPath: below
    for (NSUInteger i = 0; i < [AMEqualizer bandFrequencies].count; i++) [bands.items addObject:[AMItem message:@""]];
    AMListSection *presets = [AMListSection title:AMTr(@"presets")];
    NSArray *names = [AMEqualizer presetNames];
    for (NSUInteger i = 0; i < names.count; i++) {
        AMItem *item = [AMItem check:names[i] on:eq.currentPreset == (NSInteger)i tap:^{ [eq usePreset:i]; }];
        item.enabled = eq.isEnabled;
        [presets.items addObject:item];
    }
    if (eq.currentPreset < 0) [presets.items addObject:[AMItem check:AMTr(@"custom") on:YES tap:^{}]];
    AMListSection *reset = [AMListSection title:nil];
    [reset.items addObject:[AMItem button:AMTr(@"reset") destructive:NO tap:^{ [eq reset]; }]];
    return @[toggle, bands, presets, reset];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 1) return [super tableView:tableView cellForRowAtIndexPath:indexPath];
    AMEqualizer *eq = [AMAppModel shared].player.equalizer;
    AMBandCell *c = [tableView dequeueReusableCellWithIdentifier:@"band"];
    if (!c) {
        c = [[AMBandCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"band"];
        [c.slider addTarget:self action:@selector(bandChanged:) forControlEvents:UIControlEventValueChanged];
    }
    NSInteger i = indexPath.row;
    float hz = [[AMEqualizer bandFrequencies][i] floatValue];
    c.freq.text = hz >= 1000 ? [NSString stringWithFormat:@"%g kHz", hz / 1000] : [NSString stringWithFormat:@"%g Hz", hz];
    c.slider.tag = i;
    c.slider.accessibilityLabel = c.freq.text;
    NSInteger level = [eq.bandLevels[i] integerValue];
    if (!c.slider.tracking) c.slider.value = level;
    c.slider.enabled = eq.isEnabled;
    c.gain.text = [NSString stringWithFormat:@"%+.1f dB", level / 100.0];
    return c;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1 ? 50 : [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (void)bandChanged:(UISlider *)s {
    [[AMAppModel shared].player.equalizer setBand:s.tag level:(NSInteger)lroundf(s.value)];
}

@end

#pragma mark - Bulk download

@implementation AMBulkDownloadViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = AMTr(@"bulk_download");
        self.observesPlayer = NO;
    }
    return self;
}

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    NSArray<AMTrack *> *tracks = m.offlineOnlyMode ? m.offlineTracks
        : [m.tracks sortedArrayUsingComparator:^NSComparisonResult(AMTrack *a, AMTrack *b) {
            return [a.title localizedCaseInsensitiveCompare:b.title];
        }];
    AMListSection *head = [AMListSection title:nil];
    head.footer = AMTr(@"bulk_download_hint");
    if (!m.offlineOnlyMode && !m.isBulkDownloading) {
        [head.items addObject:[AMItem button:AMTr(@"download_all") destructive:NO tap:^{ [m downloadAllTracks]; }]];
        [head.items addObject:[AMItem button:AMTr(@"refresh_all_downloads") destructive:NO tap:^{ [m refreshAllDownloads]; }]];
    }
    if (m.isBulkDownloading) {
        [head.items addObject:[AMItem button:AMTr(m.isBulkDownloadPaused ? @"resume_downloads" : @"pause_downloads") destructive:NO
                                         tap:^{ [m toggleBulkDownloadPause]; }]];
        [head.items addObject:[AMItem button:AMTr(@"cancel_all_downloads") destructive:YES tap:^{ [m cancelBulkDownload]; }]];
    }
    AMListSection *list = [AMListSection title:nil];
    NSSet *downloaded = m.downloadedIds, *downloading = m.downloadingIds;
    NSDictionary *progress = m.downloadProgress;
    for (AMTrack *t in tracks) {
        BOOL isDown = [downloaded containsObject:@(t.trackId)];
        BOOL isLoading = [downloading containsObject:@(t.trackId)];
        NSNumber *p = progress[@(t.trackId)];
        NSString *state = isLoading ? (p ? [NSString stringWithFormat:@"%d%%", (int)lround(p.doubleValue * 100)] : @"…")
                                    : isDown ? @"✓" : @"";
        AMItem *i = [AMItem link:t.title subtitle:[NSString stringWithFormat:@"%@%@%@", AMJoinedArtists(t.artist), state.length ? @"  ·  " : @"", state]
                           cover:[m coverURL:t] round:NO tap:isLoading ? nil : ^{
            if (isDown) [m removeDownload:t]; else [m downloadTrack:t];
        }];
        [list.items addObject:i];
    }
    if (!tracks.count) [list.items addObject:[AMItem message:AMTr(@"no_tracks_found")]];
    return @[head, list];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    if (indexPath.section == 1 && [c isKindOfClass:[AMSubtitleCell class]]) c.accessoryType = UITableViewCellAccessoryNone;
    return c;
}

@end
