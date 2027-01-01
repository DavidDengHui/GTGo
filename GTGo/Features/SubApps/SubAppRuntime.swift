import Foundation
import UIKit
import SideSign

enum SubAppRuntimeError: LocalizedError {
    case bundleMissing(String)
    case signingAccountRequired
    case signingCertificateMissing
    case signingTeamMismatch(host: String, account: String)
    case preparationFailed(String)
    case relaunchFailed
    case windowRequiresiOS16

    var errorDescription: String? {
        switch self {
        case .bundleMissing(let name):
            return "「\(name)」安装文件已丢失，请重装。"
        case .signingAccountRequired:
            return "iOS 26+ 需签名证书，请登录 Apple ID 或导入证书。"
        case .signingCertificateMissing:
            return "无可用签名证书，请登录 Apple ID 或导入 P12。"
        case .signingTeamMismatch(let host, let account):
            return "账号团队（\(account)）与 GT Go（\(host)）不一致，请用同一账号或导入同团队 P12。"
        case .preparationFailed(let reason):
            return "准备失败：\(reason)"
        case .relaunchFailed:
            return "无法重启进入子应用。"
        case .windowRequiresiOS16:
            return "窗口模式需 iOS 16+，请用独占模式。"
        }
    }
}

/// 子应用运行入口：真正在 GT Go 进程内通过 LiveContainer 运行时加载子应用，
/// 不依赖外部 LiveContainer App。
@MainActor
final class SubAppRuntime {
    static let shared = SubAppRuntime()

    private struct GuestSigningMaterial {
        let certificateData: Data
        let privateKeyData: Data?
        let password: String
    }

    /// 全屏运行：宿主准备子应用（TweakLoader 注入 + 证书签名），写入启动状态后重启自身进入 guest。
    /// 小窗口运行：由 LiveProcess 扩展在后代进程中运行（多窗口运行时接入中）。
    func launch(_ app: SubAppRecord, mode: SubAppLaunchMode, launchURL: String? = nil) async throws {
        guard let bundleURL = SubAppStore.bundleURL(for: app) else {
            throw SubAppRuntimeError.bundleMissing(app.name)
        }
        let certificate = try await signingMaterial()
        SubAppStore.applyCompatibilityOptions(for: app)
        try await prepareGuestBundle(at: bundleURL, certificate: certificate)
        if let certificate {
            GTGuestRuntime.setGuestCertificatePassword(certificate.password)
        }
        let homePath = try SubAppStore.rootDirectory().path
        GTGuestRuntime.prepareHostEnvironment(withHomePath: homePath)
        switch mode {
        case .fullscreen:
            GTGuestRuntime.relaunchIntoGuest(withBundleName: app.bundleFolderName,
                                             containerFolderName: app.dataFolderName,
                                             homePath: homePath,
                                             launchURL: launchURL)
        case .window:
            try await launchSmallWindow(app: app, homePath: homePath, launchURL: launchURL)
        }
    }

    private func launchSmallWindow(app: SubAppRecord, homePath: String, launchURL: String?) async throws {
        guard #available(iOS 16.0, *) else {
            throw SubAppRuntimeError.windowRequiresiOS16
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            GTGuestWindowManager.shared().launchGuest(withDisplayName: app.name,
                                                      bundleFolderName: app.bundleFolderName,
                                                      containerFolderName: app.dataFolderName,
                                                      homePath: homePath,
                                                      launchURL: launchURL) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func prepareGuestBundle(at bundleURL: URL,
                                    certificate: GuestSigningMaterial?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            GTGuestRuntime.prepareGuestBundle(atPath: bundleURL.path,
                                              certificateData: certificate?.certificateData,
                                              privateKeyData: certificate?.privateKeyData,
                                              password: certificate?.password) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: SubAppRuntimeError.preparationFailed(error ?? "未知错误"))
                }
            }
        }
    }

    /// 获取用于 guest 签名的证书。模拟器不需要签名；真机要求与 GT Go 同团队证书。
    private func signingMaterial() async throws -> GuestSigningMaterial? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let path = env["GT_GUEST_CERT_PATH"], !path.isEmpty,
           let data = FileManager.default.contents(atPath: path) {
            return GuestSigningMaterial(certificateData: data,
                                        privateKeyData: nil,
                                        password: env["GT_GUEST_CERT_PASSWORD"] ?? "")
        }
        #endif
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let account = SideloadManager.shared.activeAccount else {
            throw SubAppRuntimeError.signingAccountRequired
        }
        let hostInfo = SelfAppProfile.current()
        if let hostTeam = hostInfo.teamIdentifier, !hostTeam.isEmpty,
           hostTeam.caseInsensitiveCompare(account.teamIdentifier) != .orderedSame {
            throw SubAppRuntimeError.signingTeamMismatch(host: hostTeam, account: account.teamIdentifier)
        }
        do {
            let material = try await SideloadManager.shared.ensureGuestSigningCertificate()
            return GuestSigningMaterial(certificateData: material.certificateData,
                                        privateKeyData: material.privateKeyData,
                                        password: material.password)
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            throw SubAppRuntimeError.preparationFailed("证书准备失败：\(reason)")
        }
        #endif
    }
}
