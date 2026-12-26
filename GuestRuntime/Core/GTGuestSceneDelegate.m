#import <UIKit/UIKit.h>

/// 为缺少场景清单的旧式子应用提供最小 UISceneDelegate：
/// 将 AppDelegate 自建的 window 挂到场景上，避免注入场景清单后出现黑屏。
@interface GTGuestSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation GTGuestSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    UIWindow *delegateWindow = nil;
    id<UIApplicationDelegate> appDelegate = UIApplication.sharedApplication.delegate;
    if ([appDelegate respondsToSelector:@selector(window)]) {
        delegateWindow = [appDelegate performSelector:@selector(window)];
    }
    if (!delegateWindow) {
        delegateWindow = [[UIWindow alloc] initWithWindowScene:windowScene];
        if ([appDelegate respondsToSelector:@selector(setWindow:)]) {
            [appDelegate performSelector:@selector(setWindow:) withObject:delegateWindow];
        }
    } else if (delegateWindow.windowScene != windowScene) {
        delegateWindow.windowScene = windowScene;
    }
    self.window = delegateWindow;
    [self.window makeKeyAndVisible];
    if (!self.window.rootViewController && appDelegate) {
        id window = self.window;
        (void)window;
    }
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    id<UIApplicationDelegate> appDelegate = UIApplication.sharedApplication.delegate;
    if ([appDelegate respondsToSelector:@selector(applicationDidBecomeActive:)]) {
        [appDelegate applicationDidBecomeActive:UIApplication.sharedApplication];
    }
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    id<UIApplicationDelegate> appDelegate = UIApplication.sharedApplication.delegate;
    if ([appDelegate respondsToSelector:@selector(applicationWillEnterForeground:)]) {
        [appDelegate applicationWillEnterForeground:UIApplication.sharedApplication];
    }
}

@end
