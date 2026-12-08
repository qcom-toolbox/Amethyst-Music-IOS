#import "AMSettings.h"
#import "AMForms.h"

#pragma mark - Pickers

@interface AMLanguageViewController : AMListController
@end

@implementation AMLanguageViewController
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = AMTr(@"language");
        self.observesPlayer = NO;
        self.showsNowPlaying = NO;
    }
    return self;
}
- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMListSection *s = [AMListSection title:nil];
    for (NSArray *l in [AMLocalization supported]) {
        NSString *code = l[0];
        [s.items addObject:[AMItem check:AMTr(l[1]) on:[code isEqualToString:m.language] tap:^{ [[AMAppModel shared] setLanguageCode:code]; }]];
    }
    return @[s];
}
@end

@interface AMIgnoredGenresViewController : AMListController
@end

@implementation AMIgnoredGenresViewController
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = AMTr(@"ignored_genres");
        self.observesPlayer = NO;
        self.showsNowPlaying = NO;
    }
    return self;
}
- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMListSection *s = [AMListSection title:nil];
    s.footer = AMTr(@"ignored_genres_hint");
    NSArray *genres = m.ignorableGenres;
    for (NSString *g in genres) {
        BOOL ignored = [m.ignoredGenres containsObject:g];
        [s.items addObject:[AMItem check:AMGenreLabel(g) on:ignored tap:^{ [[AMAppModel shared] setGenre:g ignored:!ignored]; }]];
    }
    if (!genres.count) [s.items addObject:[AMItem message:AMTr(@"ignored_genres_none_available")]];
    NSMutableArray *sections = [NSMutableArray arrayWithObject:s];
    if (m.ignoredGenres.count) {
        AMListSection *clear = [AMListSection title:nil];
        [clear.items addObject:[AMItem button:AMTr(@"ignored_genres_clear") destructive:YES tap:^{ [[AMAppModel shared] clearIgnoredGenres]; }]];
        [sections addObject:clear];
    }
    return sections;
}
@end

@interface AMSpeedViewController : AMListController
@end

@implementation AMSpeedViewController
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = AMTr(@"default_playback_speed");
        self.observesPlayer = NO;
        self.showsNowPlaying = NO;
    }
    return self;
}
- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    AMListSection *s = [AMListSection title:nil];
    s.footer = AMTr(@"default_playback_speed_description");
    for (NSNumber *v in AMPlaybackSpeeds()) {
        float speed = v.floatValue;
        [s.items addObject:[AMItem check:AMFormatSpeed(speed) on:fabsf(m.defaultPlaybackSpeed - speed) < 0.01f tap:^{
            [[AMAppModel shared] setDefaultSpeed:speed];
        }]];
    }
    return @[s];
}
@end

#pragma mark - Settings

@implementation AMSettingsViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = AMTr(@"tab_settings");
        self.observesPlayer = NO;
    }
    return self;
}

- (NSString *)version {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.2";
}

- (NSString *)languageName {
    AMAppModel *m = [AMAppModel shared];
    for (NSArray *l in [AMLocalization supported]) if ([l[0] isEqualToString:m.language]) return AMTr(l[1]);
    return @"";
}

- (void)push:(UIViewController *)vc { [self.navigationController pushViewController:vc animated:YES]; }

- (void)confirmLogout {
    [AMAlert showAlertFrom:self title:AMTr(@"logout") message:nil buttons:@[
        [AMAlertButton cancel:AMTr(@"close") handler:nil],
        [AMAlertButton destructive:AMTr(@"logout") handler:^{ [[AMAppModel shared] logout]; }]]];
}

