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

enum DeviceStorageService {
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

    static func availableRoots() -> [DeviceRootEntry] {
        #if DEBUG
        if let demo = debugFixtureBase() {
            return [
                DeviceRootEntry(id: demo.appendingPathComponent("mobile").path,
                                title: "演示用户数据（mobile）", symbol: "house",
                                path: demo.appendingPathComponent("mobile").path),
                DeviceRootEntry(id: demo.appendingPathComponent("containers").path,
                                title: "演示应用容器（Containers）", symbol: "square.stack.3d.up",
                                path: demo.appendingPathComponent("containers").path)
            ]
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
        return candidates.compactMap { title, symbol, path in
            _ = sandbox.grantAccess(path)
            let fmList = (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
            let hotdogList = fmList || wq_hotdog_list_dir(path) != nil
            guard hotdogList else { return nil }
            return DeviceRootEntry(id: path, title: title, symbol: symbol, path: path)
        }
    }

    static func containerEntries() -> [DeviceContainerEntry] {
        #if DEBUG
        if let demo = debugFixtureBase() {
            let apps = demo.appendingPathComponent("containers/Data/Application")
            let exts = demo.appendingPathComponent("containers/Data/PluginKitPlugin")
            return [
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
        }
        #endif
        let sandbox = SandboxEscape.shared()
        wq_load_display_names()
        var idByPath: [String: String] = [:]
        for entry in sandbox.dataContainers() {
            if let path = entry["path"], let bundleID = entry["bundleID"] {
                idByPath[path] = bundleID
            }
        }
        for entry in sandbox.extensionDataContainers() {
            if let path = entry["path"], let bundleID = entry["bundleID"] {
                idByPath[path] = bundleID
            }
        }
        var result: [DeviceContainerEntry] = []
        var seen = Set<String>()
        func append(from parent: String, isExtension: Bool) {
            for path in containerPaths(in: parent) where !seen.contains(path) {
                seen.insert(path)
                let bundleID = idByPath[path] ?? wq_bundle_id_for_container(path) ?? ""
                let display = bundleID.isEmpty
                    ? "未知容器 · \(URL(fileURLWithPath: path).lastPathComponent.prefix(8))"
                    : (wq_display_name(bundleID) ?? bundleID)
                result.append(DeviceContainerEntry(id: path, name: display, bundleID: bundleID,
                                                  path: path, isExtension: isExtension))
            }
        }
        append(from: appContainerParent, isExtension: false)
        append(from: extensionContainerParent, isExtension: true)
        return result.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order == .orderedSame { return lhs.bundleID < rhs.bundleID }
            return order == .orderedAscending
        }
    }

    static func groupEntries() -> [DeviceContainerEntry] {
        #if DEBUG
        if let demo = debugFixtureBase() {
            let path = demo.appendingPathComponent("containers/Shared/AppGroup/DEMO-GROUP-1").path
            return [DeviceContainerEntry(id: path, name: "group.com.example.demo",
                                         bundleID: "group.com.example.demo", path: path, isExtension: false)]
        }
        #endif
        let sandbox = SandboxEscape.shared()
        wq_load_display_names()
        let groupMap = wq_ls_group_folders()
        var result: [DeviceContainerEntry] = []
        for path in containerPaths(in: groupContainerParent) {
            _ = sandbox.grantAccess(path)
            let folder = URL(fileURLWithPath: path).lastPathComponent
            let groupID = groupMap[path] ?? wq_group_id_for_container(path) ?? folder
            result.append(DeviceContainerEntry(id: path, name: groupID, bundleID: groupID,
                                              path: path, isExtension: false))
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

    static func scanCaches() -> DeviceCacheScanResult {
        #if DEBUG
        if let demo = debugFixtureBase() {
            return debugScanCaches(demo)
        }
        #endif
        let sandbox = SandboxEscape.shared()
        wq_load_display_names()
        var idByPath: [String: String] = [:]
        for entry in sandbox.dataContainers() {
            if let path = entry["path"], let bundleID = entry["bundleID"] { idByPath[path] = bundleID }
        }
        for entry in sandbox.extensionDataContainers() {
            if let path = entry["path"], let bundleID = entry["bundleID"] { idByPath[path] = bundleID }
        }
        let ownIDs = ownBundleIDs
        var items: [DeviceCacheItem] = []
        var scanned = 0
        var failed = 0
        func scan(parent: String, isExtension: Bool) {
            for path in containerPaths(in: parent) {
                let fm = FileManager.default
                _ = sandbox.grantAccess(path)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
                let bundleID = idByPath[path] ?? wq_bundle_id_for_container(path) ?? ""
                if !bundleID.isEmpty, ownIDs.contains(bundleID.lowercased()) { continue }
                scanned += 1
                let containerURL = URL(fileURLWithPath: path, isDirectory: true)
                let cachesURL = containerURL.appendingPathComponent("Library/Caches", isDirectory: true)
                let tmpURL = containerURL.appendingPathComponent("tmp", isDirectory: true)
                let cachesStats = measure(cachesURL)
                let tmpStats = measure(tmpURL)
                if cachesStats.failed || tmpStats.failed { failed += 1 }
                guard cachesStats.bytes > 0 || tmpStats.bytes > 0 else { continue }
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
                    cachesURL: cachesStats.bytes > 0 ? cachesURL : nil,
                    tmpURL: tmpStats.bytes > 0 ? tmpURL : nil,
                    cachesBytes: cachesStats.bytes,
                    tmpBytes: tmpStats.bytes,
                    isExtension: isExtension
                ))
            }
        }
        scan(parent: appContainerParent, isExtension: false)
        scan(parent: extensionContainerParent, isExtension: true)
        items.sort {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return DeviceCacheScanResult(items: items, scannedContainers: scanned, failedContainers: failed)
    }

    static func cleanCaches(items: [DeviceCacheItem]) -> DeviceCacheCleanResult {
        let sandbox = SandboxEscape.shared()
        let fm = FileManager.default
        var freed: Int64 = 0
        var removed = 0
        var failedDirs = 0
        for item in items {
            for url in [item.cachesURL, item.tmpURL].compactMap({ $0 }) {
                _ = sandbox.grantAccess(item.containerPath)
                _ = sandbox.grantAccess(url.path)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let before = measure(url)
                let children = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
                var hadError = false
                for name in children {
                    do {
                        try fm.removeItem(atPath: url.path + "/" + name)
                        removed += 1
                    } catch {
                        hadError = true
                    }
                }
                if hadError { failedDirs += 1 }
                let after = measure(url)
                freed += max(0, before.bytes - after.bytes)
                _ = sandbox.grantAccess(item.containerPath)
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

    private static func debugScanCaches(_ base: URL) -> DeviceCacheScanResult {
        let apps = base.appendingPathComponent("containers/Data/Application")
        let exts = base.appendingPathComponent("containers/Data/PluginKitPlugin")
        let specs: [(String, String, URL, Bool)] = [
            ("示例笔记", "com.example.notes", apps.appendingPathComponent("DEMO-APP-1"), false),
            ("示例待办", "com.example.todo", apps.appendingPathComponent("DEMO-APP-2"), false),
            ("示例分享扩展", "com.example.shareextension", exts.appendingPathComponent("DEMO-EXT-1"), true)
        ]
        var items: [DeviceCacheItem] = []
        for (name, bundleID, container, isExtension) in specs {
            let cachesURL = container.appendingPathComponent("Library/Caches", isDirectory: true)
            let tmpURL = container.appendingPathComponent("tmp", isDirectory: true)
            let caches = measure(cachesURL)
            let tmp = measure(tmpURL)
            guard caches.bytes > 0 || tmp.bytes > 0 else { continue }
            items.append(DeviceCacheItem(
                id: container.path, name: name, bundleID: bundleID,
                containerPath: container.path,
                cachesURL: caches.bytes > 0 ? cachesURL : nil,
                tmpURL: tmp.bytes > 0 ? tmpURL : nil,
                cachesBytes: caches.bytes, tmpBytes: tmp.bytes, isExtension: isExtension
            ))
        }
        items.sort { $0.bytes > $1.bytes }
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
