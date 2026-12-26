import Foundation
import Combine

enum AttachmentKind: Hashable {
    case chat
    case resource
}

enum Route: Hashable {
    case browser(URL)
    case browserHighlight(URL, String)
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
    @Published var pendingSubAppLaunch: SubAppLaunchRequest?
    @Published var pending: PendingAction?
    @Published var pendingSearchQuery: String?
    @Published var externalURL: URL?
    @Published var navigateToSettingsTab = false
    /// 从位置页跳转设置 Tab 时，进一步推入位置设置页。
    @Published var pendingSettingsTab: AppTab?
    private var lastExternal: (url: URL, at: Date)?

    /// Deep-link 入口（onOpenURL 与 SceneDelegate 双通道共用），1.5 秒内同 URL 去重。
    func handleExternalURL(_ url: URL) {
        let now = Date()
        if let last = lastExternal, last.url == url, now.timeIntervalSince(last.at) < 1.5 { return }
        lastExternal = (url, now)
        externalURL = url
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

    func requestSubAppLaunch(bundleID: String, mode: SubAppLaunchMode) {
        pendingSubAppLaunch = SubAppLaunchRequest(bundleID: bundleID, mode: mode)
        showSubAppsSheet = true
    }

    /// Soft relaunch: rebuilds the entire tab tree in place (no process kill,
    /// works inside LiveContainer where exit(0) would kill the host).
    func relaunch() {
        relaunchToken += 1
    }
}
