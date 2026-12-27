import Foundation
import idevice
#if !targetEnvironment(simulator)
import Darwin
#endif

/// 通过本机回环 lockdownd（62078）→ CoreDeviceProxy → RSD 访问设备服务：
/// 应用列表、卸载、AFC 上传与安装，不依赖第三方 VPN。
enum SideloadDeviceEngine {
    private static let queue = DispatchQueue(label: "com.ddh.gtgo.sideload.device", qos: .userInitiated)

    struct InstalledAppsSnapshot: Sendable {
        let apps: [InstalledDeviceApp]
        /// 包含系统应用在内的全部已安装 Bundle ID（小写），用于排除系统应用的数据容器。
        let allBundleIdentifiers: Set<String>
    }

    static func fetchInstalledApps(pairingPath: String) async throws -> [InstalledDeviceApp] {
        try await fetchInstalledAppsSnapshot(pairingPath: pairingPath).apps
    }

    static func fetchInstalledAppsSnapshot(pairingPath: String) async throws -> InstalledAppsSnapshot {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        return try await run(pairingPath: pairingPath) { adapter, handshake in
            var client: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &client), "连接安装服务")
            guard let client else { throw SideloadDeviceError.serviceFailed("连接安装服务", "未返回客户端") }
            defer { installation_proxy_client_free(client) }

            var outResult: UnsafeMutableRawPointer?
            var outLen: Int = 0
            try check(installation_proxy_get_apps(client, nil, nil, 0, &outResult, &outLen), "读取已安装应用")
            guard let result = outResult, outLen > 0 else {
                return InstalledAppsSnapshot(apps: [], allBundleIdentifiers: [])
            }
            let items = result.assumingMemoryBound(to: plist_t?.self)
            defer { idevice_plist_array_free(items, UInt(outLen)) }

