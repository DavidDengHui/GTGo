#import "WQContainerLabels.h"
#import "WQCompat.h"
#import "WQLaunchServices.h"
#import "SandboxEscape.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <sys/stat.h>
#import <sys/xattr.h>

// Ported from WQ Files (WQAccess.m / WQAccessSafety.h, GPL-3.0-or-later):
// container labels come from the container manager query and the container
// xattrs/identity first, then LaunchServices and the metadata plist.

static NSString *WQLabelCanonicalPath(NSString *path)
{
    if ([path isEqualToString:@"/var"] || [path hasPrefix:@"/var/"])
        return [@"/private" stringByAppendingString:path];
    return path.stringByStandardizingPath ?: path;
}

static NSString *WQIdentityAttributeIdentifier(NSData *value)
{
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

static NSObject *WQContainerLabelLock(void)
{
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

static NSObject *WQLabelCacheLock(void)
{
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

typedef void *(*WQCQCreateFn)(void);
typedef void (*WQCQSetU64Fn)(void *, uint64_t);
typedef void (*WQCQIterateFn)(void *, bool (^)(void *));
typedef void (*WQCQFreeFn)(void *);
typedef const char *(*WQCOGetPathFn)(void *);
typedef const char *(*WQCOGetIdentifierFn)(void *);

static NSDictionary<NSString *, NSString *> *WQBuildContainerManagerMap(void)
{
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    void *mgr = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!mgr) return map;
    WQCQCreateFn create = (WQCQCreateFn)dlsym(mgr, "container_query_create");
    WQCQSetU64Fn setClass = (WQCQSetU64Fn)dlsym(mgr, "container_query_set_class");
    WQCQIterateFn iterate = (WQCQIterateFn)dlsym(mgr, "container_query_iterate_results_sync");
    WQCQFreeFn freeQuery = (WQCQFreeFn)dlsym(mgr, "container_query_free");
    WQCOGetPathFn getPath = (WQCOGetPathFn)dlsym(mgr, "container_object_get_path");
    WQCOGetIdentifierFn getIdentifier = (WQCOGetIdentifierFn)dlsym(mgr, "container_object_get_identifier");
    if (!getIdentifier) getIdentifier = (WQCOGetIdentifierFn)dlsym(mgr, "container_result_get_identifier");
    if (create && setClass && iterate && freeQuery && getPath && getIdentifier) {
        const uint64_t classes[] = { 0, 2, 5, 7, 8, 10, 11, 13 };
        for (size_t i = 0; i < sizeof(classes) / sizeof(classes[0]); i++) {
            void *query = create();
            if (!query) continue;
            setClass(query, classes[i]);
            @try {
                iterate(query, ^bool(void *object) {
                    if (!object) return true;
                    const char *path = getPath(object);
                    const char *ident = getIdentifier(object);
                    if (!path || !path[0] || !ident || !ident[0]) return true;
                    NSString *p = [NSString stringWithUTF8String:path];
                    NSString *v = [NSString stringWithUTF8String:ident];
                    if (!p.length || !v.length) return true;
                    NSString *key = WQLabelCanonicalPath(p);
                    if (key.length && !map[key]) map[key] = v;
                    return true;
                });
            } @catch (NSException *exception) {
                wq_log(@"container labels: class %llu: %@", classes[i], exception.reason);
            }
            freeQuery(query);
        }
    }
    dlclose(mgr);
    return map;
}

static NSDictionary<NSString *, NSString *> *WQBuildLaunchServicesAPIMap(void)
{
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    SEL appsSel = NSSelectorFromString(@"allInstalledApplications");
    if (!workspaceClass || ![workspaceClass respondsToSelector:defaultSel]) return map;
    @try {
        id (*send)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        id workspace = send(workspaceClass, defaultSel);
        if (![workspace respondsToSelector:appsSel]) return map;
        NSArray *apps = send(workspace, appsSel);
        SEL idSel = NSSelectorFromString(@"bundleIdentifier");
        SEL dataSel = NSSelectorFromString(@"dataContainerURL");
        SEL bundleSel = NSSelectorFromString(@"bundleContainerURL");
        SEL pluginsSel = NSSelectorFromString(@"plugInKitPlugins");
        void (^add)(id) = ^(id proxy) {
            if (![proxy respondsToSelector:idSel]) return;
            NSString *bid = send(proxy, idSel);
            if (![bid isKindOfClass:NSString.class] || !bid.length) return;
            SEL urlSels[] = { dataSel, bundleSel };
            for (size_t i = 0; i < 2; i++) {
                SEL urlSel = urlSels[i];
                if (![proxy respondsToSelector:urlSel]) continue;
                NSURL *url = send(proxy, urlSel);
                if (![url isKindOfClass:NSURL.class] || !url.path.length) continue;
                NSString *path = WQLabelCanonicalPath(url.path);
                if (path.length && !map[path]) map[path] = bid;
            }
        };
        for (id app in [apps isKindOfClass:NSArray.class] ? apps : @[]) {
            add(app);
            NSArray *plugins = [app respondsToSelector:pluginsSel] ? send(app, pluginsSel) : nil;
            for (id plugin in [plugins isKindOfClass:NSArray.class] ? plugins : @[]) add(plugin);
        }
    } @catch (NSException *exception) {
        wq_log(@"container labels: LaunchServices API: %@", exception.reason);
    }
    return map;
}

static NSDictionary<NSString *, NSString *> *gWQManagerLabels;
static NSTimeInterval gWQManagerLabelsAt;
static NSDictionary<NSString *, NSString *> *gWQLSAPILabels;

void wq_container_labels_invalidate(void)
{
    @synchronized (WQLabelCacheLock()) {
        gWQManagerLabels = nil;
        gWQManagerLabelsAt = 0;
        gWQLSAPILabels = nil;
    }
}

static NSDictionary<NSString *, NSString *> *WQContainerManagerMap(void)
{
    @synchronized (WQLabelCacheLock()) {
        NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
        if (!gWQManagerLabels || now - gWQManagerLabelsAt >= 60) {
            gWQManagerLabels = WQBuildContainerManagerMap();
            gWQManagerLabelsAt = now;
        }
        return gWQManagerLabels;
    }
}

static NSDictionary<NSString *, NSString *> *WQLaunchServicesAPIMap(void)
{
    @synchronized (WQLabelCacheLock()) {
        if (!gWQLSAPILabels) gWQLSAPILabels = WQBuildLaunchServicesAPIMap();
        return gWQLSAPILabels;
    }
}

NSDictionary<NSString *, NSString *> *wq_container_manager_labels(void)
{
    return WQContainerManagerMap();
}

NSString *wq_container_label(NSString *dir)
{
    if (!dir.length) return nil;
    NSString *canonical = WQLabelCanonicalPath(dir);
    char buf[512];
    ssize_t len = getxattr(canonical.fileSystemRepresentation, "com.apple.containermanager.identifier", buf, sizeof(buf) - 1, 0, 0);
    if (len > 0) {
        buf[len] = 0;
        NSString *value = [NSString stringWithUTF8String:buf];
        if (value.length) return value;
    }
    SandboxEscape *sandbox = [SandboxEscape shared];
    if ([sandbox grantAccess:canonical]) {
        len = getxattr(canonical.fileSystemRepresentation, "com.apple.containermanager.identifier", buf, sizeof(buf) - 1, 0, 0);
        if (len > 0) {
            buf[len] = 0;
            NSString *value = [NSString stringWithUTF8String:buf];
            if (value.length) return value;
        }
        char identity[2048];
        ssize_t n = getxattr(canonical.fileSystemRepresentation, "com.apple.containermanager.identity", identity, sizeof(identity), 0, 0);
        NSString *fromIdentity = n > 0 ? WQIdentityAttributeIdentifier([NSData dataWithBytes:identity length:(NSUInteger)n]) : nil;
        if (fromIdentity.length) return fromIdentity;
    }
    NSString *fromAPI = WQLaunchServicesAPIMap()[canonical];
    NSString *fromManager = WQContainerManagerMap()[canonical];
    if (fromAPI.length && fromManager.length && ![fromAPI isEqualToString:fromManager]) {
        wq_log(@"container labels: caches disagree for %@ (%@, %@)", canonical.lastPathComponent, fromAPI, fromManager);
    } else {
        if (fromAPI.length) return fromAPI;
        if (fromManager.length) return fromManager;
    }
    NSString *fromLS = wq_bundle_id_for_container(canonical);
    if (fromLS.length) return fromLS;
    NSString *fromGroup = wq_group_id_for_container(canonical);
    if (fromGroup.length) return fromGroup;
    NSString *meta = [canonical stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSData *data = [NSData dataWithContentsOfFile:meta];
    if (data.length <= 256 * 1024) {
        NSDictionary *plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        id ident = [plist isKindOfClass:NSDictionary.class] ? plist[@"MCMMetadataIdentifier"] : nil;
        if ([ident isKindOfClass:NSString.class] && [(NSString *)ident length]) return ident;
    }
    return nil;
}

NSString *wq_container_display_name(NSString *bundleID)
{
    if (!bundleID.length) return nil;
    NSString *name = wq_display_name(bundleID);
    if (name.length && ![name isEqualToString:bundleID]) return name;
    static NSMutableDictionary<NSString *, id> *cache;
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary new];
        lock = [NSObject new];
    });
    @synchronized (lock) {
        id cached = cache[bundleID];
        if (cached) return cached == NSNull.null ? nil : cached;
    }
    NSString *proxyName = nil;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    SEL nameSel = NSSelectorFromString(@"localizedName");
    if (cls && [cls respondsToSelector:factory]) {
        @try {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)(cls, factory, bundleID);
            if ([proxy respondsToSelector:nameSel]) {
                id value = ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel);
                if ([value isKindOfClass:NSString.class] && [(NSString *)value length]
                    && ![(NSString *)value isEqualToString:bundleID]) {
                    proxyName = value;
                }
            }
        } @catch (NSException *exception) {
            (void)exception;
        }
    }
    @synchronized (lock) {
        cache[bundleID] = proxyName.length ? proxyName : NSNull.null;
    }
    return proxyName.length ? proxyName : nil;
}

