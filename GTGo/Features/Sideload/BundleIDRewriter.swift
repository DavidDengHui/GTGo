import Foundation

/// 处理 App ID 已被其他开发者团队占用（Apple 错误 9401）时的替代 Bundle ID：
/// 原始 Bundle ID 无法在本团队注册时，改写为带团队标识的唯一包名并同步扩展前缀。
enum BundleIDRewriteError: LocalizedError {
    case invalidInfoPlist(String)
    var errorDescription: String? {
        switch self {
        case .invalidInfoPlist(let name): return "无法读取 Info.plist：\(name)"
        }
    }
}

enum BundleIDRewriter {
    static let maxBundleIDLength = 155

    static func teamTag(from teamIdentifier: String) -> String {
        let scalars = teamIdentifier.lowercased().unicodeScalars.filter {
            $0.isASCII && CharacterSet.alphanumerics.contains($0)
        }
        let text = String(String.UnicodeScalarView(scalars))
        return text.isEmpty ? "x" : String(text.prefix(10))
    }

    static func shortHash(_ text: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let hex = String(hash, radix: 16, uppercase: false)
        return String(hex.suffix(6))
    }

    /// 给被占用的主 Bundle ID 生成候选包名（按优先级）。
    /// 始终带有清晰的 `.GTGo` 标识；跨团队唯一性由团队标识与哈希兜底保证。
    static func mainCandidates(original: String, teamIdentifier: String) -> [String] {
        let tag = teamTag(from: teamIdentifier)
        let hash = shortHash(original + "|" + teamIdentifier)
        return uniqueCapped([
            "\(original).GTGo",
            "\(original).GTGo.\(tag)",
            "\(original).GTGo.\(tag).\(hash)"
        ])
    }

    /// 扩展包名映射：主包名被替换时把扩展前缀同步为新主包名；
    /// 仅扩展被占用时保留原主包名并在后缀追加团队标识。
    static func extensionCandidates(
        originalExtension: String,
        originalMain: String,
        newMain: String,
        teamIdentifier: String
    ) -> [String] {
        let tag = teamTag(from: teamIdentifier)
        let hash = shortHash(originalExtension + "|" + teamIdentifier)
        let mainChanged = originalMain.caseInsensitiveCompare(newMain) != .orderedSame
        if mainChanged {
            let mapped: String
            let prefix = originalMain + "."
            if originalExtension.lowercased().hasPrefix(prefix.lowercased()) {
                mapped = newMain + originalExtension.dropFirst(originalMain.count)
            } else if !originalExtension.isEmpty {
                mapped = newMain + "." + originalExtension
            } else {
                mapped = newMain + ".extension"
            }
            return uniqueCapped([mapped, "\(mapped).\(hash)"])
        }
        return uniqueCapped([
            originalExtension,
            originalExtension + ".GTGo",
            originalExtension + ".GTGo.\(tag)",
            originalExtension + ".GTGo.\(hash)"
        ])
    }

    private static func uniqueCapped(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let cleaned = capped(item)
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted { result.append(cleaned) }
        }
        return result
    }

    private static func capped(_ identifier: String) -> String {
        guard identifier.count > maxBundleIDLength else { return identifier }
        let hash = shortHash(identifier)
        var prefix = String(identifier.prefix(maxBundleIDLength - hash.count - 1))
        while prefix.hasSuffix(".") || prefix.hasSuffix("-") {
            prefix.removeLast()
        }
        return prefix + "." + hash
    }

    struct ExtensionEntry: Sendable {
        let infoPlistURL: URL
        let bundleIdentifier: String
    }

    static func extensionEntries(inAppAt appURL: URL) -> [ExtensionEntry] {
        let pluginsURL = appURL.appendingPathComponent("PlugIns", isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(at: pluginsURL,
                                                                         includingPropertiesForKeys: nil,
                                                                         options: [.skipsHiddenFiles]) else {
            return []
        }
        return contents
            .filter { $0.pathExtension.lowercased() == "appex" }
            .compactMap { extURL in
                let infoURL = extURL.appendingPathComponent("Info.plist")
                guard let data = try? Data(contentsOf: infoURL),
                      let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                      let bundleID = plist["CFBundleIdentifier"] as? String,
                      !bundleID.isEmpty else { return nil }
                return ExtensionEntry(infoPlistURL: infoURL, bundleIdentifier: bundleID)
            }
            .sorted { $0.bundleIdentifier.localizedCaseInsensitiveCompare($1.bundleIdentifier) == .orderedAscending }
    }

    static func readBundleIdentifier(fromInfoPlistAt url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty else { return nil }
        return bundleID
    }

    /// 读取并写回 Info.plist，保留原 plist 格式（XML / 二进制）。
    static func updateBundleIdentifier(infoPlistURL: URL, to newIdentifier: String) throws {
        let data = try Data(contentsOf: infoPlistURL)
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw BundleIDRewriteError.invalidInfoPlist(infoPlistURL.lastPathComponent)
        }
        if let current = plist["CFBundleIdentifier"] as? String,
           current.caseInsensitiveCompare(newIdentifier) == .orderedSame {
            return
        }
        plist["CFBundleIdentifier"] = newIdentifier
        let updated = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try updated.write(to: infoPlistURL, options: .atomic)
    }
}
