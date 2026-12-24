import Foundation
import UIKit
import idevice

/// 设备配对管理：免 VPN 直连需要经典 lockdown 配对记录。
/// 支持导入电脑/侧载工具生成的配对文件，或通过本机回环尝试直接配对。
@MainActor
final class PairingService: ObservableObject {
    @Published private(set) var status = "尚未配对"
    @Published private(set) var pairingKind: PairingFileKind = .none
    @Published private(set) var isBusy = false
    @Published private(set) var hasPairing = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var cancelled = false

    /// 是否具备免 VPN 直连所需的经典配对记录。
    var supportsDirectLink: Bool { hasPairing && pairingKind.hasLockdown }

    private static let hostIDKey = "directPairing.hostID"
    private static let systemBUIDKey = "directPairing.systemBUID"

    init() { refresh() }

    func refresh() {
        let kind = PairingStore.kind()
        let exists = PairingStore.exists()
        pairingKind = kind
        hasPairing = exists && kind.isUsable
        if !isBusy {
            status = hasPairing ? kind.summary : (exists ? "配对文件无效" : "尚未配对")
        }
    }

    /// 通过本机回环直接向 lockdownd 发起经典 Pair；设备会弹出信任确认。
    func start() {
        guard !isBusy else { return }
        guard LocalLoopback.hasUsableInterface else {
            status = "本机配对需要连接 Wi-Fi 或开启个人热点。"
            return
        }
        do { _ = try PairingStore.fileURL() } catch {
            status = FakeLocationError.pairingSaveFailed.localizedDescription
            return
        }
        isBusy = true
        cancelled = false
        status = "请解锁设备并确认系统配对信任"
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "GTGo classic pairing") { [weak self] in
            self?.cancel()
        }
        #if targetEnvironment(simulator)
        isBusy = false
        status = "模拟器不支持本机配对。"
        teardown()
        #else
        let hostID = Self.persistentUUID(forKey: Self.hostIDKey)
        let systemBUID = Self.persistentUUID(forKey: Self.systemBUIDKey)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<Data, Error>
            do {
                let data = try DirectDeviceTunnel.pairClassic(hostID: hostID,
                                                              systemBUID: systemBUID,
                                                              hostName: "GTGo")
                result = .success(data)
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                self?.finished(result)
            }
        }
        #endif
    }

    func cancel() {
        guard isBusy else { return }
        cancelled = true
        status = "正在取消配对…"
    }

    func forget() {
        PairingStore.delete()
        hasPairing = false
        pairingKind = .none
        status = "配对文件已删除"
    }

    func importFile(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let kind = PairingFileKind.of(data: data)
        guard kind.isUsable else { throw FakeLocationError.importFailed }

        #if targetEnvironment(simulator)
        throw FakeLocationError.importFailed
        #else
        if kind.hasLockdown {
            var handle: OpaquePointer?
            let error = data.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return idevice_pairing_file_from_bytes(base, UInt(data.count), &handle)
            }
            if let error {
                idevice_error_free(error)
                throw FakeLocationError.importFailed
            }
            if let handle { idevice_pairing_file_free(handle) }
            else { throw FakeLocationError.importFailed }
        } else {
            var handle: OpaquePointer?
            let error = data.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return rp_pairing_file_from_bytes(base, UInt(data.count), &handle)
            }
            if let error {
                idevice_error_free(error)
                throw FakeLocationError.importFailed
            }
            if let handle { rp_pairing_file_free(handle) }
            else { throw FakeLocationError.importFailed }
        }
        try PairingStore.save(data)
        #endif
        hasPairing = true
        pairingKind = PairingStore.kind()
        status = pairingKind.hasLockdown ? "经典配对文件已导入" : "RPPairing 配对文件已导入"
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func finished(_ result: Result<Data, Error>) {
        defer {
            isBusy = false
            teardown()
        }
        guard !cancelled else {
            status = FakeLocationError.pairingCancelled.localizedDescription
            return
        }
        switch result {
        case .success(let data):
            do {
                try PairingStore.save(data)
                pairingKind = PairingStore.kind()
                hasPairing = pairingKind.hasLockdown
                status = pairingKind.hasLockdown
                    ? "经典配对已完成，请检测直连。"
                    : "配对文件已保存。"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                status = FakeLocationError.pairingSaveFailed.localizedDescription
            }
        case .failure(let error):
            status = (error as? LocalizedError)?.errorDescription ?? "本机配对未完成。"
        }
    }

    private func teardown() {
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private static func persistentUUID(forKey key: String) -> String {
        if let stored = UserDefaults.standard.string(forKey: key), !stored.isEmpty {
            return stored
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}
