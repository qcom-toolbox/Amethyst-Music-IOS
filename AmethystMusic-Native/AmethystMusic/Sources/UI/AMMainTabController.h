#import <UIKit/UIKit.h>
#import "AMAppModel.h"

/// Stock tab bar: Home, Library, Playlists, Offline, Settings (Offline and Settings only in
/// offline mode). Implements the model's router: pushes pages on the current tab, presents the
/// player and the sheets.
@interface AMMainTabController : UITabBarController <AMRouter>
- (AMTab)currentTab;
- (void)selectTab:(AMTab)tab;
@end
