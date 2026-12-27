import Foundation

struct DeviceRootEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let path: String

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var subtitle: String { path }
}

struct DeviceContainerEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    let path: String
    let isExtension: Bool

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var subtitle: String {
        if bundleID.isEmpty { return isExtension ? "扩展容器" : "应用容器" }
        return isExtension ? "\(bundleID) · 扩展" : bundleID
    }
}

struct DeviceCacheItem: Identifiable, Sendable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    let containerPath: String
    let cachesURL: URL?
    let tmpURL: URL?
    let cachesBytes: Int64
    let tmpBytes: Int64
    let isExtension: Bool

    var bytes: Int64 { cachesBytes + tmpBytes }
    var containerURL: URL { URL(fileURLWithPath: containerPath, isDirectory: true) }
    var detail: String {
        var parts: [String] = []
        if cachesBytes > 0 { parts.append("缓存 \(Format.bytes(cachesBytes))") }
        if tmpBytes > 0 { parts.append("临时 \(Format.bytes(tmpBytes))") }
        return parts.joined(separator: " · ")
    }
}

struct DeviceCacheScanResult: Sendable {
    let items: [DeviceCacheItem]
    let scannedContainers: Int
    let failedContainers: Int
}

struct DeviceCacheCleanResult: Sendable {
    let freedBytes: Int64
    let removedItems: Int
    let failedDirectories: Int
}

struct DeviceScanProgress: Sendable, Equatable {
    let title: String
    let detail: String
    let completed: Int
    let total: Int

    var fraction: Double? {
        guard total > 0 else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }
}

enum DeviceStorageService {
    private static func report(_ progress: (@Sendable (DeviceScanProgress) -> Void)?,
                               title: String, detail: String, completed: Int, total: Int) {
        progress?(DeviceScanProgress(title: title, detail: detail, completed: completed, total: total))
        #if DEBUG
        if ProcessInfo.processInfo.environment["GT_DEVICE_DEMO_PROGRESS_DELAY"] == "1" {
            Thread.sleep(forTimeInterval: 0.8)
        }
        #endif
    }
    private static let appContainerParent = "/private/var/mobile/Containers/Data/Application"
    private static let extensionContainerParent = "/private/var/mobile/Containers/Data/PluginKitPlugin"
    private static let groupContainerParent = "/private/var/mobile/Containers/Shared/AppGroup"

    private static var ownBundleIDs: Set<String> {
        var ids = Set<String>(["com.ddh.gtgo", "com.ddh.gtgo.shareextension"])
        if let own = Bundle.main.bundleIdentifier?.lowercased() { ids.insert(own) }
        if let ext = Bundle.main.builtInPlugInsURL?.appendingPathComponent("GTGoShare.appex/Info.plist"),
           let data = try? Data(contentsOf: ext),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let bundleID = plist["CFBundleIdentifier"] as? String {
            ids.insert(bundleID.lowercased())
        }
        return ids
    }

    // MARK: - Root browser

