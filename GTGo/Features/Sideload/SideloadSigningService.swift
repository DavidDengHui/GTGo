import Foundation
import UIKit
import SideSign

struct ResignedInstallResult: Sendable {
    let profile: ProvisioningProfile
    let signedBundleIdentifier: String
    let signedExtensionBundleIdentifiers: [String]
    let didRenameBundleIdentifier: Bool
}

enum SideloadSigningService {
    static let defaultServerCatalogURL = URL(string: "https://servers.sidestore.io/servers.json")!
    static let defaultODAMetadataURL = URL(string: "https://zzz.haus/oda.json")!

    /// 2026-11 后优先使用仍由 macOS/Windows ADI 支持的服务器；顺序参考 siboot。
    static let knownAnisetteServers: [SideloadAnisetteServerOption] = [
        .init(name: "iLoader", address: "https://ani.iloader.app"),
        .init(name: "SideStore New", address: "https://new.ani.sidestore.io"),
        .init(name: "StikStore 3", address: "https://ani3.stikstore.app"),
        .init(name: "StikStore 2", address: "https://ani2.stikstore.app"),
        .init(name: "iLoader 2", address: "https://ani2.iloader.app"),
        .init(name: "jkcoxson Mac", address: "https://mac-ani.jkcoxson.com"),
        .init(name: "jkcoxson", address: "https://ani.jkcoxson.com"),
        .init(name: "SideStore Win", address: "https://win.ani.sidestore.io"),
        .init(name: "SideStore", address: "https://ani.sidestore.io")
    ]

    private enum AnisetteAttempt {
        case remote(URL)
        case localODA
    }

    struct SideloadAnisetteIdentity: Sendable {
        /// nil 表示本机 ODA 模式。
        let server: String?
        let identifier: UUID
        let adiBlob: Data?
    }

    /// 参考 siboot：认证请求每次新连接、使用不被 503 拒绝的当前 Mac 客户端标识，
    /// 失败时清除 Anisette 缓存、轮换服务器与临时身份后自动重试。
    static func authenticate(
        appleID: String,
        password: String,
        anisette config: SideloadAnisetteConfiguration,
        progress: (@Sendable (String) -> Void)? = nil,
        verificationHandler: @escaping DeveloperPortal.VerificationHandler
    ) async throws -> (auth: AuthSession, teams: [Team], anisette: SideloadAnisetteIdentity) {
        let attempts = try await anisetteAttempts(for: config)
        guard !attempts.isEmpty else {
            throw SideloadUserError("没有可用的 Anisette 服务器，请检查网络后重试。")
        }
        var lastError: Error?
        var tried = 0
        var identityFailures = 0
        let maxIdentityFailures = 12
        for attempt in attempts {
            try Task.checkCancellation()
            tried += 1
            let isLocal: Bool
            switch attempt {
            case .localODA:
                isLocal = true
                progress?("生成本机 Anisette…")
            case .remote(let url):
                isLocal = false
                if tried == 1 {
                    progress?("Anisette \(url.host ?? url.absoluteString) 登录中…")
                } else {
                    progress?("切换线路 \(tried)/\(attempts.count)…")
                }
            }
            var identityRetries = 0
            let maxIdentityRetries = isLocal ? 4 : 4
            while true {
                try Task.checkCancellation()
                AnisetteDataManager.shared.clearCache()
                do {
                    let fetched = try await fetchAnisette(attempt: attempt, config: config, progress: progress)
                    progress?("验证 Apple ID…")
                    let portal = DeveloperPortal(session: Self.freshLoginSession())
                    let auth = try await portal.authenticate(
                        appleID: appleID,
                        password: password,
                        anisetteData: fetched.data,
                        xcodeVersion: "26.0",
                        verificationHandler: verificationHandler
                    )
                    let teams = try await portal.fetchTeams(for: auth.account, session: auth.session)
                    return (auth, teams, fetched.identity)
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastError = error
                    AnisetteDataManager.shared.clearCache()
                    // -29004：Apple 在本轮登录拒绝当前临时 Anisette 身份（环境不匹配，与账号密码无关），
                    // 换全新身份重试（对齐 siboot：约一半新身份会被拒）。
                    if Self.isEnvironmentMismatchError(error), identityRetries < maxIdentityRetries {
                        identityRetries += 1
                        identityFailures += 1
                        if identityFailures > maxIdentityFailures {
                            throw SideloadUserError("Apple 拒绝了本次登录使用的设备身份（-29004，与 Apple ID 和密码无关），请稍后重试或切换其它 Anisette 线路。")
                        }
                        progress?("更换身份重试（\(identityRetries)）…")
                        continue
                    }
                    if Self.isInvalidAccountError(error) {
                        throw Self.friendlyLoginError(error)
                    }
                    if !Self.isRetryableLoginError(error) {
                        throw Self.friendlyLoginError(error)
                    }
                    break
                }
            }
        }
        if config.mode == .local, let lastError {
            if Self.isEnvironmentMismatchError(lastError) {
                throw SideloadUserError("Apple 拒绝了本机设备身份（-29004，与 Apple ID 和密码无关），请稍后重试或改用远程 Anisette 线路。")
            }
            let mapped = Self.friendlyLoginError(lastError)
            if let userError = mapped as? SideloadUserError { throw userError }
            let detail = (lastError as? LocalizedError)?.errorDescription ?? lastError.localizedDescription
            throw SideloadUserError("本机 Anisette 登录失败：\(detail)")
        }
        throw Self.exhaustedLoginError(lastError, attempts: tried)
    }

