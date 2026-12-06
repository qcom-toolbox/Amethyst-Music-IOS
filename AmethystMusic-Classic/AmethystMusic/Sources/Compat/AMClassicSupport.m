// GCD wrappers, AMCache, AMAddTap, AMTintedImage and small helpers declared in AMClassic.h.
#import "AMClassic.h"
#include <dlfcn.h>
#include <pthread.h>
#include <libkern/OSAtomic.h>

double AMSystemVersion(void) {
    static double v = 0;
    if (v == 0) {
        NSArray *parts = [[UIDevice currentDevice].systemVersion componentsSeparatedByString:@"."];
        double major = parts.count > 0 ? [[parts objectAtIndex:0] doubleValue] : 2;
        double minor = parts.count > 1 ? [[parts objectAtIndex:1] doubleValue] : 0;
        v = major + minor / (minor >= 10 ? 100.0 : 10.0);
    }
    return v;
}

#pragma mark - GCD

typedef void (*AMAsyncFn)(dispatch_queue_t, dispatch_block_t);
typedef void (*AMAfterFn)(dispatch_time_t, dispatch_queue_t, dispatch_block_t);
typedef dispatch_time_t (*AMTimeFn)(dispatch_time_t, int64_t);
typedef dispatch_queue_t (*AMGlobalFn)(long, unsigned long);

static AMAsyncFn gAsync;
static AMAfterFn gAfter;
static AMTimeFn gTime;
static AMGlobalFn gGlobal;
static void *gMainQueue;
static int gGCDState; // 0 unknown, 1 present, 2 absent

/// Stand-in queue handles when there is no GCD. Never dereferenced.
static char gFakeMain, gFakeGlobal;

BOOL AMHasGCD(void) {
    if (gGCDState == 0) {
        const char *force = getenv("AM_FORCE_NO_GCD");
        if (!(force && force[0] == '1')) {
            gAsync = (AMAsyncFn)dlsym(RTLD_DEFAULT, "dispatch_async");
            gAfter = (AMAfterFn)dlsym(RTLD_DEFAULT, "dispatch_after");
            gTime = (AMTimeFn)dlsym(RTLD_DEFAULT, "dispatch_time");
            gGlobal = (AMGlobalFn)dlsym(RTLD_DEFAULT, "dispatch_get_global_queue");
            gMainQueue = dlsym(RTLD_DEFAULT, "_dispatch_main_q");
        }
        gGCDState = (gAsync && gAfter && gTime && gGlobal && gMainQueue) ? 1 : 2;
    }
    return gGCDState == 1;
}

