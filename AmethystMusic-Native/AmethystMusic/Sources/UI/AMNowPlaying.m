#import "AMNowPlaying.h"
#import <MediaPlayer/MediaPlayer.h>

static UIButton *AMTransportButton(NSString *icon, NSString *fallback, NSString *label, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *img = AMIcon(icon);
    if (img) [b setImage:img forState:UIControlStateNormal];
    else [b setTitle:fallback forState:UIControlStateNormal];
    b.accessibilityLabel = label;
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

@interface AMNowPlayingViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation AMNowPlayingViewController {
    UIImageView *_cover;
    UITableView *_lyrics;
    UILabel *_title, *_elapsed, *_remaining, *_lyricsMessage;
    UIButton *_artist;
    UISlider *_scrubber;
    UIButton *_shuffle, *_prev, *_play, *_next, *_loop;
    UIButton *_speed, *_lyricsButton, *_more;
    MPVolumeView *_route, *_volume;
    NSURL *_coverURL;
    NSInteger _lyricIndex;
    BOOL _scrubbing;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor whiteColor];
    self.title = AMTr(@"now_playing_short");
    UIBarButtonItem *close = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    close.accessibilityLabel = AMTr(@"close_player");
    self.navigationItem.leftBarButtonItem = close;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:AMTr(@"queue") style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(openQueue)];

    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.layer.cornerRadius = 4;
    _cover.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1];
    _cover.tintColor = [UIColor colorWithWhite:0.7 alpha:1];
    [self.view addSubview:_cover];

    _lyrics = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _lyrics.dataSource = self;
    _lyrics.delegate = self;
    _lyrics.separatorStyle = UITableViewCellSeparatorStyleNone;
    _lyrics.hidden = YES;
    [self.view addSubview:_lyrics];
    _lyricsMessage = [UILabel new];
    _lyricsMessage.textAlignment = NSTextAlignmentCenter;
    _lyricsMessage.textColor = [UIColor grayColor];
    _lyricsMessage.numberOfLines = 0;
    _lyricsMessage.hidden = YES;
    [self.view addSubview:_lyricsMessage];

    _title = [UILabel new];
    _title.font = [UIFont boldSystemFontOfSize:18];
    _title.textAlignment = NSTextAlignmentCenter;
    _title.adjustsFontSizeToFitWidth = YES;
    _title.minimumScaleFactor = 0.75;
    [self.view addSubview:_title];
    _artist = [UIButton buttonWithType:UIButtonTypeSystem];
    _artist.titleLabel.font = [UIFont systemFontOfSize:16];
    _artist.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_artist addTarget:self action:@selector(artistTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_artist];

    _scrubber = [UISlider new];
    [_scrubber addTarget:self action:@selector(scrubStart) forControlEvents:UIControlEventTouchDown];
    [_scrubber addTarget:self action:@selector(scrubMove) forControlEvents:UIControlEventValueChanged];
    [_scrubber addTarget:self action:@selector(scrubEnd) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.view addSubview:_scrubber];
    _elapsed = [UILabel new];
    _remaining = [UILabel new];
    for (UILabel *l in @[_elapsed, _remaining]) {
        l.font = [UIFont systemFontOfSize:11];
        l.textColor = [UIColor grayColor];
        [self.view addSubview:l];
    }
    _remaining.textAlignment = NSTextAlignmentRight;

    _shuffle = AMTransportButton(@"shuffle", @"⤨", AMTr(@"shuffle"), self, @selector(toggleShuffle));
    _prev = AMTransportButton(@"previous", @"⏮", AMTr(@"previous"), self, @selector(previous));
    _play = AMTransportButton(@"play_big", @"▶", AMTr(@"play"), self, @selector(togglePlay));
    _next = AMTransportButton(@"next", @"⏭", AMTr(@"next"), self, @selector(next));
    _loop = AMTransportButton(@"repeat", @"↻", AMTr(@"loop"), self, @selector(toggleLoop));
    _speed = [UIButton buttonWithType:UIButtonTypeSystem];
    _speed.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    _speed.accessibilityLabel = AMTr(@"playback_speed");
    [_speed addTarget:self action:@selector(chooseSpeed) forControlEvents:UIControlEventTouchUpInside];
    _lyricsButton = AMTransportButton(@"lyrics", AMTr(@"lyrics"), AMTr(@"lyrics"), self, @selector(toggleLyrics));
    _more = AMTransportButton(@"ellipsis", @"•••", AMTr(@"more_options"), self, @selector(more:));
    for (UIView *v in @[_shuffle, _prev, _play, _next, _loop, _speed, _lyricsButton, _more]) [self.view addSubview:v];

    // AirPlay picker and the system volume slider (both draw nothing in the simulator).
    _route = [MPVolumeView new];
    _route.showsVolumeSlider = NO;
    [self.view addSubview:_route];
    _volume = [MPVolumeView new];
    _volume.showsRouteButton = NO;
    [self.view addSubview:_volume];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(refresh) name:AMPlayerDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:AMModelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(tick) name:AMPlayerDidTickNotification object:nil];
    _lyricIndex = -1;
    [self refresh];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (BOOL)prefersStatusBarHidden { return NO; }