    static func availableRoots(progress: (@Sendable (DeviceScanProgress) -> Void)? = nil) -> [DeviceRootEntry] {
        let progressTitle = "正在扫描整机根目录"
        #if DEBUG
        if let demo = debugFixtureBase() {
            let entries = [
                DeviceRootEntry(id: demo.appendingPathComponent("mobile").path,
                                title: "演示用户数据（mobile）", symbol: "house",
                                path: demo.appendingPathComponent("mobile").path),
                DeviceRootEntry(id: demo.appendingPathComponent("containers").path,
                                title: "演示应用容器（Containers）", symbol: "square.stack.3d.up",
                                path: demo.appendingPathComponent("containers").path)
            ]
            for (index, entry) in entries.enumerated() {
                report(progress, title: progressTitle,
                       detail: "正在探测 \(entry.title)（\(index + 1)/\(entries.count)）…",
                       completed: index, total: entries.count)
                report(progress, title: progressTitle,
                       detail: "已发现 \(entry.title)（\(index + 1)/\(entries.count)）",
                       completed: index + 1, total: entries.count)
            }
            return entries
        }
        #endif
        let sandbox = SandboxEscape.shared()
        let candidates: [(String, String, String)] = [
            ("用户数据（mobile）", "house", "/private/var/mobile"),
            ("应用与共享容器（Containers）", "square.stack.3d.up", "/private/var/mobile/Containers"),
            ("设备媒体（Media）", "photo.on.rectangle", "/private/var/mobile/Media"),
            ("系统与用户数据（Library）", "folder.badge.gearshape", "/private/var/mobile/Library"),
            ("应用包与系统容器", "shippingbox", "/private/var/containers")
        ]
        var result: [DeviceRootEntry] = []
        for (index, item) in candidates.enumerated() {
            let (title, symbol, path) = item
            report(progress, title: progressTitle,
                   detail: "正在探测 \(title)（\(index + 1)/\(candidates.count)）…",
                   completed: index, total: candidates.count)
            _ = sandbox.grantAccess(path)
            let fmList = (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
            let hotdogList = fmList || wq_hotdog_list_dir(path) != nil
            if hotdogList {
                result.append(DeviceRootEntry(id: path, title: title, symbol: symbol, path: path))
            }
            report(progress, title: progressTitle,
                   detail: "正在探测根目录（\(index + 1)/\(candidates.count)）…",
                   completed: index + 1, total: candidates.count)
        }
        return result
    }

    static func containerEntries(progress: (@Sendable (DeviceScanProgress) -> Void)? = nil) -> [DeviceContainerEntry] {
        let progressTitle = "正在识别应用容器"
        #if DEBUG
        if let demo = debugFixtureBase() {
            let apps = demo.appendingPathComponent("containers/Data/Application")
            let exts = demo.appendingPathComponent("containers/Data/PluginKitPlugin")
            let entries = [
                DeviceContainerEntry(id: apps.appendingPathComponent("DEMO-APP-2").path,
                                     name: "示例待办", bundleID: "com.example.todo",
                                     path: apps.appendingPathComponent("DEMO-APP-2").path, isExtension: false),
                DeviceContainerEntry(id: exts.appendingPathComponent("DEMO-EXT-1").path,
                                     name: "示例分享扩展", bundleID: "com.example.shareextension",
                                     path: exts.appendingPathComponent("DEMO-EXT-1").path, isExtension: true),
                DeviceContainerEntry(id: apps.appendingPathComponent("DEMO-APP-1").path,
                                     name: "示例笔记", bundleID: "com.example.notes",
                                     path: apps.appendingPathComponent("DEMO-APP-1").path, isExtension: false)
            ]
            for (index, entry) in entries.enumerated() {
                report(progress, title: progressTitle,
                       detail: "正在读取 \(entry.name)（\(index + 1)/\(entries.count)）…",
                       completed: index + 1, total: entries.count)
            }
            return entries
        }
        #endif
        let sandbox = SandboxEscape.shared()
        report(progress, title: progressTitle, detail: "正在读取应用名称数据库…", completed: 0, total: 0)
        wq_load_display_names()
        var idByPath: [String: String] = [:]
        let appContainers = sandbox.dataContainersWithProgress { done, total in
            report(progress, title: progressTitle,
                   detail: "正在识别应用容器 \(done)/\(total)…",
                   completed: Int(done), total: Int(total))
        }
        for entry in appContainers {
            if let path = entry["path"], let bundleID = entry["bundleID"] {
                idByPath[path] = bundleID
            }
        }
        let extContainers = sandbox.extensionDataContainersWithProgress { done, total in
            report(progress, title: progressTitle,
                   detail: "正在识别扩展容器 \(done)/\(total)…",
                   completed: Int(done), total: Int(total))
        }
        for entry in extContainers {
            if let path = entry["path"], let bundleID = entry["bundleID"] {
                idByPath[path] = bundleID
            }
        }
        let appPaths = containerPaths(in: appContainerParent)
        let extPaths = containerPaths(in: extensionContainerParent)
        let totalPaths = appPaths.count + extPaths.count
        report(progress, title: progressTitle,
               detail: "正在读取容器信息（0/\(totalPaths)）…",
               completed: 0, total: totalPaths)
        var result: [DeviceContainerEntry] = []
        var seen = Set<String>()
        var index = 0
        func append(paths: [String], isExtension: Bool) {
            for path in paths where !seen.contains(path) {
                seen.insert(path)
                let bundleID = idByPath[path] ?? wq_bundle_id_for_container(path) ?? ""
                let display = bundleID.isEmpty
                    ? "未知容器 · \(URL(fileURLWithPath: path).lastPathComponent.prefix(8))"
                    : (wq_display_name(bundleID) ?? bundleID)
                result.append(DeviceContainerEntry(id: path, name: display, bundleID: bundleID,
                                                  path: path, isExtension: isExtension))
                index += 1
                report(progress, title: progressTitle,
                       detail: "正在读取 \(display)（\(index)/\(totalPaths)）…",
                       completed: index, total: totalPaths)
            }
        }
        append(paths: appPaths, isExtension: false)
        append(paths: extPaths, isExtension: true)
        report(progress, title: progressTitle, detail: "应用容器识别完成", completed: totalPaths, total: totalPaths)
        return result.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order == .orderedSame { return lhs.bundleID < rhs.bundleID }
            return order == .orderedAscending
        }
    }

