import Foundation
import UIKit

struct SideloadAppCustomization: Codable, Equatable, Sendable {
    let id: UUID
    var bundleIdentifier: String
    let originalBundleIdentifier: String
    var customName: String?
    var hasCustomIcon: Bool
    let originalName: String
    let createdAt: Date
    var updatedAt: Date

    var hasChanges: Bool {
        (customName?.isEmpty == false) || hasCustomIcon
    }

    var summary: String {
        var parts: [String] = []
        if let customName, !customName.isEmpty { parts.append("名称：\(customName)") }
        if hasCustomIcon { parts.append("自定义图标") }
        return parts.joined(separator: " · ")
    }
}

enum SideloadAppCustomizationError: LocalizedError {
    case backupMissing
    case backupFailed(String)
    case iconMissing
    case invalidInfoPlist

    var errorDescription: String? {
        switch self {
        case .backupMissing: return "原应用备份已丢失，无法继续修改或还原。"
        case .backupFailed(let reason): return "备份原应用失败：\(reason)"
        case .iconMissing: return "自定义图标文件已丢失。"
        case .invalidInfoPlist: return "无法读取应用 Info.plist。"
        }
    }
}

enum SideloadAppCustomizationStore {
    private static let fm = FileManager.default
    private static let customIconNames = [
        "GTGoCustomIcon60x60.png",
        "GTGoCustomIcon60x60@2x.png",
        "GTGoCustomIcon60x60@3x.png"
    ]

