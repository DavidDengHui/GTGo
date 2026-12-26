import Foundation
import UIKit
import UserNotifications
import idevice

/// 设备配对管理：免 VPN 直连需要经典 lockdown 配对记录。
/// 支持从 SideStore 自动获取配对文件、本机自动配对（RPPairing）、
/// 尝试系统信任配对以及导入配对文件。
@MainActor
final class PairingService: ObservableObject {
    @Published private(set) var status = "尚未配对"
    @Published private(set) var pairingKind: PairingFileKind = .none
    @Published private(set) var isBusy = false
    @Published private(set) var hasPairing = false
    @Published private(set) var pin: String?
    private let advertiser = PairableHostAdvertiser()
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var cancelled = false
    private var awaitingSideStore = false
    private var sideStoreRequestedAt: Date?
    private var mode: Mode = .idle

    private enum Mode {
        case idle
        case localRPPairing
        case classicPairing
    }

    private static let hostIDKey = "directPairing.hostID"
    private static let systemBUIDKey = "directPairing.systemBUID"

    /// 是否具备免 VPN 直连所需的经典配对记录。
    var supportsDirectLink: Bool { hasPairing && pairingKind.hasLockdown }

    init() { refresh() }

    func refresh() {
        let kind = PairingStore.kind()
        let exists = PairingStore.exists()
        pairingKind = kind
        hasPairing = exists && kind.isUsable
        guard !isBusy, !awaitingSideStore else { return }
        status = hasPairing ? kind.summary : (exists ? "配对文件无效" : "尚未配对")
    }

    // MARK: - 自动配对

    /// 一键自动配对：优先从 SideStore 自动获取经典配对文件；
    /// SideStore 不可用时退回本机 RPPairing 自动配对。
    func startAutomatic() {
        guard !isBusy else { return }
        if let data = Self.readLiveContainerSideStorePairing() {
            if importData(data, source: "SideStore") { return }
        }
        if !AppEnvironment.isLiveContainer, UIApplication.shared.canOpenURL(Self.sideStorePairingURL) {
            requestSideStorePairing()
            return
        }
        startLocalRPPairing()
    }

    /// 请求 SideStore 通过 URL 回调返回其当前配对文件；LiveContainer 内直接读取内置 SideStore 文件。
    func requestSideStorePairing() {
        guard !isBusy else { return }
        if let data = Self.readLiveContainerSideStorePairing() {
            _ = importData(data, source: "SideStore")
            return
        }
        guard !AppEnvironment.isLiveContainer, UIApplication.shared.canOpenURL(Self.sideStorePairingURL) else {
            status = "未检测到 SideStore；可使用本机自动配对或导入配对文件。"
            return
        }
        awaitingSideStore = true
        sideStoreRequestedAt = Date()
        status = "正在从 SideStore 获取配对…"
        UIApplication.shared.open(Self.sideStorePairingURL) { [weak self] opened in
            Task { @MainActor in
                guard let self, !opened else { return }
                self.awaitingSideStore = false
                self.status = "无法打开 SideStore；可使用本机自动配对或导入配对文件。"
            }
        }
        Task { @MainActor [weak self] in
            try? await compatSleep(15)
            guard let self, self.awaitingSideStore,
                  let at = self.sideStoreRequestedAt,
                  Date().timeIntervalSince(at) >= 14 else { return }
            self.awaitingSideStore = false
            self.status = "未收到 SideStore 配对文件；可重试或使用本机自动配对。"
        }
    }

    /// SideStore 通过 `gtgo://pairingFile?data=...` 返回配对文件时调用。
    @discardableResult
    func acceptSideStorePairingData(_ data: Data) -> Bool {
        awaitingSideStore = false
        return importData(data, source: "SideStore")
    }

    func notePairingLinkError(_ message: String) {
        awaitingSideStore = false
        status = message
    }

