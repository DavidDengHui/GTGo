//
//  WQCompat.h
//  GTGo
//
//  Minimal compatibility layer for the WQ Files LaunchServices reader
//  (WQ Files, GPL-3.0-or-later). Provides the small set of wq_* helpers
//  that the LaunchServices parser calls, backed by GTGo's existing hotd0g
//  / SandboxEscape channel instead of WQ Files' full WQAccess implementation.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#define WQ_DEFINE_LOCK(name) \
    static id name(void) { \
        static id lock; \
        static dispatch_once_t once; \
        dispatch_once(&once, ^{ lock = [NSObject new]; }); \
        return lock; \
    }

#define WQVerbatim(...) (__VA_ARGS__)
#define WQLocalized(...) (__VA_ARGS__)

void wq_log(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
BOOL wq_worse_query_available(void);
BOOL wq_stat(NSString *path, struct stat *st);
NSData *_Nullable wq_read(NSString *path, NSUInteger maxBytes, NSString *_Nullable *_Nullable errorText);
NSArray<NSString *> *_Nullable wq_list(NSString *dir, NSString *_Nullable *_Nullable errorText);
NSArray<NSString *> *_Nullable wq_enumerate(NSString *dir, int64_t maxInode,
                                             id _Nullable cancellation,
                                             void (^ _Nullable progress)(int64_t done, int64_t total, NSUInteger fraction));

/// Guarded LaunchServices private API lookup for app channel/version metadata.
/// Returns localizedName, shortVersionString, bundleVersion, signerIdentity,
/// applicationType, profileValidated, entitlements, etc. when available.
NSDictionary<NSString *, id> *_Nullable gt_ls_proxy_info(NSString *bundleID);

NS_ASSUME_NONNULL_END
