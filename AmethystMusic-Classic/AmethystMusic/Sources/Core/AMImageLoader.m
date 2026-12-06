#import "AMImageLoader.h"
#import "AMAppModel.h"

@implementation AMImageLoader {
    AMCache *_memory;
    NSMutableDictionary<NSURL *, NSMutableArray *> *_waiting;
}

+ (instancetype)shared {
    static AMImageLoader *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [AMImageLoader new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _memory = [AMCache new];
        _memory.countLimit = AMSystemVersion() < 4 ? 120 : 400; // iPhone 2G/3G: 128 MB of RAM
        // Covers go through the shared URL cache (NSURLConnection uses it; on-disk from iOS 5).
        NSURLCache *cache = [[NSURLCache alloc] initWithMemoryCapacity:4 * 1024 * 1024 diskCapacity:100 * 1024 * 1024 diskPath:@"covers"];
        [NSURLCache setSharedURLCache:cache];
        _waiting = [NSMutableDictionary dictionary];
    }
    return self;
}

- (UIImage *)cachedImageForURL:(NSURL *)url { return url ? [_memory objectForKey:url] : nil; }

static UIImage *AMThumbnail(NSData *data) {
    UIImage *image = data ? [UIImage imageWithData:data] : nil;
    if (!image) return nil;
    CGFloat maxSide = AMSystemVersion() < 4 ? 320 : 600;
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

/// Off the main thread from iOS 4; before that UIKit drawing must stay on the main thread.
- (void)decode:(NSData *)data url:(NSURL *)url {
    void (^work)(void) = ^{
        NSData *bytes = data ?: [NSData dataWithContentsOfURL:url];
        [self finish:url image:AMThumbnail(bytes)];
    };
    if (AMSystemVersion() < 4) dispatch_async(dispatch_get_main_queue(), work);
    else dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), work);
}

- (void)loadURL:(NSURL *)url done:(void (^)(UIImage *))done {
    UIImage *cached = [self cachedImageForURL:url];
    if (cached) { done(cached); return; }
    NSMutableArray *list = _waiting[url];
    if (list) { [list addObject:[done copy]]; return; }
    _waiting[url] = [NSMutableArray arrayWithObject:[done copy]];
    if (url.isFileURL) {
        [self decode:nil url:url];
        return;
    }
    NSURLRequest *req = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:30];
    [AMHTTP send:req trustedHost:url.host done:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        NSInteger code = response ? response.statusCode : 200;
        if (error || code >= 400) { [self finish:url image:nil]; return; }
        [self decode:data url:url];
    }];
}

- (void)clear {
    [_memory removeAllObjects];
    [[NSURLCache sharedURLCache] removeAllCachedResponses];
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
