import AppIntents
import UniformTypeIdentifiers

@available(iOS 16.0, *)
struct ShareLatestChatIntent: AppIntent {
    static var title: LocalizedStringResource = "分享最新聊天文件"
    static var description = IntentDescription("定位广铁通 2.0 最新的聊天文件夹，并直接弹出系统分享面板。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestChat)
        return .result()
    }
}

@available(iOS 16.0, *)
struct ShareLatestProcessIntent: AppIntent {
    static var title: LocalizedStringResource = "分享最新流程附件"
    static var description = IntentDescription("定位广铁通 2.0 Documents/Resource 根目录中的最新文件，并直接弹出系统分享面板。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestProcess)
        return .result()
    }
}

@available(iOS 16.0, *)
struct PreviewLatestMediaIntent: AppIntent {
    static var title: LocalizedStringResource = "查看最新图片媒体"
    static var description = IntentDescription("在整个相册（图片与视频）中定位最新媒体，并在应用内预览。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.latestMedia)
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenBrowserIntent: AppIntent {
    static var title: LocalizedStringResource = "浏览广铁通目录"
    static var description = IntentDescription("打开广铁通 2.0 的文件浏览器。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.browse)
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "广铁通搜索"
    static var description = IntentDescription("在广铁通 2.0 的资源目录与聊天文件缓存中搜索文件。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.search)
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenFavoritesIntent: AppIntent {
    static var title: LocalizedStringResource = "我的收藏"
    static var description = IntentDescription("打开收藏的文件和文件夹。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.favorites)
        return .result()
    }
}

@available(iOS 16.0, *)
struct SearchFilesIntent: AppIntent {
    static var title: LocalizedStringResource = "广铁通搜索关键词"
    static var description = IntentDescription("传入关键词，打开 App 并直接开始搜索文件。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "关键词")
    var query: String

    init() {}

    init(query: String) {
        self.query = query
    }

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.searchQuery(query))
        return .result()
    }
}

@available(iOS 16.0, *)
struct SelfFieldworkIntent: AppIntent {
    static var title: LocalizedStringResource = "移动签到"
    static var description = IntentDescription("打开本 App 的移动签到页面。")
    static var openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.openHCMPage(.mobileSignIn))
        return .result()
    }
}

@available(iOS 16.0, *)
struct StartLocationSimulationIntent: AppIntent {
    static var title: LocalizedStringResource = "位置模拟"
    static var description = IntentDescription("传入经纬度或地点名称，打开 App 并立即开始位置模拟。经纬度与地点名称一次只能设置一组；地点名称取地图搜索的第一个结果。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "纬度", description: "例如 23.1291；与经度成组填写")
    var latitude: Double?

    @Parameter(title: "经度", description: "例如 113.2644；与纬度成组填写")
    var longitude: Double?

    @Parameter(title: "显示名称", description: "可选，仅作为该坐标的备注名")
    var name: String?

    @Parameter(title: "地点名称", description: "取地图搜索的第一个结果；与经纬度只能二选一")
    var placeName: String?

    init() {}

    init(latitude: Double? = nil, longitude: Double? = nil, name: String? = nil, placeName: String? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
        self.placeName = placeName
    }

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.simulateLocation(latitude: latitude, longitude: longitude, name: name, placeName: placeName))
        return .result()
    }
}

@available(iOS 16.0, *)
struct RenewSideloadedAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "续签侧载应用"
    static var description = IntentDescription("打开侧载并续签侧载应用（IPA 书库与本机已安装应用，直接使用本地应用副本重签，无需重新提供安装包）；填写应用 ID（Bundle ID）时只续签该应用。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "应用 ID", description: "可选，例如 com.example.app；留空续签全部")
    var bundleID: String?

    init() {}

    init(bundleID: String? = nil) {
        self.bundleID = bundleID
    }

    func perform() async throws -> some IntentResult {
        let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        await AppRouter.shared.enqueue(.renewSideload(bundleID: trimmed.isEmpty ? nil : trimmed))
        return .result()
    }
}

@available(iOS 16.0, *)
enum SubAppModeIntent: String, AppEnum {
    case fullscreen
    case window

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "启动方式")
    static var caseDisplayRepresentations: [SubAppModeIntent: DisplayRepresentation] = [
        .fullscreen: DisplayRepresentation(title: "独占模式", subtitle: "全屏独占运行"),
        .window: DisplayRepresentation(title: "窗口模式", subtitle: "悬浮窗口运行")
    ]

    var launchMode: SubAppLaunchMode {
        switch self {
        case .fullscreen: return .fullscreen
        case .window: return .window
        }
    }
}

@available(iOS 16.0, *)
struct OpenSubAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "打开子应用列表"
    static var description = IntentDescription("直接打开 GT Go 的子应用列表，可启动已安装的子应用。")
    static var openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        await AppRouter.shared.enqueue(.openAppList)
        return .result()
    }
}

