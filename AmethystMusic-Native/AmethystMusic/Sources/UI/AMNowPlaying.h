#import "AMList.h"

/// The full player: cover (or synced lyrics), title, artist, scrubber, transport, shuffle / repeat,
/// speed, AirPlay, volume. Laid out from the available height, so a 3.5" screen gets a smaller
/// cover instead of controls pushed off screen.
@interface AMNowPlayingViewController : UIViewController
@end

/// The play queue; tap a song to jump to it.
@interface AMQueueViewController : AMListController
@end
