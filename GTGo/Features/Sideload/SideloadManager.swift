import Foundation
import UIKit
import SwiftUI
import BackgroundTasks
import UserNotifications
import SideSign

enum SideloadSchedule: String, CaseIterable, Identifiable, Sendable {
    case off
    case daily
    case every3Days
    case weekly
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .daily: return "每天"
        case .every3Days: return "每 3 天"
        case .weekly: return "每周"
        case .custom: return "自定义"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .off: return 0
        case .daily: return 24 * 3600
        case .every3Days: return 3 * 24 * 3600
        case .weekly: return 7 * 24 * 3600
        case .custom: return 0
        }
    }

    static var current: SideloadSchedule {
        let raw = UserDefaults.standard.string(forKey: SideloadSettingsKeys.schedule) ?? ""
        return SideloadSchedule(rawValue: raw) ?? .daily
    }
}

enum SideloadSettingsKeys {
    static let notificationsEnabled = "sideload.notificationsEnabled"
    static let autoRenewEnabled = "sideload.autoRenewEnabled"
    static let renewLeadDays = "sideload.renewLeadDays"
    static let schedule = "sideload.schedule"
    static let lastScheduledRun = "sideload.lastScheduledRun"
    static let lastAutoRenewSkipSignature = "sideload.lastAutoRenewSkipSignature"
    static let anisetteMode = "sideload.anisetteMode"
    static let anisetteManualServer = "sideload.anisetteManualServer"
    static let anisetteCustomServer = "sideload.anisetteCustomServer"
    static let customIntervalValue = "sideload.customIntervalValue"
    static let customIntervalUnit = "sideload.customIntervalUnit"
    static let customWindowEnabled = "sideload.customWindowEnabled"
    static let customWindowStart = "sideload.customWindowStart"
    static let customWindowEnd = "sideload.customWindowEnd"
    static let confirmBundleIDOnInstall = "sideload.confirmBundleIDOnInstall"
    static let installedAppManagementEnabled = "sideload.installedAppManagementEnabled"
    static let windowCornerRadiusEnabled = "sideload.windowCornerRadiusEnabled"
}

enum SideloadScheduleConfig {
    static func interval(defaults: UserDefaults = .standard) -> TimeInterval {
        let schedule = SideloadSchedule.current
        if schedule == .custom {
            let value = max(1, defaults.integer(forKey: SideloadSettingsKeys.customIntervalValue) == 0
                            ? 12 : defaults.integer(forKey: SideloadSettingsKeys.customIntervalValue))
            let unit = SideloadIntervalUnit(rawValue: defaults.string(forKey: SideloadSettingsKeys.customIntervalUnit) ?? "") ?? .hours
            return TimeInterval(value) * unit.seconds
        }
        return schedule.interval
    }

    static func window(defaults: UserDefaults = .standard) -> SideloadClockWindow {
        let enabled = defaults.object(forKey: SideloadSettingsKeys.customWindowEnabled) as? Bool ?? true
        let start = defaults.object(forKey: SideloadSettingsKeys.customWindowStart) as? Int ?? 120
        let end = defaults.object(forKey: SideloadSettingsKeys.customWindowEnd) as? Int ?? 360
        return SideloadClockWindow(enabled: enabled,
                                   startMinutes: min(max(start, 0), 1439),
                                   endMinutes: min(max(end, 0), 1439))
    }
}

struct SideloadTwoFactorChallenge: Identifiable {
    let id = UUID()
    let request: TwoFactorRequest
}

@MainActor
final class SideloadManager: ObservableObject {
    static let shared = SideloadManager()

    @Published private(set) var accounts: [SideloadAccount] = []
    @Published private(set) var localCertificates: [SideloadCertificateInfo] = []
    @Published private(set) var activeAccountID: UUID?
    @Published private(set) var bundleOwners: [String: String] = [:]
    @Published private(set) var library: [SideloadedIPA] = []
    @Published private(set) var renewalLogs: [SideloadRenewalLogEntry] = SideloadStore.loadRenewalLogs()
    @Published private(set) var sources: [SideloadSource] = []
    @Published private(set) var sourceFeeds: [UUID: AltStoreFeed] = [:]
    @Published private(set) var sourceLoadingIDs: Set<UUID> = []
    @Published private(set) var sourceErrors: [UUID: String] = [:]
    @Published private(set) var installedApps: [InstalledDeviceApp] = []
    @Published private(set) var installedAppsCacheStale = false
    @Published private(set) var installedAppsScanning = false
    @Published private(set) var installedAppsProgress: Double = 0
    @Published private(set) var installedAppsStatus = ""
    @Published private(set) var installedAppsLastScannedAt: Date?
    @Published private(set) var appCacheItems: [AppCacheItem] = []
    @Published private(set) var appCacheScanning = false
    @Published private(set) var appCacheCleaning = false
    @Published private(set) var appCacheProgress: Double = 0
    @Published private(set) var appCacheStatus = ""
    @Published private(set) var accountApps: [SideloadAccountApp] = []
    @Published private(set) var isLoadingAccountApps = false
    @Published private(set) var isBusy = false
    @Published private(set) var awaitingUserConfirmation = false
    @Published private(set) var activeInstallItemID: UUID?
    @Published private(set) var activeRenewBundleID: String?
    @Published var busyText: String?
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var deviceMessage: String = ""
    @Published var twoFactorChallenge: SideloadTwoFactorChallenge?
    @Published var installChoiceRequest: SubAppInstallChoiceRequest?

