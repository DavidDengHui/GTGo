import Foundation
import UIKit
import SideSign

enum SideloadSigningService {
    static let anisetteServers: [URL] = [
        URL(string: "https://ani.sidestore.app")!,
        URL(string: "https://new.ani.sidestore.io")!,
        URL(string: "https://ani.sidestore.zip")!,
        URL(string: "https://ani.sidestore.io")!
    ]

    static func authenticate(
        appleID: String,
        password: String,
        verificationHandler: @escaping DeveloperPortal.VerificationHandler
    ) async throws -> (AuthSession, [Team]) {
        let anisetteManager = AnisetteDataManager.shared
        var fetched: (data: AnisetteData, newAdiBlob: Data?)?
        var lastError: Error?
        for server in anisetteServers {
            anisetteManager.setMode(.remote(server: server))
            do {
                fetched = try await anisetteManager.fetchAnisetteData(identifier: UUID())
                break
            } catch {
                lastError = error
            }
        }
        guard let anisette = fetched else {
            throw lastError ?? SideloadUserError("Anisette 服务不可用，请检查网络后重试。")
        }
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