    /// 返回本次登录可尝试的 Anisette 线路（自动模式按推荐顺序去重）。
    private static func anisetteAttempts(for config: SideloadAnisetteConfiguration) async throws -> [AnisetteAttempt] {
        switch config.mode {
        case .local:
            // 选择本机时只使用本机 ADI 凭据，不请求远程 Anisette 服务器。
            return [.localODA]
        case .manual:
            guard let url = URL(string: config.manualServer), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw SideloadUserError("请选择或填写有效的 Anisette 服务器。")
            }
            return [.remote(url)]
        case .custom:
            let trimmed = config.customServer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw SideloadUserError("请填写有效的 http(s) Anisette 服务器地址。")
            }
            return [.remote(url)]
        case .automatic:
            return try await automaticRemoteAttempts(for: config)
        }
    }

    private static func automaticRemoteAttempts(for config: SideloadAnisetteConfiguration) async throws -> [AnisetteAttempt] {
        var urls: [URL] = knownAnisetteServers.compactMap { URL(string: $0.address) }
        if let catalog = try? await AnisetteDataManager.shared.fetchServerList(from: defaultServerCatalogURL) {
            urls.append(contentsOf: catalog.servers
                .filter { !$0.isHidden }
                // 只保留 macOS（kind 2）/Windows（kind 1）ADI 或未声明类型的服务器；
                // 旧 Android ADI 服务器（kind 0）会被 Apple 以 -80046 拒绝（对齐 siboot）。
                .filter { $0.kind == nil || $0.kind == 1 || $0.kind == 2 }
                .compactMap { URL(string: $0.address) }
                .filter { $0.scheme?.lowercased() == "https" })
        }
        var seen = Set<String>()
        return urls.compactMap { url in
            let key = url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard seen.insert(key).inserted else { return nil }
            return .remote(url)
        }
    }

    private static func fetchAnisette(
        attempt: AnisetteAttempt,
        config: SideloadAnisetteConfiguration,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> (data: AnisetteData, identity: SideloadAnisetteIdentity) {
        let manager = AnisetteDataManager.shared
        let identifier = UUID()
        switch attempt {
        case .localODA:
            try await manager.setupFromRemote(
                serverSourceURL: defaultODAMetadataURL,
                force: false,
                progress: { message in progress?(message) }
            )
            manager.setMode(.localODA(libsDir: manager.remoteLibsDir))
            progress?("生成本机 ADI 凭据…")
            let result = try await manager.fetchAnisetteData(identifier: identifier)
            return (result.data, SideloadAnisetteIdentity(server: nil, identifier: identifier, adiBlob: result.newAdiBlob))
        case .remote(let url):
            progress?("获取 \(url.host ?? url.absoluteString) 凭据…")
            manager.setMode(.remote(server: url))
            let result = try await manager.fetchAnisetteData(identifier: identifier)
            return (result.data, SideloadAnisetteIdentity(server: url.absoluteString, identifier: identifier, adiBlob: result.newAdiBlob))
        }
    }

    /// 用登录时保存的同一份 Anisette 身份重新生成 OTP / 客户端时间，
    /// 避免开发者服务因旧 OTP 返回 1100「session has expired」。
    static func refreshAnisette(for account: SideloadAccount) async throws -> (data: AnisetteData, adiBlob: Data?)? {
        guard let identifier = account.anisetteIdentifier else { return nil }
        let manager = AnisetteDataManager.shared
        manager.clearCache()
        if let server = account.anisetteServer, let url = URL(string: server) {
            manager.setMode(.remote(server: url))
        } else if AnisetteDataManager.validateLibrariesExist(at: manager.libsDir) {
            manager.setMode(.localODA(libsDir: manager.libsDir))
        } else {
            return nil
        }
        let result = try await manager.fetchAnisetteData(identifier: identifier,
                                                         existingAdiBlob: account.anisetteAdiBlob)
        return (result.data, result.newAdiBlob)
    }

    /// 兼容旧调用：直接按配置获取 Anisette 数据。
    static func fetchAnisette(_ config: SideloadAnisetteConfiguration) async throws -> (data: AnisetteData, newAdiBlob: Data?) {
        let attempts = try await anisetteAttempts(for: config)
        guard let first = attempts.first else { throw SideloadUserError("没有可用的 Anisette 服务器。") }
        let manager = AnisetteDataManager.shared
        let identifier = UUID()
        switch first {
        case .localODA:
            try await manager.setupFromRemote(serverSourceURL: defaultODAMetadataURL, force: false)
            manager.setMode(.localODA(libsDir: manager.remoteLibsDir))
            return try await manager.fetchAnisetteData(identifier: identifier)
        case .remote(let url):
            manager.setMode(.remote(server: url))
            return try await manager.fetchAnisetteData(identifier: identifier)
        }
    }

    private static func freshLoginSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    /// Apple 503/-80045/-80046/-23782/-22410 等表示客户端或 Anisette 身份被拒，可换线路重试；
    /// 密码错误、验证码错误、429 与账户锁定不重试，避免扩大风控。
    private static func isRetryableLoginError(_ error: Error) -> Bool {
        if let e = error as? DeveloperPortalError {
            switch e {
            case .incorrectCredentials, .appSpecificPasswordRequired, .tooManyAttempts,
                 .userCancelled, .incorrectVerificationCode, .requiresTwoFactorAuthentication,
                 .accountRepairRequired, .noTeams, .invalidParameters:
                return false
            case .authenticationHandshakeFailed, .invalidAnisetteData, .invalid2FAResponse:
                return true
            default:
                return false
            }
        }
        if let e = error as? ServerError {
            switch e {
            case .underlyingError(let code, _):
                let stopCodes = [
                    GrandSlamAuthErrorCodes.incorrectCredentials,
                    GrandSlamAuthErrorCodes.appSpecificPasswordRequired,
                    GrandSlamAuthErrorCodes.appSpecificPasswordRequiredFallback,
                    GrandSlamAuthErrorCodes.incorrectVerificationCode,
                    GrandSlamAuthErrorCodes.tooManyAttempts,
                    GrandSlamAuthErrorCodes.rateLimited,
                    -20209, // 账户安全锁定
                    -20970, // 账号信息校验未通过：换线路/重试无益，先确认账号
                    429
                ]
                return !stopCodes.contains(code)
            case .invalidResponseFormat(let raw):
                let lower = raw.lowercased()
                if lower.contains("429") || lower.contains("too many requests") { return false }
                return lower.contains("503") || lower.contains("service temporarily") || lower.contains("<html")
            case .badServerResponse(_, let json):
                let lower = json.lowercased()
                if lower.contains("429") || lower.contains("too many requests") { return false }
                return lower.contains("503") || lower.contains("service temporarily")
                    || lower.contains("-80045") || lower.contains("-80046")
                    || lower.contains("-23782") || lower.contains("-22410")
            case .missingKey(_, let json):
                let lower = json.lowercased()
                return lower.contains("503") || lower.contains("service temporarily") || lower.contains("<html")
            }
        }
        if error is AnisetteError || error is AnisetteProvisioningError || error is URLError { return true }
        return false
    }

    /// GSA 返回 -20970（账号信息校验未通过）。
    private static func isInvalidAccountError(_ error: Error) -> Bool {
        if let serverError = error as? ServerError,
           case .underlyingError(let code, _) = serverError,
           code == -20970 {
            return true
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return text.contains("-20970")
    }

    /// GSA 返回 -29004（possible environment mismatch）：当前临时 Anisette 身份被拒，需换新身份重试。
    private static func isEnvironmentMismatchError(_ error: Error) -> Bool {
        if let serverError = error as? ServerError,
           case .underlyingError(let code, _) = serverError,
           code == -29004 {
            return true
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return text.contains("-29004")
    }

    /// 将常见 GSA/开发者服务错误码转换为中文提示。
    private static func friendlyLoginError(_ error: Error) -> Error {
        if let serverError = error as? ServerError,
           case .underlyingError(let code, _) = serverError {
            switch code {
            case GrandSlamAuthErrorCodes.incorrectCredentials:
                return SideloadUserError("Apple ID 或密码不正确，请检查后重试。")
            case GrandSlamAuthErrorCodes.appSpecificPasswordRequired,
                 GrandSlamAuthErrorCodes.appSpecificPasswordRequiredFallback:
                return SideloadUserError("该 Apple ID 需要 App 专用密码，请在 Apple ID 账户设置中生成后重试。")
            case GrandSlamAuthErrorCodes.incorrectVerificationCode:
                return SideloadUserError("双重认证验证码不正确，请重新输入。")
            case GrandSlamAuthErrorCodes.tooManyAttempts:
                return SideloadUserError("验证码错误次数过多，请稍后再试。")
            case GrandSlamAuthErrorCodes.rateLimited:
                return SideloadUserError("请求过于频繁，Apple 已暂时限制登录，请稍后再试。")
            case -20970:
                return SideloadUserError("Apple 账号校验未通过（-20970），请确认 Apple ID 与密码正确后重试。")
            case -29004:
                return SideloadUserError("Apple 拒绝了当前设备身份（-29004，与账号密码无关），请稍后重试或切换其它 Anisette 线路。")
            default:
                break
            }
        }
        if let portalError = error as? DeveloperPortalError {
            switch portalError {
            case .incorrectCredentials:
                return SideloadUserError("Apple ID 或密码不正确，请检查后重试。")
            case .appSpecificPasswordRequired:
                return SideloadUserError("该 Apple ID 需要 App 专用密码，请在 Apple ID 账户设置中生成后重试。")
            case .incorrectVerificationCode:
                return SideloadUserError("双重认证验证码不正确，请重新输入。")
            case .tooManyAttempts:
                return SideloadUserError("验证码错误次数过多，请稍后再试。")
            default:
                break
            }
        }
        return error
    }

    private static func exhaustedLoginError(_ error: Error?, attempts: Int) -> Error {
        guard let error else { return SideloadUserError("登录失败，请重试。") }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let lower = text.lowercased()
        if lower.contains("-20970") {
            return SideloadUserError("Apple 账号校验未通过（-20970），请确认 Apple ID 与密码正确后重试。")
        }
        if lower.contains("-29004") {
            return SideloadUserError("Apple 连续拒绝了临时设备身份（-29004，与账号密码无关），已尝试 \(attempts) 条 Anisette 线路；请稍后重试。")
        }
        if lower.contains("-22406") {
            return SideloadUserError("Apple ID 或密码不正确，请检查后重试。")
        }
        if lower.contains("503") || lower.contains("service temporarily unavailable") {
            return SideloadUserError("Apple 登录服务暂时返回 503，已自动切换 \(attempts) 个 Anisette 线路重试仍失败；请稍后再试。")
        }
        if lower.contains("-80045") || lower.contains("-80046") || lower.contains("-23782") || lower.contains("-22410") {
            return SideloadUserError("Apple 拒绝了临时 Anisette 身份，已自动重置并切换 \(attempts) 条线路重试仍失败；请稍后再试。")
        }
        if lower.contains("<html") {
            return SideloadUserError("Apple 登录服务返回了异常页面，已切换 \(attempts) 条线路重试仍失败；请稍后再试。")
        }
        if error is AnisetteError || error is AnisetteProvisioningError || error is URLError {
            return SideloadUserError("Anisette 线路均不可用（网络异常或 Apple 临时断开连接），已尝试 \(attempts) 条线路；请检查网络后重试。")
        }
        return SideloadUserError("登录失败（已尝试 \(attempts) 条 Anisette 线路）：\(text)")
    }

    static func ensureKeyStore(
        existing: KeyStore?,
        localCandidates: [KeyStore] = [],
        team: Team,
        session: Session,
        portal: DeveloperPortal
    ) async throws -> (keyStore: KeyStore, p12Data: Data) {
        let remoteCerts = try await portal.fetchCertificates(for: team, session: session)
        let candidates = ([existing].compactMap { $0 }) + localCandidates
        for var keyStore in candidates {
            if let matched = remoteCerts.first(where: {
                $0.serialNumberHex.caseInsensitiveCompare(keyStore.certificate.serialNumberHex) == .orderedSame
            }) {
                keyStore.certificate.identifier = matched.identifier ?? keyStore.certificate.identifier
                if let expiry = keyStore.certificate.notAfter, expiry > Date().addingTimeInterval(86_400) {
                    return (keyStore, try keyStore.exportP12(password: nil))
                }
            }
        }

        let machineName = "GTGo-\(UIDevice.current.name)"
        do {
            let keyStore = try await portal.addCertificate(machineName: machineName,
                                                            type: .development,
                                                            to: team,
                                                            session: session)
            return (keyStore, try keyStore.exportP12(password: nil))
        } catch DeveloperPortalError.tooManyCertificates {
            // 优先撤销本 App 以前创建的旧证书；只动本机已知或名称以 GTGo- 开头的证书。
            let matchedByLocal = candidates.compactMap { candidate in
                remoteCerts.first { $0.serialNumberHex.caseInsensitiveCompare(candidate.certificate.serialNumberHex) == .orderedSame }
            }.first
            let ownOld = remoteCerts
                .filter { ($0.machineName ?? $0.name).hasPrefix("GTGo-") }
                .sorted { $0.expiryDate < $1.expiryDate }
                .first
            if let target = matchedByLocal ?? ownOld {
                _ = try await portal.revokeCertificate(target, for: team, session: session)
                let keyStore = try await portal.addCertificate(machineName: machineName,
                                                                type: .development,
                                                                to: team,
                                                                session: session)
                return (keyStore, try keyStore.exportP12(password: nil))
            }
            throw SideloadUserError("证书数量已达上限，且没有可自动替换的 GTGo 旧证书；请先在 Apple 开发者后台撤销旧证书后重试。")
        }
    }

    /// 完成一次签名并安装：注册设备/App ID、刷新描述文件、重签名 IPA、上传并安装。
    /// 若原始 Bundle ID 已被其他开发者团队占用（Apple 9401），自动生成团队唯一的替换包名，
    /// 同步改写主应用与扩展 Info.plist 后再签名安装。
    struct RefreshedProvisioningProfiles {
        let main: ProvisioningProfile
        let profiles: [ProvisioningProfile]
    }

    /// SideStore Refresh 等价逻辑：只为已注册的现有 App ID 重新下载描述文件，不重签、不上传应用包。
    static func fetchFreshProvisioningProfilesForRefresh(
        mainBundleID: String,
        extensionBundleIDs: [String],
        team: Team,
        session: Session,
        portal: DeveloperPortal,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> RefreshedProvisioningProfiles {
        progress?("获取 App ID…")
        let existingAppIDs = try await portal.fetchAppIDs(for: team, session: session)
        guard let existingMain = existingAppIDs.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(mainBundleID) == .orderedSame
        }) else {
            throw SideloadUserError("当前 Apple ID 下未找到已注册的主 App ID \(mainBundleID)，请确认登录的是签名该应用的账号。")
        }
        let prepared = await prepareOwnAppGroup(appID: existingMain,
                                                bundleID: existingMain.bundleIdentifier,
                                                team: team,
                                                session: session,
                                                portal: portal)
        progress?("下载描述文件…")
        let mainProfile = try await portal.downloadProvisioningProfile(for: prepared,
                                                                       isTeamProfile: true,
                                                                       type: .iOS,
                                                                       team: team,
                                                                       session: session)
        var profiles: [ProvisioningProfile] = [mainProfile]
        for extensionID in extensionBundleIDs {
            guard let extensionAppID = existingAppIDs.first(where: {
                $0.bundleIdentifier.caseInsensitiveCompare(extensionID) == .orderedSame
            }) else { continue }
            let preparedExtension = await prepareMemoryCapabilities(appID: extensionAppID,
                                                                    bundleIdentifier: extensionID,
                                                                    team: team,
                                                                    session: session,
                                                                    portal: portal)
            if let profile = try? await portal.downloadProvisioningProfile(for: preparedExtension,
                                                                           isTeamProfile: true,
                                                                           type: .iOS,
                                                                           team: team,
                                                                           session: session) {
                profiles.append(profile)
            }
        }
        var seen = Set<String>()
        let unique = profiles.filter { seen.insert($0.uuid.uuidString).inserted }
        return RefreshedProvisioningProfiles(main: mainProfile, profiles: unique)
    }

    static func resignAndInstall(
        item: SideloadedIPA,
        ipaURL: URL? = nil,
        installedAppURL: URL? = nil,
        keyStore: KeyStore,
        team: Team,
        session: Session,
        portal: DeveloperPortal,
        deviceUDID: String,
        deviceName: String,
        pairingPath: String,
        matchedInstalledBundleIDs: [String] = [],
        overwriteTargetBundleID: String? = nil,
        bundleIDOverride: String? = nil,
        installMode: SideloadInstallMode = .overwrite,
        explicitInstallChoice: Bool = false,
        preserveBundleIdentifiers: Bool = false,
        sharedMainProfileForExtensions: Bool = false,
        skipCustomization: Bool = false,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> ResignedInstallResult {
        var devices = try await portal.fetchDevices(for: team, types: .all, session: session)
        if !devices.contains(where: { $0.identifier.caseInsensitiveCompare(deviceUDID) == .orderedSame }) {
            do {
                _ = try await portal.registerDevice(name: deviceName,
                                                    identifier: deviceUDID,
                                                    type: .all,
                                                    team: team,
                                                    session: session)
                devices = try await portal.fetchDevices(for: team, types: .all, session: session)
            } catch DeveloperPortalError.deviceAlreadyRegistered {
                devices = try await portal.fetchDevices(for: team, types: .all, session: session)
            }
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gtgo-sideload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let appURL: URL
        if let installedAppURL {
            let copied = workDir.appendingPathComponent(installedAppURL.lastPathComponent, isDirectory: true)
            try FileManager.default.copyItem(at: installedAppURL, to: copied)
            appURL = copied
        } else if let ipaURL {
            appURL = try FileManager.default.unzipAppBundle(at: ipaURL, to: workDir)
        } else {
            throw SideloadUserError("缺少可重签的安装包。")
        }
        let originalMain = item.bundleIdentifier
        let sourceMain = BundleIDRewriter.readBundleIdentifier(
            fromInfoPlistAt: appURL.appendingPathComponent("Info.plist")
        ) ?? originalMain
        let extensionEntries = BundleIDRewriter.extensionEntries(inAppAt: appURL)
        let requestedAppGroups = requestedAppGroupIdentifiers(in: appURL)
        ensureAudioBackgroundMode(atAppURL: appURL)
        var existingAppIDs = try await portal.fetchAppIDs(for: team, session: session)
        let initiallyExistingAppIDs = existingAppIDs

        let overrideID = bundleIDOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var mainCandidates: [String] = []
        if preserveBundleIdentifiers {
            // 续签既有应用：严格保持已安装的主包名与全部扩展包名，不生成任何尾缀或新 App ID。
            let preserved = (overwriteTargetBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? (item.signedBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? originalMain
            mainCandidates = [preserved]
        } else if !overrideID.isEmpty {
            // 用户在安装/续签确认弹窗中手动指定或快捷生成的包名：严格按该 Bundle ID 安装。
            mainCandidates = [overrideID]
        } else if explicitInstallChoice && installMode == .fresh {
            // 全新安装：保留已安装版本不动，生成避开已安装 Bundle ID 的 .GTGo 新包名并行安装。
            mainCandidates = BundleIDRewriter.freshMainCandidates(
                original: originalMain,
                teamIdentifier: team.identifier,
                excluding: Set(matchedInstalledBundleIDs)
            )
        } else {
            // 覆盖/续签时始终优先复用已安装的旧 Bundle ID（含历史 .GTGo 包名），避免再次追加新尾缀。
            if let target = overwriteTargetBundleID, !target.isEmpty {
                mainCandidates.append(target)
            }
            if let saved = item.signedBundleIdentifier, !saved.isEmpty {
                mainCandidates.append(saved)
            }
            mainCandidates.append(originalMain)
            mainCandidates.append(contentsOf: BundleIDRewriter.mainCandidates(original: originalMain,
                                                                              teamIdentifier: team.identifier))
            mainCandidates = deduplicatedBundleIDs(mainCandidates)
        }

        let resolvedMain: (appID: AppID, bundleIdentifier: String, created: Bool)
        if preserveBundleIdentifiers {
            guard let preservedID = mainCandidates.first,
                  let existingMain = existingAppIDs.first(where: {
                      $0.bundleIdentifier.caseInsensitiveCompare(preservedID) == .orderedSame
                  }) else {
                throw SideloadUserError("当前 Apple ID 下未找到已注册的主 App ID\(mainCandidates.first.map { " \($0)" } ?? "")，无法保持原包名续签；请确认登录的是签名该应用的 Apple ID。")
            }
            let ownPrepared = await prepareOwnAppGroup(appID: existingMain,
                                                       bundleID: existingMain.bundleIdentifier,
                                                       team: team,
                                                       session: session,
                                                       portal: portal)
            let prepared = await prepareAppGroups(requestedAppGroups,
                                                  for: ownPrepared,
                                                  bundleIdentifier: existingMain.bundleIdentifier,
                                                  team: team,
                                                  session: session,
                                                  portal: portal)
            resolvedMain = (prepared, existingMain.bundleIdentifier, false)
        } else {
            let baseMain = try await resolveAppID(candidates: mainCandidates,
                                                  displayName: item.name,
                                                  existing: existingAppIDs,
                                                  team: team,
                                                  session: session,
                                                  portal: portal)
            let preparedMain = await prepareAppGroups(requestedAppGroups,
                                                      for: baseMain.appID,
                                                      bundleIdentifier: baseMain.bundleIdentifier,
                                                      team: team,
                                                      session: session,
                                                      portal: portal)
            resolvedMain = (preparedMain, baseMain.bundleIdentifier, baseMain.created)
        }
        existingAppIDs.append(resolvedMain.appID)
        let newMain = resolvedMain.bundleIdentifier
        let mainProfile = try await portal.downloadProvisioningProfile(
            for: resolvedMain.appID,
            isTeamProfile: true,
            type: .iOS,
            team: team,
            session: session
        )

        try BundleIDRewriter.updateBundleIdentifier(
            infoPlistURL: appURL.appendingPathComponent("Info.plist"),
            to: newMain
        )

        var profiles: [ProvisioningProfile] = [mainProfile]
        var signedExtensionIDs: [String] = []
        for entry in extensionEntries {
            if preserveBundleIdentifiers || sharedMainProfileForExtensions {
                // 续签既有应用，或用户选择扩展共用主包名：不新建扩展 App ID，也不追加 .GTGo 尾缀；
                // 仅当扩展前缀与主包名前缀不一致时，按 iOS 要求映射为 <主包名>.<扩展后缀>。
                let desiredExtensionID = mappedExtensionBundleIdentifier(originalExtension: entry.bundleIdentifier,
                                                                         sourceMain: sourceMain,
                                                                         newMain: newMain)
                if desiredExtensionID.caseInsensitiveCompare(entry.bundleIdentifier) != .orderedSame {
                    try BundleIDRewriter.updateBundleIdentifier(infoPlistURL: entry.infoPlistURL,
                                                                 to: desiredExtensionID)
                }
                // 续签既有应用时，本团队已注册的扩展 App ID 复用原描述文件；
                // 共用主包名模式不查询/注册扩展 App ID，全部扩展由主描述文件签名。
                if !sharedMainProfileForExtensions,
                   let existingExtension = existingAppIDs.first(where: {
                       $0.bundleIdentifier.caseInsensitiveCompare(desiredExtensionID) == .orderedSame
                   }) {
                    let preparedExtension = await prepareAppGroups(requestedAppGroups,
                                                                   for: existingExtension,
                                                                   bundleIdentifier: desiredExtensionID,
                                                                   team: team,
                                                                   session: session,
                                                                   portal: portal)
                    if let profile = try? await portal.downloadProvisioningProfile(
                        for: preparedExtension,
                        isTeamProfile: true,
                        type: .iOS,
                        team: team,
                        session: session
                    ) {
                        profiles.append(profile)
                    }
                }
                signedExtensionIDs.append(desiredExtensionID)
                continue
            }
            let candidates = BundleIDRewriter.extensionCandidates(
                originalExtension: entry.bundleIdentifier,
                originalMain: originalMain,
                newMain: newMain,
                teamIdentifier: team.identifier
            )
            let resolved = try await resolveAppID(candidates: candidates,
                                                  displayName: item.name,
                                                  existing: existingAppIDs,
                                                  team: team,
                                                  session: session,
                                                  portal: portal)
            existingAppIDs.append(resolved.appID)
            let preparedExtension = await prepareAppGroups(requestedAppGroups,
                                                           for: resolved.appID,
                                                           bundleIdentifier: resolved.bundleIdentifier,
                                                           team: team,
                                                           session: session,
                                                           portal: portal)
            let profile = try await portal.downloadProvisioningProfile(
                for: preparedExtension,
                isTeamProfile: true,
                type: .iOS,
                team: team,
                session: session
            )
            profiles.append(profile)
            try BundleIDRewriter.updateBundleIdentifier(
                infoPlistURL: entry.infoPlistURL,
                to: resolved.bundleIdentifier
            )
            signedExtensionIDs.append(resolved.bundleIdentifier)
        }

        if !skipCustomization,
           let customization = SideloadAppCustomizationStore.activeCustomization(
               matching: [newMain, originalMain, item.signedBundleIdentifier ?? "", overwriteTargetBundleID ?? ""]
           ) {
            try SideloadAppCustomizationStore.apply(customization, toAppAt: appURL, restoreBaseline: false)
        }

        // 与 SideInstaller/siboot 一致：直接把已签名的 .app 目录逐文件上传到
        // /PublicStaging/<AppName>.app，再由 installation_proxy 以 Developer 类型安装。
        progress?("重签应用…")
        let signer = AppBundleSigner(team: team, keyStore: keyStore)
        try await signer.signApp(at: appURL, provisioningProfiles: profiles)
        _ = SideloadStore.saveAppBackup(from: appURL, bundleID: newMain)

        try await SideloadDeviceEngine.install(appBundleURL: appURL,
                                               bundleID: newMain,
                                               pairingPath: pairingPath,
                                               progress: progress)
        if preserveBundleIdentifiers {
            // 清理旧版续签逻辑为扩展生成的 .GTGoXXXXXX 冗余 App ID（仅限本次应用扩展推导出的候选，且当前未安装使用）。
            var cleanupIDs = Set<String>()
            for entry in extensionEntries {
                let legacy = BundleIDRewriter.extensionCandidates(
                    originalExtension: entry.bundleIdentifier,
                    originalMain: originalMain,
                    newMain: newMain,
                    teamIdentifier: team.identifier
                ).filter {
                    $0.caseInsensitiveCompare(entry.bundleIdentifier) != .orderedSame
                }
                for candidate in legacy { cleanupIDs.insert(candidate.lowercased()) }
            }
            for appID in initiallyExistingAppIDs where cleanupIDs.contains(appID.bundleIdentifier.lowercased()) {
                _ = try? await portal.deleteAppID(appID, for: team, session: session)
            }
        }
        if explicitInstallChoice && installMode == .overwrite,
           let targetID = overwriteTargetBundleID,
           targetID.caseInsensitiveCompare(newMain) != .orderedSame {
            // 若因原包名被占用而替换为 .GTGo 包名，覆盖安装成功后移除被覆盖的旧包，避免出现两个同应用图标。
            try? await SideloadDeviceEngine.uninstall(bundleID: targetID, pairingPath: pairingPath)
        }
        return ResignedInstallResult(
            profile: mainProfile,
            signedBundleIdentifier: newMain,
            signedExtensionBundleIdentifiers: signedExtensionIDs,
            didRenameBundleIdentifier: newMain.caseInsensitiveCompare(originalMain) != .orderedSame
        )
    }

    private static func mappedExtensionBundleIdentifier(originalExtension: String,
                                                        sourceMain: String,
                                                        newMain: String) -> String {
        let extLower = originalExtension.lowercased()
        let sourceLower = sourceMain.lowercased()
        let mainLower = newMain.lowercased()
        if extLower.hasPrefix(mainLower + ".") {
            return originalExtension
        }
        if extLower.hasPrefix(sourceLower + ".") {
            return newMain + originalExtension.dropFirst(sourceMain.count)
        }
        let extParts = originalExtension.split(separator: ".").map(String.init)
        let mainParts = newMain.split(separator: ".").map(String.init)
        var common = 0
        while common < extParts.count && common < mainParts.count &&
                extParts[common].caseInsensitiveCompare(mainParts[common]) == .orderedSame {
            common += 1
        }
        if common >= 2 && common < extParts.count {
            return newMain + "." + extParts[common...].joined(separator: ".")
        } else if let last = extParts.last, !last.isEmpty {
            return newMain + "." + last
        }
        return newMain + ".extension"
    }

    private static func deduplicatedBundleIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in ids where !id.isEmpty {
            if seen.insert(id.lowercased()).inserted {
                result.append(id)
            }
        }
        return result
    }

    private static func isBundleIdentifierUnavailable(_ error: Error) -> Bool {
        if let e = error as? DeveloperPortalError, case .bundleIdentifierUnavailable = e {
            return true
        }
        if let e = error as? ServerError, case .underlyingError(let code, _) = e, code == 9401 {
            return true
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return text.contains("9401") || text.localizedCaseInsensitiveContains("is not available")
    }

    /// 依次尝试候选 Bundle ID：已在本团队注册则直接复用，未注册则创建；
    /// 仅当 Apple 返回占用（9401）时尝试下一个候选，其余错误直接抛出。
    private static func resolveAppID(
        candidates: [String],
        displayName: String,
        existing: [AppID],
        team: Team,
        session: Session,
        portal: DeveloperPortal
    ) async throws -> (appID: AppID, bundleIdentifier: String, created: Bool) {
        guard !candidates.isEmpty else {
            throw SideloadUserError("没有可用的 Bundle ID。")
        }
        for candidate in candidates {
            if let match = existing.first(where: {
                $0.bundleIdentifier.caseInsensitiveCompare(candidate) == .orderedSame
            }) {
                let prepared = await prepareOwnAppGroup(appID: match,
                                                        bundleID: candidate,
                                                        team: team,
                                                        session: session,
                                                        portal: portal)
                return (prepared, candidate, false)
            }
            do {
                let created = try await portal.addAppID(withName: appIDDisplayName(displayName: displayName, bundleID: candidate),
                                                        bundleIdentifier: candidate,
                                                        team: team,
                                                        session: session)
                let prepared = await prepareOwnAppGroup(appID: created,
                                                        bundleID: candidate,
                                                        team: team,
                                                        session: session,
                                                        portal: portal)
                return (prepared, candidate, true)
            } catch {
                if isBundleIdentifierUnavailable(error) {
                    continue
                }
                throw error
            }
        }
        throw SideloadUserError("Bundle ID 已被其他 Apple 开发者账号占用，自动替换的包名也无法注册；请稍后重试或检查 Apple 账号状态。")
    }

    /// GTGo 本体与分享扩展需要共享 App Group（group.com.ddh.GTGo）来传递分享文件；
    /// 该步骤尽力而为，失败不影响其他应用的签名。
    private static func prepareOwnAppGroup(
        appID: AppID,
        bundleID: String,
        team: Team,
        session: Session,
        portal: DeveloperPortal
    ) async -> AppID {
        let positioned = await prepareMemoryCapabilities(appID: appID,
                                                         bundleIdentifier: bundleID,
                                                         team: team,
                                                         session: session,
                                                         portal: portal)
        let lower = bundleID.lowercased()
        guard lower == "com.ddh.gtgo" || lower.hasPrefix("com.ddh.gtgo.") else { return positioned }
        do {
            let groups = try await portal.fetchAppGroups(for: team, session: session)
            let group: AppGroup
            if let existing = groups.first(where: {
                $0.identifier.caseInsensitiveCompare("group.com.ddh.GTGo") == .orderedSame
            }) {
                group = existing
            } else {
                group = try await portal.addAppGroup(name: "GTGo",
                                                    groupIdentifier: "group.com.ddh.GTGo",
                                                    team: team,
                                                    session: session)
            }
            var updated = positioned
            if updated.features[.appGroups]?.lowercased() != "true" {
                updated.features[.appGroups] = "true"
                if let saved = try? await portal.updateAppID(updated, team: team, session: session) {
                    updated = saved
                }
            }
            if let assigned = try? await portal.assignAppGroups([group], to: updated, team: team, session: session) {
                updated = assigned
            }
            return updated
        } catch {
            return positioned
        }
    }

    /// 为应用与扩展开启免费的内存能力（Increased Memory Limit / Extended Virtual
    /// Addressing），让侧载重签后的描述文件携带对应 entitlements，从而提高前后台
    /// 内存上限、减少锁屏后被 jetsam 回收。与 App Group 一样尽力而为；个人免费团队
    /// 同样包含这两项能力（见 SideSign Feature.freeFeatures）。
    private static func prepareMemoryCapabilities(appID: AppID,
                                                  bundleIdentifier: String,
                                                  team: Team,
                                                  session: Session,
                                                  portal: DeveloperPortal) async -> AppID {
        var updated = appID
        var changed = false
        for feature in [Feature.increasedMemoryLimit, Feature.extendedVirtualAddressing] {
            if updated.features[feature]?.lowercased() != "true" {
                updated.features[feature] = "true"
                changed = true
            }
        }
        guard changed else { return updated }
        if let saved = try? await portal.updateAppID(updated, team: team, session: session) {
            return saved
        }
        return updated
    }

    /// 独立应用重签时补齐 `UIBackgroundModes` 的 `audio` 声明：音乐、听书等应用于
    /// 后台播放音频时才会被系统按音频后台模式保留；原本已声明则原样保留（写回时
    /// 保持 XML/二进制 plist 格式）。
    private static func ensureAudioBackgroundMode(atAppURL appURL: URL) {
        let infoURL = appURL.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL) else { return }
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            return
        }
        var modes = (plist["UIBackgroundModes"] as? [String]) ?? []
        guard !modes.contains(where: { $0.caseInsensitiveCompare("audio") == .orderedSame }) else { return }
        modes.append("audio")
        var updated = plist
        updated["UIBackgroundModes"] = modes
        guard let output = try? PropertyListSerialization.data(fromPropertyList: updated, format: format, options: 0) else {
            return
        }
        try? output.write(to: infoURL, options: .atomic)
    }

    /// 读取待安装应用（含扩展）声明或原描述文件携带的 App Group 标识。
    private static func requestedAppGroupIdentifiers(in appURL: URL) -> [String] {
        guard let app = AppBundle(fileURL: appURL) else { return [] }
        var groups = Set<String>()
        func collect(_ entitlements: [String: any Sendable]) {
            guard let values = entitlements["com.apple.security.application-groups"] as? [String] else { return }
            for value in values {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("group."), !trimmed.contains("$(") else { continue }
                groups.insert(trimmed)
            }
        }
        func collect(_ bundle: AppBundle) {
            collect(bundle.entitlements)
            if let profile = bundle.provisioningProfile {
                collect(profile.entitlements)
            }
        }
        collect(app)
        for ext in app.appExtensions {
            collect(ext)
        }
        return groups.sorted()
    }

    /// 与 SideStore 一致：个人团队 App Group 标识追加 Team ID，避免与原始开发者的分组冲突；
    /// SideStore/LiveContainer 按 `group.<原标识>.<TeamID>` 查找共享容器。GTGo 本体保持精确分组。
    private static func adjustedAppGroupIdentifier(_ raw: String,
                                                  bundleIdentifier: String,
                                                  teamIdentifier: String) -> String? {
        let group = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard group.hasPrefix("group."), !group.contains("$(") else { return nil }
        let lowerBundleID = bundleIdentifier.lowercased()
        if lowerBundleID == "com.ddh.gtgo" || lowerBundleID.hasPrefix("com.ddh.gtgo."),
           group.caseInsensitiveCompare("group.com.ddh.GTGo") == .orderedSame {
            return "group.com.ddh.GTGo"
        }
        let team = teamIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !team.isEmpty else { return group }
        let lower = group.lowercased()
        // SideStore / LiveContainer 使用固定前缀 + 当前 Team ID 查找共享容器。
        let knownBases: [(prefix: String, canonical: String)] = [
            ("group.com.sidestore.sidestore", "group.com.SideStore.SideStore"),
            ("group.com.rileytestut.altstore", "group.com.rileytestut.AltStore")
        ]
        for base in knownBases where lower.hasPrefix(base.prefix) {
            let suffix = lower.hasPrefix(base.prefix + ".altwidget") ? ".AltWidget" : ""
            return base.canonical + suffix + "." + team
        }
        if lower.hasSuffix("." + team.lowercased()) { return group }
        return group + "." + team
    }

    /// 为独立应用及其扩展创建/复用并分配所需 App Group，确保下载到的描述文件包含对应权限。
    private static func prepareAppGroups(_ rawGroups: [String],
                                         for appID: AppID,
                                         bundleIdentifier: String,
                                         team: Team,
                                         session: Session,
                                         portal: DeveloperPortal) async -> AppID {
        let positioned = await prepareMemoryCapabilities(appID: appID,
                                                         bundleIdentifier: bundleIdentifier,
                                                         team: team,
                                                         session: session,
                                                         portal: portal)
        guard !rawGroups.isEmpty else { return positioned }
        var adjusted: [String] = []
        var seen = Set<String>()
        for raw in rawGroups {
            guard let group = adjustedAppGroupIdentifier(raw,
                                                         bundleIdentifier: bundleIdentifier,
                                                         teamIdentifier: team.identifier),
                  seen.insert(group.lowercased()).inserted else { continue }
            adjusted.append(group)
        }
        guard !adjusted.isEmpty else { return positioned }

        var updated = positioned
        if updated.features[.appGroups]?.lowercased() != "true" {
            updated.features[.appGroups] = "true"
            if let saved = try? await portal.updateAppID(updated, team: team, session: session) {
                updated = saved
            }
        }
        var existing = (try? await portal.fetchAppGroups(for: team, session: session)) ?? []
        var assignedGroups: [AppGroup] = []
        for groupID in adjusted {
            if let match = existing.first(where: { $0.identifier.caseInsensitiveCompare(groupID) == .orderedSame }) {
                assignedGroups.append(match)
                continue
            }
            let sanitizedName = String(("GTGo " + groupID.replacingOccurrences(of: ".", with: " ")).prefix(64))
            if let created = try? await portal.addAppGroup(name: sanitizedName,
                                                           groupIdentifier: groupID,
                                                           team: team,
                                                           session: session) {
                existing.append(created)
                assignedGroups.append(created)
            }
        }
        guard !assignedGroups.isEmpty else { return updated }
        if let assigned = try? await portal.assignAppGroups(assignedGroups,
                                                            to: updated,
                                                            team: team,
                                                            session: session) {
            updated = assigned
        }
        return updated
    }

    /// Apple 开发者后台的 App ID 名称（appIdName）仅接受有限字符；
    /// 中文应用名会导致「Bundle identifier unavailable: An invalid value ... appIdName」。
    /// 统一规范为 ASCII 字母/数字/空格，并保证长度 <= 48 且不同 Bundle ID 名称不冲突。
    static func appIDDisplayName(displayName: String, bundleID: String) -> String {
        func clean(_ raw: String, allowDot: Bool) -> String {
            var result = ""
            for scalar in raw.unicodeScalars {
                if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                    result.unicodeScalars.append(scalar)
                } else if scalar == " " || scalar == "-" || scalar == "_" || (allowDot && scalar == ".") {
                    result.append(" ")
                }
            }
            return result
                .split(separator: " ")
                .joined(separator: " ")
        }
        let asciiName = clean(displayName, allowDot: false)
        let asciiBundle = clean(bundleID, allowDot: true)
        let prefix = asciiName.isEmpty ? "GTGo" : asciiName
        var name = "\(prefix) \(asciiBundle)"
        if name.count > 48 {
            var hash: UInt64 = 1469598103934665603
            for byte in bundleID.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }
            let suffix = String(hash, radix: 16, uppercase: false)
            let shortSuffix = String(suffix.suffix(6))
            let keep = max(8, 48 - shortSuffix.count - 1)
            name = String(name.prefix(keep)) + "-" + shortSuffix
        }
        return name.isEmpty ? "GTGo App" : name
    }
}

struct SideloadUserError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
