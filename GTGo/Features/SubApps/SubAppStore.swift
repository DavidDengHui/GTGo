import Foundation
import Photos
import SideSign
import UIKit

/// 子应用本地存储：解包后的 .app 与独立数据容器都放在 Application Support/SubApps，
/// 不进入系统安装目录，不修改原始 Bundle ID，也不触发 Apple 签名/App ID 配额。
enum SubAppStore {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func rootDirectory() throws -> URL {
        try LocalStore.directory("SubApps")
    }

    /// 与 LiveContainer 运行时约定一致：<LC_HOME_PATH>/Documents/{Applications,Data,Tweaks,data.json}。
    static func documentsDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    static func applicationsDirectory() throws -> URL {
        let url = try documentsDirectory().appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    static func dataDirectory() throws -> URL {
        let url = try documentsDirectory().appendingPathComponent("Data/Application", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    static func tweaksDirectory() throws -> URL {
        let url = try documentsDirectory().appendingPathComponent("Tweaks", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    private static func libraryURL() throws -> URL {
        try rootDirectory().appendingPathComponent("subapps.json")
    }

    static func load() -> [SubAppRecord] {
        guard let url = try? libraryURL(),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SubAppRecord].self, from: data)) ?? []
    }

    static func save(_ items: [SubAppRecord]) throws {
        let data = try encoder.encode(items)
        try LocalStore.write(data, to: try libraryURL())
    }

    static func bundleURL(for app: SubAppRecord) -> URL? {
        guard let dir = try? applicationsDirectory() else { return nil }
        let url = dir.appendingPathComponent(app.bundleFolderName, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func dataURL(for app: SubAppRecord) -> URL? {
        guard let dir = try? dataDirectory() else { return nil }
        return dir.appendingPathComponent(app.dataFolderName, isDirectory: true)
    }

    /// 子应用数据容器内的 Documents/Inbox，用于接收分享扩展发送给子应用的文件。
    static func inboxDirectory(for app: SubAppRecord) -> URL? {
        guard let data = dataURL(for: app) else { return nil }
        let inbox = data.appendingPathComponent("Documents/Inbox", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete,
                                                                 .posixPermissions: 0o700])
            return inbox
        } catch {
            return nil
        }
    }

    static func iconURL(for app: SubAppRecord) -> URL? {
        guard let bundle = bundleURL(for: app),
              let relative = app.iconRelativePath, !relative.isEmpty else { return nil }
        let url = bundle.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - 安装 / 更新

    /// 解包 IPA 并保存为子应用。已存在同 Bundle ID 的记录时复用原数据容器，只替换 .app。
    static func install(ipaURL: URL,
                        existing: SubAppRecord?,
                        sourceItemID: UUID?,
                        originalFileName: String?,
                        freshBundleIdentifier: String? = nil) throws -> SubAppRecord {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("SubAppInstall-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let extractedApp = try fm.unzipAppBundle(at: ipaURL, to: tempRoot)
        let plistURL = extractedApp.appendingPathComponent("Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            throw SubAppStoreError.invalidInfoPlist
        }
        guard let bundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty else {
            throw SubAppStoreError.missingBundleIdentifier
        }
        guard let executable = plist["CFBundleExecutable"] as? String, !executable.isEmpty else {
            throw SubAppStoreError.missingExecutable
        }
        let executableURL = extractedApp.appendingPathComponent(executable)
        guard fm.fileExists(atPath: executableURL.path) else {
            throw SubAppStoreError.missingExecutable
        }
        guard !bundleID.lowercased().hasPrefix("com.apple.") else {
            throw SubAppStoreError.systemAppNotAllowed
        }

        var installedBundleID = bundleID
        if let fresh = freshBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fresh.isEmpty,
           fresh.caseInsensitiveCompare(bundleID) != .orderedSame {
            try BundleIDRewriter.updateBundleIdentifier(infoPlistURL: plistURL, to: fresh)
            installedBundleID = fresh
        }

        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? executable
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
            ?? "1.0"
        let build = (plist["CFBundleVersion"] as? String) ?? ""

        let applications = try applicationsDirectory()
        let dataRoot = try dataDirectory()
        let recordID = existing?.id ?? UUID()
        let folderName = existing?.bundleFolderName ?? makeBundleFolderName(displayName: displayName, id: recordID)
        let dataFolderName = existing?.dataFolderName ?? UUID().uuidString
        let destination = applications.appendingPathComponent(folderName, isDirectory: true)

        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: extractedApp, to: destination)
        try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o755),
                               .protectionKey: FileProtectionType.complete],
                              ofItemAtPath: destination.appendingPathComponent(executable).path)
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)