/// Runs blocks for the no-GCD path.
@interface AMBlockRunner : NSObject
@end
@implementation AMBlockRunner
+ (void)run:(dispatch_block_t)block { block(); }
+ (void)runInPool:(dispatch_block_t)block {
    @autoreleasepool { block(); }
}
+ (void)scheduleAfter:(NSArray *)args {
    // args: @[block, delay]; must run on the main thread.
    [self performSelector:@selector(run:) withObject:[args objectAtIndex:0]
               afterDelay:[[args objectAtIndex:1] doubleValue] inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
}
@end

dispatch_queue_t AMDispatchMainQueue(void) {
    return AMHasGCD() ? (dispatch_queue_t)gMainQueue : (dispatch_queue_t)(void *)&gFakeMain;
}

dispatch_queue_t AMDispatchGlobalQueue(long priority, unsigned long flags) {
    return AMHasGCD() ? gGlobal(priority, flags) : (dispatch_queue_t)(void *)&gFakeGlobal;
}

void AMDispatchAsync(dispatch_queue_t queue, dispatch_block_t block) {
    if (AMHasGCD()) { gAsync(queue, block); return; }
    dispatch_block_t copy = [block copy];
    if ((void *)queue == &gFakeMain) {
        [AMBlockRunner performSelectorOnMainThread:@selector(run:) withObject:copy waitUntilDone:NO
                                             modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
    } else {
        [NSThread detachNewThreadSelector:@selector(runInPool:) toTarget:[AMBlockRunner class] withObject:copy];
    }
}

dispatch_time_t AMDispatchTime(dispatch_time_t when, int64_t delta) {
    if (AMHasGCD()) return gTime(when, delta);
    return (dispatch_time_t)(delta < 0 ? 0 : delta); // relative nanoseconds (only DISPATCH_TIME_NOW is used)
}

void AMDispatchAfter(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block) {
    if (AMHasGCD()) { gAfter(when, queue, block); return; }
    dispatch_block_t copy = [block copy];
    NSArray *args = [NSArray arrayWithObjects:copy, [NSNumber numberWithDouble:(double)when / NSEC_PER_SEC], nil];
    if ((void *)queue != &gFakeMain) {
        // Background delayed work: hop to the main thread when due, then to a thread.
        dispatch_block_t hop = ^{ AMDispatchAsync(queue, copy); };
        args = [NSArray arrayWithObjects:[hop copy], [args objectAtIndex:1], nil];
    }
    if ([NSThread isMainThread]) [AMBlockRunner scheduleAfter:args];
    else [AMBlockRunner performSelectorOnMainThread:@selector(scheduleAfter:) withObject:args waitUntilDone:NO];
}

static pthread_mutex_t gOnceLock;
static pthread_once_t gOnceInit = PTHREAD_ONCE_INIT;
static void AMOnceLockInit(void) {
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&gOnceLock, &attr);
    pthread_mutexattr_destroy(&attr);
}

void AMDispatchOnce(dispatch_once_t *predicate, dispatch_block_t block) {
    if (*(volatile dispatch_once_t *)predicate == ~0l) { OSMemoryBarrier(); return; }
    pthread_once(&gOnceInit, AMOnceLockInit);
    pthread_mutex_lock(&gOnceLock);
    if (*predicate != ~0l) {
        block();
        OSMemoryBarrier();
        *(volatile dispatch_once_t *)predicate = ~0l;
    }
    pthread_mutex_unlock(&gOnceLock);
}

#pragma mark - Image context

void AMBeginImageContext(CGSize size, BOOL opaque, CGFloat scale) {
    typedef void (*Fn)(CGSize, BOOL, CGFloat);
    static Fn fn;
    static int state;
    if (!state) { fn = (Fn)dlsym(RTLD_DEFAULT, "UIGraphicsBeginImageContextWithOptions"); state = 1; }
    if (fn) fn(size, opaque, scale);
    else UIGraphicsBeginImageContext(size);
}

UIImage *AMTintedImage(UIImage *image, UIColor *color) {
    if (!image || !color) return image;
    CGSize size = image.size;
    CGFloat scale = [image respondsToSelector:@selector(scale)] ? image.scale : 1;
    AMBeginImageContext(size, NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect rect = CGRectMake(0, 0, size.width, size.height);
    // Flip, then use the glyph's alpha as a mask for the colour.
    CGContextTranslateCTM(ctx, 0, size.height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextClipToMask(ctx, rect, image.CGImage);
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    CGContextFillRect(ctx, rect);
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ?: image;
}

#pragma mark - AMCache

@implementation AMCache {
    NSMutableDictionary *_store;
    NSMutableArray *_order; // oldest first
}

- (instancetype)init {
    if ((self = [super init])) {
        _store = [NSMutableDictionary dictionary];
        _order = [NSMutableArray array];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(removeAllObjects)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (id)objectForKey:(id)key {
    @synchronized (self) { return key ? [_store objectForKey:key] : nil; }
}

- (void)setObject:(id)obj forKey:(id)key {
    if (!obj || !key) return;
    @synchronized (self) {
        if ([_store objectForKey:key]) [_order removeObject:key];
        [_store setObject:obj forKey:key];
        [_order addObject:key];
        while (_countLimit > 0 && _order.count > _countLimit) {
            [_store removeObjectForKey:[_order objectAtIndex:0]];
            [_order removeObjectAtIndex:0];
        }
    }
}

- (void)removeObjectForKey:(id)key {
    if (!key) return;
    @synchronized (self) { [_store removeObjectForKey:key]; [_order removeObject:key]; }
}

- (void)removeAllObjects {
    @synchronized (self) { [_store removeAllObjects]; [_order removeAllObjects]; }
}

@end

#pragma mark - Tap fallback

@interface AMTapButton : UIButton
@end
@implementation AMTapButton
@end

void AMAddTap(UIView *view, id target, SEL action) {
    Class tapClass = NSClassFromString(@"UITapGestureRecognizer");
    if (tapClass && [view respondsToSelector:@selector(addGestureRecognizer:)]) {
        UIGestureRecognizer *tap = [[tapClass alloc] initWithTarget:target action:action];
        [view addGestureRecognizer:tap];
        return;
    }
    view.userInteractionEnabled = YES;
    AMTapButton *b = [AMTapButton buttonWithType:UIButtonTypeCustom];
    b.frame = view.bounds;
    b.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [view insertSubview:b atIndex:0];
}
