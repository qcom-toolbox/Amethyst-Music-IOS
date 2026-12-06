// AMPolyfill.m — adds the methods iPhone OS 2 – iOS 6 lack, at launch, only where they are missing.
//
// Two kinds of fix-ups:
//  * "add if missing": a method the running system doesn't have gets an implementation built from
//    older API (subscripting → objectAtIndex:, -presentViewController:… → -presentModalViewController:…).
//    On a system that has the method nothing changes.
//  * "below iOS 7": -tintColor didn't recolour images before iOS 7, so template glyphs (the app's
//    icons) are recoloured by hand in UIImageView/UIButton, and UIButtonTypeSystem becomes a custom
//    button. "below 3.0": UITableViewCell had no textLabel/detailTextLabel/imageView or styles.
#import "AMClassic.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

#pragma mark - Helpers

static void AMAdd(Class cls, SEL sel, IMP imp, const char *types) {
    if (!cls || class_getInstanceMethod(cls, sel)) return;
    class_addMethod(cls, sel, imp, types);
}

static void AMAddClassMethod(Class cls, SEL sel, IMP imp, const char *types) {
    if (!cls || class_getClassMethod(cls, sel)) return;
    class_addMethod(object_getClass(cls), sel, imp, types);
}

/// Replaces (or adds) `sel` on `cls` itself and returns the previous implementation, if any.
static IMP AMSwizzle(Class cls, SEL sel, IMP imp, const char *types) {
    Method m = class_getInstanceMethod(cls, sel);
    IMP old = m ? method_getImplementation(m) : NULL;
    class_replaceMethod(cls, sel, imp, m ? method_getTypeEncoding(m) : types);
    return old;
}

static char kTintKey, kTemplateKey, kOriginalImageKey, kButtonImagesKey, kSystemButtonKey, kTitleColorSetKey;
static char kRootVCKey, kRightItemsKey, kCellStyleKey, kCellTextKey, kCellDetailKey, kCellImageKey, kDummyTitleKey, kBackgroundViewKey;

static BOOL gPre7, gPre3;
static UIColor *gDefaultTint;

#pragma mark - Foundation

static id AM_objectAtIndexedSubscript(NSArray *self, SEL _cmd, NSUInteger i) { return [self objectAtIndex:i]; }
static void AM_setObjectAtIndexedSubscript(NSMutableArray *self, SEL _cmd, id obj, NSUInteger i) {
    if (i == self.count) [self addObject:obj]; else [self replaceObjectAtIndex:i withObject:obj];
}
static id AM_objectForKeyedSubscript(NSDictionary *self, SEL _cmd, id key) { return [self objectForKey:key]; }
static void AM_setObjectForKeyedSubscript(NSMutableDictionary *self, SEL _cmd, id obj, id key) {
    if (obj) [self setObject:obj forKey:key]; else [self removeObjectForKey:key];
}
static id AM_firstObject(NSArray *self, SEL _cmd) { return self.count ? [self objectAtIndex:0] : nil; }

static void AM_enumerateObjects(NSArray *self, SEL _cmd, void (^block)(id, NSUInteger, BOOL *)) {
    BOOL stop = NO;
    NSUInteger i = 0;
    for (id obj in [self copy]) { block(obj, i++, &stop); if (stop) break; }
}
static void AM_enumerateObjectsWithOptions(NSArray *self, SEL _cmd, NSEnumerationOptions opts, void (^block)(id, NSUInteger, BOOL *)) {
    BOOL stop = NO;
    NSArray *copy = [self copy];
    NSUInteger n = copy.count;
    for (NSUInteger k = 0; k < n; k++) {
        NSUInteger i = (opts & NSEnumerationReverse) ? n - 1 - k : k;
        block([copy objectAtIndex:i], i, &stop);
        if (stop) break;
    }
}
static NSUInteger AM_indexOfObjectPassingTest(NSArray *self, SEL _cmd, BOOL (^test)(id, NSUInteger, BOOL *)) {
    BOOL stop = NO;
    NSUInteger i = 0;
    for (id obj in self) {
        if (test(obj, i, &stop)) return i;
        if (stop) break;
        i++;
    }
    return NSNotFound;
}

/// Stable merge sort (NSSortStable semantics for every call).
static void AMMergeSort(__unsafe_unretained id *a, __unsafe_unretained id *tmp, NSUInteger n, NSComparator cmp) {
    if (n < 2) return;
    NSUInteger mid = n / 2;
    AMMergeSort(a, tmp, mid, cmp);
    AMMergeSort(a + mid, tmp, n - mid, cmp);
    NSUInteger i = 0, j = mid, k = 0;
    while (i < mid && j < n) tmp[k++] = (cmp(a[j], a[i]) == NSOrderedAscending) ? a[j++] : a[i++];
    while (i < mid) tmp[k++] = a[i++];
    while (j < n) tmp[k++] = a[j++];
    for (NSUInteger x = 0; x < n; x++) a[x] = tmp[x];
}

static NSArray *AMSorted(NSArray *array, NSComparator cmp) {
    NSUInteger n = array.count;
    if (n < 2) return [array copy];
    __unsafe_unretained id *items = (__unsafe_unretained id *)calloc(n, sizeof(id));
    __unsafe_unretained id *tmp = (__unsafe_unretained id *)calloc(n, sizeof(id));
    [array getObjects:items range:NSMakeRange(0, n)];
    AMMergeSort(items, tmp, n, cmp);
    NSArray *out = [NSArray arrayWithObjects:items count:n];
    free(items);
    free(tmp);
    return out;
}

static NSArray *AM_sortedArrayUsingComparator(NSArray *self, SEL _cmd, NSComparator cmp) { return AMSorted(self, cmp); }
static NSArray *AM_sortedArrayWithOptions(NSArray *self, SEL _cmd, NSSortOptions o, NSComparator cmp) { return AMSorted(self, cmp); }
static void AM_sortUsingComparator(NSMutableArray *self, SEL _cmd, NSComparator cmp) { [self setArray:AMSorted(self, cmp)]; }
static void AM_sortWithOptions(NSMutableArray *self, SEL _cmd, NSSortOptions o, NSComparator cmp) { [self setArray:AMSorted(self, cmp)]; }

