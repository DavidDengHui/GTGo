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
    /// 登录成功时使用的 Anisette 身份，用于后续刷新开发者服务请求的 OTP。
    var anisetteServer: String? = nil
    var anisetteIdentifier: UUID? = nil
    var anisetteAdiBlob: Data? = nil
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
    /// 原 Bundle ID 被其他团队占用时，实际用于签名/安装的替换 Bundle ID。
    var signedBundleIdentifier: String? = nil

    var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate <= Date()
    }

    var ipaRelativePath: String { "IPAs/\(fileName)" }
}

struct SideloadRenewalLogEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let appName: String
    let bundleIdentifier: String
    let action: String
    let trigger: String
    let success: Bool
    let message: String

    init(id: UUID = UUID(), date: Date = Date(), appName: String, bundleIdentifier: String,
         action: String, trigger: String, success: Bool, message: String) {
        self.id = id
        self.date = date
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.action = action
        self.trigger = trigger
        self.success = success
        self.message = message
    }
}

struct SideloadCertificateInfo: Identifiable, Hashable, Sendable {
    let id: String
    let fileName: String
    let commonName: String
    let teamIdentifier: String
    let serialNumber: String
    let expiryDate: Date?
    let isImported: Bool

    var isExpired: Bool {
        guard let expiryDate else { return false }
        return expiryDate <= Date()
    }

    func isActive(for account: SideloadAccount?) -> Bool {
        guard let account else { return false }
        if account.certificateFileName == fileName { return true }
        if let serial = account.certificateSerial, !serial.isEmpty,
           serial.caseInsensitiveCompare(serialNumber) == .orderedSame {
            return true
        }
        return false
    }
}

enum SideloadInstallMode: Sendable {
    case overwrite
    case fresh
}

enum InstalledAppChannel: String, CaseIterable, Codable, Sendable {
    case sideload = "侧载"
    case enterprise = "企业"
    case appStore = "商店"
    case leftover = "残留数据"
}

struct InstalledDeviceApp: Identifiable, Hashable, Codable, Sendable {
    let bundleIdentifier: String
    var name: String
    var version: String
    var shortVersion: String
    let path: String
    let container: String
    let applicationType: String
    var channel: InstalledAppChannel = .appStore
    var signerIdentity: String? = nil
    var teamIdentifier: String? = nil
    var installDate: Date? = nil
    var lastUsedDate: Date? = nil
    var usageBytes: Int64? = nil
    var ownerAppleID: String? = nil
    /// App Store 商店区域标识（LSApplicationProxy.storeFront 或 iTunesMetadata.storeFront），用于账户未知时显示安装区域。
    var storeFront: String? = nil
    var isLeftoverData: Bool = false
    /// 安装包 embedded.mobileprovision 的到期时间，用于独立应用列表倒计时。
    var profileExpiration: Date? = nil
    /// 已安装应用包内图标文件路径（供独立应用列表显示真实图标）。
    var iconPath: String? = nil
    /// 已安装应用 Info.plist 中的图标名（Assets.car 场景下尝试加载）。
    var iconName: String? = nil

    var id: String { bundleIdentifier }
}


struct AppCacheItem: Identifiable, Hashable, Sendable {
    let bundleIdentifier: String
    var name: String
    let container: String
    var cacheBytes: Int64
    var tempBytes: Int64
    var limited: Bool = false
    var isExtension: Bool = false

    var id: String { container.isEmpty ? bundleIdentifier : container }
    var totalBytes: Int64 { cacheBytes + tempBytes }
}

struct SideloadAccountApp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let profileCount: Int
    let profileExpirations: [Date]
    let isInstalled: Bool
    let isInLibrary: Bool

    var latestExpiration: Date? { profileExpirations.max() }

    /// 没有关联描述文件的 App ID（例如随主应用安装的旧扩展 ID）可直接注销，即使本地检测为已安装。
    var hasProvisioningProfile: Bool { profileCount > 0 }
    var canDeleteAppID: Bool { !isInstalled || !hasProvisioningProfile }
}


enum SideloadIntervalUnit: String, CaseIterable, Identifiable, Sendable {
    case hours
    case days

    var id: String { rawValue }
    var title: String { self == .hours ? "小时" : "天" }
    var shortTitle: String { self == .hours ? "小时" : "天" }

    var seconds: TimeInterval {
        self == .hours ? 3600 : 86400
    }
}

struct SideloadClockWindow: Equatable, Sendable {
    let enabled: Bool
    let startMinutes: Int
    let endMinutes: Int

