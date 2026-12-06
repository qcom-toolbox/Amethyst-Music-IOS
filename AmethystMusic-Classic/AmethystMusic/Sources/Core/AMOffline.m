#import "AMOffline.h"
#import "AMClient.h"
#import "AMText.h"

#pragma mark - Library

@implementation AMOfflineLibrary {
    NSString *_musicDir, *_coverDir, *_indexFile;
    NSMutableArray<NSMutableDictionary *> *_entries; // {serverUrl, track(AMTrack), musicRelativePath, coverRelativePath?}
    NSLock *_lock;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        _rootDir = [base stringByAppendingPathComponent:@"offline"];
        _musicDir = [_rootDir stringByAppendingPathComponent:@"music"];
        _coverDir = [_rootDir stringByAppendingPathComponent:@"covers"];
        _indexFile = [_rootDir stringByAppendingPathComponent:@"index.json"];
        for (NSString *dir in @[_rootDir, _musicDir, _coverDir]) {
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        }
        // iOS 5.1+: keep downloads out of iCloud backups (the key is a weak symbol before that).
        if (&NSURLIsExcludedFromBackupKey != NULL && [NSURL instancesRespondToSelector:@selector(setResourceValue:forKey:error:)]) {
            [[NSURL fileURLWithPath:_rootDir] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        }
        _lock = [NSLock new];
        _entries = [self loadIndex];
    }
    return self;
}

- (NSMutableArray *)loadIndex {
    NSMutableArray *out = [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:_indexFile];
    id json = [AMJSON parse:data];
    for (NSDictionary *e in ([json isKindOfClass:[NSDictionary class]] ? json[@"entries"] : nil)) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        AMTrack *t = [AMTrack trackWithJSON:e[@"track"]];
        NSString *server = AMJSONString(e[@"serverUrl"]), *music = AMJSONString(e[@"musicRelativePath"]);
        if (!t || !server || !music) continue;
        NSMutableDictionary *m = [@{@"serverUrl": server, @"track": t, @"musicRelativePath": music} mutableCopy];
        NSString *cover = AMJSONString(e[@"coverRelativePath"]);
        if (cover) m[@"coverRelativePath"] = cover;
        [out addObject:m];
    }
    return out;
}

- (void)saveIndex {
    [_lock lock];
    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *e in _entries) {
        NSMutableDictionary *m = [@{@"serverUrl": e[@"serverUrl"], @"track": [e[@"track"] JSONObject],
                                    @"musicRelativePath": e[@"musicRelativePath"]} mutableCopy];
        if (e[@"coverRelativePath"]) m[@"coverRelativePath"] = e[@"coverRelativePath"];
        [list addObject:m];
    }
    [_lock unlock];
    NSData *data = [AMJSON dataWithObject:@{@"entries": list}];
    [data writeToFile:_indexFile atomically:YES];
}

- (NSMutableDictionary *)entry:(NSString *)server trackId:(NSInteger)trackId {
    for (NSMutableDictionary *e in _entries) {
        if ([e[@"serverUrl"] isEqualToString:server] && [e[@"track"] trackId] == trackId) return e;
    }
    return nil;
}

- (NSArray<AMTrack *> *)tracksForServer:(NSString *)server {
    [_lock lock];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in _entries) if ([e[@"serverUrl"] isEqualToString:server]) [out addObject:e[@"track"]];
    [_lock unlock];
    return out;
}

- (NSSet<NSNumber *> *)downloadedIdsForServer:(NSString *)server {
    NSMutableSet *out = [NSMutableSet set];
    for (AMTrack *t in [self tracksForServer:server]) [out addObject:@(t.trackId)];
    return out;
}

- (BOOL)hasTracksForServer:(NSString *)server {
    return server && [self tracksForServer:server].count > 0;
}

- (NSURL *)existing:(NSString *)rel {
    if (!rel) return nil;
    NSString *path = [self.rootDir stringByAppendingPathComponent:rel];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? [NSURL fileURLWithPath:path] : nil;
}

- (NSURL *)musicURLForServer:(NSString *)server trackId:(NSInteger)trackId {
    [_lock lock]; NSString *rel = [self entry:server trackId:trackId][@"musicRelativePath"]; [_lock unlock];
    return [self existing:rel];
}

- (NSURL *)coverURLForServer:(NSString *)server trackId:(NSInteger)trackId {
    [_lock lock]; NSString *rel = [self entry:server trackId:trackId][@"coverRelativePath"]; [_lock unlock];
    return [self existing:rel];
}