            var apps: [InstalledDeviceApp] = []
            var allBundleIDs = Set<String>()
            for index in 0..<outLen {
                guard let app = items[index] else { continue }
                guard let bundleID = plistString(app, "CFBundleIdentifier"), !bundleID.isEmpty else { continue }
                allBundleIDs.insert(bundleID.lowercased())
                let applicationType = plistString(app, "ApplicationType") ?? "User"
                guard applicationType == "User" else { continue }
                let name = plistString(app, "CFBundleDisplayName")
                    ?? plistString(app, "CFBundleName")
                    ?? bundleID
                let shortVersion = plistString(app, "CFBundleShortVersionString") ?? ""
                let build = plistString(app, "CFBundleVersion") ?? shortVersion
                let signer = plistString(app, "SignerIdentity")
                let channel = detectChannel(app: app, signer: signer)
                let owner = appleIDString(plist_dict_get_item(app, "iTunesMetadata")) ?? appleIDString(app)
                let storeFront = storeFrontString(plist_dict_get_item(app, "iTunesMetadata")) ?? storeFrontString(app)
                let teamID = teamIdentifier(app: app)
                let staticUsage = plistUInt64(app, "StaticDiskUsage") ?? 0
                let dynamicUsage = plistUInt64(app, "DynamicDiskUsage") ?? 0
                let totalUsage = staticUsage + dynamicUsage
                apps.append(InstalledDeviceApp(
                    bundleIdentifier: bundleID,
                    name: name,
                    version: build,
                    shortVersion: shortVersion,
                    path: plistString(app, "Path") ?? "",
                    container: plistString(app, "Container") ?? "",
                    applicationType: applicationType,
                    channel: channel,
                    signerIdentity: signer,
                    teamIdentifier: teamID,
                    installDate: plistDate(app, "InstallDate"),
                    lastUsedDate: plistDate(app, "LastUsedDate"),
                    usageBytes: totalUsage > 0 ? Int64(totalUsage) : nil,
                    ownerAppleID: owner,
                    storeFront: storeFront
                ))
            }
            return InstalledAppsSnapshot(
                apps: apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
                allBundleIdentifiers: allBundleIDs
            )
        }
        #endif
    }

    static func fetchUDID(pairingPath: String) async throws -> String {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        return try await run(pairingPath: pairingPath) { adapter, handshake in
            var client: OpaquePointer?
            try check(lockdownd_connect_rsd(adapter, handshake, &client), "连接设备信息")
            guard let client else { throw SideloadDeviceError.serviceFailed("连接设备信息", "未返回客户端") }
            defer { lockdownd_client_free(client) }

            var output: plist_t?
            try check(lockdownd_get_value(client, "UniqueDeviceID", nil, &output), "读取设备 UDID")
            guard let output else { throw SideloadDeviceError.serviceFailed("读取设备 UDID", "结果为空") }
            defer { plist_free(output) }
            guard let value = plistStringValue(output), !value.isEmpty else {
                throw SideloadDeviceError.serviceFailed("读取设备 UDID", "结果无效")
            }
            return value
        }
        #endif
    }

    /// 通过 misagent 仅安装/更新描述文件（对应 SideStore Refresh，不重签也不重装应用）。
    static func installProvisioningProfiles(_ profiles: [Data],
                                            pairingPath: String,
                                            progress: (@Sendable (String) -> Void)? = nil) async throws {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        guard !profiles.isEmpty else { return }
        try await run(pairingPath: pairingPath) { adapter, handshake in
            var client: OpaquePointer?
            try check(misagent_connect_rsd(adapter, handshake, &client), "连接描述文件服务")
            guard let client else { throw SideloadDeviceError.serviceFailed("连接描述文件服务", "未返回客户端") }
            defer { misagent_client_free(client) }
            for (index, data) in profiles.enumerated() {
                progress?("正在更新描述文件 \(index + 1)/\(profiles.count)…")
                try data.withUnsafeBytes { raw in
                    let base = raw.bindMemory(to: UInt8.self).baseAddress
                    try check(misagent_install(client, base, data.count), "安装描述文件")
                }
            }
        }
        #endif
    }

    static func uninstall(bundleID: String, pairingPath: String) async throws {
        try await uninstall(bundleIDs: [bundleID], pairingPath: pairingPath)
    }

    static func uninstall(bundleIDs: [String], pairingPath: String,
                          progress: (@Sendable (String) -> Void)? = nil) async throws {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        guard !bundleIDs.isEmpty else { return }
        try await run(pairingPath: pairingPath) { adapter, handshake in
            var client: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &client), "连接安装服务")
            guard let client else { throw SideloadDeviceError.serviceFailed("连接安装服务", "未返回客户端") }
            defer { installation_proxy_client_free(client) }
            for (index, bundleID) in bundleIDs.enumerated() {
                progress?("正在卸载 \(index + 1)/\(bundleIDs.count)…")
                try bundleID.withCString { pointer in
                    try check(installation_proxy_uninstall(client, pointer, nil), "卸载应用")
                }
            }
        }
        #endif
    }

    static func install(appBundleURL: URL,
                        bundleID: String,
                        pairingPath: String,
                        progress: (@Sendable (String) -> Void)? = nil) async throws {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        try await run(pairingPath: pairingPath) { adapter, handshake in
            let appName = appBundleURL.lastPathComponent
            let remoteRoot = "/PublicStaging/\(appName)"
            try uploadAppBundle(appBundleURL: appBundleURL,
                                remoteRoot: remoteRoot,
                                adapter: adapter,
                                handshake: handshake,
                                progress: progress)
            try installStagedApp(remoteRoot: remoteRoot,
                                 bundleID: bundleID,
                                 adapter: adapter,
                                 handshake: handshake,
                                 progress: progress)
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    private static var cachedTunnel: (path: String, tunnel: DirectDeviceTunnel)?
    private static var tunnelCloseWork: DispatchWorkItem?

    private struct BundleEntry {
        let relative: String
        let isDirectory: Bool
        let size: Int64
    }

    private static func bundleEntries(root: URL) throws -> [BundleEntry] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            throw SideloadDeviceError.serviceFailed("读取安装包", "无法枚举应用包")
        }
        let rootPath = root.standardizedFileURL.path
        var entries: [BundleEntry] = []
        while let url = enumerator.nextObject() as? URL {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            let relative = String(path.dropFirst(rootPath.count + 1))
            let isDir = (try? url.standardizedFileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let size: Int64
            if isDir {
                size = 0
            } else {
                let attrs = try? fm.attributesOfItem(atPath: path)
                size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            }
            entries.append(BundleEntry(relative: relative, isDirectory: isDir, size: size))
        }
        return entries.sorted { lhs, rhs in
            let lc = lhs.relative.split(separator: "/").count
            let rc = rhs.relative.split(separator: "/").count
            if lc != rc { return lc < rc }
            return lhs.relative < rhs.relative
        }
    }

    private final class UploadState: @unchecked Sendable {
        let lock = NSLock()
        let totalBytes: Int64
        let progress: (@Sendable (String) -> Void)?
        var uploadedBytes: Int64 = 0
        var lastPercent = -1
        var firstError: Error?

        init(totalBytes: Int64, progress: (@Sendable (String) -> Void)?) {
            self.totalBytes = max(1, totalBytes)
            self.progress = progress
        }

        func add(_ bytes: Int64) {
            lock.lock()
            uploadedBytes += bytes
            let percent = Int(min(100, max(0, Double(uploadedBytes) * 100 / Double(totalBytes))))
            lastPercent = percent
            let uploadedMB = Double(uploadedBytes) / 1_048_576
            let totalMB = Double(totalBytes) / 1_048_576
            lock.unlock()
            let text = String(format: "正在上传安装包… %d%%（%.1f / %.1f MB）", percent, uploadedMB, totalMB)
            progress?(text)
        }

        func record(_ error: Error) {
            lock.lock()
            if firstError == nil { firstError = error }
            lock.unlock()
        }

        var shouldStop: Bool {
            lock.lock()
            defer { lock.unlock() }
            return firstError != nil
        }

        func takeError() -> Error? {
            lock.lock()
            defer { lock.unlock() }
            return firstError
        }
    }

    private static func uploadAppBundle(appBundleURL: URL,
                                        remoteRoot: String,
                                        adapter: OpaquePointer,
                                        handshake: OpaquePointer,
                                        progress: (@Sendable (String) -> Void)?) throws {
        let entries = try bundleEntries(root: appBundleURL)
        let files = entries.filter { !$0.isDirectory }
        let totalBytes = files.reduce(Int64(0)) { $0 + $1.size }
        let totalMB = Double(max(1, totalBytes)) / 1_048_576
        progress?("正在准备安装包…")
        progress?(String(format: "正在上传安装包… 0%%（0.0 / %.1f MB）", totalMB))

        // 与 siboot 一致：单条 AFC 连接顺序上传，减少同时多流写入的变量；
        // 安装/续签流程内隧道与心跳持久复用（见 acquireTunnel），不会再反复重启心跳。
        var client: OpaquePointer?
        try check(afc_client_connect_rsd(adapter, handshake, &client), "连接文件服务")
        guard let client else { throw SideloadDeviceError.serviceFailed("连接文件服务", "未返回客户端") }
        defer { afc_client_free(client) }

        _ = remoteRoot.withCString { afc_remove_path_and_contents(client, $0) }.map { idevice_error_free($0) }
        _ = "PublicStaging".withCString { afc_make_directory(client, $0) }.map { idevice_error_free($0) }
        _ = remoteRoot.withCString { afc_make_directory(client, $0) }.map { idevice_error_free($0) }
        for entry in entries where entry.isDirectory {
            let remotePath = "\(remoteRoot)/\(entry.relative)"
            _ = remotePath.withCString { afc_make_directory(client, $0) }.map { idevice_error_free($0) }
        }

        let state = UploadState(totalBytes: totalBytes, progress: progress)
        for entry in files {
            let localURL = appBundleURL.appendingPathComponent(entry.relative)
            let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
            let remotePath = "\(remoteRoot)/\(entry.relative)"
            try uploadFile(client: client, remotePath: remotePath, data: data) { sent in
                state.add(sent)
            }
        }

        // 与 SideInstaller/siboot 一致：安装前逐文件确认大小，避免不完整 bundle 被静默安装。
        for entry in files {
            let remotePath = "\(remoteRoot)/\(entry.relative)"
            let remoteSize = try remoteFileSize(client: client, remotePath: remotePath)
            guard remoteSize == entry.size else {
                throw SideloadDeviceError.serviceFailed("上传安装包", "文件校验不一致：\(entry.relative)（设备 \(remoteSize)/\(entry.size) 字节）")
            }
        }
    }

    private static func uploadFile(client: OpaquePointer,
                                   remotePath: String,
                                   data: Data,
                                   onChunk: (Int64) -> Void) throws {
        var fileHandle: OpaquePointer?
        try remotePath.withCString { pointer in
            // AfcWrOnly = 3，与 SideInstaller/siboot 一致。
            try check(afc_file_open(client, pointer, AfcFopenMode(rawValue: 3), &fileHandle), "打开安装文件")
        }
        guard let fileHandle else { throw SideloadDeviceError.serviceFailed("打开安装文件", "未返回文件句柄") }
        defer { _ = afc_file_close(fileHandle) }

        let chunkSize = 1024 * 1024
        try data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let count = min(chunkSize, raw.count - offset)
                try check(afc_file_write(fileHandle, base + offset, count), "上传安装包")
                offset += count
                onChunk(Int64(count))
            }
        }
    }

    private static func remoteFileSize(client: OpaquePointer, remotePath: String) throws -> Int64 {
        var info = AfcFileInfo()
        try remotePath.withCString { pointer in
            try check(afc_get_file_info(client, pointer, &info), "校验安装文件")
        }
        defer { afc_file_info_free(&info) }
        return Int64(info.size)
    }

    private static func installStagedApp(remoteRoot: String,
                                         bundleID: String,
                                         adapter: OpaquePointer,
                                         handshake: OpaquePointer,
                                         progress: (@Sendable (String) -> Void)?) throws {
        var client: OpaquePointer?
        try check(installation_proxy_connect_rsd(adapter, handshake, &client), "连接安装服务")
        guard let client else { throw SideloadDeviceError.serviceFailed("连接安装服务", "未返回客户端") }
        defer { installation_proxy_client_free(client) }

        let options = plist_new_dict()
        if let options, let value = plist_new_string("Developer") {
            plist_dict_set_item(options, "PackageType", value)
        }
        defer { if let options { plist_free(options) } }

        progress?("正在安装应用…")
        let box = InstallProgressBox { percent in
            progress?("正在安装应用… \(min(100, max(0, percent)))%")
        }
        let context = Unmanaged.passUnretained(box).toOpaque()
        do {
            try remoteRoot.withCString { pointer in
                try withExtendedLifetime(box) {
                    try check(installation_proxy_install_with_callback(client, pointer, options,
                                                                       installProgressCallback, context),
                              "安装应用")
                }
            }
        } catch let error as SideloadDeviceError {
            let text = error.localizedDescription.lowercased()
            if text.contains("maximum number of installed apps") || text.contains("maximum number of apps for free development profiles") {
                throw SideloadUserError("该设备已安装 3 个免费账号签名的应用，请先删除一个后重试。")
            }
            if text.contains("0xe8008015") || text.contains("provisioning") {
                throw SideloadUserError("设备拒绝了描述文件，请确认设备已注册到描述文件并重试。")
            }
            throw error
        }

        // 安装成功后清理 staging 残留。
        var afc: OpaquePointer?
        if afc_client_connect_rsd(adapter, handshake, &afc) == nil, let afc {
            _ = remoteRoot.withCString { afc_remove_path_and_contents(afc, $0) }.map { idevice_error_free($0) }
            afc_client_free(afc)
        }
    }

    private static func openTunnel(pairingPath: String) throws -> DirectDeviceTunnel {
        guard FileManager.default.fileExists(atPath: pairingPath) else {
            throw SideloadDeviceError.pairingMissing
        }
        guard NetworkStatus.hasWiFiAddress || LocalLoopback.hasUsableInterface else {
            throw SideloadDeviceError.pairedHostUnavailable
        }
        do {
            return try DirectDeviceTunnel.open(pairingPath: pairingPath,
                                               label: "GTGoSideload",
                                               timeout: 300)
        } catch let error as DeviceLinkError {
            throw SideloadDeviceError.serviceFailed("建立本机直连", error.localizedDescription)
        } catch {
            throw SideloadDeviceError.serviceFailed("建立本机直连", error.localizedDescription)
        }
    }

    private static func run<T: Sendable>(pairingPath: String,
                                         _ body: @escaping (OpaquePointer, OpaquePointer) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let tunnel = try acquireTunnel(pairingPath: pairingPath)
                    tunnelCloseWork?.cancel()
                    tunnelCloseWork = nil
                    do {
                        let result = try body(tunnel.adapter, tunnel.handshake)
                        scheduleTunnelClose()
                        continuation.resume(returning: result)
                    } catch {
                        // 当前连接可能已失效；清理缓存，下一次操作重新建立隧道与心跳。
                        tunnelCloseWork?.cancel()
                        tunnelCloseWork = nil
                        cachedTunnel?.tunnel.close()
                        cachedTunnel = nil
                        continuation.resume(throwing: error)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func acquireTunnel(pairingPath: String) throws -> DirectDeviceTunnel {
        if let cached = cachedTunnel, cached.path == pairingPath {
            return cached.tunnel
        }
        tunnelCloseWork?.cancel()
        tunnelCloseWork = nil
        cachedTunnel?.tunnel.close()
        cachedTunnel = nil
        let tunnel = try openTunnel(pairingPath: pairingPath)
        cachedTunnel = (pairingPath, tunnel)
        return tunnel
    }

    private static func scheduleTunnelClose() {
        tunnelCloseWork?.cancel()
        let work = DispatchWorkItem {
            cachedTunnel?.tunnel.close()
            cachedTunnel = nil
            tunnelCloseWork = nil
        }
        tunnelCloseWork = work
        // 保留 180 秒以覆盖签名/等待弹窗等间隔，避免反复重建隧道与心跳导致系统关闭连接。
        queue.asyncAfter(deadline: .now() + 180, execute: work)
    }

    /// 安装/续签流程结束后释放持久隧道（下次需要时自动重连）。
    static func closeCachedTunnel() {
        #if !targetEnvironment(simulator)
        queue.async {
            tunnelCloseWork?.cancel()
            tunnelCloseWork = nil
            cachedTunnel?.tunnel.close()
            cachedTunnel = nil
        }
        #endif
    }

    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {
        guard let error else { return }
        let message = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? "code \(error.pointee.code)"
        idevice_error_free(error)
        throw SideloadDeviceError.serviceFailed(operation, message)
    }

    private static func plistString(_ plist: plist_t?, _ key: String) -> String? {
        guard let plist, let child = plist_dict_get_item(plist, key) else { return nil }
        return plistStringValue(child)
    }

    private static func plistStringValue(_ node: plist_t?) -> String? {
        guard let node else { return nil }
        var value: UnsafeMutablePointer<CChar>?
        plist_get_string_val(node, &value)
        guard let value else { return nil }
        defer { free(value) }
        return String(cString: value)
    }

    private static func plistUInt64(_ plist: plist_t?, _ key: String) -> UInt64? {
        guard let plist, let child = plist_dict_get_item(plist, key) else { return nil }
        var value: UInt64 = 0
        plist_get_uint_val(child, &value)
        return value
    }

    private static func plistBoolValue(_ node: plist_t?) -> Bool? {
        guard let node else { return nil }
        var value: UInt8 = 0
        plist_get_bool_val(node, &value)
        return value != 0
    }

    private static func plistDate(_ plist: plist_t?, _ key: String) -> Date? {
        guard let plist, let child = plist_dict_get_item(plist, key) else { return nil }
        var seconds: Int64 = 0
        plist_get_unix_date_val(child, &seconds)
        guard seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// 从安装服务返回的 Entitlements 中读取签名团队（application-identifier 前缀或 team-identifier）。
    private static func teamIdentifier(app: plist_t?) -> String? {
        guard let app,
              let entitlements = plist_dict_get_item(app, "Entitlements") else { return nil }
        if let team = plistString(entitlements, "com.apple.developer.team-identifier"),
           !team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return team.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let appID = plistString(entitlements, "application-identifier"),
           let dot = appID.firstIndex(of: ".") {
            let prefix = String(appID[..<dot])
            if prefix.count == 10,
               prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
               prefix == prefix.uppercased() {
                return prefix
            }
        }
        return nil
    }

    private static func appleIDString(_ metadata: plist_t?) -> String? {
        guard let metadata else { return nil }
        let emailKeys = ["appleId", "AppleID", "appleID", "ownerAppleID", "accountName", "AccountName", "email", "accountEmail", "accountEmailAddress"]
        let dsidKeys = ["DSPersonID", "dsPersonId", "DSID", "dsid", "ApplicationDSID", "PurchaserDSID", "DownloaderDSID", "purchaserDSID", "applicationDSID", "downloaderDSID"]
        var nodes: [plist_t] = [metadata]
        for containerKey in ["com.apple.iTunesStore.downloadInfo", "AccountInfo", "accountInfo", "downloadInfo", "DownloadInfo"] {
            if let child = plist_dict_get_item(metadata, containerKey) {
                nodes.append(child)
                for nestedKey in ["AccountInfo", "accountInfo", "account", "Account"] {
                    if let nested = plist_dict_get_item(child, nestedKey) {
                        nodes.append(nested)
                    }
                }
            }
        }
        for node in nodes {
            for key in emailKeys {
                if let value = plistString(node, key)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty, value != "0", value.count <= 254 {
                    return value
                }
            }
        }
        for node in nodes {
            for key in dsidKeys {
                if let value = plistString(node, key)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty, value != "0", value.count <= 32 {
                    return value
                }
            }
        }
        return nil
    }

    private static func storeFrontString(_ metadata: plist_t?) -> String? {
        guard let metadata else { return nil }
        let keys = ["storeFront", "storefront", "StoreFront", "storeFrontIdentifier", "storefrontId", "storefrontIdentifier"]
        for key in keys {
            if let value = plistString(metadata, key)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty, value != "0", value.count <= 64 {
                return value
            }
        }
        for childKey in ["iTunesMetadata", "downloadInfo", "AccountInfo", "accountInfo"] {
            if let child = plist_dict_get_item(metadata, childKey),
               let value = storeFrontString(child) {
                return value
            }
        }
        return nil
    }

    /// 依据安装描述文件校验、签名身份与 iTunesMetadata 区分侧载/企业/商店应用。
    private static func detectChannel(app: plist_t?, signer: String?) -> InstalledAppChannel {
        let profileNode = plist_dict_get_item(app, "ProfileValidated")
        let hasProfile = profileNode != nil
        let profileValidated = profileNode.flatMap { plistBoolValue($0) } ?? hasProfile
        let hasITunes = plist_dict_get_item(app, "iTunesMetadata") != nil
        let signerText = (signer ?? "").lowercased()
        let entitlements: plist_t? = plist_dict_get_item(app, "Entitlements")
        let getTaskAllow: Bool? = entitlements.flatMap { entry in
            plist_dict_get_item(entry, "get-task-allow").flatMap(plistBoolValue)
        }
        let enterpriseSigner = signerText.contains("enterprise")
            || signerText.contains("iphone distribution")
            || signerText.contains("provisionsalldevices")
        let developmentSigner = getTaskAllow == true
            || signerText.contains("iphone developer")
            || signerText.contains("apple development")
            || signerText.contains("development")
            || signerText.contains("developer")
        if developmentSigner { return .sideload }
        if enterpriseSigner { return .enterprise }
        if profileValidated || hasProfile { return .enterprise }
        if hasITunes || signerText.contains("apple iphone os application signing")
            || signerText.contains("apple iphone os application store") {
            return .appStore
        }
        return .appStore
    }
    #else
    private static func plistString(_ plist: plist_t?, _ key: String) -> String? { nil }
    private static func plistStringValue(_ node: plist_t?) -> String? { nil }
    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {}
    static func closeCachedTunnel() {}
    #endif
}


#if !targetEnvironment(simulator)
private final class InstallProgressBox: @unchecked Sendable {
    let onProgress: @Sendable (Int) -> Void
    init(_ onProgress: @escaping @Sendable (Int) -> Void) {
        self.onProgress = onProgress
    }
}

private let installProgressCallback: @convention(c) (UInt64, UnsafeMutableRawPointer?) -> Void = { progress, context in
    guard let context else { return }
    let box = Unmanaged<InstallProgressBox>.fromOpaque(context).takeUnretainedValue()
    box.onProgress(Int(progress))
}
#endif
