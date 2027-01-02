import Foundation
import Combine

enum AttachmentKind: Hashable {
    case chat
    case resource
}

enum Route: Hashable {
    case browser(URL)
    case deviceFiles
    case titledBrowser(URL, String)
    case browserHighlight(URL, String)
    case deviceSearch(String)
    case search
    case favorites
    case attachments(AttachmentKind)
    case imageGallery
    case storage
    case accounts
    case recentlyDeleted
}

enum PendingAction: Equatable {
    case latestChat
    case latestProcess
    case latestMedia
    case search
    case favorites
    case browse
    case searchQuery(String)
    case openHCMPage(HCMPage)
    case simulateLocation(latitude: Double?, longitude: Double?, name: String?, placeName: String?)
    case renewSideload(bundleID: String?)
    case sideload
    case sharedFiles
    case openSubApps
    case openAppList
    case launchSubApp(bundleID: String, mode: SubAppLaunchMode)
}

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var path: [Route] = []
    @Published var showAccessSetup = false
    @Published var showDevicePairing = false
    @Published var showSharedFiles = false
    @Published var showSubAppsSheet = false
    @Published var isLaunchingSubApp = false
    @Published var subAppLaunchError: String?
    @Published var pending: PendingAction?
    @Published var pendingSearchQuery: String?
    @Published var externalURL: URL?
    @Published var navigateToSettingsTab = false
    /// 从位置页跳转设置 Tab 时，进一步推入位置设置页。
    @Published var pendingSettingsTab: AppTab?
    /// 深链要求打开设置页后直接弹出权限抽屉面板。
    @Published var pendingPermissionSheet = false
    private var lastExternal: (url: URL, at: Date)?

    private var launchResetWorkItem: DispatchWorkItem?

    /// Deep-link 入口（onOpenURL 与 SceneDelegate 双通道共用），1.5 秒内同 URL 去重。
    func handleExternalURL(_ url: URL) {
        let now = Date()
        if let last = lastExternal, last.url == url, now.timeIntervalSince(last.at) < 1.5 { return }
        lastExternal = (url, now)
        if let target = Self.subAppLaunchTarget(from: url) {
            if target.mode == .fullscreen {
                beginSubAppLaunch()
            }
            pending = .launchSubApp(bundleID: target.bundleID, mode: target.mode)
            return
        }
        externalURL = url
    }

    /// 解析 gtgo://subapp?bundle-id=...&mode=... 深链；无目标 Bundle ID 时返回 nil（进入列表）。
    nonisolated static func subAppLaunchTarget(from url: URL) -> (bundleID: String, mode: SubAppLaunchMode)? {
        guard url.scheme?.lowercased() == "gtgo",
              ["subapps", "subapp", "runsubapp", "run-subapp"].contains((url.host ?? "").lowercased()) else {
            return nil
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryKeys = ["bundle-id", "bundleId", "bundleID", "bundle", "id"]
        let queryTarget = queryKeys.compactMap { key in
            components?.queryItems?.first(where: { $0.name.lowercased() == key.lowercased() })?.value
        }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let reservedPaths: Set<String> = ["open", "launch", "run", "list", ""]
        let pathTarget = reservedPaths.contains(rawPath.lowercased()) ? nil : rawPath
        let bundleID = (queryTarget ?? pathTarget ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return nil }
        let rawMode = components?.queryItems?.first(where: { $0.name.lowercased() == "mode" })?.value
        return (bundleID, SubAppLaunchMode.parse(rawMode))
    }

    /// 全屏启动前立即用空白遮罩盖住宿主界面，避免准备/重启期间闪现旧页面或子应用面板。
    func beginSubAppLaunch() {
        subAppLaunchError = nil
        isLaunchingSubApp = true
        launchResetWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isLaunchingSubApp else { return }
            self.isLaunchingSubApp = false
            self.subAppLaunchError = "启动子应用超时，请重试。"
        }
        launchResetWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: item)
    }

    func endSubAppLaunch(error: String? = nil) {
        launchResetWorkItem?.cancel()
        launchResetWorkItem = nil
        isLaunchingSubApp = false
        if let error, !error.isEmpty {
            subAppLaunchError = error
        }
    }
    @Published var relaunchToken = 0

    func enqueue(_ action: PendingAction) {
        pending = action
    }

    func goToLocationSettings() {
        pendingSettingsTab = .location
        navigateToSettingsTab = true
    }

    func goToDevicePairing() {
        navigateToSettingsTab = true
        showDevicePairing = true
    }

    func openSubAppsList() {
        showSubAppsSheet = true
    }


    /// Soft relaunch: rebuilds the entire tab tree in place (no process kill,
    /// works inside LiveContainer where exit(0) would kill the host).
    func relaunch() {
        relaunchToken += 1
    }
}
