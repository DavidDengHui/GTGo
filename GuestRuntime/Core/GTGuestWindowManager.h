#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 宿主侧的小窗口子应用管理：为已准备好的子应用启动 GTLiveProcess 扩展，
/// 在 GT Go 界面之上浮动显示可拖动/缩放/最大化的应用窗口。
@interface GTGuestWindowManager : NSObject

+ (instancetype)shared;

- (BOOL)hasActiveWindowForContainer:(NSString *)containerFolderName;

/// Whether any guest window is open now or persisted from a previous session
/// and waiting to be restored (the background keep-alive guard reads this).
- (BOOL)hasOpenWindows;

/// Reopens persisted guest windows after the host launches or comes back to the
/// foreground (for example after iOS ended a guest process while locked).
- (void)restoreWindowsIfNeeded;

/// 关闭指定子应用窗口并终止其运行进程（按数据容器目录名标识）。
- (void)closeWindowForContainer:(NSString *)containerFolderName;

/// 启动或激活小窗口。completion 在主线程回调；失败时返回错误。
- (void)launchGuestWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath
                        completion:(void (^)(NSError * _Nullable error))completion;

/// 启动或激活小窗并可选传递启动 URL（如子应用回调）。
- (void)launchGuestWithDisplayName:(NSString *)displayName
                  bundleFolderName:(NSString *)bundleFolderName
               containerFolderName:(NSString *)containerFolderName
                          homePath:(NSString *)homePath
                         launchURL:(nullable NSString *)launchURL
                        completion:(void (^)(NSError * _Nullable error))completion;

/// 向已运行的小窗子应用转发 URL；没有活动窗口返回 NO。
- (BOOL)openURL:(NSString *)urlString forContainer:(NSString *)containerFolderName;

- (void)closeAllWindows;

/// 最小化所有正在运行的小窗子应用（用于「应用列表」快捷操作与 Dock 我的应用）。
- (void)minimizeAllWindows;

@end

NS_ASSUME_NONNULL_END
