#import "AMClient.h"
#import "AMPreferences.h"
#import "AMText.h"

BOOL AMHandleServerTrust(NSURLAuthenticationChallenge *challenge, NSString *host,
                         void (^completion)(NSURLSessionAuthChallengeDisposition, NSURLCredential *)) {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    if ([space.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] && host &&
        [space.host isEqualToString:host] && space.serverTrust) {
        completion(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:space.serverTrust]);
        return YES;
    }
    completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    return NO;
}

static NSString *AMFormEscape(NSString *s) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
        [set addCharactersInString:@"-._~"];
        allowed = set;
    });
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: s;
}

static NSData *AMFormEncode(NSArray<NSArray<NSString *> *> *params) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSArray *p in params) [parts addObject:[NSString stringWithFormat:@"%@=%@", AMFormEscape(p[0]), AMFormEscape(p[1])]];
    return [[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
}

@interface AMClient () <NSURLSessionDelegate>
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *password;
@end

@implementation AMClient

+ (NSArray<NSString *> *)defaultGenres {
    return @[@"Autre", @"Phonk/Funk", @"Rap", @"Pop", @"Rock", @"Electro", @"Hyperpop", @"Nightcore", @"Qualité inférieure"];
}

- (instancetype)initWithBaseUrl:(NSString *)baseUrl {
    if ((self = [super init])) {
        _baseUrl = [AMPreferences normalizeServerUrl:baseUrl];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 60;
        config.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        config.HTTPShouldSetCookies = YES;
        config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    }
    return self;
}

- (void)dealloc { [_session finishTasksAndInvalidate]; }

- (void)setUsername:(NSString *)username password:(NSString *)password {
    _username = [username copy];
    _password = [password copy];
}

- (BOOL)hasCredentials { return self.username != nil && self.password != nil; }

- (NSString *)host { return [NSURL URLWithString:self.baseUrl].host; }

- (void)clearSession {
    NSURL *url = [NSURL URLWithString:self.baseUrl];
    NSHTTPCookieStorage *store = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    for (NSHTTPCookie *c in [store cookiesForURL:url]) [store deleteCookie:c];
}

- (BOOL)hasValidSession {
    NSURL *url = [NSURL URLWithString:self.baseUrl];
    return url && [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url].count > 0;
}

- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    AMHandleServerTrust(challenge, [self host], completionHandler);
}

#pragma mark - URLs

- (NSURL *)apiURL:(NSString *)action extra:(NSString *)extra {
    NSString *s = [NSString stringWithFormat:@"%@/api.php?action=%@%@", self.baseUrl, AMFormEscape(action), extra ?: @""];
    return [NSURL URLWithString:s];
}

- (NSURL *)musicURL:(NSInteger)trackId { return [self apiURL:@"stream" extra:[NSString stringWithFormat:@"&q=%ld", (long)trackId]]; }
- (NSURL *)coverURL:(NSInteger)trackId { return [self apiURL:@"cover" extra:[NSString stringWithFormat:@"&q=%ld", (long)trackId]]; }

#pragma mark - Requests

/// POST api.php?action=…, credentials appended. `done` gets the body or an error, on the main queue.
- (void)post:(NSString *)action params:(NSDictionary<NSString *, NSString *> *)params
        done:(void (^)(NSData *data, NSError *error))done {
    NSMutableArray *all = [NSMutableArray array];
    [params enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { [all addObject:@[k, v]]; }];
    if (self.username) [all addObject:@[@"username", self.username]];
    if (self.password) [all addObject:@[@"password", self.password]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[self apiURL:action extra:nil]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 30;
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = AMFormEncode(all);
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSError *err = error;
        if (!err && [response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSInteger code = ((NSHTTPURLResponse *)response).statusCode;
            if (code < 200 || code >= 300) err = AMError([NSString stringWithFormat:@"HTTP %ld", (long)code]);
        }
        if (!err && data.length == 0) err = AMError(@"Empty response");
        dispatch_async(dispatch_get_main_queue(), ^{ done(err ? nil : data, err); });
    }] resume];
}