static UIImage *WQRawAppIconUnfiltered(NSString *bundleID)
{
    Class imageClass = UIImage.class;
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (![imageClass respondsToSelector:sel]) return nil;
    id image = nil;
    @try {
        image = ((id (*)(id, SEL, id, NSInteger, CGFloat))objc_msgSend)(imageClass, sel, bundleID, 2, 2.0);
    } @catch (NSException *exception) {
        return nil;
    }
    return [image isKindOfClass:UIImage.class] ? image : nil;
}

static NSData *WQIconFingerprint(UIImage *image)
{
    const size_t s = 12;
    uint8_t px[12 * 12 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, s, s, 8, s * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    if (image.CGImage) CGContextDrawImage(ctx, CGRectMake(0, 0, s, s), image.CGImage);
    CGContextRelease(ctx);
    return [NSData dataWithBytes:px length:sizeof(px)];
}

static BOOL WQFingerprintsMatch(NSData *a, NSData *b)
{
    if (!a.length || !b.length || a.length != b.length) return NO;
    const uint8_t *x = a.bytes, *y = b.bytes;
    unsigned long diff = 0;
    for (NSUInteger i = 0; i < a.length; i++) diff += (unsigned long)abs((int)x[i] - (int)y[i]);
    return diff / a.length < 8;
}

static BOOL WQIconFingerprintLooksBlank(NSData *fp)
{
    const uint8_t *p = fp.bytes;
    double sum = 0, squares = 0;
    NSUInteger n = 0;
    for (NSUInteger i = 0; i + 3 < fp.length; i += 4) {
        if (p[i + 3] < 200) continue;
        int r = p[i], g = p[i + 1], b = p[i + 2];
        if (MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) > 6) return NO;
        double l = 0.299 * r + 0.587 * g + 0.114 * b;
        sum += l;
        squares += l * l;
        n++;
    }
    if (n < 40) return NO;
    double mean = sum / (double)n;
    return sqrt(MAX(0.0, squares / (double)n - mean * mean)) < 16;
}