    /// 本机自动配对（RPPairing）：通过本地网络广播，由系统“开发者模式→配对”完成。
    func startLocalRPPairing() {
        guard !isBusy else { return }
        guard #available(iOS 27.0, *) else {
            status = "本机系统配对需 iOS 27（仅生成 RPPairing）；免 VPN 直连请从 SideStore 获取或导入经典配对文件。"
            return
        }
        guard NetworkStatus.hasWiFiAddress else {
            status = FakeLocationError.wifiRequired.localizedDescription
            return
        }
        do { _ = try PairingStore.fileURL() } catch {
            status = FakeLocationError.pairingSaveFailed.localizedDescription
            return
        }
        isBusy = true
        mode = .localRPPairing
        cancelled = false
        pin = nil
        status = "正在启动本机自动配对"
        #if !targetEnvironment(simulator)
        aurora_pairable_host_set_cancelled(false)
        #endif
        UIApplication.shared.isIdleTimerDisabled = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "GTGo pairing") { [weak self] in
            self?.cancel()
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let box = PairCallbacks(owner: self)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.accept(box)
            DispatchQueue.main.async { box.owner?.finishedLocal(result) }
        }
    }

    /// 尝试通过本机回环直接调用 lockdownd Pair 生成经典配对（部分系统会拒绝）。
    func startClassicPairing() {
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
        mode = .classicPairing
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
                self?.finishedClassic(result)
            }
        }
        #endif
    }

    func cancel() {
        guard isBusy else { return }
        cancelled = true
        status = "正在取消配对…"
        if mode == .localRPPairing {
            #if !targetEnvironment(simulator)
            aurora_pairable_host_set_cancelled(true)
            #endif
            teardown()
        }
        // isBusy 由本地回调或经典配对线程结束时复位。
    }

    func forget() {
        PairingStore.delete()
        hasPairing = false
        pairingKind = .none
        pin = nil
        status = "配对文件已删除"
    }

    var hasBackup: Bool { PairingStore.hasBackup() }

    func restoreBackup() {
        guard PairingStore.restoreBackup() else {
            status = "没有可还原的配对备份。"
            return
        }
        refresh()
        status = hasPairing ? "已还原上次配对备份。" : "配对备份无效。"
    }

    func importFile(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard importData(data, source: "文件") else { throw FakeLocationError.importFailed }
    }

    // MARK: - Import / callbacks

    @discardableResult
    private func importData(_ data: Data, source: String) -> Bool {
        let kind = PairingFileKind.of(data: data)
        guard kind.isUsable else {
            status = "配对文件无效。"
            return false
        }
        #if targetEnvironment(simulator)
        status = "模拟器不支持导入配对文件。"
        return false
        #else
        if kind.hasLockdown {
            var handle: OpaquePointer?
            let error = data.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return idevice_pairing_file_from_bytes(base, UInt(data.count), &handle)
            }
            if let error {
                idevice_error_free(error)
                status = "配对文件无效。"
                return false
            }
            if let handle { idevice_pairing_file_free(handle) }
            else {
                status = "配对文件无效。"
                return false
            }
        } else {
            var handle: OpaquePointer?
            let error = data.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return rp_pairing_file_from_bytes(base, UInt(data.count), &handle)
            }
            if let error {
                idevice_error_free(error)
                status = "配对文件无效。"
                return false
            }
            if let handle { rp_pairing_file_free(handle) }
            else {
                status = "配对文件无效。"
                return false
            }
        }
        do {
            PairingStore.backupCurrent()
            try PairingStore.save(data)
        } catch {
            status = FakeLocationError.pairingSaveFailed.localizedDescription
            return false
        }
        #endif
        pairingKind = PairingStore.kind()
        hasPairing = true
        if pairingKind.hasLockdown {
            status = "已从\(source)导入经典配对"
        } else {
            status = "已保存 RPPairing；免 VPN 直连需从 SideStore 获取或导入经典配对"
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return true
    }

    fileprivate func listening(port: UInt16, identifier: String, name: String, model: String,
                                authTag: String, version: String, minimumVersion: String) {
        guard isBusy, !cancelled, mode == .localRPPairing else { return }
        advertiser.publish(port: port, identifier: identifier, name: name, model: model,
            authTag: authTag, version: version, minimumVersion: minimumVersion) { [weak self] in
                guard let self else { return }
                self.cancel()
                self.status = "广播失败，请允许本地网络权限。"
            }
        status = "请在系统配对页选择通广铁"
    }

    fileprivate func connected() {
        guard isBusy, !cancelled, mode == .localRPPairing else { return }
        status = "设备已连接，请先输入设备锁屏密码"
    }

    fileprivate func showPIN(_ value: String) {
        guard isBusy, !cancelled, mode == .localRPPairing,
              value.count == 6, value.allSatisfy(\.isNumber) else { return }
        pin = value
        status = "请输入 6 位配对验证码"
        let content = UNMutableNotificationContent()
        content.title = "通广铁配对验证码"
        content.body = value
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "blink.pairing.pin", content: content, trigger: nil))
    }

    private func finishedLocal(_ result: Result<Data, FakeLocationError>) {
        defer {
            isBusy = false
            mode = .idle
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
                hasPairing = pairingKind.isUsable
                status = pairingKind.hasLockdown
                    ? "经典配对已完成，请检测直连。"
                    : "本机配对已完成（RPPairing）；免 VPN 直连请从 SideStore 获取经典配对"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                status = FakeLocationError.pairingSaveFailed.localizedDescription
            }
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    private func finishedClassic(_ result: Result<Data, Error>) {
        defer {
            isBusy = false
            mode = .idle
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
        pin = nil
        advertiser.stop()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["blink.pairing.pin"])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["blink.pairing.pin"])
        UIApplication.shared.isIdleTimerDisabled = false
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: - SideStore helpers

    private static var sideStorePairingURL: URL {
        URL(string: "sidestore://pairing?urlname=gtgo")!
    }

    /// 解码 SideStore 回传的 base64 配对文件（兼容 URL-safe、空格与缺失 padding）。
    nonisolated static func decodePairingBase64(_ text: String) -> Data? {
        var cleaned = text.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .filter { !$0.isWhitespace }
        guard !cleaned.isEmpty else { return nil }
        let remainder = cleaned.count % 4
        if remainder != 0 { cleaned += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: cleaned)
    }

    /// LiveContainer 内置 SideStore 的配对文件（经典优先，其次 RPPairing）。
    private static func readLiveContainerSideStorePairing() -> Data? {
        guard AppEnvironment.isLiveContainer,
              let home = getenv("LC_HOME_PATH").map({ String(cString: $0) }), !home.isEmpty else { return nil }
        let root = URL(fileURLWithPath: home, isDirectory: true)
        let folders = [
            root.appendingPathComponent("Documents/SideStore/Documents", isDirectory: true),
            root.appendingPathComponent("Documents", isDirectory: true),
        ]
        let names = ["PairingFile_Lockdown.plist", "ALTPairingFile.mobiledevicepairing", "PairingFile_RemoteRP.plist"]
        var remoteFallback: Data?
        for folder in folders {
            for name in names {
                let url = folder.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: url), data.count > 0, data.count <= 1 << 20 else { continue }
                let kind = PairingFileKind.of(data: data)
                if kind.hasLockdown { return data }
                if kind.hasRemotePairing, remoteFallback == nil { remoteFallback = data }
            }
        }
        return remoteFallback
    }

    private static func persistentUUID(forKey key: String) -> String {
        if let stored = UserDefaults.standard.string(forKey: key), !stored.isEmpty {
            return stored
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    private nonisolated static func accept(_ box: PairCallbacks) -> Result<Data, FakeLocationError> {
        #if targetEnvironment(simulator)
        return .failure(.pairingFailed)
        #else
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<PairCallbacks>.fromOpaque(context).release() }
        var file: OpaquePointer?
        let error = aurora_pairable_host_accept("通广铁", "Mac17,7",
            pairingPIN, context, pairingListening, context, pairingConnected, context, &file)
        defer { if let file { rp_pairing_file_free(file) } }
        if let error {
            idevice_error_free(error)
            return .failure(.pairingFailed)
        }
        guard let file else { return .failure(.pairingFailed) }
        do { return .success(try PairingStore.serialize(file)) }
        catch { return .failure(.pairingSaveFailed) }
        #endif
    }
}

