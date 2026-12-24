import Combine
import Foundation
import MapKit
import UIKit

enum TunnelState: Equatable {
    case unknown
    case checking
    case online
    case offline
}

@MainActor
final class BlinkModel: ObservableObject {
    @Published var selected: Coordinate
    @Published var selectedName: String
    @Published private(set) var favorites: [Place]
    @Published private(set) var isSimulating = false
    @Published private(set) var appliedCoordinate: Coordinate?
    @Published private(set) var isBusy = false
    @Published private(set) var tunnelState: TunnelState = .unknown
    @Published private(set) var isPreparingLoopback = false
    @Published private(set) var activityText: String?
    @Published var showVPNInstallPrompt = false
    @Published var loopbackMode: LoopbackMode {
        didSet {
            guard oldValue != loopbackMode else { return }
            LoopbackMode.store(loopbackMode)
            guard !isSimulating, !isBusy, !pairing.isBusy else { return }
            tunnelState = .unknown
            lastProbeDetail = ""
            lastDiagnostic = ""
            Task { await LocationEngine.disconnect() }
        }
    }
    @Published var joystickVector: CGSize = .zero {
        didSet { updateJoystickLoop() }
    }
    @Published var joystickSpeed: Double = UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") : 0.2 {
        didSet { UserDefaults.standard.set(joystickSpeed, forKey: "fakeLocation.joystickSpeed") }
    }
    @Published private(set) var lastProbeDetail = ""
    @Published private(set) var lastDiagnostic = ""
    @Published private(set) var checkFeedback: String?
    @Published private(set) var checkFeedbackOK = false
    private var checkFeedbackTask: Task<Void, Never>?
    @Published private(set) var activeRoute: PlannedRoute?
    @Published private(set) var isNavigating = false
    @Published private(set) var isNavigationPaused = false
    @Published private(set) var navigationTraveled: Double = 0
    @Published private(set) var navigationSpeed: Double = 0
    @Published var navigationBaseSpeed: Double = TravelMode.walking.baseSpeed
    @Published private(set) var cellularFlow = false
    @Published private(set) var cellularPrompt: String?
    @Published private(set) var cellularPromptOff = false
    @Published var cellularCycleSeconds: Double = UserDefaults.standard.double(forKey: "fakeLocation.cellularCycle") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.cellularCycle") : 30 {
        didSet { UserDefaults.standard.set(cellularCycleSeconds, forKey: "fakeLocation.cellularCycle") }
    }
    @Published var routeTransmitSeconds: Double = UserDefaults.standard.double(forKey: "fakeLocation.routeTransmit") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.routeTransmit") : 10 {
        didSet { UserDefaults.standard.set(routeTransmitSeconds, forKey: "fakeLocation.routeTransmit") }
    }
    @Published var errorMessage: String?
    @Published var showCellularSetup = false

    let pairing = PairingService()
    let monitor = BackgroundKeeper()

    private var keepalive: Task<Void, Never>?
    private var joystickTask: Task<Void, Never>?
    private var navigationTask: Task<Void, Never>?
    private var navigationTransmitTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let lastCoordinate = "fakeLocation.lastCoordinate"
        static let lastName = "fakeLocation.lastName"
        static let favorites = "fakeLocation.favorites"
    }

    init() {
        // 默认定位改为广州铁路集团；旧版默认的北京（未被用户改动过）迁移过去。
        let stored = Self.storedCoordinate()
        let storedName = UserDefaults.standard.string(forKey: Keys.lastName)
        if let stored, stored == .beijing, storedName == nil || storedName == "北京" {
            selected = .guangzhouRailway
            selectedName = "中国铁路广州局集团有限公司"
        } else {
            selected = stored ?? .guangzhouRailway
            selectedName = storedName ?? "中国铁路广州局集团有限公司"
        }
        favorites = Self.storedFavorites()
        loopbackMode = LoopbackMode.current

        pairing.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        monitor.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // 首次配对引导由 MapScreen 在真正可见时弹出：TabView 会预构建所有
        // Tab，提前在后台弹 sheet 会把 SwiftUI 呈现链卡死（白屏）。
    }

    var isFavorite: Bool {
        favorites.contains { $0.coordinate == selected }
    }

    var tunnelTitle: String {
        switch tunnelState {
        case .unknown: return "尚未检测"
        case .checking: return "正在检测…"
        case .online: return "开发者服务可达"
        case .offline: return "开发者服务不可达"
        }
    }

    var backgroundDescription: String { monitor.descriptionText }

    var cellularManual: Bool { !CellularDataSwitch.automationEnabled }

    var navigationRemaining: Double {
        max(0, (activeRoute?.distance ?? 0) - navigationTraveled)
    }

    var navigationProgress: Double {
        guard let route = activeRoute, route.distance > 0 else { return 0 }
        return min(max(navigationTraveled / route.distance, 0), 1)
    }

    func refresh() {
        pairing.refresh()
    }

    func select(_ coordinate: Coordinate, name: String? = nil) {
        guard coordinate.isValid else { return }
        selected = coordinate
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        selectedName = trimmed.isEmpty ? coordinate.label : trimmed
    }

    func toggleFavorite() {
        if let index = favorites.firstIndex(where: { $0.coordinate == selected }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(Place(name: selectedName, coordinate: selected), at: 0)
            if favorites.count > 40 { favorites.removeLast() }
        }
        persistFavorites()
    }

    func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        persistFavorites()
    }

    func apply() {
        guard !isBusy, !pairing.isBusy else { return }
        let target = selected
        let name = selectedName
        Task { _ = await apply(target: target, name: name) }
    }

    static let fieldworkPlaceKey = "fakeLocation.fieldworkPlaceId"
    static let fieldworkPendingKey = "fakeLocation.fieldworkPendingJump"
    static let fieldworkArmedKey = "fakeLocation.fieldworkJumpArmed"

    /// 移动签到成功后的统一收尾：无论模拟耗时多久、由哪条异步链路完成，
    /// 只要标记还在，模拟成功时都会记住跳转广铁通控制台。
    /// 若成功时 App 不在前台（例如刚完成回环连接/切换），
    /// 先落盘 armed 标记，回到前台后再补跳。
    private func completeFieldworkIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.fieldworkPendingKey) else { return }
        defaults.set(false, forKey: Self.fieldworkPendingKey)
        if UIApplication.shared.applicationState == .active {
            _ = EmobileDeepLinks.openSaved()
        } else {
            defaults.set(true, forKey: Self.fieldworkArmedKey)
        }
    }

    /// 回到前台时补发移动签到跳转（模拟成功但当时处于后台/切换中）。
    func consumeDeferredFieldworkJumpIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.fieldworkArmedKey) else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        defaults.set(false, forKey: Self.fieldworkArmedKey)
        _ = EmobileDeepLinks.openSaved()
    }

    /// 设置中预选的「移动签到」地址（来自收藏地点）。
    var fieldworkPlace: Place? {
        guard let id = UserDefaults.standard.string(forKey: Self.fieldworkPlaceKey), !id.isEmpty else { return nil }
        return favorites.first { $0.id.uuidString == id }
    }

    /// 解析定位输入：经纬度成组填写或地点名称（取地图搜索第一条），
    /// 两者一次只能设置一组；都为空时使用兜底地址（移动签到的预选地址）。
    private func resolveLocationTarget(latitude: Double?, longitude: Double?, name: String?,
                                       placeName: String?, fallback: Place?) async -> (coordinate: Coordinate, name: String)? {
        let coordSet = latitude != nil || longitude != nil
        let trimmedPlace = placeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasPlace = !trimmedPlace.isEmpty
        if coordSet && hasPlace {
            errorMessage = "经纬度与地点名称只能二选一。"
            return nil
        }
        if coordSet {
            guard let lat = latitude, let lng = longitude else {
                errorMessage = "请同时填写纬度和经度。"
                return nil
            }
            let coordinate = Coordinate(latitude: lat, longitude: lng)
            guard coordinate.isValid else {
                errorMessage = FakeLocationError.invalidCoordinate.localizedDescription
                return nil
            }
            let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (coordinate, trimmedName.isEmpty ? coordinate.label : trimmedName)
        }
        if hasPlace {
            guard let found = await Self.searchFirstPlace(trimmedPlace) else {
                errorMessage = "未找到地点：\(trimmedPlace)"
                return nil
            }
            return found
        }
        if let fallback { return (fallback.coordinate, fallback.name) }
        return nil
    }

    /// 地图搜索地点名称，取第一个结果（与位置页搜索一致）。
    static func searchFirstPlace(_ query: String) async -> (coordinate: Coordinate, name: String)? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else { return nil }
            let coordinate = Coordinate(latitude: item.placemark.coordinate.latitude,
                                        longitude: item.placemark.coordinate.longitude)
            guard coordinate.isValid else { return nil }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (coordinate, (title?.isEmpty ?? true) ? trimmed : title!)
        } catch {
            return nil
        }
    }

    /// 移动签到：可用快捷指令传入经纬度或地点名称（二选一），
    /// 都不传时使用设置中预选的收藏地址；模拟成功后深链跳转广铁通控制台。
    @discardableResult
    func performSelfFieldwork(latitude: Double? = nil, longitude: Double? = nil, placeName: String? = nil) async -> Bool {
#if DEBUG
        NSLog("[GT_PENDING] performSelfFieldwork place=%@ lat=%@ lng=%@", placeName ?? "-", String(describing: latitude), String(describing: longitude))
#endif
        let coordSet = latitude != nil || longitude != nil
        let hasPlace = !(placeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        let target: (coordinate: Coordinate, name: String)?
        if coordSet || hasPlace {
            target = await resolveLocationTarget(latitude: latitude, longitude: longitude, name: nil, placeName: placeName, fallback: nil)
        } else if let place = fieldworkPlace {
            target = (place.coordinate, place.name)
        } else {
            errorMessage = "请先在位置设置选择移动签到地址。"
            return false
        }
        guard let target else { return false }
        guard !isBusy, !pairing.isBusy else {
            errorMessage = "正在模拟中，请稍后再试。"
            return false
        }
        UserDefaults.standard.set(true, forKey: Self.fieldworkPendingKey)
        select(target.coordinate, name: target.name)
        return await apply(target: target.coordinate, name: target.name)
    }

    /// 普通位置模拟快捷指令：经纬度或地点名称（二选一），成功后不跳转广铁通。
    @discardableResult
    func performLocationSimulation(latitude: Double?, longitude: Double?, name: String?, placeName: String?) async -> Bool {
        guard let target = await resolveLocationTarget(latitude: latitude, longitude: longitude, name: name, placeName: placeName, fallback: nil) else {
            if errorMessage == nil { errorMessage = "请填写经纬度或地点名称。" }
            return false
        }
        guard !isBusy, !pairing.isBusy else {
            errorMessage = "正在模拟中，请稍后再试。"
            return false
        }
        select(target.coordinate, name: target.name)
        return await apply(target: target.coordinate, name: target.name)
    }

    func restore() {
        guard !isBusy, !pairing.isBusy else { return }
        let wasSimulating = isSimulating
        Task {
            isBusy = true
            errorMessage = nil
            lastDiagnostic = ""
            cancelNavigation()
            keepalive?.cancel()
            keepalive = nil
            defer {
                isBusy = false
                activityText = nil
            }
            do {
                try ensurePairing()
                if cellularFlow && cellularManual {
                    guard await prepareCellularLink() else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                } else if cellularFlow {
                    // Same sequence as manual, with shortcuts instead of prompts.
                    guard await switchCellularData(off: false) else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                    let pre = await NetworkStatus.probe(timeout: 2)
                    if !pre.reachable {
                        guard await ensureLoopbackReady(force: true) else {
                            throw FakeLocationError.tunnelUnavailable
                        }
                    }
                    guard await switchCellularData(off: true) else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                }
                try await LocationEngine.perform(.clear, pairingPath: try PairingStore.fileURL().path)
                isSimulating = false
                appliedCoordinate = nil
                monitor.stop()
                updateJoystickLoop()
                let wasManualCellular = cellularFlow && cellularManual
                let wasAutoCellular = cellularFlow && !cellularManual
                if wasAutoCellular {
                    disconnectLoopbackSession()
                    _ = await switchCellularData(off: false)
                }
                cellularFlow = false
                cellularPrompt = nil
                if wasManualCellular {
                    finishManualCellularSession()
                } else if !wasAutoCellular {
                    disconnectLoopbackSession()
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                lastDiagnostic = await LocationEngine.lastFailureDetails()
                let cellular = cellularFlow
                if cellular { await recoverCellularState() }
                if wasSimulating && !cellular {
                    // The device may still be simulating; keep the session flag and retry
                    // the restore instead of silently dropping the UI state.
                    startKeepalive()
                }
                handle(error)
                if cellular {
                    errorMessage = "操作中断，已恢复数据与回环连接。"
                }
            }
        }
    }

    func checkLoopback() {
        guard !isPreparingLoopback, !isBusy else { return }
        Task { _ = await prepareLoopbackAndWait() }
    }

    func openLocalDevVPNStore() {
        Task { await LoopbackVPNLink.openAppStore() }
    }

    func handleOpenURL(_ url: URL) {
        // Loopback and cellular flows observe the path themselves; external
        // URLs only bring the app forward, so no network work happens here.
    }

    private var loopbackUnavailableMessage: String {
        switch loopbackMode {
        case .local:
            return LocalLoopback.hasUsableInterface
                ? "本地回环不可用，请重试。"
                : "本地回环需要连接 Wi-Fi 或开启个人热点。"
        case .thirdParty:
            return "三方回环未连接，请先连接第三方回环 VPN 后重试。"
        }
    }

    private func prepareLoopbackAndWait() async -> Bool {
        if loopbackMode == .thirdParty {
            return await enableLocalDevVPNAndWait()
        }
        isPreparingLoopback = true
        activityText = "正在检测回环…"
        tunnelState = .checking
        lastProbeDetail = ""
        defer {
            isPreparingLoopback = false
            if !isBusy { activityText = nil }
        }
        let probe = await NetworkStatus.probe(timeout: 2.5)
        lastProbeDetail = probe.detail
        if probe.reachable {
            tunnelState = .online
            return true
        }
        tunnelState = .offline
        errorMessage = loopbackUnavailableMessage
        return false
    }

    private func enableLocalDevVPNAndWait() async -> Bool {
        isPreparingLoopback = true
        activityText = "正在启用调试组件…"
        tunnelState = .checking
        lastProbeDetail = "正在启动 LocalDevVPN…"
        defer {
            isPreparingLoopback = false
            if !isBusy { activityText = nil }
        }
        guard await LoopbackVPNLink.enable() else {
            tunnelState = .offline
            showVPNInstallPrompt = true
            return false
        }
        for _ in 0..<20 {
            let probe = await NetworkStatus.probe(timeout: 1.5)
            lastProbeDetail = probe.detail
            if probe.reachable {
                tunnelState = .online
                return true
            }
            try? await compatSleep(Double(700) / 1000.0)
        }
        tunnelState = .offline
        errorMessage = "连接失败，请检查 LocalDevVPN 与 VPN 配置。"
        return false
    }

    // Cellular flow: the tunnel only routes while cellular data is off, so each
    // transmit is bracketed by data off/on. Toggling is either automated through
    // user-created Shortcuts or guided and detected via the path monitor.
    private func switchCellularData(off: Bool) async -> Bool {
        let satisfied: () -> Bool = off
            ? { !NetworkStatus.cellularDataOn }
            : { NetworkStatus.cellularDataOn }
        if await CellularDataSwitch.run(turnOn: !off),
           await NetworkStatus.waitForCondition(timeout: 20, satisfied) {
            cellularPrompt = nil
            return true
        }
        cellularPromptOff = off
        if CellularDataSwitch.automationEnabled {
            cellularPrompt = off
                ? "请手动关闭蜂窝数据"
                : "请手动开回蜂窝数据"
        } else {
            cellularPrompt = off
                ? "请关闭蜂窝数据"
                : "请开回蜂窝数据"
        }
        let ok = await NetworkStatus.waitForCondition(timeout: 90, satisfied)
        cellularPrompt = nil
        if !ok {
            errorMessage = off
                ? "未关闭蜂窝数据，传送已暂停。"
                : "位置已下发，请开回蜂窝数据。"
            return false
        }
        if off {
            // Verify with data off (the only state where the tunnel answers on
            // cellular). Never enable the VPN here: it needs a live network.
            let probe = await NetworkStatus.probe(timeout: 2)
            if !probe.reachable {
                errorMessage = loopbackUnavailableMessage
                return false
            }
        }
        return true
    }

    private func ensureLoopbackReady(force: Bool = false) async -> Bool {
        if !force && NetworkStatus.hasTunnelInterface { return true }
        if loopbackMode == .thirdParty {
            isPreparingLoopback = true
            activityText = "正在启用调试组件…"
            defer {
                isPreparingLoopback = false
                if !isBusy { activityText = nil }
            }
            guard await LoopbackVPNLink.enable() else {
                showVPNInstallPrompt = true
                return false
            }
            let ready = await NetworkStatus.waitForCondition(timeout: 30, stable: 2.0) {
                NetworkStatus.hasTunnelInterface
            }
            if !ready {
                errorMessage = "未检测到调试组件，请检查 LocalDevVPN。"
            }
            return ready
        }
        isPreparingLoopback = true
        activityText = "正在检测回环…"
        defer {
            isPreparingLoopback = false
            if !isBusy { activityText = nil }
        }
        let probe = await NetworkStatus.probe(timeout: 2.5)
        lastProbeDetail = probe.detail
        if probe.reachable {
            tunnelState = .online
            return true
        }
        tunnelState = .offline
        errorMessage = loopbackUnavailableMessage
        return false
    }

    // Every transmit first tests the link; a live working state is reused as-is.
    // Only missing pieces are operated: data on + VPN on -> just prompt data off;
    // data on + VPN down -> enable VPN (network is live) then prompt off;
    // data off + dead link -> bring data on, restart VPN, then off again.
    private func prepareCellularLink() async -> Bool {
        if !NetworkStatus.cellularDataOn {
            let probe = await NetworkStatus.probe(timeout: 2)
            if probe.reachable { return true }
        }
        if NetworkStatus.cellularDataOn {
            if !NetworkStatus.hasTunnelInterface {
                guard await ensureLoopbackReady(force: true) else { return false }
            }
            guard await switchCellularData(off: true) else { return false }
            return await verifyCellularLink()
        }
        guard await switchCellularData(off: false) else { return false }
        guard await ensureLoopbackReady(force: true) else { return false }
        guard await switchCellularData(off: true) else { return false }
        return await verifyCellularLink()
    }

    private func verifyCellularLink() async -> Bool {
        let probe = await NetworkStatus.probe(timeout: 3)
        if probe.reachable { return true }
        errorMessage = loopbackUnavailableMessage
        return false
    }

    // Manual mode is one-shot: after a successful transmit the user may re-enable
    // data at will and the VPN is torn down immediately; locationd keeps the fix
    // for a while, hence the expiry warning in the UI.
    // After an aborted cellular transmit the device must not stay in the
    // data-off / VPN-on working state: bring data back on, then tear the VPN down.
    private func recoverCellularState() async {
        if CellularDataSwitch.automationEnabled {
            _ = await CellularDataSwitch.run(turnOn: true)
        } else {
            cellularPromptOff = false
            cellularPrompt = "请开回蜂窝数据"
        }
        let on = await NetworkStatus.waitForCondition(timeout: 60) {
            NetworkStatus.cellularDataOn
        }
        cellularPrompt = nil
        disconnectLoopbackSession()
        if !on {
            cellularPromptOff = false
            cellularPrompt = "请开回蜂窝数据"
            Task { [weak self] in
                _ = await NetworkStatus.waitForCondition(timeout: 120) {
                    NetworkStatus.cellularDataOn
                }
                if self?.cellularPrompt == "请开启蜂窝数据，恢复正常网络" {
                    self?.cellularPrompt = nil
                }
            }
        }
    }

    private func finishManualCellularSession() {
        cellularPromptOff = false
        cellularPrompt = "可以开启蜂窝数据了"
        disconnectLoopbackSession()
        Task { [weak self] in
            _ = await NetworkStatus.waitForCondition(timeout: 120) {
                NetworkStatus.cellularDataOn
            }
            if self?.cellularPrompt == "可以开启蜂窝数据了" { self?.cellularPrompt = nil }
        }
    }

    // Manual route: data stays off; the route keeps advancing in memory and this
    // transmitter sends whenever data is off, skipping (not stopping) while on.
    private func startManualRouteTransmitter() {
        navigationTransmitTask?.cancel()
        navigationTransmitTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let interval = self?.routeTransmitSeconds ?? 10
                do { try await compatSleep(Double(interval)) } catch { return }
                guard let self, !Task.isCancelled, self.isNavigating,
                      self.cellularFlow, self.cellularManual,
                      !NetworkStatus.cellularDataOn, !self.isBusy,
                      let target = self.appliedCoordinate else { continue }
                do {
                    try await LocationEngine.perform(.set(target),
                                                    pairingPath: try PairingStore.fileURL().path)
                    failures = 0
                } catch {
                    failures += 1
                    if failures >= 3 {
                        self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                        let cellular = self.cellularFlow
                        await self.failSession()
                        if cellular { await self.recoverCellularState() }
                        self.errorMessage = "路线模拟中断：\(error.localizedDescription)"
                        if cellular {
                            self.errorMessage = "已恢复数据与回环连接。"
                        }
                        return
                    }
                }
            }
        }
    }

    private func ensureTunnelReady() async -> Bool {
        // Never trust a cached .online: re-probe the active loopback mode
        // before every teleport so a stale state cannot hide a broken path.
        let probe = await NetworkStatus.probe()
        lastProbeDetail = probe.detail
        tunnelState = probe.reachable ? .online : .offline
        if tunnelState == .online { return true }
        return await prepareLoopbackAndWait()
    }

    private func disconnectLoopbackSession() {
        Task {
            if loopbackMode == .thirdParty {
                lastProbeDetail = "正在断开 LocalDevVPN…"
                guard await LoopbackVPNLink.disable() else { return }
                await LocationEngine.disconnect()
                try? await compatSleep(Double(1.2))
                tunnelState = .offline
                lastProbeDetail = "已断开 LocalDevVPN"
            } else {
                await LocationEngine.disconnect()
                tunnelState = .unknown
                lastProbeDetail = ""
            }
        }
    }

    func checkTunnel() async {
        if tunnelState == .checking { return }
        tunnelState = .checking
        let result = await NetworkStatus.probe()
        lastProbeDetail = result.detail
        guard result.reachable else {
            tunnelState = .offline
            announceCheck("检测失败：\(result.detail)", ok: false)
            return
        }
        // A TCP accept on loopback proved misleading; verify the full handshake.
        guard pairing.hasPairing, !isSimulating else {
            tunnelState = .online
            lastProbeDetail = "模拟会话保持中，未重复验证"
            announceCheck(pairing.hasPairing
                          ? "开发者服务可达（模拟会话保持中）"
                          : "端口可达：\(result.detail)（未配对，未验证握手）", ok: true)
            return
        }
        do {
            try await LocationEngine.perform(nil, pairingPath: try PairingStore.fileURL().path)
            let host = await LocationEngine.lastConnectedHost() ?? result.host ?? "?"
            lastProbeDetail = "握手成功 via \(host)"
            lastDiagnostic = "隧道与开发者握手均成功"
            tunnelState = .online
            announceCheck("握手成功 via \(host)", ok: true)
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            lastProbeDetail = lastDiagnostic
            tunnelState = .offline
            announceCheck("握手失败：\(lastDiagnostic)", ok: false)
        }
    }

    private func announceCheck(_ text: String, ok: Bool) {
        checkFeedback = text
        checkFeedbackOK = ok
        checkFeedbackTask?.cancel()
        checkFeedbackTask = Task { [weak self] in
            try? await compatSleep(Double(4))
            guard !Task.isCancelled else { return }
            self?.checkFeedback = nil
        }
    }


    @discardableResult
    private func apply(target: Coordinate, name: String) async -> Bool {
        guard target.isValid else {
            errorMessage = FakeLocationError.invalidCoordinate.localizedDescription
            return false
        }
        isBusy = true
        errorMessage = nil
        lastDiagnostic = ""
        cancelNavigation()
        keepalive?.cancel()
        keepalive = nil
        defer {
            isBusy = false
            activityText = nil
        }
        do {
            try ensurePairing()
            cellularFlow = loopbackMode == .thirdParty && !NetworkStatus.onWiFi
            if cellularFlow {
                guard await prepareCellularLink() else { return false }
                activityText = "正在传送位置…"
                try await LocationEngine.perform(.set(target), pairingPath: try PairingStore.fileURL().path)
                activityText = nil
                if !cellularManual {
                    _ = await switchCellularData(off: false)
                }
                appliedCoordinate = target
                isSimulating = true
                monitor.start()
                updateJoystickLoop()
                remember(target: target, name: name)
            } else {
                guard await ensureTunnelReady() else { return false }
                activityText = "正在传送位置…"
                try await LocationEngine.perform(.set(target), pairingPath: try PairingStore.fileURL().path)
                activityText = nil
                appliedCoordinate = target
                isSimulating = true
                monitor.start()
                updateJoystickLoop()
                remember(target: target, name: name)
            }
            startKeepalive()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            // 蜂窝手动模式：下发时蜂窝数据处于关闭状态；移动签到需先引导用户开回蜂窝，
            // 检测到数据恢复后再跳转广铁通（否则跳转后无网络）。
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: Self.fieldworkPendingKey), cellularFlow, cellularManual {
                activityText = "请开回蜂窝数据，开启后自动跳转…"
                let restored = await switchCellularData(off: false)
                activityText = nil
                if !restored {
                    errorMessage = "位置已下发，请开回蜂窝数据。"
                    return true
                }
            }
            completeFieldworkIfNeeded()
            return true
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            let cellular = cellularFlow
            await failSession()
            if cellular { await recoverCellularState() }
            handle(error)
            if cellular {
                errorMessage = "已恢复数据与回环连接。"
            }
            return false
        }
    }

    func startNavigation(_ route: PlannedRoute) {
        guard !isBusy, !pairing.isBusy, !route.points.isEmpty else { return }
        Task { await beginNavigation(route) }
    }

    func toggleNavigationPause() {
        guard isNavigating else { return }
        isNavigationPaused.toggle()
        if isNavigationPaused { navigationSpeed = 0 }
    }

    func stopNavigation() {
        guard isNavigating else { return }
        cancelNavigation()
        startKeepalive()
    }

    private func beginNavigation(_ route: PlannedRoute) async {
        cancelNavigation()
        isBusy = true
        errorMessage = nil
        lastDiagnostic = ""
        keepalive?.cancel()
        keepalive = nil
        joystickVector = .zero
        defer {
            isBusy = false
            activityText = nil
        }
        do {
            try ensurePairing()
            cellularFlow = loopbackMode == .thirdParty && !NetworkStatus.onWiFi
            let start = route.points[0]
            if cellularFlow {
                guard await prepareCellularLink() else { return }
                activityText = "正在启动路线模拟…"
                try await LocationEngine.perform(.set(start), pairingPath: try PairingStore.fileURL().path)
                if !cellularManual {
                    _ = await switchCellularData(off: false)
                }
            } else {
                guard await ensureTunnelReady() else { return }
                activityText = "正在启动路线模拟…"
                try await LocationEngine.perform(.set(start), pairingPath: try PairingStore.fileURL().path)
            }
            appliedCoordinate = start
            selected = start
            activeRoute = route
            navigationTraveled = 0
            navigationSpeed = 0
            isNavigationPaused = false
            isNavigating = true
            isSimulating = true
            monitor.start()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            runNavigationLoop(route)
            if cellularFlow && cellularManual {
                startManualRouteTransmitter()
            }
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            let cellular = cellularFlow
            await failSession()
            if cellular { await recoverCellularState() }
            handle(error)
            if cellular {
                errorMessage = "已恢复数据与回环连接。"
            }
        }
    }

    private func runNavigationLoop(_ route: PlannedRoute) {
        navigationTask?.cancel()
        navigationTask = Task { [weak self] in
            // Cruise speed drifts around the mode's typical pace instead of
            // being constant; an Ornstein-Uhlenbeck walk keeps it plausible.
            var speed = route.mode.baseSpeed * 0.75
            var failures = 0
            var last = Date()
            while !Task.isCancelled {
                try? await compatSleep(0.45)
                guard let self, !Task.isCancelled, self.isNavigating else { return }
                let now = Date()
                let seconds = now.timeIntervalSince(last)
                last = now
                let dt = min(max(seconds, 0.05), 2.0)
                guard !self.isNavigationPaused else {
                    self.navigationSpeed = 0
                    continue
                }
                let mu = self.navigationBaseSpeed
                speed += (mu - speed) * 0.6 * dt + mu * 0.09 * sqrt(dt) * Self.gaussian()
                speed = min(max(speed, mu * 0.55), mu * 1.45)
                self.navigationSpeed = speed
                self.navigationTraveled += min(speed * dt, route.distance - self.navigationTraveled)
                let coordinate = route.coordinate(at: self.navigationTraveled)
                self.appliedCoordinate = coordinate
                self.selected = coordinate
                // On cellular the keepalive cycle transmits at the configured
                // interval; here we only advance the position in memory.
                if !self.cellularFlow {
                    do {
                        try await LocationEngine.perform(.set(coordinate),
                                                        pairingPath: try PairingStore.fileURL().path)
                        failures = 0
                    } catch {
                        failures += 1
                        if failures >= 3 {
                            self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                            let cellular = self.cellularFlow
                            self.cancelNavigation()
                            await self.failSession()
                            if cellular { await self.recoverCellularState() }
                            self.errorMessage = "路线中断，请检查\(loopbackMode.title)后重试。"
                            if cellular {
                                self.errorMessage = "已恢复数据与回环连接。"
                            }
                            return
                        }
                    }
                }
                if self.navigationTraveled >= route.distance - 0.2 {
                    self.completeNavigation()
                    return
                }
            }
        }
    }

    private func completeNavigation() {
        navigationTask = nil
        isNavigating = false
        isNavigationPaused = false
        navigationSpeed = 0
        navigationTraveled = activeRoute?.distance ?? navigationTraveled
        if let coordinate = appliedCoordinate {
            remember(target: coordinate, name: selectedName)
        }
        activityText = "已到达终点"
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        startKeepalive()
        Task { [weak self] in
            try? await compatSleep(Double(4))
            if self?.activityText == "已到达终点" { self?.activityText = nil }
        }
    }

    private func cancelNavigation() {
        navigationTask?.cancel()
        navigationTask = nil
        navigationTransmitTask?.cancel()
        navigationTransmitTask = nil
        isNavigating = false
        isNavigationPaused = false
        navigationSpeed = 0
        navigationTraveled = 0
        activeRoute = nil
    }

    private static nonisolated func gaussian() -> Double {
        let u1 = Double.random(in: 0.0001...1)
        let u2 = Double.random(in: 0...1)
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }

    private func startKeepalive() {
        keepalive?.cancel()
        if cellularFlow && cellularManual {
            // Continuous mode keeps data off and the session alive; this watchdog
            // re-sends periodically to hold the fix and detect a dead tunnel.
            keepalive = Task { [weak self] in
                var failures = 0
                while !Task.isCancelled {
                    do { try await compatSleep(Double(self?.cellularCycleSeconds ?? 30)) } catch { return }
                    guard let self, !Task.isCancelled, self.isSimulating, !self.isBusy,
                          !self.isNavigating, !NetworkStatus.cellularDataOn,
                          let target = self.appliedCoordinate else { continue }
                    do {
                        try await LocationEngine.perform(.set(target),
                                                        pairingPath: try PairingStore.fileURL().path)
                        failures = 0
                    } catch {
                        failures += 1
                        if failures >= 3 {
                            self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                            await self.failSession()
                            await self.recoverCellularState()
                            self.errorMessage = "定位中断，已恢复数据与回环连接。"
                            return
                        }
                    }
                }
            }
            return
        }
        if cellularFlow {
            keepalive = Task { [weak self] in
                var failures = 0
                while !Task.isCancelled {
                    guard let self else { return }
                    let interval = self.isNavigating ? self.routeTransmitSeconds : self.cellularCycleSeconds
                    do { try await compatSleep(Double(interval)) } catch { return }
                    guard !Task.isCancelled, self.isSimulating, !self.isBusy,
                          let target = self.appliedCoordinate else { continue }
                    guard await self.switchCellularData(off: true) else {
                        failures += 1
                        if failures >= 3 {
                            let cellular = self.cellularFlow
                            await self.failSession()
                            if cellular { await self.recoverCellularState() }
                            self.errorMessage = "定位中断，请检查三方回环后重传。"
                            if cellular {
                                self.errorMessage = "已恢复数据与回环连接。"
                            }
                            return
                        }
                        continue
                    }
                    do {
                        try await LocationEngine.perform(.set(target),
                                                        pairingPath: try PairingStore.fileURL().path)
                        failures = 0
                    } catch {
                        failures += 1
                        if failures >= 3 {
                            self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                            let cellular = self.cellularFlow
                            await self.failSession()
                            if cellular { await self.recoverCellularState() }
                            self.errorMessage = "定位中断，请关蜂窝数据后重传。"
                            if cellular {
                                self.errorMessage = "已恢复数据与回环连接。"
                            }
                            return
                        }
                    }
                    // A restore may have taken over mid-round; leave the data
                    // state to it instead of racing its own off/on sequence.
                    guard !Task.isCancelled, !self.isBusy else { return }
                    _ = await self.switchCellularData(off: false)
                }
            }
            return
        }
        keepalive = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                do { try await compatSleep(Double(5)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard self.isSimulating, !self.isBusy, let target = self.appliedCoordinate else { continue }
                do {
                    try await LocationEngine.perform(.set(target),
                                                    pairingPath: try PairingStore.fileURL().path)
                    failures = 0
                } catch {
                    failures += 1
                    if failures >= 3 {
                        self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                        await self.failSession()
                        self.errorMessage = "定位中断，请检查\(loopbackMode.title)后重传。"
                        return
                    }
                }
            }
        }
    }

    private func failSession() async {
        cancelNavigation()
        keepalive?.cancel()
        keepalive = nil
        cellularFlow = false
        cellularPrompt = nil
        cellularPromptOff = false
        isSimulating = false
        appliedCoordinate = nil
        monitor.stop()
        updateJoystickLoop()
        await LocationEngine.disconnect()
    }

    private func updateJoystickLoop() {
        let deflected = hypot(joystickVector.width, joystickVector.height) > 0.08
        guard isSimulating, !isNavigating, deflected else {
            joystickTask?.cancel()
            joystickTask = nil
            if let applied = appliedCoordinate {
                remember(target: applied, name: selectedName)
            }
            return
        }
        guard joystickTask == nil else { return }
        joystickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await compatSleep(Double(400) / 1000.0)
                guard let self else { return }
                let vector = self.joystickVector
                let magnitude = hypot(vector.width, vector.height)
                guard self.isSimulating, magnitude > 0.08 else {
                    self.joystickTask = nil
                    return
                }
                guard !self.isBusy else { continue }
                let step = self.joystickSpeed * 0.4 * min(magnitude, 1)
                await self.nudge(east: vector.width / magnitude * step,
                                 north: -vector.height / magnitude * step)
            }
        }
    }

    private func nudge(east: Double, north: Double) async {
        guard let current = appliedCoordinate else { return }
        let next = Coordinate(
            latitude: current.latitude + north / 111_320,
            longitude: current.longitude + east / (111_320 * cos(current.latitude * .pi / 180))
        )
        guard next.isValid else { return }
        appliedCoordinate = next
        selected = next
        // With data on the tunnel cannot answer; the watchdog/transmitter picks
        // the new coordinate up once data is off again.
        if cellularFlow && NetworkStatus.cellularDataOn { return }
        do {
            try await LocationEngine.perform(.set(next), pairingPath: try PairingStore.fileURL().path)
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            await failSession()
            errorMessage = "位置微调中断：\(error.localizedDescription)"
        }
    }

    private func ensurePairing() throws {
        guard pairing.hasPairing else {
            throw FakeLocationError.pairingMissing
        }
    }

    private func handle(_ error: Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = lastDiagnostic.isEmpty ? description : description + "\n" + lastDiagnostic
    }

    private func remember(target: Coordinate, name: String) {
        if let data = try? JSONEncoder().encode(target) {
            defaults.set(data, forKey: Keys.lastCoordinate)
        }
        defaults.set(name, forKey: Keys.lastName)
    }

    private func persistFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            defaults.set(data, forKey: Keys.favorites)
        }
    }

    private static func storedCoordinate() -> Coordinate? {
        guard let data = UserDefaults.standard.data(forKey: Keys.lastCoordinate),
              let coordinate = try? JSONDecoder().decode(Coordinate.self, from: data),
              coordinate.isValid else { return nil }
        return coordinate
    }

    private static func storedFavorites() -> [Place] {
        guard let data = UserDefaults.standard.data(forKey: Keys.favorites),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return places.filter { $0.coordinate.isValid }
    }
    #if DEBUG
    /// 仅用于 iOS 兼容性截图：在地图上绘制一条固定路线。
    func installDebugDemoRoute() {
        let start = selected
        let end = Coordinate(latitude: start.latitude + 0.012, longitude: start.longitude + 0.014)
        let middle = Coordinate(latitude: start.latitude + 0.005, longitude: start.longitude + 0.011)
        let points = [start, middle, end]
        let a = CLLocation(latitude: start.latitude, longitude: start.longitude)
        let b = CLLocation(latitude: middle.latitude, longitude: middle.longitude)
        let c = CLLocation(latitude: end.latitude, longitude: end.longitude)
        let d1 = a.distance(from: b)
        let d2 = b.distance(from: c)
        activeRoute = PlannedRoute(mode: .walking, points: points, cumulative: [0, d1, d1 + d2], expectedTravelTime: (d1 + d2) / TravelMode.walking.baseSpeed)
    }
    #endif

}