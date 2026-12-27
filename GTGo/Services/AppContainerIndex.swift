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

/// 共享的应用容器索引：LaunchServices 数据库与已扫描的安装应用共用，
/// 只在真正打开容器目录或需要安装应用信息时加载一次。
final class AppContainerIndex: @unchecked Sendable {
    static let shared = AppContainerIndex()

    private let condition = NSCondition()
    private var preparing = false
    private var prepared = false
    private var containers: [String: AppContainerMetadata] = [:]
    private var groupFolders: [String: String] = [:]
    private var displayNames: [String: String] = [:]
    private var bundlePaths: [String: String] = [:]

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

    /// 合并已扫描的安装应用，供「浏览文件」直接复用名称与图标路径。
    func register(apps: [InstalledDeviceApp]) {
        guard !apps.isEmpty else { return }
        condition.lock()
        for app in apps {
            let key = app.bundleIdentifier
            guard !key.isEmpty else { continue }
            if let name = nonEmpty(app.name) { displayNames[key] = name }
            if let iconPath = nonEmpty(app.iconPath) {
                if var existing = containers[Self.normalized(app.container)] {
                    existing = AppContainerMetadata(displayName: existing.displayName ?? displayNames[key],
                                                    identifier: existing.identifier ?? key,
                                                    bundleIdentifier: existing.bundleIdentifier ?? key,
                                                    groupIdentifier: existing.groupIdentifier,
                                                    iconPath: iconPath,
                                                    bundlePath: existing.bundlePath ?? nonEmpty(app.path))
                    containers[Self.normalized(app.container)] = existing
                } else if !app.container.isEmpty {
                    containers[Self.normalized(app.container)] = AppContainerMetadata(
                        displayName: displayNames[key],
                        identifier: key,
                        bundleIdentifier: key,
                        groupIdentifier: nil,
                        iconPath: iconPath,
                        bundlePath: nonEmpty(app.path),
                        usageBytes: app.usageBytes
                    )
                }
            }
            if !app.container.isEmpty {
                let path = Self.normalized(app.container)
                let existing = containers[path]
                containers[path] = AppContainerMetadata(
                    displayName: existing?.displayName ?? displayNames[key],
                    identifier: existing?.identifier ?? key,
                    bundleIdentifier: existing?.bundleIdentifier ?? key,
                    groupIdentifier: existing?.groupIdentifier,
                    iconPath: existing?.iconPath ?? nonEmpty(app.iconPath),
                    bundlePath: existing?.bundlePath ?? nonEmpty(app.path),
                    usageBytes: app.usageBytes ?? existing?.usageBytes
                )
            }
            if !app.path.isEmpty {
                bundlePaths[key] = app.path
            }
        }
        condition.broadcast()
        condition.unlock()
    }

    func ensurePrepared() {
        condition.lock()
        while preparing { condition.wait() }
        if prepared {
            condition.unlock()
            return
        }
        preparing = true
        condition.unlock()

        let built = Self.buildFromLaunchServices()

        condition.lock()
        for (path, groupID) in built.groups {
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
        for (bundleID, path) in built.bundlePaths {
            bundlePaths[bundleID] = path
        }
        for (bundleID, name) in built.names {
            displayNames[bundleID] = name
        }
        for path in built.paths {
            let normalized = Self.normalized(path)
            if let groupID = groupFolders[normalized] {
                let existing = containers[normalized]
                containers[normalized] = AppContainerMetadata(
                    displayName: existing?.displayName ?? groupID,
                    identifier: existing?.identifier ?? groupID,
                    bundleIdentifier: existing?.bundleIdentifier,
                    groupIdentifier: groupID,
                    iconPath: existing?.iconPath,
                    bundlePath: existing?.bundlePath,
                    usageBytes: existing?.usageBytes
                )
                continue
            }
            guard let bundleID = built.bundleByPath[normalized] ?? wq_bundle_id_for_container(normalized),
                  !bundleID.isEmpty else { continue }
            let existing = containers[normalized]
            let name = existing?.displayName ?? displayNames[bundleID] ?? nonEmpty(wq_display_name(bundleID)) ?? bundleID
            let bundlePath = existing?.bundlePath ?? bundlePaths[bundleID] ?? nonEmpty(wq_bundle_path_for_id(bundleID))
            containers[normalized] = AppContainerMetadata(
                displayName: name,
                identifier: existing?.identifier ?? bundleID,
                bundleIdentifier: existing?.bundleIdentifier ?? bundleID,
                groupIdentifier: existing?.groupIdentifier,
                iconPath: existing?.iconPath,
                bundlePath: bundlePath,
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

    /// 供安装应用扫描复用：已解析的数据/应用包容器与名称，不再重复扫容器元数据。
    func snapshot() -> (containers: [String: AppContainerMetadata], bundlePaths: [String: String]) {
        condition.lock()
        defer { condition.unlock() }
        return (containers, bundlePaths)
    }

    private static func buildFromLaunchServices() -> (paths: Set<String>,
                                                        groups: [String: String],
                                                        bundleByPath: [String: String],
                                                        bundlePaths: [String: String],
                                                        names: [String: String]) {
        if !wq_display_names_loaded() { wq_load_display_names() }
        var paths = Set<String>()
        var groups: [String: String] = [:]
        var bundleByPath: [String: String] = [:]
        var bundlePaths: [String: String] = [:]
        var names: [String: String] = [:]

        for (rawPath, groupID) in wq_ls_group_folders() {
            let path = normalized(rawPath)
            guard !path.isEmpty else { continue }
            groups[path] = groupID
            paths.insert(path)
        }
        if let containerPaths = wq_ls_container_paths(nil) as? [String] {
            for rawPath in containerPaths {
                let path = normalized(rawPath)
                paths.insert(path)
                if let bundleID = wq_bundle_id_for_container(path), !bundleID.isEmpty {
                    bundleByPath[path] = bundleID
                    if names[bundleID] == nil, let name = nonEmpty(wq_display_name(bundleID)) {
                        names[bundleID] = name
                    }
                    if bundlePaths[bundleID] == nil, let bundlePath = nonEmpty(wq_bundle_path_for_id(bundleID)) {
                        bundlePaths[bundleID] = bundlePath
                    }
                }
            }
        }
        for rawPath in wq_ls_bundle_containers() as? [String] ?? [] {
            let path = normalized(rawPath)
            paths.insert(path)
            if let bundleID = wq_bundle_id_for_container(path), !bundleID.isEmpty {
                bundleByPath[path] = bundleID
                if names[bundleID] == nil, let name = nonEmpty(wq_display_name(bundleID)) {
                    names[bundleID] = name
                }
                if bundlePaths[bundleID] == nil, let bundlePath = nonEmpty(wq_bundle_path_for_id(bundleID)) {
                    bundlePaths[bundleID] = bundlePath
                }
            }
        }

        // 旧系统拿不到 LaunchServices 数据时，只扫描一次容器元数据。
        if paths.isEmpty {
            for entry in SandboxEscape.shared().dataContainers() {
                guard let rawPath = entry["path"], !rawPath.isEmpty,
                      let bundleID = entry["bundleID"], !bundleID.isEmpty else { continue }
                let path = normalized(rawPath)
                paths.insert(path)
                bundleByPath[path] = bundleID
                if names[bundleID] == nil, let name = nonEmpty(wq_display_name(bundleID)) {
                    names[bundleID] = name
                }
            }
        }
        return (paths, groups, bundleByPath, bundlePaths, names)
    }
}

private func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else { return nil }
    return trimmed
}
