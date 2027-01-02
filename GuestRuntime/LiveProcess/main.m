#import <dlfcn.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import "utils.h"
#import "Tweaks.h"
#import "LCSharedUtils.h"
#import "GTBackgroundKeepAlive.h"

extern int LiveContainerMain(int argc, char *argv[]);

@interface LiveProcessHandler : NSObject <NSExtensionRequestHandling>
+ (NSExtensionContext *)extensionContext;
+ (NSDictionary *)retrievedAppInfo;
@end

@implementation LiveProcessHandler
static NSExtensionContext *extensionContextInstance;
static NSDictionary *retrievedAppInfoInstance;

+ (NSExtensionContext *)extensionContext {
    return extensionContextInstance;
}

+ (NSDictionary *)retrievedAppInfo {
    return retrievedAppInfoInstance;
}

- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    extensionContextInstance = context;
    id item = context.inputItems.firstObject;
    if ([item isKindOfClass:NSExtensionItem.class]) {
        retrievedAppInfoInstance = ((NSExtensionItem *)item).userInfo;
    }
    // Return control to LiveProcessMain.
    CFRunLoopStop(CFRunLoopGetMain());
}
@end

static NSArray<NSURL *> *resolvedBookmarkedURLs;
static char **_envp, **_apple = NULL;

static int LiveProcessMain(int argc, char *argv[]) {
    CFRunLoopRun();
    NSDictionary *appInfo = LiveProcessHandler.retrievedAppInfo;
    if (![appInfo isKindOfClass:NSDictionary.class]) {
        NSLog(@"[GTLiveProcess] missing launch configuration");
        return 1;
    }
    NSLog(@"[GTLiveProcess] configuration: %@", appInfo);
    [GTBackgroundKeepAlive installExtensionGuard];

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSArray *bookmarks = appInfo[@"bookmarks"];
    if ([bookmarks isKindOfClass:NSArray.class]) {
        for (NSData *bookmark in bookmarks) {
            if (![bookmark isKindOfClass:NSData.class]) continue;
            BOOL stale = NO;
            NSError *error = nil;
            NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
                                                   options:0
                                             relativeToURL:nil
                                       bookmarkDataIsStale:&stale
                                                     error:&error];
            if (url && [url startAccessingSecurityScopedResource]) {
                [urls addObject:url];
            } else {
                NSLog(@"[GTLiveProcess] bookmark resolve failed: %@", error ?: url);
            }
        }
    }
    resolvedBookmarkedURLs = urls.copy;

    setenv("LP_HOME_PATH", getenv("HOME"), 1);
    NSString *overrideHomePath = appInfo[@"lcHomePath"];
    if ([overrideHomePath isKindOfClass:NSString.class] && overrideHomePath.length) {
        setenv("LC_HOME_PATH", overrideHomePath.fileSystemRepresentation, 1);
    }

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if ([appInfo[@"hostUrlScheme"] isKindOfClass:NSString.class]) {
        [ud setObject:appInfo[@"hostUrlScheme"] forKey:@"hostUrlScheme"];
    }
    if ([appInfo[@"selected"] isKindOfClass:NSString.class]) {
        [ud setObject:appInfo[@"selected"] forKey:@"selected"];
    }
    if ([appInfo[@"selectedContainer"] isKindOfClass:NSString.class]) {
        [ud setObject:appInfo[@"selectedContainer"] forKey:@"selectedContainer"];
    }
    if ([appInfo[@"launchAppUrlScheme"] isKindOfClass:NSString.class]) {
        [ud setObject:appInfo[@"launchAppUrlScheme"] forKey:@"launchAppUrlScheme"];
    }
    if ([appInfo[@"certificatePassword"] isKindOfClass:NSString.class]) {
        [ud setObject:appInfo[@"certificatePassword"] forKey:@"LCCertificatePassword"];
    }
    return LiveContainerMain(argc, argv);
}

// Fake UIApplicationMain called by _xpc_objc_uimain (xpc_main) after NSExtensionMain loads UIKit.
__attribute__((visibility("default")))
int UIApplicationMain(int argc, char *argv[], NSString *principalClassName, NSString *delegateClassName) {
    return LiveProcessMain(argc, argv);
}

static void *(*orig_dlopen)(void *dyldApiInstancePtr, const char *path, int mode);
static void *hook_dlopen(void *dyldApiInstancePtr, const char *path, int mode) {
    const char *UIKitFrameworkPath = "/System/Library/Frameworks/UIKit.framework/UIKit";
    if (path && !strncmp(path, UIKitFrameworkPath, strlen(UIKitFrameworkPath))) {
        // Restore original dlopen, then keep UIKit usage inside the extension.
        performHookDyldApi("dlopen", 2, (void **)&orig_dlopen, orig_dlopen);
        return RTLD_MAIN_ONLY;
    } else {
        return orig_dlopen(dyldApiInstancePtr, path, mode);
    }
}

// NSExtensionMain loads UIKit and calls UIApplicationMain; redirect it to our guest entry.
int NSExtensionMain(int argc, char *argv[], char *envp[], char *apple[]) {
    _envp = envp;
    _apple = apple;
    performHookDyldApi("dlopen", 2, (void **)&orig_dlopen, hook_dlopen);
    int (*orig_NSExtensionMain)(int argc, char *argv[]) = dlsym(RTLD_NEXT, "NSExtensionMain");
    if (!orig_NSExtensionMain) {
        NSLog(@"[GTLiveProcess] NSExtensionMain symbol not found");
        return 1;
    }
    return orig_NSExtensionMain(argc, argv);
}
