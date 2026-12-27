//
//  SandboxEscape.m — GT Go
//
//  hotd0g by Simon Münch (lostfnm), https://github.com/lostfnm/hotd0g,
//  GPL-3.0-or-later. The sole sandbox-escape route: resolves forged
//  FileProvider bookmarks through the Siri Shortcuts XPC service.
//
//  worse_query was removed (patched in iOS 27.3 beta 2+).
//

#import "SandboxEscape.h"
#import "Hotdog.h"
#import <dlfcn.h>
#import <errno.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/xattr.h>

#pragma mark - Log

static NSMutableString *gLog;
static NSLock *gLogLock;
static const NSUInteger kGTLogMax = 96 * 1024;

static void GTLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[gtgo] %@", line);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gLog = [NSMutableString new];
        gLogLock = [NSLock new];
    });
    [gLogLock lock];
    [gLog appendFormat:@"%@\n", line];
    if (gLog.length > kGTLogMax + kGTLogMax / 4) {
        NSRange cut = [gLog rangeOfString:@"\n" options:0
                                    range:NSMakeRange(gLog.length - kGTLogMax, kGTLogMax)];
        NSUInteger end = cut.location == NSNotFound ? gLog.length - kGTLogMax : NSMaxRange(cut);
        [gLog deleteCharactersInRange:NSMakeRange(0, end)];
    }
    [gLogLock unlock];
}

#pragma mark - Helpers

static BOOL GTIsDir(NSString *path) {
    struct stat st;
    return path.length && lstat(path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
}

static NSString *GTNormalizePath(NSString *path) {
    if (!path.length) return nil;
    NSString *p = path.stringByStandardizingPath;
    if ([p hasPrefix:@"/var/"]) p = [@"/private" stringByAppendingString:p];
    return p;
}

static void GTSDKReleaseHandle(int64_t handle) {
    typedef int (*release_fn)(int64_t);
    static release_fn release;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ release = (release_fn)dlsym(RTLD_DEFAULT, "sandbox_extension_release"); });
    if (release && handle >= 0) release(handle);
}

#pragma mark - Grant cache

// Consumed hotd0g handles stay alive (an extension is revoked when its handle
// is released), so remember each path's handle and evict the oldest past the
// cap, the same way WQ Files' gGrants does.

static NSMutableDictionary<NSString *, NSNumber *> *gGrants;
static NSMutableArray<NSString *> *gGrantOrder;
static NSLock *gGrantLock;
static const NSUInteger kMaxGrants = 192;

static void GTGrantsInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gGrants = [NSMutableDictionary new];
        gGrantOrder = [NSMutableArray new];
        gGrantLock = [NSLock new];
    });
}

static BOOL GTGrantRemembered(NSString *key) {
    GTGrantsInit();
    [gGrantLock lock];
    NSNumber *known = gGrants[key];
    if (known) {
        [gGrantOrder removeObject:key];
        [gGrantOrder addObject:key];
        [gGrantLock unlock];
        return YES;
    }
    [gGrantLock unlock];
    return NO;
}

static void GTGrantStore(NSString *key, int64_t handle) {
    GTGrantsInit();
    [gGrantLock lock];
    while (gGrantOrder.count >= kMaxGrants) {
        NSString *oldest = gGrantOrder.firstObject;
        GTSDKReleaseHandle(gGrants[oldest].longLongValue);
        [gGrants removeObjectForKey:oldest];
        [gGrantOrder removeObjectAtIndex:0];
    }
    gGrants[key] = @(handle);
    [gGrantOrder addObject:key];
    [gGrantLock unlock];
}

#pragma mark - Container identification

// iOS 27.2 replaced the container's identifier attribute with
// "com.apple.containermanager.identity": text lines such as
// "v: 01", "schema: 002", "uuid: …", "identifier: com.weaver.emobile10".
static NSString *GTIdentifierFromIdentityAttribute(NSData *value) {
    if (value.length == 0 || value.length > 4096) return nil;
    NSString *text = [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding];
    if (!text) return nil;
    NSString *found = nil;
    for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![line hasPrefix:@"identifier:"]) continue;
        NSString *ident = [[line substringFromIndex:11] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!ident.length || [ident rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return nil;
        if (found) return nil;
        found = ident;
    }
    return found;
}

