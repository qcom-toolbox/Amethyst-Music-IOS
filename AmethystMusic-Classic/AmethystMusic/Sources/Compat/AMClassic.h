// AMClassic.h — included by AMPrefix.pch after every system header the app uses.
//
// Amethyst Music Classic targets iPhone OS 2.0 – iOS 6.1. The source is the iOS 7–14 legacy app,
// compiled with a deployment target of 2.0 so that every newer API is weak-linked, plus:
//   * macros that send GCD, associated objects and a few constants to wrappers that work everywhere;
//   * AMPolyfill.m, which adds missing methods at launch (subscripting, block-based collection
//     methods, -presentViewController:…, -tintColor, UITableViewCell styles on 2.x, …);
//   * replacements for whole classes the old systems don't have: AMJSON, AMHTTP, AMCache.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Major.minor of the running system, cached. Example: AMSystemVersion() >= 4.0.
double AMSystemVersion(void);

#pragma mark - GCD (iOS 4+): falls back to NSThread / run-loop performs below

dispatch_queue_t AMDispatchMainQueue(void);
dispatch_queue_t AMDispatchGlobalQueue(long priority, unsigned long flags);
void AMDispatchAsync(dispatch_queue_t queue, dispatch_block_t block);
void AMDispatchAfter(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block);
dispatch_time_t AMDispatchTime(dispatch_time_t when, int64_t delta);
void AMDispatchOnce(dispatch_once_t *predicate, dispatch_block_t block);
/// YES when the system has GCD.
BOOL AMHasGCD(void);

#undef dispatch_get_main_queue
#define dispatch_get_main_queue() AMDispatchMainQueue()
#define dispatch_get_global_queue AMDispatchGlobalQueue
#define dispatch_async AMDispatchAsync
#define dispatch_after AMDispatchAfter
#define dispatch_time AMDispatchTime
#undef dispatch_once
#define dispatch_once AMDispatchOnce

#pragma mark - Associated objects (iOS 3.1+)

#if AM_CLASSIC_RUNTIME
void AMSetAssociatedObject(id object, const void *key, id value, objc_AssociationPolicy policy);
id AMGetAssociatedObject(id object, const void *key);
#define objc_setAssociatedObject AMSetAssociatedObject
#define objc_getAssociatedObject AMGetAssociatedObject
#endif

#pragma mark - Constants that are weak-linked symbols on old systems
// Reading a weak symbol that the system lacks dereferences NULL, so these use their literal values.

#define NSFontAttributeName @"NSFont"
#define NSForegroundColorAttributeName @"NSColor"
#define NSKernAttributeName @"NSKern"
#define NSParagraphStyleAttributeName @"NSParagraphStyle"
#define UIFontWeightUltraLight ((CGFloat)-0.8)
#define UIFontWeightThin ((CGFloat)-0.6)
#define UIFontWeightLight ((CGFloat)-0.4)
#define UIFontWeightRegular ((CGFloat)0.0)
#define UIFontWeightMedium ((CGFloat)0.23)
#define UIFontWeightSemibold ((CGFloat)0.3)
#define UIFontWeightBold ((CGFloat)0.4)
#define UIFontWeightHeavy ((CGFloat)0.56)
#define UIFontWeightBlack ((CGFloat)0.62)

/// arc4random_uniform is iOS 4.3+.
#define arc4random_uniform(n) ((uint32_t)(arc4random() % (uint32_t)(n)))

/// UIGraphicsBeginImageContextWithOptions is iOS 4+.
void AMBeginImageContext(CGSize size, BOOL opaque, CGFloat scale);
#define UIGraphicsBeginImageContextWithOptions AMBeginImageContext

#ifdef __cplusplus
}
#endif

#pragma mark - Replacement classes

/// NSJSONSerialization (iOS 5+) when present, otherwise a small built-in parser/writer.
@interface AMJSON : NSObject
+ (nullable id)parse:(nullable NSData *)data;
+ (nullable NSData *)dataWithObject:(nonnull id)object;
@end

/// NSURLConnection with a completion block (on the main thread). Works on every version, so the
/// app no longer needs NSURLSession (iOS 7+). Cookies use the shared cookie storage.
@interface AMHTTP : NSObject
/// Trusts the certificate of this host (self-hosted servers often use self-signed ones).
@property (nonatomic, copy, nullable) NSString *trustedHost;
@property (nonatomic, copy, nullable) void (^progress)(long long received, long long expected);
/// Set to stream the body to a file instead of memory (data is nil in the completion).
@property (nonatomic, copy, nullable) NSString *destinationPath;
+ (nonnull instancetype)send:(nonnull NSURLRequest *)request trustedHost:(nullable NSString *)host
                        done:(nonnull void (^)(NSData *_Nullable data, NSHTTPURLResponse *_Nullable response, NSError *_Nullable error))done;
/// Like send:, but the caller sets destinationPath/progress before calling -start.
- (nonnull instancetype)initWithRequest:(nonnull NSURLRequest *)request
                                   done:(nonnull void (^)(NSData *_Nullable data, NSHTTPURLResponse *_Nullable response, NSError *_Nullable error))done;
- (void)start;
- (void)cancel;
@end

/// NSCache (iOS 4+) stand-in: a count-limited dictionary that empties on memory warnings.
@interface AMCache : NSObject
@property (nonatomic) NSUInteger countLimit;
- (nullable id)objectForKey:(nonnull id)key;
- (void)setObject:(nonnull id)obj forKey:(nonnull id)key;
- (void)removeObjectForKey:(nonnull id)key;
- (void)removeAllObjects;
@end

/// UITapGestureRecognizer is iOS 3.2+: below that, a clear button behind the view's subviews
/// sends the action instead.
void AMAddTap(UIView *_Nonnull view, id _Nonnull target, SEL _Nonnull action);

/// Tints a template-style glyph (used where -tintColor doesn't exist: iOS 2–6).
UIImage *_Nullable AMTintedImage(UIImage *_Nullable image, UIColor *_Nullable color);
