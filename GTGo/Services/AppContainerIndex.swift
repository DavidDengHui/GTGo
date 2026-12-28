import Foundation

struct AppContainerMetadata: Hashable, Sendable {
    let displayName: String?
    let identifier: String?
    let bundleIdentifier: String?
    let groupIdentifier: String?
    let iconPath: String?
    let bundlePath: String?
    var usageBytes: Int64? = nil
}

/// 共享的应用容器索引：移植 WQ Files 的容器标签/名称逻辑。
/// 容器管理器映射一次建立，名称在解析具体目录条目时按需读取，并供文件浏览与安装应用扫描共用。
final class AppContainerIndex: @unchecked Sendable {
    static let shared = AppContainerIndex()

    private let condition = NSCondition()
    private var preparing = false
    private var prepared = false
    private var containers: [String: AppContainerMetadata] = [:]
    private var groupFolders: [String: String] = [:]
    private var goodNames: [String: String] = [:]
    private var resolvedNames: [String: String?] = [:]
    private var resolvedBundles: Set<String> = []
    private var usageByBundle: [String: Int64] = [:]
    private var bundleIDByLower: [String: String] = [:]
    private var knownAppBundleIDs: Set<String> = []

    private static let containerParents: Set<String> = [
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
        "/private/var/mobile/Containers/Data/InternalDaemon",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/private/var/containers/Bundle/Application",
        "/private/var/containers/Shared/SystemGroup",
        "/private/var/containers/Data/System"
    ]

    private init() {}

    static func isContainerParent(_ path: String) -> Bool {
        containerParents.contains(normalized(path))
    }