static NSString *GTXattrString(NSString *path, const char *name) {
    char buf[4096];
    ssize_t n = getxattr(path.fileSystemRepresentation, name, buf, sizeof(buf) - 1, 0, 0);
    if (n <= 0) return nil;
    return [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
}

static BOOL GTHotdogGrant(NSString *path);

// The bundle identifier of a container: xattr first (no grant needed on some
// systems), then retry after a hotd0g grant (the token stays cached), then
// the root-only metadata plist as a last resort.
static NSString *GTReadContainerIdentifier(NSString *path) {
    NSString *ident = GTXattrString(path, "com.apple.containermanager.identifier");
    if (ident.length) return ident;

    if (GTHotdogGrant(path)) {
        ident = GTXattrString(path, "com.apple.containermanager.identifier");
        if (ident.length) return ident;

        char buf[4096];
        ssize_t n = getxattr(path.fileSystemRepresentation, "com.apple.containermanager.identity",
                             buf, sizeof(buf) - 1, 0, 0);
        if (n > 0) {
            ident = GTIdentifierFromIdentityAttribute([NSData dataWithBytes:buf length:(NSUInteger)n]);
            if (ident.length) return ident;
        }
    }

    NSString *meta = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSData *data = [NSData dataWithContentsOfFile:meta];
    if (data.length && data.length < 256 * 1024) {
        id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
        id value = [plist isKindOfClass:NSDictionary.class] ? plist[@"MCMMetadataIdentifier"] : nil;
        if ([value isKindOfClass:NSString.class] && [value length]) return value;
    }
    return nil;
}

#pragma mark - hotd0g grant

static BOOL GTHotdogGrant(NSString *path) {
    NSString *key = GTNormalizePath(path);
    if (!key.length) return NO;
    if (GTGrantRemembered(key)) return YES;
    if (!wq_hotdog_supports(key)) {
        GTLog(@"hotdog: %@ is outside the reachable roots", key);
        return NO;
    }
    int64_t handle = wq_hotdog_token(key);
    if (handle < 0) {
        GTLog(@"hotdog: grant for %@ failed (%lld): %@", key, (long long)handle, wq_hotdog_status());
        return NO;
    }
    GTGrantStore(key, handle);
    GTLog(@"hotdog: granted %@", key);
    return YES;
}

#pragma mark - SandboxEscape

static NSString *const kContainerParent = @"/private/var/mobile/Containers/Data/Application";
static NSString *const kExtensionContainerParent = @"/private/var/mobile/Containers/Data/PluginKitPlugin";
static NSString *const kContainerCacheKey = @"GTContainerPath";

@interface SandboxEscape ()
- (NSArray<NSDictionary<NSString *, NSString *> *> *)containersInParent:(NSString *)parent
                                                               progress:(nullable void (^)(NSUInteger, NSUInteger))progress;
@end

@implementation SandboxEscape

+ (instancetype)shared {
    static SandboxEscape *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [SandboxEscape new]; });
    return instance;
}

- (BOOL)available {
    return wq_hotdog_has_carrier();
}

- (NSString *)statusDescription {
    if (wq_hotdog_has_carrier()) {
        return [NSString stringWithFormat:@"hotd0g 可用：%@", wq_hotdog_status()];
    }
    return @"请在设置中选择 hotd0g 载体文件夹";
}

- (NSString *)route {
    return @"hotd0g";
}

- (NSString *)logText {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gLog = [NSMutableString new];
        gLogLock = [NSLock new];
    });
    [gLogLock lock];
    NSString *text = [gLog copy];
    [gLogLock unlock];
    return text.length ? text : @"(日志为空)";
}

- (BOOL)grantAccess:(NSString *)path {
    if (GTGrantRemembered(GTNormalizePath(path))) return YES;
    return GTHotdogGrant(path);
}

static NSString *GTCacheKeyForBundle(NSString *bundleID) {
    return [@"GTContainerPath." stringByAppendingString:bundleID ?: @""];
}

