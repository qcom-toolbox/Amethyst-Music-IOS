// AMJSON and AMHTTP (see AMClassic.h).
#import "AMClassic.h"

#pragma mark - JSON

typedef struct {
    const uint8_t *p, *end;
    int depth;
} AMJSONReader;

static void AMSkipSpace(AMJSONReader *r) {
    while (r->p < r->end && (*r->p == ' ' || *r->p == '\t' || *r->p == '\n' || *r->p == '\r')) r->p++;
}

static id AMReadValue(AMJSONReader *r);

static BOOL AMReadHex4(AMJSONReader *r, unichar *out) {
    if (r->end - r->p < 4) return NO;
    unichar v = 0;
    for (int i = 0; i < 4; i++) {
        uint8_t c = r->p[i];
        v <<= 4;
        if (c >= '0' && c <= '9') v |= c - '0';
        else if (c >= 'a' && c <= 'f') v |= c - 'a' + 10;
        else if (c >= 'A' && c <= 'F') v |= c - 'A' + 10;
        else return NO;
    }
    r->p += 4;
    *out = v;
    return YES;
}

static NSString *AMReadString(AMJSONReader *r) {
    if (r->p >= r->end || *r->p != '"') return nil;
    r->p++;
    // Fast path: no escapes.
    const uint8_t *start = r->p;
    while (r->p < r->end && *r->p != '"' && *r->p != '\\') r->p++;
    if (r->p < r->end && *r->p == '"') {
        NSString *s = [[NSString alloc] initWithBytes:start length:r->p - start encoding:NSUTF8StringEncoding];
        r->p++;
        return s ?: @"";
    }
    NSMutableData *buf = [NSMutableData dataWithBytes:start length:r->p - start];
    while (r->p < r->end) {
        uint8_t c = *r->p++;
        if (c == '"') {
            NSString *s = [[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding];
            return s ?: @"";
        }
        if (c != '\\') { [buf appendBytes:&c length:1]; continue; }
        if (r->p >= r->end) return nil;
        uint8_t e = *r->p++;
        uint8_t ch = 0;
        switch (e) {
            case '"': ch = '"'; break;
            case '\\': ch = '\\'; break;
            case '/': ch = '/'; break;
            case 'b': ch = '\b'; break;
            case 'f': ch = '\f'; break;
            case 'n': ch = '\n'; break;
            case 'r': ch = '\r'; break;
            case 't': ch = '\t'; break;
            case 'u': {
                unichar u;
                if (!AMReadHex4(r, &u)) return nil;
                uint32_t cp = u;
                if (u >= 0xD800 && u <= 0xDBFF && r->end - r->p >= 6 && r->p[0] == '\\' && r->p[1] == 'u') {
                    const uint8_t *save = r->p;
                    r->p += 2;
                    unichar lo;
                    if (AMReadHex4(r, &lo) && lo >= 0xDC00 && lo <= 0xDFFF) cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
                    else r->p = save;
                }
                if (cp >= 0xD800 && cp <= 0xDFFF) cp = 0xFFFD;
                uint8_t out[4];
                int n;
                if (cp < 0x80) { out[0] = cp; n = 1; }
                else if (cp < 0x800) { out[0] = 0xC0 | (cp >> 6); out[1] = 0x80 | (cp & 0x3F); n = 2; }
                else if (cp < 0x10000) { out[0] = 0xE0 | (cp >> 12); out[1] = 0x80 | ((cp >> 6) & 0x3F); out[2] = 0x80 | (cp & 0x3F); n = 3; }
                else { out[0] = 0xF0 | (cp >> 18); out[1] = 0x80 | ((cp >> 12) & 0x3F); out[2] = 0x80 | ((cp >> 6) & 0x3F); out[3] = 0x80 | (cp & 0x3F); n = 4; }
                [buf appendBytes:out length:n];
                continue;
            }
            default: return nil;
        }
        [buf appendBytes:&ch length:1];
    }
    return nil;
}

static id AMReadNumber(AMJSONReader *r) {
    const uint8_t *start = r->p;
    BOOL isFloat = NO;
    if (r->p < r->end && (*r->p == '-' || *r->p == '+')) r->p++;
    while (r->p < r->end) {
        uint8_t c = *r->p;
        if (c >= '0' && c <= '9') { r->p++; continue; }
        if (c == '.' || c == 'e' || c == 'E' || c == '-' || c == '+') { isFloat = YES; r->p++; continue; }
        break;
    }
    if (r->p == start) return nil;
    char tmp[64];
    size_t len = MIN((size_t)(r->p - start), sizeof(tmp) - 1);
    memcpy(tmp, start, len);
    tmp[len] = 0;
    if (!isFloat) return [NSNumber numberWithLongLong:strtoll(tmp, NULL, 10)];
    return [NSNumber numberWithDouble:strtod(tmp, NULL)];
}

static BOOL AMMatch(AMJSONReader *r, const char *word) {
    size_t n = strlen(word);
    if ((size_t)(r->end - r->p) < n || memcmp(r->p, word, n) != 0) return NO;
    r->p += n;
    return YES;
}

static id AMReadValue(AMJSONReader *r) {
    if (++r->depth > 512) return nil;
    AMSkipSpace(r);
    id result = nil;
    if (r->p >= r->end) { r->depth--; return nil; }
    uint8_t c = *r->p;
    if (c == '{') {
        r->p++;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        AMSkipSpace(r);
        if (r->p < r->end && *r->p == '}') { r->p++; result = d; }
        else for (;;) {
            AMSkipSpace(r);
            NSString *key = AMReadString(r);
            if (!key) break;
            AMSkipSpace(r);
            if (r->p >= r->end || *r->p != ':') break;
            r->p++;
            id v = AMReadValue(r);
            if (!v) break;
            [d setObject:v forKey:key];
            AMSkipSpace(r);
            if (r->p < r->end && *r->p == ',') { r->p++; continue; }
            if (r->p < r->end && *r->p == '}') { r->p++; result = d; }
            break;
        }
    } else if (c == '[') {
        r->p++;
        NSMutableArray *a = [NSMutableArray array];
        AMSkipSpace(r);
        if (r->p < r->end && *r->p == ']') { r->p++; result = a; }
        else for (;;) {
            id v = AMReadValue(r);
            if (!v) break;
            [a addObject:v];
            AMSkipSpace(r);
            if (r->p < r->end && *r->p == ',') { r->p++; continue; }
            if (r->p < r->end && *r->p == ']') { r->p++; result = a; }
            break;
        }
    } else if (c == '"') {
        result = AMReadString(r);
    } else if (AMMatch(r, "true")) {
        result = [NSNumber numberWithBool:YES];
    } else if (AMMatch(r, "false")) {
        result = [NSNumber numberWithBool:NO];
    } else if (AMMatch(r, "null")) {
        result = [NSNull null];
    } else {
        result = AMReadNumber(r);
    }
    r->depth--;
    return result;
}

static void AMWriteString(NSMutableString *out, NSString *s) {
    [out appendString:@"\""];
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        switch (c) {
            case '"': [out appendString:@"\\\""]; break;
            case '\\': [out appendString:@"\\\\"]; break;
            case '\n': [out appendString:@"\\n"]; break;
            case '\r': [out appendString:@"\\r"]; break;
            case '\t': [out appendString:@"\\t"]; break;
            default:
                if (c < 0x20) [out appendFormat:@"\\u%04x", c];
                else [out appendFormat:@"%C", c];
        }
    }
    [out appendString:@"\""];
}