- (NSString *)musicFileForTrack:(AMTrack *)track {
    return [_musicDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%ld.%@", (long)track.trackId, track.fileExtension.lowercaseString]];
}

- (NSString *)coverFileForTrack:(AMTrack *)track {
    return [_coverDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%ld.%@", (long)track.trackId, track.coverExtension]];
}

- (void)addEntryForServer:(NSString *)server track:(AMTrack *)track music:(NSString *)musicRel cover:(NSString *)coverRel {
    [_lock lock];
    NSMutableDictionary *old = [self entry:server trackId:track.trackId];
    if (old) [_entries removeObject:old];
    NSMutableDictionary *e = [@{@"serverUrl": server, @"track": track, @"musicRelativePath": musicRel} mutableCopy];
    if (coverRel) e[@"coverRelativePath"] = coverRel;
    [_entries addObject:e];
    [_lock unlock];
    [self saveIndex];
}

- (BOOL)updateMetadataForServer:(NSString *)server track:(AMTrack *)track cover:(NSString *)coverRel {
    [_lock lock];
    NSMutableDictionary *e = [self entry:server trackId:track.trackId];
    if (e) {
        e[@"track"] = track;
        if (coverRel) e[@"coverRelativePath"] = coverRel;
    }
    [_lock unlock];
    if (e) [self saveIndex];
    return e != nil;
}

- (void)removeServer:(NSString *)server trackId:(NSInteger)trackId {
    [_lock lock];
    NSMutableDictionary *e = [self entry:server trackId:trackId];
    if (e) [_entries removeObject:e];
    [_lock unlock];
    if (!e) return;
    [[NSFileManager defaultManager] removeItemAtPath:[self.rootDir stringByAppendingPathComponent:e[@"musicRelativePath"]] error:nil];
    if (e[@"coverRelativePath"]) {
        [[NSFileManager defaultManager] removeItemAtPath:[self.rootDir stringByAppendingPathComponent:e[@"coverRelativePath"]] error:nil];
    }
    [self saveIndex];
}

- (void)reload {
    NSMutableArray *loaded = [self loadIndex];
    [_lock lock]; _entries = loaded; [_lock unlock];
}

@end

#pragma mark - Downloader

@implementation AMDownloader {
    NSMutableArray<AMHTTP *> *_running;
}

- (instancetype)init {
    if ((self = [super init])) _running = [NSMutableArray array];
    return self;
}

/// NSURLConnection streaming to `dest` (NSURLSession download tasks are iOS 7+). Main thread.
- (void)fetch:(NSURL *)url to:(NSString *)dest progress:(void (^)(double))progress done:(void (^)(NSError *, BOOL))done {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    __block AMHTTP *http = nil;
    __block NSTimeInterval lastUpdate = 0;
    __weak AMDownloader *weakSelf = self;
    http = [[AMHTTP alloc] initWithRequest:req done:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        AMDownloader *strong = weakSelf;
        if (strong) [strong->_running removeObjectIdenticalTo:http];
        http = nil;
        BOOL cancelled = [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled;
        NSError *err = error;
        NSInteger code = response ? response.statusCode : 200;
        if (!err && (code < 200 || code >= 300)) {
            [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
            err = AMError([NSString stringWithFormat:@"Téléchargement échoué (%ld)", (long)code]);
        }
        if (!err && ![[NSFileManager defaultManager] fileExistsAtPath:dest]) err = AMError(@"Download failed");
        if (!err && progress) progress(1);
        done(err, cancelled);
    }];
    http.trustedHost = url.host;
    http.destinationPath = dest;
    if (progress) {
        http.progress = ^(long long received, long long expected) {
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (expected <= 0 || now - lastUpdate < 0.2) return;
            lastUpdate = now;
            progress(MIN(1.0, (double)received / (double)expected));
        };
    }
    [_running addObject:http];
    [http start];
}

- (void)downloadTrack:(AMTrack *)track client:(AMClient *)client server:(NSString *)server library:(AMOfflineLibrary *)library
             progress:(void (^)(double))progress done:(void (^)(NSError *, BOOL))done {
    NSString *musicFile = [library musicFileForTrack:track];
    NSString *coverFile = [library coverFileForTrack:track];
    [self fetch:[client musicURL:track.trackId] to:musicFile progress:progress done:^(NSError *error, BOOL cancelled) {
        if (error) { done(error, cancelled); return; }
        [self fetch:[client coverURL:track.trackId] to:coverFile progress:nil done:^(NSError *coverError, BOOL c2) {
            if (coverError) [[NSFileManager defaultManager] removeItemAtPath:coverFile error:nil];
            unsigned long long size = [[[NSFileManager defaultManager] attributesOfItemAtPath:coverFile error:nil] fileSize];
            [library addEntryForServer:server track:track
                                 music:[@"music/" stringByAppendingString:musicFile.lastPathComponent]
                                 cover:size > 0 ? [@"covers/" stringByAppendingString:coverFile.lastPathComponent] : nil];
            done(nil, NO);
        }];
    }];
}

- (void)downloadCoverOf:(AMTrack *)track client:(AMClient *)client to:(NSString *)path done:(void (^)(NSError *))done {
    [self fetch:[client coverURL:track.trackId] to:path progress:nil done:^(NSError *error, BOOL cancelled) { done(error); }];
}

- (void)cancelAll {
    NSArray *running = [_running copy];
    for (AMHTTP *h in running) [h cancel];
}

@end

#pragma mark - Lyrics

/// GET with the app's User-Agent; `done` runs on the main thread.
static void AMWebGet(NSURL *url, NSTimeInterval timeout, void (^done)(NSData *, NSInteger, NSError *)) {
    if (!url) { done(nil, 0, AMError(@"Bad URL")); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:timeout];
    [req setValue:@"AmethystMusic/1.0" forHTTPHeaderField:@"User-Agent"];
    [AMHTTP send:req trustedHost:nil done:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        done(data, response.statusCode, error);
    }];
}

static NSString *AMQueryEscape(NSString *s) { return AMFormEscape(s); }

@implementation AMLyricsService {
    NSString *_cacheDir;
    NSMutableDictionary<NSNumber *, NSString *> *_memory;
}

- (instancetype)init {
    if ((self = [super init])) {
        _cacheDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"lyrics"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_cacheDir withIntermediateDirectories:YES attributes:nil error:nil];
        _memory = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)cached:(NSInteger)trackId {
    NSString *m = _memory[@(trackId)];
    if (m) return m;
    NSString *s = [NSString stringWithContentsOfFile:[_cacheDir stringByAppendingPathComponent:[@(trackId) stringValue]]
                                            encoding:NSUTF8StringEncoding error:nil];
    if (s) _memory[@(trackId)] = s;
    return s;
}

- (void)put:(NSInteger)trackId lyrics:(NSString *)lyrics {
    _memory[@(trackId)] = lyrics;
    [lyrics writeToFile:[_cacheDir stringByAppendingPathComponent:[@(trackId) stringValue]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)clear {
    [_memory removeAllObjects];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:_cacheDir error:nil]) {
        [[NSFileManager defaultManager] removeItemAtPath:[_cacheDir stringByAppendingPathComponent:f] error:nil];
    }
}

/// Queries lrclib with the primary (first-split) artist name — it doesn't match joined names.
- (void)fetchTitle:(NSString *)title artist:(NSString *)artist done:(void (^)(AMLyricsResult, NSString *))done {
    NSString *primary = AMSplitArtistNames(artist).firstObject ?: artist;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://lrclib.net/api/get?artist_name=%@&track_name=%@",
                                       AMQueryEscape(primary), AMQueryEscape(title)]];
    AMWebGet(url, 15, ^(NSData *data, NSInteger code, NSError *error) {
        AMLyricsResult result = AMLyricsFailed;
        NSString *lrc = nil;
        if (!error && code == 404) result = AMLyricsNotFound;
        else if (!error && code >= 200 && code < 300) {
            id json = [AMJSON parse:data];
            if ([json isKindOfClass:[NSDictionary class]]) {
                NSString *synced = AMJSONString(json[@"syncedLyrics"]) ?: @"";
                NSString *plain = AMJSONString(json[@"plainLyrics"]) ?: @"";
                lrc = AMNonBlank(synced) ?: plain;
                result = AMNonBlank(lrc) ? AMLyricsFound : AMLyricsNotFound;
            }
        }
        done(result, lrc);
    });
}