static NSString *GTReadMetadataIdentifier(NSString *containerPath) {
    NSString *meta = [containerPath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSData *data = [NSData dataWithContentsOfFile:meta];
    if (!data.length || data.length >= 256 * 1024) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    id value = [plist isKindOfClass:NSDictionary.class] ? plist[@"MCMMetadataIdentifier"] : nil;
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

- (NSString *)locateContainerForBundleID:(NSString *)bundleID {
    // 0. Direct access first (same fast path as the Guangtie file feature).
    NSArray<NSString *> *directNames = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:kContainerParent error:nil];
    for (NSString *name in directNames) {
        NSString *path = [kContainerParent stringByAppendingPathComponent:name];
        if ([GTReadMetadataIdentifier(path) isEqualToString:bundleID]) {
            GTLog(@"lookup: found %@ via direct metadata", path);
            return path;
        }
    }

    if (!wq_hotdog_has_carrier()) {
        GTLog(@"lookup: no FileProvider carrier; can't list containers");
        return nil;
    }
    NSArray<NSString *> *containers = wq_hotdog_list_dir(kContainerParent);
    if (!containers) {
        GTLog(@"lookup: hotd0g could not list %@ (%@)", kContainerParent, wq_hotdog_status());
        return nil;
    }
    GTLog(@"lookup: listing %@ gives %lu entries", kContainerParent, (unsigned long)containers.count);

    for (NSString *path in containers) {
        if ([GTReadContainerIdentifier(path) isEqualToString:bundleID]) {
            GTLog(@"lookup: found %@", path);
            return path;
        }
        // iOS 27.3 上部分容器 (例如微信) 的 xattr / metadata 读取需要单独授权
        // metadata 文件本身；显式 grant 后再读 plist 兜底。
        NSString *meta = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        if (GTHotdogGrant(path) || GTHotdogGrant(meta)) {
            GTHotdogGrant(meta);
            NSString *ident = GTReadMetadataIdentifier(path);
            if ([ident isEqualToString:bundleID]) {
                GTLog(@"lookup: found %@ via metadata fallback", path);
                return path;
            }
        }
    }
    GTLog(@"lookup: %@ not found among %lu containers", bundleID, (unsigned long)containers.count);
    return nil;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)dataContainers {
    return [self dataContainersWithProgress:nil];
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)containersInParent:(NSString *)parent
                                                               progress:(void (^)(NSUInteger, NSUInteger))progress {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSArray<NSString *> *directNames = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:parent error:nil];
    for (NSString *name in directNames) {
        if (name.length) [paths addObject:[parent stringByAppendingPathComponent:name]];
    }
    if (wq_hotdog_has_carrier()) {
        NSArray<NSString *> *listed = wq_hotdog_list_dir(parent);
        if (listed) [paths addObjectsFromArray:listed];
    }
    NSMutableArray<NSString *> *unique = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *path in paths) {
        NSString *key = GTNormalizePath(path);
        if (!key.length || [seen containsObject:key]) continue;
        [seen addObject:key];
        [unique addObject:path];
    }
    NSUInteger total = unique.count;
    if (progress) progress(0, total);
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *result = [NSMutableArray array];
    NSUInteger index = 0;
    for (NSString *path in unique) {
        @autoreleasepool {
            NSString *ident = GTReadContainerIdentifier(path);
            if (!ident.length) {
                NSString *meta = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
                if (GTHotdogGrant(path) || GTHotdogGrant(meta)) {
                    GTHotdogGrant(meta);
                    ident = GTReadMetadataIdentifier(path);
                }
            }
            if (ident.length) {
                [result addObject:@{@"bundleID": ident, @"path": path}];
            }
        }
        index++;
        if (progress) progress(index, total);
    }
    return result;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)dataContainersWithProgress:
    (void (^)(NSUInteger done, NSUInteger total))progress {
    return [self containersInParent:kContainerParent progress:progress];
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)extensionDataContainers {
    return [self containersInParent:kExtensionContainerParent progress:nil];
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)extensionDataContainersWithProgress:
    (void (^)(NSUInteger done, NSUInteger total))progress {
    return [self containersInParent:kExtensionContainerParent progress:progress];
}

- (NSString *)findContainerForBundleID:(NSString *)bundleID {
    GTLog(@"lookup: %@ on %@", bundleID, NSProcessInfo.processInfo.operatingSystemVersionString);

    NSString *cacheKey = GTCacheKeyForBundle(bundleID);
    NSString *cached = [NSUserDefaults.standardUserDefaults stringForKey:cacheKey];
    // 兼容旧版本只有一个 GTContainerPath 缓存键（广铁通）。
    if (!cached.length) {
        NSString *legacy = [NSUserDefaults.standardUserDefaults stringForKey:kContainerCacheKey];
        if (legacy.length && [GTReadContainerIdentifier(legacy) isEqualToString:bundleID]) {
            cached = legacy;
            [NSUserDefaults.standardUserDefaults setObject:legacy forKey:cacheKey];
            [NSUserDefaults.standardUserDefaults removeObjectForKey:kContainerCacheKey];
        }
    }
    if (cached.length) {
        if ([GTReadContainerIdentifier(cached) isEqualToString:bundleID]) {
            GTLog(@"lookup: remembered container %@", cached);
            return cached;
        }
        GTLog(@"lookup: remembered container no longer matches; forgetting it");
        [NSUserDefaults.standardUserDefaults removeObjectForKey:cacheKey];
    }

    NSString *found = [self locateContainerForBundleID:bundleID];
    if (found.length) {
        [NSUserDefaults.standardUserDefaults setObject:found forKey:cacheKey];
    }
    return found;
}

#pragma mark - hotd0g helpers

- (NSString *)hotdogStatus { return wq_hotdog_status(); }
- (BOOL)hotdogHasCarrier { return wq_hotdog_has_carrier(); }
- (BOOL)hotdogAvailable { return wq_hotdog_available(); }
- (NSString *)hotdogIdentityProblem { return wq_hotdog_identity_problem(); }
- (BOOL)setHotdogCarrierURL:(NSURL *)url { return wq_hotdog_set_carrier_url(url); }
- (void)resetHotdog {
    // Drop cached handles with the carrier; the next grant re-consumes.
    GTGrantsInit();
    [gGrantLock lock];
    for (NSString *key in gGrantOrder) GTSDKReleaseHandle(gGrants[key].longLongValue);
    [gGrants removeAllObjects];
    [gGrantOrder removeAllObjects];
    [gGrantLock unlock];
    wq_hotdog_reset();
}

- (NSInteger)probeHotdogServiceWithDetail:(NSString **)detail {
    NSTimeInterval seconds = 0;
    NSString *text = nil;
    WQHotdogServiceState state = wq_hotdog_probe_service(&seconds, &text);
    if (detail) *detail = text;
    switch (state) {
        case WQHotdogServiceAnswering: return 0;
        case WQHotdogServiceNotRunning: return 1;
        case WQHotdogServiceNotAnswering: return 2;
        case WQHotdogServiceRefusing: return 3;
        default: return 4;
    }
}

@end