    static func normalized(_ raw: String) -> String {
        var path = (raw as NSString).standardizingPath
        if path.hasPrefix("/var/") { path = "/private" + path }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// 合并已扫描的安装应用名称与体积（不读取磁盘）。
    func register(apps: [InstalledDeviceApp]) {
        guard !apps.isEmpty else { return }
        condition.lock()
        for app in apps {
            let bid = app.bundleIdentifier
            guard !bid.isEmpty else { continue }
            bundleIDByLower[bid.lowercased()] = bid
            knownAppBundleIDs.insert(bid.lowercased())
            if let name = goodName(app.name, for: bid) {
                goodNames[bid] = name
                resolvedNames[bid.lowercased()] = name
            }
            if let bytes = app.usageBytes { usageByBundle[bid.lowercased()] = bytes }
            guard !app.container.isEmpty else { continue }
            let path = Self.normalized(app.container)
            let existing = containers[path]
            let name = goodName(existing?.displayName, for: bid) ?? goodNames[bid]
            containers[path] = AppContainerMetadata(
                displayName: name,
                identifier: existing?.identifier ?? bid,
                bundleIdentifier: existing?.bundleIdentifier ?? bid,
                groupIdentifier: existing?.groupIdentifier,
                iconPath: nonEmpty(app.iconPath) ?? existing?.iconPath,
                bundlePath: nonEmpty(app.path) ?? existing?.bundlePath,
                usageBytes: app.usageBytes ?? existing?.usageBytes
            )
        }
        condition.broadcast()
        condition.unlock()
    }

    /// 只建立快速的容器管理器映射；名称在解析具体目录条目时按需读取。
    func ensurePrepared() {
        condition.lock()
        while preparing { condition.wait() }
        if prepared {
            condition.unlock()
            return
        }
        preparing = true
        condition.unlock()

        var manager: [String: String] = [:]
        if let raw = wq_container_manager_labels() as? [String: String] {
            for (path, bundleID) in raw where !bundleID.isEmpty {
                manager[Self.normalized(path)] = bundleID
            }
        }
        var groups: [String: String] = [:]
        for (rawPath, groupID) in wq_ls_group_folders() {
            let path = Self.normalized(rawPath)
            if !path.isEmpty, !groupID.isEmpty { groups[path] = groupID }
        }

        condition.lock()
        for (path, bid) in manager {
            bundleIDByLower[bid.lowercased()] = bid
            if path.hasPrefix("/private/var/mobile/Containers/Data/Application/")
                || path.hasPrefix("/private/var/containers/Bundle/Application/") {
                knownAppBundleIDs.insert(bid.lowercased())
            }
            let existing = containers[path]
            let name = goodName(existing?.displayName, for: bid) ?? goodNames[bid]
            containers[path] = AppContainerMetadata(
                displayName: name,
                identifier: existing?.identifier ?? bid,
                bundleIdentifier: existing?.bundleIdentifier ?? bid,
                groupIdentifier: existing?.groupIdentifier,
                iconPath: existing?.iconPath,
                bundlePath: existing?.bundlePath,
                usageBytes: existing?.usageBytes ?? usageByBundle[bid.lowercased()]
            )
        }
        for (path, groupID) in groups {
            groupFolders[path] = groupID
            let existing = containers[path]
            containers[path] = AppContainerMetadata(
                displayName: existing?.displayName ?? groupID,
                identifier: existing?.identifier ?? groupID,
                bundleIdentifier: existing?.bundleIdentifier,
                groupIdentifier: groupID,
                iconPath: existing?.iconPath,
                bundlePath: existing?.bundlePath,
                usageBytes: existing?.usageBytes
            )
        }
        prepared = true
        preparing = false
        condition.broadcast()
        condition.unlock()
    }

    func metadata(forContainerPath rawPath: String) -> AppContainerMetadata? {
        let key = Self.normalized(rawPath)
        condition.lock()
        defer { condition.unlock() }
        return containers[key]
    }

    /// 为主目录中的具体条目解析标准应用名/Bundle ID（在后台线程调用）。
    func resolveMetadata(forContainerPath rawPath: String) -> AppContainerMetadata? {
        let key = Self.normalized(rawPath)
        condition.lock()
        let existing = containers[key]
        let cachedGroup = groupFolders[key]
        let knownName = existing?.bundleIdentifier.flatMap { goodNames[$0] }
        condition.unlock()

        if let existing, existing.displayName != nil,
           let bid = existing.bundleIdentifier,
           resolvedBundles.contains(bid.lowercased()) || goodName(existing.displayName, for: bid) != nil {
            return existing
        }
        let isGroup = cachedGroup != nil
            || key.hasPrefix("/private/var/mobile/Containers/Shared/AppGroup/")
            || key.hasPrefix("/private/var/containers/Shared/SystemGroup/")
        let needsLabel = isGroup ? (cachedGroup == nil) : (existing?.bundleIdentifier == nil)
        let label = needsLabel ? wq_container_label(key) : nil
        let groupID: String? = isGroup
            ? (cachedGroup ?? nonEmpty(label) ?? nonEmpty(wq_group_id_for_container(key)) ?? existing?.groupIdentifier)
            : nil
        var bundleID: String? = groupID != nil
            ? nil
            : (nonEmpty(existing?.bundleIdentifier) ?? nonEmpty(label) ?? nonEmpty(wq_bundle_id_for_container(key)))
        var groupFallbackName: String?
        if let groupID {
            condition.lock()
            let map = bundleIDByLower
            let knownApps = knownAppBundleIDs
            condition.unlock()
            let target = Self.resolveGroupTarget(groupID: groupID, map: map, knownApps: knownApps)
            bundleID = target.bundleID
            groupFallbackName = target.name
        }
        let isExtensionContainer = key.hasPrefix("/private/var/mobile/Containers/Data/PluginKitPlugin/")
        var iconBundleID = bundleID
        if isExtensionContainer, let extensionID = bundleID {
            condition.lock()
            let knownApps = knownAppBundleIDs
            condition.unlock()
            if let parent = Self.associatedParentBundleID(forExtension: extensionID, knownApps: knownApps) {
                iconBundleID = parent
            }
        }
        let identifier = groupID ?? bundleID ?? existing?.identifier ?? nonEmpty(label)
        var resolvedName: String? = nil
        if let groupID {
            if let bundleID {
                let fallback = knownName ?? goodName(existing?.displayName, for: bundleID) ?? groupFallbackName
                resolvedName = Self.displayName(for: bundleID, fallback: fallback)
                if resolvedName == bundleID, let groupFallbackName {
                    resolvedName = groupFallbackName
                }
            } else {
                resolvedName = groupFallbackName ?? Self.readableGroupName(groupID) ?? groupID
            }
        } else if let bundleID {
            resolvedName = Self.displayName(for: bundleID, fallback: knownName ?? goodName(existing?.displayName, for: bundleID))
            if resolvedName == bundleID, key.hasPrefix("/private/var/mobile/Containers/Data/InternalDaemon/") {
                resolvedName = Self.readableServiceName(bundleID)
            }
        } else {
            resolvedName = existing?.displayName
        }
        let name = resolvedName

        let updated = AppContainerMetadata(
            displayName: name,
            identifier: identifier,
            bundleIdentifier: iconBundleID,
            groupIdentifier: groupID ?? existing?.groupIdentifier,
            iconPath: existing?.iconPath,
            bundlePath: existing?.bundlePath,
            usageBytes: existing?.usageBytes ?? (bundleID ?? iconBundleID).flatMap { usageByBundle[$0.lowercased()] }
        )
        condition.lock()
        containers[key] = updated
        if let bundleID {
            resolvedBundles.insert(bundleID.lowercased())
            if let good = goodName(name, for: bundleID) {
                goodNames[bundleID] = good
                resolvedNames[bundleID.lowercased()] = good
            }
        }
        if let iconBundleID, iconBundleID.caseInsensitiveCompare(bundleID ?? "") != .orderedSame {
            resolvedBundles.insert(iconBundleID.lowercased())
        }
        condition.unlock()
        return updated
    }

    private static func displayName(for bundleID: String, fallback: String? = nil) -> String {
        let key = bundleID.lowercased()
        if let resolved = AppContainerIndex.shared.cachedResolvedName(for: key) {
            if let name = resolved, goodName(name, for: bundleID) != nil { return name }
        }
        if let fromSystem = wq_container_display_name(bundleID), goodName(fromSystem, for: bundleID) != nil {
            AppContainerIndex.shared.storeResolvedName(fromSystem, for: key)
            return fromSystem
        }
        if let fallback, goodName(fallback, for: bundleID) != nil {
            AppContainerIndex.shared.storeResolvedName(fallback, for: key)
            return fallback
        }
        AppContainerIndex.shared.storeResolvedName(nil, for: key)
        return bundleID
    }

    private func cachedResolvedName(for key: String) -> String?? {
        condition.lock()
        defer { condition.unlock() }
        return resolvedNames[key]
    }

    private func storeResolvedName(_ name: String?, for key: String) {
        condition.lock()
        if resolvedNames[key] == nil { resolvedNames[key] = name }
        condition.unlock()
    }

    private static let knownGroupTargets: [(prefix: String, bundleID: String, fallback: String?)] = [
        ("com.apple.photolibraryd", "com.apple.mobileslideshow", "照片"),
        ("com.apple.tv", "com.apple.tv", "TV"),
        ("tvappservices", "com.apple.tv", "TV")
    ]

    private static func associatedBundleID(forGroupID groupID: String,
                                           map: [String: String],
                                           knownApps: Set<String> = []) -> String? {
        let trimmed = strippedGroupIdentifier(groupID)
        let parts = trimmed.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return nil }
        var count = parts.count
        while count >= 2 {
            let candidate = parts.prefix(count).joined(separator: ".")
            if candidate.caseInsensitiveCompare("com.apple") == .orderedSame { break }
            if let match = map[candidate.lowercased()] {
                if let path = wq_bundle_path_for_id(match), path.lowercased().hasSuffix(".appex"),
                   let parent = associatedParentBundleID(forExtension: match, knownApps: knownApps) {
                    return parent
                }
                return match
            }
            if knownApps.contains(candidate.lowercased()) {
                return map[candidate.lowercased()] ?? candidate
            }
            if let path = wq_bundle_path_for_id(candidate), path.lowercased().hasSuffix(".app") {
                return candidate
            }
            count -= 1
        }
        return nil
    }

