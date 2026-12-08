#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Memory + disk cached image loading (covers from the server or downloaded files).
@interface AMImageLoader : NSObject
+ (instancetype)shared;
- (nullable UIImage *)cachedImageForURL:(NSURL *)url;
- (void)loadURL:(NSURL *)url done:(void (^)(UIImage *_Nullable image))done;
- (void)clear;
@end

/// Square cover view: theme-coloured placeholder icon until the image loads.
@interface AMCoverView : UIView
@property (nonatomic, strong, readonly) UIImageView *imageView;
@property (nonatomic, copy) NSString *placeholderIcon;
@property (nonatomic, copy, nullable) NSURL *url;
@property (nonatomic, copy, nullable) void (^onImage)(UIImage *image);
- (void)applyTheme;
@end

NS_ASSUME_NONNULL_END