static void AM_enumerateKeysAndObjects(NSDictionary *self, SEL _cmd, void (^block)(id, id, BOOL *)) {
    BOOL stop = NO;
    for (id key in [self allKeys]) { block(key, [self objectForKey:key], &stop); if (stop) break; }
}
static NSArray *AM_keysSortedByValueUsingComparator(NSDictionary *self, SEL _cmd, NSComparator cmp) {
    NSDictionary *d = self;
    return AMSorted([self allKeys], ^NSComparisonResult(id a, id b) { return cmp([d objectForKey:a], [d objectForKey:b]); });
}
static void AM_setEnumerateObjects(NSSet *self, SEL _cmd, void (^block)(id, BOOL *)) {
    BOOL stop = NO;
    for (id obj in [self allObjects]) { block(obj, &stop); if (stop) break; }
}

static NSString *AM_urlLastPathComponent(NSURL *self, SEL _cmd) { return [[self path] lastPathComponent]; }
static NSString *AM_urlPathExtension(NSURL *self, SEL _cmd) { return [[self path] pathExtension]; }
static BOOL AM_removeItemAtURL(NSFileManager *self, SEL _cmd, NSURL *url, NSError **err) {
    return url.path ? [self removeItemAtPath:url.path error:err] : NO;
}
static BOOL AM_moveItemAtURL(NSFileManager *self, SEL _cmd, NSURL *src, NSURL *dst, NSError **err) {
    return [self moveItemAtPath:src.path toPath:dst.path error:err];
}
static BOOL AM_copyItemAtURL(NSFileManager *self, SEL _cmd, NSURL *src, NSURL *dst, NSError **err) {
    return [self copyItemAtPath:src.path toPath:dst.path error:err];
}

static void InstallFoundation(void) {
    AMAdd([NSArray class], @selector(objectAtIndexedSubscript:), (IMP)AM_objectAtIndexedSubscript, "@@:I");
    AMAdd([NSMutableArray class], @selector(setObject:atIndexedSubscript:), (IMP)AM_setObjectAtIndexedSubscript, "v@:@I");
    AMAdd([NSDictionary class], @selector(objectForKeyedSubscript:), (IMP)AM_objectForKeyedSubscript, "@@:@");
    AMAdd([NSMutableDictionary class], @selector(setObject:forKeyedSubscript:), (IMP)AM_setObjectForKeyedSubscript, "v@:@@");
    AMAdd([NSArray class], @selector(firstObject), (IMP)AM_firstObject, "@@:");
    AMAdd([NSArray class], @selector(enumerateObjectsUsingBlock:), (IMP)AM_enumerateObjects, "v@:@?");
    AMAdd([NSArray class], @selector(enumerateObjectsWithOptions:usingBlock:), (IMP)AM_enumerateObjectsWithOptions, "v@:I@?");
    AMAdd([NSArray class], @selector(indexOfObjectPassingTest:), (IMP)AM_indexOfObjectPassingTest, "I@:@?");
    AMAdd([NSArray class], @selector(sortedArrayUsingComparator:), (IMP)AM_sortedArrayUsingComparator, "@@:@?");
    AMAdd([NSArray class], @selector(sortedArrayWithOptions:usingComparator:), (IMP)AM_sortedArrayWithOptions, "@@:I@?");
    AMAdd([NSMutableArray class], @selector(sortUsingComparator:), (IMP)AM_sortUsingComparator, "v@:@?");
    AMAdd([NSMutableArray class], @selector(sortWithOptions:usingComparator:), (IMP)AM_sortWithOptions, "v@:I@?");
    AMAdd([NSDictionary class], @selector(enumerateKeysAndObjectsUsingBlock:), (IMP)AM_enumerateKeysAndObjects, "v@:@?");
    AMAdd([NSDictionary class], @selector(keysSortedByValueUsingComparator:), (IMP)AM_keysSortedByValueUsingComparator, "@@:@?");
    AMAdd([NSSet class], @selector(enumerateObjectsUsingBlock:), (IMP)AM_setEnumerateObjects, "v@:@?");
    AMAdd([NSURL class], @selector(lastPathComponent), (IMP)AM_urlLastPathComponent, "@@:");
    AMAdd([NSURL class], @selector(pathExtension), (IMP)AM_urlPathExtension, "@@:");
    AMAdd([NSFileManager class], @selector(removeItemAtURL:error:), (IMP)AM_removeItemAtURL, "c@:@^@");
    AMAdd([NSFileManager class], @selector(moveItemAtURL:toURL:error:), (IMP)AM_moveItemAtURL, "c@:@@^@");
    AMAdd([NSFileManager class], @selector(copyItemAtURL:toURL:error:), (IMP)AM_copyItemAtURL, "c@:@@^@");
}

#pragma mark - UIColor / UIImage / UIScreen / UIDevice

static BOOL AM_getRGBA(UIColor *self, SEL _cmd, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    CGColorRef c = self.CGColor;
    size_t n = CGColorGetNumberOfComponents(c);
    const CGFloat *v = CGColorGetComponents(c);
    if (n == 2) { if (r) *r = v[0]; if (g) *g = v[0]; if (b) *b = v[0]; if (a) *a = v[1]; return YES; }
    if (n == 4) { if (r) *r = v[0]; if (g) *g = v[1]; if (b) *b = v[2]; if (a) *a = v[3]; return YES; }
    return NO;
}
static BOOL AM_getWhite(UIColor *self, SEL _cmd, CGFloat *w, CGFloat *a) {
    CGFloat r, g, b, al;
    if (!AM_getRGBA(self, _cmd, &r, &g, &b, &al)) return NO;
    if (w) *w = (r + g + b) / 3;
    if (a) *a = al;
    return YES;
}