    private static func resolveGroupTarget(groupID: String,
                                           map: [String: String],
                                           knownApps: Set<String>) -> (bundleID: String?, name: String?) {
        if let mapped = associatedBundleID(forGroupID: groupID, map: map, knownApps: knownApps) {
            return (mapped, nil)
        }
        let trimmed = strippedGroupIdentifier(groupID).lowercased()
        for entry in knownGroupTargets {
            let prefix = entry.prefix.lowercased()
            if trimmed == prefix || trimmed.hasPrefix(prefix + ".") {
                return (entry.bundleID, entry.fallback)
            }
        }
        let parts = strippedGroupIdentifier(groupID).split(separator: ".").map(String.init)
        if parts.count >= 2 {
            var count = parts.count
            while count >= 2 {
                let candidate = parts.prefix(count).joined(separator: ".")
                if candidate.caseInsensitiveCompare("com.apple") == .orderedSame {
                    count -= 1
                    continue
                }
                if let path = wq_bundle_path_for_id(candidate), path.lowercased().hasSuffix(".app") {
                    return (candidate, nil)
                }
                if knownApps.contains(candidate.lowercased()) {
                    return (map[candidate.lowercased()] ?? candidate, nil)
                }
                count -= 1
            }
            count = parts.count
            while count >= 2 {
                let candidate = parts.prefix(count).joined(separator: ".")
                if candidate.caseInsensitiveCompare("com.apple") == .orderedSame {
                    count -= 1
                    continue
                }
                if let name = wq_container_display_name(candidate), goodName(name, for: candidate) != nil {
                    return (candidate, name)
                }
                count -= 1
            }
        }
        return (nil, readableGroupName(groupID))
    }

