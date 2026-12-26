//
//  WQCompat.m
//  GTGo
//
//  Small helper shims for the WQ Files LaunchServices reader
//  (WQ Files, GPL-3.0-or-later, https://github.com/kolbicz/WQFiles).
//

#import "WQCompat.h"
#import "SandboxEscape.h"
#import "Hotdog.h"
#include <sys/stat.h>
#include <errno.h>
#include <stdarg.h>
#import <objc/message.h>

void wq_log(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[GTAppList] %@", message);
}

BOOL wq_worse_query_available(void)
{
    return NO;
}

static BOOL wq_is_denied(int error)
{
    return error == EPERM || error == EACCES;
}

BOOL wq_stat(NSString *path, struct stat *st)
{
    if (!path.length) return NO;
    if (lstat(path.fileSystemRepresentation, st) == 0) return YES;
    if (!wq_is_denied(errno)) return NO;
    SandboxEscape *sandbox = [SandboxEscape shared];
    if ([sandbox grantAccess:path] && lstat(path.fileSystemRepresentation, st) == 0) return YES;
    if ([sandbox grantAccess:path.stringByDeletingLastPathComponent] && lstat(path.fileSystemRepresentation, st) == 0) return YES;
    return NO;
}

NSData *wq_read(NSString *path, NSUInteger maxBytes, NSString **errorText)
{
    if (!path.length) return nil;
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0 && wq_is_denied(errno)) {
        SandboxEscape *sandbox = [SandboxEscape shared];
        if ([sandbox grantAccess:path] || [sandbox grantAccess:path.stringByDeletingLastPathComponent]) {
            fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
        }
    }
    if (fd < 0) {
        if (errorText) *errorText = [NSString stringWithUTF8String:strerror(errno)];
        return nil;
    }
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[65536];
    for (;;) {
        size_t want = sizeof(buffer);
        if (maxBytes && data.length + want > maxBytes) want = maxBytes - data.length;
        if (want == 0) break;
        ssize_t n = read(fd, buffer, want);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errorText) *errorText = [NSString stringWithUTF8String:strerror(errno)];
            close(fd);
            return nil;
        }
        if (n == 0) break;
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    close(fd);
    return data;
}

NSArray<NSString *> *wq_list(NSString *dir, NSString **errorText)
{
    if (!dir.length) return nil;
    NSError *error = nil;
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&error];
    if (items) return items;
    SandboxEscape *sandbox = [SandboxEscape shared];
    if ([sandbox grantAccess:dir]) {
        error = nil;
        items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&error];
        if (items) return items;
    }
    if (!wq_worse_query_available()) {
        NSArray<NSString *> *full = wq_hotdog_list_dir(dir);
        if (full) {
            NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:full.count];
            for (NSString *path in full) {
                NSString *name = path.lastPathComponent;
                if (name.length) [names addObject:name];
            }
            return names;
        }
    }
    if (errorText) *errorText = error.localizedDescription ?: @"无法读取目录";
    return nil;
}

NSArray<NSString *> *wq_enumerate(NSString *dir, int64_t maxInode, id cancellation,
                                  void (^progress)(int64_t, int64_t, NSUInteger))
{
    (void)maxInode;
    (void)cancellation;
    NSArray<NSString *> *names = wq_list(dir, NULL);
    if (!names) return nil;
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        if (!name.length) continue;
        [paths addObject:[dir stringByAppendingPathComponent:name]];
    }
    if (progress) progress(paths.count, paths.count, 0);
    return paths;
}


NSDictionary<NSString *, id> *gt_ls_proxy_info(NSString *bundleID)
{
    if (!bundleID.length) return nil;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!cls || ![cls respondsToSelector:factory]) return nil;
    id proxy = nil;
    @try {
        proxy = ((id (*)(id, SEL, id))objc_msgSend)(cls, factory, bundleID);
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
    if (!proxy) return nil;

    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    NSArray<NSString *> *stringSelectors = @[
        @"localizedName", @"shortVersionString", @"bundleVersion", @"signerIdentity",
        @"signerOrganization", @"applicationType", @"teamIdentifier", @"teamID",
        @"applicationIdentifier", @"applicationDSID", @"downloaderDSID", @"purchaserDSID",
        @"bundleIdentifier", @"itemName", @"storeFront", @"vendorName"
    ];
    for (NSString *name in stringSelectors) {
        SEL sel = NSSelectorFromString(name);
        if (![proxy respondsToSelector:sel]) continue;
        @try {
            id value = ((id (*)(id, SEL))objc_msgSend)(proxy, sel);
            if ([value isKindOfClass:NSString.class] && [(NSString *)value length]) {
                info[name] = value;
            }
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    NSArray<NSString *> *boolSelectors = @[
        @"profileValidated", @"freeProfileValidated", @"isAppStoreVendable", @"isFreeAppleID",
        @"isPurchasedReDownload", @"isPlaceholder", @"isDeletable", @"isSystemPlaceholder"
    ];
    for (NSString *name in boolSelectors) {
        SEL sel = NSSelectorFromString(name);
        if (![proxy respondsToSelector:sel]) continue;
        @try {
            BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(proxy, sel);
            info[name] = @(value);
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    SEL entitlementsSel = NSSelectorFromString(@"entitlements");
    if ([proxy respondsToSelector:entitlementsSel]) {
        @try {
            id value = ((id (*)(id, SEL))objc_msgSend)(proxy, entitlementsSel);
            if ([value isKindOfClass:NSDictionary.class]) {
                info[@"entitlements"] = value;
            }
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    // App Store 元数据（LSiTunesMetadata）通过 KVC 读取（iOS 27 的 LSApplicationProxy 无公开
    // iTunesMetadata 方法但保留该键）；同时保留 distributorInfo / storeCohort 供归属解析。
    @try {
        id metadata = [proxy valueForKey:@"iTunesMetadata"];
        if (metadata) {
            NSMutableDictionary<NSString *, id> *md = [NSMutableDictionary dictionary];
            NSArray<NSString *> *mdKeys = @[
                @"artistName", @"itemName", @"sourceApp", @"storeCohort", @"storeItemIdentifier",
                @"storeFront", @"versionIdentifier", @"managementDeclarationIdentifier"
            ];
            for (NSString *key in mdKeys) {
                @try {
                    id value = [metadata valueForKey:key];
                    if (value && ![value isKindOfClass:NSNull.class]) md[key] = [value description];
                } @catch (NSException *exception) {
                    (void)exception;
                }
            }
            @try {
                id distributor = [metadata valueForKey:@"distributorInfo"];
                if ([distributor isKindOfClass:NSDictionary.class] || [distributor isKindOfClass:NSArray.class]) {
                    md[@"distributorInfo"] = distributor;
                } else if (distributor && ![distributor isKindOfClass:NSNull.class]) {
                    md[@"distributorInfo"] = [distributor description];
                }
            } @catch (NSException *exception) {
                (void)exception;
            }
            if (md.count) info[@"iTunesMetadata"] = md;
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
    return info.count ? info : nil;
}