    static func groupEntries(progress: (@Sendable (DeviceScanProgress) -> Void)? = nil) -> [DeviceContainerEntry] {
        let progressTitle = "正在读取共享应用组"
        #if DEBUG
        if let demo = debugFixtureBase() {
            let path = demo.appendingPathComponent("containers/Shared/AppGroup/DEMO-GROUP-1").path
            report(progress, title: progressTitle, detail: "正在读取共享应用组（1/1）…", completed: 1, total: 1)
            return [DeviceContainerEntry(id: path, name: "group.com.example.demo",
                                         bundleID: "group.com.example.demo", path: path, isExtension: false)]
        }
        #endif
        let sandbox = SandboxEscape.shared()
        report(progress, title: progressTitle, detail: "正在读取应用组数据库…", completed: 0, total: 0)
        wq_load_display_names()
        let groupMap = wq_ls_group_folders()
        let paths = containerPaths(in: groupContainerParent)
        var result: [DeviceContainerEntry] = []
        for (index, path) in paths.enumerated() {
            report(progress, title: progressTitle,
                   detail: "正在读取共享应用组（\(index + 1)/\(paths.count)）…",
                   completed: index, total: paths.count)
            _ = sandbox.grantAccess(path)
            let folder = URL(fileURLWithPath: path).lastPathComponent
            let groupID = groupMap[path] ?? wq_group_id_for_container(path) ?? folder
            result.append(DeviceContainerEntry(id: path, name: groupID, bundleID: groupID,
                                              path: path, isExtension: false))
            report(progress, title: progressTitle,
                   detail: "已读取共享应用组（\(index + 1)/\(paths.count)）",
                   completed: index + 1, total: paths.count)
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func containerPaths(in parent: String) -> [String] {
        var paths = Set<String>()
        let fm = FileManager.default
        _ = SandboxEscape.shared().grantAccess(parent)
        if let names = try? fm.contentsOfDirectory(atPath: parent) {
            for name in names where !name.hasPrefix(".") {
                paths.insert(parent + "/" + name)
            }
        }
        if let listed = wq_hotdog_list_dir(parent) {
            for path in listed where !URL(fileURLWithPath: path).lastPathComponent.hasPrefix(".") {
                paths.insert(path)
            }
        }
        return Array(paths)
    }

    // MARK: - Cache scan / clean

    static func scanCaches(progress: (@Sendable (DeviceScanProgress) -> Void)? = nil) -> DeviceCacheScanResult {
        let progressTitle = "正在扫描全部应用缓存"
        #if DEBUG
        if let demo = debugFixtureBase() {
            return debugScanCaches(demo, progress: progress)
        }
        #endif
        let sandbox = SandboxEscape.shared()
        let fm = FileManager.default
        report(progress, title: progressTitle, detail: "正在获取应用与扩展容器列表…", completed: 0, total: 0)
        let appPaths = containerPaths(in: appContainerParent)
        let extPaths = containerPaths(in: extensionContainerParent)
        let targets: [(path: String, isExtension: Bool)] =
            appPaths.map { ($0, false) } + extPaths.map { ($0, true) }
        let totalTargets = targets.count
        report(progress, title: progressTitle,
               detail: "共发现 \(totalTargets) 个容器，准备读取应用名称…",
               completed: 0, total: totalTargets)
        if !wq_display_names_loaded() {
            report(progress, title: progressTitle, detail: "正在读取应用名称数据库…",
                   completed: 0, total: totalTargets)
            wq_load_display_names()
        }
        let ownIDs = ownBundleIDs
        let ownHome = normalizedContainerPath(NSHomeDirectory())
        var items: [DeviceCacheItem] = []
        var scanned = 0
        var failed = 0
        for (index, target) in targets.enumerated() {
            let path = target.path
            if normalizedContainerPath(path) == ownHome {
                report(progress, title: progressTitle,
                       detail: "已跳过 GT Go 自身容器（\(index + 1)/\(totalTargets)）",
                       completed: index + 1, total: totalTargets)
                continue
            }
            _ = sandbox.grantAccess(path)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                report(progress, title: progressTitle,
                       detail: "已检查 \(index + 1)/\(totalTargets) 个容器",
                       completed: index + 1, total: totalTargets)
                continue
            }
            scanned += 1
            let containerURL = URL(fileURLWithPath: path, isDirectory: true)
            let cachesURL = containerURL.appendingPathComponent("Library/Caches", isDirectory: true)
            let tmpURL = containerURL.appendingPathComponent("tmp", isDirectory: true)
            var cacheComplete: ObjCBool = true
            var tmpComplete: ObjCBool = true
            let cacheBytes = Int64(gt_measure_directory(cachesURL.path, &cacheComplete))
            let tmpBytes = Int64(gt_measure_directory(tmpURL.path, &tmpComplete))
            if !cacheComplete.boolValue || !tmpComplete.boolValue { failed += 1 }
            if cacheBytes + tmpBytes < 64 * 1024 {
                report(progress, title: progressTitle,
                       detail: "已检查 \(index + 1)/\(totalTargets) 个容器，发现 \(items.count) 个可清理应用",
                       completed: index + 1, total: totalTargets)
                continue
            }
            let bundleID = wq_bundle_id_for_container(path) ?? ""
            if !bundleID.isEmpty, ownIDs.contains(bundleID.lowercased()) {
                report(progress, title: progressTitle,
                       detail: "已跳过 GT Go 自身缓存（\(index + 1)/\(totalTargets)）",
                       completed: index + 1, total: totalTargets)
                continue
            }
            let name: String
            if bundleID.isEmpty {
                name = "未知应用 · \(containerURL.lastPathComponent.prefix(8))"
            } else {
                name = wq_display_name(bundleID) ?? bundleID
            }
            items.append(DeviceCacheItem(
                id: path,
                name: name,
                bundleID: bundleID,
                containerPath: path,
                cachesURL: cacheBytes > 0 ? cachesURL : nil,
                tmpURL: tmpBytes > 0 ? tmpURL : nil,
                cachesBytes: cacheBytes,
                tmpBytes: tmpBytes,
                isExtension: target.isExtension
            ))
            report(progress, title: progressTitle,
                   detail: "已检查 \(index + 1)/\(totalTargets) 个容器，发现 \(items.count) 个可清理应用",
                   completed: index + 1, total: totalTargets)
        }
        items.sort {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        report(progress, title: progressTitle,
               detail: "扫描完成，共发现 \(items.count) 个可清理应用",
               completed: totalTargets, total: totalTargets)
        return DeviceCacheScanResult(items: items, scannedContainers: scanned, failedContainers: failed)
    }

    private static func normalizedContainerPath(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if standardized.hasPrefix("/var/") { return "/private" + standardized }
        return standardized
    }

    static func canBrowseDirectory(_ path: String) -> Bool {
        let normalized = normalizedContainerPath(path)
        if normalized == groupContainerParent {
            if wq_list(path, nil) != nil { return true }
            if !wq_display_names_loaded() { wq_load_display_names() }
            if !wq_ls_group_folders().isEmpty { return true }
            let children = (wq_ls_container_paths(nil) ?? []).filter {
                normalizedContainerPath(($0 as NSString).deletingLastPathComponent) == normalized
            }
            return !children.isEmpty
        }
        _ = SandboxEscape.shared().grantAccess(path)
        return wq_list(path, nil) != nil
    }

    static func cleanCaches(items: [DeviceCacheItem]) -> DeviceCacheCleanResult {
        let sandbox = SandboxEscape.shared()
        let fm = FileManager.default
        var freed: Int64 = 0
        var removed = 0
        var failedDirs = 0
        for item in items {
            _ = sandbox.grantAccess(item.containerPath)
            for url in [item.cachesURL, item.tmpURL].compactMap({ $0 }) {
                _ = sandbox.grantAccess(url.path)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let childCount = (try? fm.contentsOfDirectory(atPath: url.path).count) ?? 0
                var complete: ObjCBool = true
                let purged = Int64(gt_purge_directory(url.path, &complete))
                if !complete.boolValue { failedDirs += 1 }
                removed += childCount
                freed += purged
            }
        }
        return DeviceCacheCleanResult(freedBytes: freed, removedItems: removed, failedDirectories: failedDirs)
    }

    #if DEBUG
    private static let debugSeedLock = NSLock()
    private static var debugSeedDone = false

    private static func debugFixtureBase() -> URL? {
        guard ProcessInfo.processInfo.environment["GT_DEVICE_DEMO"] == "1" else { return nil }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("GTDeviceDemo", isDirectory: true)
        debugSeedLock.lock()
        defer { debugSeedLock.unlock() }
        if debugSeedDone { return base }
        debugSeedDone = true
        let reset = ProcessInfo.processInfo.environment["GT_DEVICE_DEMO_RESET"] == "1"
        let marker = base.appendingPathComponent(".seeded")
        if reset || !fm.fileExists(atPath: marker.path) {
            try? fm.removeItem(at: base)
            try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        }
        func touch(_ relative: String, _ text: String) {
            let url = base.appendingPathComponent(relative)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) { try? Data(text.utf8).write(to: url) }
        }
        touch("mobile/Documents/欢迎.txt", "欢迎使用整机文件浏览\n")
        touch("mobile/Documents/演示文件.txt", "GT Go 整机根目录演示\n")
        touch("mobile/Media/DCIM/示例照片说明.txt", "设备媒体目录演示\n")
        touch("containers/Data/Application/DEMO-APP-1/Documents/应用数据.txt", "示例笔记应用数据\n")
        touch("containers/Data/Application/DEMO-APP-2/Documents/待办.txt", "示例待办应用数据\n")
        touch("containers/Shared/AppGroup/DEMO-GROUP-1/shared.txt", "共享应用组示例文件\n")
        if !fm.fileExists(atPath: marker.path) {
            let caches: [(String, Int)] = [
                ("containers/Data/Application/DEMO-APP-1/Library/Caches/cache-a.bin", 512 * 1024),
                ("containers/Data/Application/DEMO-APP-1/tmp/temp-a.bin", 256 * 1024),
                ("containers/Data/Application/DEMO-APP-2/Library/Caches/cache-b.bin", 128 * 1024),
                ("containers/Data/PluginKitPlugin/DEMO-EXT-1/Library/Caches/ext.bin", 64 * 1024)
            ]
            for (relative, size) in caches {
                let url = base.appendingPathComponent(relative)
                try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(repeating: 0x5A, count: size).write(to: url)
            }
            try? Data("seeded".utf8).write(to: marker)
        }
        return base
    }

    private static func debugScanCaches(_ base: URL,
                                        progress: (@Sendable (DeviceScanProgress) -> Void)? = nil) -> DeviceCacheScanResult {
        let progressTitle = "正在扫描全部应用缓存"
        let apps = base.appendingPathComponent("containers/Data/Application")
        let exts = base.appendingPathComponent("containers/Data/PluginKitPlugin")
        let specs: [(String, String, URL, Bool)] = [
            ("示例笔记", "com.example.notes", apps.appendingPathComponent("DEMO-APP-1"), false),
            ("示例待办", "com.example.todo", apps.appendingPathComponent("DEMO-APP-2"), false),
            ("示例分享扩展", "com.example.shareextension", exts.appendingPathComponent("DEMO-EXT-1"), true)
        ]
        var items: [DeviceCacheItem] = []
        for (index, spec) in specs.enumerated() {
            let (name, bundleID, container, isExtension) = spec
            report(progress, title: progressTitle,
                   detail: "正在统计 \(name)（\(index + 1)/\(specs.count)）…",
                   completed: index, total: specs.count)
            let cachesURL = container.appendingPathComponent("Library/Caches", isDirectory: true)
            let tmpURL = container.appendingPathComponent("tmp", isDirectory: true)
            let caches = measure(cachesURL)
            let tmp = measure(tmpURL)
            if caches.bytes > 0 || tmp.bytes > 0 {
                items.append(DeviceCacheItem(
                    id: container.path, name: name, bundleID: bundleID,
                    containerPath: container.path,
                    cachesURL: caches.bytes > 0 ? cachesURL : nil,
                    tmpURL: tmp.bytes > 0 ? tmpURL : nil,
                    cachesBytes: caches.bytes, tmpBytes: tmp.bytes, isExtension: isExtension
                ))
            }
            report(progress, title: progressTitle,
                   detail: "已统计 \(index + 1)/\(specs.count) 个容器，发现 \(items.count) 个可清理应用",
                   completed: index + 1, total: specs.count)
        }
        items.sort { $0.bytes > $1.bytes }
        report(progress, title: progressTitle, detail: "扫描完成，共发现 \(items.count) 个可清理应用",
               completed: specs.count, total: specs.count)
        return DeviceCacheScanResult(items: items, scannedContainers: specs.count, failedContainers: 0)
    }
    #endif

    private static func measure(_ directory: URL) -> (bytes: Int64, items: Int, failed: Bool) {
        let fm = FileManager.default
        _ = SandboxEscape.shared().grantAccess(directory.path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir) else { return (0, 0, false) }
        guard isDir.boolValue else { return (0, 0, true) }
        var directoryError = false
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: keys,
                                             options: [], errorHandler: { _, _ in directoryError = true; return true }) else {
            return (0, 0, true)
        }
        var bytes: Int64 = 0
        var count = 0
        while let item = enumerator.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isDirectory != true {
                bytes += values?.gtAllocatedBytes ?? 0
                count += 1
            }
        }
        return (bytes, count, directoryError)
    }
}