static UIImage *AM_imageWithRenderingMode(UIImage *self, SEL _cmd, NSInteger mode) {
    if (mode == 2 /* AlwaysTemplate */) objc_setAssociatedObject(self, &kTemplateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return self;
}
static NSInteger AM_renderingMode(UIImage *self, SEL _cmd) {
    return objc_getAssociatedObject(self, &kTemplateKey) ? 2 : 0;
}
static CGFloat AM_one(id self, SEL _cmd) { return 1; }
static NSInteger AM_zero(id self, SEL _cmd) { return 0; }
static id AM_nil(id self, SEL _cmd) { return nil; }
static BOOL AM_no(id self, SEL _cmd) { return NO; }
static void AM_noop1(id self, SEL _cmd, id a) {}
static void AM_noopInt(id self, SEL _cmd, NSInteger a) {}
static void AM_noop2(id self, SEL _cmd, id a, id b) {}
static void AM_noopObjInt(id self, SEL _cmd, id a, NSInteger b) {}
static void AM_noopBool(id self, SEL _cmd, BOOL a) {}
static void AM_noopInsets(id self, SEL _cmd, UIEdgeInsets e) {}
static NSArray *AM_emptyArray(id self, SEL _cmd) { return [NSArray array]; }

static BOOL AMIsTemplate(UIImage *image) {
    return image && objc_getAssociatedObject(image, &kTemplateKey) != nil;
}

static void InstallImageAndColor(void) {
    AMAdd([UIColor class], @selector(getRed:green:blue:alpha:), (IMP)AM_getRGBA, "c@:^f^f^f^f");
    AMAdd([UIColor class], @selector(getWhite:alpha:), (IMP)AM_getWhite, "c@:^f^f");
    AMAdd([UIImage class], @selector(imageWithRenderingMode:), (IMP)AM_imageWithRenderingMode, "@@:i");
    AMAdd([UIImage class], @selector(renderingMode), (IMP)AM_renderingMode, "i@:");
    AMAdd([UIImage class], @selector(scale), (IMP)AM_one, "f@:");
    AMAdd([UIScreen class], @selector(scale), (IMP)AM_one, "f@:");
    AMAdd([UIDevice class], @selector(userInterfaceIdiom), (IMP)AM_zero, "i@:");
}

#pragma mark - Tint (below iOS 7)

static UIColor *AM_tintColor(UIView *self, SEL _cmd) {
    for (UIView *v = self; v; v = v.superview) {
        UIColor *c = objc_getAssociatedObject(v, &kTintKey);
        if (c) return c;
    }
    return gDefaultTint;
}

static UIColor *AMEffectiveTint(UIView *view) {
    return ((UIColor *(*)(id, SEL))objc_msgSend)(view, @selector(tintColor)) ?: gDefaultTint;
}

static UIImage *AMTintedCached(UIImage *image, UIColor *color) {
    if (!AMIsTemplate(image) || !color) return image;
    static AMCache *cache;
    if (!cache) { cache = [AMCache new]; cache.countLimit = 300; }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    AM_getRGBA(color, NULL, &r, &g, &b, &a);
    NSString *key = [NSString stringWithFormat:@"%p-%.3f-%.3f-%.3f-%.3f", (__bridge void *)image, r, g, b, a];
    UIImage *out = [cache objectForKey:key];
    if (!out) {
        out = AMTintedImage(image, color);
        if (out) [cache setObject:out forKey:key];
    }
    return out;
}

static void AM_viewSetTintColor(UIView *self, SEL _cmd, UIColor *color) {
    objc_setAssociatedObject(self, &kTintKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([self isKindOfClass:[UIWindow class]]) gDefaultTint = color;
}

// UIImageView: keep the untinted image and show a recoloured copy.
static IMP gImageViewSetImage;
static void AM_imageViewApplyTint(UIImageView *self) {
    UIImage *original = objc_getAssociatedObject(self, &kOriginalImageKey);
    if (!original) return;
    ((void (*)(id, SEL, UIImage *))gImageViewSetImage)(self, @selector(setImage:), AMTintedCached(original, AMEffectiveTint(self)));
}
static void AM_imageViewSetImage(UIImageView *self, SEL _cmd, UIImage *image) {
    if (AMIsTemplate(image)) {
        objc_setAssociatedObject(self, &kOriginalImageKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        AM_imageViewApplyTint(self);
    } else {
        objc_setAssociatedObject(self, &kOriginalImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ((void (*)(id, SEL, UIImage *))gImageViewSetImage)(self, _cmd, image);
    }
}
static void AM_imageViewSetTintColor(UIImageView *self, SEL _cmd, UIColor *color) {
    AM_viewSetTintColor(self, _cmd, color);
    AM_imageViewApplyTint(self);
}
static UIImage *AM_imageViewImage(UIImageView *self, SEL _cmd);
static IMP gImageViewImage;
static UIImage *AM_imageViewImage(UIImageView *self, SEL _cmd) {
    // Callers compare against the image they set, so hand back the original glyph.
    UIImage *original = objc_getAssociatedObject(self, &kOriginalImageKey);
    return original ?: ((UIImage *(*)(id, SEL))gImageViewImage)(self, _cmd);
}

// UIButton: same idea per control state; system-type buttons get tint-coloured titles.
static IMP gButtonSetImage, gButtonSetTitleColor, gButtonWithType;
static const UIControlState kStates[] = {UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled};

static NSMutableDictionary *AMButtonImages(UIButton *b) {
    NSMutableDictionary *d = objc_getAssociatedObject(b, &kButtonImagesKey);
    if (!d) { d = [NSMutableDictionary dictionary]; objc_setAssociatedObject(b, &kButtonImagesKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return d;
}
static void AM_buttonApplyTint(UIButton *self) {
    UIColor *tint = AMEffectiveTint(self);
    NSDictionary *images = objc_getAssociatedObject(self, &kButtonImagesKey);
    for (NSNumber *state in images) {
        ((void (*)(id, SEL, UIImage *, UIControlState))gButtonSetImage)(self, @selector(setImage:forState:),
            AMTintedCached([images objectForKey:state], tint), (UIControlState)[state unsignedIntegerValue]);
    }
    if (objc_getAssociatedObject(self, &kSystemButtonKey) && !objc_getAssociatedObject(self, &kTitleColorSetKey) && tint) {
        ((void (*)(id, SEL, UIColor *, UIControlState))gButtonSetTitleColor)(self, @selector(setTitleColor:forState:), tint, UIControlStateNormal);
        ((void (*)(id, SEL, UIColor *, UIControlState))gButtonSetTitleColor)(self, @selector(setTitleColor:forState:),
            [tint colorWithAlphaComponent:0.3], UIControlStateHighlighted);
    }
}
static void AM_buttonSetImage(UIButton *self, SEL _cmd, UIImage *image, UIControlState state) {
    if (AMIsTemplate(image)) {
        [AMButtonImages(self) setObject:image forKey:[NSNumber numberWithUnsignedInteger:state]];
        ((void (*)(id, SEL, UIImage *, UIControlState))gButtonSetImage)(self, _cmd, AMTintedCached(image, AMEffectiveTint(self)), state);
    } else {
        [AMButtonImages(self) removeObjectForKey:[NSNumber numberWithUnsignedInteger:state]];
        ((void (*)(id, SEL, UIImage *, UIControlState))gButtonSetImage)(self, _cmd, image, state);
    }
}
static void AM_buttonSetTitleColor(UIButton *self, SEL _cmd, UIColor *color, UIControlState state) {
    objc_setAssociatedObject(self, &kTitleColorSetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, UIColor *, UIControlState))gButtonSetTitleColor)(self, _cmd, color, state);
}
static void AM_buttonSetTintColor(UIButton *self, SEL _cmd, UIColor *color) {
    AM_viewSetTintColor(self, _cmd, color);
    AM_buttonApplyTint(self);
}
static id AM_buttonWithType(Class self, SEL _cmd, UIButtonType type) {
    BOOL system = type == 1; // UIButtonTypeSystem (iOS 7) == UIButtonTypeRoundedRect before
    UIButton *b = ((id (*)(id, SEL, UIButtonType))gButtonWithType)(self, _cmd, system ? UIButtonTypeCustom : type);
    if (system) {
        objc_setAssociatedObject(b, &kSystemButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.showsTouchWhenHighlighted = NO;
        AM_buttonApplyTint(b);
    }
    return b;
}

static void InstallTint(void) {
    AMAdd([UIView class], @selector(tintColor), (IMP)AM_tintColor, "@@:");
    AMAdd([UIView class], @selector(setTintColor:), (IMP)AM_viewSetTintColor, "v@:@");
    if (!gPre7) return;
    gImageViewSetImage = AMSwizzle([UIImageView class], @selector(setImage:), (IMP)AM_imageViewSetImage, "v@:@");
    gImageViewImage = AMSwizzle([UIImageView class], @selector(image), (IMP)AM_imageViewImage, "@@:");
    AMSwizzle([UIImageView class], @selector(setTintColor:), (IMP)AM_imageViewSetTintColor, "v@:@");
    AMSwizzle([UIImageView class], @selector(tintColor), (IMP)AM_tintColor, "@@:");
    gButtonSetImage = AMSwizzle([UIButton class], @selector(setImage:forState:), (IMP)AM_buttonSetImage, "v@:@I");
    gButtonSetTitleColor = AMSwizzle([UIButton class], @selector(setTitleColor:forState:), (IMP)AM_buttonSetTitleColor, "v@:@I");
    AMSwizzle([UIButton class], @selector(setTintColor:), (IMP)AM_buttonSetTintColor, "v@:@");
    AMSwizzle([UIButton class], @selector(tintColor), (IMP)AM_tintColor, "@@:");
    Class meta = object_getClass([UIButton class]);
    Method m = class_getInstanceMethod(meta, @selector(buttonWithType:));
    gButtonWithType = method_getImplementation(m);
    method_setImplementation(m, (IMP)AM_buttonWithType);
}

#pragma mark - UIView animations (iOS 4 blocks API on the iOS 2 begin/commit API)

@interface AMAnimationDelegate : NSObject
@property (nonatomic, copy) void (^completion)(BOOL);
@property (nonatomic, strong) AMAnimationDelegate *keepAlive;
@end
@implementation AMAnimationDelegate
- (void)animationDidStop:(NSString *)animationID finished:(NSNumber *)finished context:(void *)context {
    void (^c)(BOOL) = self.completion;
    self.completion = nil;
    self.keepAlive = nil;
    if (c) c(finished ? finished.boolValue : YES);
}
@end

static void AMAnimate(NSTimeInterval duration, NSTimeInterval delay, NSUInteger options,
                      void (^animations)(void), void (^completion)(BOOL)) {
    if (!animations) { if (completion) completion(YES); return; }
    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:duration];
    if (delay > 0) [UIView setAnimationDelay:delay];
    [UIView setAnimationCurve:(UIViewAnimationCurve)((options >> 16) & 3)];
    if (options & UIViewAnimationOptionBeginFromCurrentState) [UIView setAnimationBeginsFromCurrentState:YES];
    if (options & UIViewAnimationOptionRepeat) [UIView setAnimationRepeatCount:1e9f];
    if (options & UIViewAnimationOptionAutoreverse) [UIView setAnimationRepeatAutoreverses:YES];
    if (completion) {
        AMAnimationDelegate *d = [AMAnimationDelegate new];
        d.completion = completion;
        d.keepAlive = d;
        [UIView setAnimationDelegate:d];
        [UIView setAnimationDidStopSelector:@selector(animationDidStop:finished:context:)];
    }
    animations();
    [UIView commitAnimations];
}

static void AM_animate1(id self, SEL _cmd, NSTimeInterval d, void (^a)(void)) { AMAnimate(d, 0, 0, a, nil); }
static void AM_animate2(id self, SEL _cmd, NSTimeInterval d, void (^a)(void), void (^c)(BOOL)) { AMAnimate(d, 0, 0, a, c); }
static void AM_animate3(id self, SEL _cmd, NSTimeInterval d, NSTimeInterval delay, NSUInteger o, void (^a)(void), void (^c)(BOOL)) {
    AMAnimate(d, delay, o, a, c);
}
static void AM_animateSpring(id self, SEL _cmd, NSTimeInterval d, NSTimeInterval delay, CGFloat damping, CGFloat velocity,
                             NSUInteger o, void (^a)(void), void (^c)(BOOL)) {
    AMAnimate(d, delay, o, a, c);
}
static void AM_performWithoutAnimation(id self, SEL _cmd, void (^a)(void)) {
    BOOL can = [UIView respondsToSelector:@selector(setAnimationsEnabled:)];
    BOOL was = can ? [UIView areAnimationsEnabled] : YES;
    if (can) [UIView setAnimationsEnabled:NO];
    if (a) a();
    if (can) [UIView setAnimationsEnabled:was];
}
static void AM_transitionWithView(id self, SEL _cmd, UIView *view, NSTimeInterval d, NSUInteger o, void (^a)(void), void (^c)(BOOL)) {
    AMAnimate(d, 0, o, a, c);
}

static void AM_addGestureRecognizer(UIView *self, SEL _cmd, id g) {}

static void InstallAnimations(void) {
    AMAddClassMethod([UIView class], @selector(animateWithDuration:animations:), (IMP)AM_animate1, "v@:d@?");
    AMAddClassMethod([UIView class], @selector(animateWithDuration:animations:completion:), (IMP)AM_animate2, "v@:d@?@?");
    AMAddClassMethod([UIView class], @selector(animateWithDuration:delay:options:animations:completion:), (IMP)AM_animate3, "v@:ddI@?@?");
    AMAddClassMethod([UIView class], @selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:),
                     (IMP)AM_animateSpring, "v@:ddffI@?@?");
    AMAddClassMethod([UIView class], @selector(performWithoutAnimation:), (IMP)AM_performWithoutAnimation, "v@:@?");
    AMAddClassMethod([UIView class], @selector(transitionWithView:duration:options:animations:completion:), (IMP)AM_transitionWithView, "v@:@dI@?@?");
    // Gesture recognizers (3.2): accept and ignore. AMAddTap covers taps.
    AMAdd([UIView class], @selector(addGestureRecognizer:), (IMP)AM_addGestureRecognizer, "v@:@");
    AMAdd([UIView class], @selector(removeGestureRecognizer:), (IMP)AM_addGestureRecognizer, "v@:@");
    AMAdd([UIView class], @selector(gestureRecognizers), (IMP)AM_emptyArray, "@@:");
}

#pragma mark - View controllers

static void AMAfterDelay(NSTimeInterval s, void (^block)(void)) {
    if (!block) return;
    AMDispatchAfter(AMDispatchTime(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), AMDispatchMainQueue(), block);
}

static void AM_present(UIViewController *self, SEL _cmd, UIViewController *vc, BOOL animated, void (^completion)(void)) {
    [self presentModalViewController:vc animated:animated];
    AMAfterDelay(animated ? 0.45 : 0, completion);
}
static void AM_dismiss(UIViewController *self, SEL _cmd, BOOL animated, void (^completion)(void)) {
    [self dismissModalViewControllerAnimated:animated];
    AMAfterDelay(animated ? 0.45 : 0, completion);
}
static UIViewController *AM_presented(UIViewController *self, SEL _cmd) { return self.modalViewController; }
static UIViewController *AM_presenting(UIViewController *self, SEL _cmd) {
    UIViewController *p = self.parentViewController;
    return p.modalViewController == self || p.modalViewController == self.navigationController ? p : nil;
}
static BOOL AM_isViewLoaded(UIViewController *self, SEL _cmd) {
    Ivar iv = class_getInstanceVariable([UIViewController class], "_view");
    return iv ? object_getIvar(self, iv) != nil : YES;
}

@interface AMZeroGuide : NSObject
@property (nonatomic, readonly) CGFloat length;
@end
@implementation AMZeroGuide
- (CGFloat)length { return 0; }
@end
static id AM_zeroGuide(id self, SEL _cmd) {
    static AMZeroGuide *g;
    if (!g) g = [AMZeroGuide new];
    return g;
}

// UIWindow.rootViewController (4.0): add the view by hand.
static UIViewController *AM_rootVC(UIWindow *self, SEL _cmd) { return objc_getAssociatedObject(self, &kRootVCKey); }
static void AM_setRootVC(UIWindow *self, SEL _cmd, UIViewController *vc) {
    UIViewController *old = objc_getAssociatedObject(self, &kRootVCKey);
    if (old == vc) return;
    [old.view removeFromSuperview];
    objc_setAssociatedObject(self, &kRootVCKey, vc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!vc) return;
    vc.view.frame = [UIScreen mainScreen].applicationFrame;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc viewWillAppear:NO];
    [self addSubview:vc.view];
    [vc viewDidAppear:NO];
}

// UINavigationItem.rightBarButtonItems (5.0): several items in a toolbar used as a custom view.
static NSArray *AM_rightItems(UINavigationItem *self, SEL _cmd) {
    NSArray *items = objc_getAssociatedObject(self, &kRightItemsKey);
    if (items) return items;
    return self.rightBarButtonItem ? [NSArray arrayWithObject:self.rightBarButtonItem] : nil;
}
static void AM_setRightItems(UINavigationItem *self, SEL _cmd, NSArray *items) {
    objc_setAssociatedObject(self, &kRightItemsKey, items, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (items.count <= 1) { self.rightBarButtonItem = items.lastObject; return; }
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 44 * items.count + 12, 44)];
    bar.barStyle = UIBarStyleBlackTranslucent;
    bar.backgroundColor = [UIColor clearColor];
    bar.opaque = NO;
    NSMutableArray *all = [NSMutableArray array];
    // UINavigationBar lays items out right to left; a toolbar goes left to right.
    for (id item in [items reverseObjectEnumerator]) [all addObject:item];
    bar.items = all;
    self.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:bar];
}
static void AM_setRightItemsAnimated(UINavigationItem *self, SEL _cmd, NSArray *items, BOOL animated) {
    AM_setRightItems(self, _cmd, items);
}