    @Published var notificationsEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.notificationsEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != notificationsEnabled else { return }
            defaults.set(notificationsEnabled, forKey: SideloadSettingsKeys.notificationsEnabled)
            if notificationsEnabled {
                requestNotificationPermissionIfNeeded()
                rescheduleNotifications()
            } else {
                cancelExpiryNotifications()
            }
        }
    }

    @Published var installedAppManagementEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.installedAppManagementEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != installedAppManagementEnabled else { return }
            defaults.set(installedAppManagementEnabled, forKey: SideloadSettingsKeys.installedAppManagementEnabled)
            if !installedAppManagementEnabled {
                activeInstalledAppsScanID = nil
                installedAppsScanning = false
                installedAppsStatus = ""
                installedAppsProgress = 0
                installedApps = SideloadStore.loadManagedSideloadAppsCache() ?? []
                deviceMessage = ""
                externalIconBundleCache.removeAll()
                externalIconLookupAttempted.removeAll()
                installedIconCache.removeAll()
                Task { await refreshManagedSideloadAppsFast() }
            } else if installedApps.isEmpty {
                Task { await refreshInstalledApps() }
            }
        }
    }

    @Published var autoRenewEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.autoRenewEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != autoRenewEnabled else { return }
            defaults.set(autoRenewEnabled, forKey: SideloadSettingsKeys.autoRenewEnabled)
            refreshHourlyAutoRenewScheduler()
        }
    }

    @Published var renewLeadDays: Int = UserDefaults.standard.object(forKey: SideloadSettingsKeys.renewLeadDays) as? Int ?? 1 {
        didSet {
            guard oldValue != renewLeadDays else { return }
            defaults.set(renewLeadDays, forKey: SideloadSettingsKeys.renewLeadDays)
        }
    }

    @Published var scheduledRenewal: SideloadSchedule = SideloadSchedule.current {
        didSet {
            guard oldValue != scheduledRenewal else { return }
            defaults.set(scheduledRenewal.rawValue, forKey: SideloadSettingsKeys.schedule)
            refreshHourlyAutoRenewScheduler()
        }
    }

    @Published var customIntervalValue: Int = {
        let value = UserDefaults.standard.integer(forKey: SideloadSettingsKeys.customIntervalValue)
        return value > 0 ? value : 12
    }() {
        didSet {
            guard oldValue != customIntervalValue else { return }
            defaults.set(customIntervalValue, forKey: SideloadSettingsKeys.customIntervalValue)
            SideloadRenewScheduler.scheduleIfNeeded()
        }
    }

    @Published var customIntervalUnit: SideloadIntervalUnit = SideloadIntervalUnit(rawValue: UserDefaults.standard.string(forKey: SideloadSettingsKeys.customIntervalUnit) ?? "") ?? .hours {
        didSet {
            guard oldValue != customIntervalUnit else { return }
            defaults.set(customIntervalUnit.rawValue, forKey: SideloadSettingsKeys.customIntervalUnit)
            SideloadRenewScheduler.scheduleIfNeeded()
        }
    }

    @Published var customWindowEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.customWindowEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != customWindowEnabled else { return }
            defaults.set(customWindowEnabled, forKey: SideloadSettingsKeys.customWindowEnabled)
            SideloadRenewScheduler.scheduleIfNeeded()
        }
    }

    @Published var customWindowStartMinutes: Int = UserDefaults.standard.object(forKey: SideloadSettingsKeys.customWindowStart) as? Int ?? 120 {
        didSet {
            guard oldValue != customWindowStartMinutes else { return }
            defaults.set(customWindowStartMinutes, forKey: SideloadSettingsKeys.customWindowStart)
            SideloadRenewScheduler.scheduleIfNeeded()
        }
    }

    @Published var customWindowEndMinutes: Int = UserDefaults.standard.object(forKey: SideloadSettingsKeys.customWindowEnd) as? Int ?? 360 {
        didSet {
            guard oldValue != customWindowEndMinutes else { return }
            defaults.set(customWindowEndMinutes, forKey: SideloadSettingsKeys.customWindowEnd)
            SideloadRenewScheduler.scheduleIfNeeded()
        }
    }

    @Published var anisetteMode: SideloadAnisetteMode = SideloadAnisetteMode(rawValue: UserDefaults.standard.string(forKey: SideloadSettingsKeys.anisetteMode) ?? "") ?? .automatic {
        didSet {
            guard oldValue != anisetteMode else { return }
            defaults.set(anisetteMode.rawValue, forKey: SideloadSettingsKeys.anisetteMode)
        }
    }

    @Published var anisetteManualServer: String = UserDefaults.standard.string(forKey: SideloadSettingsKeys.anisetteManualServer) ?? SideloadSigningService.knownAnisetteServers[0].address {
        didSet {
            guard oldValue != anisetteManualServer else { return }
            defaults.set(anisetteManualServer, forKey: SideloadSettingsKeys.anisetteManualServer)
        }
    }

    @Published var anisetteCustomServer: String = UserDefaults.standard.string(forKey: SideloadSettingsKeys.anisetteCustomServer) ?? "" {
        didSet {
            guard oldValue != anisetteCustomServer else { return }
            defaults.set(anisetteCustomServer, forKey: SideloadSettingsKeys.anisetteCustomServer)
        }
    }

    @Published var quickActionBundleID: String = UserDefaults.standard.string(forKey: SideloadQuickTarget.key) ?? "" {
        didSet {
            guard oldValue != quickActionBundleID else { return }
            defaults.set(quickActionBundleID, forKey: SideloadQuickTarget.key)
        }
    }

    @Published var confirmBundleIDOnInstall: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.confirmBundleIDOnInstall) as? Bool ?? false {
        didSet {
            guard oldValue != confirmBundleIDOnInstall else { return }
            defaults.set(confirmBundleIDOnInstall, forKey: SideloadSettingsKeys.confirmBundleIDOnInstall)
        }
    }

    @Published var windowRoundedCornersEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.windowCornerRadiusEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != windowRoundedCornersEnabled else { return }
            defaults.set(windowRoundedCornersEnabled, forKey: SideloadSettingsKeys.windowCornerRadiusEnabled)
            NotificationCenter.default.post(name: Notification.Name("GTGuestWindowAppearanceDidChange"), object: nil)
        }
    }

    private let defaults = UserDefaults.standard
    private struct InstallConfirmationResult {
        let bundleID: String
        let sharedMainProfileForExtensions: Bool
    }
    private var twoFactorContinuation: CheckedContinuation<TwoFactorResponse, Error>?
    private var installChoiceContinuation: CheckedContinuation<SideloadInstallMode?, Never>?
    private var bundleIDContinuation: CheckedContinuation<InstallConfirmationResult?, Never>?
    private var activeInstalledAppsScanID: UUID?
    private var externalIconBundleCache: [String: URL] = [:]
    private var externalIconLookupAttempted = Set<String>()
    @Published private(set) var installedIconCache: [String: UIImage] = [:]
    private var activeAppCacheScanID: UUID?
    private var hourlyRenewTimer: Timer?
    private var tabFeatureObserver: NSObjectProtocol?
    private var hourlyProbeActive = false
    private var suppressSilentRenewNotifications = false
    private var lastHourlyProbeHour: Date?
    private var autoInstallQueue: [AutoInstallRequest] = []
    private var autoInstallWorkerRunning = false
    private struct AutoInstallRequest {
        let itemID: UUID
        let bundleIDOverride: String?
        let forceBundleIDConfirmation: Bool
    }
    private var isDemoMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["GT_SIDELOAD_DEMO"] != nil
        #else
        false
        #endif
    }

    private var autoRenewSchedulerActive: Bool {
        AppTab.sideload.isEnabled() && autoRenewEnabled && scheduledRenewal != .off
    }

    var showsBusyOverlay: Bool { isBusy && !hourlyProbeActive && !awaitingUserConfirmation }
    var visibleStatusMessage: String? { hourlyProbeActive ? nil : statusMessage }
    var visibleErrorMessage: String? { hourlyProbeActive ? nil : errorMessage }

    private static let activeAccountIDKey = "sideload.activeAccountID"
    private static let bundleOwnersKey = "sideload.bundleOwners"
    private static let defaultSourcesSeededKey = "sideload.defaultSourcesSeeded.v1"

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.activeAccountIDKey) {
            activeAccountID = UUID(uuidString: raw)
        }
        if let data = UserDefaults.standard.data(forKey: Self.bundleOwnersKey),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            bundleOwners = map
        }
        reloadFromDisk()
        reloadLocalCertificates()
        #if DEBUG
        if isDemoMode { installDemoData() }
        #endif
        if autoRenewSchedulerActive { scheduleNextHourlyProbe() }
        tabFeatureObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("GTGoTabFeatureDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshHourlyAutoRenewScheduler() }
        }
    }

    func reloadLocalCertificates() {
        localCertificates = SideloadStore.loadCertificateInfos()
    }

    var activeAccount: SideloadAccount? {
        if let id = activeAccountID, let match = accounts.first(where: { $0.id == id }) {
            return match
        }
        return accounts.first
    }

    func switchAccount(to id: UUID) {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        activeAccountID = account.id
        UserDefaults.standard.set(account.id.uuidString, forKey: Self.activeAccountIDKey)
        accountApps = []
        Task { await refreshAccountApps() }
    }

    /// 与实际「独立应用」列表一致的快捷续签目标：书库已安装项 + 当前账号签名的已安装侧载应用。
    var quickRenewTargets: [InstalledDeviceApp] {
        var result: [InstalledDeviceApp] = []
        var seen = Set<String>()
        for item in library {
            guard let app = installedApp(matching: item), !app.isLeftoverData else { continue }
            let key = app.bundleIdentifier.lowercased()
            if seen.insert(key).inserted { result.append(app) }
        }
        for app in managedInstalledSideloadApps where !app.isLeftoverData {
            let key = app.bundleIdentifier.lowercased()
            if seen.insert(key).inserted { result.append(app) }
        }
        return result
    }

    /// 本机已安装、由当前账号/团队签名的侧载应用，且不在 IPA 书库中（避免重复显示）。
    var managedInstalledSideloadApps: [InstalledDeviceApp] {
        let represented = Set(library.flatMap { item -> [String] in
            [item.bundleIdentifier, item.signedBundleIdentifier].compactMap { $0?.lowercased() }
        })
        let accountTeam = activeAccount?.teamIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        let accountAppleID = activeAccount?.appleID ?? ""
        return installedApps.filter { app in
            guard !app.isLeftoverData, app.channel == .sideload else { return false }
            guard !represented.contains(app.bundleIdentifier.lowercased()) else { return false }
            guard activeAccount != nil else { return true }
            let team = app.teamIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            let teamMatch = !accountTeam.isEmpty && team == accountTeam
            let owner = ownerAppleID(for: app) ?? app.ownerAppleID ?? ""
            let ownerMatch = !accountAppleID.isEmpty && owner.caseInsensitiveCompare(accountAppleID) == .orderedSame
            return teamMatch || ownerMatch
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// 打开本机已安装应用（独立应用列表长按菜单）。
    func openInstalledApp(_ app: InstalledDeviceApp) -> Bool {
        guard !app.bundleIdentifier.isEmpty else { return false }
        guard let rawClass: AnyClass = NSClassFromString("LSApplicationWorkspace"),
              let workspaceType = rawClass as? NSObject.Type,
              let workspace = workspaceType.perform(NSSelectorFromString("defaultWorkspace"))?
                .takeUnretainedValue() as? NSObject else {
            errorMessage = "打不开 \(app.name)。"
            return false
        }
        let selector = NSSelectorFromString("openApplicationWithBundleID:")
        guard workspace.responds(to: selector) else {
            errorMessage = "打不开 \(app.name)。"
            return false
        }
        typealias OpenAppFn = @convention(c) (AnyObject, Selector, NSString) -> Bool
        let fn = unsafeBitCast(workspace.method(for: selector), to: OpenAppFn.self)
        let ok = fn(workspace, selector, app.bundleIdentifier as NSString)
        if !ok { errorMessage = "打不开 \(app.name)。" }
        return ok
    }

    /// 行渲染只读内存缓存，任何磁盘读取与解码都在后台完成。
    func installedAppIcon(for app: InstalledDeviceApp) -> UIImage? {
        installedIconCache[app.bundleIdentifier.lowercased()]
    }

    func loadInstalledAppIcon(for app: InstalledDeviceApp) async -> UIImage? {
        let key = app.bundleIdentifier.lowercased()
        if let cached = installedIconCache[key] { return cached }
        if SideloadAppCustomizationStore.customization(matching: app.bundleIdentifier)?.hasCustomIcon != true,
           let image = AppIconStore.shared.icon(for: app.bundleIdentifier) {
            installedIconCache[key] = image
            return image
        }
        let image = await Task.detached(priority: .utility) {
            Self.loadInstalledAppIconImage(for: app)
        }.value
        if let image {
            var merged = installedIconCache
            merged[key] = image
            installedIconCache = merged
            if SideloadAppCustomizationStore.customization(matching: app.bundleIdentifier)?.hasCustomIcon != true {
                AppIconStore.shared.storeIcon(image, for: app.bundleIdentifier)
            }
        }
        return image
    }

    func preloadInstalledAppIcons(for apps: [InstalledDeviceApp]) async {
        var pending: [InstalledDeviceApp] = []
        var seen = Set<String>()
        for app in apps where app.channel != .appStore && !app.isLeftoverData {
            let key = app.bundleIdentifier.lowercased()
            if installedIconCache[key] == nil && seen.insert(key).inserted {
                pending.append(app)
            }
        }
        guard !pending.isEmpty else { return }
        let loaded = await Task.detached(priority: .utility) { () -> [String: UIImage] in
            var result: [String: UIImage] = [:]
            for app in pending {
                if let image = Self.loadInstalledAppIconImage(for: app) {
                    result[app.bundleIdentifier.lowercased()] = image
                }
            }
            return result
        }.value
        guard !loaded.isEmpty else { return }
        var merged = installedIconCache
        for (key, image) in loaded where merged[key] == nil {
            merged[key] = image
        }
        installedIconCache = merged
        for app in pending {
            let key = app.bundleIdentifier.lowercased()
            guard let image = loaded[key],
                  SideloadAppCustomizationStore.customization(matching: app.bundleIdentifier)?.hasCustomIcon != true else { continue }
            AppIconStore.shared.storeIcon(image, for: app.bundleIdentifier)
        }
    }

    private nonisolated static func loadInstalledAppIconImage(for app: InstalledDeviceApp) -> UIImage? {
        if let customURL = SideloadAppCustomizationStore.customIconURL(matching: app.bundleIdentifier),
           let image = UIImage(contentsOfFile: customURL.path) {
            return Self.downsampleIcon(image)
        }
        if let path = app.iconPath, let image = UIImage(contentsOfFile: path) {
            return Self.downsampleIcon(image)
        }
        guard app.channel != .appStore else { return nil }
        if let backup = SideloadStore.appBackupURL(for: app.bundleIdentifier),
           let image = Self.iconImageFromBundle(at: backup.path, preferredName: app.iconName) {
            return Self.downsampleIcon(image)
        }
        if !app.path.isEmpty,
           let image = Self.iconImageFromBundle(at: app.path, preferredName: app.iconName) {
            return Self.downsampleIcon(image)
        }
        if let image = wq_container_app_icon(app.bundleIdentifier) {
            return Self.downsampleIcon(image)
        }
        return nil
    }

    private nonisolated static func downsampleIcon(_ image: UIImage, maxPixel: CGFloat = 144) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxPixel, longest > 0 else { return image }
        let scale = maxPixel / longest
        let target = CGSize(width: max(1, (image.size.width * scale).rounded()),
                            height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func externalCachedBundleURLIfNeeded(for bundleID: String) -> URL? {
        let key = bundleID.lowercased()
        if let cached = externalIconBundleCache[key] { return cached }
        guard !externalIconLookupAttempted.contains(key) else { return nil }
        externalIconLookupAttempted.insert(key)
        if let external = findExternalCachedAppBundle(for: bundleID) {
            externalIconBundleCache[key] = external
            return external
        }
        return nil
    }

    /// 已安装应用的可读包路径：优先安装路径，其次本机已签副本与 SideStore 缓存。
    func installedAppBundleURL(for app: InstalledDeviceApp) -> URL? {
        let sandbox = SandboxEscape.shared()
        if !app.path.isEmpty {
            _ = sandbox.grantAccess(app.path)
            let bundleURL = URL(fileURLWithPath: app.path, isDirectory: true)
            let infoURL = bundleURL.appendingPathComponent("Info.plist")
            if FileManager.default.fileExists(atPath: infoURL.path)
                || sandbox.grantAccess(infoURL.path) {
                return bundleURL
            }
        }
        if let backup = SideloadStore.appBackupURL(for: app.bundleIdentifier) {
            return backup
        }
        return externalCachedBundleURLIfNeeded(for: app.bundleIdentifier)
    }

    /// 应用描述的当前有效描述文件：优先取刷新后的描述缓存与安装包内描述中到期时间更新者。
    func installedAppProfileDetails(for app: InstalledDeviceApp) -> InstalledAppProfileDetails? {
        var candidates: [InstalledAppProfileDetails] = []
        if let refreshed = SideloadStore.refreshedProfileURL(for: app.bundleIdentifier),
           let details = InstalledAppInspector.profile(atProfileURL: refreshed) {
            candidates.append(details)
        }
        if let bundleURL = installedAppBundleURL(for: app),
           let details = InstalledAppInspector.profile(inBundleAt: bundleURL) {
            candidates.append(details)
        }
        return candidates.max { lhs, rhs in
            (lhs.expirationDate ?? .distantPast) < (rhs.expirationDate ?? .distantPast)
        }
    }

    /// 将已安装/已签副本或 SideStore 缓存的应用包压缩备份到 Documents/GTGoAppBackups。
    func backupInstalledApp(_ app: InstalledDeviceApp) async -> (path: String?, error: String?) {
        guard let bundleURL = installedAppBundleURL(for: app) else {
            return (nil, "未找到可备份的应用包。")
        }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return (nil, "无法访问 Documents。")
        }
        let directory = documents.appendingPathComponent("GTGoAppBackups", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete,
                                                .posixPermissions: 0o700])
            let cleaned = app.name.replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = cleaned.isEmpty ? app.bundleIdentifier : cleaned
            let version = app.shortVersion.isEmpty ? app.version : app.shortVersion
            let suffix = version.isEmpty ? "" : "-\(version)"
            let dest = directory.appendingPathComponent("\(baseName)\(suffix).zip")
            try await Task.detached(priority: .utility) {
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try ZipWriter.zip(directory: bundleURL, to: dest)
            }.value
            return (dest.path, nil)
        } catch {
            return (nil, "备份失败：\(error.localizedDescription)")
        }
    }

    private nonisolated static func iconImageFromBundle(at path: String, preferredName: String?) -> UIImage? {
        guard !path.isEmpty else { return nil }
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(path)
        _ = sandbox.grantAccess((path as NSString).appendingPathComponent("Info.plist"))
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let bundle = Bundle(path: path)
        var names: [String] = []
        if let preferredName, !preferredName.isEmpty { names.append(preferredName) }
        if let info = bundle?.infoDictionary {
            if let iconName = info["CFBundleIconName"] as? String, !iconName.isEmpty {
                names.append(iconName)
            }
            for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
                if let icons = info[key] as? [String: Any],
                   let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
                    if let name = primary["CFBundleIconName"] as? String, !name.isEmpty {
                        names.append(name)
                    }
                    if let files = primary["CFBundleIconFiles"] as? [String] {
                        names.append(contentsOf: files)
                    }
                }
            }
            if let files = info["CFBundleIconFiles"] as? [String] {
                names.append(contentsOf: files)
            }
            if let file = info["CFBundleIconFile"] as? String, !file.isEmpty {
                names.append(file)
            }
        }
        var seen = Set<String>()
        if let bundle {
            for name in names where seen.insert(name).inserted {
                if let image = UIImage(named: name, in: bundle, compatibleWith: nil) {
                    return image
                }
            }
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder,
                                                                      includingPropertiesForKeys: [.fileSizeKey],
                                                                      options: [.skipsHiddenFiles]) else {
            return nil
        }
        let images = files.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
        let matched = images.filter { url in
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            if seen.isEmpty { return base.contains("appicon") || base.contains("icon") }
            return seen.contains { base == $0.lowercased() || base.hasPrefix($0.lowercased() + "@") || base.hasPrefix($0.lowercased() + "-") }
        }
        let pool = matched.isEmpty ? images.filter { url in
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            return base.contains("appicon") || base.contains("icon")
        } : matched
        let best = pool.max { lhs, rhs in
            let ls = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let rs = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ls < rs
        }
        if let best, let image = UIImage(contentsOfFile: best.path) { return image }
        return nil
    }

    /// 快捷指令后台续签：全程 silent，不触发信任引导弹窗，返回是否成功与状态文案。
    func renewForShortcut(bundleID: String?) async -> (success: Bool, message: String) {
        guard !isBusy else { return (false, "续签进行中，请稍后再试。") }
        statusMessage = nil
        errorMessage = nil
        let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ok: Bool
        if trimmed.isEmpty {
            ok = await renewAll(force: true, silent: true)
        } else {
            ok = await renew(appID: trimmed, silent: true)
        }
        if ok {
            let message = statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (true, message.isEmpty ? "续签完成" : message)
        }
        let message = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (false, message.isEmpty ? "续签失败，请打开 GT Go 查看。" : message)
    }

    func installedApp(matching item: SideloadedIPA) -> InstalledDeviceApp? {
        let signedTarget = item.signedBundleIdentifier?.lowercased()
        let matches = installedMatches(for: item, installed: installedApps)
        return matches.first(where: { signedTarget == $0.bundleIdentifier.lowercased() })
            ?? matches.first(where: { $0.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame })
            ?? matches.first
    }

    /// 安装应用归属的 Apple ID：优先按书库关联账户，其次最近查询到的账户 App ID 映射。
    func ownerAppleID(for app: InstalledDeviceApp) -> String? {
        if let item = library.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                || $0.signedBundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
        }) {
            if let id = item.accountID, let matched = accounts.first(where: { $0.id == id }) {
                return matched.appleID
            }
        }
        return bundleOwners[app.bundleIdentifier.lowercased()] ?? app.ownerAppleID
    }

    var customIntervalMaxValue: Int { customIntervalUnit == .hours ? 168 : 30 }

    func setCustomIntervalUnit(_ unit: SideloadIntervalUnit) {
        customIntervalUnit = unit
        let maxValue = unit == .hours ? 168 : 30
        if customIntervalValue > maxValue { customIntervalValue = maxValue }
        if customIntervalValue < 1 { customIntervalValue = 1 }
    }

    var scheduleFooter: String {
        guard scheduledRenewal == .custom else {
            return "到期前一天提醒，后台自动执行。"
        }
        let unit = customIntervalUnit.title
        let window = SideloadScheduleConfig.window()
        if customWindowEnabled && !window.isAllDay {
            return "每 \(customIntervalValue) \(unit)，\(window.displayText) 后台执行。"
        }
        return "每 \(customIntervalValue) \(unit) 后台执行。"
    }

    var customWindowStartDate: Date {
        dateFromMinutes(customWindowStartMinutes)
    }

    var customWindowEndDate: Date {
        dateFromMinutes(customWindowEndMinutes)
    }

    func setCustomWindowStart(_ date: Date) {
        customWindowStartMinutes = minutesFrom(date)
    }

    func setCustomWindowEnd(_ date: Date) {
        customWindowEndMinutes = minutesFrom(date)
    }

    private func dateFromMinutes(_ minutes: Int) -> Date {
        let start = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .minute, value: minutes, to: start) ?? start
    }

    private func minutesFrom(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return min(max((comps.hour ?? 0) * 60 + (comps.minute ?? 0), 0), 1439)
    }

    var quickActionTargetTitle: String {
        let target = quickActionBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return "全部应用" }
        if let app = quickRenewTargets.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(target) == .orderedSame
        }) {
            return app.name
        }
        if let item = libraryItem(matching: target) { return item.name }
        return target
    }

    private static let renewalLogLimit = 300

    private func appendRenewalLog(appName: String, bundleIdentifier: String, action: String,
                                  success: Bool, message: String, silent: Bool) {
        let entry = SideloadRenewalLogEntry(
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            action: action,
            trigger: silent ? "自动续签" : "手动续签",
            success: success,
            message: message
        )
        renewalLogs.insert(entry, at: 0)
        if renewalLogs.count > Self.renewalLogLimit {
            renewalLogs.removeLast(renewalLogs.count - Self.renewalLogLimit)
        }
        SideloadStore.saveRenewalLogs(renewalLogs)
    }

    func clearRenewalLogs() {
        renewalLogs = []
        defaults.removeObject(forKey: SideloadSettingsKeys.lastAutoRenewSkipSignature)
        SideloadStore.saveRenewalLogs([])
    }

    private func renewalDateText(_ date: Date?) -> String {
        guard let date else { return "未知" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    var manualServerTitle: String {
        SideloadSigningService.knownAnisetteServers.first { $0.address == anisetteManualServer }?.name ?? anisetteManualServer
    }

    func account(for item: SideloadedIPA) -> SideloadAccount? {
        if let id = item.accountID, let match = accounts.first(where: { $0.id == id }) { return match }
        return activeAccount
    }

    func reloadFromDisk() {
        accounts = SideloadStore.loadAccounts()
        library = SideloadStore.loadLibrary()
        renewalLogs = SideloadStore.loadRenewalLogs()
        sources = SideloadStore.loadSources()
        seedDefaultSourcesIfNeeded()
        if installedAppManagementEnabled, let cache = SideloadStore.loadInstalledAppsCache() {
            let updated = cache.apps.map {
                Self.applyingCurrentAppVersion(to: Self.applyingLocalBackupMetadata(to: $0))
            }
            installedApps = Self.deduplicatedInstalledApps(updated)
            installedAppsLastScannedAt = cache.generatedAt
            // 缓存仅用于秒显；启动后自动重新扫描/快速校正，避免已卸载或旧描述文件长期残留。
            installedAppsCacheStale = true
            if updated != cache.apps {
                persistInstalledAppCaches(generatedAt: cache.generatedAt)
            }
        } else {
            if installedAppManagementEnabled { installedAppsCacheStale = true }
            if let managed = SideloadStore.loadManagedSideloadAppsCache() {
                // 关闭本机应用管理或全量缓存不可用时，先用轻量持久化缓存秒显独立应用。
                installedApps = Self.deduplicatedInstalledApps(managed.map {
                    Self.applyingCurrentAppVersion(to: Self.applyingLocalBackupMetadata(to: $0))
                })
            }
        }
        AppContainerIndex.shared.register(apps: installedApps)
        if let id = activeAccountID, accounts.contains(where: { $0.id == id }) {
            // keep current selection
        } else {
            activeAccountID = accounts.first?.id
            if let id = activeAccountID {
                UserDefaults.standard.set(id.uuidString, forKey: Self.activeAccountIDKey)
            }
        }
        rescheduleNotifications()
    }

    private func seedDefaultSourcesIfNeeded() {
        guard !defaults.bool(forKey: Self.defaultSourcesSeededKey) else { return }
        let existing = Set(sources.map { normalizedSourceURL($0.url) })
        let missing = DefaultSideloadSources.all.filter {
            !existing.contains(normalizedSourceURL($0.url))
        }
        if !missing.isEmpty {
            let updated = sources + missing
            do {
                try SideloadStore.saveSources(updated)
                sources = updated
            } catch {
                return
            }
        }
        defaults.set(true, forKey: Self.defaultSourcesSeededKey)
    }

    func handleForeground() async {
        refreshHourlyAutoRenewScheduler()
        guard AppTab.sideload.isEnabled() else { return }
        if notificationsEnabled && !library.isEmpty && !isDemoMode {
            requestNotificationPermissionIfNeeded()
        }
        rescheduleNotifications()
        guard autoRenewSchedulerActive else { return }
        await performHourlyAutoRenewProbe(ignoreHourlyDedupe: true)
    }

    func handleBackground() {
        refreshHourlyAutoRenewScheduler()
    }

    // MARK: - Apple ID 登录

    func login(appleID: String, password: String) async -> Bool {
        guard !isBusy else { return false }
        let trimmed = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !password.isEmpty else {
            errorMessage = "请填写 Apple ID 和密码。"
            return false
        }
        isBusy = true
        busyText = "登录中…"
        errorMessage = nil
        cancelTwoFactor()
        AnisetteDataManager.shared.clearCache()
        defer {
            isBusy = false
            busyText = nil
        }

        do {
            let anisette = SideloadAnisetteConfiguration(mode: anisetteMode,
                                                         manualServer: anisetteManualServer,
                                                         customServer: anisetteCustomServer)
            let outcome = try await SideloadSigningService.authenticate(
                appleID: trimmed,
                password: password,
                anisette: anisette,
                progress: { [weak self] text in
                    Task { @MainActor in self?.busyText = text }
                },
                verificationHandler: { [weak self] request in
                    guard let self else { throw DeveloperPortalError.userCancelled }
                    return try await self.handleTwoFactor(request)
                }
            )
            let auth = outcome.auth
            let teams = outcome.teams
            guard let selectedTeam = teams.first else { throw DeveloperPortalError.noTeams }
            var account = SideloadAccount(
                id: UUID(),
                appleID: trimmed,
                displayName: auth.account.name.isEmpty ? trimmed : auth.account.name,
                teamIdentifier: selectedTeam.identifier,
                teamName: selectedTeam.name,
                teamTypeRaw: selectedTeam.type.rawValue,
                sessionData: try JSONEncoder().encode(auth),
                certificateFileName: nil,
                certificateSerial: nil,
                certificateName: nil,
                certificateExpiry: nil,
                createdAt: Date(),
                lastRenewedAt: nil,
                lastError: nil,
                anisetteServer: outcome.anisette.server,
                anisetteIdentifier: outcome.anisette.identifier,
                anisetteAdiBlob: outcome.anisette.adiBlob
            )

            var team = selectedTeam
            team.account = auth.account
            let portal = DeveloperPortal()
            let result = try await SideloadSigningService.ensureKeyStore(
                existing: nil,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(result.p12Data, accountID: account.id)
            account.certificateFileName = p12Name
            account.certificateSerial = result.keyStore.certificate.serialNumberHex
            account.certificateName = result.keyStore.certificate.commonName
            account.certificateExpiry = result.keyStore.certificate.notAfter
            accounts = accounts.filter { $0.appleID.caseInsensitiveCompare(trimmed) != .orderedSame }
            accounts.insert(account, at: 0)
            activeAccountID = account.id
            UserDefaults.standard.set(account.id.uuidString, forKey: Self.activeAccountIDKey)
            try SideloadStore.saveAccounts(accounts)
            pruneDuplicateCertificates(keepingFileName: p12Name,
                                       serial: account.certificateSerial ?? result.keyStore.certificate.serialNumberHex)
            reloadLocalCertificates()
            statusMessage = "已登录 \(account.displayName)（\(account.teamName)）"
            if notificationsEnabled { requestNotificationPermissionIfNeeded() }
            rescheduleNotifications()
            await refreshAccountApps()
            return true
        } catch is CancellationError {
            cancelTwoFactor()
            AnisetteDataManager.shared.clearCache()
            errorMessage = nil
            return false
        } catch {
            // 登录失败后自动清理 2FA 与 Anisette 缓存，下一次点击登录会使用全新临时身份。
            cancelTwoFactor()
            AnisetteDataManager.shared.clearCache()
            errorMessage = friendly(error)
            return false
        }
    }

    /// 子应用运行签名：复用当前账号证书；若尚未签发则到开发者门户创建/复用证书。
    /// 不创建 App ID，不占用签名名额。优先返回证书 DER + 私钥 DER 直接创建 SecIdentity，
    /// 避免自建 PKCS#12 被 Security 框架拒绝；password 仅作为 guest JITLess 模式标记。
    func ensureGuestSigningCertificate() async throws -> (certificateData: Data, privateKeyData: Data?, password: String) {
        guard let account = activeAccount else {
            throw SideloadUserError("请先登录 Apple ID。")
        }
        let existingKeyStore: KeyStore? = {
            guard let file = account.certificateFileName,
                  let data = SideloadStore.loadCertificate(file) else { return nil }
            return try? KeyStore(p12Data: data)
        }()
        let keyStore: KeyStore
        if let existingKeyStore {
            keyStore = existingKeyStore
        } else {
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: nil,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var stored = accounts.first(where: { $0.id == account.id }) {
                stored.certificateFileName = p12Name
                stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                stored.certificateName = ensured.keyStore.certificate.commonName
                stored.certificateExpiry = ensured.keyStore.certificate.notAfter
                stored.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
                try SideloadStore.saveAccounts(accounts)
            }
            pruneDuplicateCertificates(keepingFileName: p12Name,
                                       serial: ensured.keyStore.certificate.serialNumberHex)
            keyStore = ensured.keyStore
        }
        guard let certificateData = keyStore.certificate.data, !certificateData.isEmpty else {
            throw SideloadUserError("证书无效，请重新登录或导入证书。")
        }
        guard !keyStore.privateKey.isEmpty else {
            throw SideloadUserError("缺少私钥，请重新登录或导入证书。")
        }
        return (certificateData, keyStore.privateKey, "gtgo-guest-identity")
    }

    /// 登录/续签保存新证书后，清理同序列号的多余证书文件，避免列表重复显示。
    private func pruneDuplicateCertificates(keepingFileName: String, serial: String) {
        let protected = Set(accounts.compactMap { $0.certificateFileName })
        SideloadStore.removeDuplicateCertificates(keepingSerial: serial,
                                                  keepFileName: keepingFileName,
                                                  protectedFileNames: protected)
        reloadLocalCertificates()
    }

    /// 导出当前账号的 P12 证书到临时文件供分享/备份。
    func exportActiveCertificate() -> URL? {
        guard let account = activeAccount,
              let file = account.certificateFileName,
              let data = SideloadStore.loadCertificate(file) else { return nil }
        let safeID = account.appleID.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GTGo-\(safeID).p12")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 导出本机列表中的证书为临时 P12，供系统分享面板保存或发送。
    func exportCertificate(_ cert: SideloadCertificateInfo) -> URL? {
        guard let data = SideloadStore.loadCertificate(cert.fileName), !data.isEmpty else { return nil }
        let rawName = cert.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (rawName.isEmpty ? "Certificate" : rawName)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let team = cert.teamIdentifier.replacingOccurrences(of: "/", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GTGo-\(base)-\(team).p12")
        try? FileManager.default.removeItem(at: url)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 删除手动导入的本机证书文件；账号自身保存的证书不在此处删除。
    func deleteCertificate(_ cert: SideloadCertificateInfo) -> String? {
        guard cert.isImported else { return "只能删除手动导入的证书。" }
        if let account = activeAccount, account.certificateFileName == cert.fileName {
            return "当前账号正在使用该证书，无法删除。"
        }
        do {
            try SideloadStore.deleteCertificate(fileName: cert.fileName)
            reloadLocalCertificates()
            return nil
        } catch {
            return "删除失败：\(error.localizedDescription)"
        }
    }

    /// 导入 P12 证书（无密码）；保存到本机证书目录供后续登录/续签复用。
    func importCertificate(from url: URL) -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return "无法读取证书文件。"
        }
        do {
            let keyStore = try KeyStore(p12Data: data)
            _ = try SideloadStore.importCertificate(data)
            statusMessage = "已导入证书 \(keyStore.certificate.commonName ?? "P12")"
            reloadLocalCertificates()
            return nil
        } catch {
            return "证书无效（需无密码 P12）：\(error.localizedDescription)"
        }
    }

    /// 退出当前 Apple ID；保留本地证书文件供下次登录复用，避免反复占满设备证书额度。
    func logout() {
        cancelTwoFactor()
        guard let current = activeAccount else { return }
        accounts.removeAll { $0.id == current.id }
        activeAccountID = accounts.first?.id
        if let id = activeAccountID {
            UserDefaults.standard.set(id.uuidString, forKey: Self.activeAccountIDKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.activeAccountIDKey)
        }
        accountApps = []
        try? SideloadStore.saveAccounts(accounts)
        statusMessage = accounts.isEmpty ? "已退出登录" : "已退出 \(current.appleID)"
        if activeAccount != nil {
            Task { await refreshAccountApps() }
        }
    }

    private func handleTwoFactor(_ request: TwoFactorRequest) async throws -> TwoFactorResponse {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                self.twoFactorContinuation?.resume(throwing: DeveloperPortalError.userCancelled)
                self.twoFactorContinuation = continuation
                self.twoFactorChallenge = SideloadTwoFactorChallenge(request: request)
            }
        }
    }

    func respondTwoFactor(_ response: TwoFactorResponse) {
        let continuation = twoFactorContinuation
        twoFactorContinuation = nil
        twoFactorChallenge = nil
        continuation?.resume(returning: response)
    }

    func cancelTwoFactor() {
        let continuation = twoFactorContinuation
        twoFactorContinuation = nil
        twoFactorChallenge = nil
        continuation?.resume(throwing: DeveloperPortalError.userCancelled)
    }

    /// 安装成功后首次（每个证书一次）提示信任开发者证书，并尝试跳转 VPN 与设备管理。
    private func presentTrustGuideIfNeeded(account: SideloadAccount, appName: String) {
        let key = "sideload.trustGuideShown.\(account.certificateSerial ?? account.appleID)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard let top = Self.topViewController() else { return }
        let alert = UIAlertController(
            title: "安装完成，请信任开发者证书",
            message: "\(appName) 已安装。如提示未受信任，请在 设置 → 通用 → VPN 与设备管理 信任 \(account.appleID)。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "打开设置", style: .default) { _ in
            Self.openTrustSettings()
        })
        alert.addAction(UIAlertAction(title: "知道了", style: .cancel))
        top.present(alert, animated: true)
    }

    /// iOS 26/27 的系统设置子页面深链受限：先尝试私有设置链接直达 VPN 与设备管理，
    /// 失败时只打开「设置 → 通用」入口，避免旧 App-prefs 路径误落到「设置 → App」列表。
    private static func openSensitiveSettingsURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw),
              let rawClass: AnyClass = NSClassFromString("LSApplicationWorkspace"),
              let workspaceType = rawClass as? NSObject.Type,
              let workspace = workspaceType.perform(NSSelectorFromString("defaultWorkspace"))?
                .takeUnretainedValue() as? NSObject else {
            return false
        }
        typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary?) -> Bool
        for name in ["openSensitiveURL:withOptions:", "openURL:withOptions:"] {
            let selector = NSSelectorFromString(name)
            guard workspace.responds(to: selector) else { continue }
            let implementation = workspace.method(for: selector)
            let fn = unsafeBitCast(implementation, to: OpenFn.self)
            if fn(workspace, selector, url as NSURL, nil) { return true }
        }
        return false
    }

    static func openTrustSettings() {
        let sensitiveCandidates = [
            "prefs:root=General&path=ManagedConfigurationList",
            "settings-navigation://com.apple.Settings.General/vpnAndDeviceManagement",
            "settings-navigation://com.apple.Settings.General/com.apple.settings.general.vpnAndDeviceManagement",
            "App-prefs:root=General&path=VPN",
            "App-prefs:root=General&path=vpnAndDeviceManagement",
            "App-prefs:root=General"
        ]
        for candidate in sensitiveCandidates {
            if openSensitiveSettingsURL(candidate) { return }
        }
        let publicCandidates = [
            "App-prefs:root=General",
            UIApplication.openSettingsURLString
        ]
        func open(at index: Int) {
            guard index < publicCandidates.count, let url = URL(string: publicCandidates[index]) else { return }
            UIApplication.shared.open(url, options: [:]) { success in
                if !success {
                    DispatchQueue.main.async { open(at: index + 1) }
                }
            }
        }
        open(at: 0)
    }

    // MARK: - 安装方式选择（覆盖安装 / 全新安装）

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
            ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    private func resumeInstallChoice(_ mode: SideloadInstallMode?) {
        awaitingUserConfirmation = false
        let continuation = installChoiceContinuation
        installChoiceContinuation = nil
        continuation?.resume(returning: mode)
    }

    private func resumeBundleID(_ result: InstallConfirmationResult?) {
        awaitingUserConfirmation = false
        let continuation = bundleIDContinuation
        bundleIDContinuation = nil
        continuation?.resume(returning: result)
    }

    /// 等待当前模态（如安装方式抽屉或包名弹窗）完全退场，避免新弹窗被附着到正在 dismiss 的控制器上而静默丢失。
    private static func readyTopViewController() async -> UIViewController? {
        for _ in 0..<40 {
            if let top = topViewController(),
               !top.isBeingDismissed,
               top.presentedViewController == nil,
               top.viewIfLoaded?.window != nil {
                return top
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    /// 安装确认弹窗：编辑 Bundle ID（需要时）并在同一弹窗选择扩展签名方式（共用主包名 / 分别注册）。
    private func askInstallConfirmation(appName: String,
                                       defaultID: String,
                                       originalID: String,
                                       teamIdentifier: String,
                                       extensionBundleIDs: [String] = [],
                                       showsBundleIDEditor: Bool = true) async -> InstallConfirmationResult? {
        if let pending = bundleIDContinuation {
            bundleIDContinuation = nil
            pending.resume(returning: nil)
        }
        awaitingUserConfirmation = true
        try? await Task.sleep(nanoseconds: 60_000_000)
        guard let top = await Self.readyTopViewController() else {
            awaitingUserConfirmation = false
            return InstallConfirmationResult(bundleID: defaultID, sharedMainProfileForExtensions: true)
        }
        return await withCheckedContinuation { continuation in
            bundleIDContinuation = continuation
            let suffixCandidate = BundleIDRewriter.mainCandidates(original: originalID, teamIdentifier: teamIdentifier).first ?? defaultID
            let view = BundleIDConfirmationView(
                appName: appName,
                originalID: originalID,
                defaultID: defaultID,
                suffixCandidate: suffixCandidate,
                extensionBundleIDs: extensionBundleIDs,
                showsBundleIDEditor: showsBundleIDEditor,
                onCancel: { [weak self] in self?.resumeBundleID(nil) },
                onConfirm: { [weak self] value, shared in
                    self?.resumeBundleID(InstallConfirmationResult(bundleID: value,
                                                                   sharedMainProfileForExtensions: shared))
                }
            )
            let host = UIHostingController(rootView: view)
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            host.view.backgroundColor = .clear
            top.present(host, animated: true)
        }
    }

    /// 检测到设备已安装相同应用时弹窗询问：覆盖安装或全新安装。
    private func askInstallChoice(appName: String, installed: InstalledDeviceApp, matchCount: Int) async -> SideloadInstallMode? {
        if let pending = installChoiceContinuation {
            installChoiceContinuation = nil
            pending.resume(returning: nil)
        }
        awaitingUserConfirmation = true
        try? await Task.sleep(nanoseconds: 60_000_000)
        guard let top = await Self.readyTopViewController() else {
            awaitingUserConfirmation = false
            return .overwrite
        }
        return await withCheckedContinuation { continuation in
            installChoiceContinuation = continuation
            let installedName = installed.name.isEmpty ? installed.bundleIdentifier : installed.name
            var lines = [
                "已安装：\(installedName)（\(installed.bundleIdentifier)）" + (matchCount > 1 ? "，共 \(matchCount) 个相关安装" : ""),
                "",
                "覆盖安装：保留包名与数据（推荐）",
                "全新安装：新包名与空数据，原安装保留"
            ]
            let alert = UIAlertController(title: "已安装相同应用", message: lines.joined(separator: "\n"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "覆盖安装", style: .default) { [weak self] _ in
                self?.resumeInstallChoice(.overwrite)
            })
            alert.addAction(UIAlertAction(title: "全新安装", style: .destructive) { [weak self] _ in
                self?.resumeInstallChoice(.fresh)
            })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                self?.resumeInstallChoice(nil)
            })
            top.present(alert, animated: true)
        }
    }

    #if DEBUG
    func debugShowInstallChoice() {
        let fake = InstalledDeviceApp(bundleIdentifier: "com.dragon.read.GTGo",
                                      name: "番茄小说",
                                      version: "7.4.5",
                                      shortVersion: "7.4.5",
                                      path: "",
                                      container: "",
                                      applicationType: "User",
                                      channel: .sideload)
        Task {
            _ = await askInstallChoice(appName: "番茄小说", installed: fake, matchCount: 1)
        }
    }

    func debugShowBundleIDConfirmation() {
        Task {
            let result = await askInstallConfirmation(appName: "示例应用",
                                                       defaultID: "com.example.demo",
                                                       originalID: "com.example.demo",
                                                       teamIdentifier: "DEMO123456")
            statusMessage = "调试包名：\(result?.bundleID ?? "已取消")"
        }
    }

    func debugShowExtensionSigningChoice() {
        Task {
            let result = await askInstallConfirmation(
                appName: "示例应用",
                defaultID: "com.example.demo",
                originalID: "com.example.demo",
                teamIdentifier: "DEMO123456",
                extensionBundleIDs: [
                    "com.example.demo.ShareExtension",
                    "com.example.demo.WidgetExtension",
                    "com.example.demo.LiveActivityExtension"
                ],
                showsBundleIDEditor: true
            )
            if let result {
                statusMessage = result.sharedMainProfileForExtensions ? "扩展共用主包名" : "扩展分别注册包名"
            } else {
                statusMessage = "已取消扩展签名方式"
            }
        }
    }
    #endif

    private func installedMatches(for item: SideloadedIPA, installed: [InstalledDeviceApp]) -> [InstalledDeviceApp] {
        let targets = Set([item.bundleIdentifier, item.signedBundleIdentifier]
            .compactMap { $0?.lowercased() })
        let generatedPrefix = item.bundleIdentifier.lowercased() + ".gtgo"
        return installed.filter { app in
            let id = app.bundleIdentifier.lowercased()
            return targets.contains(id) || id.hasPrefix(generatedPrefix)
        }
    }

    /// 请求选择安装方式（独立应用 / 子应用）。
    func requestInstallChoice(for itemIDs: [UUID],
                              bundleIDOverride: String? = nil,
                              forceBundleIDConfirmation: Bool = false) {
        let existing = Set(library.map(\.id))
        let valid = itemIDs.filter { existing.contains($0) }
        guard !valid.isEmpty else { return }
        installChoiceRequest = SubAppInstallChoiceRequest(itemIDs: valid,
                                                         bundleIDOverride: bundleIDOverride,
                                                         forceBundleIDConfirmation: forceBundleIDConfirmation)
    }

    /// 导入 IPA 成功后，在已登录 Apple ID 且已配对时自动排队安装；否则给出提示。
    func scheduleAutoInstall(for itemIDs: [UUID],
                             bundleIDOverride: String? = nil,
                             forceBundleIDConfirmation: Bool = false) {
        guard !itemIDs.isEmpty else { return }
        guard activeAccount != nil, PairingStore.hasClassicPairing else {
            if let current = statusMessage, !current.isEmpty {
                statusMessage = current + "；登录账号并配对后安装"
            } else {
                statusMessage = "登录账号并完成配对后安装"
            }
            errorMessage = "无法自动安装：请先登录 Apple ID 并导入经典配对文件。"
            return
        }
        let trimmedOverride = bundleIDOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let override = (trimmedOverride?.isEmpty ?? true) ? nil : trimmedOverride
        autoInstallQueue.append(contentsOf: itemIDs.map {
            AutoInstallRequest(itemID: $0,
                               bundleIDOverride: override,
                               forceBundleIDConfirmation: forceBundleIDConfirmation)
        })
        guard !autoInstallWorkerRunning else { return }
        autoInstallWorkerRunning = true
        Task { @MainActor in
            while !self.autoInstallQueue.isEmpty {
                let next = self.autoInstallQueue.removeFirst()
                while self.isBusy {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if Task.isCancelled {
                        self.autoInstallWorkerRunning = false
                        return
                    }
                }
                guard self.library.contains(where: { $0.id == next.itemID }) else { continue }
                _ = await self.renewItem(id: next.itemID,
                                         silent: false,
                                         bundleIDOverride: next.bundleIDOverride,
                                         forceBundleIDConfirmation: next.forceBundleIDConfirmation)
            }
            self.autoInstallWorkerRunning = false
        }
    }

    // MARK: - IPA 书库

    private func cacheIconFromStoredIPA(_ item: SideloadedIPA) async {
        guard let ipaURL = try? SideloadStore.ipaURL(for: item) else { return }
        if let iconData = await Task.detached(priority: .utility, operation: {
            Self.extractIconData(fromIPAAt: ipaURL)
        }).value {
            AppIconStore.shared.storeIconData(iconData, for: item.bundleIdentifier)
            if let signed = item.signedBundleIdentifier, !signed.isEmpty {
                AppIconStore.shared.storeIconData(iconData, for: signed)
            }
        }
    }

    func importIPA(from source: URL, autoInstall: Bool = true) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyText = "读取 IPA…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            let accessing = source.startAccessingSecurityScopedResource()
            defer { if accessing { source.stopAccessingSecurityScopedResource() } }
            let info = try SideloadIPAInspector.inspect(source)
            let item = try SideloadStore.importIPA(from: source, info: info)
            library.insert(item, at: 0)
            try SideloadStore.saveLibrary(library)
            await cacheIconFromStoredIPA(item)
            statusMessage = "已导入 \(item.name)（\(item.bundleIdentifier)）"
            if autoInstall { scheduleAutoInstall(for: [item.id]) }
            return true
        } catch {
            errorMessage = "IPA 无效：\(error.localizedDescription)"
            return false
        }
    }

    /// 从 http(s) 链接下载 IPA，按包内 Info.plist 的真实 Bundle ID 识别并入库。
    func importIPAFromLink(_ raw: String, autoInstall: Bool = true) async -> String? {
        guard !isBusy else { return "正在处理，请稍后再试。" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return "请输入有效的 http(s) 链接。"
        }
        isBusy = true
        busyText = "下载 IPA…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 90
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            if let http = response as? HTTPURLResponse {
                guard (200...299).contains(http.statusCode) else {
                    return "下载失败：HTTP \(http.statusCode)"
                }
                if let mime = http.mimeType?.lowercased(),
                   mime.contains("text/html") || mime.contains("text/plain") || mime.contains("application/json") {
                    return "下载内容是网页而不是 IPA，请检查直链。"
                }
            }
            busyText = "解析 IPA…"
            let info = try SideloadIPAInspector.inspect(tempURL)
            let item = try SideloadStore.importIPA(from: tempURL, info: info)
            library.insert(item, at: 0)
            try SideloadStore.saveLibrary(library)
            await cacheIconFromStoredIPA(item)
            statusMessage = "已导入 \(item.name)（\(item.bundleIdentifier)）"
            if autoInstall { scheduleAutoInstall(for: [item.id]) }
            return nil
        } catch ZipReader.ZipError.invalidArchive {
            return "下载内容不是有效 IPA，请检查直链。"
        } catch {
            return "IPA 无效：\(error.localizedDescription)"
        }
    }

    // MARK: - AltStore 软件源

    private func normalizedSourceURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    /// 添加 AltStore / SideStore 格式软件源，成功返回源信息，失败抛出中文错误。
    func addSource(url raw: String) async throws -> SideloadSource {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AltStoreSourceError.invalidURL
        }
        let key = normalizedSourceURL(trimmed)
        if sources.contains(where: { normalizedSourceURL($0.url) == key }) {
            throw AltStoreSourceError.duplicate
        }
        let feed = try await AltStoreSourceFetcher.fetch(urlString: trimmed)
        let source = SideloadSource(id: UUID(),
                                    name: feed.name,
                                    identifier: feed.identifier,
                                    subtitle: feed.subtitle,
                                    iconURL: feed.iconURL,
                                    website: feed.website,
                                    url: trimmed,
                                    addedAt: Date(),
                                    lastRefreshedAt: Date(),
                                    localFileName: nil)
        var updated = sources
        updated.append(source)
        do {
            try SideloadStore.saveSources(updated)
        } catch {
            throw AltStoreSourceError.requestFailed("保存源失败：\(error.localizedDescription)")
        }
        sources = updated
        sourceFeeds[source.id] = feed
        sourceErrors[source.id] = nil
        statusMessage = "已添加源：\(source.name)"
        return source
    }

    func refreshSource(_ id: UUID) async {
        guard let index = sources.firstIndex(where: { $0.id == id }),
              !sourceLoadingIDs.contains(id) else { return }
        sourceLoadingIDs.insert(id)
        sourceErrors[id] = nil
        defer { sourceLoadingIDs.remove(id) }
        do {
            let source = sources[index]
            let feed: AltStoreFeed
            if let localFileName = source.localFileName {
                guard let data = SideloadStore.loadSourceFile(localFileName) else {
                    throw AltStoreSourceError.requestFailed("本地源文件已丢失，请重新导入。")
                }
                feed = try AltStoreSourceParser.parse(data: data, fallbackName: source.name)
            } else {
                feed = try await AltStoreSourceFetcher.fetch(urlString: source.url)
            }
            guard let currentIndex = sources.firstIndex(where: { $0.id == id }) else { return }
            sources[currentIndex].name = feed.name
            sources[currentIndex].identifier = feed.identifier
            sources[currentIndex].subtitle = feed.subtitle
            sources[currentIndex].iconURL = feed.iconURL
            sources[currentIndex].website = feed.website
            sources[currentIndex].lastRefreshedAt = Date()
            try? SideloadStore.saveSources(sources)
            sourceFeeds[id] = feed
            sourceErrors[id] = nil
        } catch {
            sourceErrors[id] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 导入通过系统分享收到的 AltStore 格式 JSON 源，保存到本地并加入软件源列表。
    func importSharedSource(data: Data, originalName: String) throws -> SideloadSource {
        let feed = try AltStoreSourceParser.parse(data: data, fallbackName: originalName)
        let fileName = try SideloadStore.saveSourceFile(data)
        let source = SideloadSource(id: UUID(),
                                    name: feed.name,
                                    identifier: feed.identifier,
                                    subtitle: feed.subtitle,
                                    iconURL: feed.iconURL,
                                    website: feed.website,
                                    url: "本地文件：\(originalName)",
                                    addedAt: Date(),
                                    lastRefreshedAt: Date(),
                                    localFileName: fileName)
        var updated = sources
        updated.append(source)
        do {
            try SideloadStore.saveSources(updated)
        } catch {
            SideloadStore.deleteSourceFile(fileName)
            throw AltStoreSourceError.requestFailed("保存源失败：\(error.localizedDescription)")
        }
        sources = updated
        sourceFeeds[source.id] = feed
        sourceErrors[source.id] = nil
        statusMessage = "已导入源：\(source.name)"
        return source
    }

    func refreshAllSources() async {
        for source in sources where !sourceLoadingIDs.contains(source.id) {
            await refreshSource(source.id)
        }
    }

    func refreshSourcesIfNeeded() async {
        for source in sources where sourceFeeds[source.id] == nil
            && sourceErrors[source.id] == nil
            && !sourceLoadingIDs.contains(source.id) {
            await refreshSource(source.id)
        }
    }

    func removeSource(_ id: UUID) {
        if let localFileName = sources.first(where: { $0.id == id })?.localFileName {
            SideloadStore.deleteSourceFile(localFileName)
        }
        sources.removeAll { $0.id == id }
        sourceFeeds[id] = nil
        sourceErrors[id] = nil
        sourceLoadingIDs.remove(id)
        try? SideloadStore.saveSources(sources)
    }

    func sourceName(for id: UUID) -> String {
        sources.first(where: { $0.id == id })?.name ?? "软件源"
    }

    nonisolated private static func extractIconData(fromIPAAt ipaURL: URL) -> Data? {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("GTGoIPAIcon-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: temp) }
            let appURL = try fm.unzipAppBundle(at: ipaURL, to: temp)
            if let image = iconImageFromBundle(at: appURL.path, preferredName: nil),
               let data = image.pngData(), data.count <= 2 * 1024 * 1024 {
                return data
            }
            let info = embeddedIconInfo(bundlePath: appURL.path)
            var candidates: [URL] = []
            if let path = info.path { candidates.append(URL(fileURLWithPath: path)) }
            if let name = info.name, !name.isEmpty {
                for ext in ["png", "jpg", "jpeg"] {
                    candidates.append(appURL.appendingPathComponent("\(name).\(ext)"))
                }
            }
            let contents = (try? fm.contentsOfDirectory(at: appURL, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            let icons = contents.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                .sorted { lhs, rhs in
                    ((try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) >
                    ((try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            candidates.append(contentsOf: icons)
            for url in candidates {
                if let data = try? Data(contentsOf: url), data.count <= 2 * 1024 * 1024, UIImage(data: data) != nil {
                    return data
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    /// 从软件源下载指定版本 IPA，按包内 Info.plist 校验 Bundle ID 与源声明一致后返回条目 ID，由调用方直接发起安装方式选择。
    func downloadSourceApp(app: AltStoreApp, version: AltStoreVersion, source: SideloadSource) async -> (itemID: UUID?, error: String?) {
        guard !isBusy else { return (nil, "正在处理，请稍后再试。") }
        guard let url = URL(string: version.downloadURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (nil, "下载链接无效。")
        }
        isBusy = true
        busyText = "下载 \(app.name) \(version.version)…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return (nil, "下载失败：HTTP \(http.statusCode)")
            }
            busyText = "校验 IPA…"
            let info = try SideloadIPAInspector.inspect(tempURL)
            guard info.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame else {
                return (nil, "Bundle ID 不一致（包内 \(info.bundleIdentifier) / 源 \(app.bundleIdentifier)），已拒绝。")
            }
            let item = try SideloadStore.importIPA(from: tempURL, info: info)
            library.insert(item, at: 0)
            try SideloadStore.saveLibrary(library)
            if let iconData = await Task.detached(priority: .utility, operation: {
                Self.extractIconData(fromIPAAt: tempURL)
            }).value {
                AppIconStore.shared.storeIconData(iconData, for: item.bundleIdentifier)
            }
            statusMessage = "已下载 \(item.name)，请选择安装方式"
            return (item.id, nil)
        } catch {
            return (nil, "IPA 无效：\(error.localizedDescription)")
        }
    }

    func deleteIPA(_ item: SideloadedIPA) {
        SideloadStore.deleteIPAFile(item)
        library.removeAll { $0.id == item.id }
        try? SideloadStore.saveLibrary(library)
        cancelExpiryNotification(for: item)
    }

    func libraryItem(matching appID: String) -> SideloadedIPA? {
        let target = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        return library.first {
            $0.bundleIdentifier.caseInsensitiveCompare(target) == .orderedSame
                || $0.id.uuidString.caseInsensitiveCompare(target) == .orderedSame
        }
    }

    private func isSelfBundleID(_ raw: String) -> Bool {
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return target == "com.ddh.gtgo" || target == "self" || target == "gtgo" || target == "本机"
    }

    func renew(appID: String, silent: Bool = false) async -> Bool {
        let trimmed = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSelfBundleID(trimmed) {
            return await refreshSelfProfile(silent: silent)
        }
        if let installed = installedApps.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(trimmed) == .orderedSame && !$0.isLeftoverData
        }) {
            return await renewInstalledApp(installed, silent: silent)
        }
        if let item = libraryItem(matching: trimmed) {
            return await renewItem(id: item.id, silent: silent)
        }
        let message = "未找到：\(appID)"
        if !silent { errorMessage = message }
        appendRenewalLog(appName: appID, bundleIdentifier: appID, action: "指定续签",
                         success: false, message: message, silent: silent)
        return false
    }

    /// 续签本机已安装但不在 IPA 书库中的侧载应用：
    /// 直接读取已安装的 .app 包重签覆盖，保留原 Bundle ID 与数据容器。
    private func isSelfInstalledApp(_ app: InstalledDeviceApp) -> Bool {
        return app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
            || SelfAppProfile.current().bundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
    }

    /// SideStore Refresh 等价：只下载并安装新的描述文件（misagent），不重签也不重装应用。
    func renewInstalledApp(_ app: InstalledDeviceApp, silent: Bool = false) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理，请稍后再试。" }
            return false
        }
        isBusy = true
        busyText = silent ? "自动续签…" : "更新描述文件…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        return await refreshInstalledAppProfileUnlocked(app, silent: silent)
    }

    private func selfInstalledAppModel() -> InstalledDeviceApp {
        if let existing = installedApps.first(where: { isSelfInstalledApp($0) }) {
            return existing
        }
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? short
        let ownID = Bundle.main.bundleIdentifier ?? "com.ddh.GTGo"
        let profile = SelfAppProfile.current()
        return InstalledDeviceApp(bundleIdentifier: ownID,
                                  name: (info?["CFBundleDisplayName"] as? String) ?? "GT Go",
                                  version: build,
                                  shortVersion: short,
                                  path: Bundle.main.bundlePath,
                                  container: "",
                                  applicationType: "User",
                                  channel: .sideload,
                                  signerIdentity: nil,
                                  teamIdentifier: profile.teamIdentifier,
                                  installDate: nil,
                                  lastUsedDate: nil,
                                  usageBytes: nil,
                                  ownerAppleID: activeAccount?.appleID,
                                  storeFront: nil,
                                  isLeftoverData: false,
                                  profileExpiration: profile.expirationDate)
    }

    func refreshSelfProfile(silent: Bool = false) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理，请稍后再试。" }
            return false
        }
        isBusy = true
        busyText = silent ? "自动续签…" : "更新描述文件…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        return await refreshInstalledAppProfileUnlocked(selfInstalledAppModel(), silent: silent)
    }

    /// SideStore Resign 等价：使用当前安装包/本地已签副本重新签名并覆盖安装（不下载原始 IPA）。
    func resignInstalledApp(_ app: InstalledDeviceApp, silent: Bool = false) async -> Bool {
        if isSelfInstalledApp(app) {
            return await renewSelf(silent: silent)
        }
        guard !isBusy else {
            if !silent { errorMessage = "正在处理，请稍后再试。" }
            return false
        }
        isBusy = true
        busyText = silent ? "自动续签…" : "重签并安装…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        return await renewInstalledAppUnlocked(app, silent: silent)
    }

    /// 重新安装：优先从 IPA 书库的原始安装包重签覆盖；没有原始 IPA 时回退本地已签副本/已安装包。
    func reinstallInstalledApp(_ app: InstalledDeviceApp) async -> Bool {
        if isSelfInstalledApp(app) {
            return await renewSelf(silent: false)
        }
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        if let item = library.first(where: { item in
            item.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                || item.signedBundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
        }), let ipaURL = try? SideloadStore.ipaURL(for: item),
           FileManager.default.fileExists(atPath: ipaURL.path) {
            return await renewItem(id: item.id, silent: false)
        }
        return await resignInstalledApp(app)
    }

    /// 使用指定新包名重签并安装独立应用，迁移旧数据容器后卸载旧应用。
    func renameBundleIdentifier(for app: InstalledDeviceApp, to rawNewID: String) async -> Bool {
        let newID = rawNewID.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard !newID.isEmpty, newID.count <= 155, newID.contains("."),
              newID.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !newID.lowercased().hasPrefix("com.apple."),
              newID.caseInsensitiveCompare(app.bundleIdentifier) != .orderedSame else {
            errorMessage = "Bundle ID 无效或与原包名相同。"
            return false
        }
        if app.bundleIdentifier.lowercased() == "com.ddh.gtgo" || isSelfInstalledApp(app) {
            errorMessage = "不支持修改 GT Go 自身包名。"
            return false
        }
        if installedApps.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(newID) == .orderedSame })
            || library.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(newID) == .orderedSame }) {
            errorMessage = "Bundle ID 已被使用。"
            return false
        }
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "修改包名…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
            SideloadDeviceEngine.closeCachedTunnel()
        }
        do {
            guard let account = accountForInstalledApp(app) else {
                throw SideloadUserError("请先登录签名账号。")
            }
            guard PairingStore.hasClassicPairing else {
                throw SideloadUserError("请先在设置 → 设备配对导入经典配对。")
            }
            guard let sourceURL = renewSourceURL(for: app) else {
                throw SideloadUserError("未找到应用副本，请重新导入 IPA。")
            }
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account
            let existingKeyStore: KeyStore? = {
                guard let file = account.certificateFileName,
                      let data = SideloadStore.loadCertificate(file) else { return nil }
                return try? KeyStore(p12Data: data)
            }()
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: existingKeyStore,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var stored = accounts.first(where: { $0.id == account.id }) {
                stored.certificateFileName = p12Name
                stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                stored.certificateName = ensured.keyStore.certificate.commonName
                stored.certificateExpiry = ensured.keyStore.certificate.notAfter
                stored.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
                try SideloadStore.saveAccounts(accounts)
            }
            pruneDuplicateCertificates(keepingFileName: p12Name,
                                       serial: ensured.keyStore.certificate.serialNumberHex)
            let appURL = sourceURL
            let extensionIDs = BundleIDRewriter.extensionEntries(inAppAt: appURL).map(\.bundleIdentifier)
            let item = SideloadedIPA(id: UUID(),
                                     name: app.name,
                                     bundleIdentifier: app.bundleIdentifier,
                                     version: app.shortVersion.isEmpty ? app.version : app.shortVersion,
                                     fileName: "",
                                     extensionBundleIdentifiers: extensionIDs,
                                     importedAt: Date(),
                                     accountID: account.id,
                                     expirationDate: app.profileExpiration,
                                     lastRenewedAt: nil,
                                     lastError: nil,
                                     certificateSerial: ensured.keyStore.certificate.serialNumberHex,
                                     profileName: nil)
            let pairingPath = try PairingStore.fileURL().path
            let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
            let result = try await SideloadSigningService.resignAndInstall(
                item: item,
                installedAppURL: appURL,
                keyStore: ensured.keyStore,
                team: team,
                session: auth.session,
                portal: portal,
                deviceUDID: udid,
                deviceName: UIDevice.current.name,
                pairingPath: pairingPath,
                matchedInstalledBundleIDs: [app.bundleIdentifier],
                overwriteTargetBundleID: nil,
                bundleIDOverride: newID,
                installMode: .fresh,
                explicitInstallChoice: false,
                preserveBundleIdentifiers: false,
                progress: { [weak self] text in
                    Task { @MainActor in self?.busyText = "修改包名：\(text)" }
                }
            )
            let finalID = result.signedBundleIdentifier
            busyText = "迁移应用数据…"
            var warning: String?
            let snapshot = try? await SideloadDeviceEngine.fetchInstalledAppsSnapshot(pairingPath: pairingPath)
            let newApp = snapshot?.apps.first { $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame }
            if let newApp, !newApp.container.isEmpty, !app.container.isEmpty,
               newApp.container.caseInsensitiveCompare(app.container) != .orderedSame {
                let failure = await Task.detached(priority: .utility) {
                    Self.migrateContainerData(from: app.container, to: newApp.container)
                }.value
                warning = failure
            }
            busyText = "卸载旧应用…"
            try? await SideloadDeviceEngine.uninstall(bundleID: app.bundleIdentifier, pairingPath: pairingPath)
            if let libIndex = library.firstIndex(where: { item in
                item.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                    || item.signedBundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }) {
                library[libIndex].signedBundleIdentifier = finalID
                library[libIndex].expirationDate = result.profile.expirationDate
                library[libIndex].lastRenewedAt = Date()
                library[libIndex].lastError = nil
                try? SideloadStore.saveLibrary(library)
            }
            _ = await recordInstalledAppAfterInstall(
                result: result,
                itemName: app.name,
                pairingPath: pairingPath,
                snapshotApps: snapshot?.apps,
                fallbackApp: app,
                removedBundleIDs: [app.bundleIdentifier],
                account: account
            )
            SideloadAppCustomizationStore.renameBundleIdentifier(from: app.bundleIdentifier, to: finalID)
            updateAccountAppFlags()
            statusMessage = warning == nil
                ? "已修改包名为 \(finalID)"
                : "已修改包名为 \(finalID)，数据迁移提示：\(warning!)"
            appendRenewalLog(appName: app.name, bundleIdentifier: finalID,
                             action: "修改包名", success: true,
                             message: "已重签安装并修改包名，数据容器已迁移", silent: false)
            return true
        } catch {
            let message = friendly(error)
            errorMessage = message
            appendRenewalLog(appName: app.name, bundleIdentifier: newID,
                             action: "修改包名", success: false, message: message, silent: false)
            return false
        }
    }

    func installedAppCustomization(for app: InstalledDeviceApp) -> SideloadAppCustomization? {
        SideloadAppCustomizationStore.customization(matching: app.bundleIdentifier)
    }

    func hasInstalledAppCustomization(for app: InstalledDeviceApp) -> Bool {
        installedAppCustomization(for: app)?.hasChanges == true
    }

    func customizationSummary(for app: InstalledDeviceApp) -> String? {
        guard let record = installedAppCustomization(for: app), record.hasChanges else { return nil }
        return record.summary
    }

    /// 修改独立应用显示名称：修改前自动备份原应用包，重签覆盖安装并保留数据。
    func renameInstalledAppDisplayName(for app: InstalledDeviceApp, to rawName: String) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            errorMessage = "应用名称不能为空且最多 80 个字符。"
            return false
        }
        return await modifyInstalledAppCustomization(for: app, newName: name, newIcon: nil, actionTitle: "修改名称")
    }

    /// 修改独立应用图标：修改前自动备份原应用包，重签覆盖安装并保留数据。
    func setInstalledAppIcon(for app: InstalledDeviceApp, image: UIImage) async -> Bool {
        await modifyInstalledAppCustomization(for: app, newName: nil, newIcon: image, actionTitle: "修改图标")
    }

    private func canModifyInstalledAppAppearance(_ app: InstalledDeviceApp) -> Bool {
        if isSelfInstalledApp(app) || app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame {
            errorMessage = "不支持修改 GT Go 自身。"
            return false
        }
        if app.channel == .appStore || app.isLeftoverData {
            errorMessage = "仅支持修改独立应用。"
            return false
        }
        return true
    }

    private func modifyInstalledAppCustomization(for app: InstalledDeviceApp,
                                                 newName: String?,
                                                 newIcon: UIImage?,
                                                 actionTitle: String) async -> Bool {
        guard canModifyInstalledAppAppearance(app) else { return false }
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "备份原应用…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
            SideloadDeviceEngine.closeCachedTunnel()
        }
        var stageDir: URL?
        defer { if let stageDir { try? FileManager.default.removeItem(at: stageDir) } }
        do {
            guard let installedURL = installedAppBundleURL(for: app) else {
                throw SideloadUserError("未找到已安装应用包。")
            }
            var record = try await Task.detached(priority: .utility) {
                try SideloadAppCustomizationStore.prepareBackupIfNeeded(for: app.bundleIdentifier,
                                                                      originalName: app.name,
                                                                      installedAppURL: installedURL)
            }.value
            let hadChanges = record.hasChanges
            if let newName {
                record.customName = newName.caseInsensitiveCompare(record.originalName) == .orderedSame ? nil : newName
                record.updatedAt = Date()
            }
            if let newIcon {
                record = try SideloadAppCustomizationStore.storeCustomIcon(from: newIcon, for: record)
            }
            if !hadChanges && !record.hasChanges {
                try? SideloadAppCustomizationStore.save(record)
                statusMessage = "应用名称未改变"
                return true
            }
            busyText = "准备自定义应用…"
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("gtgo-custom-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            stageDir = temp
            let staged = temp.appendingPathComponent(installedURL.lastPathComponent.isEmpty ? "App.app" : installedURL.lastPathComponent,
                                                     isDirectory: true)
            _ = SandboxEscape.shared().grantAccess(installedURL.path)
            try FileManager.default.copyItem(at: installedURL, to: staged)
            try SideloadAppCustomizationStore.apply(record, toAppAt: staged)

            let (result, pairingPath) = try await resignAndInstallInstalledAppForCustomization(
                app: app,
                sourceURL: staged,
                progressPrefix: actionTitle
            )
            if record.hasChanges {
                try SideloadAppCustomizationStore.save(record)
            } else if let existing = SideloadAppCustomizationStore.customization(matching: app.bundleIdentifier) {
                SideloadAppCustomizationStore.delete(existing)
            }
            let updated = await applyInstalledAppCustomizationResult(
                result: result,
                pairingPath: pairingPath,
                app: app,
                displayName: record.hasChanges ? (record.customName ?? record.originalName) : record.originalName,
                customIcon: record.hasChanges && record.hasCustomIcon,
                actionTitle: record.hasChanges ? actionTitle : "还原默认"
            )
            statusMessage = record.hasChanges
                ? "已\(actionTitle)「\(updated.name)」，原应用已备份"
                : "已还原默认应用"
            appendRenewalLog(appName: updated.name, bundleIdentifier: app.bundleIdentifier,
                             action: record.hasChanges ? actionTitle : "还原默认",
                             success: true,
                             message: record.hasChanges ? "修改前已备份原应用包" : "已恢复原应用名称与图标",
                             silent: false)
            return true
        } catch {
            let message = friendly(error)
            errorMessage = message
            appendRenewalLog(appName: app.name, bundleIdentifier: app.bundleIdentifier,
                             action: actionTitle, success: false, message: message, silent: false)
            return false
        }
    }

    /// 使用修改前的原应用备份恢复默认名称与图标，保留当前数据容器。
    func restoreInstalledAppDefaultCustomization(for app: InstalledDeviceApp) async -> Bool {
        guard canModifyInstalledAppAppearance(app) else { return false }
        guard let record = installedAppCustomization(for: app), record.hasChanges else {
            errorMessage = "当前没有可还原的自定义。"
            return false
        }
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "还原默认应用…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
            SideloadDeviceEngine.closeCachedTunnel()
        }
        var stageDir: URL?
        defer { if let stageDir { try? FileManager.default.removeItem(at: stageDir) } }
        do {
            var cleared = record
            cleared.customName = nil
            cleared.hasCustomIcon = false
            cleared.updatedAt = Date()
            let sourceURL: URL
            if let installedURL = installedAppBundleURL(for: app) {
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("gtgo-restore-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                stageDir = temp
                let staged = temp.appendingPathComponent(installedURL.lastPathComponent.isEmpty ? "App.app" : installedURL.lastPathComponent,
                                                         isDirectory: true)
                _ = SandboxEscape.shared().grantAccess(installedURL.path)
                try FileManager.default.copyItem(at: installedURL, to: staged)
                try SideloadAppCustomizationStore.apply(cleared, toAppAt: staged)
                sourceURL = staged
            } else if let backup = try? SideloadAppCustomizationStore.rootDirectory()
                .appendingPathComponent(record.id.uuidString, isDirectory: true)
                .appendingPathComponent("Original.app", isDirectory: true),
                FileManager.default.fileExists(atPath: backup.appendingPathComponent("Info.plist").path) {
                sourceURL = backup
            } else {
                throw SideloadAppCustomizationError.backupMissing
            }
            let (result, pairingPath) = try await resignAndInstallInstalledAppForCustomization(
                app: app,
                sourceURL: sourceURL,
                progressPrefix: "还原默认"
            )
            SideloadAppCustomizationStore.delete(record)
            let updated = await applyInstalledAppCustomizationResult(
                result: result,
                pairingPath: pairingPath,
                app: app,
                displayName: record.originalName,
                customIcon: false,
                actionTitle: "还原默认"
            )
            statusMessage = "已还原默认应用"
            appendRenewalLog(appName: updated.name, bundleIdentifier: app.bundleIdentifier,
                             action: "还原默认", success: true,
                             message: "已从原应用备份恢复默认名称与图标", silent: false)
            return true
        } catch {
            let message = friendly(error)
            errorMessage = message
            appendRenewalLog(appName: app.name, bundleIdentifier: app.bundleIdentifier,
                             action: "还原默认", success: false, message: message, silent: false)
            return false
        }
    }

    private func resignAndInstallInstalledAppForCustomization(app: InstalledDeviceApp,
                                                              sourceURL: URL,
                                                              progressPrefix: String) async throws -> (ResignedInstallResult, String) {
        guard let account = accountForInstalledApp(app) else {
            throw SideloadUserError("请先登录签名账号。")
        }
        guard PairingStore.hasClassicPairing else {
            throw SideloadUserError("请先在设置 → 设备配对导入经典配对。")
        }
        guard let auth = await freshAuthSession(for: account) else {
            throw SideloadUserError("会话已失效，请重新登录。")
        }
        let portal = DeveloperPortal()
        var team = Team(identifier: account.teamIdentifier,
                        name: account.teamName,
                        type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                        account: auth.account)
        team.account = auth.account
        let existingKeyStore: KeyStore? = {
            guard let file = account.certificateFileName,
                  let data = SideloadStore.loadCertificate(file) else { return nil }
            return try? KeyStore(p12Data: data)
        }()
        let ensured = try await SideloadSigningService.ensureKeyStore(
            existing: existingKeyStore,
            localCandidates: SideloadStore.localCertificateCandidates(),
            team: team,
            session: auth.session,
            portal: portal
        )
        let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
        if var stored = accounts.first(where: { $0.id == account.id }) {
            stored.certificateFileName = p12Name
            stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
            stored.certificateName = ensured.keyStore.certificate.commonName
            stored.certificateExpiry = ensured.keyStore.certificate.notAfter
            stored.lastError = nil
            if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
            try SideloadStore.saveAccounts(accounts)
        }
        pruneDuplicateCertificates(keepingFileName: p12Name,
                                   serial: ensured.keyStore.certificate.serialNumberHex)
        let extensionIDs = BundleIDRewriter.extensionEntries(inAppAt: sourceURL).map(\.bundleIdentifier)
        let item = SideloadedIPA(id: UUID(),
                                 name: app.name,
                                 bundleIdentifier: app.bundleIdentifier,
                                 version: app.shortVersion.isEmpty ? app.version : app.shortVersion,
                                 fileName: "",
                                 extensionBundleIdentifiers: extensionIDs,
                                 importedAt: Date(),
                                 accountID: account.id,
                                 expirationDate: app.profileExpiration,
                                 lastRenewedAt: nil,
                                 lastError: nil,
                                 certificateSerial: ensured.keyStore.certificate.serialNumberHex,
                                 profileName: nil)
        let pairingPath = try PairingStore.fileURL().path
        let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
        let result = try await SideloadSigningService.resignAndInstall(
            item: item,
            installedAppURL: sourceURL,
            keyStore: ensured.keyStore,
            team: team,
            session: auth.session,
            portal: portal,
            deviceUDID: udid,
            deviceName: UIDevice.current.name,
            pairingPath: pairingPath,
            matchedInstalledBundleIDs: [app.bundleIdentifier],
            overwriteTargetBundleID: app.bundleIdentifier,
            bundleIDOverride: nil,
            installMode: .overwrite,
            explicitInstallChoice: true,
            preserveBundleIdentifiers: true,
            skipCustomization: true,
            progress: { [weak self] text in
                Task { @MainActor in self?.busyText = "\(progressPrefix)：\(text)" }
            }
        )
        return (result, pairingPath)
    }

    private func applyInstalledAppCustomizationResult(result: ResignedInstallResult,
                                                      pairingPath: String,
                                                      app: InstalledDeviceApp,
                                                      displayName: String,
                                                      customIcon: Bool,
                                                      actionTitle: String) async -> InstalledDeviceApp {
        let snapshot = try? await SideloadDeviceEngine.fetchInstalledAppsSnapshot(pairingPath: pairingPath)
        let finalID = result.signedBundleIdentifier
        SideloadStore.saveRefreshedProfile(result.profile.data, for: finalID)
        let fetched = snapshot?.apps.first { $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame }
        var updated = fetched ?? app
        updated.profileExpiration = result.profile.expirationDate
        updated.name = displayName
        updated.iconPath = nil
        updated.iconName = customIcon ? "GTGoCustomIcon60x60" : nil
        installedApps.removeAll { $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame }
        installedApps.append(updated)
        persistInstalledAppCaches()
        if let libIndex = library.firstIndex(where: { item in
            item.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                || item.signedBundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
        }) {
            library[libIndex].expirationDate = result.profile.expirationDate
            library[libIndex].lastRenewedAt = Date()
            library[libIndex].lastError = nil
            try? SideloadStore.saveLibrary(library)
        }
        if let accountIndex = accounts.firstIndex(where: { $0.id == activeAccountID }) {
            accounts[accountIndex].lastRenewedAt = Date()
            accounts[accountIndex].lastError = nil
            try? SideloadStore.saveAccounts(accounts)
        }
        AppContainerIndex.shared.register(apps: installedApps)
        updateAccountAppFlags()
        installedIconCache.removeValue(forKey: app.bundleIdentifier.lowercased())
        installedIconCache.removeValue(forKey: finalID.lowercased())
        AppIconStore.shared.removeIcon(for: app.bundleIdentifier)
        if finalID.caseInsensitiveCompare(app.bundleIdentifier) != .orderedSame {
            AppIconStore.shared.removeIcon(for: finalID)
        }
        _ = await loadInstalledAppIcon(for: updated)
        return updated
    }

    private nonisolated static func migrateContainerData(from oldPath: String, to newPath: String) -> String? {
        let fm = FileManager.default
        let sandbox = SandboxEscape.shared()
        guard !oldPath.isEmpty, !newPath.isEmpty else { return "容器路径为空" }
        _ = sandbox.grantAccess(oldPath)
        _ = sandbox.grantAccess(newPath)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: oldPath, isDirectory: &isDir), isDir.boolValue else { return "原数据容器不可访问" }
        guard fm.fileExists(atPath: newPath, isDirectory: &isDir), isDir.boolValue else { return "新数据容器不可访问" }
        let skipped: Set<String> = [".com.apple.mobile_container_manager.metadata.plist",
                                    ".com.apple.mobile_container_manager.identity"]
        func copyTree(_ src: URL, _ dst: URL) throws {
            _ = sandbox.grantAccess(src.path)
            _ = sandbox.grantAccess(dst.path)
            let items = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [])
            for item in items {
                if skipped.contains(item.lastPathComponent) { continue }
                let target = dst.appendingPathComponent(item.lastPathComponent)
                let isItemDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isItemDir {
                    var targetIsDir: ObjCBool = false
                    if fm.fileExists(atPath: target.path, isDirectory: &targetIsDir), targetIsDir.boolValue {
                        try copyTree(item, target)
                    } else {
                        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                        try fm.copyItem(at: item, to: target)
                    }
                } else {
                    if fm.fileExists(atPath: target.path) { try? fm.removeItem(at: target) }
                    try fm.copyItem(at: item, to: target)
                }
            }
        }
        do {
            try copyTree(URL(fileURLWithPath: oldPath, isDirectory: true),
                         URL(fileURLWithPath: newPath, isDirectory: true))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func refreshInstalledAppProfileUnlocked(_ app: InstalledDeviceApp, silent: Bool) async -> Bool {
        activeRenewBundleID = app.bundleIdentifier
        defer { if activeRenewBundleID == app.bundleIdentifier { activeRenewBundleID = nil } }
        let logAction = isSelfInstalledApp(app) ? "本机续签" : "更新描述文件"
        do {
            guard let account = accountForInstalledApp(app) else {
                throw SideloadUserError("请先登录签名账号。")
            }
            guard PairingStore.hasClassicPairing else {
                throw SideloadUserError("请先在设置 → 设备配对导入经典配对。")
            }
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account
            let existingKeyStore: KeyStore? = {
                guard let file = account.certificateFileName,
                      let data = SideloadStore.loadCertificate(file) else { return nil }
                return try? KeyStore(p12Data: data)
            }()
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: existingKeyStore,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var stored = accounts.first(where: { $0.id == account.id }) {
                stored.certificateFileName = p12Name
                stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                stored.certificateName = ensured.keyStore.certificate.commonName
                stored.certificateExpiry = ensured.keyStore.certificate.notAfter
                stored.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
                try SideloadStore.saveAccounts(accounts)
            }
            let pairingPath = try PairingStore.fileURL().path
            let bundleURL = installedAppBundleURL(for: app)
            let extensionIDs = bundleURL.map {
                BundleIDRewriter.extensionEntries(inAppAt: $0).map(\.bundleIdentifier)
            } ?? []
            let refreshed = try await SideloadSigningService.fetchFreshProvisioningProfilesForRefresh(
                mainBundleID: app.bundleIdentifier,
                extensionBundleIDs: extensionIDs,
                team: team,
                session: auth.session,
                portal: portal,
                progress: { [weak self] text in
                    Task { @MainActor in self?.busyText = "\(app.name)：\(text)" }
                }
            )
            busyText = "安装描述文件…"
            try await SideloadDeviceEngine.installProvisioningProfiles(
                refreshed.profiles.map(\.data),
                pairingPath: pairingPath
            )
            for profile in refreshed.profiles {
                SideloadStore.saveRefreshedProfile(profile.data, for: profile.bundleIdentifier)
            }
            SideloadStore.saveRefreshedProfile(refreshed.main.data, for: app.bundleIdentifier)
            if let appIndex = installedApps.firstIndex(where: {
                $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }) {
                installedApps[appIndex].profileExpiration = refreshed.main.expirationDate
                installedApps[appIndex].teamIdentifier = refreshed.main.teamIdentifier
                persistInstalledAppCaches()
                AppContainerIndex.shared.register(apps: installedApps)
                updateAccountAppFlags()
            }
            if let libIndex = library.firstIndex(where: { item in
                item.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                    || item.signedBundleIdentifier?.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
            }) {
                library[libIndex].expirationDate = refreshed.main.expirationDate
                library[libIndex].lastRenewedAt = Date()
                library[libIndex].lastError = nil
                library[libIndex].accountID = account.id
                library[libIndex].certificateSerial = ensured.keyStore.certificate.serialNumberHex
                library[libIndex].profileName = refreshed.main.name
                try? SideloadStore.saveLibrary(library)
            }
            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastRenewedAt = Date()
                accounts[accountIndex].lastError = nil
                try? SideloadStore.saveAccounts(accounts)
            }
            statusMessage = "已更新 \(app.name) 描述文件"
            appendRenewalLog(
                appName: app.name,
                bundleIdentifier: app.bundleIdentifier,
                action: logAction,
                success: true,
                message: "已更新描述文件，有效期至 \(renewalDateText(refreshed.main.expirationDate))",
                silent: silent
            )
            rescheduleNotifications()
            return true
        } catch {
            let message = friendly(error)
            appendRenewalLog(
                appName: app.name,
                bundleIdentifier: app.bundleIdentifier,
                action: logAction,
                success: false,
                message: message,
                silent: silent
            )
            if !silent { errorMessage = message }
            else if notificationsEnabled {
                postLocalNotification(title: "自动续签失败",
                                      body: "\(app.name)：\(message)",
                                      identifier: "sideload.auto.fail.\(app.bundleIdentifier)",
                                      userInfo: ["bundleID": app.bundleIdentifier])
            }
            return false
        }
    }

    private func renewInstalledAppUnlocked(_ app: InstalledDeviceApp, silent: Bool) async -> Bool {
        activeRenewBundleID = app.bundleIdentifier
        defer { if activeRenewBundleID == app.bundleIdentifier { activeRenewBundleID = nil } }
        let logAction = "重签并安装"
        do {
            guard let account = accountForInstalledApp(app) else {
                throw SideloadUserError("请先登录签名账号。")
            }
            guard PairingStore.hasClassicPairing else {
                throw SideloadUserError("请先在设置 → 设备配对导入经典配对。")
            }
            guard let sourceURL = renewSourceURL(for: app) else {
                throw SideloadUserError("未找到应用副本，请重新导入 IPA。")
            }
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account
            let existingKeyStore: KeyStore? = {
                guard let file = account.certificateFileName,
                      let data = SideloadStore.loadCertificate(file) else { return nil }
                return try? KeyStore(p12Data: data)
            }()
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: existingKeyStore,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var stored = accounts.first(where: { $0.id == account.id }) {
                stored.certificateFileName = p12Name
                stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                stored.certificateName = ensured.keyStore.certificate.commonName
                stored.certificateExpiry = ensured.keyStore.certificate.notAfter
                stored.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
                try SideloadStore.saveAccounts(accounts)
            }
            pruneDuplicateCertificates(keepingFileName: p12Name,
                                       serial: ensured.keyStore.certificate.serialNumberHex)

            let appURL = sourceURL
            let extensionIDs = BundleIDRewriter.extensionEntries(inAppAt: appURL).map(\.bundleIdentifier)
            let item = SideloadedIPA(id: UUID(),
                                     name: app.name,
                                     bundleIdentifier: app.bundleIdentifier,
                                     version: app.shortVersion.isEmpty ? app.version : app.shortVersion,
                                     fileName: "",
                                     extensionBundleIdentifiers: extensionIDs,
                                     importedAt: Date(),
                                     accountID: account.id,
                                     expirationDate: app.profileExpiration,
                                     lastRenewedAt: nil,
                                     lastError: nil,
                                     certificateSerial: ensured.keyStore.certificate.serialNumberHex,
                                     profileName: nil)
            let pairingPath = try PairingStore.fileURL().path
            let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
            let result = try await SideloadSigningService.resignAndInstall(
                item: item,
                installedAppURL: appURL,
                keyStore: ensured.keyStore,
                team: team,
                session: auth.session,
                portal: portal,
                deviceUDID: udid,
                deviceName: UIDevice.current.name,
                pairingPath: pairingPath,
                matchedInstalledBundleIDs: [app.bundleIdentifier],
                overwriteTargetBundleID: app.bundleIdentifier,
                installMode: .overwrite,
                explicitInstallChoice: true,
                preserveBundleIdentifiers: true,
                progress: { [weak self] text in
                    Task { @MainActor in self?.busyText = "\(app.name)：\(text)" }
                }
            )
            _ = await recordInstalledAppAfterInstall(
                result: result,
                itemName: app.name,
                pairingPath: pairingPath,
                fallbackApp: app,
                account: account
            )
            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastRenewedAt = Date()
                accounts[accountIndex].lastError = nil
                try? SideloadStore.saveAccounts(accounts)
            }
            statusMessage = (silent ? "已自动续签 " : "已续签并安装 ") + app.name
            appendRenewalLog(
                appName: app.name,
                bundleIdentifier: app.bundleIdentifier,
                action: logAction,
                success: true,
                message: "已重签并安装，有效期至 \(renewalDateText(result.profile.expirationDate))",
                silent: silent
            )
            rescheduleNotifications()
            if !silent {
                presentTrustGuideIfNeeded(account: account, appName: app.name)
            }
            return true
        } catch {
            let message = friendly(error)
            appendRenewalLog(
                appName: app.name,
                bundleIdentifier: app.bundleIdentifier,
                action: logAction,
                success: false,
                message: message,
                silent: silent
            )
            if !silent { errorMessage = message }
            else if notificationsEnabled {
                postLocalNotification(title: "自动续签失败",
                                      body: "\(app.name)：\(message)",
                                      identifier: "sideload.auto.fail.\(app.bundleIdentifier)",
                                      userInfo: ["bundleID": app.bundleIdentifier])
            }
            return false
        }
    }

    /// 续签应用包来源：优先 GTGo 本地已签副本，其次尝试已安装 .app（授权后），
    /// 最后尝试 SideStore 的应用缓存，整个过程不再要求用户重新提供 IPA。
    private func renewSourceURL(for app: InstalledDeviceApp) -> URL? {
        let fm = FileManager.default
        if !app.path.isEmpty {
            let sandbox = SandboxEscape.shared()
            _ = sandbox.grantAccess(app.path)
            _ = sandbox.grantAccess((app.path as NSString).deletingLastPathComponent)
            if fm.fileExists(atPath: app.path + "/Info.plist") {
                return URL(fileURLWithPath: app.path, isDirectory: true)
            }
        }
        if let backup = SideloadStore.appBackupURL(for: app.bundleIdentifier) {
            return backup
        }
        return findExternalCachedAppBundle(for: app.bundleIdentifier)
    }

    private func bundleIdentifierMatches(_ cached: String, _ target: String) -> Bool {
        let a = cached.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if a == b { return true }
        // 安装后的包名可能带团队后缀（如 >.A8Z56T9V7S），缓存副本保留原始或已签包名。
        return b.hasPrefix(a + ".") || a.hasPrefix(b + ".")
    }

    private func findExternalCachedAppBundle(for bundleID: String) -> URL? {
        guard SandboxEscape.shared().available else { return nil }
        let fm = FileManager.default
        let sandbox = SandboxEscape.shared()
        func bundle(at url: URL) -> URL? {
            _ = sandbox.grantAccess(url.path)
            let infoURL = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: infoURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let cachedID = plist["CFBundleIdentifier"] as? String else { return nil }
            return bundleIdentifierMatches(cachedID, bundleID) ? url : nil
        }
        // SideStore 把已安装应用缓存在共享 App Group / Application Support 的 Apps 目录。
        let groupRoot = "/private/var/mobile/Containers/Shared/AppGroup"
        if let groups = wq_hotdog_list_dir(groupRoot) as? [String] {
            for group in groups {
                let apps = URL(fileURLWithPath: group, isDirectory: true)
                    .appendingPathComponent("Apps", isDirectory: true)
                if let found = bundle(at: apps.appendingPathComponent(bundleID, isDirectory: true)
                    .appendingPathComponent("App.app", isDirectory: true)) {
                    return found
                }
                let payloads = apps.appendingPathComponent("Payloads", isDirectory: true)
                _ = sandbox.grantAccess(payloads.path)
                if let dirs = try? fm.contentsOfDirectory(at: payloads, includingPropertiesForKeys: nil) {
                    for dir in dirs {
                        if let found = bundle(at: dir.appendingPathComponent("App.app", isDirectory: true)) {
                            return found
                        }
                    }
                }
            }
        }
        // 兼容未启用 App Group 的 SideStore：Application Support/Apps。
        for entry in sandbox.dataContainers() {
            guard let path = entry["path"], !path.isEmpty else { continue }
            let apps = URL(fileURLWithPath: path, isDirectory: true)
                .appendingPathComponent("Library/Application Support/Apps", isDirectory: true)
            if let found = bundle(at: apps.appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent("App.app", isDirectory: true)) {
                return found
            }
        }
        return nil
    }

    private func accountForInstalledApp(_ app: InstalledDeviceApp) -> SideloadAccount? {
        if let team = app.teamIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !team.isEmpty,
           let match = accounts.first(where: { $0.teamIdentifier.uppercased() == team }) {
            return match
        }
        let owner = ownerAppleID(for: app) ?? app.ownerAppleID ?? ""
        if !owner.isEmpty,
           let match = accounts.first(where: { $0.appleID.caseInsensitiveCompare(owner) == .orderedSame }) {
            return match
        }
        return activeAccount
    }

    private func selfRenewDue(force: Bool = false) -> Bool {
        guard SelfAppProfile.current().bundleIdentifier?.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame else {
            return false
        }
        if force { return true }
        guard let expiry = SelfAppProfile.current().expirationDate else { return false }
        return expiry <= Date().addingTimeInterval(Double(renewLeadDays) * 24 * 3600)
    }

    func renewItem(id: UUID,
                   silent: Bool = false,
                   bundleIDOverride: String? = nil,
                   forceBundleIDConfirmation: Bool = false) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理，请稍后再试。" }
            return false
        }
        isBusy = true
        busyText = silent ? "自动续签…" : "重签并安装…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        return await renewItemUnlocked(id: id,
                                       silent: silent,
                                       bundleIDOverride: bundleIDOverride,
                                       forceBundleIDConfirmation: forceBundleIDConfirmation)
    }

    private func dueInstalledExtras(force: Bool) -> [InstalledDeviceApp] {
        let lead = Date().addingTimeInterval(Double(renewLeadDays) * 24 * 3600)
        return managedInstalledSideloadApps.filter { app in
            guard !isSelfInstalledApp(app) else { return false }
            if force { return true }
            guard let expiry = app.profileExpiration else { return false }
            return expiry <= lead
        }
    }

    @discardableResult
    func renewAll(force: Bool, silent: Bool) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理，请稍后再试。" }
            return false
        }
        let ids = force
            ? library.filter { libraryItemIsInstalled($0) }.map(\.id)
            : dueItemIDs()
        let extras = dueInstalledExtras(force: force)
        let includeSelf = selfRenewDue(force: force)
        guard !ids.isEmpty || !extras.isEmpty || includeSelf else {
            if !silent { statusMessage = "没有需要续签的应用" }
            return true
        }
        let total = ids.count + extras.count + (includeSelf ? 1 : 0)
        isBusy = true
        busyText = silent ? "后台续签 \(total) 个…" : "续签 \(total) 个应用…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        var failed = 0
        if !ids.isEmpty {
            let result = await renewItems(ids: ids, silent: silent, title: nil)
            failed += result.failed
        }
        for app in extras {
            if Task.isCancelled { break }
            let ok = await refreshInstalledAppProfileUnlocked(app, silent: silent)
            if !ok { failed += 1 }
        }
        // 自续签安装会结束当前进程，必须放在最后且先释放忙碌状态。
        var selfOK = true
        if includeSelf {
            isBusy = false
            busyText = nil
            selfOK = await refreshSelfProfile(silent: silent)
        }
        if silent && failed > 0, notificationsEnabled {
            postLocalNotification(title: "自动续签未完成",
                                  body: "\(failed) 个续签失败，请打开 GT Go。",
                                  identifier: "sideload.auto.fail.\(UUID().uuidString)",
                                  userInfo: [:])
        }
        return failed == 0 && selfOK
    }

    private func refreshHourlyAutoRenewScheduler() {
        SideloadRenewScheduler.scheduleIfNeeded()
        guard autoRenewSchedulerActive else {
            hourlyRenewTimer?.invalidate()
            hourlyRenewTimer = nil
            lastHourlyProbeHour = nil
            return
        }
        if hourlyRenewTimer == nil { scheduleNextHourlyProbe() }
    }

    private func scheduleNextHourlyProbe() {
        hourlyRenewTimer?.invalidate()
        hourlyRenewTimer = nil
        guard autoRenewSchedulerActive else { return }
        let calendar = Calendar.current
        let now = Date()
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let next = calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? now.addingTimeInterval(3600)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.hourlyProbeTimerFired()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        hourlyRenewTimer = timer
    }

    private func hourlyProbeTimerFired() async {
        hourlyRenewTimer = nil
        scheduleNextHourlyProbe()
        await performHourlyAutoRenewProbe()
    }

    private static func isRenewalLogAction(_ action: String) -> Bool {
        action.contains("续签") || action == "更新描述文件" || action == "重签并安装"
    }

    private func hasCompletedRenewalToday(now: Date = Date()) -> Bool {
        let calendar = Calendar.current
        return renewalLogs.contains { entry in
            entry.success && calendar.isDate(entry.date, inSameDayAs: now)
                && Self.isRenewalLogAction(entry.action)
        }
    }

    private func scheduleSkipReason(now: Date) -> String? {
        guard autoRenewEnabled, scheduledRenewal != .off else { return "自动续签已关闭" }
        if scheduledRenewal == .custom, !SideloadScheduleConfig.window().contains(now) {
            return "当前不在自定义续签时间窗口内"
        }
        let interval = SideloadScheduleConfig.interval()
        if let last = defaults.object(forKey: SideloadSettingsKeys.lastScheduledRun) as? Date {
            let elapsed = now.timeIntervalSince(last)
            if elapsed < interval {
                let remaining = max(interval - elapsed, 60)
                let hours = Int(ceil(remaining / 3600))
                if hours > 24 {
                    return "未到定时续签间隔（约 \(Int(ceil(Double(hours) / 24))) 天后）"
                }
                return "未到定时续签间隔（约 \(hours) 小时后）"
            }
        }
        return nil
    }

    /// 自动续签每次被跳过都写入续签日志，按「小时 + 原因」去重，避免同一原因在
    /// 前台/定时探测中重复刷屏；原因变化或跨小时后会再次记录。
    private func logAutoRenewSkip(_ reason: String, now: Date = Date()) {
        let calendar = Calendar.current
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let signature = "\(Int(hourStart.timeIntervalSince1970))|\(reason)"
        if defaults.string(forKey: SideloadSettingsKeys.lastAutoRenewSkipSignature) == signature {
            return
        }
        defaults.set(signature, forKey: SideloadSettingsKeys.lastAutoRenewSkipSignature)
        appendRenewalLog(appName: "GT Go",
                         bundleIdentifier: "",
                         action: "自动续签跳过",
                         success: false,
                         message: reason,
                         silent: true)
    }

    private func performHourlyAutoRenewProbe(ignoreHourlyDedupe: Bool = false) async {
        guard autoRenewSchedulerActive else { return }
        guard !hourlyProbeActive else { return }
        if isBusy {
            logAutoRenewSkip("正在执行其他任务，本次跳过")
            return
        }
        let now = Date()
        let calendar = Calendar.current
        if hasCompletedRenewalToday(now: now) {
            logAutoRenewSkip("今日已成功续期，本次跳过", now: now)
            return
        }
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        if !ignoreHourlyDedupe, lastHourlyProbeHour == hourStart { return }
        lastHourlyProbeHour = hourStart
        if let reason = scheduleSkipReason(now: now) {
            logAutoRenewSkip(reason, now: now)
            return
        }
        guard PairingStore.hasClassicPairing else {
            logAutoRenewSkip("未导入经典配对文件，请先在设置 → 设备配对导入", now: now)
            return
        }
        guard !accounts.isEmpty else {
            logAutoRenewSkip("尚未登录 Apple ID", now: now)
            return
        }
        let ids = Array(Set(dueItemIDs(now: now) + scheduledItemIDs(now: now)))
        let extras = dueInstalledExtras(force: false)
        let includeSelf = selfRenewDue(force: false)
        guard !ids.isEmpty || !extras.isEmpty || includeSelf else {
            logAutoRenewSkip("当前没有到期或达到定时周期的应用", now: now)
            return
        }
        guard await AppUpdateService.appleReachable() else {
            logAutoRenewSkip("Apple 服务网络不可达", now: now)
            return
        }
        guard LocalLoopback.hasUsableInterface else {
            logAutoRenewSkip("本机回环接口不可用（需连接 Wi-Fi 或个人热点）", now: now)
            return
        }
        let loopback = await NetworkStatus.probe(timeout: 1.5)
        guard loopback.reachable else {
            logAutoRenewSkip("本机回环连接不可用", now: now)
            return
        }
        guard !hourlyProbeActive else { return }
        if isBusy {
            logAutoRenewSkip("正在执行其他任务，本次跳过", now: now)
            return
        }
        if hasCompletedRenewalToday() {
            logAutoRenewSkip("今日已成功续期，本次跳过", now: now)
            return
        }

        hourlyProbeActive = true
        let previousStatus = statusMessage
        let previousError = errorMessage
        let previousBusyText = busyText
        let previousIsBusy = isBusy
        suppressSilentRenewNotifications = true
        defer {
            suppressSilentRenewNotifications = false
            hourlyProbeActive = false
            isBusy = previousIsBusy
            busyText = previousBusyText
            statusMessage = previousStatus
            errorMessage = previousError
        }
        defaults.set(Date(), forKey: SideloadSettingsKeys.lastScheduledRun)
        isBusy = true
        busyText = nil
        if !ids.isEmpty {
            _ = await renewItems(ids: ids, silent: true, title: nil)
        }
        for app in extras {
            if Task.isCancelled { break }
            _ = await refreshInstalledAppProfileUnlocked(app, silent: true)
        }
        if includeSelf, !Task.isCancelled {
            isBusy = false
            busyText = nil
            _ = await refreshSelfProfile(silent: true)
        }
        if Task.isCancelled {
            logAutoRenewSkip("后台续签任务被系统中断", now: now)
        }
        SideloadRenewScheduler.scheduleIfNeeded()
    }

    func performScheduledRenewal() async -> Bool {
        await performHourlyAutoRenewProbe()
        return true
    }

    private func renewItems(ids: [UUID], silent: Bool, title: String?) async -> (success: Int, failed: Int) {
        var success = 0
        var failed = 0
        for id in ids {
            if Task.isCancelled { break }
            let ok = await renewItemUnlocked(id: id, silent: silent)
            if ok { success += 1 } else { failed += 1 }
        }
        if success > 0, !silent {
            statusMessage = "已续签 \(success) 个" + (failed > 0 ? "，\(failed) 个失败" : "")
        }
        return (success, failed)
    }

    private func renewItemUnlocked(id: UUID,
                                   silent: Bool,
                                   bundleIDOverride: String? = nil,
                                   forceBundleIDConfirmation: Bool = false) async -> Bool {
        guard let index = library.firstIndex(where: { $0.id == id }) else { return false }
        var item = library[index]
        activeInstallItemID = id
        defer {
            if activeInstallItemID == id { activeInstallItemID = nil }
        }

        #if DEBUG
        if isDemoMode {
            item.expirationDate = Date().addingTimeInterval(7 * 24 * 3600)
            item.lastRenewedAt = Date()
            item.lastError = nil
            library[index] = item
            try? SideloadStore.saveLibrary(library)
            if silent { statusMessage = "已自动续签 \(item.name)" }
            appendRenewalLog(
                appName: item.name,
                bundleIdentifier: item.bundleIdentifier,
                action: "书库续签",
                success: true,
                message: "演示：已更新描述，有效期至 \(renewalDateText(item.expirationDate))",
                silent: silent
            )
            rescheduleNotifications()
            return true
        }
        #endif

        if let installed = installedApps.first(where: { app in
            !app.isLeftoverData && (app.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame
                || app.bundleIdentifier.caseInsensitiveCompare(item.signedBundleIdentifier ?? "") == .orderedSame)
        }) {
            // 已安装应用按 SideStore Refresh 只更新描述文件，不重签重装。
            if await refreshInstalledAppProfileUnlocked(installed, silent: silent) { return true }
            return false
        }
        do {
            guard let account = account(for: item) else {
                throw SideloadUserError("请先登录 Apple ID。")
            }
            guard PairingStore.hasClassicPairing else {
                throw SideloadUserError("请先在设置 → 设备配对导入经典配对。")
            }
            return await tryRenewUsingDevice(item: item,
                                             index: index,
                                             account: account,
                                             silent: silent,
                                             requestedBundleID: bundleIDOverride,
                                             forceBundleIDConfirmation: forceBundleIDConfirmation)
        } catch {
            item.lastError = friendly(error)
            library[index] = item
            try? SideloadStore.saveLibrary(library)
            appendRenewalLog(
                appName: item.name,
                bundleIdentifier: item.bundleIdentifier,
                action: "书库续签",
                success: false,
                message: item.lastError ?? "未知错误",
                silent: silent
            )
            if !silent { errorMessage = item.lastError }
            else if notificationsEnabled {
                postLocalNotification(title: "自动续签失败",
                                      body: "\(item.name)：\(item.lastError ?? "未知错误")",
                                      identifier: "sideload.auto.fail.\(item.id.uuidString)",
                                      userInfo: ["bundleID": item.bundleIdentifier])
            }
            return false
        }
    }

    private func tryRenewUsingDevice(item: SideloadedIPA,
                                     index: Int,
                                     account: SideloadAccount,
                                     silent: Bool,
                                     requestedBundleID: String? = nil,
                                     forceBundleIDConfirmation: Bool = false) async -> Bool {
        var updated = item
        defer { SideloadDeviceEngine.closeCachedTunnel() }
        do {
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account

            let existingKeyStore: KeyStore? = {
                guard let file = account.certificateFileName,
                      let data = SideloadStore.loadCertificate(file) else { return nil }
                return try? KeyStore(p12Data: data)
            }()
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: existingKeyStore,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var storedAccount = accounts.first(where: { $0.id == account.id }) {
                storedAccount.certificateFileName = p12Name
                storedAccount.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                storedAccount.certificateName = ensured.keyStore.certificate.commonName
                storedAccount.certificateExpiry = ensured.keyStore.certificate.notAfter
                storedAccount.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == storedAccount.id }) {
                    accounts[idx] = storedAccount
                }
                try SideloadStore.saveAccounts(accounts)
            }

            let pairingPath = try PairingStore.fileURL().path
            let installedSnapshot = (try? await SideloadDeviceEngine.fetchInstalledApps(pairingPath: pairingPath)) ?? []
            let matches = installedMatches(for: item, installed: installedSnapshot)
            var installMode: SideloadInstallMode = .overwrite
            var explicitChoice = false
            let signedTarget = item.signedBundleIdentifier.map { $0.lowercased() }
            let targetMatch = matches.first(where: { signedTarget == $0.bundleIdentifier.lowercased() })
                ?? matches.first(where: { $0.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame })
                ?? matches.first
            if !silent, let targetMatch {
                guard let choice = await askInstallChoice(appName: item.name,
                                                         installed: targetMatch,
                                                         matchCount: matches.count) else {
                    statusMessage = "已取消安装 \(item.name)"
                    appendRenewalLog(appName: item.name, bundleIdentifier: item.bundleIdentifier,
                                     action: "书库续签", success: false, message: "用户取消续签",
                                     silent: silent)
                    return false
                }
                installMode = choice
                explicitChoice = true
            }
            let requestedTrimmed = requestedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasRequestedOverride = !(requestedTrimmed?.isEmpty ?? true)
            var bundleIDOverride: String? = hasRequestedOverride ? requestedTrimmed : nil
            let preservingInstalledBundleID = targetMatch != nil && !(explicitChoice && installMode == .fresh)
            let ipaURL = try SideloadStore.ipaURL(for: item)
            guard FileManager.default.fileExists(atPath: ipaURL.path) else {
                throw SideloadUserError("原始 IPA 已丢失，请重新导入。")
            }
            var extensionIDs = item.extensionBundleIdentifiers
            if extensionIDs.isEmpty,
               let inspected = try? SideloadIPAInspector.inspect(ipaURL) {
                extensionIDs = inspected.extensionBundleIdentifiers
            }
            let needsBundleIDPrompt = !silent && !hasRequestedOverride && !preservingInstalledBundleID
                && (confirmBundleIDOnInstall || forceBundleIDConfirmation)
            let needsExtensionPrompt = !silent && !preservingInstalledBundleID && !extensionIDs.isEmpty
            var sharedMainProfileForExtensions = true
            if needsBundleIDPrompt || needsExtensionPrompt {
                var defaultID = targetMatch?.bundleIdentifier
                    ?? item.signedBundleIdentifier
                    ?? item.bundleIdentifier
                if explicitChoice && installMode == .fresh {
                    defaultID = BundleIDRewriter.freshMainCandidates(
                        original: item.bundleIdentifier,
                        teamIdentifier: team.identifier,
                        excluding: Set(matches.map { $0.bundleIdentifier })
                    ).first ?? defaultID
                }
                guard let confirmation = await askInstallConfirmation(
                    appName: item.name,
                    defaultID: defaultID,
                    originalID: item.bundleIdentifier,
                    teamIdentifier: team.identifier,
                    extensionBundleIDs: needsExtensionPrompt ? extensionIDs : [],
                    showsBundleIDEditor: needsBundleIDPrompt
                ) else {
                    statusMessage = "已取消安装 \(item.name)"
                    appendRenewalLog(appName: item.name, bundleIdentifier: item.bundleIdentifier,
                                     action: "书库续签", success: false, message: "用户取消安装确认",
                                     silent: silent)
                    return false
                }
                if needsBundleIDPrompt { bundleIDOverride = confirmation.bundleID }
                if needsExtensionPrompt {
                    sharedMainProfileForExtensions = confirmation.sharedMainProfileForExtensions
                }
            }
            let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
            let result = try await SideloadSigningService.resignAndInstall(
                item: item,
                ipaURL: ipaURL,
                keyStore: ensured.keyStore,
                team: team,
                session: auth.session,
                portal: portal,
                deviceUDID: udid,
                deviceName: UIDevice.current.name,
                pairingPath: pairingPath,
                matchedInstalledBundleIDs: matches.map(\.bundleIdentifier),
                overwriteTargetBundleID: targetMatch?.bundleIdentifier,
                bundleIDOverride: bundleIDOverride,
                installMode: installMode,
                explicitInstallChoice: explicitChoice,
                preserveBundleIdentifiers: preservingInstalledBundleID,
                sharedMainProfileForExtensions: sharedMainProfileForExtensions,
                progress: { text in
                    Task { @MainActor [weak self] in
                        self?.busyText = "\(item.name)：\(text)"
                    }
                }
            )

            updated = item
            if !extensionIDs.isEmpty { updated.extensionBundleIdentifiers = extensionIDs }
            updated.expirationDate = result.profile.expirationDate
            updated.lastRenewedAt = Date()
            updated.lastError = nil
            updated.accountID = account.id
            updated.certificateSerial = ensured.keyStore.certificate.serialNumberHex
            updated.profileName = result.profile.name
            updated.signedBundleIdentifier = result.didRenameBundleIdentifier ? result.signedBundleIdentifier : nil
            library[index] = updated
            try SideloadStore.saveLibrary(library)

            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastRenewedAt = Date()
                accounts[accountIndex].lastError = nil
                try SideloadStore.saveAccounts(accounts)
            }
            var removedBundleIDs: [String] = []
            if explicitChoice && installMode == .overwrite,
               let targetID = targetMatch?.bundleIdentifier,
               targetID.caseInsensitiveCompare(result.signedBundleIdentifier) != .orderedSame {
                removedBundleIDs.append(targetID)
            }
            _ = await recordInstalledAppAfterInstall(
                result: result,
                itemName: item.name,
                pairingPath: pairingPath,
                removedBundleIDs: removedBundleIDs,
                account: account
            )
            var doneMessage = silent ? "已自动续签 \(item.name)" : "已续签并安装 \(item.name)"
            if result.didRenameBundleIdentifier {
                doneMessage += "（原包名被占，已改用 \(result.signedBundleIdentifier)）"
            }
            if !extensionIDs.isEmpty, !preservingInstalledBundleID {
                doneMessage += sharedMainProfileForExtensions ? "（扩展共用主包名，不额外占用 App ID）" : "（扩展已分别注册包名）"
            }
            statusMessage = doneMessage
            appendRenewalLog(
                appName: updated.name,
                bundleIdentifier: updated.bundleIdentifier,
                action: "书库续签",
                success: true,
                message: "\(doneMessage)，有效期至 \(renewalDateText(result.profile.expirationDate))",
                silent: silent
            )
            rescheduleNotifications()
            if !silent {
                presentTrustGuideIfNeeded(account: account, appName: updated.name)
            }
            return true
        } catch {
            updated.lastError = friendly(error)
            library[index] = updated
            try? SideloadStore.saveLibrary(library)
            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastError = updated.lastError
                try? SideloadStore.saveAccounts(accounts)
            }
            appendRenewalLog(
                appName: updated.name,
                bundleIdentifier: updated.bundleIdentifier,
                action: "书库续签",
                success: false,
                message: updated.lastError ?? "未知错误",
                silent: silent
            )
            if !silent { errorMessage = updated.lastError }
            else if notificationsEnabled {
                postLocalNotification(title: "自动续签失败",
                                      body: "\(item.name)：\(updated.lastError ?? "未知错误")",
                                      identifier: "sideload.auto.fail.\(item.id.uuidString)",
                                      userInfo: ["bundleID": item.bundleIdentifier])
            }
            return false
        }
    }

    // MARK: - 本机应用（快速定向刷新独立应用）

    /// 只刷新已知的侧载独立应用（自身、书库、已签副本与 SideStore 缓存），
    /// 依次读取安装包、SideStore 描述文件、已签副本，取最新到期时间并回写显示的模型，不触发全量扫描。
    func refreshManagedSideloadAppsFast() async {
        guard !isBusy else { return }
        let ownID = Bundle.main.bundleIdentifier ?? "com.ddh.GTGo"
        let ownShort = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let ownBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
        var known = Set<String>()
        known.insert(ownID)
        if let profileID = SelfAppProfile.current().bundleIdentifier, !profileID.isEmpty {
            known.insert(profileID)
        }
        for item in library {
            known.insert(item.bundleIdentifier)
            if let signed = item.signedBundleIdentifier, !signed.isEmpty { known.insert(signed) }
        }
        for app in installedApps where !app.isLeftoverData && app.channel == .sideload {
            known.insert(app.bundleIdentifier)
        }
        for id in SideloadStore.appBackupBundleIDs() { known.insert(id) }
        let previous = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.bundleIdentifier.lowercased(), $0) })
        let accountTeams: [(String, String)] = accounts.map {
            ($0.teamIdentifier.uppercased(), $0.appleID)
        }
        let fast = await Task.detached(priority: .userInitiated) {
            Self.scanManagedSideloadAppsFast(candidateIDs: Array(known),
                                             previous: previous,
                                             ownID: ownID,
                                             ownShort: ownShort,
                                             ownBuild: ownBuild,
                                             accountTeams: accountTeams)
        }.value
        guard !Task.isCancelled else { return }
        if installedAppManagementEnabled {
            var merged = installedApps
            let fastIDs = Set(fast.map { $0.bundleIdentifier.lowercased() })
            for app in fast {
                if let index = merged.firstIndex(where: { $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame }) {
                    merged[index] = app
                } else {
                    merged.append(app)
                }
            }
            // 快速刷新可清理已卸载的侧载条目，但不影响其它已扫描应用。
            merged.removeAll { $0.channel == .sideload && !$0.isLeftoverData && !fastIDs.contains($0.bundleIdentifier.lowercased()) }
            installedApps = applyInstalledAppMetadata(merged)
            installedAppsLastScannedAt = installedAppsLastScannedAt ?? Date()
            persistInstalledAppCaches()
        } else {
            installedApps = fast.map { Self.applyingCurrentAppVersion(to: $0) }
            persistInstalledAppCaches()
        }
        AppContainerIndex.shared.register(apps: installedApps)
    }

    private nonisolated static func scanManagedSideloadAppsFast(candidateIDs: [String],
                                                                 previous: [String: InstalledDeviceApp],
                                                                 ownID: String,
                                                                 ownShort: String,
                                                                 ownBuild: String,
                                                                 accountTeams: [(String, String)]) -> [InstalledDeviceApp] {
        let storeEntries = scanExternalCachedStoreEntries()
        var canonicalByLower: [String: String] = [:]
        for raw in candidateIDs {
            let lower = raw.lowercased()
            if canonicalByLower[lower] == nil { canonicalByLower[lower] = raw }
        }
        for (lower, entry) in storeEntries where canonicalByLower[lower] == nil {
            canonicalByLower[lower] = entry.bundleID
        }
        var allIDs = Set(canonicalByLower.keys)
        for key in storeEntries.keys { allIDs.insert(key) }
        var results: [InstalledDeviceApp] = []
        for lowerID in allIDs {
            let canonicalID = canonicalByLower[lowerID]
                ?? storeEntries[lowerID]?.bundleID
                ?? previous[lowerID]?.bundleIdentifier
                ?? lowerID
            let proxy = gt_ls_proxy_info(canonicalID) as? [String: Any]
            let previousApp = previous[lowerID]
            let isSelf = lowerID == ownID.lowercased()
            let proxyPath = cleanProxyString(proxy?["bundlePath"])
            let proxyName = cleanProxyString(proxy?["localizedName"])
            let lsPath = proxyPath ?? wq_bundle_path_for_id(canonicalID)
            var installedPath = lsPath ?? previousApp?.path ?? ""
            if isSelf && installedPath.isEmpty { installedPath = Bundle.main.bundlePath }
            let previousPathExists: Bool = {
                guard let path = previousApp?.path, !path.isEmpty else { return false }
                _ = SandboxEscape.shared().grantAccess(path)
                return FileManager.default.fileExists(atPath: path)
            }()
            #if DEBUG
            let demoInstalled = ProcessInfo.processInfo.environment["GT_SIDELOAD_DEMO"] != nil && previousApp != nil
            #else
            let demoInstalled = false
            #endif
            guard isSelf || lsPath != nil || proxyName != nil || previousPathExists || demoInstalled else { continue }
            let storeEntry = storeEntries[lowerID]
            let backupURL = SideloadStore.appBackupURL(for: canonicalID)
            let bundlePaths = [installedPath, backupURL?.path ?? "", storeEntry?.appURL.path ?? ""]
                .filter { !$0.isEmpty }
            func infoValue(_ key: String) -> Any? {
                for path in bundlePaths {
                    if let value = infoPlistValue(at: URL(fileURLWithPath: path, isDirectory: true), key: key),
                       let string = value as? String, !string.isEmpty {
                        return string
                    }
                }
                return nil
            }
            var name = cleanProxyString(proxy?["localizedName"])
                ?? (infoValue("CFBundleDisplayName") as? String)
                ?? (infoValue("CFBundleName") as? String)
                ?? previousApp?.name
                ?? canonicalID
            if isSelf, let display = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                name = display
            }
            var shortVersion = cleanProxyString(proxy?["shortVersionString"])
                ?? (infoValue("CFBundleShortVersionString") as? String)
                ?? previousApp?.shortVersion
                ?? ""
            var buildVersion = cleanProxyString(proxy?["bundleVersion"])
                ?? (infoValue("CFBundleVersion") as? String)
                ?? previousApp?.version
                ?? shortVersion
            if isSelf, !ownShort.isEmpty {
                shortVersion = ownShort
                buildVersion = ownBuild.isEmpty ? ownShort : ownBuild
            }
            var selectedExpiry: Date?
            var selectedTeam: String?
            func consider(_ info: (expiration: Date?, team: String?)) {
                guard let expiry = info.expiration else {
                    if selectedTeam == nil, let team = info.team { selectedTeam = team }
                    return
                }
                if selectedExpiry == nil || expiry > selectedExpiry! {
                    selectedExpiry = expiry
                    if let team = info.team { selectedTeam = team }
                } else if selectedTeam == nil, let team = info.team {
                    selectedTeam = team
                }
            }
            for path in bundlePaths {
                consider(embeddedProfileInfo(bundlePath: path))
            }
            if let store = storeEntry {
                consider(latestProvisioningProfile(inStoreDirectory: store.directory))
            }
            if let refreshed = SideloadStore.refreshedProfileURL(for: canonicalID) {
                consider(profileFileInfo(at: refreshed))
            }
            if let old = previousApp {
                if selectedExpiry == nil {
                    consider((old.profileExpiration, old.teamIdentifier))
                } else if selectedTeam == nil {
                    selectedTeam = old.teamIdentifier
                }
            }
            var iconPath = previousApp?.iconPath
            var iconName = previousApp?.iconName
            if iconPath == nil || iconName == nil {
                for path in bundlePaths {
                    let info = embeddedIconInfo(bundlePath: path)
                    if iconPath == nil { iconPath = info.path }
                    if iconName == nil { iconName = info.name }
                    if iconPath != nil && iconName != nil { break }
                }
            }
            var team = selectedTeam ?? cleanProxyString(proxy?["teamIdentifier"]) ?? cleanProxyString(proxy?["teamID"]) ?? previousApp?.teamIdentifier
            if team == nil { team = embeddedProfileInfo(bundlePath: installedPath).team }
            let owner = previousApp?.ownerAppleID
                ?? accountTeams.first(where: { $0.0 == (team ?? "").uppercased() })?.1
                ?? cleanProxyString(proxy?["purchaserAppleID"])
                ?? cleanProxyString(proxy?["ownerAppleID"])
            let app = InstalledDeviceApp(
                bundleIdentifier: canonicalID,
                name: name,
                version: buildVersion.isEmpty ? shortVersion : buildVersion,
                shortVersion: shortVersion,
                path: installedPath,
                container: previousApp?.container ?? "",
                applicationType: "User",
                channel: .sideload,
                signerIdentity: cleanProxyString(proxy?["signerIdentity"]) ?? previousApp?.signerIdentity,
                teamIdentifier: team,
                installDate: previousApp?.installDate,
                lastUsedDate: previousApp?.lastUsedDate,
                usageBytes: previousApp?.usageBytes,
                ownerAppleID: owner,
                storeFront: previousApp?.storeFront,
                isLeftoverData: false,
                profileExpiration: selectedExpiry,
                iconPath: iconPath,
                iconName: iconName
            )
            results.append(app)
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func infoPlistValue(at appURL: URL, key: String) -> Any? {
        guard let plist = readPlist(at: appURL.appendingPathComponent("Info.plist")) else { return nil }
        return plist[key]
    }

    private nonisolated static func profileFileInfo(at url: URL) -> (expiration: Date?, team: String?) {
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(url.path)
        guard let data = try? Data(contentsOf: url), let plist = mobileProvisionPlist(from: data) else {
            return (nil, nil)
        }
        let teams = plist["TeamIdentifier"] as? [String]
        let team = teams?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (plist["ExpirationDate"] as? Date, (team?.isEmpty == false) ? team : nil)
    }

    private nonisolated static func latestProvisioningProfile(inStoreDirectory directory: URL) -> (expiration: Date?, team: String?) {
        let profilesDir = directory.appendingPathComponent("ProvisioningProfiles", isDirectory: true)
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(profilesDir.path)
        guard let files = try? FileManager.default.contentsOfDirectory(at: profilesDir,
                                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                                      options: [.skipsHiddenFiles]) else {
            return (nil, nil)
        }
        let candidates = files.filter { $0.pathExtension.lowercased() == "mobileprovision" }
        var best: (expiration: Date?, team: String?) = (nil, nil)
        for url in candidates {
            _ = sandbox.grantAccess(url.path)
            guard let data = try? Data(contentsOf: url), let plist = mobileProvisionPlist(from: data) else { continue }
            let teams = plist["TeamIdentifier"] as? [String]
            let team = teams?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
            let info = (plist["ExpirationDate"] as? Date, (team?.isEmpty == false) ? team : nil)
            if let expiry = info.0, (best.expiration == nil || expiry > best.expiration!) {
                best = info
            }
        }
        return best
    }

    /// 扫描 SideStore App Group 的 Apps 缓存，按 Bundle ID 建立 App.app 与缓存目录映射（轻量，仅列目录）。
    private nonisolated static func scanExternalCachedStoreEntries() -> [String: (bundleID: String, appURL: URL, directory: URL)] {
        guard SandboxEscape.shared().available else { return [:] }
        let sandbox = SandboxEscape.shared()
        let fm = FileManager.default
        var map: [String: (bundleID: String, appURL: URL, directory: URL)] = [:]
        let groupRoot = "/private/var/mobile/Containers/Shared/AppGroup"
        guard let groups = wq_hotdog_list_dir(groupRoot) as? [String] else { return [:] }
        for group in groups {
            let appsBase = URL(fileURLWithPath: group, isDirectory: true)
                .appendingPathComponent("Apps", isDirectory: true)
            _ = sandbox.grantAccess(appsBase.path)
            guard let dirs = try? fm.contentsOfDirectory(at: appsBase,
                                                         includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles]) else { continue }
            for dir in dirs where dir.pathExtension.lowercased() != "app" && dir.lastPathComponent != "Payloads" {
                let appURL = dir.appendingPathComponent("App.app", isDirectory: true)
                _ = sandbox.grantAccess(appURL.path)
                if let plist = readPlist(at: appURL.appendingPathComponent("Info.plist")),
                   let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty {
                    map[bundleID.lowercased()] = (bundleID, appURL, dir)
                }
                let dirName = dir.lastPathComponent.lowercased()
                if map[dirName] == nil, fm.fileExists(atPath: appURL.path) {
                    map[dirName] = (dir.lastPathComponent, appURL, dir)
                }
            }
        }
        return map
    }

    // MARK: - 本机应用

    func refreshInstalledApps() async {
        guard installedAppManagementEnabled else {
            await refreshManagedSideloadAppsFast()
            return
        }
        #if DEBUG
        if isDemoMode {
            installedApps = Self.demoInstalledApps
            deviceMessage = ""
            installedAppsLastScannedAt = Date()
            return
        }
        #endif
        guard !installedAppsScanning else { return }
        installedAppsScanning = true
        installedAppsProgress = 0.02
        installedAppsStatus = "正在读取应用列表…"
        deviceMessage = ""
        let scanID = UUID()
        activeInstalledAppsScanID = scanID
        let previousApps = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.bundleIdentifier.lowercased(), $0) })
        externalIconLookupAttempted.removeAll()
        let report: @Sendable (String, Double) -> Void = { [weak self] status, progress in
            Task { @MainActor in
                guard let self, self.installedAppsScanning, self.activeInstalledAppsScanID == scanID else { return }
                self.installedAppsStatus = status
                self.installedAppsProgress = max(self.installedAppsProgress, min(1, progress))
            }
        }

        let accountByTeam = accountTeamMap()
        #if targetEnvironment(simulator)
        // 模拟器无设备安装服务，保留本地容器扫描用于界面验证。
        let base = await Task.detached(priority: .userInitiated) {
            let profileMeta = Self.loadInstalledProfileMetadata()
            return Self.scanInstalledAppsFast(report: report,
                                              accountByTeam: accountByTeam,
                                              profileTeamNames: profileMeta.teamNames,
                                              profileExpirationsByBundle: profileMeta.expirationsByBundle,
                                              profileExpirationsByTeam: profileMeta.expirationsByTeam)
        }.value
        guard activeInstalledAppsScanID == scanID else { return }
        if base.apps.isEmpty {
            if installedApps.isEmpty {
                installedApps = []
            }
            deviceMessage = base.error ?? "未读取到用户应用"
            finishInstalledAppsScan(scanID: scanID)
            return
        }
        installedApps = applyInstalledAppMetadata(Self.mergingPreviousMetadata(base.apps, previous: previousApps))
        let measured = await Task.detached(priority: .utility) {
            Self.measureInstalledAppSizes(apps: base.apps, report: report)
        }.value
        guard activeInstalledAppsScanID == scanID else { return }
        let merged = installedApps.map { app -> InstalledDeviceApp in
            var updated = app
            if let bytes = measured[app.bundleIdentifier] {
                updated.usageBytes = bytes
            }
            return updated
        }
        installedApps = applyInstalledAppMetadata(Self.mergingPreviousMetadata(merged, previous: previousApps))
        AppContainerIndex.shared.register(apps: installedApps)
        let now = Date()
        installedAppsLastScannedAt = now
        persistInstalledAppCaches(generatedAt: now)
        updateAccountAppFlags()
        finishInstalledAppsScan(scanID: scanID)
        return
        #else
        // 真机走 installation_proxy：应用列表、签名身份与安装信息由系统安装服务返回，
        // 用于准确区分类别并读取 iTunesMetadata 中的 Apple ID 归属。
        guard PairingStore.hasClassicPairing else {
            installedApps = []
            deviceMessage = "请在设置→设备配对导入经典配对文件"
            finishInstalledAppsScan(scanID: scanID)
            return
        }
        guard LocalLoopback.hasUsableInterface else {
            installedApps = []
            deviceMessage = "需连接 Wi-Fi 或个人热点"
            finishInstalledAppsScan(scanID: scanID)
            return
        }
        do {
            report("正在读取应用列表…", 0.08)
            let pairingPath = try PairingStore.fileURL().path
            let snapshot = try await SideloadDeviceEngine.fetchInstalledAppsSnapshot(pairingPath: pairingPath)
            guard activeInstalledAppsScanID == scanID else { return }
            report("正在统计占用与安装信息…", 0.45)
            let enriched = await Task.detached(priority: .utility) {
                let profileMeta = Self.loadInstalledProfileMetadata()
                return Self.enrichInstalledAppsMetrics(snapshot.apps,
                                                       accountByTeam: accountByTeam,
                                                       profileTeamNames: profileMeta.teamNames,
                                                       profileExpirationsByBundle: profileMeta.expirationsByBundle,
                                                       profileExpirationsByTeam: profileMeta.expirationsByTeam)
            }.value
            guard activeInstalledAppsScanID == scanID else { return }
            report("正在查找残留数据…", 0.82)
            let leftovers = await Task.detached(priority: .utility) {
                Self.scanLeftoverDataApps(allBundleIDs: snapshot.allBundleIdentifiers)
            }.value
            guard activeInstalledAppsScanID == scanID else { return }
            report("正在整理应用列表…", 0.95)
            let merged = Self.mergingPreviousMetadata(enriched + leftovers, previous: previousApps)
            installedApps = applyInstalledAppMetadata(merged)
            report("正在统计应用大小…", 0.90)
            let appsToMeasure = installedApps
            let measured = await Task.detached(priority: .utility) {
                Self.measureInstalledAppSizes(apps: appsToMeasure, report: report)
            }.value
            guard activeInstalledAppsScanID == scanID else { return }
            if !measured.isEmpty {
                installedApps = installedApps.map { app in
                    var updated = app
                    if let bytes = measured[app.bundleIdentifier] { updated.usageBytes = bytes }
                    return updated
                }
            }
            AppContainerIndex.shared.register(apps: installedApps)
            deviceMessage = installedApps.isEmpty ? "未读取到用户应用" : ""
            updateAccountAppFlags()
            let now = Date()
            installedAppsLastScannedAt = now
            persistInstalledAppCaches(generatedAt: now)
        } catch {
            guard activeInstalledAppsScanID == scanID else { return }
            installedApps = []
            deviceMessage = friendly(error)
        }
        finishInstalledAppsScan(scanID: scanID)
        #endif
    }

    private func finishInstalledAppsScan(scanID: UUID) {
        guard activeInstalledAppsScanID == scanID else { return }
        installedAppsCacheStale = false
        installedAppsScanning = false
        installedAppsStatus = ""
        installedAppsProgress = 0
        activeInstalledAppsScanID = nil
    }

    /// 本地快速扫描：数据容器走 hotd0g，名称与安装状态走 LaunchServices 数据库
    /// （原理与 WQ Files 一致），不再等待设备安装服务。
    private nonisolated static func scanInstalledAppsFast(
        report: @escaping @Sendable (String, Double) -> Void,
        accountByTeam: [String: String] = [:],
        profileTeamNames: [String: String] = [:],
        profileExpirationsByBundle: [String: Date] = [:],
        profileExpirationsByTeam: [String: Date] = [:]
    ) -> (apps: [InstalledDeviceApp], error: String?) {
        report("正在整理容器索引…", 0.05)
        let index = AppContainerIndex.shared
        index.ensurePrepared()
        let indexSnapshot = index.snapshot()
        var containerByPath: [String: String] = [:]
        for (rawPath, meta) in indexSnapshot.containers {
            let path = normalizeContainerPath(rawPath)
            guard let bundleID = meta.bundleIdentifier, !bundleID.isEmpty else { continue }
            containerByPath[path] = bundleID
        }
        report("正在读取应用名称…", 0.37)
        let lsPaths = (wq_ls_container_paths(nil) ?? []).map(normalizeContainerPath)
        let lsAvailable = !lsPaths.isEmpty
        var installedEntries: [(bundleID: String, container: String, bundlePath: String?)] = []
        var installedIDs = Set<String>()
        if lsAvailable {
            for path in lsPaths {
                guard let bundleID = wq_bundle_id_for_container(path) ?? containerByPath[path],
                      !bundleID.isEmpty else { continue }
                guard let bundlePath = wq_bundle_path_for_id(bundleID) else { continue }
                let lowerPath = bundlePath.lowercased()
                if lowerPath.hasSuffix(".appex") || bundlePath.contains("/PlugIns/") { continue }
                if bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix("/System/") { continue }
                if !bundlePath.hasPrefix("/private/var/containers/Bundle/Application/")
                    && !bundlePath.hasPrefix("/var/containers/Bundle/Application/") {
                    continue
                }
                if installedIDs.insert(bundleID.lowercased()).inserted {
                    installedEntries.append((bundleID, path, bundlePath))
                }
            }
        }
        if !lsAvailable {
            // 旧系统拿不到 LaunchServices 数据库时，退回数据容器列表，不再卡在设备安装服务。
            for (path, bundleID) in containerByPath {
                if installedIDs.insert(bundleID.lowercased()).inserted {
                    installedEntries.append((bundleID, path, nil))
                }
            }
        }
        var leftoverEntries: [(bundleID: String, container: String)] = []
        for (path, bundleID) in containerByPath {
            if installedIDs.contains(bundleID.lowercased()) { continue }
            if lsAvailable {
                if let bundlePath = wq_bundle_path_for_id(bundleID) {
                    let lowerPath = bundlePath.lowercased()
                    if lowerPath.hasSuffix(".appex") || bundlePath.contains("/PlugIns/") { continue }
                    if bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix("/System/") { continue }
                    if bundlePath.hasPrefix("/private/var/containers/Bundle/Application/")
                        || bundlePath.hasPrefix("/var/containers/Bundle/Application/") {
                        if installedIDs.insert(bundleID.lowercased()).inserted {
                            installedEntries.append((bundleID, path, bundlePath))
                        }
                        continue
                    }
                }
                if bundleID.lowercased().hasPrefix("com.apple.") { continue }
            }
            leftoverEntries.append((bundleID, path))
        }
        report("正在整理应用列表…", 0.44)
        var apps: [InstalledDeviceApp] = []
        let total = max(installedEntries.count + leftoverEntries.count, 1)
        for (index, entry) in installedEntries.enumerated() {
            apps.append(makeInstalledApp(bundleID: entry.bundleID,
                                         container: entry.container,
                                         bundlePath: entry.bundlePath,
                                         forceLeftover: false,
                                         accountByTeam: accountByTeam,
                                         profileTeamNames: profileTeamNames,
                                         profileExpirationsByBundle: profileExpirationsByBundle,
                                         profileExpirationsByTeam: profileExpirationsByTeam))
            if index % 8 == 0 || index == installedEntries.count - 1 {
                report("正在整理应用列表 \(index + 1)/\(total)…", 0.44 + 0.12 * Double(index + 1) / Double(total))
            }
        }
        for (offset, entry) in leftoverEntries.enumerated() {
            let index = installedEntries.count + offset
            apps.append(makeInstalledApp(bundleID: entry.bundleID,
                                         container: entry.container,
                                         bundlePath: nil,
                                         forceLeftover: true,
                                         accountByTeam: accountByTeam,
                                         profileTeamNames: profileTeamNames,
                                         profileExpirationsByBundle: profileExpirationsByBundle,
                                         profileExpirationsByTeam: profileExpirationsByTeam))
            if index % 8 == 0 || index == installedEntries.count + leftoverEntries.count - 1 {
                report("正在整理应用列表 \(index + 1)/\(total)…", 0.44 + 0.12 * Double(index + 1) / Double(total))
            }
        }
        apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let error: String? = (containerByPath.isEmpty && !lsAvailable)
            ? "未找到可读容器，请检查 hotd0g 载体与权限。"
            : nil
        return (apps, error)
    }

    private nonisolated static func normalizeContainerPath(_ raw: String) -> String {
        var path = raw
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasPrefix("/var/") { path = "/private" + path }
        return path
    }

    private nonisolated static func makeInstalledApp(bundleID: String,
                                                     container: String,
                                                     bundlePath: String?,
                                                     forceLeftover: Bool,
                                                     accountByTeam: [String: String] = [:],
                                                     profileTeamNames: [String: String] = [:],
                                                     profileExpirationsByBundle: [String: Date] = [:],
                                                     profileExpirationsByTeam: [String: Date] = [:]) -> InstalledDeviceApp {
        let sandbox = SandboxEscape.shared()
        if !container.isEmpty { _ = sandbox.grantAccess(container) }
        let folderURL = URL(fileURLWithPath: container, isDirectory: true)
        var name = bundleID
        var shortVersion = ""
        var buildVersion = ""
        var hasITunesMetadata = false
        var metadataOwner: String?
        var metadataStoreFront: String?
        let proxy = gt_ls_proxy_info(bundleID) as? [String: Any]
        var resolvedBundlePath = bundlePath ?? ""
        if resolvedBundlePath.isEmpty, let proxyPath = cleanProxyString(proxy?["bundlePath"]) {
            resolvedBundlePath = proxyPath
        }
        let metadataCandidates = Self.metadataCandidates(container: container, bundlePath: resolvedBundlePath)
        for metadataURL in metadataCandidates {
            guard let plist = readPlist(at: metadataURL) else { continue }
            hasITunesMetadata = true
            if metadataOwner == nil { metadataOwner = inferOwnerAppleID(fromPlist: plist) }
            if metadataStoreFront == nil { metadataStoreFront = inferStoreFront(fromPlist: plist) }
            if let itemName = plist["itemName"] as? String, !itemName.isEmpty {
                name = itemName
            } else if let displayName = plist["CFBundleDisplayName"] as? String, !displayName.isEmpty {
                name = displayName
            }
            if shortVersion.isEmpty,
               let version = (plist["bundleShortVersionString"] as? String)
                ?? (plist["CFBundleShortVersionString"] as? String), !version.isEmpty {
                shortVersion = version
            }
            if buildVersion.isEmpty,
               let build = (plist["bundleVersion"] as? String) ?? (plist["CFBundleVersion"] as? String), !build.isEmpty {
                buildVersion = build
            }
            break
        }
        if let proxyName = proxy?["localizedName"] as? String, !proxyName.isEmpty, name == bundleID {
            name = proxyName
        }
        if shortVersion.isEmpty, let version = proxy?["shortVersionString"] as? String, !version.isEmpty {
            shortVersion = version
        }
        if buildVersion.isEmpty, let version = proxy?["bundleVersion"] as? String, !version.isEmpty {
            buildVersion = version
        }
        if metadataStoreFront == nil {
            metadataStoreFront = cleanProxyString(proxy?["storeFront"])
                ?? (proxy?["iTunesMetadata"]).flatMap { inferStoreFront(fromPlist: $0) }
        }
        if !resolvedBundlePath.isEmpty {
            // LaunchServices 已提供名称；只做无授权的 Info.plist 快速尝试。
            let infoURL = URL(fileURLWithPath: resolvedBundlePath).appendingPathComponent("Info.plist")
            if let data = try? Data(contentsOf: infoURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                if let displayName = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String), !displayName.isEmpty {
                    if name == bundleID { name = displayName }
                }
                if shortVersion.isEmpty, let version = plist["CFBundleShortVersionString"] as? String {
                    shortVersion = version
                }
                if buildVersion.isEmpty, let build = plist["CFBundleVersion"] as? String {
                    buildVersion = build
                }
            }
        }
        if let display = wq_container_display_name(bundleID)?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            name = display
        }
        if name.isEmpty { name = bundleID }
        let attrs = try? FileManager.default.attributesOfItem(atPath: container)
        let signerIdentity = (proxy?["signerIdentity"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let signer = (signerIdentity ?? "").lowercased()
        let isEnterpriseSigner = signer.contains("enterprise")
            || signer.contains("provisionsalldevices")
        let profileValidated = proxy?["profileValidated"] as? Bool ?? false
        let isAppStoreVendable = proxy?["isAppStoreVendable"] as? Bool ?? false
        let entitlements = proxy?["entitlements"] as? [String: Any]
        let getTaskAllow = entitlements?["get-task-allow"] as? Bool ?? false
        let bundleLooksUserApp = (bundlePath ?? "").contains("/Bundle/Application/")
        var channel: InstalledAppChannel = .appStore
        if forceLeftover {
            channel = .leftover
        } else if isEnterpriseSigner {
            channel = .enterprise
        } else if isAppStoreVendable || signer.contains("application store")
                    || signer.contains("apple iphone os application signing") {
            channel = .appStore
        } else if getTaskAllow || signer.contains("developer") || signer.contains("development") {
            channel = .sideload
        } else if profileValidated {
            channel = .enterprise
        } else if hasITunesMetadata {
            channel = .appStore
        } else if bundleLooksUserApp {
            channel = embeddedProfileChannel(bundlePath: bundlePath ?? "") ?? .sideload
        }
        let appType = (proxy?["applicationType"] as? String) ?? (forceLeftover ? "Leftover" : "User")
        var app = InstalledDeviceApp(
            bundleIdentifier: bundleID,
            name: name,
            version: buildVersion.isEmpty ? shortVersion : buildVersion,
            shortVersion: shortVersion,
            path: bundlePath ?? "",
            container: container,
            applicationType: forceLeftover ? "Leftover" : appType,
            channel: forceLeftover ? .leftover : channel,
            signerIdentity: signerIdentity,
            teamIdentifier: teamIDFromProxyInfo(proxy),
            installDate: attrs?[.creationDate] as? Date,
            lastUsedDate: attrs?[.modificationDate] as? Date,
            usageBytes: nil,
            ownerAppleID: metadataOwner,
            storeFront: metadataStoreFront,
            isLeftoverData: forceLeftover,
            profileExpiration: forceLeftover ? nil : Self.embeddedProfileInfo(bundlePath: resolvedBundlePath).expiration
        )
        if !forceLeftover, app.teamIdentifier == nil {
            if let team = Self.embeddedProfileInfo(bundlePath: resolvedBundlePath).team { app.teamIdentifier = team }
        }
        if !forceLeftover, app.profileExpiration == nil {
            let key = bundleID.lowercased()
            if let expiry = profileExpirationsByBundle[key] {
                app.profileExpiration = expiry
            } else if let team = app.teamIdentifier?.uppercased(), let expiry = profileExpirationsByTeam[team] {
                app.profileExpiration = expiry
            }
        }
        if !forceLeftover, !(bundlePath ?? "").isEmpty, app.iconPath == nil {
            let iconInfo = Self.embeddedIconInfo(bundlePath: bundlePath ?? "")
            app.iconPath = iconInfo.path
            app.iconName = iconInfo.name
        }
        if !forceLeftover {
            let resolved = resolveOwnership(app: app,
                                            proxyInfo: proxy,
                                            accountByTeam: accountByTeam,
                                            profileTeamNames: profileTeamNames,
                                            metadataAppleID: metadataOwner)
            app.channel = resolved.channel
            app.ownerAppleID = resolved.owner
        }
        return app
    }

    private nonisolated static func readPlist(at url: URL) -> [String: Any]? {
        let path = url.path
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            return plist
        }
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(path)
        _ = sandbox.grantAccess(url.deletingLastPathComponent().path)
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            return plist
        }
        return nil
    }

    nonisolated private static func embeddedProfileInfo(bundlePath: String) -> (expiration: Date?, team: String?) {
        guard !bundlePath.isEmpty else { return (nil, nil) }
        let url = URL(fileURLWithPath: bundlePath).appendingPathComponent("embedded.mobileprovision")
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(bundlePath)
        var data = try? Data(contentsOf: url)
        if data == nil {
            _ = sandbox.grantAccess(url.path)
            data = try? Data(contentsOf: url)
        }
        guard let data, let plist = mobileProvisionPlist(from: data) else { return (nil, nil) }
        let teams = plist["TeamIdentifier"] as? [String]
        let team = teams?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (plist["ExpirationDate"] as? Date, (team?.isEmpty == false) ? team : nil)
    }

    nonisolated private static func profileExpiration(bundlePath: String) -> Date? {
        embeddedProfileInfo(bundlePath: bundlePath).expiration
    }

    private nonisolated static func embeddedProfileChannel(bundlePath: String) -> InstalledAppChannel? {
        let url = URL(fileURLWithPath: bundlePath).appendingPathComponent("embedded.mobileprovision")
        let sandbox = SandboxEscape.shared()
        var data = try? Data(contentsOf: url)
        if data == nil {
            _ = sandbox.grantAccess(url.path)
            data = try? Data(contentsOf: url)
        }
        guard let data, let text = String(data: data, encoding: .isoLatin1)?.lowercased() else { return nil }
        if text.contains("provisionsalldevices") {
            return .enterprise
        }
        if text.contains("get-task-allow") || text.contains("provisioneddevices") {
            return .sideload
        }
        return nil
    }

    private nonisolated static func measureInstalledAppSizes(
        apps: [InstalledDeviceApp],
        report: @escaping @Sendable (String, Double) -> Void
    ) -> [String: Int64] {
        var sizes: [String: Int64] = [:]
        let total = max(apps.count, 1)
        for (index, app) in apps.enumerated() {
            if !app.container.isEmpty {
                _ = SandboxEscape.shared().grantAccess(app.container)
                var complete: ObjCBool = true
                let bytes = gt_measure_directory(app.container, &complete)
                sizes[app.bundleIdentifier] = Int64(bytes)
            }
            report("正在统计应用大小 \(index + 1)/\(apps.count)…",
                   0.56 + 0.42 * Double(index + 1) / Double(total))
        }
        return sizes
    }

    /// 查找已卸载应用仍保留的数据容器，复用共享索引，不再逐个读容器元数据或递归统计大小。
    nonisolated private static func scanLeftoverDataApps(allBundleIDs: Set<String>) -> [InstalledDeviceApp] {
        let index = AppContainerIndex.shared
        index.ensurePrepared()
        let snapshot = index.snapshot()
        let root = "/private/var/mobile/Containers/Data/Application"
        let prefix = root + "/"
        var paths = Set<String>()
        for path in snapshot.containers.keys where normalizeContainerPath(path).hasPrefix(prefix) {
            paths.insert(normalizeContainerPath(path))
        }
        _ = SandboxEscape.shared().grantAccess(root)
        if let names = wq_list(root, nil) {
            for name in names where !name.isEmpty {
                paths.insert(prefix + name)
            }
        }
        if let listed = wq_hotdog_list_dir(root) {
            for raw in listed {
                let path = normalizeContainerPath(raw)
                if path.hasPrefix(prefix) { paths.insert(path) }
            }
        }
        var seen = Set<String>()
        var leftovers: [InstalledDeviceApp] = []
        for path in paths {
            guard path.hasPrefix(prefix),
                  (path as NSString).deletingLastPathComponent == root else { continue }
            let meta = index.resolveMetadata(forContainerPath: path) ?? snapshot.containers[path]
            guard let bundleID = meta?.bundleIdentifier ?? wq_container_label(path) ?? wq_bundle_id_for_container(path),
                  !bundleID.isEmpty else { continue }
            let key = bundleID.lowercased()
            guard !allBundleIDs.contains(key), seen.insert(key).inserted else { continue }
            let resolvedMeta = meta ?? AppContainerMetadata(displayName: nil, identifier: bundleID, bundleIdentifier: bundleID, groupIdentifier: nil, iconPath: nil, bundlePath: nil)
            var name = resolvedMeta.displayName ?? wq_container_display_name(bundleID) ?? bundleID
            var shortVersion = ""
            var ownerAppleID: String? = nil
            for metadataURL in Self.metadataCandidates(container: path, bundlePath: "") {
                guard let plist = Self.readPlist(at: metadataURL) else { continue }
                if let itemName = plist["itemName"] as? String, !itemName.isEmpty {
                    name = itemName
                } else if let displayName = plist["CFBundleDisplayName"] as? String, !displayName.isEmpty, name == bundleID {
                    name = displayName
                }
                if let version = (plist["bundleShortVersionString"] as? String)
                    ?? (plist["CFBundleShortVersionString"] as? String), !version.isEmpty {
                    shortVersion = version
                }
                ownerAppleID = inferOwnerAppleID(fromPlist: plist)
            }
            if name == bundleID {
                if let display = wq_container_display_name(bundleID), !display.isEmpty {
                    name = display
                }
            }
            leftovers.append(InstalledDeviceApp(
                bundleIdentifier: bundleID,
                name: name,
                version: shortVersion.isEmpty ? (resolvedMeta.identifier ?? "") : shortVersion,
                shortVersion: shortVersion,
                path: "",
                container: path,
                applicationType: "Leftover",
                channel: .leftover,
                signerIdentity: nil,
                installDate: nil,
                lastUsedDate: nil,
                usageBytes: nil,
                ownerAppleID: ownerAppleID,
                isLeftoverData: true
            ))
        }
        return leftovers.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// 补充安装信息缺失的创建/修改时间与容器体积，并解析各渠道的应用归属。
    /// 重新扫描时保留上次成功解析的到期时间/图标/团队，避免系统安装服务读不到 embedded.mobileprovision 时丢失描述。
    nonisolated private static func mergingPreviousMetadata(_ apps: [InstalledDeviceApp],
                                                            previous: [String: InstalledDeviceApp]) -> [InstalledDeviceApp] {
        apps.map { app in
            guard let old = previous[app.bundleIdentifier.lowercased()] else { return app }
            var updated = app
            if updated.profileExpiration == nil { updated.profileExpiration = old.profileExpiration }
            if updated.iconPath == nil { updated.iconPath = old.iconPath }
            if updated.iconName == nil { updated.iconName = old.iconName }
            if updated.teamIdentifier == nil { updated.teamIdentifier = old.teamIdentifier }
            return updated
        }
    }

    nonisolated private static func enrichInstalledAppsMetrics(_ apps: [InstalledDeviceApp],
                                                              accountByTeam: [String: String] = [:],
                                                              profileTeamNames: [String: String] = [:],
                                                              profileExpirationsByBundle: [String: Date] = [:],
                                                              profileExpirationsByTeam: [String: Date] = [:]) -> [InstalledDeviceApp] {
        let sandbox = SandboxEscape.shared()
        return apps.map { app in
            var updated = app
            var cachedProxy: [String: Any]?
            var didLoadProxy = false
            func proxy() -> [String: Any]? {
                if !didLoadProxy {
                    didLoadProxy = true
                    cachedProxy = gt_ls_proxy_info(app.bundleIdentifier) as? [String: Any]
                }
                return cachedProxy
            }
            var resolvedBundlePath = updated.path
            if resolvedBundlePath.isEmpty {
                resolvedBundlePath = cleanProxyString(proxy()?["bundlePath"])
                    ?? wq_bundle_path_for_id(app.bundleIdentifier)
                    ?? ""
            }
            if !app.container.isEmpty && (updated.installDate == nil || updated.lastUsedDate == nil) {
                _ = sandbox.grantAccess(app.container)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: app.container) {
                    if updated.installDate == nil { updated.installDate = attrs[.creationDate] as? Date }
                    if updated.lastUsedDate == nil { updated.lastUsedDate = attrs[.modificationDate] as? Date }
                }
            }
            if updated.teamIdentifier == nil {
                updated.teamIdentifier = teamIDFromProxyInfo(proxy())
            }
            if updated.signerIdentity == nil {
                updated.signerIdentity = proxy()?["signerIdentity"] as? String
            }
            if updated.channel != .appStore && updated.channel != .leftover {
                if updated.profileExpiration == nil || updated.teamIdentifier == nil {
                    let path = resolvedBundlePath
                    if !path.isEmpty {
                        _ = sandbox.grantAccess(path)
                        let profile = Self.embeddedProfileInfo(bundlePath: path)
                        if updated.profileExpiration == nil { updated.profileExpiration = profile.expiration }
                        if updated.teamIdentifier == nil { updated.teamIdentifier = profile.team }
                    }
                }
                if updated.profileExpiration == nil || updated.iconPath == nil || updated.iconName == nil {
                    if let backup = SideloadStore.appBackupURL(for: app.bundleIdentifier) {
                        let backupPath = backup.path
                        if updated.profileExpiration == nil || updated.teamIdentifier == nil {
                            let profile = Self.embeddedProfileInfo(bundlePath: backupPath)
                            if updated.profileExpiration == nil { updated.profileExpiration = profile.expiration }
                            if updated.teamIdentifier == nil { updated.teamIdentifier = profile.team }
                        }
                        if updated.iconPath == nil || updated.iconName == nil {
                            let iconInfo = Self.embeddedIconInfo(bundlePath: backupPath)
                            if updated.iconPath == nil { updated.iconPath = iconInfo.path }
                            if updated.iconName == nil { updated.iconName = iconInfo.name }
                        }
                    }
                }
                if updated.iconPath == nil, !resolvedBundlePath.isEmpty {
                    _ = sandbox.grantAccess(resolvedBundlePath)
                    let iconInfo = Self.embeddedIconInfo(bundlePath: resolvedBundlePath)
                    updated.iconPath = iconInfo.path
                    updated.iconName = iconInfo.name
                }
            }
            if updated.profileExpiration == nil, !app.isLeftoverData {
                let key = app.bundleIdentifier.lowercased()
                if let expiry = profileExpirationsByBundle[key] {
                    updated.profileExpiration = expiry
                } else if let team = updated.teamIdentifier?.uppercased(), let expiry = profileExpirationsByTeam[team] {
                    updated.profileExpiration = expiry
                }
            }
            if !app.isLeftoverData {
                let resolved = resolveOwnership(app: updated,
                                                proxyInfo: didLoadProxy ? cachedProxy : nil,
                                                accountByTeam: accountByTeam,
                                                profileTeamNames: profileTeamNames,
                                                metadataAppleID: updated.ownerAppleID)
                updated.channel = resolved.channel
                updated.ownerAppleID = resolved.owner
            }
            return updated
        }
    }

    // MARK: - 应用归属解析（签名账号 / 企业名称 / App Store Apple ID）

    private func accountTeamMap() -> [String: String] {
        var map: [String: String] = [:]
        for account in accounts {
            let team = account.teamIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !team.isEmpty, map[team] == nil else { continue }
            map[team] = account.appleID
        }
        return map
    }

    nonisolated private struct InstalledProfileMetadata {
        var teamNames: [String: String] = [:]
        var expirationsByBundle: [String: Date] = [:]
        var expirationsByTeam: [String: Date] = [:]
    }

    /// 读取 /var/mobile/Library 下已安装的描述文件（hotd0g 可达）：
    /// TeamID → TeamName、Bundle/TeamID → ExpirationDate，用于企业/侧载归属与有效期倒计时兜底。
    nonisolated private static func loadInstalledProfileMetadata() -> InstalledProfileMetadata {
        let directories = [
            "/private/var/mobile/Library/MobileDevice/Provisioning Profiles",
            "/private/var/mobile/Library/Developer/Provisioning Profiles"
        ]
        let sandbox = SandboxEscape.shared()
        var meta = InstalledProfileMetadata()
        for directory in directories {
            _ = sandbox.grantAccess(directory)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory), !names.isEmpty else { continue }
            for name in names where name.hasSuffix(".mobileprovision") || name.hasSuffix(".provisionprofile") {
                let path = (directory as NSString).appendingPathComponent(name)
                _ = sandbox.grantAccess(path)
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let plist = mobileProvisionPlist(from: data) else { continue }
                let teamName = (plist["TeamName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let teams = (plist["TeamIdentifier"] as? [String]) ?? []
                let expiry = plist["ExpirationDate"] as? Date
                for team in teams where !team.isEmpty {
                    let key = team.uppercased()
                    if !teamName.isEmpty, meta.teamNames[key] == nil { meta.teamNames[key] = teamName }
                    if let expiry {
                        meta.expirationsByTeam[key] = max(meta.expirationsByTeam[key] ?? .distantPast, expiry)
                    }
                }
                if let expiry,
                   let entitlements = plist["Entitlements"] as? [String: Any],
                   let appID = entitlements["application-identifier"] as? String,
                   !appID.isEmpty {
                    let lower = appID.lowercased()
                    meta.expirationsByBundle[lower] = max(meta.expirationsByBundle[lower] ?? .distantPast, expiry)
                    if let dot = lower.firstIndex(of: ".") {
                        let suffix = String(lower[lower.index(after: dot)...])
                        if !suffix.isEmpty {
                            meta.expirationsByBundle[suffix] = max(meta.expirationsByBundle[suffix] ?? .distantPast, expiry)
                        }
                    }
                }
            }
        }
        return meta
    }

    nonisolated private static func loadProvisioningProfileTeamNames() -> [String: String] {
        loadInstalledProfileMetadata().teamNames
    }

    nonisolated private static func embeddedIconInfo(bundlePath: String) -> (path: String?, name: String?) {
        guard !bundlePath.isEmpty else { return (nil, nil) }
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(bundlePath)
        let fm = FileManager.default
        let infoURL = URL(fileURLWithPath: bundlePath).appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return (nil, nil)
        }
        let iconName = (plist["CFBundleIconName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var wanted = Set<String>()
        func add(_ value: Any?) {
            if let s = value as? String, !s.isEmpty { wanted.insert(s) }
            if let arr = value as? [String] { for s in arr where !s.isEmpty { wanted.insert(s) } }
        }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = plist[key] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
                add(primary["CFBundleIconName"])
                add(primary["CFBundleIconFiles"])
            }
        }
        add(plist["CFBundleIconFiles"])
        add(plist["CFBundleIconFile"])
        if let iconName { wanted.insert(iconName) }
        let lowerWanted = wanted.map { $0.lowercased() }
        let bundleURL = URL(fileURLWithPath: bundlePath, isDirectory: true)
        let contents = (try? fm.contentsOfDirectory(at: bundleURL,
                                                    includingPropertiesForKeys: [.fileSizeKey],
                                                    options: [.skipsHiddenFiles])) ?? []
        let images = contents.filter { url in
            let ext = url.pathExtension.lowercased()
            return ext == "png" || ext == "jpg" || ext == "jpeg"
        }
        func isMatch(_ url: URL) -> Bool {
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            if lowerWanted.isEmpty {
                return base.contains("appicon") || base.contains("icon")
            }
            return lowerWanted.contains { name in
                base == name || base.hasPrefix(name + "@") || base.hasPrefix(name + ".") || base.hasPrefix(name + "-")
            }
        }
        let candidates = images.filter(isMatch)
        let pool = candidates.isEmpty && !lowerWanted.isEmpty ? images.filter { url in
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            return base.contains("appicon") || base.contains("icon")
        } : candidates
        let best = pool.max { lhs, rhs in
            let ls = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let rs = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ls < rs
        }
        return (best?.path, iconName ?? wanted.first)
    }

    nonisolated private static func mobileProvisionPlist(from data: Data) -> [String: Any]? {
        guard let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards,
                                      in: xmlStart.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
        return (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any]
    }

    nonisolated private static func cleanProxyString(_ value: Any?) -> String? {
        let raw: String?
        if let string = value as? String {
            raw = string
        } else if let number = value as? NSNumber {
            raw = number.stringValue
        } else {
            raw = nil
        }
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "0" else { return nil }
        let lower = trimmed.lowercased()
        if ["none", "null", "(null)", "unvalidated", "unknown", "unknown organization"].contains(lower) {
            return nil
        }
        return trimmed
    }

    /// 从 `TEAMID.bundle.id` 形式中提取合法 Team ID（10 位大写字母/数字，避免把 `com.ddh...` 的 `com` 当成团队）。
    nonisolated private static func teamPrefix(fromAppIdentifier appID: String) -> String? {
        guard let dot = appID.firstIndex(of: ".") else { return nil }
        let prefix = String(appID[..<dot])
        guard prefix.count == 10,
              prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              prefix == prefix.uppercased() else { return nil }
        return prefix
    }

    nonisolated private static func teamIDFromProxyInfo(_ info: [String: Any]?) -> String? {
        if let team = cleanProxyString(info?["teamIdentifier"]) { return team }
        if let team = cleanProxyString(info?["teamID"]) { return team }
        if let appID = cleanProxyString(info?["applicationIdentifier"]),
           let prefix = teamPrefix(fromAppIdentifier: appID) {
            return prefix
        }
        if let entitlements = info?["entitlements"] as? [String: Any] {
            if let team = cleanProxyString(entitlements["com.apple.developer.team-identifier"]) {
                return team
            }
            if let appID = cleanProxyString(entitlements["application-identifier"]),
               let prefix = teamPrefix(fromAppIdentifier: appID) {
                return prefix
            }
        }
        return nil
    }

    nonisolated private static func channelFromProxyInfo(_ info: [String: Any]?,
                                                         current: InstalledAppChannel) -> InstalledAppChannel {
        guard current != .leftover, let info else { return current }
        let signer = (cleanProxyString(info["signerIdentity"]) ?? "").lowercased()
        let entitlements = info["entitlements"] as? [String: Any]
        let getTaskAllow = (entitlements?["get-task-allow"] as? Bool) ?? false
        let isAppStoreVendable = (info["isAppStoreVendable"] as? Bool) ?? false
        let isFreeAppleID = (info["isFreeAppleID"] as? Bool) ?? false
        let hasMetadata = info["iTunesMetadata"] != nil
        if signer.contains("enterprise") || signer.contains("iphone distribution") || signer.contains("provisionsalldevices") {
            return .enterprise
        }
        if getTaskAllow || signer.contains("developer") || signer.contains("development") {
            return .sideload
        }
        if isAppStoreVendable || hasMetadata || signer.contains("application store")
            || signer.contains("apple iphone os application signing") {
            return .appStore
        }
        if isFreeAppleID { return .sideload }
        return current
    }

    nonisolated private static func signerDisplayName(_ raw: String?) -> String? {
        guard let raw = cleanProxyString(raw) else { return nil }
        let lower = raw.lowercased()
        let generic: Set<String> = [
            "apple iphone os application signing", "apple iphone os application store",
            "iphone developer", "apple development", "iphone distribution", "developer",
            "development", "enterprise", "apple iphone os application"
        ]
        if generic.contains(lower) { return nil }
        if let colon = raw.firstIndex(of: ":") {
            var name = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let paren = name.range(of: #"\s*\([A-Za-z0-9]{10}\)$"#, options: .regularExpression) {
                name.removeSubrange(paren)
            }
            return name.isEmpty ? nil : name
        }
        return raw
    }

    nonisolated private static func resolveOwnership(app: InstalledDeviceApp,
                                                     proxyInfo: [String: Any]?,
                                                     accountByTeam: [String: String],
                                                     profileTeamNames: [String: String],
                                                     metadataAppleID: String?) -> (channel: InstalledAppChannel, owner: String?) {
        let channel = channelFromProxyInfo(proxyInfo, current: app.channel)
        let rawTeam = app.teamIdentifier ?? teamIDFromProxyInfo(proxyInfo)
        let team = cleanProxyString(rawTeam)
        let teamKey = team?.uppercased()
        var proxyMetadataOwner: String?
        if let metadata = proxyInfo?["iTunesMetadata"] {
            proxyMetadataOwner = inferOwnerAppleID(fromPlist: metadata)
        }
        let storeAppleID = metadataAppleID ?? proxyMetadataOwner
        let signerRaw = cleanProxyString(proxyInfo?["signerIdentity"]) ?? cleanProxyString(app.signerIdentity)
        let signerOrg = signerDisplayName(cleanProxyString(proxyInfo?["signerOrganization"]))
        let dsid = [proxyInfo?["purchaserDSID"], proxyInfo?["applicationDSID"], proxyInfo?["downloaderDSID"]]
            .compactMap { cleanProxyString($0) }
            .first(where: { $0 != "0" })
        switch channel {
        case .appStore:
            if let storeAppleID {
                let trimmed = storeAppleID.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.allSatisfy({ $0.isNumber }) {
                    return (channel, "DSID \(trimmed)")
                }
                return (channel, storeAppleID)
            }
            if let dsid { return (channel, "DSID \(dsid)") }
            return (channel, nil)
        case .enterprise:
            let enterpriseName = signerOrg
                ?? teamKey.flatMap { profileTeamNames[$0] }
                ?? signerDisplayName(signerRaw)
                ?? team
            return (channel, enterpriseName)
        case .sideload:
            if let teamKey, let account = accountByTeam[teamKey] {
                return (channel, account)
            }
            let signing = signerOrg
                ?? teamKey.flatMap { profileTeamNames[$0] }
                ?? signerDisplayName(signerRaw)
                ?? team
                ?? storeAppleID
            return (channel, signing)
        case .leftover:
            return (channel, storeAppleID ?? app.ownerAppleID)
        }
    }

    /// iTunesMetadata/商店元数据候选路径：兼容新旧系统 Bundle/Data 容器位置与热狗可达的 /private 路径。
    nonisolated private static func metadataCandidates(container: String, bundlePath: String) -> [URL] {
        var urls: [URL] = []
        func add(_ url: URL) {
            let path = url.path
            if !urls.contains(where: { $0.path == path }) { urls.append(url) }
        }
        if !container.isEmpty {
            let root = URL(fileURLWithPath: container, isDirectory: true)
            add(root.appendingPathComponent("iTunesMetadata.plist"))
            add(root.appendingPathComponent("Library/iTunesMetadata.plist"))
            add(root.appendingPathComponent("iTunesMetadata"))
        }
        if !bundlePath.isEmpty {
            let bundleURL = URL(fileURLWithPath: bundlePath, isDirectory: true)
            let parent = bundleURL.deletingLastPathComponent()
            add(parent.appendingPathComponent("iTunesMetadata.plist"))
            add(bundleURL.appendingPathComponent("iTunesMetadata.plist"))
            let appFolder = parent.lastPathComponent
            if !appFolder.isEmpty {
                for root in ["/private/var/containers/Bundle/Application",
                             "/private/var/mobile/Containers/Bundle/Application",
                             "/var/containers/Bundle/Application",
                             "/var/mobile/Containers/Bundle/Application"] {
                    add(URL(fileURLWithPath: root, isDirectory: true)
                        .appendingPathComponent(appFolder, isDirectory: true)
                        .appendingPathComponent("iTunesMetadata.plist"))
                }
            }
        }
        return urls
    }

    nonisolated private static func readStoreMetadata(container: String, bundlePath: String) -> (owner: String?, storeFront: String?) {
        var owner: String?
        var storeFront: String?
        for url in metadataCandidates(container: container, bundlePath: bundlePath) {
            guard let plist = readPlist(at: url) else { continue }
            if owner == nil { owner = inferOwnerAppleID(fromPlist: plist) }
            if storeFront == nil { storeFront = inferStoreFront(fromPlist: plist) }
            if owner != nil && storeFront != nil { break }
        }
        return (owner, storeFront)
    }

    nonisolated private static func inferStoreFront(fromPlist plist: Any, depth: Int = 0) -> String? {
        guard depth <= 5 else { return nil }
        if let dict = plist as? [String: Any] {
            let keys: Set<String> = ["storefront", "storefrontid", "storefrontidentifier", "storefront-id", "storefront_id"]
            func candidate(_ value: Any) -> String? {
                let raw: String?
                if let string = value as? String { raw = string }
                else if let number = value as? NSNumber { raw = number.stringValue }
                else { raw = nil }
                guard let raw else { return nil }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != "0" else { return nil }
                if let id = AppStoreRegion.normalizedID(trimmed) { return id }
                return String(trimmed.prefix(64))
            }
            for (key, value) in dict {
                let normalized = key.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "_"))
                if keys.contains(normalized), let value = candidate(value) { return value }
            }
            for value in dict.values {
                if let found = inferStoreFront(fromPlist: value, depth: depth + 1) { return found }
            }
        } else if let array = plist as? [Any] {
            for value in array {
                if let found = inferStoreFront(fromPlist: value, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    /// 从 iTunesMetadata.plist 读取安装该应用的 Apple ID（仅商店安装的应用有该元数据）。
    nonisolated private static func inferOwnerAppleID(container: String, bundlePath: String) -> String? {
        readStoreMetadata(container: container, bundlePath: bundlePath).owner
    }

    nonisolated private static func inferOwnerAppleID(fromPlist plist: Any, depth: Int = 0) -> String? {
        guard depth <= 5 else { return nil }
        if let string = plist as? String {
            if let email = extractEmail(from: string) { return email }
            return nil
        }
        if let dict = plist as? [String: Any] {
            let emailKeys: Set<String> = [
                "appleid", "appleidemail", "appleidaccountname", "ownerappleid", "accountname",
                "accountemail", "accountemailaddress", "appleaccountname", "appleaccountemail",
                "purchaseremail", "owneremail", "email", "username"
            ]
            let dsidKeys: Set<String> = [
                "dspersonid", "dsid", "accountdsid", "purchaserdsid", "applicationdsid",
                "downloaderdsid", "storeaccountid", "accountid", "personid"
            ]
            func normalizedKey(_ key: String) -> String {
                key.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "_- "))
            }
            func candidateString(_ value: Any) -> String? {
                let raw: String?
                if let string = value as? String { raw = string }
                else if let number = value as? NSNumber { raw = number.stringValue }
                else { raw = nil }
                guard let raw else { return nil }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != "0" else { return nil }
                if let email = extractEmail(from: trimmed) { return email }
                return String(trimmed.prefix(254))
            }
            // 优先 Apple ID 邮箱，其次 DSID，避免字典无序导致显示成数字 ID。
            for (key, value) in dict {
                let normalized = normalizedKey(key)
                guard emailKeys.contains(normalized), let candidate = candidateString(value) else { continue }
                return candidate
            }
            for (key, value) in dict {
                let normalized = normalizedKey(key)
                guard dsidKeys.contains(normalized), let candidate = candidateString(value) else { continue }
                return candidate
            }
            for value in dict.values {
                if let owner = inferOwnerAppleID(fromPlist: value, depth: depth + 1) {
                    return owner
                }
            }
        } else if let array = plist as? [Any] {
            for value in array {
                if let owner = inferOwnerAppleID(fromPlist: value, depth: depth + 1) {
                    return owner
                }
            }
        }
        return nil
    }

    nonisolated private static func extractEmail(from raw: String) -> String? {
        guard raw.contains("@"), raw.count <= 8192 else { return nil }
        let pattern = #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = raw as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: raw, options: [], range: range) else { return nil }
        let email = ns.substring(with: match.range)
        return email.count <= 254 ? email : nil
    }

    nonisolated private static func directorySize(at url: URL) -> Int64? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: url,
                                                             includingPropertiesForKeys: keys,
                                                             options: [.skipsHiddenFiles]) else {
            return nil
        }
        var total: Int64 = 0
        var hasFile = false
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
            hasFile = true
        }
        return hasFile ? total : nil
    }

    /// 合并本地书库/账户归属，并将书库内应用标记为侧载渠道。
    /// 升级后旧缓存缺失有效期/图标时，直接从本地已签副本补齐，避免必须重扫或重新续签。
    private nonisolated static func applyingLocalBackupMetadata(to app: InstalledDeviceApp) -> InstalledDeviceApp {
        guard !app.isLeftoverData, app.channel == .sideload || app.channel == .enterprise else { return app }
        var updated = app
        let backup = SideloadStore.appBackupURL(for: app.bundleIdentifier)
        var bestProfile: (expiration: Date?, team: String?) = (nil, nil)
        if let backup {
            bestProfile = embeddedProfileInfo(bundlePath: backup.path)
        }
        if let refreshed = SideloadStore.refreshedProfileURL(for: app.bundleIdentifier) {
            let cached = profileFileInfo(at: refreshed)
            if let expiry = cached.expiration, (bestProfile.expiration == nil || expiry > bestProfile.expiration!) {
                bestProfile = cached
            }
        }
        if updated.profileExpiration == nil || (bestProfile.expiration != nil && bestProfile.expiration! > updated.profileExpiration!) {
            if let expiry = bestProfile.expiration { updated.profileExpiration = expiry }
        }
        if updated.teamIdentifier == nil { updated.teamIdentifier = bestProfile.team }
        if let backup, updated.iconPath == nil || updated.iconName == nil {
            let icon = embeddedIconInfo(bundlePath: backup.path)
            if updated.iconPath == nil { updated.iconPath = icon.path }
            if updated.iconName == nil { updated.iconName = icon.name }
        }
        return updated
    }

    /// GT Go 自身条目始终使用当前进程 Info.plist 版本，避免自更新后旧安装列表缓存/系统安装服务仍返回旧版本。
    private nonisolated static func applyingCurrentAppVersion(to app: InstalledDeviceApp) -> InstalledDeviceApp {
        let ownIDs = Set([
            Bundle.main.bundleIdentifier?.lowercased(),
            Bundle.main.object(forInfoDictionaryKey: "CFBundleIdentifier") as? String
        ].compactMap { $0?.lowercased() })
        guard ownIDs.contains(app.bundleIdentifier.lowercased()) else { return app }
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !short.isEmpty else { return app }
        var updated = app
        updated.shortVersion = short
        updated.version = build.isEmpty ? short : build
        return updated
    }

    private nonisolated static func deduplicatedInstalledApps(_ apps: [InstalledDeviceApp]) -> [InstalledDeviceApp] {
        var result: [InstalledDeviceApp] = []
        var indexByID: [String: Int] = [:]
        for app in apps {
            let key = app.bundleIdentifier.lowercased()
            if let index = indexByID[key] {
                result[index] = app
            } else {
                indexByID[key] = result.count
                result.append(app)
            }
        }
        return result
    }

    private func applyInstalledAppMetadata(_ apps: [InstalledDeviceApp]) -> [InstalledDeviceApp] {
        let libraryIDs = Set(library.map { $0.bundleIdentifier.lowercased() })
        let mapped = apps.map { app in
            var updated = Self.applyingLocalBackupMetadata(to: app)
            updated = Self.applyingCurrentAppVersion(to: updated)
            let key = app.bundleIdentifier.lowercased()
            if app.isLeftoverData {
                if let item = library.first(where: { $0.bundleIdentifier.lowercased() == key }),
                   !item.name.isEmpty {
                    updated.name = item.name
                }
            } else if libraryIDs.contains(key) {
                updated.channel = .sideload
            }
            if let owner = ownerAppleID(for: updated) {
                updated.ownerAppleID = owner
            }
            if updated.profileExpiration == nil, !updated.isLeftoverData {
                let signedKey = updated.bundleIdentifier.lowercased()
                if let expiry = library.first(where: {
                    $0.bundleIdentifier.lowercased() == signedKey
                        || $0.signedBundleIdentifier?.lowercased() == signedKey
                })?.expirationDate {
                    updated.profileExpiration = expiry
                }
            }
            return updated
        }
        return Self.deduplicatedInstalledApps(mapped)
    }

    /// 同步保存完整应用缓存与轻量侧载缓存，确保重启后独立应用列表、包名与描述文件保持最新。
    private func persistInstalledAppCaches(generatedAt: Date = Date()) {
        try? SideloadStore.saveInstalledAppsCache(installedApps, generatedAt: generatedAt)
        let managed = installedApps.filter { !$0.isLeftoverData && $0.channel == .sideload }
        SideloadStore.saveManagedSideloadAppsCache(managed)
    }

    /// 安装/重签成功后立即把实际安装结果写入独立应用列表并持久化，
    /// 同时刷新描述文件缓存、清理已不存在的旧侧载条目，避免必须等待本机应用重扫或重启丢失最新信息。
    @discardableResult
    private func recordInstalledAppAfterInstall(result: ResignedInstallResult,
                                                itemName: String,
                                                pairingPath: String?,
                                                snapshotApps: [InstalledDeviceApp]? = nil,
                                                fallbackApp: InstalledDeviceApp? = nil,
                                                removedBundleIDs: [String] = [],
                                                account: SideloadAccount? = nil) async -> InstalledDeviceApp? {
        let finalID = result.signedBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalID.isEmpty else { return nil }
        SideloadStore.saveRefreshedProfile(result.profile.data, for: finalID)

        var resolvedSnapshot = snapshotApps
        if resolvedSnapshot == nil, let pairingPath {
            resolvedSnapshot = (try? await SideloadDeviceEngine.fetchInstalledAppsSnapshot(pairingPath: pairingPath))?.apps
        }
        let snapshotApp = resolvedSnapshot?.first {
            $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame
        }
        let sameIDFallback = fallbackApp?.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame
            ? fallbackApp : nil
        let existing = sameIDFallback ?? installedApps.first {
            $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame
        }
        let backupURL = SideloadStore.appBackupURL(for: finalID)
        let backupPlist = backupURL.flatMap { InstalledAppInspector.infoPlist(inBundleAt: $0) }
        let backupIcon: (path: String?, name: String?) = backupURL.map {
            Self.embeddedIconInfo(bundlePath: $0.path)
        } ?? (nil, nil)

        let cleanName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshotName = snapshotApp?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingName = existing?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let backupName = ((backupPlist?["CFBundleDisplayName"] as? String)
            ?? (backupPlist?["CFBundleName"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = [snapshotName, existingName, backupName, cleanName].first { !$0.isEmpty } ?? finalID

        let snapshotShort = snapshotApp?.shortVersion.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingShort = existing?.shortVersion.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let backupShort = (backupPlist?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shortVersion = [snapshotShort, existingShort, backupShort].first { !$0.isEmpty } ?? ""
        let snapshotBuild = snapshotApp?.version.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingBuild = existing?.version.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let backupBuild = (backupPlist?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let buildVersion = [snapshotBuild, existingBuild, backupBuild].first { !$0.isEmpty } ?? shortVersion

        let path = (snapshotApp?.path.isEmpty == false ? snapshotApp?.path : nil)
            ?? (existing?.path.isEmpty == false ? existing?.path : nil)
            ?? backupURL?.path ?? ""
        let container = (snapshotApp?.container.isEmpty == false ? snapshotApp?.container : nil)
            ?? (existing?.container.isEmpty == false ? existing?.container : nil)
            ?? ""
        let owner = account?.appleID
            ?? existing.flatMap { ownerAppleID(for: $0) }
            ?? activeAccount?.appleID

        let updated = InstalledDeviceApp(
            bundleIdentifier: finalID,
            name: name,
            version: buildVersion.isEmpty ? shortVersion : buildVersion,
            shortVersion: shortVersion,
            path: path,
            container: container,
            applicationType: "User",
            channel: .sideload,
            signerIdentity: snapshotApp?.signerIdentity ?? existing?.signerIdentity,
            teamIdentifier: result.profile.teamIdentifier,
            installDate: snapshotApp?.installDate ?? existing?.installDate ?? Date(),
            lastUsedDate: snapshotApp?.lastUsedDate ?? existing?.lastUsedDate ?? Date(),
            usageBytes: snapshotApp?.usageBytes ?? existing?.usageBytes,
            ownerAppleID: owner,
            storeFront: snapshotApp?.storeFront ?? existing?.storeFront,
            isLeftoverData: false,
            profileExpiration: result.profile.expirationDate,
            iconPath: snapshotApp?.iconPath ?? existing?.iconPath ?? backupIcon.path,
            iconName: snapshotApp?.iconName ?? existing?.iconName ?? backupIcon.name
        )

        var merged = installedApps.filter {
            $0.bundleIdentifier.caseInsensitiveCompare(finalID) != .orderedSame
        }
        for removed in removedBundleIDs where removed.caseInsensitiveCompare(finalID) != .orderedSame {
            merged.removeAll { $0.bundleIdentifier.caseInsensitiveCompare(removed) == .orderedSame }
        }
        if let resolvedSnapshot,
           resolvedSnapshot.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame }) {
            let installedIDs = Set(resolvedSnapshot.map { $0.bundleIdentifier.lowercased() })
            merged.removeAll { app in
                app.channel == .sideload && !app.isLeftoverData
                    && !installedIDs.contains(app.bundleIdentifier.lowercased())
            }
        }
        merged.append(updated)
        installedApps = applyInstalledAppMetadata(merged)
        persistInstalledAppCaches()
        AppContainerIndex.shared.register(apps: installedApps)
        updateAccountAppFlags()
        return installedApps.first { $0.bundleIdentifier.caseInsensitiveCompare(finalID) == .orderedSame }
    }

    // MARK: - 缓存清理（原理同 WQ Files）

    func refreshAppCaches() async {
        #if DEBUG
        if isDemoMode {
            appCacheItems = [
                AppCacheItem(bundleIdentifier: "com.example.demoapp", name: "示例应用", container: "",
                             cacheBytes: 118_000_000, tempBytes: 12_000_000),
                AppCacheItem(bundleIdentifier: "com.example.sidestore", name: "示例侧载应用", container: "",
                             cacheBytes: 64_000_000, tempBytes: 4_000_000)
            ]
            return
        }
        #endif
        guard !appCacheScanning, !appCacheCleaning else { return }
        appCacheScanning = true
        appCacheProgress = 0.02
        appCacheStatus = "正在扫描缓存…"
        appCacheItems = []
        let scanID = UUID()
        activeAppCacheScanID = scanID
        let report: @Sendable (DeviceScanProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, self.appCacheScanning, self.activeAppCacheScanID == scanID else { return }
                if !progress.detail.isEmpty { self.appCacheStatus = progress.detail }
                if let fraction = progress.fraction {
                    self.appCacheProgress = max(self.appCacheProgress, min(1, 0.03 + 0.95 * fraction))
                }
            }
        }
        let result = await Task.detached(priority: .utility) {
            DeviceStorageService.scanCaches(progress: report)
        }.value
        guard activeAppCacheScanID == scanID else { return }
        appCacheItems = result.items.map { item in
            AppCacheItem(bundleIdentifier: item.bundleID,
                         name: item.name,
                         container: item.containerPath,
                         cacheBytes: item.cachesBytes,
                         tempBytes: item.tmpBytes,
                         limited: false,
                         isExtension: item.isExtension)
        }
        appCacheScanning = false
        appCacheProgress = 0
        appCacheStatus = ""
        activeAppCacheScanID = nil
    }

    private nonisolated static func scanAppCaches(
        targets: [InstalledDeviceApp],
        report: @escaping @Sendable (String, Double) -> Void
    ) -> [AppCacheItem] {
        let sandbox = SandboxEscape.shared()
        var items: [AppCacheItem] = []
        let total = max(targets.count, 1)
        for (index, app) in targets.enumerated() {
            _ = sandbox.grantAccess(app.container)
            let caches = (app.container as NSString).appendingPathComponent("Library/Caches")
            let temp = (app.container as NSString).appendingPathComponent("tmp")
            var cacheComplete: ObjCBool = true
            var tempComplete: ObjCBool = true
            let cacheBytes = gt_measure_directory(caches, &cacheComplete)
            let tempBytes = gt_measure_directory(temp, &tempComplete)
            if cacheBytes + tempBytes > 0 {
                items.append(AppCacheItem(bundleIdentifier: app.bundleIdentifier,
                                          name: app.name,
                                          container: app.container,
                                          cacheBytes: Int64(cacheBytes),
                                          tempBytes: Int64(tempBytes),
                                          limited: !cacheComplete.boolValue || !tempComplete.boolValue))
            }
            report("正在统计缓存 \(index + 1)/\(targets.count)…",
                   0.03 + 0.95 * Double(index + 1) / Double(total))
        }
        return items.sorted { $0.totalBytes > $1.totalBytes }
    }

    func cleanCaches(_ items: [AppCacheItem]) async -> (freed: Int64, failed: [String]) {
        guard !appCacheCleaning, !appCacheScanning, !items.isEmpty else { return (0, []) }
        #if DEBUG
        if isDemoMode {
            let freed = items.reduce(Int64(0)) { $0 + $1.totalBytes }
            let ids = Set(items.map(\.id))
            appCacheItems.removeAll { ids.contains($0.id) }
            return (freed, [])
        }
        #endif
        appCacheCleaning = true
        appCacheProgress = 0.02
        appCacheStatus = "正在清理缓存…"
        let report: @Sendable (String, Double) -> Void = { [weak self] status, progress in
            Task { @MainActor in
                guard let self, self.appCacheCleaning else { return }
                self.appCacheStatus = status
                self.appCacheProgress = max(self.appCacheProgress, min(1, progress))
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            Self.purgeAppCaches(items, report: report)
        }.value
        let ids = Set(items.map(\.id))
        appCacheItems.removeAll { ids.contains($0.id) }
        appCacheItems.append(contentsOf: result.remaining)
        appCacheItems.sort { $0.totalBytes > $1.totalBytes }
        appCacheCleaning = false
        appCacheProgress = 0
        appCacheStatus = ""
        if result.freed > 0 {
            statusMessage = "已清理缓存 \(ByteCountFormatter.string(fromByteCount: result.freed, countStyle: .file))"
        }
        return (result.freed, result.failed)
    }

    private nonisolated static func purgeAppCaches(
        _ items: [AppCacheItem],
        report: @escaping @Sendable (String, Double) -> Void
    ) -> (freed: Int64, failed: [String], remaining: [AppCacheItem]) {
        let sandbox = SandboxEscape.shared()
        var freed: UInt64 = 0
        var failed: [String] = []
        var remaining: [AppCacheItem] = []
        let total = max(items.count, 1)
        for (index, item) in items.enumerated() {
            _ = sandbox.grantAccess(item.container)
            let caches = (item.container as NSString).appendingPathComponent("Library/Caches")
            let temp = (item.container as NSString).appendingPathComponent("tmp")
            var cacheComplete: ObjCBool = true
            var tempComplete: ObjCBool = true
            freed += gt_purge_directory(caches, &cacheComplete)
            freed += gt_purge_directory(temp, &tempComplete)
            var remCacheComplete: ObjCBool = true
            var remTempComplete: ObjCBool = true
            let cacheBytes = gt_measure_directory(caches, &remCacheComplete)
            let tempBytes = gt_measure_directory(temp, &remTempComplete)
            if !cacheComplete.boolValue || !tempComplete.boolValue || cacheBytes + tempBytes > 0 {
                failed.append(item.name)
            }
            if cacheBytes + tempBytes > 0 {
                remaining.append(AppCacheItem(bundleIdentifier: item.bundleIdentifier,
                                              name: item.name,
                                              container: item.container,
                                              cacheBytes: Int64(cacheBytes),
                                              tempBytes: Int64(tempBytes),
                                              limited: !remCacheComplete.boolValue || !remTempComplete.boolValue,
                                              isExtension: item.isExtension))
            }
            report("正在清理 \(index + 1)/\(items.count)：\(item.name)",
                   0.03 + 0.95 * Double(index + 1) / Double(total))
        }
        return (Int64(freed), failed, remaining)
    }

    /// 批量卸载：残留数据直接删容器；已安装应用通过一次设备隧道顺序卸载。
    func uninstall(apps: [InstalledDeviceApp]) async -> (removed: Int, failed: [String]) {
        guard !isBusy, !apps.isEmpty else { return (0, apps.map(\.name)) }
        isBusy = true
        busyText = "正在卸载所选应用…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        #if DEBUG
        if isDemoMode {
            let ids = Set(apps.map(\.bundleIdentifier))
            installedApps.removeAll { ids.contains($0.bundleIdentifier) }
            return (apps.count, [])
        }
        #endif
        let leftovers = apps.filter { $0.isLeftoverData }
        let installed = apps.filter { !$0.isLeftoverData }
        var removed = 0
        var failed: [String] = []
        if !leftovers.isEmpty {
            let targets = leftovers.map { ($0.bundleIdentifier, $0.container) }
            let results = await Task.detached(priority: .userInitiated) { () -> [String: Bool] in
                let sandbox = SandboxEscape.shared()
                var map: [String: Bool] = [:]
                for (bundleID, path) in targets {
                    guard !path.isEmpty else { map[bundleID] = false; continue }
                    _ = sandbox.grantAccess(path)
                    do {
                        try FileManager.default.removeItem(atPath: path)
                        map[bundleID] = true
                    } catch {
                        map[bundleID] = false
                    }
                }
                return map
            }.value
            for app in leftovers {
                if results[app.bundleIdentifier] == true {
                    removed += 1
                    installedApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier && $0.isLeftoverData }
                } else {
                    failed.append(app.name)
                }
            }
            if removed > 0 {
                persistInstalledAppCaches()
                AppContainerIndex.shared.register(apps: installedApps)
            }
        }
        if !installed.isEmpty {
            guard PairingStore.hasClassicPairing else {
                errorMessage = "卸载需经典配对，请先在设置 → 设备配对导入。"
                failed.append(contentsOf: installed.map(\.name))
                return (removed, failed)
            }
            do {
                let pairingPath = try PairingStore.fileURL().path
                let ids = installed.map(\.bundleIdentifier)
                try await SideloadDeviceEngine.uninstall(bundleIDs: ids, pairingPath: pairingPath) { [weak self] text in
                    Task { @MainActor in self?.busyText = text }
                }
                removed += ids.count
                let idSet = Set(ids)
                installedApps.removeAll { idSet.contains($0.bundleIdentifier) }
                persistInstalledAppCaches()
                AppContainerIndex.shared.register(apps: installedApps)
                updateAccountAppFlags()
                statusMessage = "已卸载 \(removed) 个应用"
            } catch {
                errorMessage = friendly(error)
                failed.append(contentsOf: installed.map(\.name))
            }
        }
        return (removed, failed)
    }

    /// 删除已卸载应用残留的数据容器。
    func deleteLeftoverData(for app: InstalledDeviceApp) async -> Bool {
        guard app.isLeftoverData, !app.container.isEmpty else { return false }
        let sandbox = SandboxEscape.shared()
        guard sandbox.grantAccess(app.container) else {
            errorMessage = "无法访问残留数据：\(sandbox.statusDescription)"
            return false
        }
        let path = app.container
        do {
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.removeItem(atPath: path)
            }.value
            installedApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier && $0.isLeftoverData }
            persistInstalledAppCaches()
            statusMessage = "已删除 \(app.name) 的残留数据"
            return true
        } catch {
            errorMessage = "删除残留数据失败：\(error.localizedDescription)"
            return false
        }
    }

    /// 查询 Apple Developer 账户下的 App ID（包含未安装到本机的应用）及其描述文件数量。
    func refreshAccountApps() async {
        #if DEBUG
        if isDemoMode {
            accountApps = Self.demoAccountApps
            return
        }
        #endif
        guard let account = activeAccount else {
            accountApps = []
            return
        }
        isLoadingAccountApps = true
        defer { isLoadingAccountApps = false }
        guard let auth = await freshAuthSession(for: account) else {
            accountApps = []
            return
        }
        let portal = DeveloperPortal()
        var team = Team(identifier: account.teamIdentifier,
                        name: account.teamName,
                        type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                        account: auth.account)
        team.account = auth.account
        do {
            let apps = try await portal.fetchAppIDs(for: team, session: auth.session)
            var profiles = (try? await portal.listProvisioningProfiles(includeTeamProfiles: true,
                                                                       for: team,
                                                                       session: auth.session)) ?? []
            let personalProfiles = (try? await portal.listProvisioningProfiles(includeTeamProfiles: false,
                                                                               for: team,
                                                                               session: auth.session)) ?? []
            for profile in personalProfiles where !profiles.contains(where: { $0.id == profile.id }) {
                profiles.append(profile)
            }
            let localApps = installedApps
            let installed = await Task.detached(priority: .utility) {
                Self.accountInstalledBundleIDs(localApps: localApps)
            }.value
            let libraryIDs = Set(library.map { $0.bundleIdentifier.lowercased() })
            var localExpirations: [String: Date] = [:]
            for app in localApps {
                if let expiry = app.profileExpiration {
                    let key = app.bundleIdentifier.lowercased()
                    localExpirations[key] = max(localExpirations[key] ?? .distantPast, expiry)
                }
            }
            for item in library {
                guard let expiry = item.expirationDate else { continue }
                for id in [item.bundleIdentifier, item.signedBundleIdentifier] {
                    guard let id, !id.isEmpty else { continue }
                    let key = id.lowercased()
                    localExpirations[key] = max(localExpirations[key] ?? .distantPast, expiry)
                }
            }
            accountApps = apps.map { app in
                let key = app.bundleIdentifier.lowercased()
                var dates = profiles.filter { profile in
                    if let bundle = profile.bundleIdentifier, !bundle.isEmpty {
                        return bundle.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                    }
                    if let appId = profile.appId?.appIdId, !appId.isEmpty {
                        return appId == app.identifier
                    }
                    if let nameId = profile.appId?.identifier, !nameId.isEmpty {
                        return nameId.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                    }
                    return profile.name.localizedCaseInsensitiveContains(app.bundleIdentifier)
                }.map(\.dateExpire)
                if dates.isEmpty, let local = localExpirations[key] {
                    dates.append(local)
                }
                return SideloadAccountApp(id: app.identifier,
                                          name: app.name,
                                          bundleIdentifier: app.bundleIdentifier,
                                          profileCount: dates.count,
                                          profileExpirations: dates.sorted(),
                                          isInstalled: installed.contains(key),
                                          isInLibrary: libraryIDs.contains(key))
            }.sorted { lhs, rhs in
                if lhs.isInstalled != rhs.isInstalled { return lhs.isInstalled && !rhs.isInstalled }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            var owners = bundleOwners
            for app in apps { owners[app.bundleIdentifier.lowercased()] = account.appleID }
            bundleOwners = owners
            if let data = try? JSONEncoder().encode(owners) {
                UserDefaults.standard.set(data, forKey: Self.bundleOwnersKey)
            }
        } catch {
            errorMessage = friendly(error)
        }
    }

    /// 注销 Apple Developer 账户下未安装的 App ID；删除后其相关描述文件失效。
    func deleteAccountApp(_ app: SideloadAccountApp) async -> Bool {
        #if DEBUG
        if isDemoMode {
            accountApps.removeAll { $0.id == app.id }
            statusMessage = "已注销 App ID：\(app.bundleIdentifier)"
            return true
        }
        #endif
        guard let account = activeAccount else {
            errorMessage = "请先登录 Apple ID。"
            return false
        }
        guard app.canDeleteAppID else {
            errorMessage = "该 App ID 当前已安装且关联描述文件，请先卸载对应应用后再注销。"
            return false
        }
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        errorMessage = nil
        isBusy = true
        busyText = "正在注销 App ID…"
        defer {
            isBusy = false
            busyText = nil
        }
        guard let auth = await freshAuthSession(for: account) else {
            errorMessage = "登录状态已失效，请重新登录 Apple ID 后重试。"
            return false
        }
        let portal = DeveloperPortal()
        var team = Team(identifier: account.teamIdentifier,
                        name: account.teamName,
                        type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                        account: auth.account)
        team.account = auth.account
        let target = AppID(identifier: app.id,
                           name: app.name,
                           bundleIdentifier: app.bundleIdentifier)
        do {
            _ = try await portal.deleteAppID(target, for: team, session: auth.session)
            accountApps.removeAll { $0.id == app.id }
            statusMessage = "已注销 App ID：\(app.bundleIdentifier)"
            return true
        } catch {
            errorMessage = "注销 App ID 失败：\(friendly(error))"
            return false
        }
    }

    private nonisolated static func accountInstalledBundleIDs(localApps: [InstalledDeviceApp]) -> Set<String> {
        var ids = Set(localApps.filter { !$0.isLeftoverData }.map { $0.bundleIdentifier.lowercased() })
        wq_load_display_names()
        for path in wq_ls_container_paths(nil) ?? [] {
            if let bundleID = wq_bundle_id_for_container(path), !bundleID.isEmpty {
                ids.insert(bundleID.lowercased())
            }
        }
        return ids
    }

    private func updateAccountAppFlags() {
        guard !accountApps.isEmpty else { return }
        let installed = Self.accountInstalledBundleIDs(localApps: installedApps)
        let libraryIDs = Set(library.map { $0.bundleIdentifier.lowercased() })
        accountApps = accountApps.map { app in
            let key = app.bundleIdentifier.lowercased()
            return SideloadAccountApp(id: app.id,
                                      name: app.name,
                                      bundleIdentifier: app.bundleIdentifier,
                                      profileCount: app.profileCount,
                                      profileExpirations: app.profileExpirations,
                                      isInstalled: installed.contains(key),
                                      isInLibrary: libraryIDs.contains(key))
        }
    }

    func uninstall(bundleID: String) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyText = "正在卸载…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        #if DEBUG
        if isDemoMode {
            installedApps.removeAll { $0.bundleIdentifier == bundleID }
            return true
        }
        #endif
        do {
            let pairingPath = try PairingStore.fileURL().path
            try await SideloadDeviceEngine.uninstall(bundleID: bundleID, pairingPath: pairingPath)
            installedApps.removeAll { $0.bundleIdentifier == bundleID }
            persistInstalledAppCaches()
            AppContainerIndex.shared.register(apps: installedApps)
            updateAccountAppFlags()
            statusMessage = "已卸载 \(bundleID)"
            return true
        } catch {
            errorMessage = friendly(error)
            return false
        }
    }

    // MARK: - 本机 GT Go 自续签

    /// 使用当前 Apple ID 从官方 appcast 下载 GT Go IPA，重签并覆盖安装本机。
    func renewSelf(silent: Bool = false) async -> Bool {
        guard !isBusy else { return false }
        #if DEBUG
        if isDemoMode {
            statusMessage = "演示：已续签本机 GT Go"
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: true, message: "演示：已续签本机 GT Go", silent: silent)
            return true
        }
        #endif
        guard !AppEnvironment.isLiveContainer else {
            let message = "LiveContainer 内由宿主负责续签，请安装独立版 GT Go 后使用自续签。"
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
        let profile = SelfAppProfile.current()
        guard let baseID = profile.bundleIdentifier,
              baseID.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame,
              Bundle.main.bundleIdentifier?.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame else {
            let message = "当前 GT Go 不是原始包名 com.ddh.GTGo，请卸载后重新安装独立版再使用自续签。"
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
        guard let account = activeAccount else {
            let message = "请先在侧载设置登录 Apple ID。"
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
        if let team = profile.teamIdentifier, !team.isEmpty,
           team.caseInsensitiveCompare(account.teamIdentifier) != .orderedSame {
            let message = "当前 GT Go 由团队 \(team) 签名，请先切换到对应 Apple ID 账号。"
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
        guard PairingStore.hasClassicPairing else {
            let message = "请先在设备配对导入经典配对文件。"
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
        isBusy = true
        busyText = "准备续签…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
            SideloadDeviceEngine.closeCachedTunnel()
        }
        do {
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("会话已失效，请重新登录。")
            }
            let portal = DeveloperPortal()
            var team = Team(identifier: account.teamIdentifier,
                            name: account.teamName,
                            type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                            account: auth.account)
            team.account = auth.account
            let existingKeyStore: KeyStore? = {
                guard let file = account.certificateFileName,
                      let data = SideloadStore.loadCertificate(file) else { return nil }
                return try? KeyStore(p12Data: data)
            }()
            let ensured = try await SideloadSigningService.ensureKeyStore(
                existing: existingKeyStore,
                localCandidates: SideloadStore.localCertificateCandidates(),
                team: team,
                session: auth.session,
                portal: portal
            )
            let p12Name = try SideloadStore.saveCertificate(ensured.p12Data, accountID: account.id)
            if var stored = accounts.first(where: { $0.id == account.id }) {
                stored.certificateFileName = p12Name
                stored.certificateSerial = ensured.keyStore.certificate.serialNumberHex
                stored.certificateName = ensured.keyStore.certificate.commonName
                stored.certificateExpiry = ensured.keyStore.certificate.notAfter
                stored.lastError = nil
                if let idx = accounts.firstIndex(where: { $0.id == stored.id }) { accounts[idx] = stored }
                try SideloadStore.saveAccounts(accounts)
            }
            pruneDuplicateCertificates(keepingFileName: p12Name,
                                       serial: ensured.keyStore.certificate.serialNumberHex)

            busyText = "获取安装包…"
            guard let info = await AppUpdateService.shared.infoForSelfRenew(),
                  let rawURL = info.url, !rawURL.isEmpty,
                  let downloadURL = URL(string: AppUpdateService.shared.proxiedDownloadURL(rawURL)) else {
                throw SideloadUserError("无法获取 GT Go 安装包地址。")
            }
            var request = URLRequest(url: downloadURL)
            request.timeoutInterval = 120
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw SideloadUserError("下载 GT Go 失败：HTTP \(http.statusCode)")
            }
            busyText = "解析安装包…"
            let ipaInfo = try SideloadIPAInspector.inspect(tempURL)
            guard ipaInfo.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame else {
                throw SideloadUserError("下载的安装包不是 GT Go（\(ipaInfo.bundleIdentifier)）。")
            }
            let item = SideloadedIPA(id: UUID(),
                                     name: "GT Go",
                                     bundleIdentifier: ipaInfo.bundleIdentifier,
                                     version: ipaInfo.version,
                                     fileName: "",
                                     extensionBundleIdentifiers: ipaInfo.extensionBundleIdentifiers,
                                     importedAt: Date(),
                                     accountID: account.id,
                                     expirationDate: nil,
                                     lastRenewedAt: nil,
                                     lastError: nil,
                                     certificateSerial: ensured.keyStore.certificate.serialNumberHex,
                                     profileName: nil)
            let pairingPath = try PairingStore.fileURL().path
            let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
            busyText = "安装中…"
            defaults.set(Date(), forKey: SideloadSettingsKeys.lastScheduledRun)
            SideloadRenewScheduler.scheduleIfNeeded()
            let result = try await SideloadSigningService.resignAndInstall(
                item: item,
                ipaURL: tempURL,
                keyStore: ensured.keyStore,
                team: team,
                session: auth.session,
                portal: portal,
                deviceUDID: udid,
                deviceName: UIDevice.current.name,
                pairingPath: pairingPath,
                matchedInstalledBundleIDs: ["com.ddh.GTGo"],
                overwriteTargetBundleID: "com.ddh.GTGo",
                installMode: .overwrite,
                explicitInstallChoice: false,
                preserveBundleIdentifiers: true,
                progress: { [weak self] text in
                    Task { @MainActor in self?.busyText = text }
                }
            )
            if let appIndex = installedApps.firstIndex(where: {
                $0.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
            }) {
                installedApps[appIndex].profileExpiration = result.profile.expirationDate
                persistInstalledAppCaches()
            }
            statusMessage = "已续签，重新打开生效。"
            appendRenewalLog(
                appName: "GT Go",
                bundleIdentifier: "com.ddh.GTGo",
                action: "自续签",
                success: true,
                message: "已续签并安装，有效期至 \(renewalDateText(result.profile.expirationDate))，重开生效",
                silent: silent
            )
            return true
        } catch {
            let message = friendly(error)
            if !silent { errorMessage = message }
            appendRenewalLog(appName: "GT Go", bundleIdentifier: "com.ddh.GTGo", action: "自续签",
                             success: false, message: message, silent: silent)
            return false
        }
    }

    /// 检测仍在本机安装、且通过 GT Go 侧载的应用（用于禁止在未卸载时关闭侧载功能）。
    func installedGTGoAppNames() -> [String] {
        var installedIDs = Self.accountInstalledBundleIDs(localApps: installedApps)
        var namesByID: [String: String] = [:]
        for app in installedApps where !app.isLeftoverData {
            namesByID[app.bundleIdentifier.lowercased()] = app.name
        }
        for item in library {
            let key = (item.signedBundleIdentifier ?? item.bundleIdentifier).lowercased()
            if namesByID[key] == nil { namesByID[key] = item.name }
            if namesByID[item.bundleIdentifier.lowercased()] == nil {
                namesByID[item.bundleIdentifier.lowercased()] = item.name
            }
        }
        var names: [String] = []
        var seen = Set<String>()
        for installedID in installedIDs {
            let key = installedID.lowercased()
            let legacySuffix = key.range(of: "\\.gtgo[0-9a-z]{6}$", options: .regularExpression) != nil
            let libraryMatch = library.contains { item in
                let mainID = item.bundleIdentifier.lowercased()
                let signedID = item.signedBundleIdentifier?.lowercased() ?? ""
                let matches = mainID == key || (!signedID.isEmpty && signedID == key)
                return matches && (item.expirationDate != nil || !signedID.isEmpty)
            }
            guard legacySuffix || libraryMatch else { continue }
            let name = namesByID[key] ?? key
            if seen.insert(key).inserted { names.append(name) }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - 到期通知与自动续签

    private func libraryItemIsInstalled(_ item: SideloadedIPA) -> Bool {
        let target = item.signedBundleIdentifier ?? item.bundleIdentifier
        return installedApps.contains { app in
            !app.isLeftoverData && (app.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame
                || app.bundleIdentifier.caseInsensitiveCompare(target) == .orderedSame)
        }
    }

    func dueItemIDs(now: Date = Date()) -> [UUID] {
        let threshold = now.addingTimeInterval(Double(renewLeadDays) * 24 * 3600)
        return library
            .filter { item in
                guard libraryItemIsInstalled(item), let expiration = item.expirationDate else { return false }
                return expiration <= threshold
            }
            .sorted { ($0.expirationDate ?? .distantFuture) < ($1.expirationDate ?? .distantFuture) }
            .map(\.id)
    }

    private func scheduledItemIDs(now: Date = Date()) -> [UUID] {
        guard scheduledRenewal != .off else { return [] }
        let interval = SideloadScheduleConfig.interval()
        return library
            .filter { item in
                guard libraryItemIsInstalled(item), item.expirationDate != nil else { return false }
                guard let renewed = item.lastRenewedAt else { return true }
                return now.timeIntervalSince(renewed) >= interval
            }
            .map(\.id)
    }

    func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func rescheduleNotifications() {
        cancelExpiryNotifications()
        guard notificationsEnabled else { return }
        let center = UNUserNotificationCenter.current()
        for item in library {
            guard let expiration = item.expirationDate, expiration > Date() else { continue }
            let reminder = expiration.addingTimeInterval(-24 * 3600)
            let fireDate = max(reminder, Date().addingTimeInterval(5))
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                                             from: fireDate)
            let content = UNMutableNotificationContent()
            content.title = "侧载应用即将到期"
            content.body = "\(item.name) 将在明天到期，点按续签。"
            content.sound = .default
            content.userInfo = ["bundleID": item.bundleIdentifier, "itemID": item.id.uuidString]
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: expiryNotificationID(item.id),
                                                content: content,
                                                trigger: trigger)
            center.add(request)
        }
    }

    private func cancelExpiryNotifications() {
        let identifiers = library.map { expiryNotificationID($0.id) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    private func cancelExpiryNotification(for item: SideloadedIPA) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [expiryNotificationID(item.id)]
        )
    }

    private func expiryNotificationID(_ id: UUID) -> String { "sideload.expiry.\(id.uuidString)" }

    private func postLocalNotification(title: String, body: String, identifier: String,
                                       userInfo: [AnyHashable: Any]) {
        guard !suppressSilentRenewNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier,
                                                                     content: content,
                                                                     trigger: trigger))
    }

    /// 使用保存的同一 Anisette 身份刷新 OTP，再调用开发者服务，避免 1100 session expired。
    private func freshAuthSession(for account: SideloadAccount) async -> AuthSession? {
        guard let stored = try? JSONDecoder().decode(AuthSession.self, from: account.sessionData) else {
            return nil
        }
        guard let refreshed = try? await SideloadSigningService.refreshAnisette(for: account) else {
            return stored
        }
        var session = stored.session
        session.anisetteData = refreshed.data
        let updated = AuthSession(account: stored.account, session: session)
        if var storedAccount = accounts.first(where: { $0.id == account.id }) {
            if let blob = refreshed.adiBlob { storedAccount.anisetteAdiBlob = blob }
            if let data = try? JSONEncoder().encode(updated) {
                storedAccount.sessionData = data
                if let idx = accounts.firstIndex(where: { $0.id == storedAccount.id }) {
                    accounts[idx] = storedAccount
                    try? SideloadStore.saveAccounts(accounts)
                }
            }
        }
        return updated
    }

    private static func renewalDemoDateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func friendly(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    #if DEBUG
    private static let demoInstalledApps: [InstalledDeviceApp] = {
        let now = Date()
        let demoBundlePath = FileManager.default.temporaryDirectory
            .appendingPathComponent("GTDemoInstalledApp.app", isDirectory: true).path
        return [
            InstalledDeviceApp(bundleIdentifier: "com.example.demoapp",
                               name: "示例应用",
                               version: "20",
                               shortVersion: "2.0",
                               path: "/private/var/containers/Bundle/Application/Demo/Demo.app",
                               container: "",
                               applicationType: "User",
                               channel: .sideload,
                               installDate: now.addingTimeInterval(-6 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-2 * 3600),
                               usageBytes: 86_000_000,
                               ownerAppleID: "demo@example.com"),
            InstalledDeviceApp(bundleIdentifier: "com.example.sidestore",
                               name: "SideStore",
                               version: "10",
                               shortVersion: "1.0",
                               path: "/private/var/containers/Bundle/Application/SideStore/SideStore.app",
                               container: "",
                               applicationType: "User",
                               channel: .sideload,
                               installDate: now.addingTimeInterval(-2 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-6 * 3600),
                               usageBytes: 24_000_000,
                               ownerAppleID: "demo@example.com"),
            InstalledDeviceApp(bundleIdentifier: "com.example.installed.sideload",
                               name: "已安装示例",
                               version: "31",
                               shortVersion: "3.1",
                               path: demoBundlePath,
                               container: "",
                               applicationType: "User",
                               channel: .sideload,
                               teamIdentifier: "DEMO123456",
                               installDate: now.addingTimeInterval(-3 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-3600),
                               usageBytes: 42_000_000,
                               ownerAppleID: "demo@example.com",
                               profileExpiration: now.addingTimeInterval(5 * 24 * 3600)),
            InstalledDeviceApp(bundleIdentifier: "com.example.enterprise",
                               name: "企业示例",
                               version: "3",
                               shortVersion: "3.0",
                               path: "/private/var/containers/Bundle/Application/Enterprise/Enterprise.app",
                               container: "",
                               applicationType: "User",
                               channel: .enterprise,
                               installDate: now.addingTimeInterval(-20 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-24 * 3600),
                               usageBytes: 132_000_000,
                               ownerAppleID: "示例科技有限公司"),
            InstalledDeviceApp(bundleIdentifier: "com.example.store",
                               name: "商店示例",
                               version: "8",
                               shortVersion: "1.8",
                               path: "/private/var/containers/Bundle/Application/Store/Store.app",
                               container: "",
                               applicationType: "User",
                               channel: .appStore,
                               installDate: now.addingTimeInterval(-60 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-30 * 60),
                               usageBytes: 410_000_000,
                               ownerAppleID: "appleid@example.com"),
            InstalledDeviceApp(bundleIdentifier: "com.example.removed",
                               name: "已卸载示例",
                               version: "",
                               shortVersion: "",
                               path: "",
                               container: "/private/var/mobile/Containers/Data/Application/DemoLeftover",
                               applicationType: "Leftover",
                               channel: .leftover,
                               installDate: now.addingTimeInterval(-15 * 24 * 3600),
                               lastUsedDate: now.addingTimeInterval(-7 * 24 * 3600),
                               usageBytes: 58_000_000,
                               ownerAppleID: "demo@example.com",
                               isLeftoverData: true)
        ]
    }()

    private static func prepareDemoInstalledBundle() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("GTDemoInstalledApp.app", isDirectory: true)
        try? fm.createDirectory(at: dir.appendingPathComponent("PlugIns/DemoExtension.appex", isDirectory: true),
                                withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.installed.sideload",
            "CFBundleName": "已安装示例",
            "CFBundleDisplayName": "已安装示例",
            "CFBundleShortVersionString": "3.1",
            "CFBundleVersion": "31",
            "CFBundleExecutable": "DemoInstalled"
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: dir.appendingPathComponent("Info.plist"), options: .atomic)
        }
        let payload = dir.appendingPathComponent("DemoPayload.txt")
        if !fm.fileExists(atPath: payload.path) {
            try? Data("应用包内容示例\n".utf8).write(to: payload)
        }
    }

    private func installDemoData() {
        let now = Date()
        Self.prepareDemoInstalledBundle()
        renewalLogs = [
            SideloadRenewalLogEntry(
                date: now.addingTimeInterval(-600),
                appName: "示例应用",
                bundleIdentifier: "com.example.demoapp",
                action: "更新描述文件",
                trigger: "手动续签",
                success: true,
                message: "仅更新描述文件，有效期至 \(Self.renewalDemoDateText(now.addingTimeInterval(18 * 3600)))"
            ),
            SideloadRenewalLogEntry(
                date: now.addingTimeInterval(-1800),
                appName: "已安装示例",
                bundleIdentifier: "com.example.installed.sideload",
                action: "自动续签",
                trigger: "自动续签",
                success: false,
                message: "请先在设置 → 设备配对导入经典配对。"
            )
        ]
        let demoAccount = SideloadAccount(
            id: UUID(),
            appleID: "demo@example.com",
            displayName: "演示账户",
            teamIdentifier: "DEMO123456",
            teamName: "Personal Team",
            teamTypeRaw: TeamType.free.rawValue,
            sessionData: Data(),
            certificateFileName: nil,
            certificateSerial: "DEMO-CERT",
            certificateName: "Apple Development: Demo",
            certificateExpiry: now.addingTimeInterval(180 * 24 * 3600),
            createdAt: now,
            lastRenewedAt: now,
            lastError: nil
        )
        let secondAccount = SideloadAccount(
            id: UUID(),
            appleID: "demo2@example.com",
            displayName: "演示账户二",
            teamIdentifier: "DEMO654321",
            teamName: "Personal Team 2",
            teamTypeRaw: TeamType.free.rawValue,
            sessionData: Data(),
            certificateFileName: nil,
            certificateSerial: "DEMO-CERT-2",
            certificateName: "Apple Development: Demo 2",
            certificateExpiry: now.addingTimeInterval(150 * 24 * 3600),
            createdAt: now.addingTimeInterval(-5 * 24 * 3600),
            lastRenewedAt: now.addingTimeInterval(-5 * 24 * 3600),
            lastError: nil
        )
        accounts = [demoAccount, secondAccount]
        activeAccountID = demoAccount.id
        library = [
            SideloadedIPA(id: UUID(),
                          name: "示例应用",
                          bundleIdentifier: "com.example.demoapp",
                          version: "2.0",
                          fileName: "demo.ipa",
                          extensionBundleIdentifiers: [],
                          importedAt: now.addingTimeInterval(-6 * 24 * 3600),
                          accountID: demoAccount.id,
                          expirationDate: now.addingTimeInterval(18 * 3600),
                          lastRenewedAt: now.addingTimeInterval(-6 * 24 * 3600),
                          lastError: nil,
                          certificateSerial: demoAccount.certificateSerial,
                          profileName: "Demo Profile"),
            SideloadedIPA(id: UUID(),
                          name: "SideStore",
                          bundleIdentifier: "com.example.sidestore",
                          version: "1.0",
                          fileName: "sidestore.ipa",
                          extensionBundleIdentifiers: [],
                          importedAt: now.addingTimeInterval(-2 * 24 * 3600),
                          accountID: secondAccount.id,
                          expirationDate: now.addingTimeInterval(4 * 24 * 3600),
                          lastRenewedAt: now.addingTimeInterval(-2 * 24 * 3600),
                          lastError: nil,
                          certificateSerial: demoAccount.certificateSerial,
                          profileName: "Demo Profile")
        ]
        installedApps = Self.demoInstalledApps
        accountApps = Self.demoAccountApps
        let demoSource = SideloadSource(id: UUID(),
                                        name: "示例软件源",
                                        identifier: "com.example.source",
                                        subtitle: "用于预览 AltStore 格式软件源",
                                        iconURL: nil,
                                        website: "https://example.com",
                                        url: "https://example.com/source.json",
                                        addedAt: now,
                                        lastRefreshedAt: now,
                                        localFileName: nil)
        sources = [demoSource]
        sourceFeeds = [demoSource.id: Self.demoSourceFeed]
    }

    private static var demoSourceFeed: AltStoreFeed {
        let now = Date()
        return AltStoreFeed(
            name: "示例软件源",
            identifier: "com.example.source",
            subtitle: "用于预览 AltStore 格式软件源",
            iconURL: nil,
            website: "https://example.com",
            apps: [
                AltStoreApp(name: "示例应用",
                            bundleIdentifier: "com.example.demoapp",
                            developerName: "示例开发者",
                            subtitle: "演示应用",
                            localizedDescription: "这是用于验证软件源列表与版本下载界面的示例应用。",
                            iconURL: nil,
                            tintColor: nil,
                            versions: [
                                AltStoreVersion(version: "2.0",
                                                buildVersion: "20",
                                                date: now.addingTimeInterval(-3 * 24 * 3600),
                                                localizedDescription: "新增软件源支持。",
                                                downloadURL: "https://example.com/demo20.ipa",
                                                size: 28_000_000,
                                                minOSVersion: "15.0"),
                                AltStoreVersion(version: "1.9",
                                                buildVersion: "19",
                                                date: now.addingTimeInterval(-30 * 24 * 3600),
                                                localizedDescription: "上一个稳定版本。",
                                                downloadURL: "https://example.com/demo19.ipa",
                                                size: 27_000_000,
                                                minOSVersion: "15.0")
                            ]),
                AltStoreApp(name: "SideStore",
                            bundleIdentifier: "com.example.sidestore",
                            developerName: "SideStore",
                            subtitle: "演示应用商店",
                            localizedDescription: "用于验证软件源中的应用详情与版本列表。",
                            iconURL: nil,
                            tintColor: nil,
                            versions: [
                                AltStoreVersion(version: "1.0",
                                                buildVersion: "10",
                                                date: now.addingTimeInterval(-10 * 24 * 3600),
                                                localizedDescription: "初始版本。",
                                                downloadURL: "https://example.com/sidestore.ipa",
                                                size: 12_000_000,
                                                minOSVersion: "15.0")
                            ])
            ])
    }

    private static let demoAccountApps: [SideloadAccountApp] = [
        SideloadAccountApp(id: "DEMOAPP001", name: "示例应用",
                           bundleIdentifier: "com.example.demoapp",
                           profileCount: 1,
                           profileExpirations: [Date().addingTimeInterval(7 * 24 * 3600)],
                           isInstalled: true, isInLibrary: true),
        SideloadAccountApp(id: "DEMOSIDE002", name: "SideStore",
                           bundleIdentifier: "com.example.sidestore",
                           profileCount: 1,
                           profileExpirations: [Date().addingTimeInterval(4 * 24 * 3600)],
                           isInstalled: true, isInLibrary: true),
        SideloadAccountApp(id: "DEMOEXT004", name: "示例扩展（无描述文件）",
                           bundleIdentifier: "com.example.demoapp.extension",
                           profileCount: 0,
                           profileExpirations: [],
                           isInstalled: true, isInLibrary: false),
        SideloadAccountApp(id: "DEMOREMOTE3", name: "云端示例（未安装）",
                           bundleIdentifier: "com.example.remote",
                           profileCount: 1,
                           profileExpirations: [Date().addingTimeInterval(14 * 24 * 3600)],
                           isInstalled: false, isInLibrary: false)
    ]
    #endif
}

