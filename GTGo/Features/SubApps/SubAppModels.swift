import Foundation

/// 子应用启动方式：独占模式（全屏）或窗口模式（小窗口）。
enum SubAppLaunchMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case fullscreen
    case window

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullscreen: return "独占模式"
        case .window: return "窗口模式"
        }
    }

    var menuTitle: String {
        switch self {
        case .fullscreen: return "独占模式启动"
        case .window: return "窗口模式启动"
        }
    }

    var symbol: String {
        switch self {
        case .fullscreen: return "viewfinder"
        case .window: return "rectangle.on.rectangle"
        }
    }

    var deepLinkValue: String {
        switch self {
        case .fullscreen: return "fullscreen"
        case .window: return "window"
        }
    }

    static func parse(_ raw: String?) -> SubAppLaunchMode {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "fullscreen", "full", "exclusive", "独占", "独占模式", "全屏":
            return .fullscreen
        case "window", "small", "smallwindow", "floating", "窗口", "窗口模式", "小窗口", "小窗":
            return .window
        default:
            return SubAppPreferences.defaultLaunchMode
        }
    }
}

/// 子应用重复安装时的处理方式。
enum SubAppDuplicateMode: Sendable {
    /// 覆盖安装（更新）：沿用原记录与数据容器。
    case overwrite
    /// 全新安装：生成新 Bundle ID 与独立数据容器，可与原版本共存。
    case fresh
}

/// 已安装的子应用。安装时保留 IPA 内原始 Bundle ID，不经过 Apple ID 重签，也不占用 App ID 名额。
struct SubAppRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var bundleIdentifier: String
    var name: String
    var version: String
    var build: String
    var executableName: String
    /// 位于 SubApps/Applications 下的 .app 目录名。
    var bundleFolderName: String
    /// 位于 SubApps/Data/Application 下的数据容器目录名（UUID）。
    var dataFolderName: String
    var installedAt: Date
    var lastLaunchedAt: Date?
    var sizeBytes: Int64
    var iconRelativePath: String?
    var originalIPAFileName: String?
    var sourceItemID: UUID?
    /// 伪装 dyld 报告的 SDK 版本为子应用构建时的版本；nil 表示默认关闭（与最新 LiveContainer 一致）。
    var spoofSDKVersion: Bool?
    /// 从 dyld 镜像列表隐藏宿主与注入的 TweakLoader；nil 表示默认开启（用于规避注入检测）。
    var hideInjection: Bool?
    /// 对应 LiveContainer 的「使用宿主 Bundle ID」：用进程签名权限中的 Bundle ID 覆盖主 Bundle；
    /// nil 表示默认关闭。
    var useHostBundleId: Bool?
    /// 对应 LiveContainer 的「不注入 TweakLoader」：不在主 Mach-O 写入加载命令，
    /// 改为运行时由引导代码 dlopen；nil 表示默认关闭。
    var noTweakLoaderInject: Bool?
    /// 防正版检测：伪装子应用 Info.plist 的 CFBundleIdentifier（追加表情后缀）并按该包名重签；
    /// nil 表示默认开启，兼容番茄小说等应用对官方包名/自签名环境的检测。
    var antiDetection: Bool?

    var bundlePathComponent: String { bundleFolderName }
    var containerPathComponent: String { dataFolderName }

    var isSDKVersionSpoofEnabled: Bool { spoofSDKVersion ?? false }
    var isHideInjectionEnabled: Bool { hideInjection ?? true }
    var isUseHostBundleIdEnabled: Bool { useHostBundleId ?? false }
    var isTweakLoaderInjectionDisabled: Bool { noTweakLoaderInject ?? false }
    var isAntiDetectionEnabled: Bool { antiDetection ?? true }

    /// 正版检测兼容：沿用证书侧载实测可绕过「当前版本不安全」的包名表情后缀方案。
    static let antiDetectionBundleIDSuffix = "😡😡😡😡😡"
    var effectiveLaunchBundleIdentifier: String {
        guard isAntiDetectionEnabled, !isUseHostBundleIdEnabled else { return bundleIdentifier }
        if bundleIdentifier.hasSuffix(Self.antiDetectionBundleIDSuffix) { return bundleIdentifier }
        return bundleIdentifier + Self.antiDetectionBundleIDSuffix
    }

    var versionDisplay: String {
        build.isEmpty || build == version ? version : "\(version) (\(build))"
    }
}

/// 直接启动请求（深链、快捷指令或列表点击）。
struct SubAppLaunchRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let bundleID: String
    let mode: SubAppLaunchMode
}

struct SubAppInstallChoiceRequest: Identifiable, Sendable {
    let id = UUID()
    let itemIDs: [UUID]
    let bundleIDOverride: String?
    let forceBundleIDConfirmation: Bool

    init(itemIDs: [UUID], bundleIDOverride: String? = nil, forceBundleIDConfirmation: Bool = false) {
        self.itemIDs = itemIDs
        self.bundleIDOverride = bundleIDOverride
        self.forceBundleIDConfirmation = forceBundleIDConfirmation
    }
}


/// 子应用默认启动方式偏好（默认窗口模式）。
enum SubAppPreferences {
    static let defaultLaunchModeKey = "sideload.subAppDefaultLaunchMode"

    static var defaultLaunchMode: SubAppLaunchMode {
        get {
            let raw = UserDefaults.standard.string(forKey: defaultLaunchModeKey) ?? ""
            return SubAppLaunchMode(rawValue: raw) ?? .window
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultLaunchModeKey)
        }
    }
}
