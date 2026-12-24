import Foundation
#if !targetEnvironment(simulator)
import Darwin
import idevice

/// idevice FFI 返回的错误详情（不包含配对密钥或证书内容）。
struct DeviceLinkFFIError: Error, Sendable {
    let code: Int32
    let subCode: Int32
    let message: String
}

enum DeviceLinkError: LocalizedError {
    case pairingMissing
    case classicPairingRequired
    case noLocalInterface
    case step(String, DeviceLinkFFIError)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .pairingMissing:
            return "请先导入经典配对文件或完成本机配对。"
        case .classicPairingRequired:
            return "当前配对文件只有 RPPairing 记录；免 VPN 直连需要经典配对文件（.mobiledevicepairing 或 .plist）。"
        case .noLocalInterface:
            return "本机直连需要连接 Wi-Fi 或开启个人热点。"
        case .step(let operation, let error):
            let message = error.message
            if message.contains("InvalidHostID") {
                return "配对记录未被本机信任，请重新导入经典配对文件。"
            }
            if message.contains("GetProhibited") {
                return "本机系统禁止直接生成经典配对，请导入电脑或侧载工具生成的经典配对文件。"
            }
            if message.contains("UserDeniedPairing") {
                return "已在设备上取消配对。"
            }
            if message.contains("PairingDialogResponsePending") {
                return "请在设备上确认信任并保持解锁。"
            }
            if message.contains("PasswordProtected") || message.contains("DeviceLocked") {
                return "设备已锁定，请解锁后重试。"
            }
            let lower = message.lowercased()
            if lower.contains("connection refused") {
                return "\(operation)失败：本机服务拒绝连接。"
            }
            if lower.contains("connection reset") {
                return "\(operation)失败：连接被复位。"
            }
            if lower.contains("timed out") || lower.contains("timeout") {
                return "\(operation)失败：操作超时。"
            }
            return "\(operation)失败（code \(error.code)/\(error.subCode)）"
        case .failed(let message):
            return message
        }
    }

    var diagnostic: String {
        switch self {
        case .step(let operation, let error):
            return "\(operation) code \(error.code), sub \(error.subCode)"
        case .pairingMissing, .classicPairingRequired, .noLocalInterface, .failed:
            return ""
        }
    }
}

enum DirectFFI {
    static func take(_ error: UnsafeMutablePointer<IdeviceFfiError>?, fallback: String) -> DeviceLinkFFIError? {
        guard let error else { return nil }
        let code = error.pointee.code
        let sub = error.pointee.sub_code
        let message = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(error)
        return DeviceLinkFFIError(code: code, subCode: sub, message: message)
    }

    static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {
        if let info = take(error, fallback: operation) {
            throw DeviceLinkError.step(operation, info)
        }
    }
}

/// 免 VPN 的经典 lockdown + CoreDeviceProxy 直连通道。
/// 不使用 RemotePairing 49152；所有服务端口均经本机回环（Wi-Fi/热点网卡源地址）连接。
final class DirectDeviceTunnel {
    let adapter: OpaquePointer
    let handshake: OpaquePointer
    let heartbeat: LockdownHeartbeat?
    let label: String
    private var closed = false

    fileprivate init(adapter: OpaquePointer, handshake: OpaquePointer,
                     heartbeat: LockdownHeartbeat?, label: String) {
        self.adapter = adapter
        self.handshake = handshake
        self.heartbeat = heartbeat
        self.label = label
    }

    deinit { close() }

    func close() {
        guard !closed else { return }
        closed = true
        rsd_handshake_free(handshake)
        adapter_free(adapter)
        LockdownHeartbeatCenter.shared.release(heartbeat)
    }