#pragma mark Layout

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height;
    CGFloat top = self.topLayoutGuide.length, bottom = self.bottomLayoutGuide.length;
    BOOL compact = (H - top) < 460; // 3.5" iPhone / iPod: tighter spacing, no volume slider (use the buttons)
    CGFloat margin = W > 500 ? 40 : 20;
    CGFloat contentW = MIN(W - margin * 2, 440);
    CGFloat x0 = (W - contentW) / 2;

    // Controls, bottom-up.
    CGFloat y = H - bottom - (compact ? 8 : 16);
    _volume.hidden = compact;
    if (!compact) {
        y -= 34;
        _volume.frame = CGRectMake(x0, y, contentW, 34);
        y -= 6;
    }
    CGFloat rowH = 40;
    y -= rowH;
    CGFloat q = contentW / 4;
    _speed.frame = CGRectMake(x0, y, q, rowH);
    _lyricsButton.frame = CGRectMake(x0 + q, y, q, rowH);
    _route.frame = CGRectMake(x0 + q * 2 + (q - 36) / 2, y + (rowH - 36) / 2 + 6, 36, 36);
    _more.frame = CGRectMake(x0 + q * 3, y, q, rowH);
    y -= compact ? 4 : 10;
    CGFloat mainH = compact ? 52 : 64;
    y -= mainH;
    CGFloat f = contentW / 5;
    NSArray *row = @[_shuffle, _prev, _play, _next, _loop];
    for (NSUInteger i = 0; i < row.count; i++) [row[i] setFrame:CGRectMake(x0 + f * i, y, f, mainH)];
    y -= compact ? 2 : 8;
    y -= 14;
    _elapsed.frame = CGRectMake(x0, y, contentW / 2, 14);
    _remaining.frame = CGRectMake(x0 + contentW / 2, y, contentW / 2, 14);
    y -= 30;
    _scrubber.frame = CGRectMake(x0, y, contentW, 30);
    y -= compact ? 4 : 10;
    y -= 22;
    _artist.frame = CGRectMake(x0, y, contentW, 22);
    y -= 26;
    _title.frame = CGRectMake(x0, y, contentW, 24);
    y -= compact ? 10 : 18;

    // Cover: the largest square that fits what's left.
    CGFloat avail = y - top - (compact ? 10 : 20);
    CGFloat side = floor(MAX(60, MIN(contentW, avail)));
    CGRect coverFrame = CGRectMake((W - side) / 2, top + (compact ? 10 : 20) + (avail - side) / 2, side, side);
    _cover.frame = coverFrame;
    CGRect lyricsFrame = CGRectMake(x0, top + 8, contentW, y - top - 8);
    _lyrics.frame = lyricsFrame;
    _lyricsMessage.frame = lyricsFrame;
}

#pragma mark State

