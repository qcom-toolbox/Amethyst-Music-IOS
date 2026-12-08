#import "AMAppDelegate.h"
#import "AMRootViewController.h"
#import "AMAppModel.h"
#import "AMPlayer.h"
#import "AMNative.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>

static BOOL AMUsesScenes(void) {
    return NSClassFromString(@"UIWindowScene") != nil &&
           [[NSBundle mainBundle] objectForInfoDictionaryKey:@"UIApplicationSceneManifest"] != nil;
}

@implementation AMAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:NULL];
    // iOS 7.0 delivers lock screen / headphone controls as remote-control events.
    [application beginReceivingRemoteControlEvents];
    if (!AMUsesScenes()) {
        UIWindow *window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        [self installRootInWindow:window];
        [[AMAppModel shared] setAppInForeground:YES];
    }
    return YES;
}

- (void)installRootInWindow:(UIWindow *)window {
    AMAppModel *model = [AMAppModel shared];
    self.window = window;
    (void)model;
    window.backgroundColor = [UIColor whiteColor];
    window.tintColor = AMNativeTint();
    window.rootViewController = [AMRootViewController new];
    [window makeKeyAndVisible];
}

- (void)applicationDidBecomeActive:(UIApplication *)application { [[AMAppModel shared] setAppInForeground:YES]; }
- (void)applicationDidEnterBackground:(UIApplication *)application { [[AMAppModel shared] setAppInForeground:NO]; }

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    [[AMAppModel shared].player handleRemoteControlEvent:event];
}

- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    return [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

@end

@implementation AMSceneDelegate

+ (void)load {
    Protocol *p = objc_getProtocol("UIWindowSceneDelegate");
    if (p) class_addProtocol(self, p);
}

// UISceneDelegate (iOS 13+)
- (void)scene:(id)scene willConnectToSession:(id)session options:(id)connectionOptions {
    if (![scene isKindOfClass:NSClassFromString(@"UIWindowScene")]) return;
    UIWindow *window = ((UIWindow *(*)(id, SEL, id))objc_msgSend)([UIWindow alloc], NSSelectorFromString(@"initWithWindowScene:"), scene);
    self.window = window;
    AMAppDelegate *app = (AMAppDelegate *)[UIApplication sharedApplication].delegate;
    [app installRootInWindow:window];
}

- (void)sceneDidBecomeActive:(id)scene { [[AMAppModel shared] setAppInForeground:YES]; }
- (void)sceneDidEnterBackground:(id)scene { [[AMAppModel shared] setAppInForeground:NO]; }

@end