        let dataContainer = dataRoot.appendingPathComponent(dataFolderName, isDirectory: true)
        try ensureDataContainer(at: dataContainer)
        try writeLCContainerInfo(in: dataContainer, bundleIdentifier: installedBundleID)
        let iconRelativePath = resolveIconRelativePath(in: destination, plist: plist)
        try writeLCAppInfo(in: destination, dataFolderName: dataFolderName)

        var complete: ObjCBool = false
        let bytes = Int64(gt_measure_directory(destination.path, &complete))

        return SubAppRecord(
            id: recordID,
            bundleIdentifier: installedBundleID,
            name: displayName,
            version: version,
            build: build,
            executableName: executable,
            bundleFolderName: folderName,
            dataFolderName: dataFolderName,
            installedAt: Date(),
            lastLaunchedAt: existing?.lastLaunchedAt,
            sizeBytes: bytes,
            iconRelativePath: iconRelativePath,
            originalIPAFileName: originalFileName ?? existing?.originalIPAFileName,
            sourceItemID: sourceItemID ?? existing?.sourceItemID,
            spoofSDKVersion: existing?.spoofSDKVersion,
            hideInjection: existing?.hideInjection,
            useHostBundleId: existing?.useHostBundleId,
            noTweakLoaderInject: existing?.noTweakLoaderInject,
            antiDetection: existing?.antiDetection,
            antiDetectionBundleID: existing?.antiDetectionBundleID
        )
    }

    static func validatedBundleIdentifier(_ raw: String?) throws -> String? {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard value.count <= 155, value.contains("."),
              value.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !value.lowercased().hasPrefix("com.apple.") else {
            throw SubAppStoreError.invalidBundleIdentifier
        }
        return value
    }

    /// 不重装修改子应用 Bundle ID：改写 Info.plist 与数据容器元数据，保留原数据目录。
    static func renameBundleIdentifier(for app: SubAppRecord, to rawIdentifier: String) throws -> SubAppRecord {
        let newID = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard !newID.isEmpty, newID.count <= 155, newID.contains("."),
              newID.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !newID.lowercased().hasPrefix("com.apple."),
              newID.caseInsensitiveCompare(app.bundleIdentifier) != .orderedSame else {
            throw SubAppStoreError.invalidBundleIdentifier
        }
        guard let bundle = bundleURL(for: app) else { throw SubAppStoreError.appFilesMissing }
        let infoURL = bundle.appendingPathComponent("Info.plist")
        guard FileManager.default.fileExists(atPath: infoURL.path) else { throw SubAppStoreError.invalidInfoPlist }
        try BundleIDRewriter.updateBundleIdentifier(infoPlistURL: infoURL, to: newID)
        if let data = dataURL(for: app) {
            let containerInfoURL = data.appendingPathComponent("LCContainerInfo.plist")
            if let dict = NSDictionary(contentsOf: containerInfoURL) as? [String: Any] {
                var updated = dict
                updated["appIdentifier"] = newID
                if let data = try? PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0) {
                    try? data.write(to: containerInfoURL, options: .atomic)
                }
            }
        }
        let appInfoURL = bundle.appendingPathComponent("LCAppInfo.plist")
        if let dict = NSDictionary(contentsOf: appInfoURL) as? [String: Any],
           dict["LCOrignalBundleIdentifier"] != nil {
            var updated = dict
            updated["LCOrignalBundleIdentifier"] = newID
            if let data = try? PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0) {
                try? data.write(to: appInfoURL, options: .atomic)
            }
        }
        var updated = app
        updated.bundleIdentifier = newID
        return updated
    }

    /// 不重装修改子应用显示名称：同步 Info.plist 的 CFBundleDisplayName/CFBundleName。
    static func renameDisplayName(for app: SubAppRecord, to rawName: String) throws -> SubAppRecord {
        let newName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName.count <= 80 else {
            throw SubAppStoreError.invalidDisplayName
        }
        guard newName.caseInsensitiveCompare(app.name) != .orderedSame else { return app }
        guard let bundle = bundleURL(for: app) else { throw SubAppStoreError.appFilesMissing }
        let infoURL = bundle.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: infoURL)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw SubAppStoreError.invalidInfoPlist
        }
        plist["CFBundleDisplayName"] = newName
        if plist["CFBundleName"] != nil { plist["CFBundleName"] = newName }
        let updatedData = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try updatedData.write(to: infoURL, options: .atomic)
        var updated = app
        updated.name = newName
        return updated
    }

    /// 不重装修改子应用图标：保存 160px PNG 到子应用包并更新记录。
    static func setCustomIcon(for app: SubAppRecord, image: UIImage) throws -> SubAppRecord {
        guard let bundle = bundleURL(for: app) else { throw SubAppStoreError.appFilesMissing }
        let side: CGFloat = 160
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let rendered = renderer.image { _ in
            let src = image.size
            let scale = max(side / max(src.width, 1), side / max(src.height, 1))
            let drawSize = CGSize(width: src.width * scale, height: src.height * scale)
            image.draw(in: CGRect(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2,
                                  width: drawSize.width, height: drawSize.height))
        }
        guard let png = rendered.pngData() else { throw SubAppStoreError.invalidInfoPlist }
        let fileName = "GTGoCustomIcon.png"
        try png.write(to: bundle.appendingPathComponent(fileName), options: .atomic)
        var updated = app
        updated.iconRelativePath = fileName
        return updated
    }

    static func delete(_ app: SubAppRecord) {
        let fm = FileManager.default
        if let bundle = bundleURL(for: app) {
            try? fm.removeItem(at: bundle)
        }
        if let data = dataURL(for: app) {
            try? fm.removeItem(at: data)
        }
    }

    // MARK: - 辅助

    private static func ensureDataContainer(at url: URL) throws {
        let fm = FileManager.default
        for sub in ["Documents", "Library/Caches", "Library/Preferences", "tmp"] {
            let subURL = url.appendingPathComponent(sub, isDirectory: true)
            // guest 启动时会把 tmp 换成指向宿主临时目录的符号链接；
            // 宿主容器变化后旧链接会失效，重新安装前必须先清理再创建真实目录。
            if let attrs = try? fm.attributesOfItem(atPath: subURL.path) {
                if (attrs[.type] as? FileAttributeType) == .typeDirectory { continue }
                try? fm.removeItem(at: subURL)
            }
            try fm.createDirectory(at: subURL, withIntermediateDirectories: true)
        }
    }

    private static func writeLCContainerInfo(in url: URL, bundleIdentifier: String) throws {
        let infoURL = url.appendingPathComponent("LCContainerInfo.plist")
        guard !FileManager.default.fileExists(atPath: infoURL.path) else { return }
        let info: [String: Any] = [
            "appIdentifier": bundleIdentifier,
            "name": url.lastPathComponent,
            "keychainGroupId": Int.random(in: 0..<128),
            "isolateAppGroup": false,
            "spoofIdentifierForVendor": false
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try data.write(to: infoURL, options: [.atomic])
    }

    /// 参考 LiveContainer：应用目录名带 .app 后缀；目录名与真实 Bundle ID 无关。
    private static func makeBundleFolderName(displayName: String, id: UUID) -> String {
        let allowed = displayName.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
        }
        var base = String(String.UnicodeScalarView(allowed))
        if base.count > 40 { base = String(base.prefix(40)) }
        if base.isEmpty { base = "SubApp" }
        let short = id.uuidString.replacingOccurrences(of: "-", with: "").prefix(6)
        return "\(base)-\(short).app"
    }

    /// 把子应用的兼容性防护选项同步到 LCAppInfo.plist（不修改 Info.plist，也无需重签）。
    static func applyCompatibilityOptions(for app: SubAppRecord) {
        guard let bundle = bundleURL(for: app) else { return }
        let url = bundle.appendingPathComponent("LCAppInfo.plist")
        var info = (NSDictionary(contentsOf: url) as? [String: Any]) ?? [:]
        info["hideLiveContainer"] = app.isHideInjectionEnabled
        if app.isSDKVersionSpoofEnabled {
            if let current = info["spoofSDKVersion"] as? NSNumber, current.uint32Value != 0 {
                // 保留已计算出的 SDK 版本
            } else {
                info.removeValue(forKey: "spoofSDKVersion")
            }
        } else {
            info["spoofSDKVersion"] = 0
        }
        let infoPlistURL = bundle.appendingPathComponent("Info.plist")
        var infoPlist = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: infoPlistURL),
                                                                     options: [],
                                                                     format: nil) as? [String: Any]) ?? [:]
        var infoPlistChanged = false
        let launchBundleID = app.effectiveLaunchBundleIdentifier
        if app.isUseHostBundleIdEnabled {
            if info["LCOrignalBundleIdentifier"] == nil {
                info["LCOrignalBundleIdentifier"] = app.bundleIdentifier
            }
            info["doUseLCBundleId"] = true
            info.removeValue(forKey: "GTAntiDetectionOriginalBundleID")
        } else {
            if !infoPlist.isEmpty && (infoPlist["CFBundleIdentifier"] as? String) != launchBundleID {
                infoPlist["CFBundleIdentifier"] = launchBundleID
                infoPlistChanged = true
            }
            info["doUseLCBundleId"] = false
            info.removeValue(forKey: "LCOrignalBundleIdentifier")
            if launchBundleID != app.bundleIdentifier {
                // 保留原始偏好设置域，避免伪装包名后丢失已有偏好与登录态。
                info["GTAntiDetectionOriginalBundleID"] = app.bundleIdentifier
            } else {
                info.removeValue(forKey: "GTAntiDetectionOriginalBundleID")
            }
        }
        if infoPlistChanged {
            // Info.plist 变化后不需要重新改写 Mach-O，但必须按新包名重新签名。
            info.removeValue(forKey: "GTSignedBundleIdentifier")
        }
        if infoPlistChanged,
           let plistData = try? PropertyListSerialization.data(fromPropertyList: infoPlist,
                                                                 format: .binary,
                                                                 options: 0) {
            try? plistData.write(to: infoPlistURL, options: [.atomic])
        }
        let oldDontInject = (info["dontInjectTweakLoader"] as? Bool)
            ?? (info["dontInjectTweakLoader"] as? NSNumber)?.boolValue
            ?? false
        let newDontInject = app.isTweakLoaderInjectionDisabled
        info["dontInjectTweakLoader"] = newDontInject
        if oldDontInject != newDontInject, info["LCPatchRevision"] != nil {
            // 注入方式改变需要重新改写 Mach-O 加载命令并重签。
            info["LCPatchRevision"] = 0
        }
        if let data = try? PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    /// 只写 LiveContainer 约定元数据，不改 Info.plist 的 CFBundleIdentifier。
    private static func writeLCAppInfo(in bundleURL: URL, dataFolderName: String) throws {
        let url = bundleURL.appendingPathComponent("LCAppInfo.plist")
        var info = (NSDictionary(contentsOf: url) as? [String: Any]) ?? [:]
        info["LCDataUUID"] = dataFolderName
        info["LCContainers"] = [["folderName": dataFolderName]]
        info["doUseLCBundleId"] = false
        info["doSymlinkInbox"] = false
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try data.write(to: url, options: [.atomic])
    }

    private static func resolveIconRelativePath(in bundleURL: URL, plist: [String: Any]) -> String? {
        var names = Set<String>()
        func collectIcons(_ key: String) {
            guard let icons = plist[key] as? [String: Any],
                  let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
                  let files = primary["CFBundleIconFiles"] as? [String] else { return }
            names.formUnion(files)
        }
        collectIcons("CFBundleIcons")
        collectIcons("CFBundleIcons~ipad")
        if let files = plist["CFBundleIconFiles"] as? [String] { names.formUnion(files) }
        if let file = plist["CFBundleIconFile"] as? String, !file.isEmpty { names.insert(file) }

        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: bundleURL,
                                                         includingPropertiesForKeys: [.fileSizeKey],
                                                         options: [.skipsHiddenFiles]) else { return nil }
        let lowerNames = names.map { $0.lowercased() }
        let candidates = contents.filter { url in
            let ext = url.pathExtension.lowercased()
            guard ext == "png" || ext == "jpg" || ext == "jpeg" else { return false }
            let base = url.deletingPathExtension().lastPathComponent.lowercased()
            if lowerNames.isEmpty {
                return base.contains("appicon") || base.contains("icon")
            }
            return lowerNames.contains { name in
                base == name || base.hasPrefix(name + "@") || base.hasPrefix(name + ".")
            }
        }
        let best = candidates.max { lhs, rhs in
            let ls = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let rs = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ls < rs
        }
        return best?.lastPathComponent
    }
}