- (void)refresh {
    AMAppModel *m = [AMAppModel shared];
    AMPlayer *p = m.player;
    AMTrack *t = p.currentTrack;
    if (!t) { [self close]; return; }
    _title.text = t.title;
    [_artist setTitle:AMJoinedArtists(t.artist) forState:UIControlStateNormal];
    _artist.enabled = m.artistLinksEnabled;
    [_artist setTitleColor:[UIColor grayColor] forState:UIControlStateDisabled];
    [_play setImage:AMIcon(p.isPlaying ? @"pause_big" : @"play_big") forState:UIControlStateNormal];
    _play.accessibilityLabel = AMTr(p.isPlaying ? @"pause" : @"play");
    _shuffle.tintColor = p.shuffle ? AMNativeTint() : [UIColor lightGrayColor];
    [_loop setImage:AMIcon(p.loopMode == 2 ? @"repeat_one" : @"repeat") forState:UIControlStateNormal];
    _loop.tintColor = p.loopMode ? AMNativeTint() : [UIColor lightGrayColor];
    [_speed setTitle:AMFormatSpeed(p.playbackSpeed) forState:UIControlStateNormal];
    _lyricsButton.tintColor = m.showLyrics ? AMNativeTint() : [UIColor lightGrayColor];

    NSURL *url = [m coverURL:t];
    if (![url isEqual:_coverURL]) {
        _coverURL = url;
        _cover.image = AMIcon(@"note_big");
        _cover.contentMode = UIViewContentModeCenter;
        if (url) {
            __weak AMNowPlayingViewController *weakSelf = self;
            [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
                AMNowPlayingViewController *s = weakSelf;
                if (!s || !image || ![url isEqual:s->_coverURL]) return;
                s->_cover.contentMode = UIViewContentModeScaleAspectFill;
                s->_cover.image = image;
            }];
        }
    }

    BOOL showLyrics = m.showLyrics;
    BOOL hasLines = m.parsedLyrics.count > 0;
    _cover.hidden = showLyrics;
    _lyrics.hidden = !showLyrics || !hasLines;
    _lyricsMessage.hidden = !showLyrics || hasLines;
    if (showLyrics && !hasLines) {
        _lyricsMessage.text = m.isLoadingLyrics ? AMTr(@"loading_lyrics") : (m.lyrics.length ? m.lyrics : AMTr(@"no_lyrics"));
    }
    if (showLyrics && hasLines) { [_lyrics reloadData]; _lyricIndex = -1; }
    [self tick];
}

- (void)tick {
    AMPlayer *p = [AMAppModel shared].player;
    NSInteger pos = p.positionMs, dur = p.durationMs;
    if (!_scrubbing) {
        _scrubber.maximumValue = MAX(1, dur);
        _scrubber.value = MIN(pos, MAX(1, dur));
        [self updateTimes:pos duration:dur];
    }
    [self updateLyricLine:pos];
}

- (void)updateTimes:(NSInteger)pos duration:(NSInteger)dur {
    _elapsed.text = AMFormatTime(pos);
    _remaining.text = dur > 0 ? [@"-" stringByAppendingString:AMFormatTime(MAX(0, dur - pos))] : @"--:--";
}