static BOOL AMWriteValue(NSMutableString *out, id v) {
    if ([v isKindOfClass:[NSString class]]) { AMWriteString(out, v); return YES; }
    if ([v isKindOfClass:[NSNull class]]) { [out appendString:@"null"]; return YES; }
    if ([v isKindOfClass:[NSNumber class]]) {
        if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) {
            [out appendString:[v boolValue] ? @"true" : @"false"];
        } else {
            const char *t = [v objCType];
            if (strcmp(t, "f") == 0 || strcmp(t, "d") == 0) [out appendFormat:@"%.17g", [v doubleValue]];
            else [out appendFormat:@"%lld", [v longLongValue]];
        }
        return YES;
    }
    if ([v isKindOfClass:[NSArray class]]) {
        [out appendString:@"["];
        BOOL first = YES;
        for (id item in v) {
            if (!first) [out appendString:@","];
            first = NO;
            if (!AMWriteValue(out, item)) return NO;
        }
        [out appendString:@"]"];
        return YES;
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        [out appendString:@"{"];
        BOOL first = YES;
        for (id key in v) {
            if (![key isKindOfClass:[NSString class]]) return NO;
            if (!first) [out appendString:@","];
            first = NO;
            AMWriteString(out, key);
            [out appendString:@":"];
            if (!AMWriteValue(out, [v objectForKey:key])) return NO;
        }
        [out appendString:@"}"];
        return YES;
    }
    return NO;
}

@implementation AMJSON

static BOOL AMUseOwnJSON(void) {
    const char *e = getenv("AM_FORCE_OWN_JSON");
    return (e && e[0] == '1') || !NSClassFromString(@"NSJSONSerialization");
}

+ (id)parse:(NSData *)data {
    if (!data.length) return nil;
    if (!AMUseOwnJSON()) {
        return [NSClassFromString(@"NSJSONSerialization") JSONObjectWithData:data options:0 error:NULL];
    }
    AMJSONReader r = {data.bytes, (const uint8_t *)data.bytes + data.length, 0};
    // Skip a UTF-8 BOM.
    if (data.length >= 3 && r.p[0] == 0xEF && r.p[1] == 0xBB && r.p[2] == 0xBF) r.p += 3;
    id v = AMReadValue(&r);
    AMSkipSpace(&r);
    return (v && r.p == r.end) ? v : nil;
}