enum SubAppStoreError: LocalizedError {
    case invalidInfoPlist
    case missingBundleIdentifier
    case missingExecutable
    case systemAppNotAllowed
    case invalidBundleIdentifier
    case appFilesMissing
    case invalidDisplayName

    var errorDescription: String? {
        switch self {
        case .invalidInfoPlist: return "IPA 缺少 Info.plist。"
        case .missingBundleIdentifier: return "IPA 缺少 Bundle ID。"
        case .missingExecutable: return "IPA 内缺少可执行文件。"
        case .systemAppNotAllowed: return "系统应用不能安装为子应用。"
        case .invalidBundleIdentifier: return "Bundle ID 无效。"
        case .appFilesMissing: return "找不到子应用文件。"
        case .invalidDisplayName: return "应用名称无效。"
        }
    }
}

/// 把子应用图标保存到系统相册（仅添加权限），返回中文结果提示。
enum SubAppIconSaver {
    @MainActor
    static func saveIcon(for app: SubAppRecord) async -> String {
        guard let url = SubAppStore.iconURL(for: app), let image = UIImage(contentsOfFile: url.path) else {
            return "未找到「\(app.name)」的应用图标。"
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        var authorized = status == .authorized || status == .limited
        if status == .notDetermined {
            authorized = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                    continuation.resume(returning: newStatus == .authorized || newStatus == .limited)
                }
            }
        }
        guard authorized else {
            return "无相册权限，请在系统设置允许 GT Go 添加照片。"
        }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }) { success, error in
                    if success {
                        continuation.resume()
                    } else {
                        let failure = error ?? NSError(domain: "SubAppIconSaver", code: -1,
                                                       userInfo: [NSLocalizedDescriptionKey: "相册写入失败"])
                        continuation.resume(throwing: failure)
                    }
                }
            }
            return "已保存「\(app.name)」图标到相册。"
        } catch {
            return "保存失败：\(error.localizedDescription)"
        }
    }
}
