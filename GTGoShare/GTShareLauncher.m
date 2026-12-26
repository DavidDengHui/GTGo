#import "GTShareLauncher.h"
#import <objc/message.h>
#import <objc/runtime.h>

@implementation GTShareLauncher

+ (NSString *)hostBundleIdentifier {
    NSURL *hostURL = [[[NSBundle mainBundle].bundleURL URLByDeletingLastPathComponent] URLByDeletingLastPathComponent];
    NSBundle *host = hostURL ? [NSBundle bundleWithURL:hostURL] : nil;
    NSString *hostID = host.bundleIdentifier;
    if (hostID.length > 0 && ![hostID isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
        return hostID;
    }
    NSString *extensionID = NSBundle.mainBundle.bundleIdentifier;
    if (extensionID.length == 0) return @"com.ddh.GTGo";
    return [extensionID stringByDeletingPathExtension];
}

+ (id)defaultWorkspace {
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) return nil;
    SEL selector = sel_registerName("defaultWorkspace");
    if (![workspaceClass respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)((id)workspaceClass, selector);
}

+ (BOOL)openWithWorkspaceURL:(NSURL *)url bundleID:(NSString *)bundleID {
    Class configClass = NSClassFromString(@"_LSOpenConfiguration");
    id workspace = [self defaultWorkspace];
    if (!workspace || !configClass || bundleID.length == 0) return NO;

    id config = ((id (*)(id, SEL))objc_msgSend)((id)configClass, sel_registerName("alloc"));
    config = ((id (*)(id, SEL))objc_msgSend)(config, sel_registerName("init"));
    if (!config) return NO;

    SEL setOptionsSelector = sel_registerName("setFrontBoardOptions:");
    if ([config respondsToSelector:setOptionsSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(config, setOptionsSelector, @{
            @"__PayloadURL": url
        });
    }

    SEL openSelector = sel_registerName("openApplicationWithBundleIdentifier:usingConfiguration:completionHandler:");
    if (![workspace respondsToSelector:openSelector]) return NO;

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(workspace, openSelector, bundleID, config, ^(BOOL ok, NSError *error) {
        success = ok;
        dispatch_semaphore_signal(semaphore);
    });
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)));
    return success;
}

+ (BOOL)openURLWithWorkspace:(NSURL *)url {
    id workspace = [self defaultWorkspace];
    if (!workspace) return NO;
    SEL openSelector = sel_registerName("openURL:");
    if (![workspace respondsToSelector:openSelector]) return NO;
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, openSelector, url);
}

+ (void)openHostAppWithURL:(NSURL *)url completion:(void (^)(BOOL))completion {
    NSString *bundleID = [self hostBundleIdentifier];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL success = [self openWithWorkspaceURL:url bundleID:bundleID];
        if (!success) {
            success = [self openURLWithWorkspace:url];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(success);
        });
    });
}

@end
