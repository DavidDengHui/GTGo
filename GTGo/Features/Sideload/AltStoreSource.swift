import Foundation

/// 已添加的 AltStore / SideStore 软件源。
struct SideloadSource: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var identifier: String?
    var subtitle: String?
    var iconURL: String?
    var website: String?
    var url: String
    var addedAt: Date
    var lastRefreshedAt: Date?
    /// 通过系统分享或本地文件导入的软件源 JSON 保存文件名（位于 Sideload/SourceFiles）。
    var localFileName: String? = nil

    var displaySubtitle: String {
        if let subtitle, !subtitle.isEmpty { return subtitle }
        return identifier ?? url
    }

    var isLocalFile: Bool { localFileName != nil }

    var displayURL: String {
        if let localFileName, !localFileName.isEmpty {
            return "本地文件 · \(localFileName)"
        }
        return url
    }
}

/// 内置默认软件源：首次启动自动加入一次，用户删除后不再自动恢复。
enum DefaultSideloadSources {
    static let thubURL = "https://thub-sajbma2ryjz.qoder.zone/functions/v1/app/altstore.json"

    static let all: [SideloadSource] = [
        SideloadSource(
            id: UUID(),
            name: "阿灰de小黑屋",
            identifier: "com.daviddenghui.toolshub",
            subtitle: "小工具，大妙用！",
            iconURL: "https://thub-sajbma2ryjz.qoder.zone/assets/logo-512.png",
            website: "https://thub-sajbma2ryjz.qoder.zone",
            url: thubURL,
            addedAt: Date(),
            lastRefreshedAt: nil,
            localFileName: nil
        )
    ]
}

struct AltStoreFeed: Sendable {
    let name: String
    let identifier: String
    let subtitle: String?
    let iconURL: String?
    let website: String?
    let apps: [AltStoreApp]
}

struct AltStoreApp: Identifiable, Hashable, Sendable {
    let name: String
    let bundleIdentifier: String
    let developerName: String?
    let subtitle: String?
    let localizedDescription: String?
    let iconURL: String?
    let tintColor: String?
    let versions: [AltStoreVersion]

    var id: String { bundleIdentifier }
    var latestVersion: AltStoreVersion? { versions.first }
}

struct AltStoreVersion: Identifiable, Hashable, Sendable {
    let version: String
    let buildVersion: String?
    let date: Date?
    let localizedDescription: String?
    let downloadURL: String
    let size: Int64?
    let minOSVersion: String?

    var id: String { "\(version)|\(buildVersion ?? "")|\(downloadURL)" }
    var displayVersion: String {
        if let buildVersion, !buildVersion.isEmpty, buildVersion != version {
            return "\(version) (\(buildVersion))"
        }
        return version
    }
}

enum AltStoreSourceError: LocalizedError, Sendable {
    case invalidURL
    case requestFailed(String)
    case httpStatus(Int)
    case invalidFeed
    case noApps
    case duplicate

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "请输入有效的 http(s) 软件源链接。"
        case .requestFailed(let reason):
            return "读取软件源失败：\(reason)"
        case .httpStatus(let code):
            return "读取软件源失败：HTTP \(code)。"
        case .invalidFeed:
            return "这不是有效的 AltStore 软件源 JSON。"
        case .noApps:
            return "软件源中没有可下载的应用。"
        case .duplicate:
            return "该软件源已经添加过了。"
        }
    }
}

enum AltStoreSourceParser {
    static func parse(data: Data, fallbackName: String? = nil) throws -> AltStoreFeed {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AltStoreSourceError.invalidFeed
        }
        guard let rawApps = object["apps"] as? [[String: Any]] else {
            throw AltStoreSourceError.invalidFeed
        }
        let name = nonEmptyString(object["name"]) ?? fallbackName ?? "未命名软件源"
        let identifier = nonEmptyString(object["identifier"]) ?? name
        let subtitle = nonEmptyString(object["subtitle"])
        let iconURL = nonEmptyString(object["iconURL"])
        let website = nonEmptyString(object["website"])

        let apps = rawApps.compactMap(parseApp).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        guard !apps.isEmpty else { throw AltStoreSourceError.noApps }
        return AltStoreFeed(name: name,
                            identifier: identifier,
                            subtitle: subtitle,
                            iconURL: iconURL,
                            website: website,
                            apps: apps)
    }

    private static func parseApp(_ raw: [String: Any]) -> AltStoreApp? {
        guard let bundleIdentifier = nonEmptyString(raw["bundleIdentifier"]) else { return nil }
        let name = nonEmptyString(raw["name"]) ?? bundleIdentifier
        var rawVersions: [[String: Any]] = []
        if let versions = raw["versions"] as? [[String: Any]] {
            rawVersions.append(contentsOf: versions)
        }
        if let tracks = raw["releaseTracks"] as? [[String: Any]] {
            for track in tracks {
                if let releases = track["releases"] as? [[String: Any]] {
                    rawVersions.append(contentsOf: releases)
                }
            }
        }
        var seen = Set<String>()
        var versions: [AltStoreVersion] = []
        for rawVersion in rawVersions {
            guard let version = parseVersion(rawVersion) else { continue }
            if seen.insert(version.id).inserted {
                versions.append(version)
            }
        }
        guard !versions.isEmpty else { return nil }
        versions.sort { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (l?, r?) where l != r:
                return l > r
            default:
                let cmp = lhs.version.compare(rhs.version, options: .numeric)
                if cmp == .orderedSame {
                    return (lhs.buildVersion ?? "").compare(rhs.buildVersion ?? "", options: .numeric) == .orderedDescending
                }
                return cmp == .orderedDescending
            }
        }
        return AltStoreApp(name: name,
                           bundleIdentifier: bundleIdentifier,
                           developerName: nonEmptyString(raw["developerName"]),
                           subtitle: nonEmptyString(raw["subtitle"]),
                           localizedDescription: nonEmptyString(raw["localizedDescription"]) ?? nonEmptyString(raw["description"]),
                           iconURL: nonEmptyString(raw["iconURL"]),
                           tintColor: nonEmptyString(raw["tintColor"]),
                           versions: versions)
    }

    private static func parseVersion(_ raw: [String: Any]) -> AltStoreVersion? {
        guard let downloadURL = nonEmptyString(raw["downloadURL"]),
              let scheme = URL(string: downloadURL)?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        let version = nonEmptyString(raw["version"]) ?? nonEmptyString(raw["buildVersion"]) ?? "未知"
        return AltStoreVersion(version: version,
                               buildVersion: nonEmptyString(raw["buildVersion"]),
                               date: parseDate(nonEmptyString(raw["date"])),
                               localizedDescription: nonEmptyString(raw["localizedDescription"])
                                   ?? nonEmptyString(raw["description"]),
                               downloadURL: downloadURL,
                               size: parseSize(raw["size"]),
                               minOSVersion: nonEmptyString(raw["minOSVersion"]))
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseSize(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String {
            return Int64(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) { return date }
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        return dayFormatter.date(from: raw)
    }
}

enum AltStoreSourceFetcher {
    static func fetch(urlString: String) async throws -> AltStoreFeed {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AltStoreSourceError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AltStoreSourceError.requestFailed(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AltStoreSourceError.httpStatus(http.statusCode)
        }
        return try AltStoreSourceParser.parse(data: data, fallbackName: url.host)
    }
}
