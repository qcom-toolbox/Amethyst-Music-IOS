#import "AMList.h"

/// Recommended, popular, hidden gems and recently played (search results while searching).
@interface AMHomeViewController : AMListController
@end

/// Every song, with artists / albums / playlists while searching; filter & sort.
@interface AMLibraryViewController : AMListController
@end

/// The user's and public playlists.
@interface AMPlaylistsViewController : AMListController
@end

/// Downloaded songs (the whole app in offline mode).
@interface AMOfflineViewController : AMListController
@end
