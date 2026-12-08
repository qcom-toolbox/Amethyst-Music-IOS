#import <UIKit/UIKit.h>

@interface AMAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
/// Builds the window's root UI (shared by the classic and the iOS 13+ scene start-up paths).
- (void)installRootInWindow:(UIWindow *)window;
@end

/// The window-scene delegate named in Info.plist's UIApplicationSceneManifest. iOS 13+ only;
/// built without the iOS 13 SDK (Xcode 7), so its protocol is attached and its APIs reached at
/// runtime. iOS 7–12 ignore the manifest and use -application:didFinishLaunchingWithOptions:.
@interface AMSceneDelegate : UIResponder
@property (nonatomic, strong) UIWindow *window;
@end
