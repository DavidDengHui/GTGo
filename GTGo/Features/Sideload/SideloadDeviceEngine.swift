import Foundation
import idevice
#if !targetEnvironment(simulator)
import Darwin
#endif

/// 通过本地回环 RPPairing/RSD 访问设备服务：应用列表、卸载、AFC 上传与安装。
/// 6.x 固定使用 127.0.0.1 本机回环，不依赖外部 VPN。
enum SideloadDeviceEngine {
    private static let queue = DispatchQueue(label: "com.ddh.gtgo.sideload.device", qos: .userInitiated)

    static func fetchInstalledApps(pairingPath: String) async throws -> [InstalledDeviceApp] {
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
            try check(installation_proxy_get_apps(client, "User", nil, 0, &outResult, &outLen), "读取已安装应用")
            guard let result = outResult, outLen > 0 else { return [] }
            let items = result.assumingMemoryBound(to: plist_t?.self)
            defer { idevice_plist_array_free(items, UInt(outLen)) }

            var apps: [InstalledDeviceApp] = []
            for index in 0..<outLen {
                guard let app = items[index] else { continue }
                guard let bundleID = plistString(app, "CFBundleIdentifier"), !bundleID.isEmpty else { continue }
                let name = plistString(app, "CFBundleDisplayName")
                    ?? plistString(app, "CFBundleName")
                    ?? bundleID
                let shortVersion = plistString(app, "CFBundleShortVersionString") ?? ""
                let build = plistString(app, "CFBundleVersion") ?? shortVersion
                apps.append(InstalledDeviceApp(
                    bundleIdentifier: bundleID,
                    name: name,
                    version: build,
                    shortVersion: shortVersion,
                    path: plistString(app, "Path") ?? "",
                    container: plistString(app, "Container") ?? "",
                    applicationType: plistString(app, "ApplicationType") ?? "User"
                ))
            }
            return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
        while true {
            let chunk = try localHandle.read(upToCount: 1024 * 1024) ?? Data()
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

    private static func openTunnel(pairingPath: String) throws -> (adapter: OpaquePointer, handshake: OpaquePointer) {
        guard FileManager.default.fileExists(atPath: pairingPath) else {
            throw SideloadDeviceError.pairingMissing
        }
        guard NetworkStatus.hasWiFiAddress || LocalLoopback.hasUsableInterface else {
            throw SideloadDeviceError.pairedHostUnavailable
        }

        idevice_set_global_timeout(20)
        var pairing: OpaquePointer?
        try check(pairingPath.withCString { rp_pairing_file_read($0, &pairing) }, "读取配对记录")
        guard let pairing else { throw SideloadDeviceError.serviceFailed("读取配对记录", "未返回记录") }
        defer { rp_pairing_file_free(pairing) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(NetworkStatus.tunnelPort).bigEndian
        guard NetworkStatus.localHost.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw SideloadDeviceError.pairedHostUnavailable
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        let error = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                aurora_tunnel_create_rppairing_with_progress(
                    $0,
                    socklen_t(MemoryLayout<sockaddr_in>.size),
                    "GTGoSideload",
                    pairing,
                    nil,
                    nil,
                    &adapter,
                    &handshake,
                    { _, _ in }
                )
            }
        }
        if let error {
            try check(error, "建立本机回环")
        }
        guard let adapter, let handshake else {
            throw SideloadDeviceError.serviceFailed("建立本机回环", "未返回隧道")
        }
        if let data = try? PairingStore.serialize(pairing) {
            try? data.write(to: URL(fileURLWithPath: pairingPath), options: [.atomic, .completeFileProtection])
        }
        return (adapter, handshake)
    }

    private static func run<T: Sendable>(pairingPath: String,
                                         _ body: @escaping (OpaquePointer, OpaquePointer) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let tunnel = try openTunnel(pairingPath: pairingPath)
                    defer {
                        rsd_handshake_free(tunnel.handshake)
                        adapter_free(tunnel.adapter)
                    }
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
    #else
    private static func plistString(_ plist: plist_t?, _ key: String) -> String? { nil }
    private static func plistStringValue(_ node: plist_t?) -> String? { nil }
    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {}
    #endif
}
