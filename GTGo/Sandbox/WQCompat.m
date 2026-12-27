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
#import <objc/runtime.h>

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


static id GTMetadataSerialize(id obj, int depth)
{
    if (!obj || obj == NSNull.null || depth > 5) return nil;
    if ([obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSNumber.class]) return obj;
    if ([obj isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)obj) {
            if (![key isKindOfClass:NSString.class]) continue;
            id value = GTMetadataSerialize(((NSDictionary *)obj)[key], depth + 1);
            if (value) out[key] = value;
        }
        return out.count ? out : nil;
    }
    if ([obj isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id value in (NSArray *)obj) {
            id serialized = GTMetadataSerialize(value, depth + 1);
            if (serialized) [out addObject:serialized];
        }
        return out.count ? out : nil;
    }
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSArray<NSString *> *commonKeys = @[
        @"artistName", @"itemName", @"sourceApp", @"storeCohort", @"storeItemIdentifier",
        @"storeFront", @"storefrontId", @"storefrontIdentifier", @"versionIdentifier",
        @"managementDeclarationIdentifier", @"appleId", @"AppleID", @"appleID", @"appleAccountName",
        @"appleIdEmail", @"appleAccountEmail", @"purchaserEmail", @"ownerEmail", @"accountName",
        @"accountEmail", @"accountEmailAddress", @"email", @"ownerAppleID", @"purchaserDSID",
        @"applicationDSID", @"downloaderDSID", @"dsid", @"DSPersonID", @"accountDSID",
        @"accountIdentifier", @"storeAccountID", @"accountInfo", @"AccountInfo", @"downloadInfo",
        @"com.apple.iTunesStore.downloadInfo", @"distributorInfo", @"softwareVersionExternalIdentifier",
        @"familyID", @"purchaseDate", @"metadata"
    ];
    for (NSString *key in commonKeys) {
        if (result[key]) continue;
        @try {
            id value = [obj valueForKey:key];
            id serialized = GTMetadataSerialize(value, depth + 1);
            if (serialized) result[key] = serialized;
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    unsigned int propertyCount = 0;
    objc_property_t *properties = class_copyPropertyList([obj class], &propertyCount);
    for (unsigned int i = 0; i < propertyCount; i++) {
        const char *rawName = property_getName(properties[i]);
        if (!rawName) continue;
        NSString *key = [NSString stringWithUTF8String:rawName];
        if (!key.length || result[key]) continue;
        @try {
            id value = [obj valueForKey:key];
            id serialized = GTMetadataSerialize(value, depth + 1);
            if (serialized) result[key] = serialized;
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    if (properties) free(properties);
    unsigned int ivarCount = 0;
    Ivar *ivars = class_copyIvarList([obj class], &ivarCount);
    for (unsigned int i = 0; i < ivarCount; i++) {
        const char *rawName = ivar_getName(ivars[i]);
        if (!rawName) continue;
        NSString *key = [NSString stringWithUTF8String:rawName];
        if (!key.length || result[key]) continue;
        @try {
            id value = [obj valueForKey:key];
            id serialized = GTMetadataSerialize(value, depth + 1);
            if (serialized) result[key] = serialized;
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    if (ivars) free(ivars);
    @try {
        NSString *desc = [obj description];
        if (desc.length && desc.length < 8192 && ![desc isEqualToString:@""]) {
            if (result.count == 0) return desc;
            if (!result[@"description"]) result[@"description"] = desc;
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
    return result.count ? result : nil;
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
        @"bundleIdentifier", @"itemName", @"storeFront", @"storeFrontIdentifier", @"storefrontId",
        @"storefront", @"purchaserAppleID", @"ownerAppleID", @"accountName", @"appleID", @"appleId",
        @"vendorName"
    ];
    for (NSString *name in stringSelectors) {
        SEL sel = NSSelectorFromString(name);
        if (![proxy respondsToSelector:sel]) continue;
        @try {
            id value = ((id (*)(id, SEL))objc_msgSend)(proxy, sel);
            if ([value isKindOfClass:NSString.class] && [(NSString *)value length]) {
                info[name] = value;
            } else if ([value isKindOfClass:NSNumber.class]) {
                info[name] = [(NSNumber *)value stringValue];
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
    // 解析应用包路径，供 Swift 侧回退读取 iTunesMetadata.plist。
    @try {
        SEL bundleURLSel = NSSelectorFromString(@"bundleURL");
        if ([proxy respondsToSelector:bundleURLSel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(proxy, bundleURLSel);
            if ([value isKindOfClass:NSURL.class]) {
                NSString *path = ((NSURL *)value).path;
                if (path.length) info[@"bundlePath"] = path;
            }
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
    // App Store 元数据（LSiTunesMetadata）通过 selector/KVC 读取（iOS 27 的 LSApplicationProxy
    // 无公开 iTunesMetadata 方法但可能保留该键）；同时保留 distributorInfo / storeCohort 供归属解析。
    @try {
        id metadata = nil;
        for (NSString *selName in @[@"iTunesMetadata", @"_iTunesMetadata", @"storeMetadata"]) {
            SEL sel = NSSelectorFromString(selName);
            if ([proxy respondsToSelector:sel]) {
                metadata = ((id (*)(id, SEL))objc_msgSend)(proxy, sel);
                if (metadata) break;
            }
        }
        if (!metadata) metadata = [proxy valueForKey:@"iTunesMetadata"];
        if (!metadata) metadata = [proxy valueForKey:@"_iTunesMetadata"];
        if (!metadata) metadata = [proxy valueForKey:@"storeMetadata"];
        if (metadata) {
            id serialized = GTMetadataSerialize(metadata, 0);
            if ([serialized isKindOfClass:NSDictionary.class]) {
                info[@"iTunesMetadata"] = serialized;
            } else if (serialized) {
                info[@"iTunesMetadata"] = @{ @"raw": serialized };
            }
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
    // 补充直接从代理读取账户 DSID/Apple ID 字段。
    NSArray<NSString *> *accountKeys = @[
        @"applicationDSID", @"downloaderDSID", @"purchaserDSID", @"storeDSID",
        @"purchaserAppleID", @"ownerAppleID", @"accountName", @"appleID", @"appleId",
        @"storeFront", @"storeFrontIdentifier", @"storefrontId", @"storefront"
    ];
    for (NSString *key in accountKeys) {
        if (info[key]) continue;
        SEL sel = NSSelectorFromString(key);
        @try {
            id value = nil;
            if ([proxy respondsToSelector:sel]) {
                value = ((id (*)(id, SEL))objc_msgSend)(proxy, sel);
            }
            if ((!value || [value isKindOfClass:NSNull.class]) && ![key isEqualToString:@"storeDSID"]) {
                value = [proxy valueForKey:key];
            }
            if ([value isKindOfClass:NSString.class] && [(NSString *)value length]) {
                info[key] = value;
            } else if ([value isKindOfClass:NSNumber.class]) {
                info[key] = [(NSNumber *)value stringValue];
            }
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    return info.count ? info : nil;
}
