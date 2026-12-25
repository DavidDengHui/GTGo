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
                    installDate: plistDate(app, "InstallDate"),
                    lastUsedDate: plistDate(app, "LastUsedDate"),
                    usageBytes: totalUsage > 0 ? Int64(totalUsage) : nil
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

    static func uninstall(bundleID: String, pairingPath: String) async throws {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        try await run(pairingPath: pairingPath) { adapter, handshake in
            var client: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &client), "连接安装服务")
            guard let client else { throw SideloadDeviceError.serviceFailed("连接安装服务", "未返回客户端") }
            defer { installation_proxy_client_free(client) }
            try bundleID.withCString { pointer in
                try check(installation_proxy_uninstall(client, pointer, nil), "卸载应用")
            }
        }
        #endif
    }

    static func install(ipaURL: URL, bundleID: String, pairingPath: String) async throws {
        #if targetEnvironment(simulator)
        throw SideloadDeviceError.simulatorUnsupported
        #else
        try await run(pairingPath: pairingPath) { adapter, handshake in
            try uploadIPA(adapter: adapter, handshake: handshake, ipaURL: ipaURL, bundleID: bundleID)
            try installUploadedIPA(adapter: adapter, handshake: handshake, bundleID: bundleID)
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    private static func uploadIPA(adapter: OpaquePointer, handshake: OpaquePointer,
                                  ipaURL: URL, bundleID: String) throws {
        var client: OpaquePointer?
        try check(afc_client_connect_rsd(adapter, handshake, &client), "连接文件服务")
        guard let client else { throw SideloadDeviceError.serviceFailed("连接文件服务", "未返回客户端") }
        defer { afc_client_free(client) }

        let bundleDir = "PublicStaging/\(bundleID)"
        let remotePath = "\(bundleDir)/app.ipa"

        if let error = afc_remove_path_and_contents(client, bundleDir) {
            idevice_error_free(error)
        }
        _ = afc_make_directory(client, "PublicStaging").map { idevice_error_free($0) }
        _ = afc_make_directory(client, bundleDir).map { idevice_error_free($0) }

        var fileHandle: OpaquePointer?
        try remotePath.withCString { pointer in
            try check(afc_file_open(client, pointer, AfcFopenMode(rawValue: 4), &fileHandle), "打开安装包")
        }
        guard let fileHandle else { throw SideloadDeviceError.serviceFailed("打开安装包", "未返回文件句柄") }
        defer { afc_file_close(fileHandle) }

        let localHandle = try FileHandle(forReadingFrom: ipaURL)
        defer { try? localHandle.close() }
        // 使用较小分块并通过 DirectDeviceTunnel 的加长超时（300s）上传，避免大文件单次 AFC 写入超时。
        while true {
            let chunk = try localHandle.read(upToCount: 128 * 1024) ?? Data()
            if chunk.isEmpty { break }
            try chunk.withUnsafeBytes { buffer in
                guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
                try check(afc_file_write(fileHandle, base, chunk.count), "上传安装包")
            }
        }
    }

    private static func installUploadedIPA(adapter: OpaquePointer, handshake: OpaquePointer,
                                           bundleID: String) throws {
        var client: OpaquePointer?
        try check(installation_proxy_connect_rsd(adapter, handshake, &client), "连接安装服务")
        guard let client else { throw SideloadDeviceError.serviceFailed("连接安装服务", "未返回客户端") }
        defer { installation_proxy_client_free(client) }

        let path = "PublicStaging/\(bundleID)/app.ipa"
        try path.withCString { pointer in
            try check(installation_proxy_install(client, pointer, nil), "安装应用")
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
                    let tunnel = try openTunnel(pairingPath: pairingPath)
                    defer { tunnel.close() }
                    continuation.resume(returning: try body(tunnel.adapter, tunnel.handshake))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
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

    /// 依据安装描述文件校验、签名身份与 iTunesMetadata 区分侧载/企业/商店应用。
    private static func detectChannel(app: plist_t?, signer: String?) -> InstalledAppChannel {
        let hasProfile = plist_dict_get_item(app, "ProfileValidated") != nil
        let hasITunes = plist_dict_get_item(app, "iTunesMetadata") != nil
        let signerText = (signer ?? "").lowercased()
        let entitlements: plist_t? = plist_dict_get_item(app, "Entitlements")
        let getTaskAllow: Bool? = entitlements.flatMap { entry in
            plist_dict_get_item(entry, "get-task-allow").flatMap(plistBoolValue)
        }

        if hasITunes || signerText.contains("apple iphone os application signing")
            || signerText.contains("apple iphone os application store") {
            return .appStore
        }
        if hasProfile {
            let development = getTaskAllow == true
                || signerText.contains("iphone developer")
                || signerText.contains("apple development")
                || signerText.contains("development")
            return development ? .sideload : .enterprise
        }
        return .appStore
    }
    #else
    private static func plistString(_ plist: plist_t?, _ key: String) -> String? { nil }
    private static func plistStringValue(_ node: plist_t?) -> String? { nil }
    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {}
    #endif
}
