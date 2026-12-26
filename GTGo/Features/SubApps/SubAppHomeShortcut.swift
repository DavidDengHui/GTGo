import Foundation
import UIKit

struct SubAppShortcutFile: Identifiable {
    let id = UUID()
    let url: URL
    let appName: String
    let mode: SubAppLaunchMode
}

/// 弹出系统分享面板，用于保存/交给系统安装已自动生成的桌面图标描述文件。
@MainActor
final class SubAppShortcutPresenter: NSObject {
    static let shared = SubAppShortcutPresenter()
    private var fallbackShare: UIActivityViewController?

    static func present(_ url: URL) {
        shared.showShare(url)
    }

    static func present(url: URL, appName: String, mode: SubAppLaunchMode) {
        shared.showGuide(url: url, appName: appName, mode: mode)
    }

    /// 先让用户选择桌面快捷方式的启动模式，再生成对应 WebClip 描述文件。
    static func presentModeChooser(for app: SubAppRecord) {
        guard let top = topViewController() else { return }
        let alert = UIAlertController(title: "添加到主屏幕",
                                      message: "为「\(app.name)」选择桌面图标的启动方式",
                                      preferredStyle: .alert)
        for mode in [SubAppLaunchMode.window, .fullscreen] {
            alert.addAction(UIAlertAction(title: mode.title, style: .default, handler: { _ in
                DispatchQueue.main.async {
                    if let url = SubAppHomeShortcut.makeProfile(for: app, mode: mode) {
                        present(url: url, appName: app.name, mode: mode)
                    }
                }
            }))
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        top.present(alert, animated: true)
    }

    private func showGuide(url: URL, appName: String, mode: SubAppLaunchMode) {
        guard let top = Self.topViewController() else { return }
        let alert = UIAlertController(
            title: "添加到主屏幕",
            message: "将生成「\(appName)（\(mode.title)）」桌面图标描述文件（.mobileconfig）。\n点「继续」后在系统分享面板选择「保存到“文件”」，再到「文件」中打开保存的描述文件并点按安装；完成后桌面会出现图标，点击即以\(mode.title)启动。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "继续", style: .default, handler: { [weak self] _ in
            DispatchQueue.main.async {
                self?.showShare(url)
            }
        }))
        top.present(alert, animated: true)
    }

    private func showShare(_ url: URL) {
        guard let top = Self.topViewController() else { return }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = share.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX,
                                        y: top.view.bounds.midY,
                                        width: 1,
                                        height: 1)
            popover.permittedArrowDirections = []
        }
        self.fallbackShare = share
        top.present(share, animated: true)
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

        var webClip: [String: Any] = [
            "PayloadType": "com.apple.webClip.managed",
            "PayloadIdentifier": "com.ddh.GTGo.webclip.\(app.id.uuidString)",
            "PayloadVersion": 1,
            "PayloadDisplayName": app.name,
            "Label": app.name,
            "URL": launchURL,
            "IsRemovable": true,
            "FullScreen": false
        ]
        if let iconData = iconPNG(for: app) {
            webClip["Icon"] = iconData
        }
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadIdentifier": "com.ddh.GTGo.subapp.\(app.id.uuidString).\(mode.rawValue)",
            "PayloadDisplayName": "\(app.name)（\(mode.title)）桌面快捷方式",
            "PayloadDescription": "在桌面添加「\(app.name)」图标，点击后由 GT Go 以\(mode.title)启动子应用。",
            "PayloadOrganization": "GT Go",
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