/// Finds the first "[mm:ss.xx]" or "[mm:ss.xxx]" tag in `line` (what the iOS 7+ app matched with
/// NSRegularExpression, which is iOS 4+). Returns NO when there is none.
static BOOL AMFindLrcTag(NSString *line, NSInteger *outMs, NSString **outText) {
    NSUInteger n = line.length;
    for (NSUInteger i = 0; i + 9 <= n; i++) {
        if ([line characterAtIndex:i] != '[') continue;
        unichar c[11];
        NSUInteger avail = MIN((NSUInteger)11, n - i);
        [line getCharacters:c range:NSMakeRange(i, avail)];
        #define AMDIG(x) ((x) >= '0' && (x) <= '9')
        if (!(AMDIG(c[1]) && AMDIG(c[2]) && c[3] == ':' && AMDIG(c[4]) && AMDIG(c[5]) && c[6] == '.' && AMDIG(c[7]) && AMDIG(c[8]))) continue;
        NSUInteger fracLen = 2, close = 9;
        if (avail > 9 && AMDIG(c[9])) { fracLen = 3; close = 10; }
        if (close >= avail || c[close] != ']') continue;
        NSInteger min = (c[1] - '0') * 10 + (c[2] - '0');
        NSInteger sec = (c[4] - '0') * 10 + (c[5] - '0');
        NSInteger ms = (c[7] - '0') * 10 + (c[8] - '0');
        if (fracLen == 3) ms = ms * 10 + (c[9] - '0'); else ms *= 10;
        #undef AMDIG
        *outMs = (min * 60 + sec) * 1000 + ms;
        *outText = [line substringFromIndex:i + close + 1];
        return YES;
    }
    return NO;
}