@available(iOS 16.0, *)
struct LaunchSubAppIntent: AppIntent {
    static var title: LocalizedStringResource = "启动子应用"
    static var description = IntentDescription("启动指定 Bundle ID 的子应用，可指定独占模式或窗口模式。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "子应用 Bundle ID", description: "例如 com.example.app")
    var bundleID: String

    @Parameter(title: "启动方式", description: "独占模式为全屏独占运行，窗口模式为小窗悬浮运行")
    var mode: SubAppModeIntent

    init() {}

    init(bundleID: String, mode: SubAppModeIntent = .fullscreen) {
        self.bundleID = bundleID
        self.mode = mode
    }

    func perform() async throws -> some IntentResult {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetMode = mode.launchMode
        await AppRouter.shared.enqueue(.launchSubApp(bundleID: id, mode: targetMode))
        return .result()
    }
}

@available(iOS 16.0, *)
struct InstallIPAIntent: AppIntent {
    static var title: LocalizedStringResource = "安装 IPA"
    static var description = IntentDescription("输入 http(s) IPA 链接，或传入 .ipa 文件，导入 IPA 书库并弹出独立应用/子应用安装方式选择。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "IPA 网址", description: "可选，直接填写 .ipa 的 http(s) 下载链接")
    var url: URL?

    @Parameter(title: "IPA 文件", description: "可选，从分享面板、文件选择器或快捷指令变量传入 .ipa 文件")
    var file: IntentFile?

    init() {}

    init(url: URL? = nil, file: IntentFile? = nil) {
        self.url = url
        self.file = file
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let rawURL = url?.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard file != nil || !rawURL.isEmpty else {
            throw InstallIPAIntentError.missingInput
        }

        AppRouter.shared.enqueue(.sideload)
        try? await Task.sleep(nanoseconds: 300_000_000)

        let manager = SideloadManager.shared
        let idsBefore = Set(manager.library.map(\.id))
        var importedFileURL: URL?

        if let file {
            let originalName = file.filename.isEmpty ? "input.ipa" : file.filename
            let safeName = URL(fileURLWithPath: originalName).lastPathComponent
            guard safeName.lowercased().hasSuffix(".ipa") else {
                throw InstallIPAIntentError.notIPA
            }
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("Intent-\(UUID().uuidString)-\(safeName)")
            do {
                try file.data.write(to: tempURL, options: .atomic)
            } catch {
                throw InstallIPAIntentError.failed("无法读取 IPA 文件：\(error.localizedDescription)")
            }
            importedFileURL = tempURL
            defer { try? FileManager.default.removeItem(at: tempURL) }
            let ok = await manager.importIPA(from: tempURL, autoInstall: false)
            guard ok else {
                throw InstallIPAIntentError.failed(manager.errorMessage ?? "IPA 导入失败。")
            }
        } else {
            if let error = await manager.importIPAFromLink(rawURL, autoInstall: false) {
                throw InstallIPAIntentError.failed(error)
            }
        }

        guard let added = manager.library.first(where: { !idsBefore.contains($0.id) }) else {
            throw InstallIPAIntentError.failed("IPA 已导入但未找到对应书库条目。")
        }
        manager.requestInstallChoice(for: [added.id])
        return .result(dialog: "已导入 \(added.name)，请在 GT Go 中选择安装方式。")
    }
}

enum InstallIPAIntentError: LocalizedError {
    case missingInput
    case notIPA
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .missingInput: return "请填写 IPA 网址或传入 .ipa 文件。"
        case .notIPA: return "传入的文件不是 .ipa 安装包。"
        case .failed(let message): return message
        }
    }
}

@available(iOS 16.0, *)
struct GTGoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShareLatestChatIntent(),
            phrases: [
                "用\(.applicationName)分享最新聊天文件",
                "让\(.applicationName)分享最新聊天文件",
            ],
            shortTitle: "最新聊天文件",
            systemImageName: "bubble.left.and.bubble.right.fill"
        )
        AppShortcut(
            intent: ShareLatestProcessIntent(),
            phrases: [
                "用\(.applicationName)分享最新流程附件",
                "让\(.applicationName)分享最新流程附件",
            ],
            shortTitle: "最新流程附件",
            systemImageName: "doc.text.fill"
        )
        AppShortcut(
            intent: PreviewLatestMediaIntent(),
            phrases: [
                "用\(.applicationName)获取最新图片媒体",
                "让\(.applicationName)打开最新图片媒体",
            ],
            shortTitle: "最新图片媒体",
            systemImageName: "photo.stack"
        )
        AppShortcut(
            intent: OpenSearchIntent(),
            phrases: [
                "用\(.applicationName)搜索文件",
                "在\(.applicationName)中搜索文件",
            ],
            shortTitle: "广铁通搜索",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: SearchFilesIntent(),
            phrases: [
                "用\(.applicationName)搜索关键词",
                "用\(.applicationName)查文件关键词",
            ],
            shortTitle: "搜索关键词",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: SelfFieldworkIntent(),
            phrases: [
                "用\(.applicationName)移动签到",
                "让\(.applicationName)开始移动签到",
            ],
            shortTitle: "移动签到",
            systemImageName: "figure.walk"
        )
        AppShortcut(
            intent: StartLocationSimulationIntent(),
            phrases: [
                "用\(.applicationName)模拟位置",
                "用\(.applicationName)传送到坐标",
            ],
            shortTitle: "位置模拟",
            systemImageName: "location.fill"
        )
        AppShortcut(
            intent: RenewSideloadedAppsIntent(),
            phrases: [
                "用\(.applicationName)续签应用",
                "让\(.applicationName)一键续签",
            ],
            shortTitle: "一键续签",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: OpenSubAppsIntent(),
            phrases: [
                "用\(.applicationName)打开子应用",
                "打开\(.applicationName)子应用列表",
            ],
            shortTitle: "子应用列表",
            systemImageName: "shippingbox.fill"
        )
        AppShortcut(
            intent: LaunchSubAppIntent(),
            phrases: [
                "用\(.applicationName)启动子应用",
                "让\(.applicationName)运行子应用",
            ],
            shortTitle: "启动子应用",
            systemImageName: "play.square.stack.fill"
        )
    }
}
