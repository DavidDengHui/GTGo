import Foundation
import idevice

/// 配对文件包含的记录类型。经典 lockdown 记录（HostCertificate/HostPrivateKey/DeviceCertificate）
/// 用于免 VPN 的 lockdownd + CoreDeviceProxy 直连；RPPairing 记录仅用于兼容旧通道。
struct PairingFileKind: Equatable, Sendable {
    let hasRemotePairing: Bool
    let hasLockdown: Bool
    let udid: String?

    static let none = PairingFileKind(hasRemotePairing: false, hasLockdown: false, udid: nil)

    var isUsable: Bool { hasRemotePairing || hasLockdown }
    var supportsDirectLink: Bool { hasLockdown }

    var summary: String {
        if hasLockdown && hasRemotePairing { return "经典 + RPPairing 配对" }
        if hasLockdown { return "经典配对（免 VPN 直连）" }
        if hasRemotePairing { return "仅 RPPairing（需导入经典配对）" }
        return "尚未配对"
    }

    static func of(path: String) -> PairingFileKind {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return .none }
        return of(data: data)
    }

    static func of(data: Data) -> PairingFileKind {
        guard !data.isEmpty,
              let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = parsed as? [String: Any] else { return .none }
        let ed25519 = { (key: String) in (dict[key] as? Data)?.count == 32 }
        let remote = ed25519("public_key") && ed25519("private_key")
            && (dict["identifier"] as? String)?.isEmpty == false
        let present = { (key: String) in
            (dict[key] as? Data)?.isEmpty == false || (dict[key] as? String)?.isEmpty == false
        }
        let requiredLockdown = ["DeviceCertificate", "HostCertificate", "RootCertificate",
                                "HostPrivateKey", "RootPrivateKey", "WiFiMACAddress",
                                "SystemBUID", "HostID"]
        let lockdown = requiredLockdown.allSatisfy(present)
        let udid = (dict["UDID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return PairingFileKind(hasRemotePairing: remote, hasLockdown: lockdown, udid: udid)
    }
}

enum PairingStore {
    static func fileURL() throws -> URL {
        try LocalStore.directory("Pairing").appendingPathComponent("rp_pairing_file.plist")
    }

    static func exists() -> Bool {
        guard let url = try? fileURL() else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func kind() -> PairingFileKind {
        guard let url = try? fileURL() else { return .none }
        return PairingFileKind.of(path: url.path)
    }

    static func kind(at path: String) -> PairingFileKind {
        PairingFileKind.of(path: path)
    }

    static var hasClassicPairing: Bool { kind().hasLockdown }

    /// 序列化经典 lockdown 配对记录（IdevicePairingFile）。
    static func serializeClassic(_ handle: OpaquePointer) throws -> Data {
        #if targetEnvironment(simulator)
        throw FakeLocationError.pairingSaveFailed
        #else
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        if let error = idevice_pairing_file_serialize(handle, &bytes, &length) {
            idevice_error_free(error)
            throw FakeLocationError.pairingSaveFailed
        }
        guard let bytes, length > 0 else { throw FakeLocationError.pairingSaveFailed }
        defer { idevice_data_free(bytes, length) }
        return Data(bytes: bytes, count: Int(length))
        #endif
    }

    static func serialize(_ handle: OpaquePointer) throws -> Data {
        #if targetEnvironment(simulator)
        throw FakeLocationError.pairingSaveFailed
        #else
        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        if let error = rp_pairing_file_to_bytes(handle, &bytes, &length) {
            idevice_error_free(error)
            throw FakeLocationError.pairingSaveFailed
        }
        guard let bytes, length > 0 else { throw FakeLocationError.pairingSaveFailed }
        defer { idevice_data_free(bytes, UInt(length)) }
        return Data(bytes: bytes, count: length)
        #endif
    }

    static func backupURL() throws -> URL {
        try LocalStore.directory("Pairing").appendingPathComponent("rp_pairing_file.backup.plist")
    }

    static func hasBackup() -> Bool {
        guard let url = try? backupURL() else { return false }
        let kind = PairingFileKind.of(path: url.path)
        return kind.isUsable
    }

    /// 导入新配对文件前保留上一份可用配对，供失败或不识别时还原。
    static func backupCurrent() {
        guard exists(), let source = try? fileURL(), let backup = try? backupURL() else { return }
        let kind = PairingFileKind.of(path: source.path)
        guard kind.isUsable else { return }
        if let data = try? Data(contentsOf: source) {
            try? LocalStore.write(data, to: backup)
        }
    }

    @discardableResult
    static func restoreBackup() -> Bool {
        guard let backup = try? backupURL(), let data = try? Data(contentsOf: backup) else { return false }
        let kind = PairingFileKind.of(data: data)
        guard kind.isUsable else { return false }
        do {
            try LocalStore.write(data, to: fileURL())
            return true
        } catch {
            return false
        }
    }

    static func save(_ data: Data) throws {
        try LocalStore.write(data, to: fileURL())
    }

    static func delete() {
        guard let url = try? fileURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