static void InstallViewControllers(void) {
    Class vc = [UIViewController class];
    AMAdd(vc, @selector(presentViewController:animated:completion:), (IMP)AM_present, "v@:@c@?");
    AMAdd(vc, @selector(dismissViewControllerAnimated:completion:), (IMP)AM_dismiss, "v@:c@?");
    AMAdd(vc, @selector(presentedViewController), (IMP)AM_presented, "@@:");
    AMAdd(vc, @selector(presentingViewController), (IMP)AM_presenting, "@@:");
    AMAdd(vc, @selector(isBeingDismissed), (IMP)AM_no, "c@:");
    AMAdd(vc, @selector(isBeingPresented), (IMP)AM_no, "c@:");
    AMAdd(vc, @selector(isViewLoaded), (IMP)AM_isViewLoaded, "c@:");
    AMAdd(vc, @selector(addChildViewController:), (IMP)AM_noop1, "v@:@");
    AMAdd(vc, @selector(removeFromParentViewController), (IMP)AM_nil, "v@:");
    AMAdd(vc, @selector(willMoveToParentViewController:), (IMP)AM_noop1, "v@:@");
    AMAdd(vc, @selector(didMoveToParentViewController:), (IMP)AM_noop1, "v@:@");
    AMAdd(vc, @selector(childViewControllers), (IMP)AM_emptyArray, "@@:");
    AMAdd(vc, @selector(setModalPresentationStyle:), (IMP)AM_noopInt, "v@:i");
    AMAdd(vc, @selector(modalPresentationStyle), (IMP)AM_zero, "i@:");
    AMAdd(vc, @selector(setModalTransitionStyle:), (IMP)AM_noopInt, "v@:i");
    AMAdd(vc, @selector(setAutomaticallyAdjustsScrollViewInsets:), (IMP)AM_noopBool, "v@:c");
    AMAdd(vc, @selector(setExtendedLayoutIncludesOpaqueBars:), (IMP)AM_noopBool, "v@:c");
    AMAdd(vc, @selector(setEdgesForExtendedLayout:), (IMP)AM_noopInt, "v@:I");
    AMAdd(vc, @selector(topLayoutGuide), (IMP)AM_zeroGuide, "@@:");
    AMAdd(vc, @selector(bottomLayoutGuide), (IMP)AM_zeroGuide, "@@:");
    AMAdd(vc, @selector(setNeedsStatusBarAppearanceUpdate), (IMP)AM_nil, "v@:");
    AMAdd(vc, @selector(setModalPresentationCapturesStatusBarAppearance:), (IMP)AM_noopBool, "v@:c");
    AMAdd([UIWindow class], @selector(rootViewController), (IMP)AM_rootVC, "@@:");
    AMAdd([UIWindow class], @selector(setRootViewController:), (IMP)AM_setRootVC, "v@:@");
    AMAdd([UINavigationItem class], @selector(rightBarButtonItems), (IMP)AM_rightItems, "@@:");
    AMAdd([UINavigationItem class], @selector(setRightBarButtonItems:), (IMP)AM_setRightItems, "v@:@");
    AMAdd([UINavigationItem class], @selector(setRightBarButtonItems:animated:), (IMP)AM_setRightItemsAnimated, "v@:@c");
}

