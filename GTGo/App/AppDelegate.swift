import UIKit
import SwiftUI

/// 长按「快捷人资」的无感直达：启动瞬间置空根视图并立即唤起广铁通，
/// 避免先渲染 GTGo 界面再切换的闪烁。系统机制上快捷操作必须经宿主启动，
/// 这里把可见时间压到最短。
final class QuickLaunch: ObservableObject {
    static let shared = QuickLaunch()
    @Published var isRedirecting = false
    private var lastAttempt = Date.distantPast

    func begin() {
        let now = Date()
        guard now.timeIntervalSince(lastAttempt) > 0.8 else { return }
        lastAttempt = now
        let mode = UserDefaults.standard.string(forKey: "punch.mode") ?? "deeplink"
        if let page = HCMPage.fromQuickMode(mode) {
            Task { @MainActor in AppRouter.shared.enqueue(.openHCMPage(page)) }
            return
        }
        guard EmobileDeepLinks.openSaved() else { return }
        isRedirecting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.isRedirecting = false
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem,
           Self.action(for: item) == .quickAttendance {
            QuickLaunch.shared.begin()
        }
        CrashReporter.install()
        GTBackgroundKeepAlive.installHostGuard()
        SideloadNotificationCenter.shared.configure()
        SideloadRenewScheduler.register()
        ShortcutMenuStore.apply()
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            Self.handle(item)
        }
        return true
    }

    /// 场景化 App 里长按快捷菜单的热启动回调走 SceneDelegate；这里提供
    /// 自定义场景代理，否则系统不会把快捷项交给冷启动以外的任何入口。
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration",
                                                 sessionRole: connectingSceneSession.role)
        configuration.delegateClass = GTSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(Self.handle(shortcutItem))
    }

    private static func action(for item: UIApplicationShortcutItem) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0.shortcutType == item.type }
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let action = action(for: item) else {
            return false
        }
        if let pending = action.toPendingAction() {
            Task { @MainActor in
                AppRouter.shared.enqueue(pending)
            }
        } else {
            handleTabShortcut(action)
        }
        return true
    }

    private static func handleTabShortcut(_ action: ShortcutAction) {
        let path: String
        switch action {
        case .web: path = "web"
        case .quickAttendance:
            QuickLaunch.shared.begin()
            return
        case .location: path = "location"
        default: return
        }
        guard let url = URL(string: "gtgo://\(path)") else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
    }
}

/// SwiftUI 场景下接管长按快捷菜单的热启动动作（App 在后台/前台时点击）。
final class GTSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(AppDelegate.handle(shortcutItem))
    }

    /// 冷启动快捷项与冷启动 URL 都经场景连接选项下发（与 launchOptions 去重由 QuickLaunch 门控）。
    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {
            _ = AppDelegate.handle(item)
        }
        for context in connectionOptions.urlContexts {
            let url = context.url
            Task { @MainActor in
                AppRouter.shared.handleExternalURL(url)
            }
        }
#if DEBUG
        // 模拟器自测：用环境变量模拟冷启动快捷项，走与真实连接选项完全相同的处理入口
        if let raw = ProcessInfo.processInfo.environment["GT_DEMO_SHORTCUT"], !raw.isEmpty {
            let item = UIApplicationShortcutItem(type: "com.ddh.GTGo.action.\(raw)", localizedTitle: raw)
            _ = AppDelegate.handle(item)
        }
#endif
    }

    /// 自定义场景代理后补充 URL 转发；与 SwiftUI onOpenURL 在路由层去重。
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            let url = context.url
            Task { @MainActor in
                AppRouter.shared.handleExternalURL(url)
            }
        }
    }
}