    static func rootDirectory() throws -> URL {
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw SideloadAppCustomizationError.backupFailed("无法访问 Documents")
        }
        let url = documents
            .appendingPathComponent("GTGoAppBackups", isDirectory: true)
            .appendingPathComponent("OriginalApps", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete,
                                            .posixPermissions: 0o700])
        return url
    }

    private static func directory(for record: SideloadAppCustomization) throws -> URL {
        try rootDirectory().appendingPathComponent(record.id.uuidString, isDirectory: true)
    }

    private static func metaDirectory(for record: SideloadAppCustomization) throws -> URL {
        try directory(for: record).appendingPathComponent(".meta", isDirectory: true)
    }

    private static func originalAppURL(for record: SideloadAppCustomization) -> URL? {
        guard let dir = try? directory(for: record) else { return nil }
        let app = dir.appendingPathComponent("Original.app", isDirectory: true)
        return fm.fileExists(atPath: app.appendingPathComponent("Info.plist").path) ? app : nil
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func loadAll() -> [SideloadAppCustomization] {
        guard let root = try? rootDirectory(),
              let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else {
            return []
        }
        let decoder = makeDecoder()
        return children.compactMap { child in
            let state = child.appendingPathComponent(".meta/state.json")
            guard let data = try? Data(contentsOf: state) else { return nil }
            return try? decoder.decode(SideloadAppCustomization.self, from: data)
        }
    }

    static func save(_ record: SideloadAppCustomization) throws {
        let meta = try metaDirectory(for: record)
        try fm.createDirectory(at: meta, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete,
                                            .posixPermissions: 0o700])
        let data = try makeEncoder().encode(record)
        try data.write(to: meta.appendingPathComponent("state.json"), options: [.atomic, .completeFileProtection])
    }

    static func delete(_ record: SideloadAppCustomization) {
        guard let dir = try? directory(for: record) else { return }
        try? fm.removeItem(at: dir)
    }

    static func customization(matching bundleID: String) -> SideloadAppCustomization? {
        let key = bundleID.lowercased()
        return loadAll().first { $0.bundleIdentifier.lowercased() == key }
    }

    static func customIconURL(matching bundleID: String) -> URL? {
        guard let record = customization(matching: bundleID), record.hasCustomIcon,
              let meta = try? metaDirectory(for: record) else { return nil }
        let url = meta.appendingPathComponent("icon-180.png")
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    static func activeCustomization(matching bundleIDs: [String]) -> SideloadAppCustomization? {
        let keys = Set(bundleIDs.map { $0.lowercased() }.filter { !$0.isEmpty })
        let all = loadAll().filter(\.hasChanges)
        if let exact = all.first(where: { keys.contains($0.bundleIdentifier.lowercased()) }) { return exact }
        return all.first(where: { keys.contains($0.originalBundleIdentifier.lowercased()) })
    }

    /// 修改前先把当前应用包完整备份到 Documents/GTGoAppBackups/OriginalApps。
    static func prepareBackupIfNeeded(for bundleID: String,
                                      originalName: String,
                                      installedAppURL: URL) throws -> SideloadAppCustomization {
        let key = bundleID.lowercased()
        if let existing = loadAll().first(where: { $0.bundleIdentifier.lowercased() == key }) {
            guard originalAppURL(for: existing) != nil else {
                throw SideloadAppCustomizationError.backupMissing
            }
            return existing
        }
        let id = UUID()
        let root = try rootDirectory()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let backup = dir.appendingPathComponent("Original.app", isDirectory: true)
        _ = SandboxEscape.shared().grantAccess(installedAppURL.path)
        _ = SandboxEscape.shared().grantAccess(installedAppURL.deletingLastPathComponent().path)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete,
                                                .posixPermissions: 0o700])
            try fm.copyItem(at: installedAppURL, to: backup)
        } catch {
            try? fm.removeItem(at: dir)
            throw SideloadAppCustomizationError.backupFailed(error.localizedDescription)
        }
        let infoData = try? Data(contentsOf: backup.appendingPathComponent("Info.plist"))
        let info = infoData.flatMap {
            try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [String: Any]
        } ?? nil
        let backupName = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? originalName
        let now = Date()
        let record = SideloadAppCustomization(id: id,
                                              bundleIdentifier: bundleID,
                                              originalBundleIdentifier: bundleID,
                                              customName: nil,
                                              hasCustomIcon: false,
                                              originalName: backupName,
                                              createdAt: now,
                                              updatedAt: now)
        try save(record)
        return record
    }

    static func storeCustomIcon(from image: UIImage, for record: SideloadAppCustomization) throws -> SideloadAppCustomization {
        let meta = try metaDirectory(for: record)
        try fm.createDirectory(at: meta, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete,
                                            .posixPermissions: 0o700])
        for side: CGFloat in [60, 120, 180] {
            let data = renderIcon(image, side: side)
            guard let data else { throw SideloadAppCustomizationError.backupFailed("图标渲染失败") }
            let url = meta.appendingPathComponent("icon-\(side).png")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        }
        var updated = record
        updated.hasCustomIcon = true
        updated.updatedAt = Date()
        return updated
    }

    static func renameBundleIdentifier(from oldID: String, to newID: String) {
        var changed = false
        for var record in loadAll() where record.bundleIdentifier.caseInsensitiveCompare(oldID) == .orderedSame {
            record.bundleIdentifier = newID
            record.updatedAt = Date()
            try? save(record)
            changed = true
        }
        _ = changed
    }

    /// restoreBaseline=true 用于已安装包修改/还原：仅在需要清除自定义时恢复备份中的默认名称/图标键，
    /// 不会把新版应用的图标键或本地化回退到备份版本；restoreBaseline=false 用于续签/重签时仅覆盖自定义项。
    static func apply(_ record: SideloadAppCustomization,
                      toAppAt appURL: URL,
                      restoreBaseline: Bool = true) throws {
        let backup: URL?
        var original: [String: Any]?
        if restoreBaseline {
            guard let backupURL = originalAppURL(for: record) else {
                throw SideloadAppCustomizationError.backupMissing
            }
            backup = backupURL
            let backupData = try Data(contentsOf: backupURL.appendingPathComponent("Info.plist"))
            guard let parsed = try PropertyListSerialization.propertyList(from: backupData, options: [], format: nil) as? [String: Any] else {
                throw SideloadAppCustomizationError.invalidInfoPlist
            }
            original = parsed
        } else {
            backup = nil
        }
        let infoURL = appURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: infoURL)
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw SideloadAppCustomizationError.invalidInfoPlist
        }
        let iconKeys = ["CFBundleIconName", "CFBundleIcons", "CFBundleIcons~ipad",
                        "CFBundleIconFiles", "CFBundleIconFiles~ipad", "CFBundleIconFile"]
        let hasCustomIconFiles = customIconNames.contains {
            fm.fileExists(atPath: appURL.appendingPathComponent($0).path)
        }
        let currentIconIsCustom = hasCustomIconFiles
            || (plist["CFBundleIconFile"] as? String) == "GTGoCustomIcon60x60"
        if restoreBaseline, let original {
            if record.customName == nil {
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let value = original[key] { plist[key] = value } else { plist.removeValue(forKey: key) }
                }
            }
            if !record.hasCustomIcon && currentIconIsCustom {
                for key in iconKeys {
                    if let value = original[key] { plist[key] = value } else { plist.removeValue(forKey: key) }
                }
            }
            if currentIconIsCustom || record.hasCustomIcon {
                for name in customIconNames {
                    try? fm.removeItem(at: appURL.appendingPathComponent(name))
                }
            }
        }
        if let customName = record.customName, !customName.isEmpty {
            plist["CFBundleDisplayName"] = customName
            if plist["CFBundleName"] != nil { plist["CFBundleName"] = customName }
        }
        if record.hasCustomIcon {
            let meta = try metaDirectory(for: record)
            let pairs = [("icon-60.png", "GTGoCustomIcon60x60.png"),
                         ("icon-120.png", "GTGoCustomIcon60x60@2x.png"),
                         ("icon-180.png", "GTGoCustomIcon60x60@3x.png")]
            for (source, destination) in pairs {
                let src = meta.appendingPathComponent(source)
                guard fm.fileExists(atPath: src.path) else {
                    throw SideloadAppCustomizationError.iconMissing
                }
                let dst = appURL.appendingPathComponent(destination)
                if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
            }
            plist.removeValue(forKey: "CFBundleIconName")
            plist.removeValue(forKey: "CFBundleIconFiles~ipad")
            plist["CFBundleIconFile"] = "GTGoCustomIcon60x60"
            plist["CFBundleIconFiles"] = ["GTGoCustomIcon60x60"]
            let primary: [String: Any] = ["CFBundleIconFiles": ["GTGoCustomIcon60x60"]]
            plist["CFBundleIcons"] = ["CFBundlePrimaryIcon": primary]
            plist["CFBundleIcons~ipad"] = ["CFBundlePrimaryIcon": primary]
        }
        let restoreLocalized = restoreBaseline && (record.customName?.isEmpty ?? true)
        applyLocalizedDisplayName(record,
                                  appURL: appURL,
                                  backupAppURL: restoreLocalized ? backup : nil,
                                  restoreBaseline: restoreLocalized)
        let updated = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try updated.write(to: infoURL, options: .atomic)
    }

    private static func applyLocalizedDisplayName(_ record: SideloadAppCustomization,
                                                  appURL: URL,
                                                  backupAppURL: URL?,
                                                  restoreBaseline: Bool) {
        guard let children = try? fm.contentsOfDirectory(at: appURL,
                                                         includingPropertiesForKeys: [.isDirectoryKey],
                                                         options: [.skipsHiddenFiles]) else { return }
        let customName = record.customName
        for lproj in children where lproj.pathExtension.lowercased() == "lproj" {
            let destFile = lproj.appendingPathComponent("InfoPlist.strings")
            if restoreBaseline, let backupAppURL {
                let backupFile = backupAppURL
                    .appendingPathComponent(lproj.lastPathComponent, isDirectory: true)
                    .appendingPathComponent("InfoPlist.strings")
                guard fm.fileExists(atPath: backupFile.path) else {
                    updateCurrentLocalizedStrings(at: destFile, customName: customName, removeOnly: (customName?.isEmpty ?? true))
                    continue
                }
                if let customName, !customName.isEmpty,
                   let data = try? Data(contentsOf: backupFile),
                   var strings = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]) ?? nil,
                   strings["CFBundleDisplayName"] != nil || strings["CFBundleName"] != nil {
                    if strings["CFBundleDisplayName"] != nil { strings["CFBundleDisplayName"] = customName }
                    if strings["CFBundleName"] != nil { strings["CFBundleName"] = customName }
                    if let out = try? PropertyListSerialization.data(fromPropertyList: strings, format: .xml, options: 0) {
                        if fm.fileExists(atPath: destFile.path) { try? fm.removeItem(at: destFile) }
                        try? out.write(to: destFile, options: [.atomic, .completeFileProtection])
                    }
                } else {
                    if fm.fileExists(atPath: destFile.path) { try? fm.removeItem(at: destFile) }
                    try? fm.copyItem(at: backupFile, to: destFile)
                }
            } else if !restoreBaseline, let customName, !customName.isEmpty {
                updateCurrentLocalizedStrings(at: destFile, customName: customName, removeOnly: false)
            }
        }
    }

    private static func updateCurrentLocalizedStrings(at url: URL,
                                                      customName: String?,
                                                      removeOnly: Bool) {
        guard let data = try? Data(contentsOf: url),
              var strings = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]) ?? nil else { return }
        let hasDisplay = strings["CFBundleDisplayName"] != nil
        let hasName = strings["CFBundleName"] != nil
        guard hasDisplay || hasName else { return }
        if removeOnly || (customName?.isEmpty ?? true) {
            strings.removeValue(forKey: "CFBundleDisplayName")
            strings.removeValue(forKey: "CFBundleName")
        } else if let customName {
            if hasDisplay { strings["CFBundleDisplayName"] = customName }
            if hasName { strings["CFBundleName"] = customName }
        }
        if strings.isEmpty {
            try? fm.removeItem(at: url)
        } else if let out = try? PropertyListSerialization.data(fromPropertyList: strings, format: .xml, options: 0) {
            try? fm.removeItem(at: url)
            try? out.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    private static func renderIcon(_ image: UIImage, side: CGFloat) -> Data? {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let rendered = renderer.image { _ in
            let src = image.size
            let scale = max(side / max(src.width, 1), side / max(src.height, 1))
            let drawSize = CGSize(width: src.width * scale, height: src.height * scale)
            image.draw(in: CGRect(x: (side - drawSize.width) / 2,
                                  y: (side - drawSize.height) / 2,
                                  width: drawSize.width,
                                  height: drawSize.height))
        }
        return rendered.pngData()
    }
}
