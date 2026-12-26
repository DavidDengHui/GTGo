import Foundation
import UIKit
import SafariServices
import Network

struct SubAppShortcutFile: Identifiable {
    let id = UUID()
    let url: URL
    let appName: String
    let mode: SubAppLaunchMode
}

/// 在本机回环端口临时提供描述文件；Safari 对 http(s) 地址的
/// application/x-apple-aspen-config 响应会弹出系统配置描述文件下载确认。
final class LocalProfileServer {
    private let body: Data
    private let queue = DispatchQueue(label: "com.ddh.GTGo.profile-server")
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var port: UInt16 = 0

    init(body: Data) {
        self.body = body
    }

    func start() async throws -> URL {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    guard let rawPort = self?.listener?.port?.rawValue else {
                        continuation.resume(throwing: CocoaError(.fileWriteUnknown))
                        return
                    }
                    self?.port = rawPort
                    continuation.resume(returning: rawPort)
                case .failed(let error):
                    resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)/profile.mobileconfig") else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
    }

    private func handle(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            switch state {
            case .ready:
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] _, _, _, _ in
                    self?.respond(over: connection)
                }
            case .failed, .cancelled:
                self?.connections.removeAll { $0 === connection }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func respond(over connection: NWConnection) {
        let header = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: application/x-apple-aspen-config\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Content-Disposition: attachment; filename=\"GTGo.mobileconfig\"\r\n"
            + "Cache-Control: no-store\r\n"
            + "Connection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self, weak connection] _ in
            connection?.cancel()
            if let connection {
                self?.connections.removeAll { $0 === connection }
            }
        })
    }
}

/// 弹出模式选择后，通过内置 Safari 打开本机临时 HTTP 描述文件链接，
/// 直接触发系统配置描述文件下载与安装流程，无需保存到「文件」再手动打开。
@MainActor
final class SubAppShortcutPresenter: NSObject, SFSafariViewControllerDelegate {
    static let shared = SubAppShortcutPresenter()
    private var profileServer: LocalProfileServer?
    private var safariController: SFSafariViewController?
    private var cleanupWorkItem: DispatchWorkItem?

    static func present(_ url: URL) {
        shared.showInstall(url)
    }

    /// 先让用户选择桌面快捷方式的启动模式，再生成对应 WebClip 描述文件。
    static func presentModeChooser(for app: SubAppRecord) {
        guard let top = topViewController() else { return }
        let alert = UIAlertController(title: "添加到主屏幕",
                                      message: "为「\(app.name)」选择桌面图标的启动方式",
                                      preferredStyle: .alert)
        for mode in [SubAppLaunchMode.window, .fullscreen] {
            alert.addAction(UIAlertAction(title: mode.title, style: .default, handler: { _ in
                // 等模式选择弹窗完全消失后再由宿主界面展示 Safari。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if let url = SubAppHomeShortcut.makeProfile(for: app, mode: mode) {
                        present(url)
                    } else {
                        SubAppShortcutPresenter.showError("无法生成桌面快捷方式描述文件。")
                    }
                }
            }))
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        top.present(alert, animated: true)
    }

    fileprivate static func showError(_ message: String) {
        guard let top = topViewController() else { return }
        let alert = UIAlertController(title: "添加到主屏幕失败", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        top.present(alert, animated: true)
    }

    private func showInstall(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            Self.showError("无法读取描述文件。")
            return
        }
        cleanupWorkItem?.cancel()
        profileServer?.stop()
        let server = LocalProfileServer(body: data)
        profileServer = server
        Task { @MainActor in
            do {
                let profileURL = try await server.start()
                guard profileServer === server else {
                    server.stop()
                    return
                }
                presentSafari(profileURL)
            } catch {
                if profileServer === server {
                    profileServer = nil
                    server.stop()
                }
                Self.showError("无法启动本地描述文件服务：\(error.localizedDescription)")
            }
        }
    }

    private func presentSafari(_ url: URL) {
        guard let top = Self.topViewController() else {
            cleanup()
            return
        }
        let safari = SFSafariViewController(url: url)
        safari.delegate = self
        safari.modalPresentationStyle = .fullScreen
        safariController = safari
        top.present(safari, animated: true)
        let work = DispatchWorkItem { [weak self] in
            self?.cleanup()
        }
        cleanupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: work)
    }

    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        cleanup()
    }

    private func cleanup() {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        safariController = nil
        profileServer?.stop()
        profileServer = nil
    }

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
}

/// 为子应用生成主屏幕图标描述文件（WebClip）：包含自定义图标与 gtgo:// 深链，
/// 安装后桌面图标可直接启动对应子应用，无需手工创建快捷指令。
enum SubAppHomeShortcut {
    static func makeProfile(for app: SubAppRecord, mode: SubAppLaunchMode) -> URL? {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("GTGoSubAppShortcuts", isDirectory: true)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let safeName = app.name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fileBase = safeName.isEmpty ? app.id.uuidString : "\(safeName)-\(mode.title)"
        let url = directory.appendingPathComponent("\(fileBase).mobileconfig")
        var components = URLComponents()
        components.scheme = "gtgo"
        components.host = "subapp"
        components.queryItems = [
            URLQueryItem(name: "bundle-id", value: app.bundleIdentifier),
            URLQueryItem(name: "mode", value: mode.deepLinkValue)
        ]
        guard let launchURL = components.string else { return nil }

        let description = "在桌面添加「\(app.name)」图标，点击后由 GT Go 以\(mode.title)启动子应用。"
        var webClip: [String: Any] = [
            "PayloadType": "com.apple.webClip.managed",
            "PayloadIdentifier": app.bundleIdentifier,
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "PayloadDisplayName": app.name,
            "PayloadDescription": description,
            "Label": app.name,
            "URL": launchURL,
            "IsRemovable": true,
            "FullScreen": true,
            "IgnoreManifestScope": true,
            "Precomposed": false
        ]
        if let iconData = iconPNG(for: app) {
            webClip["Icon"] = iconData
        }
        let profile: [String: Any] = [
            "ConsentText": ["default": description],
            "PayloadType": "Configuration",
            "PayloadIdentifier": "com.ddh.GTGo.subapp.\(app.id.uuidString).\(mode.rawValue)",
            "PayloadDisplayName": "\(app.name)（\(mode.title)）桌面快捷方式",
            "PayloadDescription": description,
            "PayloadOrganization": "GT Go",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "PayloadRemovalDisallowed": false,
            "PayloadContent": [webClip]
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: profile,
                                                             format: .xml,
                                                             options: 0) else {
            return nil
        }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func iconPNG(for app: SubAppRecord) -> Data? {
        let size = CGSize(width: 180, height: 180)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            if let url = SubAppStore.iconURL(for: app),
               let icon = UIImage(contentsOfFile: url.path) {
                let scale = max(size.width / icon.size.width, size.height / icon.size.height)
                let drawSize = CGSize(width: icon.size.width * scale, height: icon.size.height * scale)
                let origin = CGPoint(x: (size.width - drawSize.width) / 2,
                                     y: (size.height - drawSize.height) / 2)
                icon.draw(in: CGRect(origin: origin, size: drawSize))
            } else {
                UIColor.systemBlue.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let text = String(app.name.prefix(1)).uppercased() as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 96, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
                let textSize = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                                      y: (size.height - textSize.height) / 2),
                          withAttributes: attrs)
            }
        }
        return image.pngData()
    }
}
