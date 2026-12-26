#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 分享扩展内通过私有 LaunchServices 打开宿主 App，绕过系统对 extensionContext.open 的限制。
@interface GTShareLauncher : NSObject

+ (NSString *)hostBundleIdentifier;

+ (void)openHostAppWithURL:(NSURL *)url completion:(nullable void (^)(BOOL success))completion;

@end

NS_ASSUME_NONNULL_END