/// 后台定时续签：应用存活时由整点定时器探测，BGAppRefresh 作为系统唤醒兜底。
enum SideloadRenewScheduler {
    static let taskIdentifier = "com.ddh.GTGo.sideload.renew"
    static let processingTaskIdentifier = "com.ddh.GTGo.sideload.renew.processing"
    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: processingTaskIdentifier, using: .main) { task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleProcessing(processing)
        }
    }

    static func scheduleIfNeeded() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingTaskIdentifier)
        let defaults = UserDefaults.standard
        let auto = defaults.object(forKey: SideloadSettingsKeys.autoRenewEnabled) as? Bool ?? true
        let schedule = SideloadSchedule.current
        guard AppTab.sideload.isEnabled(), auto, schedule != .off else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        let calendar = Calendar.current
        let now = Date()
        let hourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        var next = calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? now.addingTimeInterval(3600)
        if schedule == .custom {
            let window = SideloadScheduleConfig.window()
            if !window.isAllDay {
                var attempts = 0
                while attempts < 48 && !window.contains(next, calendar: calendar) {
                    next = calendar.date(byAdding: .hour, value: 1, to: next) ?? next.addingTimeInterval(3600)
                    attempts += 1
                }
            }
        }
        request.earliestBeginDate = next
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            #if DEBUG
            NSLog("[Sideload] BGTask submit failed: %@", error.localizedDescription)
            #endif
        }
        // BGAppRefresh 常被系统大幅延后；增加 BGProcessing 作为第二路兜底，允许在
        // 设备空闲且有网络时唤醒进程执行同一套自动续签探测。二者都仍由系统择机调度。
        let processingRequest = BGProcessingTaskRequest(identifier: processingTaskIdentifier)
        processingRequest.requiresNetworkConnectivity = true
        processingRequest.requiresExternalPower = false
        processingRequest.earliestBeginDate = next
        do {
            try BGTaskScheduler.shared.submit(processingRequest)
        } catch {
            #if DEBUG
            NSLog("[Sideload] BGProcessing submit failed: %@", error.localizedDescription)
            #endif
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        scheduleIfNeeded()
        let work = Task { @MainActor in
            let success = await SideloadManager.shared.performScheduledRenewal()
            task.setTaskCompleted(success: success)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    private static func handleProcessing(_ task: BGProcessingTask) {
        scheduleIfNeeded()
        let work = Task { @MainActor in
            let success = await SideloadManager.shared.performScheduledRenewal()
            task.setTaskCompleted(success: success)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}
