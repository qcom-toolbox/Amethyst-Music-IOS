#import "AMUI.h"

/// Port of MainScreen.kt + AppBottomBar: native tabs (Home, Library, Playlists, Offline, Settings;
/// only Offline/Settings in offline-only mode), one navigation stack each, the mini player above
/// the tab bar, and the router that pushes artist/album/playlist/… pages.
@interface AMMainTabController : UITabBarController <AMRouter>
- (AMTab)currentTab;
@end

/// A navigation controller whose status bar follows the app theme.
@interface AMNavigationController : UINavigationController
@end

/// The header buttons every tab root shows (Offline / Go online chip, plus the filter menu).
void AMInstallHeaderItems(UIViewController *vc, BOOL showFilter);
