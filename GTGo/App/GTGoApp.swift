import SwiftUI
import QuickLook
import UIKit

@main
struct GTGoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var router = AppRouter.shared
    @StateObject private var appearance = AppearanceStore.shared

    init() {
        TabFeatureFlags.migrateDefaultsIfNeeded()
        let tabBarAppearance = UITabBarAppearance()
        if #available(iOS 26.0, *) {
            // iOS 26+ 悬浮 TabBar 使用系统玻璃材质；保持透明让页面透到底边。
            tabBarAppearance.configureWithTransparentBackground()
            tabBarAppearance.backgroundEffect = nil
            tabBarAppearance.backgroundColor = .clear
            tabBarAppearance.backgroundImage = UIImage()
            tabBarAppearance.shadowColor = .clear
            UITabBar.appearance().isTranslucent = true
        } else {
            // iOS 15–18：使用完全不透明底栏，避免任何页面内容透出影响图标/文字辨识。
            // 保留 translucency 布局语义，避免 SwiftUI TabView 子页面被额外压缩出底部空白。
            tabBarAppearance.configureWithOpaqueBackground()
            tabBarAppearance.backgroundColor = .systemBackground
            UITabBar.appearance().isTranslucent = true
        }
        UITabBar.appearance().standardAppearance = tabBarAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabBarAppearance
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(router)
                .environmentObject(appearance)
                .tint(Theme.accent)
                .preferredColorScheme(appearance.mode.colorScheme)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var appearance: AppearanceStore
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var blinkModel = BlinkModel()
    @ObservedObject private var quickLaunch = QuickLaunch.shared
    @ObservedObject private var updater = AppUpdateService.shared
    @ObservedObject private var sharedInbox = SharedInboxStore.shared
    @ObservedObject private var sideload = SideloadManager.shared
    @ObservedObject private var subApps = SubAppManager.shared
    @State private var didAutoPrompt = false
    @State private var selectedTab = TabFeatureFlags.firstEnabledTag

    var body: some View {
        Group {
            if quickLaunch.isRedirecting || router.isLaunchingSubApp {
                Color(.systemBackground).ignoresSafeArea()
            } else {
                mainContent
            }
        }
        .alert("无法启动子应用", isPresented: Binding(
            get: { router.subAppLaunchError != nil },
            set: { if !$0 { router.subAppLaunchError = nil } }
        )) {
            Button("好", role: .cancel) { router.subAppLaunchError = nil }
        } message: {
            Text(router.subAppLaunchError ?? "")
        }
        .onAppear {
            if router.isLaunchingSubApp { consumePending() }
        }
        .compatOnChange(of: router.pending) { _ in
            consumePending()
        }
    }

    private var mainContent: some View {
        TabView(selection: $selectedTab) {
            ForEach(TabFeatureFlags.enabledOrderedTabs) { tab in
                tabContent(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab.tag)
            }

            CompatNavigationStack {
                SettingsDashboardView(blinkModel: blinkModel)
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(TabFeatureFlags.settingsTabTag)
        }
        .compatToolbarBackgroundHiddenTabBar()
        .id(router.relaunchToken)
        .compatOnChange(of: router.relaunchToken) { _, _ in
            selectedTab = TabFeatureFlags.firstEnabledTag
            router.path = []
            ShortcutMenuStore.apply()
        }
        .compatOnChange(of: selectedTab) { _, _ in
            ensureValidTab()
        }
        .overlay {
            BusyOverlay(isVisible: model.isBusy, text: model.busyText)
        }
        .sheet(item: $model.share) { payload in
            ShareSheet(items: payload.urls) { model.finishShare() }
                .compatSheetDetentsMediumLarge()
        }
        .sheet(item: $model.chatSelection) { payload in
            ChatFilePickerView(payload: payload)
        }
        .sheet(item: $model.info) { payload in
            FileInfoView(info: payload.info)
        }
        .quickLookPreview($model.previewURL)
        .fullScreenCover(item: $model.previewImage, onDismiss: { model.finishPreviewImage() }) { payload in
            InteractivePreviewView(payload: payload)
        }
        .sheet(isPresented: $router.showAccessSetup) {
            AccessSetupView()
        }
        .sheet(item: $sideload.installChoiceRequest) { request in
            InstallChoiceSheet(manager: sideload, subApps: subApps, request: request)
        }
        .sheet(isPresented: $router.showSubAppsSheet) {
            SubAppsSheet(manager: subApps, router: router)
        }
        .alert(item: $model.alert) { payload in
            if let actionTitle = payload.actionTitle, let action = payload.action {
                return Alert(
                    title: Text(payload.title),
                    message: Text(payload.message),
                    primaryButton: .default(Text(actionTitle), action: action),
                    secondaryButton: Alert.Button.cancel(Text("取消"), action: { payload.onCancel?() })
                )
            }
            return Alert(
                title: Text(payload.title),
                message: Text(payload.message),
                dismissButton: .default(Text("好"))
            )
        }
        .alert("发现新版本 v\(updater.updatePrompt?.version ?? "")", isPresented: Binding(
            get: { updater.updatePrompt != nil },
            set: { if !$0 { updater.updatePrompt = nil } }
        )) {
            Button("立即安装") {
                if let prompt = updater.updatePrompt {
                    if let url = prompt.url, !url.isEmpty { updater.install(ipaURLString: url) }
                }
                updater.updatePrompt = nil
            }
            Button("不再提醒") {
                if let prompt = updater.updatePrompt { updater.mute(prompt.version) }
                updater.updatePrompt = nil
            }
            Button("稍后", role: .cancel) { updater.updatePrompt = nil }
        } message: {
            Text(UpdateNoteView.alertText(updater.updatePrompt?.note ?? ""))
        }
        .onAppear {
            appearance.apply()
            ShortcutMenuStore.apply()
            GTGuestWindowManager.shared().restoreWindowsIfNeeded()
            promptAccessIfNeeded()
            let sharedDefaults = UserDefaults(suiteName: SharedInboxFiles.appGroupIdentifiers.first ?? SharedInboxConstants.appGroupID)
            if let raw = UserDefaults.standard.string(forKey: "GTGuestPendingDeepLink")
                ?? sharedDefaults?.string(forKey: "GTGuestPendingDeepLink") {
                UserDefaults.standard.removeObject(forKey: "GTGuestPendingDeepLink")
                sharedDefaults?.removeObject(forKey: "GTGuestPendingDeepLink")
                if let url = URL(string: raw) {
                    handleOpenURL(url)
                }
            }
            consumePending()
            updater.autoCheckOnLaunch()
            subApps.publishShareTargets()
            processSharedInboxIfNeeded()
            Task { await SideloadManager.shared.handleForeground() }
            #if DEBUG
            if let path = ProcessInfo.processInfo.environment["GT_IMPORT_COOKIE_FILE"], !path.isEmpty {
                WeChatSessionSync.shared.importCookies(fromFile: URL(fileURLWithPath: path))
            }
            if ProcessInfo.processInfo.environment["GT_SHOW_SHARED_FILES"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    router.showSharedFiles = true
                }
            }
            if ProcessInfo.processInfo.environment["GT_SHOW_INSTALL_CHOICE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    SideloadManager.shared.debugShowInstallChoice()
                }
            }
            if ProcessInfo.processInfo.environment["GT_SHOW_SUBAPPS_SHEET"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    router.openSubAppsList()
                }
            }
            if let raw = ProcessInfo.processInfo.environment["GT_DEBUG_OPEN_URL"], !raw.isEmpty,
               let url = URL(string: raw) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9.0) {
                    router.handleExternalURL(url)
                }
            }
            if ProcessInfo.processInfo.environment["GT_SHOW_INSTALL_METHOD_SHEET"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let first = SideloadManager.shared.library.first {
                        SideloadManager.shared.requestInstallChoice(for: [first.id])
                    }
                }
            }
            if let path = ProcessInfo.processInfo.environment["GT_SUBAPP_INSTALL_PATH"], !path.isEmpty {
                Task {
                    let ok = await SubAppManager.shared.install(ipaURL: URL(fileURLWithPath: path))
                    NSLog("[GT_SUBAPP] debug install %@: %@", ok ? "ok" : "fail", SubAppManager.shared.errorMessage ?? "")
                    if ProcessInfo.processInfo.environment["GT_SUBAPP_AUTO_LAUNCH"] != nil,
                       let app = SubAppManager.shared.apps.first {
                        let mode: SubAppLaunchMode = ProcessInfo.processInfo.environment["GT_SUBAPP_AUTO_LAUNCH_MODE"] == "window" ? .window : .fullscreen
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            NSLog("[GT_SUBAPP] debug auto launch %@ mode=%@", app.bundleIdentifier, mode.rawValue)
                            Task { await SubAppManager.shared.launch(app, mode: mode) }
                        }
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            router.openSubAppsList()
                        }
                    }
                }
            }
            applyDebugRouteIfNeeded()
            #endif
        }
        .compatOnChange(of: appearance.mode) { _, _ in
            appearance.apply()
        }
        .compatOnChange(of: model.isResolved) { _ in
            promptAccessIfNeeded()
            if model.isResolved, router.pending != nil { consumePending() }
        }
        .compatOnChange(of: router.navigateToSettingsTab) { _, _ in
            if router.navigateToSettingsTab {
                router.navigateToSettingsTab = false
                selectedTab = TabFeatureFlags.settingsTabTag
            }
        }
        .compatOnChange(of: model.previewURL) { newValue in
            if newValue == nil { model.finishPreview() }
        }
        .compatOnChange(of: scenePhase) { phase in
            if phase == .active {
                appearance.apply()
                ShortcutMenuStore.apply()
                GTGuestWindowManager.shared().restoreWindowsIfNeeded()
                AppUpdateService.shared.handleForegroundAfterInstallIfNeeded()
                blinkModel.consumeDeferredFieldworkJumpIfNeeded()
                consumePending()
                processSharedInboxIfNeeded()
                Task { await SideloadManager.shared.handleForeground() }
            } else if phase == .background {
                SideloadManager.shared.handleBackground()
            }
        }
        .onOpenURL { url in
            router.handleExternalURL(url)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("GTGuestDockShowAppListNotification"))) { _ in
            openSideloadForcingPresentation()
        }
        .compatOnChange(of: router.externalURL) { _, newValue in
            guard let url = newValue else { return }
            router.externalURL = nil
            handleOpenURL(url)
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .files:
            CompatRouteNavigationStack(path: $router.path) {
                HomeView()
            } destination: { route in
                routeDestination(route)
            }
        case .attendance:
            HCMWebViewPage()
        case .location:
            CompatNavigationStack {
                MapScreen()
                    .environmentObject(blinkModel)
                    .compatOnChange(of: scenePhase) { phase in
                        if phase == .active { blinkModel.refresh() }
                    }
            }
        case .sideload:
            CompatNavigationStack {
                SideloadHomeView()
            }
        }
    }

    @ViewBuilder
    private func routeDestination(_ route: Route) -> some View {
        switch route {
        case .browser(let url): BrowserView(url: url)
        case .deviceFiles: DeviceFilesRootView()
        case .titledBrowser(let url, let title): BrowserView(url: url, titleOverride: title)
        case .browserHighlight(let url, let targetID): BrowserView(url: url, highlightID: targetID)
        case .deviceSearch(let query): DeviceSearchView(query: query)
        case .search: SearchView()
        case .favorites: FavoritesView()
        case .attachments(let kind): AllAttachmentsView(kind: kind)
        case .imageGallery: ImageGalleryView()
        case .storage: StorageOverviewView()
        case .accounts: AccountFilesView()
        case .recentlyDeleted: RecentlyDeletedView()
        }
    }

    private func ensureValidTab() {
        if selectedTab == TabFeatureFlags.settingsTabTag { return }
        if !TabFeatureFlags.isEnabled(tag: selectedTab) {
            selectedTab = TabFeatureFlags.firstEnabledTag
        }
    }

    private func switchToTab(_ tab: AppTab) {
        if tab.isEnabled() {
            selectedTab = tab.tag
#if DEBUG
            NSLog("[GT_PENDING] switchToTab %d", tab.tag)
#endif
        }
    }

    private func handleOpenURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        guard scheme == "gtgo" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        switch action {
        case "latestchat":
            switchToTab(.files); router.path = []; model.shareLatestChat()
        case "latestprocess":
            switchToTab(.files); router.path = []; model.shareLatestProcess()
        case "search":
            switchToTab(.files); router.path = [.search]
        case "favorites":
            switchToTab(.files); router.path = [.favorites]
        case "browse":
            switchToTab(.files); openBrowse()
        case "web":
            router.enqueue(.openHCMPage(.home))
        case "attendance":
            switchToTab(.attendance)
        case "location", "cellular":
            switchToTab(.location)
        case "pairingfile":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let raw = deepLinkQueryValue(items, keys: ["data", "pairing"]),
               let data = PairingService.decodePairingBase64(raw) {
                _ = blinkModel.pairing.acceptSideStorePairingData(data)
                AppRouter.shared.goToDevicePairing()
                return
            }
            let wantsExport = deepLinkQueryValue(items, keys: ["callback", "x-success", "x-error", "type", "kind", "format"]) != nil
                || deepLinkQueryValue(items, keys: ["action"])?.lowercased() == "export"
            if wantsExport {
                handlePairingExport(url)
                return
            }
            blinkModel.pairing.notePairingLinkError("SideStore 配对无效，请重试。")
            AppRouter.shared.goToDevicePairing()
        case "exportpairing", "pairingexport", "getpairing", "pairing":
            handlePairingExport(url)
        case "settings", "appsettings", "app-settings", "app_settings":
            if urlRequestsPermissionPanel(url) {
                selectedTab = TabFeatureFlags.settingsTabTag
                router.pendingPermissionSheet = true
                return
            }
            if action == "settings" {
                selectedTab = TabFeatureFlags.settingsTabTag
                return
            }
            PermissionSettingsRouter.open()
            return
        case "sideload":
            router.enqueue(.sideload)
        case "install", "installipa":
            switchToTab(.sideload)
            router.enqueue(.sideload)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let link = deepLinkQueryValue(items, keys: ["url", "link", "ipa"]) else { return }
            let installType = deepLinkInstallType(items)
            let bundleID = deepLinkQueryValue(items, keys: ["bundleId", "bundle-id", "bundle", "bid", "appId", "package", "包名"])
            Task { @MainActor in
                let before = Set(SideloadManager.shared.library.map(\.id))
                if let message = await SideloadManager.shared.importIPAFromLink(link, autoInstall: false) {
                    SideloadManager.shared.errorMessage = message
                    return
                }
                guard let added = SideloadManager.shared.library.first(where: { !before.contains($0.id) }) else {
                    SideloadManager.shared.errorMessage = "已下载，但未找到 IPA 书库条目。"
                    return
                }
                switch installType {
                case .subApp:
                    let ok = await SubAppManager.shared.install(itemIDs: [added.id],
                                                                duplicateMode: .overwrite,
                                                                bundleIdentifierOverride: bundleID)
                    if !ok {
                        let message = SubAppManager.shared.errorMessage ?? "安装子应用失败。"
                        SubAppManager.shared.errorMessage = nil
                        SideloadManager.shared.errorMessage = message
                    }
                case .independent:
                    SideloadManager.shared.scheduleAutoInstall(for: [added.id],
                                                                bundleIDOverride: bundleID,
                                                                forceBundleIDConfirmation: bundleID == nil)
                case nil:
                    SideloadManager.shared.requestInstallChoice(for: [added.id],
                                                                bundleIDOverride: bundleID,
                                                                forceBundleIDConfirmation: bundleID == nil)
                }
            }
        case "applist":
            router.enqueue(.openAppList)
        case "subapps", "subapp", "runsubapp", "run-subapp":
            if let target = AppRouter.subAppLaunchTarget(from: url) {
                if target.mode == .fullscreen {
                    router.beginSubAppLaunch()
                }
                router.enqueue(.launchSubApp(bundleID: target.bundleID, mode: target.mode))
            } else {
                switchToTab(.sideload)
                router.enqueue(.openSubApps)
            }
        case "shared":
            processSharedInboxIfNeeded()
        case "renew", "renewall", "renewsideload":
            switchToTab(.sideload)
            let queryKeys = ["bundleId", "bundleID", "bundle", "appId", "appID", "id"]
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let queryTarget = queryKeys.compactMap { key in
                components?.queryItems?.first(where: { $0.name == key })?.value
            }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            let pathTarget = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let target = queryTarget ?? (pathTarget.isEmpty ? nil : pathTarget)
            router.enqueue(.renewSideload(bundleID: target))
        case "selffieldwork", "fieldwork", "mobilesignin":
            router.enqueue(.openHCMPage(.mobileSignIn))
        default:
            break
        }
    }

    private enum DeepLinkInstallType {
        case independent
        case subApp
    }

    private func deepLinkNormalizedQueryKey(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    private func deepLinkQueryValue(_ items: [URLQueryItem], keys: [String]) -> String? {
        for key in keys {
            let target = deepLinkNormalizedQueryKey(key)
            if let raw = items.first(where: { deepLinkNormalizedQueryKey($0.name) == target })?.value {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    private func deepLinkInstallType(_ items: [URLQueryItem]) -> DeepLinkInstallType? {
        guard let raw = deepLinkQueryValue(items, keys: ["type", "installType", "mode", "target", "kind", "安装类型"]) else {
            return nil
        }
        let value = deepLinkNormalizedQueryKey(raw)
        if ["subapp", "sub", "子应用", "子"].contains(value) { return .subApp }
        if ["independent", "standalone", "app", "独立应用", "独立"].contains(value) { return .independent }
        return nil
    }

    private func deepLinkPairingExportKind(_ items: [URLQueryItem]) -> PairingExportKind {
        guard let raw = deepLinkQueryValue(items, keys: ["type", "kind", "format", "pairingType", "pairing-type"]) else {
            return .all
        }
        let value = deepLinkNormalizedQueryKey(raw)
        if ["classic", "lockdown", "classicpairing", "经典", "经典配对"].contains(value) {
            return .classic
        }
        if ["rp", "rppairing", "remote", "remotepairing", "远程", "远程配对", "rp配对"].contains(value) {
            return .remote
        }
        return .all
    }

    private func deepLinkAppendingQueryItems(_ items: [URLQueryItem], to url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var query = components.percentEncodedQuery ?? ""
        for item in items {
            let name = item.name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? item.name
            let value = (item.value ?? "").addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
            query += (query.isEmpty ? "" : "&") + "\(name)=\(value)"
        }
        components.percentEncodedQuery = query
        return components.url
    }

    private func openPairingCallback(_ target: URL,
                                     selection: PairingExportKind,
                                     errorMessage: String?) {
        UIApplication.shared.open(target, options: [:]) { success in
            Task { @MainActor in
                if success { return }
                if SubAppManager.shared.deliverCallbackURL(target) { return }
                if let errorMessage {
                    model.alert = AlertPayload(title: "导出配对失败", message: errorMessage)
                } else if let fileURL = try? PairingStore.writeExportFile(for: selection) {
                    model.share = SharePayload(urls: [fileURL])
                } else {
                    model.alert = AlertPayload(title: "导出配对失败", message: "无法打开回调应用，也无法生成配对文件。")
                }
            }
        }
    }

    private func handlePairingExport(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let selection = deepLinkPairingExportKind(items)
        let callbackRaw = deepLinkQueryValue(items, keys: ["x-success", "xsuccess", "callback", "callbackUrl", "callback-url", "return", "returnUrl", "return-url", "redirect", "redirectUrl"])
        let errorCallbackRaw = deepLinkQueryValue(items, keys: ["x-error", "xerror", "errorCallback", "errorCallbackUrl"])
        do {
            let data = try PairingStore.exportData(for: selection)
            if let callbackRaw, let callback = URL(string: callbackRaw),
               let target = deepLinkAppendingQueryItems([
                    URLQueryItem(name: "data", value: data.base64EncodedString()),
                    URLQueryItem(name: "type", value: selection.rawValue),
                    URLQueryItem(name: "filename", value: selection.fileName)
               ], to: callback) {
                openPairingCallback(target, selection: selection, errorMessage: nil)
                return
            }
            let fileURL = try PairingStore.writeExportFile(for: selection)
            model.share = SharePayload(urls: [fileURL])
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let errorCallbackRaw, let callback = URL(string: errorCallbackRaw),
               let target = deepLinkAppendingQueryItems([
                    URLQueryItem(name: "error", value: "pairing_export_failed"),
                    URLQueryItem(name: "message", value: message)
               ], to: callback) {
                openPairingCallback(target, selection: selection, errorMessage: message)
                return
            }
            if let callbackRaw, let callback = URL(string: callbackRaw),
               let target = deepLinkAppendingQueryItems([
                    URLQueryItem(name: "error", value: message),
                    URLQueryItem(name: "error-message", value: message)
               ], to: callback) {
                openPairingCallback(target, selection: selection, errorMessage: message)
                return
            }
            model.alert = AlertPayload(title: "导出配对失败", message: message)
        }
    }

    private func urlRequestsPermissionPanel(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        if path.contains("permission") { return true }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for item in items {
            let key = item.name.lowercased()
            let value = (item.value ?? "").lowercased()
            if ["permission", "permissions"].contains(key) {
                return !["0", "false", "no", "off"].contains(value)
            }
            if ["panel", "sheet", "tab", "section", "view"].contains(key) {
                if value.contains("permission") || value == "1" || value == "true" || value == "yes" {
                    return true
                }
            }
        }
        return false
    }

    private func promptAccessIfNeeded() {
        guard !didAutoPrompt else { return }
        guard model.isResolved, model.mode == .unavailable else { return }
        didAutoPrompt = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            router.showAccessSetup = true
        }
    }

    private func consumePending() {
        guard let pending = router.pending else { return }
        // 位置类动作不依赖文件访问：冷启动时即使沙箱访问尚未解析也立即执行
        if !model.isResolved {
            switch pending {
            case .openHCMPage, .simulateLocation, .renewSideload, .openSubApps, .openAppList, .launchSubApp:
                break
            default:
                return
            }
        }
        router.pending = nil
#if DEBUG
        NSLog("[GT_PENDING] consume %@", String(describing: pending))
#endif
        switch pending {
        case .latestChat:
            switchToTab(.files); router.path = []; model.shareLatestChat()
        case .latestProcess:
            switchToTab(.files); router.path = []; model.shareLatestProcess()
        case .latestMedia:
            switchToTab(.files); router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.previewLatestMedia() }
        case .search:
            switchToTab(.files); router.path = [.search]
        case .favorites:
            switchToTab(.files); router.path = [.favorites]
        case .browse:
            switchToTab(.files); openBrowse()
        case .searchQuery(let query):
            switchToTab(.files)
            router.pendingSearchQuery = query
            router.path = [.search]
        case .openHCMPage(let page):
            openInAppPage(page)
        case .simulateLocation(let latitude, let longitude, let name, let placeName):
            switchToTab(.location)
            Task {
                let ok = await blinkModel.performLocationSimulation(latitude: latitude, longitude: longitude, name: name, placeName: placeName)
                if !ok { switchToTab(.location) }
            }
        case .renewSideload(let bundleID):
            switchToTab(.sideload)
            Task {
                if let bundleID, !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    _ = await SideloadManager.shared.renew(appID: bundleID, silent: false)
                } else {
                    _ = await SideloadManager.shared.renewAll(force: true, silent: false)
                }
            }
        case .sideload:
            openSideloadForcingPresentation()
        case .sharedFiles:
            switchToTab(.files)
            router.showSharedFiles = true
        case .openSubApps:
            openSubAppsListForcingPresentation()
        case .openAppList:
            openSideloadForcingPresentation()
        case .launchSubApp(let bundleID, let mode):
            startSubAppFromPending(bundleID: bundleID, mode: mode)
        }
    }

    /// 深链 / 快捷指令直接启动子应用：不切 Tab、不弹出子应用面板，独占模式用空白遮罩直达 guest。
    private func startSubAppFromPending(bundleID: String, mode: SubAppLaunchMode) {
        router.showAccessSetup = false
        router.showSharedFiles = false
        router.showSubAppsSheet = false
        sideload.installChoiceRequest = nil
        model.share = nil
        model.chatSelection = nil
        model.info = nil
        model.previewURL = nil
        model.previewImage = nil
        if mode == .fullscreen {
            router.beginSubAppLaunch()
        }
        Task { @MainActor in
            await subApps.launch(bundleID: bundleID, mode: mode)
            if let error = subApps.errorMessage, !error.isEmpty {
                subApps.errorMessage = nil
                if mode == .fullscreen {
                    router.endSubAppLaunch(error: error)
                } else {
                    router.subAppLaunchError = error
                }
            } else if mode == .window {
                router.endSubAppLaunch()
            }
        }
    }

    /// 处理系统分享扩展写入收件箱的文件：
    /// - 分享面板选择了子应用：把文件转交到子应用 Inbox 并自动启动该子应用；
    /// - 选择了本体（或未指定目标）：展示确认框列出将执行的操作，确认后再导入。
    /// 快捷菜单「应用列表」：无论当前处于哪个 Tab 或正在展示其他弹层，都强制打开子应用列表抽屉。
    private func openSideloadForcingPresentation() {
        GTGuestWindowManager.shared().minimizeAllWindows()
        model.share = nil
        model.chatSelection = nil
        model.info = nil
        model.previewURL = nil
        model.previewImage = nil
        router.showAccessSetup = false
        router.showSharedFiles = false
        sideload.installChoiceRequest = nil
        router.showSubAppsSheet = false
        if !AppTab.sideload.isEnabled() {
            AppTab.sideload.setEnabled(true)
            router.relaunch()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                switchToTab(.sideload)
            }
        } else {
            switchToTab(.sideload)
        }
    }

    private func openSubAppsListForcingPresentation() {
        openSideloadForcingPresentation()
        if !AppTab.sideload.isEnabled() {
            AppTab.sideload.setEnabled(true)
            router.relaunch()
        }
        DispatchQueue.main.async {
            router.showSubAppsSheet = true
        }
    }

    private func processSharedInboxIfNeeded() {
        guard !sharedInbox.isProcessing else { return }
        Task {
            if let target = sharedInbox.pendingSubAppTarget() {
                if let targetID = target.targetBundleID,
                   !targetID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let app = SubAppManager.shared.app(bundleID: targetID) {
                    let delivery = await sharedInbox.deliverPendingFiles(to: app)
                    if delivery.files.isEmpty {
                        if let message = delivery.outcome.message, !message.isEmpty {
                            model.alert = AlertPayload(title: "分享到子应用", message: message)
                        }
                        return
                    }
                    if let message = delivery.outcome.message, !message.isEmpty {
                        subApps.statusMessage = message
                    }
                    let launchURL = delivery.files.first?.absoluteString
                    router.beginSubAppLaunch()
                    await SubAppManager.shared.launch(app, mode: .fullscreen, launchURL: launchURL)
                    if let error = SubAppManager.shared.errorMessage, !error.isEmpty {
                        SubAppManager.shared.errorMessage = nil
                        router.endSubAppLaunch(error: error)
                    }
                    return
                }
                // 目标子应用不存在或目标为本体：清除目标记录并继续本体确认流程。
                sharedInbox.clearPendingTarget()
            }
            let preparation = await sharedInbox.preparePending()
            if preparation.count == 0 {
                if sharedInbox.isProcessing {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    processSharedInboxIfNeeded()
                }
                return
            }
            guard let message = preparation.message else { return }
            model.alert = AlertPayload(
                title: "确认导入分享文件？",
                message: message,
                actionTitle: "确认导入",
                action: {
                    Task {
                        let outcome = await sharedInbox.confirmPending()
                        if outcome.requestedInstallChoice {
                            if let result = outcome.message, !result.isEmpty {
                                sideload.statusMessage = result
                            }
                        } else if let result = outcome.message, !result.isEmpty {
                            model.alert = AlertPayload(title: "导入完成", message: result)
                        }
                    }
                },
                onCancel: { sharedInbox.discardPending() }
            )
        }
    }

    private func openInAppPage(_ page: HCMPage) {
        guard AppTab.attendance.isEnabled() else { return }
        UserDefaults.standard.set("page:\(page.rawValue)", forKey: HCMWebViewPage.openRequestKey)
        NotificationCenter.default.post(
            name: .hcmWebNavigate,
            object: nil,
            userInfo: ["url": page.url.absoluteString]
        )
        switchToTab(.attendance)
    }

    private func openBrowse() {
        switchToTab(.files)
        router.path = [.deviceFiles]
    }

    #if DEBUG
    private func applyDebugRouteIfNeeded() {
        guard let screen = ProcessInfo.processInfo.environment["GT_DEMO_SCREEN"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            switch screen {
            case "browser":
                if let root = model.rootURL { router.path = [.browser(root)] }
            case "deviceFiles":
                router.path = [.deviceFiles]
            case "browserSearch":
                if let root = model.rootURL { router.path = [.browser(root), .search] }
            case "search": router.path = [.search]
            case "favorites": router.path = [.favorites]
            case "attachments": router.path = [.attachments(.chat)]
            case "gallery": router.path = [.imageGallery]
            case "storage": router.path = [.storage]
            case "accounts": router.path = [.accounts]
            case "recentlyDeleted": router.path = [.recentlyDeleted]
            case "settings": selectedTab = TabFeatureFlags.settingsTabTag
            case "access": router.showAccessSetup = true
            case "info":
                if let resource = model.resourceURL { model.showInfo(forURL: resource) }
            case "latestChat": model.shareLatestChat()
            case "latestMedia": model.previewLatestMedia()
            case "quicklook":
                if let resource = model.resourceURL {
                    let pdf = resource.appendingPathComponent("root.pdf")
                    if let entry = try? FileEntry(url: pdf) { model.preview(entry) }
                }
            case "attendance", "hcmWeb": selectedTab = AppTab.attendance.tag
            case "blinkLocation": selectedTab = AppTab.location.tag
            case "sideload": selectedTab = AppTab.sideload.tag
            default: break
            }
        }
    }
    #endif
}