+ (NSArray<AMLyricLine *> *)parseLrc:(NSString *)lrc {
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in [lrc componentsSeparatedByString:@"\n"]) {
        NSInteger timeMs;
        NSString *text;
        if (!AMFindLrcTag(line, &timeMs, &text)) continue;
        AMLyricLine *l = [AMLyricLine new];
        l.timeMs = timeMs;
        l.text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        [lines addObject:l];
    }
    [lines sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(AMLyricLine *a, AMLyricLine *b) {
        return a.timeMs < b.timeMs ? NSOrderedAscending : (a.timeMs > b.timeMs ? NSOrderedDescending : NSOrderedSame);
    }];
    return lines;
}

@end

#pragma mark - Wikipedia

@implementation AMWikipedia

+ (void)get:(NSURL *)url done:(void (^)(NSDictionary *json))done {
    if (!url) { done(nil); return; }
    AMWebGet(url, 10, ^(NSData *data, NSInteger code, NSError *error) {
        id json = (!error && code >= 200 && code < 300) ? [AMJSON parse:data] : nil;
        done([json isKindOfClass:[NSDictionary class]] ? json : nil);
    });
}

+ (void)summary:(NSString *)title lang:(NSString *)lang done:(void (^)(AMArtistBio *))done {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@.wikipedia.org/api/rest_v1/page/summary/%@", lang, AMQueryEscape(title)]];
    [self get:url done:^(NSDictionary *json) {
        if (!json || [json[@"type"] isEqual:@"disambiguation"]) { done(nil); return; }
        NSString *extract = AMNonBlank(AMJSONString(json[@"extract"]));
        if (!extract) { done(nil); return; }
        id urls = json[@"content_urls"];
        id desktop = [urls isKindOfClass:[NSDictionary class]] ? urls[@"desktop"] : nil;
        NSString *page = [desktop isKindOfClass:[NSDictionary class]] ? AMNonBlank(AMJSONString(desktop[@"page"])) : nil;
        AMArtistBio *bio = [AMArtistBio new];
        bio.extract = extract;
        bio.pageUrl = page ?: [NSString stringWithFormat:@"https://%@.wikipedia.org/wiki/%@", lang, AMQueryEscape(title)];
        done(bio);
    }];
}

+ (void)search:(NSString *)query lang:(NSString *)lang done:(void (^)(NSArray<NSString *> *))done {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@.wikipedia.org/w/rest.php/v1/search/page?q=%@&limit=5", lang, AMQueryEscape(query)]];
    [self get:url done:^(NSDictionary *json) {
        NSMutableArray *titles = [NSMutableArray array];
        id pages = json[@"pages"];
        if ([pages isKindOfClass:[NSArray class]]) for (id p in pages) {
            NSString *t = [p isKindOfClass:[NSDictionary class]] ? AMJSONString(p[@"title"]) : nil;
            if (t) [titles addObject:t];
        }
        done(titles);
    }];
}

+ (void)trySummaries:(NSArray<NSString *> *)titles index:(NSUInteger)i lang:(NSString *)lang done:(void (^)(AMArtistBio *))done {
    if (i >= titles.count) { done(nil); return; }
    [self summary:titles[i] lang:lang done:^(AMArtistBio *bio) {
        if (bio) done(bio); else [self trySummaries:titles index:i + 1 lang:lang done:done];
    }];
}

+ (void)fetchIn:(NSString *)artist lang:(NSString *)lang done:(void (^)(AMArtistBio *))done {
    [self summary:artist lang:lang done:^(AMArtistBio *bio) {
        if (bio) { done(bio); return; }
        [self search:artist lang:lang done:^(NSArray<NSString *> *titles) {
            NSMutableArray *others = [NSMutableArray array];
            for (NSString *t in titles) if (![t.lowercaseString isEqualToString:artist.lowercaseString]) [others addObject:t];
            [self trySummaries:others index:0 lang:lang done:done];
        }];
    }];
}

+ (void)fetchBio:(NSString *)artist lang:(NSString *)lang done:(void (^)(AMArtistBio *))done {
    [self fetchIn:artist lang:lang done:^(AMArtistBio *bio) {
        if (bio || [lang.lowercaseString isEqualToString:@"en"]) { done(bio); return; }
        [self fetchIn:artist lang:@"en" done:done];
    }];
}

@end
