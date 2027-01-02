#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted when the host's open guest windows change (a guest started, closed or
/// left the persisted set).
extern NSNotificationName const GTGuestWindowActivityDidChangeNotification;

/// Keeps the current process scheduled after it enters the background while a
/// guest is running: an active playback audio session with a silent looping
/// player, so iOS treats the process as a background audio app (the host and
/// GTLiveProcess both declare the audio background mode). The player only runs
/// between the background edge and the return to the foreground.
@interface GTBackgroundKeepAlive : NSObject

+ (instancetype)shared;

/// Host app: kept alive only while a guest window is open (live or queued for
/// restoration). Safe to call more than once.
+ (void)installHostGuard;

/// Full-screen guest host: this process exists to run a guest, so it is kept
/// alive whenever it is in the background. Safe to call more than once.
+ (void)installGuestProcessGuard;

/// GTLiveProcess: the hosted guest scene stays in the foreground while the host
/// app is locked, so the extension process gets no background notification of
/// its own. Keeps the silent keep-alive player running for the whole lifetime
/// of this extension process instead. Safe to call more than once.
+ (void)installExtensionGuard;

/// Whether the silent keep-alive player is currently running.
@property (nonatomic, readonly) BOOL running;

/// Called by the host guard when open guest windows change.
- (void)windowActivityDidChange;

@end

NS_ASSUME_NONNULL_END
