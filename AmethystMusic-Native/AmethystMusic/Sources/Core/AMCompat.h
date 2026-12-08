#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// YES when the running iOS is at least major.minor. Used instead of @available (Xcode 7 has none).
BOOL AMSystemAtLeast(NSInteger major, NSInteger minor);

/// Runs on the main queue (synchronously if already there).
void AMOnMain(dispatch_block_t block);

/// Loads an exported SF Symbol PNG as a template image.
UIImage *_Nullable AMIcon(NSString *name);

/// Returns `s` unless it is nil/blank, otherwise nil (Kotlin's ifBlank / Swift nonBlank).
NSString *_Nullable AMNonBlank(NSString *_Nullable s);
NSString *AMTrim(NSString *_Nullable s);

/// Fisher–Yates shuffle.
NSArray *AMShuffled(NSArray *array);
double AMRandom01(void);

/// One-button / two-button alerts that use UIAlertController on iOS 8+ and UIAlertView on iOS 7.
typedef void (^AMAlertAction)(void);
@interface AMAlertButton : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL cancel;
@property (nonatomic, copy, nullable) AMAlertAction handler;
+ (instancetype)title:(NSString *)title handler:(nullable AMAlertAction)handler;
+ (instancetype)cancel:(NSString *)title handler:(nullable AMAlertAction)handler;
+ (instancetype)destructive:(NSString *)title handler:(nullable AMAlertAction)handler;
@end

@interface AMAlert : NSObject
/// A centered alert.
+ (void)showAlertFrom:(UIViewController *)vc title:(nullable NSString *)title message:(nullable NSString *)message
              buttons:(NSArray<AMAlertButton *> *)buttons;
/// An action sheet (menus). `sourceView` anchors the popover on iPad.
+ (void)showSheetFrom:(UIViewController *)vc title:(nullable NSString *)title message:(nullable NSString *)message
              buttons:(NSArray<AMAlertButton *> *)buttons sourceView:(nullable UIView *)sourceView;
/// An alert with one text field.
+ (void)promptFrom:(UIViewController *)vc title:(nullable NSString *)title text:(nullable NSString *)text
       placeholder:(nullable NSString *)placeholder okTitle:(NSString *)ok cancelTitle:(NSString *)cancel
              done:(void (^)(NSString *text))done;
@end

/// The top-most presented view controller.
UIViewController *_Nullable AMTopViewController(void);

NS_ASSUME_NONNULL_END