static id AMParse(NSData *data) {
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

/// nil when OK, an error for {"status":"error", ...}.
static NSError *AMStatusError(NSData *data, NSString *fallback) {
    id obj = AMParse(data);
    if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"status"] isEqual:@"error"]) {
        return AMError(AMJSONString(obj[@"message"]) ?: fallback);
    }
    return nil;
}

- (void)simple:(NSString *)action params:(NSDictionary *)params fallback:(NSString *)fallback done:(AMErrorBlock)done {
    [self post:action params:params done:^(NSData *data, NSError *error) {
        done(error ?: AMStatusError(data, fallback));
    }];
}

- (void)validateServer:(void (^)(NSString *, NSError *))done {
    [self post:@"list" params:@{} done:^(NSData *data, NSError *error) {
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if ([AMTrim(text) hasPrefix:@"["]) done(@"Amethyst Music", nil);
        else done(nil, AMError(@"Serveur Amethyst non détecté"));
    }];
}

- (void)login:(NSString *)user password:(NSString *)pass done:(void (^)(BOOL, NSError *))done {
    [self post:@"login" params:@{@"username": user, @"password": pass} done:^(NSData *data, NSError *error) {
        if (error) { done(NO, error); return; }
        id json = AMParse(data);
        if (![json isKindOfClass:[NSDictionary class]]) { done(NO, AMError(@"Invalid response")); return; }
        if ([json[@"status"] isEqual:@"error"]) { done(NO, AMError(AMJSONString(json[@"message"]) ?: @"Login failed")); return; }
        done(AMJSONFlag(json[@"is_admin"]), nil);
    }];
}

- (void)registerUser:(NSString *)user password:(NSString *)pass done:(AMErrorBlock)done {
    [self post:@"register" params:@{@"username": user, @"password": pass} done:^(NSData *data, NSError *error) {
        if (error) { done(error); return; }
        id json = AMParse(data);
        if (![json isKindOfClass:[NSDictionary class]]) { done(AMError(@"Invalid response")); return; }
        done([json[@"status"] isEqual:@"error"] ? AMError(AMJSONString(json[@"message"]) ?: @"Registration failed") : nil);
    }];
}

- (void)tracksFrom:(NSString *)action params:(NSDictionary *)params done:(AMTracksBlock)done {
    [self post:action params:params done:^(NSData *data, NSError *error) {
        if (error) { done(nil, error); return; }
        id json = AMParse(data);
        if (![json isKindOfClass:[NSArray class]]) { done(nil, AMError(@"Invalid response")); return; }
        done([AMTrack tracksWithJSONArray:json], nil);
    }];
}

- (void)fetchTracks:(AMTracksBlock)done { [self tracksFrom:@"list" params:@{} done:done]; }

- (void)incrementPlay:(NSInteger)trackId {
    [self post:@"increment_play" params:@{@"track_id": [@(trackId) stringValue]} done:^(NSData *d, NSError *e) {}];
}

- (void)fetchRecommendations:(NSInteger)limit done:(AMTracksBlock)done {
    [self tracksFrom:@"recommend" params:@{@"limit": [@(limit) stringValue]} done:done];
}

- (void)fetchHistory:(NSInteger)limit done:(AMTracksBlock)done {
    [self post:@"history" params:@{@"limit": [@(limit) stringValue]} done:^(NSData *data, NSError *error) {
        if (error) { done(nil, error); return; }
        id json = AMParse(data);
        if ([json isKindOfClass:[NSDictionary class]]) { done(nil, AMError(AMJSONString(json[@"message"]) ?: @"Failed to load history")); return; }
        done([AMTrack tracksWithJSONArray:json], nil);
    }];
}

- (void)fetchUserAffinity:(void (^)(AMUserAffinity *))done {
    [self post:@"user_affinity" params:@{} done:^(NSData *data, NSError *error) {
        id json = AMParse(data);
        done([json isKindOfClass:[NSDictionary class]] ? [AMUserAffinity affinityWithJSON:json] : nil);
    }];
}

