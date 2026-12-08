#import "AMImageLoader.h"
#import "AMAppModel.h"
#import "AMClient.h"
#import "src/webp/decode.h"

@interface AMImageLoader () <NSURLSessionDelegate>
@end

@implementation AMImageLoader {
    NSCache *_memory;
    NSURLSession *_session;
    NSMutableDictionary<NSURL *, NSMutableArray *> *_waiting;
    NSString *_trustedHost; // the configured server's host; read on the session's delegate queue
}

+ (instancetype)shared {
    static AMImageLoader *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [AMImageLoader new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _memory = [NSCache new];
        _memory.countLimit = 400;
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.URLCache = [[NSURLCache alloc] initWithMemoryCapacity:20 * 1024 * 1024 diskCapacity:200 * 1024 * 1024 diskPath:@"covers"];
        config.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        config.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        // Needs a delegate: like AMClient and the downloader, cover requests must accept the
        // configured server's certificate. Without it, servers whose chain iOS 7–12 doesn't trust
        // (self-signed, or Let's Encrypt's ISRG root on older trust stores) serve the API but no covers.
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
        _waiting = [NSMutableDictionary dictionary];
    }
    return self;
}

- (UIImage *)cachedImageForURL:(NSURL *)url { return url ? [_memory objectForKey:url] : nil; }

static BOOL AMIsWebP(NSData *data) {
    if (data.length < 12) return NO;
    const char *b = data.bytes;
    return memcmp(b, "RIFF", 4) == 0 && memcmp(b + 8, "WEBP", 4) == 0;
}

static void AMFreeWebP(void *info, const void *pixels, size_t size) { WebPFree((void *)pixels); }

/// The server serves covers as WebP, which UIImage only decodes from iOS 14: decode those with
/// the bundled libwebp (AmethystMusic/ThirdParty/libwebp) on every iOS version so 7–14 behave the same.
static UIImage *AMDecodeWebP(NSData *data) {
    int w = 0, h = 0;
    uint8_t *rgba = WebPDecodeRGBA(data.bytes, data.length, &w, &h);
    if (!rgba || w <= 0 || h <= 0) { if (rgba) WebPFree(rgba); return nil; }
    size_t stride = (size_t)w * 4;
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, rgba, stride * h, AMFreeWebP);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGImageRef cg = CGImageCreate(w, h, 8, 32, stride, space, kCGBitmapByteOrderDefault | kCGImageAlphaLast,
                                  provider, NULL, NO, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (!cg) return nil;
    UIImage *image = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return image;
}

static UIImage *AMThumbnail(NSData *data) {
    UIImage *image = nil;
    if (data) image = AMIsWebP(data) ? AMDecodeWebP(data) : [UIImage imageWithData:data];
    if (!image) return nil;
    CGFloat maxSide = 600;
    CGSize s = image.size;
    CGFloat scale = MIN(1, maxSide / MAX(s.width, s.height));
    CGSize target = CGSizeMake(MAX(1, floor(s.width * scale)), MAX(1, floor(s.height * scale)));
    // Decode off the main thread (also flattens CMYK/odd formats).
    UIGraphicsBeginImageContextWithOptions(target, YES, 1);
    [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ?: image;
}

- (void)finish:(NSURL *)url image:(UIImage *)image {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (image) [self->_memory setObject:image forKey:url];
        NSArray *blocks = self->_waiting[url];
        [self->_waiting removeObjectForKey:url];
        for (void (^b)(UIImage *) in blocks) b(image);
    });
}

- (void)loadURL:(NSURL *)url done:(void (^)(UIImage *))done {
    UIImage *cached = [self cachedImageForURL:url];
    if (cached) { done(cached); return; }
    NSMutableArray *list = _waiting[url];
    if (list) { [list addObject:[done copy]]; return; }
    _waiting[url] = [NSMutableArray arrayWithObject:[done copy]];
    if (url.isFileURL) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self finish:url image:AMThumbnail([NSData dataWithContentsOfURL:url])];
        });
        return;
    }
    NSString *serverHost = [NSURL URLWithString:[AMAppModel shared].prefs.serverUrl ?: @""].host;
    @synchronized (self) { _trustedHost = [serverHost copy]; }
    NSURLRequest *request = [NSURLRequest requestWithURL:url];
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
        UIImage *image = (error || code >= 400) ? nil : AMThumbnail(data);
        if (!image) {
            // Don't let ReturnCacheDataElseLoad replay a bad response (login page, error) forever.
            [self->_session.configuration.URLCache removeCachedResponseForRequest:request];
            NSLog(@"[AMImageLoader] cover failed %@: HTTP %ld, %lu bytes, %@", url, (long)code, (unsigned long)data.length, error);
        }
        [self finish:url image:image];
    }] resume];
}

- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    NSString *host;
    @synchronized (self) { host = _trustedHost; }
    AMHandleServerTrust(challenge, host, completionHandler);
}

- (void)clear {
    [_memory removeAllObjects];
    [_session.configuration.URLCache removeAllCachedResponses];
}

@end

@implementation AMCoverView {
    UIImageView *_placeholder;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        _placeholderIcon = @"tab_home";
        _placeholder = [[UIImageView alloc] initWithFrame:self.bounds];
        _placeholder.contentMode = UIViewContentModeCenter;
        _placeholder.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_placeholder];
        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_imageView];
        [self applyTheme];
    }
    return self;
}

- (void)applyTheme {
    AMTheme *t = [AMAppModel shared].theme;
    self.backgroundColor = t.border;
    _placeholder.tintColor = t.textMuted;
    _placeholder.image = AMIcon(_placeholderIcon);
}

- (void)setPlaceholderIcon:(NSString *)placeholderIcon {
    _placeholderIcon = [placeholderIcon copy];
    _placeholder.image = AMIcon(placeholderIcon);
}

- (void)setUrl:(NSURL *)url {
    if (url && [url isEqual:_url] && _imageView.image) return;
    _url = [url copy];
    UIImage *cached = [[AMImageLoader shared] cachedImageForURL:url];
    _imageView.image = cached;
    _placeholder.hidden = cached != nil;
    if (cached && self.onImage) self.onImage(cached);
    if (!url || cached) return;
    __weak AMCoverView *weakSelf = self;
    [[AMImageLoader shared] loadURL:url done:^(UIImage *image) {
        AMCoverView *s = weakSelf;
        if (!s || ![s.url isEqual:url] || !image) return;
        s.imageView.image = image;
        s->_placeholder.hidden = YES;
        s.imageView.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{ s.imageView.alpha = 1; }];
        if (s.onImage) s.onImage(image);
    }];
}

@end
