#import "AMUI.h"

/// Port of HomeScreen.kt: For you / Popular / Hidden gems carousels, search results while searching.
@interface AMHomeViewController : AMListViewController
@end

/// Port of the Library tab (TrackList with filter/sort).
@interface AMLibraryViewController : AMListViewController
@end

/// Port of the Offline tab (downloaded tracks).
@interface AMOfflineViewController : AMListViewController
@end

/// Port of PlaylistGrid: two cards per row, "+" creates a playlist, long press deletes.
@interface AMPlaylistsViewController : AMListViewController
@end