#pragma mark - Bars and controls

static void AM_setBarTintToTint(UIView *self, SEL _cmd, UIColor *color) {
    if ([self respondsToSelector:@selector(setTintColor:)]) [(id)self setTintColor:color];
}
static id AM_tabBar(UITabBarController *self, SEL _cmd) {
    Ivar iv = class_getInstanceVariable([UITabBarController class], "_tabBar");
    return iv ? object_getIvar(self, iv) : nil;
}
static void AM_showsCancelAnimated(UISearchBar *self, SEL _cmd, BOOL show, BOOL animated) { self.showsCancelButton = show; }
static id AM_buttonTitleLabel(UIButton *self, SEL _cmd) {
    Ivar iv = class_getInstanceVariable([UIButton class], "_titleView");
    id label = iv ? object_getIvar(self, iv) : nil;
    if ([label isKindOfClass:[UILabel class]]) return label;
    UILabel *dummy = objc_getAssociatedObject(self, &kDummyTitleKey);
    if (!dummy) { dummy = [UILabel new]; objc_setAssociatedObject(self, &kDummyTitleKey, dummy, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return dummy;
}
static void AM_labelSetAttributedText(UILabel *self, SEL _cmd, id attributed) {
    self.text = [attributed respondsToSelector:@selector(string)] ? [attributed string] : nil;
}
static void AM_fieldSetAttributedPlaceholder(UITextField *self, SEL _cmd, id attributed) {
    self.placeholder = [attributed respondsToSelector:@selector(string)] ? [attributed string] : nil;
}
static void AM_reloadData2(UITableView *self, SEL _cmd, id a, NSInteger animation) { [self reloadData]; }
static void AM_setBackgroundView(UITableView *self, SEL _cmd, UIView *v) {
    objc_setAssociatedObject(self, &kBackgroundViewKey, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static UIView *AM_backgroundView(UITableView *self, SEL _cmd) { return objc_getAssociatedObject(self, &kBackgroundViewKey); }

static void InstallBars(void) {
    Class bars[] = {[UINavigationBar class], [UIToolbar class], [UITabBar class], [UISearchBar class]};
    for (int i = 0; i < 4; i++) {
        AMAdd(bars[i], @selector(setBarTintColor:), (IMP)AM_setBarTintToTint, "v@:@");
        AMAdd(bars[i], @selector(barTintColor), (IMP)AM_nil, "@@:");
        AMAdd(bars[i], @selector(setTranslucent:), (IMP)AM_noopBool, "v@:c");
        AMAdd(bars[i], @selector(setShadowImage:), (IMP)AM_noop1, "v@:@");
        AMAdd(bars[i], @selector(setBackgroundImage:), (IMP)AM_noop1, "v@:@");
        AMAdd(bars[i], @selector(setBarStyle:), (IMP)AM_noopInt, "v@:i");
    }
    AMAdd([UINavigationBar class], @selector(setTitleTextAttributes:), (IMP)AM_noop1, "v@:@");
    AMAdd([UINavigationBar class], @selector(setBackgroundImage:forBarMetrics:), (IMP)AM_noopObjInt, "v@:@i");
    AMAdd([UITabBar class], @selector(setSelectedImageTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UITabBar class], @selector(setUnselectedItemTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UITabBarController class], @selector(tabBar), (IMP)AM_tabBar, "@@:");
    AMAdd([UISearchBar class], @selector(setSearchBarStyle:), (IMP)AM_noopInt, "v@:i");
    AMAdd([UISearchBar class], @selector(setScopeBarButtonTitleTextAttributes:forState:), (IMP)AM_noopObjInt, "v@:@I");
    AMAdd([UISearchBar class], @selector(setShowsScopeBar:), (IMP)AM_noopBool, "v@:c");
    AMAdd([UISearchBar class], @selector(showsScopeBar), (IMP)AM_no, "c@:");
    AMAdd([UISearchBar class], @selector(setScopeButtonTitles:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISearchBar class], @selector(setSelectedScopeButtonIndex:), (IMP)AM_noopInt, "v@:i");
    AMAdd([UISearchBar class], @selector(selectedScopeButtonIndex), (IMP)AM_zero, "i@:");
    AMAdd([UISearchBar class], @selector(setShowsCancelButton:animated:), (IMP)AM_showsCancelAnimated, "v@:cc");
    AMAdd([UISegmentedControl class], @selector(setTitleTextAttributes:forState:), (IMP)AM_noopObjInt, "v@:@I");
    AMAdd([UIBarButtonItem class], @selector(setTitleTextAttributes:forState:), (IMP)AM_noopObjInt, "v@:@I");
    AMAdd([UIBarButtonItem class], @selector(setTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISwitch class], @selector(setOnTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISwitch class], @selector(setThumbTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISlider class], @selector(setMinimumTrackTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISlider class], @selector(setMaximumTrackTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UISlider class], @selector(setThumbTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UIProgressView class], @selector(setProgressTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UIProgressView class], @selector(setTrackTintColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UIActivityIndicatorView class], @selector(setColor:), (IMP)AM_noop1, "v@:@");
    AMAdd([UIButton class], @selector(titleLabel), (IMP)AM_buttonTitleLabel, "@@:");
    AMAdd([UILabel class], @selector(setAttributedText:), (IMP)AM_labelSetAttributedText, "v@:@");
    AMAdd([UITextField class], @selector(setAttributedPlaceholder:), (IMP)AM_fieldSetAttributedPlaceholder, "v@:@");
    AMAdd([UITextView class], @selector(setTextContainerInset:), (IMP)AM_noopInsets, "v@:{UIEdgeInsets=ffff}");
    AMAdd([UITableView class], @selector(reloadSections:withRowAnimation:), (IMP)AM_reloadData2, "v@:@i");
    AMAdd([UITableView class], @selector(reloadRowsAtIndexPaths:withRowAnimation:), (IMP)AM_reloadData2, "v@:@i");
    AMAdd([UITableView class], @selector(setBackgroundView:), (IMP)AM_setBackgroundView, "v@:@");
    AMAdd([UITableView class], @selector(backgroundView), (IMP)AM_backgroundView, "@@:");
    AMAdd([UITableView class], @selector(setSeparatorInset:), (IMP)AM_noopInsets, "v@:{UIEdgeInsets=ffff}");
    AMAdd([UITableView class], @selector(setCellLayoutMarginsFollowReadableWidth:), (IMP)AM_noopBool, "v@:c");
    AMAdd([UITableViewCell class], @selector(setSeparatorInset:), (IMP)AM_noopInsets, "v@:{UIEdgeInsets=ffff}");
    AMAdd([UIScrollView class], @selector(setKeyboardDismissMode:), (IMP)AM_noopInt, "v@:i");
}

#pragma mark - NSString drawing (iOS 7 attribute API on the iOS 2 font API)

@interface NSString (AMLegacyDrawing)
- (CGSize)sizeWithFont:(UIFont *)font;
- (CGSize)sizeWithFont:(UIFont *)font constrainedToSize:(CGSize)size lineBreakMode:(NSLineBreakMode)mode;
- (CGSize)drawInRect:(CGRect)rect withFont:(UIFont *)font lineBreakMode:(NSLineBreakMode)mode alignment:(NSTextAlignment)alignment;
@end

static UIFont *AMFontFrom(NSDictionary *attrs) {
    UIFont *f = [attrs objectForKey:@"NSFont"];
    return [f isKindOfClass:[UIFont class]] ? f : [UIFont systemFontOfSize:12];
}
static CGSize AM_sizeWithAttributes(NSString *self, SEL _cmd, NSDictionary *attrs) {
    return [self sizeWithFont:AMFontFrom(attrs)];
}
static CGRect AM_boundingRect(NSString *self, SEL _cmd, CGSize size, NSUInteger options, NSDictionary *attrs, id context) {
    CGSize s = [self sizeWithFont:AMFontFrom(attrs) constrainedToSize:size lineBreakMode:NSLineBreakByWordWrapping];
    return CGRectMake(0, 0, s.width, s.height);
}
static void AM_drawInRectWithAttributes(NSString *self, SEL _cmd, CGRect rect, NSDictionary *attrs) {
    UIColor *color = [attrs objectForKey:@"NSColor"];
    if ([color isKindOfClass:[UIColor class]]) [color set];
    [self drawInRect:rect withFont:AMFontFrom(attrs) lineBreakMode:NSLineBreakByTruncatingTail alignment:NSTextAlignmentLeft];
}

static void InstallStrings(void) {
    AMAdd([NSString class], @selector(sizeWithAttributes:), (IMP)AM_sizeWithAttributes, "{CGSize=ff}@:@");
    AMAdd([NSString class], @selector(boundingRectWithSize:options:attributes:context:), (IMP)AM_boundingRect,
          "{CGRect={CGPoint=ff}{CGSize=ff}}@:{CGSize=ff}I@@");
    AMAdd([NSString class], @selector(drawInRect:withAttributes:), (IMP)AM_drawInRectWithAttributes, "v@:{CGRect={CGPoint=ff}{CGSize=ff}}@");
}

#pragma mark - UIFont

static UIFont *AM_systemFontWeight(id self, SEL _cmd, CGFloat size, CGFloat weight) {
    return weight >= 0.3 ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
}

#pragma mark - UITableViewCell styles (iPhone OS 2.x)

@interface UITableViewCell (AMLegacyInit)
- (id)initWithFrame:(CGRect)frame reuseIdentifier:(NSString *)reuseIdentifier;
@end

static IMP gCellLayoutSubviews;

static id AM_cellInitWithStyle(UITableViewCell *self, SEL _cmd, NSInteger style, NSString *reuse) {
    self = [self initWithFrame:CGRectMake(0, 0, 320, 44) reuseIdentifier:reuse];
    if (self) objc_setAssociatedObject(self, &kCellStyleKey, [NSNumber numberWithInteger:style], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return self;
}

static UILabel *AMCellLabel(UITableViewCell *cell, const void *key, BOOL detail) {
    UILabel *l = objc_getAssociatedObject(cell, key);
    if (!l) {
        l = [[UILabel alloc] initWithFrame:CGRectZero];
        l.backgroundColor = [UIColor clearColor];
        l.font = detail ? [UIFont systemFontOfSize:14] : [UIFont boldSystemFontOfSize:17];
        l.textColor = detail ? [UIColor grayColor] : [UIColor blackColor];
        l.highlightedTextColor = [UIColor whiteColor];
        [cell.contentView addSubview:l];
        objc_setAssociatedObject(cell, key, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return l;
}
static UILabel *AM_cellTextLabel(UITableViewCell *self, SEL _cmd) { return AMCellLabel(self, &kCellTextKey, NO); }
static UILabel *AM_cellDetailTextLabel(UITableViewCell *self, SEL _cmd) {
    NSInteger style = [objc_getAssociatedObject(self, &kCellStyleKey) integerValue];
    return style == 0 ? nil : AMCellLabel(self, &kCellDetailKey, YES);
}
static UIImageView *AM_cellImageView(UITableViewCell *self, SEL _cmd) {
    UIImageView *v = objc_getAssociatedObject(self, &kCellImageKey);
    if (!v) {
        v = [[UIImageView alloc] initWithFrame:CGRectZero];
        v.contentMode = UIViewContentModeCenter;
        [self.contentView addSubview:v];
        objc_setAssociatedObject(self, &kCellImageKey, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return v;
}
static void AM_cellLayoutSubviews(UITableViewCell *self, SEL _cmd) {
    ((void (*)(id, SEL))gCellLayoutSubviews)(self, _cmd);
    UILabel *text = objc_getAssociatedObject(self, &kCellTextKey);
    UILabel *detail = objc_getAssociatedObject(self, &kCellDetailKey);
    UIImageView *image = objc_getAssociatedObject(self, &kCellImageKey);
    if (!text && !detail && !image) return;
    CGRect b = self.contentView.bounds;
    CGFloat x = 10;
    if (image.image) {
        CGSize s = image.image.size;
        image.frame = CGRectMake(x, floor((b.size.height - s.height) / 2), s.width, s.height);
        x += s.width + 10;
    }
    CGFloat w = MAX(0, b.size.width - x - 10);
    NSInteger style = [objc_getAssociatedObject(self, &kCellStyleKey) integerValue];
    BOOL hasDetail = detail.text.length > 0;
    if (style == 3 && hasDetail) { // subtitle
        text.frame = CGRectMake(x, floor(b.size.height / 2) - 21, w, 22);
        detail.frame = CGRectMake(x, floor(b.size.height / 2) + 1, w, 18);
        detail.textAlignment = NSTextAlignmentLeft;
    } else if ((style == 1 || style == 2) && hasDetail) { // value1 / value2
        CGFloat dw = MIN(w * 0.5f, [detail.text sizeWithFont:detail.font].width);
        detail.frame = CGRectMake(x + w - dw, 0, dw, b.size.height);
        detail.textAlignment = NSTextAlignmentRight;
        text.frame = CGRectMake(x, 0, w - dw - 6, b.size.height);
    } else {
        text.frame = CGRectMake(x, 0, w, b.size.height);
        detail.frame = CGRectZero;
    }
}

static void InstallCells(void) {
    if (!gPre3) return;
    AMAdd([UITableViewCell class], @selector(initWithStyle:reuseIdentifier:), (IMP)AM_cellInitWithStyle, "@@:i@");
    AMAdd([UITableViewCell class], @selector(textLabel), (IMP)AM_cellTextLabel, "@@:");
    AMAdd([UITableViewCell class], @selector(detailTextLabel), (IMP)AM_cellDetailTextLabel, "@@:");
    AMAdd([UITableViewCell class], @selector(imageView), (IMP)AM_cellImageView, "@@:");
    gCellLayoutSubviews = AMSwizzle([UITableViewCell class], @selector(layoutSubviews), (IMP)AM_cellLayoutSubviews, "v@:");
}

#pragma mark - Entry point

@interface AMPolyfill : NSObject
@end

@implementation AMPolyfill

+ (void)load {
    @autoreleasepool {
        gPre7 = ![UIView instancesRespondToSelector:@selector(tintColor)];
        gPre3 = ![UITableViewCell instancesRespondToSelector:@selector(textLabel)];
        InstallFoundation();
        InstallImageAndColor();
        InstallTint();
        InstallAnimations();
        InstallViewControllers();
        InstallBars();
        InstallStrings();
        InstallCells();
        AMAddClassMethod([UIFont class], @selector(systemFontOfSize:weight:), (IMP)AM_systemFontWeight, "@@:ff");
    }
}

@end