    static func open(pairingPath: String, label: String, timeout: UInt64 = 20) throws -> DirectDeviceTunnel {
        guard FileManager.default.fileExists(atPath: pairingPath) else {
            throw DeviceLinkError.pairingMissing
        }
        let kind = PairingStore.kind(at: pairingPath)
        guard kind.hasLockdown else {
            throw DeviceLinkError.classicPairingRequired
        }
        guard LocalLoopback.hasUsableInterface else {
            throw DeviceLinkError.noLocalInterface
        }
        idevice_set_global_timeout(timeout)

        var pairingFile: OpaquePointer?
        try pairingPath.withCString {
            try DirectFFI.check(idevice_pairing_file_read($0, &pairingFile), "读取经典配对记录")
        }
        guard let pairingFile else {
            throw DeviceLinkError.failed("经典配对记录为空。")
        }
        defer { idevice_pairing_file_free(pairingFile) }

        let lockFd = try openLoopback(port: NetworkStatus.lockdownPort, operation: "连接本机锁服务")
        let lockDevice = try makeIdevice(fd: lockFd, label: "\(label)-lockdown")
        var client: OpaquePointer?
        try DirectFFI.check(lockdownd_new(lockDevice, &client), "连接本机锁服务")
        guard let client else {
            throw DeviceLinkError.failed("本机锁服务未返回客户端。")
        }
        defer { lockdownd_client_free(client) }
        try DirectFFI.check(lockdownd_start_session(client, pairingFile), "启动本机锁服务会话")

        var heartbeatOwned = true
        let heartbeat = LockdownHeartbeatCenter.shared.acquire(key: pairingPath) {
            do {
                return try startHeartbeat(client: client, pairingFile: pairingFile, label: label)
            } catch {
                NSLog("[GT_DIRECT] heartbeat unavailable: %@", error.localizedDescription)
                return nil
            }
        }
        defer {
            if heartbeatOwned { LockdownHeartbeatCenter.shared.release(heartbeat) }
        }

        var servicePort: UInt16 = 0
        var serviceTLS = false
        try "com.apple.internal.devicecompute.CoreDeviceProxy".withCString { identifier in
            try DirectFFI.check(lockdownd_start_service(client, identifier, &servicePort, &serviceTLS),
                                "启动 CoreDeviceProxy 服务")
        }
        let proxyFd = try openLoopback(port: servicePort, operation: "连接 CoreDeviceProxy 服务")
        let proxyDevice = try makeIdevice(fd: proxyFd, label: "\(label)-proxy")
        if serviceTLS {
            do {
                try DirectFFI.check(idevice_start_session(proxyDevice, pairingFile, false),
                                    "建立 CoreDeviceProxy 加密会话")
            } catch {
                idevice_free(proxyDevice)
                throw error
            }
        }

        var proxy: OpaquePointer?
        try DirectFFI.check(core_device_proxy_new(proxyDevice, &proxy), "建立 CoreDeviceProxy 通道")
        guard let proxy else {
            throw DeviceLinkError.failed("CoreDeviceProxy 未返回通道。")
        }
        var proxyOwned = true
        defer { if proxyOwned { core_device_proxy_free(proxy) } }

        var rsdPort: UInt16 = 0
        try DirectFFI.check(core_device_proxy_get_server_rsd_port(proxy, &rsdPort),
                            "读取开发者服务端口")

        var adapter: OpaquePointer?
        proxyOwned = false
        try DirectFFI.check(core_device_proxy_create_tcp_adapter(proxy, &adapter),
                            "创建开发者服务适配器")
        guard let adapter else {
            throw DeviceLinkError.failed("CoreDeviceProxy 未返回适配器。")
        }
        var adapterOwned = true
        defer { if adapterOwned { adapter_free(adapter) } }

        var stream: OpaquePointer?
        try DirectFFI.check(adapter_connect(adapter, rsdPort, &stream), "连接开发者服务")
        guard let stream else {
            throw DeviceLinkError.failed("开发者服务未返回连接。")
        }
        var handshake: OpaquePointer?
        try DirectFFI.check(rsd_handshake_new(stream, &handshake), "完成开发者服务握手")
        guard let handshake else {
            throw DeviceLinkError.failed("开发者服务握手失败。")
        }

        adapterOwned = false
        heartbeatOwned = false
        return DirectDeviceTunnel(adapter: adapter, handshake: handshake,
                                  heartbeat: heartbeat, label: label)
    }

    /// 通过本机回环直接向 lockdownd 发起经典 Pair（会触发系统信任提示）。
    static func pairClassic(hostID: String, systemBUID: String, hostName: String,
                            timeout: UInt64 = 120) throws -> Data {
        guard LocalLoopback.hasUsableInterface else {
            throw DeviceLinkError.noLocalInterface
        }
        idevice_set_global_timeout(timeout)
        let fd = try openLoopback(port: NetworkStatus.lockdownPort, operation: "连接本机配对服务")
        let device = try makeIdevice(fd: fd, label: "GTGoPair")
        var client: OpaquePointer?
        try DirectFFI.check(lockdownd_new(device, &client), "连接本机配对服务")
        guard let client else {
            throw DeviceLinkError.failed("本机配对服务未返回客户端。")
        }
        defer { lockdownd_client_free(client) }

        var pairingFile: OpaquePointer?
        let pairError = hostID.withCString { host in
            systemBUID.withCString { buid in
                hostName.withCString { name in
                    lockdownd_pair(client, host, buid, name, &pairingFile)
                }
            }
        }
        try DirectFFI.check(pairError, "发起本机经典配对")
        guard let pairingFile else {
            throw DeviceLinkError.failed("本机经典配对未返回配对记录。")
        }
        defer { idevice_pairing_file_free(pairingFile) }
        return try PairingStore.serializeClassic(pairingFile)
    }

    private static func openLoopback(port: UInt16, operation: String) throws -> Int32 {
        do {
            return try LocalLoopback.openSocket(port: port, timeout: 2.5).fd
        } catch {
            throw DeviceLinkError.failed("\(operation)失败：\(error.localizedDescription)")
        }
    }

    private static func makeIdevice(fd: Int32, label: String) throws -> OpaquePointer {
        var device: OpaquePointer?
        var failure: DeviceLinkError?
        do {
            try label.withCString {
                try DirectFFI.check(idevice_from_fd(fd, $0, &device), "创建本机直连连接")
            }
        } catch let error as DeviceLinkError {
            failure = error
        } catch {
            failure = .failed(error.localizedDescription)
        }
        Darwin.close(fd)
        if let failure { throw failure }
        guard let device else {
            throw DeviceLinkError.failed("本机直连连接创建失败。")
        }
        return device
    }

    private static func startHeartbeat(client: OpaquePointer, pairingFile: OpaquePointer,
                                       label: String) throws -> LockdownHeartbeat? {
        var port: UInt16 = 0
        var usesTLS = false
        try "com.apple.mobile.heartbeat".withCString { identifier in
            try DirectFFI.check(lockdownd_start_service(client, identifier, &port, &usesTLS),
                                "启动心跳服务")
        }
        let fd = try openLoopback(port: port, operation: "连接心跳服务")
        let device = try makeIdevice(fd: fd, label: "\(label)-heartbeat")
        if usesTLS {
            do {
                try DirectFFI.check(idevice_start_session(device, pairingFile, false),
                                    "建立心跳加密会话")
            } catch {
                idevice_free(device)
                throw error
            }
        }
        var heartbeatClient: OpaquePointer?
        try DirectFFI.check(heartbeat_new(device, &heartbeatClient), "连接心跳服务")
        guard let heartbeatClient else { return nil }
        let heartbeat = LockdownHeartbeat(client: heartbeatClient, label: label)
        _ = heartbeat.waitUntilAnswered(timeout: 5)
        return heartbeat
    }
}
#endif
