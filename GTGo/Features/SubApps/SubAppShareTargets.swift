import Foundation
import UIKit

/// 把已安装子应用清单与图标同步到 App Group，供系统分享扩展展示接收目标。
enum SubAppShareTargets {
    static func sync(from apps: [SubAppRecord]) {
        guard let iconsDirectory = SharedInboxFiles.shareTargetsIconsDirectory else { return }
        let targets: [SharedSubAppTarget] = apps.map { app in
            let iconFileName = writeIcon(for: app, into: iconsDirectory)
            return SharedSubAppTarget(bundleIdentifier: app.bundleIdentifier,
                                      name: app.name,
                                      iconFileName: iconFileName)
        }
        SharedInboxFiles.writeShareTargets(targets)
    }

    private static func writeIcon(for app: SubAppRecord, into directory: URL) -> String? {
        let fileName = "\(app.id.uuidString).png"
        let destination = directory.appendingPathComponent(fileName)
        guard let sourceURL = SubAppStore.iconURL(for: app),
              let image = UIImage(contentsOfFile: sourceURL.path),
              image.size.width > 0, image.size.height > 0 else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        let side: CGFloat = 128
        let scale = max(side / image.size.width, side / image.size.height)
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        guard let data = rendered.pngData() else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        do {
            try data.write(to: destination, options: .atomic)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                   ofItemAtPath: destination.path)
            return fileName
        } catch {
            return nil
        }
    }
}
