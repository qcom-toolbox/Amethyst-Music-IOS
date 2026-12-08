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
        [[NSURL fileURLWithPath:_rootDir] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        _lock = [NSLock new];
        _entries = [self loadIndex];
    }
    return self;
}

- (NSMutableArray *)loadIndex {
    NSMutableArray *out = [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:_indexFile];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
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
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"entries": list} options:0 error:nil];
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

@interface AMDownloadJob : NSObject
@property (nonatomic, copy) NSString *dest;
@property (nonatomic, copy) void (^progress)(double);
@property (nonatomic, copy) void (^done)(NSError *, BOOL cancelled);
@property (nonatomic, copy) NSString *host;
@property (nonatomic) NSTimeInterval lastUpdate;
@end
@implementation AMDownloadJob
@end

@interface AMDownloader () <NSURLSessionDownloadDelegate>
@end

@implementation AMDownloader {
    NSURLSession *_session;
    NSMutableDictionary<NSNumber *, AMDownloadJob *> *_jobs;
    NSMutableSet<NSURLSessionTask *> *_tasks;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        config.HTTPShouldSetCookies = YES;
        config.timeoutIntervalForRequest = 60;
        NSOperationQueue *q = [NSOperationQueue new];
        q.maxConcurrentOperationCount = 1;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:q];
        _jobs = [NSMutableDictionary dictionary];
        _tasks = [NSMutableSet set];
    }
    return self;
}

- (void)fetch:(NSURL *)url to:(NSString *)dest progress:(void (^)(double))progress done:(void (^)(NSError *, BOOL))done {
    AMDownloadJob *job = [AMDownloadJob new];
    job.dest = dest;
    job.progress = progress;
    job.done = done;
    job.host = url.host;
    NSURLSessionDownloadTask *task = [_session downloadTaskWithURL:url];
    @synchronized (self) {
        _jobs[@(task.taskIdentifier)] = job;
        [_tasks addObject:task];
    }
    [task resume];
}

- (AMDownloadJob *)jobFor:(NSURLSessionTask *)task {
    @synchronized (self) { return _jobs[@(task.taskIdentifier)]; }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    AMHandleServerTrust(challenge, [self jobFor:task].host, completionHandler);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten totalBytesExpectedToWrite:(int64_t)total {
    AMDownloadJob *job = [self jobFor:downloadTask];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!job || total <= 0 || now - job.lastUpdate < 0.2) return;
    job.lastUpdate = now;
    double p = MIN(1.0, (double)totalBytesWritten / (double)total);
    dispatch_async(dispatch_get_main_queue(), ^{ if (job.progress) job.progress(p); });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didFinishDownloadingToURL:(NSURL *)location {
    AMDownloadJob *job = [self jobFor:downloadTask];
    NSInteger code = [downloadTask.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)downloadTask.response).statusCode : 200;
    if (!job || code < 200 || code >= 300) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:job.dest error:nil];
    [fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:job.dest] error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    AMDownloadJob *job;
    @synchronized (self) {
        job = _jobs[@(task.taskIdentifier)];
        [_jobs removeObjectForKey:@(task.taskIdentifier)];
        [_tasks removeObject:task];
    }
    if (!job) return;
    BOOL cancelled = [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled;
    NSError *err = error;
    NSInteger code = [task.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)task.response).statusCode : 200;
    if (!err && (code < 200 || code >= 300)) err = AMError([NSString stringWithFormat:@"Téléchargement échoué (%ld)", (long)code]);
    if (!err && ![[NSFileManager defaultManager] fileExistsAtPath:job.dest]) err = AMError(@"Download failed");
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!err && job.progress) job.progress(1);
        job.done(err, cancelled);
    });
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
    NSArray *tasks;
    @synchronized (self) { tasks = _tasks.allObjects; }
    for (NSURLSessionTask *t in tasks) [t cancel];
}

@end

#pragma mark - Lyrics

static NSURLSession *AMWebSession(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration defaultSessionConfiguration];
        c.timeoutIntervalForRequest = 15;
        c.HTTPAdditionalHeaders = @{@"User-Agent": @"AmethystMusic/1.0"};
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

static NSString *AMQueryEscape(NSString *s) {
    return [s stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]] ?: s;
}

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
    [[AMWebSession() dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        AMLyricsResult result = AMLyricsFailed;
        NSString *lrc = nil;
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (!error && code == 404) result = AMLyricsNotFound;
        else if (!error && code >= 200 && code < 300) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:[NSDictionary class]]) {
                NSString *synced = AMJSONString(json[@"syncedLyrics"]) ?: @"";
                NSString *plain = AMJSONString(json[@"plainLyrics"]) ?: @"";
                lrc = AMNonBlank(synced) ?: plain;
                result = AMNonBlank(lrc) ? AMLyricsFound : AMLyricsNotFound;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(result, lrc); });
    }] resume];
}

+ (NSArray<AMLyricLine *> *)parseLrc:(NSString *)lrc {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\\[(\\d{2}):(\\d{2})\\.(\\d{2,3})](.*)" options:0 error:nil];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in [lrc componentsSeparatedByString:@"\n"]) {
        NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!m) continue;
        NSInteger min = [[line substringWithRange:[m rangeAtIndex:1]] integerValue];
        NSInteger sec = [[line substringWithRange:[m rangeAtIndex:2]] integerValue];
        NSInteger ms = [[line substringWithRange:[m rangeAtIndex:3]] integerValue];
        if (ms < 100 && [m rangeAtIndex:3].length == 2) ms *= 10;
        AMLyricLine *l = [AMLyricLine new];
        l.timeMs = (min * 60 + sec) * 1000 + ms;
        l.text = [[line substringWithRange:[m rangeAtIndex:4]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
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
    NSURLRequest *req = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:10];
    [[AMWebSession() dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id json = (!error && code >= 200 && code < 300 && data) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done([json isKindOfClass:[NSDictionary class]] ? json : nil); });
    }] resume];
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