- (NSArray<AMListSection *> *)sections {
    AMAppModel *m = [AMAppModel shared];
    __weak AMSettingsViewController *weakSelf = self;
    NSMutableArray *sections = [NSMutableArray array];

    // Account
    AMListSection *account = [AMListSection title:AMTr(@"account")];
    if (!m.offlineOnlyMode && m.prefs.savedUsername.length) [account.items addObject:[AMItem value:AMTr(@"username") value:m.prefs.savedUsername tap:nil]];
    if (m.serverUrl.length) {
        AMItem *server = [AMItem value:AMTr(@"server_url") value:[NSURL URLWithString:m.serverUrl].host ?: m.serverUrl tap:nil];
        [account.items addObject:server];
    }
    if (m.offlineOnlyMode) [account.items addObject:[AMItem button:AMTr(@"exit_offline") destructive:NO tap:^{ [[AMAppModel shared] exitOfflineMode]; }]];
    else [account.items addObject:[AMItem button:AMTr(@"logout") destructive:YES tap:^{ [weakSelf confirmLogout]; }]];
    [sections addObject:account];

    // General
    AMListSection *general = [AMListSection title:nil];
    [general.items addObject:[AMItem value:AMTr(@"language") value:[self languageName] tap:^{ [weakSelf push:[AMLanguageViewController new]]; }]];
    [sections addObject:general];

    // Audio
    AMListSection *audio = [AMListSection title:AMTr(@"audio")];
    [audio.items addObject:[AMItem value:AMTr(@"equalizer") value:m.player.equalizer.isEnabled ? @"✓" : nil tap:^{ [[AMAppModel shared] push:AMRouteEqualizer]; }]];
    [audio.items addObject:[AMItem value:AMTr(@"default_playback_speed") value:AMFormatSpeed(m.defaultPlaybackSpeed)
                                     tap:^{ [weakSelf push:[AMSpeedViewController new]]; }]];
    [sections addObject:audio];

    // Library
    if (!m.offlineOnlyMode) {
        AMListSection *library = [AMListSection title:AMTr(@"tab_library")];
        [library.items addObject:[AMItem value:AMTr(@"header_history") value:nil tap:^{ [[AMAppModel shared] openHistory]; }]];
        NSString *ignored = m.ignoredGenres.count ? [NSString stringWithFormat:@"%lu", (unsigned long)m.ignoredGenres.count] : nil;
        [library.items addObject:[AMItem value:AMTr(@"ignored_genres") value:ignored tap:^{ [weakSelf push:[AMIgnoredGenresViewController new]]; }]];
        [library.items addObject:[AMItem switchItem:AMTr(@"artist_links") hint:AMTr(@"artist_links_hint") on:m.artistLinksEnabled
                                             toggle:^(BOOL on) { [[AMAppModel shared] setArtistLinks:on]; }]];
        AMItem *lists = [AMItem switchItem:AMTr(@"artist_links_lists") hint:AMTr(@"artist_links_lists_hint") on:m.artistLinksInListsEnabled
                                    toggle:^(BOOL on) { [[AMAppModel shared] setArtistLinksInLists:on]; }];
        lists.enabled = m.artistLinksEnabled;
        [library.items addObject:lists];
        [sections addObject:library];
    }

    // Downloads
    AMListSection *downloads = [AMListSection title:AMTr(@"tab_offline")];
    [downloads.items addObject:[AMItem value:AMTr(@"bulk_download") value:[NSString stringWithFormat:@"%lu", (unsigned long)m.downloadedIds.count]
                                         tap:^{ [[AMAppModel shared] push:AMRouteBulkDownload]; }]];
    [sections addObject:downloads];

    // Admin
    if (m.isAdmin && !m.offlineOnlyMode) {
        AMListSection *admin = [AMListSection title:AMTr(@"admin")];
        [admin.items addObject:[AMItem switchItem:AMTr(@"admin_mode") hint:AMTr(@"admin_mode_hint") on:m.adminModeEnabled
                                           toggle:^(BOOL on) { [[AMAppModel shared] setAdminMode:on]; }]];
        if (m.adminModeEnabled) [admin.items addObject:[AMItem value:AMTr(@"upload") value:nil tap:^{ AMPresentSheet(AMMakeUploadViewController()); }]];
        [sections addObject:admin];
    }

    // Connection & cache
    AMListSection *connection = [AMListSection title:AMTr(@"connection")];
    NSString *state = m.isCheckingConnection ? @"…" : AMTr(m.isOnline ? @"connection_online" : @"connection_offline");
    [connection.items addObject:[AMItem value:AMTr(@"check_connection") value:state tap:^{ [[AMAppModel shared] recheckConnection]; }]];
    if (!m.offlineOnlyMode) [connection.items addObject:[AMItem button:AMTr(@"refresh_cache") destructive:NO tap:^{ [[AMAppModel shared] refreshCache]; }]];
    [sections addObject:connection];

    // About
    AMListSection *about = [AMListSection title:AMTr(@"about_title")];
    [about.items addObject:[AMItem value:AMTr(@"version") value:[self version] tap:nil]];
    [about.items addObject:[AMItem button:AMTr(@"rgpd_link_label") destructive:NO tap:^{
        NSString *file = [[AMAppModel shared].currentLangCode isEqualToString:@"en"] ? @"PRIVACY.md" : @"RGPD.md";
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://github.com/qcom-toolbox/Amethyst-Music/blob/main/" stringByAppendingString:file]]];
    }]];
    about.footer = [@[AMTr(@"about_made_by"), AMTr(@"about_backend"), AMTr(@"about_mysql"), AMTr(@"about_copyright")] componentsJoinedByString:@"\n"];
    [sections addObject:about];
    return sections;
}

@end
