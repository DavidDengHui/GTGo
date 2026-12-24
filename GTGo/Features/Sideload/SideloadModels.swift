import Foundation
import SideSign

struct SideloadAccount: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var appleID: String
    var displayName: String
    var teamIdentifier: String
    var teamName: String
    var teamTypeRaw: Int
    var sessionData: Data
    var certificateFileName: String?
    var certificateSerial: String?
    var certificateName: String?
    var certificateExpiry: Date?
    var createdAt: Date
    var lastRenewedAt: Date?
    var lastError: String?
}

struct SideloadedIPA: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var bundleIdentifier: String
    var version: String
    var fileName: String
    var extensionBundleIdentifiers: [String]
    var importedAt: Date
    var accountID: UUID?
    var expirationDate: Date?
    var lastRenewedAt: Date?
    var lastError: String?
    var certificateSerial: String?
    var profileName: String?

    var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate <= Date()
    }

    var ipaRelativePath: String { "IPAs/\(fileName)" }
}

struct InstalledDeviceApp: Identifiable, Hashable, Sendable {
    let bundleIdentifier: String
    let name: String
    let version: String
    let shortVersion: String
    let path: String
    let container: String
    let applicationType: String

    var id: String { bundleIdentifier }
}

enum SideloadDeviceError: LocalizedError, Sendable {
    case simulatorUnsupported
    case pairingMissing
    case pairedHostUnavailable
    case serviceFailed(String, String)

    var errorDescription: String? {
        switch self {
        case .simulatorUnsupported:
            return "模拟器不支持设备侧载操作。"
        case .pairingMissing:
            return "请先在位置设置完成设备配对。"
        case .pairedHostUnavailable:
            return "本机回环不可用，请连接 Wi-Fi 或开启个人热点。"
        case .serviceFailed(let operation, let detail):
            return "\(operation)失败：\(detail)"
        }
    }
}

struct SideloadIPAInfo: Sendable {
    let name: String
    let bundleIdentifier: String
    let version: String
    let extensionBundleIdentifiers: [String]
}

enum SideloadIPAInspector {
    /// 从 IPA 中央目录读取 Info.plist，得到主应用及扩展的 Bundle ID。
    static func inspect(_ url: URL) throws -> SideloadIPAInfo {
        let reader = try Archive.Reader.open(at: url)
        try reader.goToFirstFile()

        var main: (name: String, bundleID: String, version: String)?
        var extensions: Set<String> = []

        repeat {
            let filename = try reader.currentFilename()
            guard filename.hasSuffix("/Info.plist") else { continue }
            let parts = filename.split(separator: "/").map(String.init)
            let isMain = parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app")
            let isExtension = parts.contains { $0.hasSuffix(".appex") }
            guard isMain || isExtension else { continue }

            let data = try reader.readCurrentFile()
            guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { continue }

            if isMain {
                let displayName = (plist["CFBundleDisplayName"] as? String)
                    ?? (plist["CFBundleName"] as? String)
                    ?? bundleID
                let shortVersion = (plist["CFBundleShortVersionString"] as? String)
                    ?? (plist["CFBundleVersion"] as? String)
                    ?? "1.0"
                main = (displayName, bundleID, shortVersion)
            } else if isExtension && bundleID != main?.bundleID {
                extensions.insert(bundleID)
            }
        } while reader.goToNextFile()

        guard let main else {
            throw ZipReader.ZipError.invalidArchive
        }
        extensions.remove(main.bundleID)
        return SideloadIPAInfo(name: main.name,
                               bundleIdentifier: main.bundleID,
                               version: main.version,
                               extensionBundleIdentifiers: extensions.sorted())
    }
}