    var isAllDay: Bool { !enabled || startMinutes == endMinutes }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard !isAllDay else { return true }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMinutes < endMinutes {
            return minutes >= startMinutes && minutes < endMinutes
        }
        return minutes >= startMinutes || minutes < endMinutes
    }

    func nextAllowedDate(after date: Date, calendar: Calendar = .current) -> Date {
        guard !isAllDay else { return date }
        if contains(date, calendar: calendar) { return date }
        var comps = calendar.dateComponents([.year, .month, .day], from: date)
        comps.hour = startMinutes / 60
        comps.minute = startMinutes % 60
        comps.second = 0
        var candidate = calendar.date(from: comps) ?? date
        if candidate <= date {
            candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
        }
        return candidate
    }

    var displayText: String {
        guard enabled else { return "全天" }
        return String(format: "%02d:%02d–%02d:%02d", startMinutes / 60, startMinutes % 60,
                      endMinutes / 60, endMinutes % 60)
    }
}

enum SideloadAnisetteMode: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case manual
    case custom
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "自动选择"
        case .manual: return "手动选择"
        case .custom: return "自定义服务器"
        case .local: return "本机"
        }
    }

    var footer: String {
        switch self {
        case .automatic: return "自动拉取并故障转移。"
        case .manual: return "从推荐列表选择服务器。"
        case .custom: return "填写自定义 Anisette 地址。"
        case .local: return "仅用本机 ADI（首次需联网），不请求远程。"
        }
    }
}

struct SideloadAnisetteConfiguration: Sendable {
    let mode: SideloadAnisetteMode
    let manualServer: String
    let customServer: String
}

struct SideloadAnisetteServerOption: Identifiable, Hashable, Sendable {
    let name: String
    let address: String
    var id: String { address }
}

enum SideloadQuickTarget {
    static let key = "sideload.quickActionBundleID"

    static var current: String? {
        guard let value = UserDefaults.standard.string(forKey: key),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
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
            return "请先在设置 → 设备配对导入经典配对。"
        case .pairedHostUnavailable:
            return "回环不可用，请连接 Wi-Fi 或热点。"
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
    /// 从 IPA 中央目录读取 Info.plist，得到主应用及扩展的真实 Bundle ID；
    /// 只依据包内 Info.plist，不使用文件名或链接路径判断包名。
    static func inspect(_ url: URL) throws -> SideloadIPAInfo {
        // fileImporter 返回的是安全作用域 URL；不先开启作用域会报 File not found。
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let reader = try Archive.Reader.open(at: url)
        try reader.goToFirstFile()

        var main: (name: String, bundleID: String, version: String)?
        var extensions: Set<String> = []

        repeat {
            let filename = try reader.currentFilename()
            guard filename.hasSuffix("/Info.plist") else { continue }
            let parts = filename.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
            guard let payloadIndex = parts.firstIndex(of: "Payload"),
                  parts.count > payloadIndex + 2 else { continue }
            let isMain = parts.count == payloadIndex + 3 && parts[payloadIndex + 1].hasSuffix(".app")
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

/// App Store 商店区域 ID 展示（如 143465 → 中国区）。
enum AppStoreRegion {
    private static let names: [String: String] = [
        "143441": "美国区", "143442": "法国区", "143443": "德国区", "143444": "英国区",
        "143450": "意大利区", "143452": "荷兰区", "143454": "西班牙区", "143456": "瑞典区",
        "143458": "马来西亚区", "143459": "瑞士区", "143460": "澳大利亚区", "143462": "日本区",
        "143463": "香港区", "143464": "新加坡区", "143465": "中国区", "143466": "韩国区",
        "143467": "印度区", "143468": "墨西哥区", "143469": "俄罗斯区", "143470": "台湾区",
        "143471": "越南区", "143474": "菲律宾区", "143476": "印度尼西亚区", "143503": "巴西区",
        "143543": "泰国区"
    ]

    static func normalizedID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let digits = trimmed.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? trimmed
        let filtered = digits.filter(\.isNumber)
        return filtered.isEmpty ? nil : filtered
    }

    static func displayName(for raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        if let id = normalizedID(trimmed), let name = names[id] {
            return "\(name)（\(id)）"
        }
        if trimmed.count == 2, trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return trimmed.uppercased()
        }
        if let id = normalizedID(trimmed) { return "区域 \(id)" }
        return trimmed
    }
}