/// api.php has no genres endpoint; index.php renders them as <select name="genre"> options once logged in.
- (void)fetchGenres:(void (^)(NSArray<NSString *> *))done {
    if (!self.username || !self.password) { done([AMClient defaultGenres]); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[self.baseUrl stringByAppendingString:@"/index.php"]]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = AMFormEncode(@[@[@"username", self.username], @[@"password", self.password], @[@"login", @"1"]]);
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSArray *parsed = @[];
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (!error && code >= 200 && code < 300 && data) {
            NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (html) parsed = [AMClient parseGenres:html];
        }
        NSArray *result = parsed.count ? parsed : [AMClient defaultGenres];
        dispatch_async(dispatch_get_main_queue(), ^{ done(result); });
    }] resume];
}

+ (NSArray *)parseGenres:(NSString *)html {
    NSRegularExpression *select = [NSRegularExpression regularExpressionWithPattern:@"<select name=\"genre\">(.*?)</select>"
                                                                            options:NSRegularExpressionDotMatchesLineSeparators error:nil];
    NSTextCheckingResult *m = [select firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
    if (!m) return @[];
    NSString *body = [html substringWithRange:[m rangeAtIndex:1]];
    NSRegularExpression *option = [NSRegularExpression regularExpressionWithPattern:@"<option value=\"([^\"]*)\">" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *o in [option matchesInString:body options:0 range:NSMakeRange(0, body.length)]) {
        [out addObject:AMHtmlDecode([body substringWithRange:[o rangeAtIndex:1]])];
    }
    return out;
}

#pragma mark - Multipart

- (void)multipart:(NSString *)action fields:(NSArray<NSArray<NSString *> *> *)fields
            files:(NSArray<NSDictionary *> *)files fallback:(NSString *)fallback done:(AMErrorBlock)done {
    NSString *boundary = [NSString stringWithFormat:@"Boundary-%@", [NSUUID UUID].UUIDString];
    NSMutableData *body = [NSMutableData data];
    void (^append)(NSString *) = ^(NSString *s) { [body appendData:[s dataUsingEncoding:NSUTF8StringEncoding]]; };
    NSMutableArray *all = [fields mutableCopy];
    if (self.username) [all addObject:@[@"username", self.username]];
    if (self.password) [all addObject:@[@"password", self.password]];
    // Text fields first for better server compatibility, files last.
    for (NSArray *f in all) {
        append([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n", boundary, f[0], f[1]]);
    }
    for (NSDictionary *f in files) {
        append([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"; filename=\"%@\"\r\nContent-Type: %@\r\n\r\n",
                boundary, f[@"field"], f[@"filename"], f[@"mime"]]);
        [body appendData:f[@"data"]];
        append(@"\r\n");
    }
    append([NSString stringWithFormat:@"--%@--\r\n", boundary]);
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[self apiURL:action extra:nil]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 300;
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
    [[self.session uploadTaskWithRequest:req fromData:body completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSError *err = error;
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
        if (!err && (code < 200 || code >= 300)) err = AMError([NSString stringWithFormat:@"%@ (HTTP %ld)", fallback, (long)code]);
        if (!err) err = AMStatusError(data, fallback);
        dispatch_async(dispatch_get_main_queue(), ^{ done(err); });
    }] resume];
}

- (void)uploadTitle:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
              music:(NSData *)music musicName:(NSString *)musicName cover:(NSData *)cover coverName:(NSString *)coverName done:(AMErrorBlock)done {
    NSMutableArray *files = [NSMutableArray arrayWithObject:@{@"field": @"music", @"filename": musicName, @"mime": @"application/octet-stream", @"data": music}];
    if (cover && coverName) [files addObject:@{@"field": @"cover", @"filename": coverName, @"mime": @"image/*", @"data": cover}];
    [self multipart:@"upload" fields:@[@[@"title", title], @[@"artist", artist], @[@"genre", genre], @[@"album", album]]
              files:files fallback:@"Upload failed" done:done];
}

- (void)editTrack:(NSInteger)trackId title:(NSString *)title artist:(NSString *)artist genre:(NSString *)genre album:(NSString *)album
            cover:(NSData *)cover coverName:(NSString *)coverName done:(AMErrorBlock)done {
    NSMutableArray *files = [NSMutableArray array];
    if (cover && coverName) [files addObject:@{@"field": @"new_cover", @"filename": coverName, @"mime": @"image/*", @"data": cover}];
    [self multipart:@"edit_track"
             fields:@[@[@"track_id", [@(trackId) stringValue]], @[@"title", title], @[@"artist", artist], @[@"new_genre", genre], @[@"new_album", album]]
              files:files fallback:@"Edit failed" done:done];
}

- (void)deleteTrack:(NSInteger)trackId done:(AMErrorBlock)done {
    [self simple:@"delete_track" params:@{@"track_id": [@(trackId) stringValue]} fallback:@"Delete failed" done:done];
}

#pragma mark - Playlists

- (void)fetchPlaylists:(void (^)(NSArray<AMPlaylist *> *, NSError *))done {
    [self post:@"playlists" params:@{} done:^(NSData *data, NSError *error) {
        if (error) { done(nil, error); return; }
        id json = AMParse(data);
        if (![json isKindOfClass:[NSArray class]]) { done(nil, AMError(@"Invalid response")); return; }
        NSMutableArray *out = [NSMutableArray array];
        for (id item in json) { AMPlaylist *p = [AMPlaylist playlistWithJSON:item]; if (p) [out addObject:p]; }
        done(out, nil);
    }];
}

- (void)fetchPlaylistTracks:(NSArray<NSNumber *> *)ids done:(AMTracksBlock)done {
    if (!ids.count) { done(@[], nil); return; }
    [self fetchTracks:^(NSArray<AMTrack *> *tracks, NSError *error) {
        if (error) { done(nil, error); return; }
        NSMutableDictionary *byId = [NSMutableDictionary dictionary];
        for (AMTrack *t in tracks) if (!byId[@(t.trackId)]) byId[@(t.trackId)] = t;
        NSMutableArray *out = [NSMutableArray array];
        for (NSNumber *i in ids) if (byId[i]) [out addObject:byId[i]];
        done(out, nil);
    }];
}

- (void)createPlaylist:(NSString *)name isPublic:(BOOL)isPublic done:(AMErrorBlock)done {
    [self simple:@"playlist_create" params:@{@"name": name, @"is_public": isPublic ? @"1" : @"0"} fallback:@"Failed to create playlist" done:done];
}

- (void)mod:(NSInteger)playlistId mode:(NSString *)mode extra:(NSDictionary *)extra fallback:(NSString *)fallback done:(AMErrorBlock)done {
    NSMutableDictionary *params = [extra mutableCopy];
    params[@"playlist_id"] = [@(playlistId) stringValue];
    params[@"mode"] = mode;
    [self simple:@"playlist_mod" params:params fallback:fallback done:done];
}

- (void)renamePlaylist:(NSInteger)playlistId name:(NSString *)name done:(AMErrorBlock)done {
    [self mod:playlistId mode:@"rename" extra:@{@"new_name": name} fallback:@"Failed to rename playlist" done:done];
}

- (void)setPlaylist:(NSInteger)playlistId public:(BOOL)isPublic done:(AMErrorBlock)done {
    [self mod:playlistId mode:@"visibility" extra:@{@"is_public": isPublic ? @"1" : @"0"} fallback:@"Failed to change playlist visibility" done:done];
}

- (void)reorderPlaylist:(NSInteger)playlistId songIds:(NSArray<NSNumber *> *)ids done:(AMErrorBlock)done {
    NSMutableArray *strs = [NSMutableArray array];
    for (NSNumber *n in ids) [strs addObject:n.stringValue];
    [self mod:playlistId mode:@"reorder" extra:@{@"song_ids": [strs componentsJoinedByString:@","]} fallback:@"Failed to reorder playlist" done:done];
}

- (void)addToPlaylist:(NSInteger)playlistId trackId:(NSInteger)trackId done:(AMErrorBlock)done {
    [self mod:playlistId mode:@"add" extra:@{@"track_id": [@(trackId) stringValue]} fallback:@"Failed to add to playlist" done:done];
}

- (void)removeFromPlaylist:(NSInteger)playlistId trackId:(NSInteger)trackId done:(AMErrorBlock)done {
    [self mod:playlistId mode:@"remove" extra:@{@"track_id": [@(trackId) stringValue]} fallback:@"Failed to remove from playlist" done:done];
}

- (void)deletePlaylist:(NSInteger)playlistId done:(AMErrorBlock)done {
    [self mod:playlistId mode:@"delete" extra:@{} fallback:@"Failed to delete playlist" done:done];
}

@end