    private static func associatedParentBundleID(forExtension bundleID: String,
                                                 knownApps: Set<String>) -> String? {
        var parts = bundleID.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return nil }
        while parts.count > 2 {
            parts.removeLast()
            let candidate = parts.joined(separator: ".")
            if candidate.caseInsensitiveCompare("com.apple") == .orderedSame { break }
            if let path = wq_bundle_path_for_id(candidate), path.lowercased().hasSuffix(".app") {
                return candidate
            }
            if knownApps.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return nil
    }

    private static func strippedGroupIdentifier(_ groupID: String) -> String {
        for prefix in ["group.", "systemgroup."] where groupID.hasPrefix(prefix) {
            return String(groupID.dropFirst(prefix.count))
        }
        return groupID
    }

    private static func readableGroupName(_ groupID: String) -> String? {
        var parts = strippedGroupIdentifier(groupID).split(separator: ".").map(String.init)
        while let first = parts.first, ["com", "org", "net", "apple"].contains(first.lowercased()) {
            parts.removeFirst()
        }
        let generic: Set<String> = ["private", "sharedcontainer", "container", "shared", "defaults",
                                    "group", "system", "stshare", "extension", "widget", "app"]
        while let last = parts.last, generic.contains(last.lowercased()) {
            parts.removeLast()
        }
        guard let raw = parts.last, raw.count > 2 else { return nil }
        if raw.first?.isUppercase == true { return raw }
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }

    private static func readableServiceName(_ bundleID: String) -> String {
        guard let last = bundleID.split(separator: ".").last.map(String.init), !last.isEmpty else { return bundleID }
        if last == last.lowercased() {
            return last.prefix(1).uppercased() + last.dropFirst()
        }
        return last
    }

    /// 供安装应用扫描复用：容器路径与名称，不再重复扫描元数据。
    func snapshot() -> (containers: [String: AppContainerMetadata], bundlePaths: [String: String]) {
        condition.lock()
        defer { condition.unlock() }
        var paths: [String: String] = [:]
        for (_, meta) in containers {
            if let bid = meta.bundleIdentifier, let path = meta.bundlePath, !path.isEmpty {
                paths[bid] = path
            }
        }
        return (containers, paths)
    }
}

private func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else { return nil }
    return trimmed
}

private func goodName(_ value: String?, for bundleID: String) -> String? {
    guard let name = nonEmpty(value) else { return nil }
    if name.caseInsensitiveCompare(bundleID) == .orderedSame { return nil }
    if name == "未知" { return nil }
    return name
}
