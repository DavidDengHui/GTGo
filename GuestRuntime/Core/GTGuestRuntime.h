#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 宿主（GT Go）侧子应用运行桥接：准备/签名子应用、写入待启动状态并重启进入 guest，
/// 以及提供 LiveProcess 扩展需要的宿主侧辅助方法。
@interface GTGuestRuntime : NSObject

/// 当前进程是否是 LiveProcess 扩展（不是宿主）。
+ (BOOL)isLiveProcessHostContext;

/// 初始化宿主运行时的 LC 全局变量（HOME 路径/URL Scheme/App Group 等）。
+ (void)prepareHostEnvironmentWithHomePath:(NSString *)homePath;

/// 子应用多窗口扩展（GTLiveProcess.appex）的 Bundle ID。
+ (nullable NSString *)liveProcessBundleIdentifier;

/// 写入待启动信息并触发宿主重启进入全屏子应用。
+ (void)relaunchIntoGuestWithBundleName:(NSString *)bundleName
                     containerFolderName:(NSString *)containerFolderName
                               homePath:(NSString *)homePath
                              launchURL:(nullable NSString *)launchURL;

/// 写入证书密码标记，让 guest 进程内的 LCBootstrap 认为已处于 JITLess 证书模式。
+ (void)setGuestCertificatePassword:(NSString *)password;

/// 给子应用打 TweakLoader 注入补丁并（如提供证书）签名。
/// certificateData + privateKeyData 为证书 DER 与私钥 DER（直接创建 SecIdentity）；
/// 仅提供 certificateData + password 时按 PKCS#12 导入。
/// completion 始终在主线程回调。
+ (void)prepareGuestBundleAtPath:(NSString *)bundlePath
                 certificateData:(nullable NSData *)certificateData
                  privateKeyData:(nullable NSData *)privateKeyData
                        password:(nullable NSString *)password
                      completion:(void (^)(BOOL success, NSString * _Nullable error))completion;

/// 清理上次 guest 启动残留状态并取出最后错误（可选显示给用户）。
+ (nullable NSString *)consumeLastGuestError;

@end

NS_ASSUME_NONNULL_END
