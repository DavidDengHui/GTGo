#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sandbox escape via hotd0g: grants access to other app containers through
/// the Siri Shortcuts XPC service (resolveBookmarkData) with forged FileProvider
/// identifiers. Replaces worse_query which was patched in iOS 27.3 beta 2.
///
/// Needs a FileProvider carrier bookmark (UIDocumentPicker folder under
/// "On My iPhone") or an automatically discoverable one (iCloud Drive
/// Mobile Documents or the app's own Documents folder via File Sharing).
@interface SandboxEscape : NSObject

+ (instancetype)shared;

/// Find the data container of the app with the given bundle ID.
/// Lists /private/var/mobile/Containers/Data/Application via hotd0g
/// and reads each container's identifier attribute to match.
- (nullable NSString *)findContainerForBundleID:(nonnull NSString *)bundleID;

/// Locate a container without touching the cached Guangtie container path.
- (nullable NSString *)locateContainerForBundleID:(nonnull NSString *)bundleID;

/// List all data containers with their bundle identifiers (including containers
/// left behind by uninstalled apps). Each item has "bundleID" and "path" keys.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)dataContainers;

/// Same as dataContainers, reporting progress after each container is identified.
/// The block is called on the calling thread; done reaches total at the end.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)dataContainersWithProgress:
    (nullable void (^)(NSUInteger done, NSUInteger total))progress
    NS_SWIFT_NAME(dataContainersWithProgress(_:));

/// List all app extension (PluginKitPlugin) data containers with their bundle
/// identifiers. Each item has "bundleID" and "path" keys.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)extensionDataContainers;

/// Same as extensionDataContainers, reporting progress after each container is identified.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)extensionDataContainersWithProgress:
    (nullable void (^)(NSUInteger done, NSUInteger total))progress
    NS_SWIFT_NAME(extensionDataContainersWithProgress(_:));

/// Grant sandbox read-write access to the given path via hotd0g.
- (BOOL)grantAccess:(nonnull NSString *)path;

/// Whether hotd0g can work on this device (carrier available).
@property (nonatomic, readonly) BOOL available;

/// Human-readable status for the UI.
@property (nonatomic, readonly, copy) NSString *statusDescription;

/// Always "hotd0g" (only route).
@property (nonatomic, readonly, copy) NSString *route;

/// Diagnostics log (oldest lines dropped when long).
@property (nonatomic, readonly, copy) NSString *logText;

#pragma mark - hotd0g

/// Last hotd0g diagnostic.
@property (nonatomic, readonly, copy) NSString *hotdogStatus;
/// Whether a FileProvider carrier bookmark is saved or discoverable.
@property (nonatomic, readonly) BOOL hotdogHasCarrier;
/// Whether the Siri Shortcuts service answered at least once this run.
@property (nonatomic, readonly) BOOL hotdogAvailable;
/// The signature-identity problem the Shortcuts service reported, if any.
@property (nonatomic, readonly, copy, nullable) NSString *hotdogIdentityProblem;
/// Save a carrier folder picked by the user.
- (BOOL)setHotdogCarrierURL:(nonnull NSURL *)url;
/// Forget connection/carrier caches.
- (void)resetHotdog;
/// Probe the Shortcuts service (0 answering · 1 not running · 2 not answering · 3 refusing · 4 unknown).
- (NSInteger)probeHotdogServiceWithDetail:(NSString *_Nullable *_Nullable)detail;

@end

NS_ASSUME_NONNULL_END