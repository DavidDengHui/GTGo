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

    /// 6 位大写字母/数字短码，用于 `.GTGoXXXXXX` 单节尾缀。
    static func shortCode(_ text: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let base = String(hash, radix: 36, uppercase: true)
        let padded = String(repeating: "0", count: max(0, 6 - base.count)) + base
        return String(padded.suffix(6))
    }

    /// 团队短标识：取 Team ID 的 6 位大写字母/数字，长度固定为 6。
    static func teamCode(from teamIdentifier: String) -> String {
        let cleaned = teamIdentifier.uppercased().unicodeScalars.filter {
            $0.isASCII && CharacterSet.alphanumerics.contains($0)
        }
        var text = String(String.UnicodeScalarView(cleaned))
        if text.isEmpty {
            text = shortCode("GTGo")
        }
        return String((text + "000000").prefix(6))
    }

    private static func suffixIdentifier(_ original: String, code: String) -> String {
        "\(original).GTGo\(code)"
    }

    /// 判断某个 Bundle ID 是否是本渠道为 original 生成的 `.GTGoXXXXXX` 包名。
    static func isGTGoSuffixed(_ bundleID: String, original: String) -> Bool {
        let lower = bundleID.lowercased()
        let prefix = (original + ".gtgo").lowercased()
        guard lower.hasPrefix(prefix) else { return false }
        let code = String(lower.dropFirst(prefix.count))
        return code.count == 6 && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// 给被占用的主 Bundle ID 生成候选包名（按优先级）。
    /// 尾缀固定为单节 `.GTGoXXXXXX`（GTGo + 6 位大写字母/数字），清晰且不冗长。
    static func mainCandidates(original: String, teamIdentifier: String) -> [String] {
        let team = teamCode(from: teamIdentifier)
        let codes = [
            team,
            shortCode(original + "|" + teamIdentifier + "|1"),
            shortCode(original + "|" + teamIdentifier + "|2"),
            shortCode(original + "|" + teamIdentifier + "|3")
        ]
        return uniqueCapped(codes.map { suffixIdentifier(original, code: $0) })
    }

    /// 「全新安装」需要与已安装版本并行共存时，生成不包含任何已安装 Bundle ID 的新候选。
    /// 同样保持单节 `.GTGoXXXXXX` 尾缀。
    static func freshMainCandidates(original: String, teamIdentifier: String, excluding: Set<String>) -> [String] {
        let excluded = Set(excluding.map { $0.lowercased() })
        var raw = mainCandidates(original: original, teamIdentifier: teamIdentifier)
        for index in 0...50 {
            raw.append(suffixIdentifier(original, code: shortCode(original + "|" + teamIdentifier + "|fresh|\(index)")))
        }
        return uniqueCapped(raw).filter { !excluded.contains($0.lowercased()) }
    }

    /// 扩展包名映射：主包名被替换时把扩展前缀同步为新主包名；
    /// 仅扩展被占用时保留原主包名并在后缀追加团队标识。
    static func extensionCandidates(
        originalExtension: String,
        originalMain: String,
        newMain: String,
        teamIdentifier: String
    ) -> [String] {
        let team = teamCode(from: teamIdentifier)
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
            return uniqueCapped([mapped, mapped + shortCode(mapped + "|" + teamIdentifier)])
        }
        return uniqueCapped([
            originalExtension,
            originalExtension + ".GTGo" + team,
            originalExtension + ".GTGo" + shortCode(originalExtension + "|" + teamIdentifier + "|1"),
            originalExtension + ".GTGo" + shortCode(originalExtension + "|" + teamIdentifier + "|2")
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
        let hash = shortCode(identifier)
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