// Owner is read only on the main queue. The worker retains this box until all C callbacks finish.
private final class PairCallbacks: @unchecked Sendable {
    weak var owner: PairingService?
    init(owner: PairingService) { self.owner = owner }
}

private func pairingPIN(_ pin: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?) {
    guard let pin, let context else { return }
    let value = String(cString: pin)
    let box = Unmanaged<PairCallbacks>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async { box.owner?.showPIN(value) }
}

private func pairingConnected(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let box = Unmanaged<PairCallbacks>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async { box.owner?.connected() }
}

private func pairingListening(_ port: UInt16, _ identifier: UnsafePointer<CChar>?,
    _ name: UnsafePointer<CChar>?, _ model: UnsafePointer<CChar>?, _ authTag: UnsafePointer<CChar>?,
    _ version: UnsafePointer<CChar>?, _ minimumVersion: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?) {
    guard let context, let identifier, let name, let model, let authTag, let version, let minimumVersion else { return }
    let box = Unmanaged<PairCallbacks>.fromOpaque(context).takeUnretainedValue()
    let values = (String(cString: identifier), String(cString: name), String(cString: model),
        String(cString: authTag), String(cString: version), String(cString: minimumVersion))
    DispatchQueue.main.async {
        box.owner?.listening(port: port, identifier: values.0, name: values.1, model: values.2,
            authTag: values.3, version: values.4, minimumVersion: values.5)
    }
}
