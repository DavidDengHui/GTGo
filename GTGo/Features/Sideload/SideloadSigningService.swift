import Foundation
import UIKit
import SideSign

enum SideloadSigningService {
    static let defaultServerCatalogURL = URL(string: "https://servers.sidestore.io/servers.json")!
    static let defaultODAMetadataURL = URL(string: "https://zzz.haus/oda.json")!

    static let knownAnisetteServers: [SideloadAnisetteServerOption] = [
        .init(name: "SideStore", address: "https://ani.sidestore.app"),
        .init(name: "SideStore New", address: "https://new.ani.sidestore.io"),
        .init(name: "SideStore Zip", address: "https://ani.sidestore.zip"),
        .init(name: "SideStore IO", address: "https://ani.sidestore.io"),
        .init(name: "jkcoxson", address: "https://mac-ani.jkcoxson.com"),
        .init(name: "Lill q", address: "https://anisette.lillq.me")
    ]

    static func authenticate(
        appleID: String,
        password: String,
        anisette config: SideloadAnisetteConfiguration,
        verificationHandler: @escaping DeveloperPortal.VerificationHandler
    ) async throws -> (AuthSession, [Team]) {
        let anisette = try await fetchAnisette(config)
        let portal = DeveloperPortal()
        let auth = try await portal.authenticate(
            appleID: appleID,
            password: password,
            anisetteData: anisette.data,
            xcodeVersion: "26.0",
            verificationHandler: verificationHandler
        )
        let teams = try await portal.fetchTeams(for: auth.account, session: auth.session)
        return (auth, teams)
    }

    static func fetchAnisette(_ config: SideloadAnisetteConfiguration) async throws -> (data: AnisetteData, newAdiBlob: Data?) {
        let manager = AnisetteDataManager.shared
        let identifier = UUID()
        switch config.mode {
        case .automatic:
            var urls: [URL] = []
            if let catalog = try? await manager.fetchServerList(from: defaultServerCatalogURL) {
                urls = catalog.servers
                    .filter { !$0.isHidden }
                    .compactMap { URL(string: $0.address) }
            }
            urls.append(contentsOf: knownAnisetteServers.compactMap { URL(string: $0.address) })
            var seen = Set<String>()
            urls = urls.filter { seen.insert($0.absoluteString).inserted }
            guard !urls.isEmpty else { throw SideloadUserError("没有可用的 Anisette 服务器。") }
            return try await manager.fetchAnisetteDataWithFailover(servers: urls, identifier: identifier)

        case .manual:
            guard let url = URL(string: config.manualServer), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw SideloadUserError("请选择或填写有效的 Anisette 服务器。")
            }
            manager.setMode(.remote(server: url))
            return try await manager.fetchAnisetteData(identifier: identifier)

        case .custom:
            let trimmed = config.customServer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw SideloadUserError("请填写有效的 http(s) Anisette 服务器地址。")
            }
            manager.setMode(.remote(server: url))
            return try await manager.fetchAnisetteData(identifier: identifier)

        case .local:
            try await manager.setupFromRemote(serverSourceURL: defaultODAMetadataURL, force: false)
            manager.setMode(.localODA(libsDir: manager.remoteLibsDir))
            return try await manager.fetchAnisetteData(identifier: identifier)
        }
    }

    static func ensureKeyStore(
        existing: KeyStore?,
        team: Team,
        session: Session,
        portal: DeveloperPortal
    ) async throws -> (keyStore: KeyStore, p12Data: Data) {
        let remoteCerts = try await portal.fetchCertificates(for: team, session: session)
        if var keyStore = existing {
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
            if let old = existing?.certificate,
               let matched = remoteCerts.first(where: { $0.serialNumberHex == old.serialNumberHex }) {
                _ = try await portal.revokeCertificate(matched, for: team, session: session)
                let keyStore = try await portal.addCertificate(machineName: machineName,
                                                                type: .development,
                                                                to: team,
                                                                session: session)
                return (keyStore, try keyStore.exportP12(password: nil))
            }
            throw SideloadUserError("证书数量已达上限，请先在 Apple 开发者后台撤销旧证书后重试。")
        }
    }

    /// 完成一次签名并安装：注册设备/App ID、刷新描述文件、重签名 IPA、上传并安装。
    static func resignAndInstall(
        item: SideloadedIPA,
        ipaURL: URL,
        keyStore: KeyStore,
        team: Team,
        session: Session,
        portal: DeveloperPortal,
        deviceUDID: String,
        deviceName: String,
        pairingPath: String
    ) async throws -> ProvisioningProfile {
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

        let bundleIDs = [item.bundleIdentifier] + item.extensionBundleIdentifiers
        var profiles: [ProvisioningProfile] = []
        var mainProfile: ProvisioningProfile?
        for bundleID in bundleIDs {
            let appID = try await ensureAppID(bundleID: bundleID,
                                              displayName: item.name,
                                              team: team,
                                              session: session,
                                              portal: portal)
            let profile = try await portal.downloadProvisioningProfile(
                for: appID,
                isTeamProfile: true,
                type: .iOS,
                team: team,
                session: session
            )
            profiles.append(profile)
            if bundleID == item.bundleIdentifier { mainProfile = profile }
        }
        guard let mainProfile else {
            throw SideloadUserError("未取得有效的描述文件。")
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gtgo-sideload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let appURL = try FileManager.default.unzipAppBundle(at: ipaURL, to: workDir)
        let signer = AppBundleSigner(team: team, keyStore: keyStore)
        try await signer.signApp(at: appURL, provisioningProfiles: profiles)
        let signedIPA = try FileManager.default.zipAppBundle(at: appURL, compressionLevel: .none)

        try await SideloadDeviceEngine.install(ipaURL: signedIPA,
                                               bundleID: item.bundleIdentifier,
                                               pairingPath: pairingPath)
        return mainProfile
    }

    private static func ensureAppID(
        bundleID: String,
        displayName: String,
        team: Team,
        session: Session,
        portal: DeveloperPortal
    ) async throws -> AppID {
        let existing = try await portal.fetchAppIDs(for: team, session: session)
        if let match = existing.first(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(bundleID) == .orderedSame
        }) {
            return match
        }
        let name = String("\(displayName) \(bundleID.prefix(18))".prefix(48))
        return try await portal.addAppID(withName: name,
                                         bundleIdentifier: bundleID,
                                         team: team,
                                         session: session)
    }
}

struct SideloadUserError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