- (void)updateLyricLine:(NSInteger)pos {
    AMAppModel *m = [AMAppModel shared];
    if (_lyrics.hidden) return;
    NSArray<AMLyricLine *> *lines = m.parsedLyrics;
    NSInteger idx = -1;
    for (NSUInteger i = 0; i < lines.count; i++) { if (lines[i].timeMs <= pos) idx = i; else break; }
    if (idx == _lyricIndex) return;
    NSInteger old = _lyricIndex;
    _lyricIndex = idx;
    NSMutableArray *paths = [NSMutableArray array];
    if (old >= 0 && old < (NSInteger)lines.count) [paths addObject:[NSIndexPath indexPathForRow:old inSection:0]];
    if (idx >= 0) [paths addObject:[NSIndexPath indexPathForRow:idx inSection:0]];
    [_lyrics reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
    if (idx >= 0) [_lyrics scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:idx inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

#pragma mark Actions

- (void)close { [[AMAppModel shared].router dismissFullPlayer]; }
- (void)openQueue { [self.navigationController pushViewController:[AMQueueViewController new] animated:YES]; }
- (void)togglePlay { [[AMAppModel shared].player togglePlayPause]; }
- (void)previous { [[AMAppModel shared].player previous]; }
- (void)next { [[AMAppModel shared].player next]; }
- (void)toggleShuffle { [[AMAppModel shared].player toggleShuffle]; }
- (void)toggleLoop { [[AMAppModel shared].player toggleLoop]; }
- (void)toggleLyrics { [[AMAppModel shared] toggleLyrics]; }

- (void)artistTapped:(UIButton *)sender {
    AMTrack *t = [AMAppModel shared].player.currentTrack;
    if (t) AMOpenArtistField(self, t.artist, sender);
}

- (void)more:(UIButton *)sender {
    AMTrack *t = [AMAppModel shared].player.currentTrack;
    if (t) AMShowTrackMenu(self, t, sender, nil);
}

- (void)chooseSpeed {
    AMPlayer *p = [AMAppModel shared].player;
    NSMutableArray *b = [NSMutableArray array];
    for (NSNumber *v in AMPlaybackSpeeds()) {
        float speed = v.floatValue;
        NSString *label = AMFormatSpeed(speed);
        if (fabsf(p.playbackSpeed - speed) < 0.01f) label = [@"✓ " stringByAppendingString:label];
        [b addObject:[AMAlertButton title:label handler:^{ [p setPlaybackSpeed:speed]; }]];
    }
    [b addObject:[AMAlertButton cancel:AMTr(@"close") handler:nil]];
    [AMAlert showSheetFrom:self title:AMTr(@"playback_speed") message:nil buttons:b sourceView:_speed];
}

- (void)scrubStart { _scrubbing = YES; }
- (void)scrubMove { [self updateTimes:(NSInteger)_scrubber.value duration:[AMAppModel shared].player.durationMs]; }
- (void)scrubEnd {
    _scrubbing = NO;
    [[AMAppModel shared].player seekTo:(NSInteger)_scrubber.value];
}

#pragma mark Lyrics table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [AMAppModel shared].parsedLyrics.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *text = [AMAppModel shared].parsedLyrics[indexPath.row].text;
    CGFloat h = [text boundingRectWithSize:CGSizeMake(tableView.bounds.size.width - 30, 200) options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:17]} context:nil].size.height;
    return MAX(36, ceil(h) + 14);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *c = [tableView dequeueReusableCellWithIdentifier:@"l"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"l"];
        c.textLabel.numberOfLines = 0;
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    BOOL current = indexPath.row == _lyricIndex;
    c.textLabel.text = [AMAppModel shared].parsedLyrics[indexPath.row].text;
    c.textLabel.font = current ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:17];
    c.textLabel.textColor = current ? AMNativeTint() : [UIColor grayColor];
    return c;
}

/// Tapping a line seeks to it.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    AMLyricLine *line = [AMAppModel shared].parsedLyrics[indexPath.row];
    [[AMAppModel shared].player seekTo:line.timeMs];
}

@end

#pragma mark - Queue

@implementation AMQueueViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = AMTr(@"up_next");
        self.showsNowPlaying = NO;
    }
    return self;
}

- (NSArray<AMListSection *> *)sections {
    AMPlayer *p = [AMAppModel shared].player;
    AMListSection *s = [AMListSection title:nil];
    NSArray<AMTrack *> *queue = p.activeQueue;
    for (NSUInteger i = 0; i < queue.count; i++) {
        [s.items addObject:[AMItem track:queue[i] tap:^{ [[AMAppModel shared].player playTrackAt:i]; }]];
    }
    if (!queue.count) [s.items addObject:[AMItem message:AMTr(@"no_tracks_found")]];
    return @[s];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Start at the playing song.
    AMPlayer *p = [AMAppModel shared].player;
    NSUInteger i = [p.activeQueue indexOfObjectPassingTest:^BOOL(AMTrack *t, NSUInteger idx, BOOL *stop) {
        return t.trackId == p.currentTrack.trackId;
    }];
    if (i != NSNotFound && i < (NSUInteger)[self.tableView numberOfRowsInSection:0]) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    }
}

@end