static BOOL WQIconLooksLikePlaceholder(UIImage *image)
{
    static NSMutableArray<NSData *> *placeholders;
    static NSObject *guard;
    static dispatch_once_t guardOnce;
    dispatch_once(&guardOnce, ^{
        guard = [NSObject new];
        placeholders = [NSMutableArray new];
    });
    if (!image.CGImage) return YES;
    NSData *fp = WQIconFingerprint(image);
    if (!fp) return NO;
    NSArray<NSData *> *known;
    @synchronized (guard) { known = [placeholders copy]; }
    for (NSData *placeholder in known) {
        if (WQFingerprintsMatch(fp, placeholder)) return YES;
    }
    if (known.count && !WQIconFingerprintLooksBlank(fp)) return NO;
    UIImage *mock = WQRawAppIconUnfiltered(@"cz.kolbi.wqfiles.no-such-app");
    NSData *current = mock ? WQIconFingerprint(mock) : nil;
    if (!current) return NO;
    @synchronized (guard) {
        BOOL seen = NO;
        for (NSData *placeholder in placeholders) {
            if (WQFingerprintsMatch(current, placeholder)) { seen = YES; break; }
        }
        if (!seen && placeholders.count < 8) [placeholders addObject:current];
    }
    return WQFingerprintsMatch(fp, current);
}