+ (NSData *)dataWithObject:(id)object {
    if (!AMUseOwnJSON()) {
        return [NSClassFromString(@"NSJSONSerialization") dataWithJSONObject:object options:0 error:NULL];
    }
    NSMutableString *out = [NSMutableString string];
    if (!AMWriteValue(out, object)) return nil;
    return [out dataUsingEncoding:NSUTF8StringEncoding];
}

@end

#pragma mark - HTTP

@interface AMHTTP ()
@property (nonatomic, strong) NSURLRequest *request;
@property (nonatomic, copy) void (^done)(NSData *, NSHTTPURLResponse *, NSError *);
@end

@implementation AMHTTP {
    NSURLConnection *_connection;
    NSMutableData *_data;
    NSFileHandle *_file;
    NSString *_tempPath;
    NSHTTPURLResponse *_response;
    long long _received, _expected;
    AMHTTP *_keepAlive; // self while running
}

+ (instancetype)send:(NSURLRequest *)request trustedHost:(NSString *)host
                done:(void (^)(NSData *, NSHTTPURLResponse *, NSError *))done {
    AMHTTP *h = [[self alloc] initWithRequest:request done:done];
    h.trustedHost = host;
    [h start];
    return h;
}

- (instancetype)initWithRequest:(NSURLRequest *)request done:(void (^)(NSData *, NSHTTPURLResponse *, NSError *))done {
    if ((self = [super init])) {
        _request = request;
        _done = [done copy];
    }
    return self;
}

- (void)start {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:@selector(start) withObject:nil waitUntilDone:NO];
        return;
    }
    if (_connection) return;
    _keepAlive = self;
    _data = [NSMutableData data];
    _connection = [[NSURLConnection alloc] initWithRequest:_request delegate:self startImmediately:NO];
    [_connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [_connection start];
}

- (void)cancel {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:@selector(cancel) withObject:nil waitUntilDone:NO];
        return;
    }
    if (!_connection) return;
    [_connection cancel];
    [self finish:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]];
}

- (void)finish:(NSError *)error {
    if (!_connection && !_keepAlive) return;
    _connection = nil;
    [_file closeFile];
    _file = nil;
    NSData *data = nil;
    if (_destinationPath) {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (!error && _tempPath) {
            [fm removeItemAtPath:_destinationPath error:NULL];
            if (![fm moveItemAtPath:_tempPath toPath:_destinationPath error:NULL]) {
                error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
            }
        }
        if (_tempPath) [fm removeItemAtPath:_tempPath error:NULL];
    } else {
        data = _data;
    }
    _data = nil;
    void (^done)(NSData *, NSHTTPURLResponse *, NSError *) = _done;
    _done = nil;
    AMHTTP *keep = _keepAlive;
    _keepAlive = nil;
    if (done) done(data, _response, error);
    (void)keep;
}

#pragma mark NSURLConnection delegate

- (BOOL)connection:(NSURLConnection *)connection canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space {
    return [space.authenticationMethod isEqualToString:@"NSURLAuthenticationMethodServerTrust"];
}

- (void)connection:(NSURLConnection *)connection didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    BOOL trust = [space respondsToSelector:@selector(serverTrust)] && space.serverTrust && _trustedHost &&
                 [space.host isEqualToString:_trustedHost] &&
                 [space.authenticationMethod isEqualToString:@"NSURLAuthenticationMethodServerTrust"];
    if (trust && [NSURLCredential respondsToSelector:@selector(credentialForTrust:)]) {
        [challenge.sender useCredential:[NSURLCredential credentialForTrust:space.serverTrust] forAuthenticationChallenge:challenge];
    } else if ([challenge.sender respondsToSelector:@selector(performDefaultHandlingForAuthenticationChallenge:)]) {
        [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
    } else {
        [challenge.sender continueWithoutCredentialForAuthenticationChallenge:challenge];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    _response = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
    _expected = response.expectedContentLength;
    _received = 0;
    [_data setLength:0];
    if (_destinationPath) {
        [_file closeFile];
        _tempPath = [_destinationPath stringByAppendingString:@".part"];
        [[NSFileManager defaultManager] createFileAtPath:_tempPath contents:nil attributes:nil];
        _file = [NSFileHandle fileHandleForWritingAtPath:_tempPath];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    _received += data.length;
    if (_file) [_file writeData:data];
    else [_data appendData:data];
    if (_progress) _progress(_received, _expected);
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self finish:nil];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finish:error];
}

- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)cachedResponse {
    return _destinationPath ? nil : cachedResponse;
}

@end
