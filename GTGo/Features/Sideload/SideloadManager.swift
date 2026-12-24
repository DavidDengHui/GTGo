import Foundation
import UIKit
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
    static let anisetteMode = "sideload.anisetteMode"
    static let anisetteManualServer = "sideload.anisetteManualServer"
    static let anisetteCustomServer = "sideload.anisetteCustomServer"
    static let customIntervalValue = "sideload.customIntervalValue"
    static let customIntervalUnit = "sideload.customIntervalUnit"
    static let customWindowEnabled = "sideload.customWindowEnabled"
    static let customWindowStart = "sideload.customWindowStart"
    static let customWindowEnd = "sideload.customWindowEnd"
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
    @Published private(set) var library: [SideloadedIPA] = []
    @Published private(set) var installedApps: [InstalledDeviceApp] = []
    @Published private(set) var accountApps: [SideloadAccountApp] = []
    @Published private(set) var isLoadingAccountApps = false
    @Published private(set) var isBusy = false
    @Published var busyText: String?
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var deviceMessage: String = ""
    @Published var twoFactorChallenge: SideloadTwoFactorChallenge?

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

    @Published var autoRenewEnabled: Bool = UserDefaults.standard.object(forKey: SideloadSettingsKeys.autoRenewEnabled) as? Bool ?? true {
        didSet {
            guard oldValue != autoRenewEnabled else { return }
            defaults.set(autoRenewEnabled, forKey: SideloadSettingsKeys.autoRenewEnabled)
            SideloadRenewScheduler.scheduleIfNeeded()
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
            SideloadRenewScheduler.scheduleIfNeeded()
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

    private let defaults = UserDefaults.standard
    private var twoFactorContinuation: CheckedContinuation<TwoFactorResponse, Error>?
    private var isDemoMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["GT_SIDELOAD_DEMO"] != nil
        #else
        false
        #endif
    }

    private init() {
        reloadFromDisk()
        #if DEBUG
        if isDemoMode { installDemoData() }
        #endif
    }

    var activeAccount: SideloadAccount? { accounts.first }

    var customIntervalMaxValue: Int { customIntervalUnit == .hours ? 168 : 30 }

    func setCustomIntervalUnit(_ unit: SideloadIntervalUnit) {
        customIntervalUnit = unit
        let maxValue = unit == .hours ? 168 : 30
        if customIntervalValue > maxValue { customIntervalValue = maxValue }
        if customIntervalValue < 1 { customIntervalValue = 1 }
    }

    var scheduleFooter: String {
        guard scheduledRenewal == .custom else {
            return "到期前一天推送提醒；后台按系统调度执行。"
        }
        let unit = customIntervalUnit.title
        let window = SideloadScheduleConfig.window()
        if customWindowEnabled && !window.isAllDay {
            return "每 \(customIntervalValue) \(unit)，在 \(window.displayText) 时间窗口内后台执行。"
        }
        return "每 \(customIntervalValue) \(unit)后台执行，由系统调度。"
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
        if let item = libraryItem(matching: target) { return item.name }
        return target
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
        rescheduleNotifications()
    }

    func handleForeground() async {
        SideloadRenewScheduler.scheduleIfNeeded()
        if notificationsEnabled && !library.isEmpty && !isDemoMode {
            requestNotificationPermissionIfNeeded()
        }
        rescheduleNotifications()
        guard autoRenewEnabled, !isBusy else { return }
        var due = dueItemIDs()
        if scheduledRenewal != .off {
            let windowOK = scheduledRenewal != .custom || SideloadScheduleConfig.window().contains(Date())
            let interval = SideloadScheduleConfig.interval()
            let last = defaults.object(forKey: SideloadSettingsKeys.lastScheduledRun) as? Date
            if windowOK, last == nil || Date().timeIntervalSince(last!) >= interval {
                defaults.set(Date(), forKey: SideloadSettingsKeys.lastScheduledRun)
                due.append(contentsOf: scheduledItemIDs())
            }
        }
        let unique = Array(Set(due))
        if !unique.isEmpty {
            _ = await renewItems(ids: unique, silent: true, title: "正在自动续签…")
        }
    }

    func handleBackground() {
        SideloadRenewScheduler.scheduleIfNeeded()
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
        busyText = "正在登录 Apple ID…"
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
            try SideloadStore.saveAccounts(accounts)
            statusMessage = "已登录 \(account.displayName)（\(account.teamName)）"
            if notificationsEnabled { requestNotificationPermissionIfNeeded() }
            rescheduleNotifications()
            await refreshAccountApps()
            return true
        } catch {
            // 登录失败后自动清理 2FA 与 Anisette 缓存，下一次点击登录会使用全新临时身份。
            cancelTwoFactor()
            AnisetteDataManager.shared.clearCache()
            errorMessage = friendly(error)
            return false
        }
    }

    func logout() {
        cancelTwoFactor()
        for account in accounts {
            if let file = account.certificateFileName {
                SideloadStore.deleteCertificate(file)
            }
        }
        accounts = []
        accountApps = []
        try? SideloadStore.saveAccounts([])
        statusMessage = "已退出登录"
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

    // MARK: - IPA 书库

    func importIPA(from source: URL) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyText = "正在读取 IPA…"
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
            statusMessage = "已导入 \(item.name)（\(item.bundleIdentifier)）"
            return true
        } catch {
            errorMessage = "IPA 无效或读取失败：\(error.localizedDescription)"
            return false
        }
    }

    /// 从 http(s) 链接下载 IPA，按包内 Info.plist 的真实 Bundle ID 识别并入库。
    func importIPAFromLink(_ raw: String) async -> String? {
        guard !isBusy else { return "正在处理中，请稍后再试。" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return "请输入有效的 http(s) IPA 链接。"
        }
        isBusy = true
        busyText = "正在下载 IPA…"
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
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "下载失败：HTTP \(http.statusCode)"
            }
            busyText = "正在解析 IPA…"
            let info = try SideloadIPAInspector.inspect(tempURL)
            let item = try SideloadStore.importIPA(from: tempURL, info: info)
            library.insert(item, at: 0)
            try SideloadStore.saveLibrary(library)
            statusMessage = "已导入 \(item.name)（\(item.bundleIdentifier)）"
            return nil
        } catch {
            return "IPA 无效或下载失败：\(error.localizedDescription)"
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

    func renew(appID: String, silent: Bool = false) async -> Bool {
        guard let item = libraryItem(matching: appID) else {
            if !silent { errorMessage = "未找到应用：\(appID)" }
            return false
        }
        return await renewItem(id: item.id, silent: silent)
    }

    func renewItem(id: UUID, silent: Bool = false) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理中，请稍后再试。" }
            return false
        }
        isBusy = true
        busyText = silent ? "正在自动续签…" : "正在重签名并安装…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        return await renewItemUnlocked(id: id, silent: silent)
    }

    @discardableResult
    func renewAll(force: Bool, silent: Bool) async -> Bool {
        guard !isBusy else {
            if !silent { errorMessage = "正在处理中，请稍后再试。" }
            return false
        }
        let ids = force ? library.map(\.id) : dueItemIDs()
        guard !ids.isEmpty else {
            if !silent { statusMessage = "没有需要续签的应用" }
            return true
        }
        isBusy = true
        busyText = silent ? "正在自动续签 \(ids.count) 个应用…" : "正在续签 \(ids.count) 个应用…"
        if !silent { errorMessage = nil }
        defer {
            isBusy = false
            busyText = nil
        }
        let result = await renewItems(ids: ids, silent: silent, title: nil)
        if silent && result.failed > 0, notificationsEnabled {
            postLocalNotification(title: "自动续签未完成",
                                  body: "\(result.failed) 个应用续签失败，请打开侧载查看。",
                                  identifier: "sideload.auto.fail.\(UUID().uuidString)",
                                  userInfo: [:])
        }
        return result.failed == 0
    }

    func performScheduledRenewal() async -> Bool {
        if scheduledRenewal == .custom, !SideloadScheduleConfig.window().contains(Date()) {
            SideloadRenewScheduler.scheduleIfNeeded()
            return true
        }
        defaults.set(Date(), forKey: SideloadSettingsKeys.lastScheduledRun)
        guard autoRenewEnabled, !isBusy else { return true }
        let ids = Array(Set(dueItemIDs() + scheduledItemIDs()))
        guard !ids.isEmpty else { return true }
        isBusy = true
        busyText = "正在定时续签 \(ids.count) 个应用…"
        defer {
            isBusy = false
            busyText = nil
        }
        let result = await renewItems(ids: ids, silent: true, title: nil)
        if result.failed > 0, notificationsEnabled {
            postLocalNotification(title: "定时续签未完成",
                                  body: "\(result.failed) 个应用续签失败，请打开侧载查看。",
                                  identifier: "sideload.scheduled.fail.\(UUID().uuidString)",
                                  userInfo: [:])
        }
        return result.failed == 0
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
            statusMessage = "已续签 \(success) 个应用" + (failed > 0 ? "，\(failed) 个失败" : "")
        }
        return (success, failed)
    }

    private func renewItemUnlocked(id: UUID, silent: Bool) async -> Bool {
        guard let index = library.firstIndex(where: { $0.id == id }) else { return false }
        var item = library[index]

        #if DEBUG
        if isDemoMode {
            item.expirationDate = Date().addingTimeInterval(7 * 24 * 3600)
            item.lastRenewedAt = Date()
            item.lastError = nil
            library[index] = item
            try? SideloadStore.saveLibrary(library)
            if silent { statusMessage = "已自动续签 \(item.name)" }
            rescheduleNotifications()
            return true
        }
        #endif

        do {
            guard let account = account(for: item) else {
                throw SideloadUserError("请先登录 Apple ID。")
            }
            guard PairingStore.hasClassicPairing else {
                throw SideloadUserError("免 VPN 直连需要经典配对文件，请在设置→设备配对导入。")
            }
            return await tryRenewUsingDevice(item: item, index: index, account: account, silent: silent)
        } catch {
            item.lastError = friendly(error)
            library[index] = item
            try? SideloadStore.saveLibrary(library)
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

    private func tryRenewUsingDevice(item: SideloadedIPA, index: Int, account: SideloadAccount, silent: Bool) async -> Bool {
        var updated = item
        do {
            guard let auth = await freshAuthSession(for: account) else {
                throw SideloadUserError("Apple ID 会话无效，请重新登录。")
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
            let udid = try await SideloadDeviceEngine.fetchUDID(pairingPath: pairingPath)
            let ipaURL = try SideloadStore.ipaURL(for: item)
            guard FileManager.default.fileExists(atPath: ipaURL.path) else {
                throw SideloadUserError("原始 IPA 文件已丢失，请重新导入。")
            }
            let profile = try await SideloadSigningService.resignAndInstall(
                item: item,
                ipaURL: ipaURL,
                keyStore: ensured.keyStore,
                team: team,
                session: auth.session,
                portal: portal,
                deviceUDID: udid,
                deviceName: UIDevice.current.name,
                pairingPath: pairingPath
            )

            updated = item
            updated.expirationDate = profile.expirationDate
            updated.lastRenewedAt = Date()
            updated.lastError = nil
            updated.accountID = account.id
            updated.certificateSerial = ensured.keyStore.certificate.serialNumberHex
            updated.profileName = profile.name
            library[index] = updated
            try SideloadStore.saveLibrary(library)

            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastRenewedAt = Date()
                accounts[accountIndex].lastError = nil
                try SideloadStore.saveAccounts(accounts)
            }
            if let appIndex = installedApps.firstIndex(where: { $0.bundleIdentifier == item.bundleIdentifier }) {
                _ = appIndex
            }
            statusMessage = silent ? "已自动续签 \(item.name)" : "已续签并安装 \(item.name)"
            rescheduleNotifications()
            return true
        } catch {
            updated.lastError = friendly(error)
            library[index] = updated
            try? SideloadStore.saveLibrary(library)
            if let accountIndex = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[accountIndex].lastError = updated.lastError
                try? SideloadStore.saveAccounts(accounts)
            }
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

    // MARK: - 本机应用

    func refreshInstalledApps() async {
        #if DEBUG
        if isDemoMode {
            installedApps = Self.demoInstalledApps
            deviceMessage = ""
            return
        }
        #endif

        guard PairingStore.hasClassicPairing else {
            installedApps = []
            deviceMessage = "请在设置→设备配对导入经典配对文件"
            return
        }
        guard LocalLoopback.hasUsableInterface else {
            installedApps = []
            deviceMessage = "需连接 Wi-Fi 或个人热点"
            return
        }
        deviceMessage = "正在读取应用列表…"
        do {
            let pairingPath = try PairingStore.fileURL().path
            installedApps = try await SideloadDeviceEngine.fetchInstalledApps(pairingPath: pairingPath)
            deviceMessage = installedApps.isEmpty ? "未读取到用户应用" : ""
            updateAccountAppFlags()
        } catch {
            installedApps = []
            deviceMessage = friendly(error)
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
        guard let auth = await freshAuthSession(for: account) else {
            accountApps = []
            return
        }
        isLoadingAccountApps = true
        defer { isLoadingAccountApps = false }
        let portal = DeveloperPortal()
        var team = Team(identifier: account.teamIdentifier,
                        name: account.teamName,
                        type: TeamType(rawValue: account.teamTypeRaw) ?? .free,
                        account: auth.account)
        team.account = auth.account
        do {
            let apps = try await portal.fetchAppIDs(for: team, session: auth.session)
            let profiles = (try? await portal.listProvisioningProfiles(includeTeamProfiles: true,
                                                                       for: team,
                                                                       session: auth.session)) ?? []
            var profilesByBundle: [String: [Date]] = [:]
            for profile in profiles {
                guard let bundle = profile.bundleIdentifier else { continue }
                profilesByBundle[bundle.lowercased(), default: []].append(profile.dateExpire)
            }
            let installed = Set(installedApps.map { $0.bundleIdentifier.lowercased() })
            let libraryIDs = Set(library.map { $0.bundleIdentifier.lowercased() })
            accountApps = apps.map { app in
                let key = app.bundleIdentifier.lowercased()
                let dates = profilesByBundle[key] ?? []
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
        } catch {
            errorMessage = friendly(error)
        }
    }

    private func updateAccountAppFlags() {
        guard !accountApps.isEmpty else { return }
        let installed = Set(installedApps.map { $0.bundleIdentifier.lowercased() })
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
            statusMessage = "已卸载 \(bundleID)"
            return true
        } catch {
            errorMessage = friendly(error)
            return false
        }
    }

    // MARK: - 到期通知与自动续签

    func dueItemIDs(now: Date = Date()) -> [UUID] {
        let threshold = now.addingTimeInterval(Double(renewLeadDays) * 24 * 3600)
        return library
            .filter { item in
                guard item.expirationDate != nil else { return false }
                return item.expirationDate! <= threshold
            }
            .sorted { ($0.expirationDate ?? .distantFuture) < ($1.expirationDate ?? .distantFuture) }
            .map(\.id)
    }

    private func scheduledItemIDs(now: Date = Date()) -> [UUID] {
        guard scheduledRenewal != .off else { return [] }
        let interval = SideloadScheduleConfig.interval()
        return library
            .filter { item in
                guard item.expirationDate != nil else { return false }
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

    private func friendly(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    #if DEBUG
    private static let demoInstalledApps: [InstalledDeviceApp] = [
        InstalledDeviceApp(bundleIdentifier: "com.example.demoapp",
                           name: "示例应用",
                           version: "20",
                           shortVersion: "2.0",
                           path: "/private/var/containers/Bundle/Application/Demo/Demo.app",
                           container: "",
                           applicationType: "User"),
        InstalledDeviceApp(bundleIdentifier: "com.example.sidestore",
                           name: "SideStore",
                           version: "10",
                           shortVersion: "1.0",
                           path: "/private/var/containers/Bundle/Application/SideStore/SideStore.app",
                           container: "",
                           applicationType: "User")
    ]

    private func installDemoData() {
        let now = Date()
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
        accounts = [demoAccount]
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
                          accountID: demoAccount.id,
                          expirationDate: now.addingTimeInterval(4 * 24 * 3600),
                          lastRenewedAt: now.addingTimeInterval(-2 * 24 * 3600),
                          lastError: nil,
                          certificateSerial: demoAccount.certificateSerial,
                          profileName: "Demo Profile")
        ]
        installedApps = Self.demoInstalledApps
        accountApps = Self.demoAccountApps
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
        SideloadAccountApp(id: "DEMOREMOTE3", name: "云端示例（未安装）",
                           bundleIdentifier: "com.example.remote",
                           profileCount: 1,
                           profileExpirations: [Date().addingTimeInterval(14 * 24 * 3600)],
                           isInstalled: false, isInLibrary: false)
    ]
    #endif
}

/// 后台定时续签：BGAppRefresh 由系统调度，回到前台时也会补检查。
enum SideloadRenewScheduler {
    static let taskIdentifier = "com.ddh.GTGo.sideload.renew"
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
    }

    static func scheduleIfNeeded() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        let defaults = UserDefaults.standard
        let auto = defaults.object(forKey: SideloadSettingsKeys.autoRenewEnabled) as? Bool ?? true
        let schedule = SideloadSchedule.current
        guard auto, schedule != .off else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        let interval = SideloadScheduleConfig.interval()
        if schedule == .custom {
            let now = Date()
            let last = defaults.object(forKey: SideloadSettingsKeys.lastScheduledRun) as? Date
            let due = last.map { $0.addingTimeInterval(interval) } ?? now.addingTimeInterval(interval)
            let window = SideloadScheduleConfig.window()
            request.earliestBeginDate = window.nextAllowedDate(after: max(due, now))
        } else {
            request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        }
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            #if DEBUG
            NSLog("[Sideload] BGTask submit failed: %@", error.localizedDescription)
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
}