static UIImage *WQRawAppIcon(NSString *bundleID)
{
    UIImage *image = WQRawAppIconUnfiltered(bundleID);
    if (!image || WQIconLooksLikePlaceholder(image)) return nil;
    return image;
}

static UIImage *WQLSProxyAppIcon(NSString *bundleID)
{
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!cls || ![cls respondsToSelector:factory]) return nil;
    id proxy = nil;
    @try {
        proxy = ((id (*)(id, SEL, id))objc_msgSend)(cls, factory, bundleID);
    } @catch (NSException *exception) {
        return nil;
    }
    if (!proxy) return nil;
    SEL plain = NSSelectorFromString(@"iconDataForVariant:");
    SEL withOptions = NSSelectorFromString(@"iconDataForVariant:withOptions:");
    for (NSNumber *variant in @[@2, @1, @0]) {
        id data = nil;
        @try {
            if ([proxy respondsToSelector:plain]) {
                data = ((id (*)(id, SEL, int))objc_msgSend)(proxy, plain, variant.intValue);
            } else if ([proxy respondsToSelector:withOptions]) {
                data = ((id (*)(id, SEL, int, id))objc_msgSend)(proxy, withOptions, variant.intValue, nil);
            }
        } @catch (NSException *exception) {
            return nil;
        }
        if (![data isKindOfClass:NSData.class] || [(NSData *)data length] < 64) continue;
        UIImage *image = [UIImage imageWithData:data];
        if (image.CGImage && !WQIconLooksLikePlaceholder(image)) return image;
    }
    return nil;
}

static UIImage *WQBundleAppIcon(NSString *bundleID)
{
    NSString *path = wq_bundle_path_for_id(bundleID);
    if (!path.length) return nil;
    [[SandboxEscape shared] grantAccess:path];
    NSString *plistPath = [path stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if (![info isKindOfClass:NSDictionary.class]) {
        NSData *data = wq_read(plistPath, 512 * 1024, NULL);
        info = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    }
    if (![info isKindOfClass:NSDictionary.class]) return nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *key in @[@"CFBundleIcons", @"CFBundleIcons~ipad"]) {
        id icons = info[key];
        NSDictionary *primary = [icons isKindOfClass:NSDictionary.class] ? ((NSDictionary *)icons)[@"CFBundlePrimaryIcon"] : nil;
        if (![primary isKindOfClass:NSDictionary.class]) continue;
        id iconName = primary[@"CFBundleIconName"];
        if ([iconName isKindOfClass:NSString.class] && [(NSString *)iconName length]) [names addObject:iconName];
        id files = primary[@"CFBundleIconFiles"];
        if ([files isKindOfClass:NSArray.class]) {
            for (id file in [(NSArray *)files reverseObjectEnumerator]) {
                if ([file isKindOfClass:NSString.class] && [(NSString *)file length]) [names addObject:file];
            }
        }
    }
    id iconFile = info[@"CFBundleIconFile"];
    if ([iconFile isKindOfClass:NSString.class] && [(NSString *)iconFile length]) [names addObject:iconFile];
    [names addObjectsFromArray:@[@"AppIcon60x60", @"AppIcon"]];
    NSArray<NSString *> *suffixes = @[@"@3x.png", @"@2x.png", @"@2x~ipad.png", @"~ipad.png", @".png"];
    for (NSString *name in names) {
        NSString *base = name.stringByDeletingPathExtension;
        for (NSString *suffix in suffixes) {
            NSString *file = [path stringByAppendingPathComponent:[base stringByAppendingString:suffix]];
            UIImage *image = [UIImage imageWithContentsOfFile:file];
            if (image.CGImage) return image;
        }
    }
    return nil;
}

UIImage *wq_container_app_icon(NSString *bundleID)
{
    if (!bundleID.length) return nil;
    static NSCache<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 400;
    });
    id cached = [cache objectForKey:bundleID];
    if (cached) return cached == NSNull.null ? nil : cached;
    NSString *appID = bundleID;
    for (NSString *prefix in @[@"group.", @"systemgroup."]) {
        if ([appID hasPrefix:prefix] && appID.length > prefix.length) {
            appID = [appID substringFromIndex:prefix.length];
            break;
        }
    }
    UIImage *image = WQRawAppIcon(appID);
    if (!image) image = WQLSProxyAppIcon(appID);
    if (!image) image = WQBundleAppIcon(appID);
    if (image) {
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(80, 80)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *__unused ctx) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 80, 80) cornerRadius:18] addClip];
            [image drawInRect:CGRectMake(0, 0, 80, 80)];
        }];
    }
    [cache setObject:image ?: (id)NSNull.null forKey:bundleID];
    return image;
}
