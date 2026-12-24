import Foundation
#if !targetEnvironment(simulator)
import idevice
#endif

// Derived in part from Locus / Aurora Location, MIT licensed.
// Connects to the device's own developer service through the selected loopback
// mode: local loopback (127.0.0.1 via idevice's iOS local-loopback transport) or
// third-party loopback VPN (10.7.0.1:49152), then drives DVT location simulation
// over RemotePairing + RSD.
#if !targetEnvironment(simulator)
enum LocationEngine {
    private static let queue = DispatchQueue(label: "com.ddh.blink.dvt", qos: .userInitiated)
    private static let hostName = "Blink"
    private static var adapter: OpaquePointer?
    private static var handshake: OpaquePointer?
    private static var server: OpaquePointer?
    private static var simulation: OpaquePointer?
    private static var failureDetails = ""
    private static var tunnelStage: String?
    // Last host that completed a full handshake; survives session cleanup so a
    // probe-only connect can still report which address worked.
    private static var connectedHost: String?

    static func perform(_ command: LocationCommand?, pairingPath: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                failureDetails = ""
                tunnelStage = nil
                do {
                    try execute(command, pairingPath: pairingPath)
                    continuation.resume()
                } catch {
                    // A retained session can outlive its tunnel (VPN teardown or
                    // interface recreation): reconnect once and retry before failing.
                    cleanup()
                    do {
                        try execute(command, pairingPath: pairingPath)
                        continuation.resume()
                    } catch {
                        cleanup()
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private static func execute(_ command: LocationCommand?, pairingPath: String) throws {
        if case .set(let coordinate) = command, !coordinate.isValid {
            throw FakeLocationError.invalidCoordinate
        }
        // DVT requires a live connection for the simulated location to persist.
        let openedSession = simulation == nil
        if openedSession { try connect(pairingPath: pairingPath) }
        switch command {
        case .set(let coordinate):
            // Commands carry map (GCJ-02) coordinates; CoreLocation re-adds the
            // China shift on output, so the wire value must be WGS-84.
            let wgs = CoordinateTransform.gcj02ToWgs84(coordinate)
            try call(as: .locationSimulationFailed) {
                location_simulation_set(simulation, wgs.latitude, wgs.longitude)
            }
        case .clear:
            try call(as: .clearSimulationFailed) {
                location_simulation_clear(simulation)
            }
            cleanup()
        case nil:
            if openedSession { cleanup() }
        }
    }

    static func disconnect() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                cleanup()
                continuation.resume()
            }
        }
    }

    static func lastFailureDetails() async -> String {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: failureDetails) }
        }
    }

    static func lastConnectedHost() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: connectedHost) }
        }
    }


    private static func connect(pairingPath: String) throws {
        var lastError: Error?
        var attempts: [String] = []
        for host in NetworkStatus.candidateHosts {
            do {
                try connect(host: host, pairingPath: pairingPath)
                return
            } catch {
                cleanup()
                attempts.append("\(host): \(failureDetails)")
                lastError = error
            }
        }
        failureDetails = attempts.joined(separator: " | ")
        throw lastError ?? FakeLocationError.tunnelUnavailable
    }

    private static func connect(host: String, pairingPath: String) throws {
        idevice_set_global_timeout(10)
        var pairing: OpaquePointer?
        try call(as: .pairingInvalid) {
            pairingPath.withCString { rp_pairing_file_read($0, &pairing) }
        }
        guard let pairing else { throw FakeLocationError.pairingInvalid }
        defer { rp_pairing_file_free(pairing) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(NetworkStatus.tunnelPort).bigEndian
        guard host.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw FakeLocationError.tunnelUnavailable
        }
        try call(as: .tunnelUnavailable) {
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    aurora_tunnel_create_rppairing_with_progress($0,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        hostName, pairing, nil, nil, &adapter, &handshake) { stage, completed in
                            let name: String
                            switch stage {
                            case 1: name = "pairing-tcp"
                            case 2: name = "pairing-verify"
                            case 3: name = "listener-create"
                            case 4: name = "tunnel-tcp"
                            case 5: name = "tls-psk"
                            case 6: name = "adapter-connect"
                            case 7: name = "rsd-handshake"
                            default: return
                            }
                            // Native callbacks finish before this serialized FFI call returns.
                            LocationEngine.tunnelStage = completed ? nil : name
                        }
                }
            }
        }
        // Pair-verify may refresh long-term keys in place; keep the updated file.
        if let data = try? PairingStore.serialize(pairing) {
            try? data.write(to: URL(fileURLWithPath: pairingPath),
                            options: [.atomic, .completeFileProtection])
        }
        try call(as: .dvtConnectionFailed) {
            remote_server_connect_rsd(adapter, handshake, &server)
        }
        try call(as: .developerImageUnavailable) {
            location_simulation_new(server, &simulation)
        }
        connectedHost = host
    }

    private static func call(as failure: FakeLocationError,
                             operation: () -> UnsafeMutablePointer<IdeviceFfiError>?) throws {
        do {
            try checked(operation(), as: failure)
        } catch {
            if tunnelStage != nil {
                self.tunnelStage = nil
            }
            throw error
        }
    }

    private static func checked(_ error: UnsafeMutablePointer<IdeviceFfiError>?,
                                as failure: FakeLocationError) throws {
        guard let error else { return }
        // Peer messages may contain private data. Expose only categories and numeric codes.
        let message = error.pointee.message.flatMap { String(validatingUTF8: $0) }?.lowercased() ?? ""
        let category: String
        if message.contains("connection refused") || message.contains("connectionrefused") {
            category = "连接被拒绝"
        } else if message.contains("timeout") || message.contains("timed out") || message.contains("timedout") {
            category = "超时"
        } else if message.contains("connection reset") || message.contains("connectionreset") {
            category = "连接被复位"
        } else if message.contains("unexpectedeof") || message.contains("failed to fill whole buffer") {
            category = "连接提前关闭"
        } else if message.contains("networkunreachable") || message.contains("network is unreachable") {
            category = "网络不可达"
        } else if message.contains("hostunreachable") || message.contains("no route to host") {
            category = "主机不可达"
        } else if message.contains("notconnected") || message.contains("not connected") {
            category = "连接已断开"
        } else if message.contains("brokenpipe") || message.contains("broken pipe") {
            category = "连接写入中断"
        } else if message.contains("permissiondenied") || message.contains("permission denied") {
            category = "系统拒绝访问"
        } else {
            category = "其他协议错误"
        }
        let stage = tunnelStage ?? (message.contains("tls tunnel:") ? "tunnel-tcp" :
            (message.contains("connect:") ? "pairing-tcp" : "unspecified"))
        failureDetails = "\(failure.rawValue): \(category), code \(error.pointee.code), sub \(error.pointee.sub_code), stage \(stage)"
        idevice_error_free(error)
        throw failure
    }

    private static func cleanup() {
        // LocationSimulation BORROWS RemoteServer. Free in reverse dependency order.
        if let simulation { location_simulation_free(simulation) }
        simulation = nil
        if let server { remote_server_free(server) }
        server = nil
        if let handshake { rsd_handshake_free(handshake) }
        handshake = nil
        if let adapter { adapter_free(adapter) }
        adapter = nil
    }
}
#endif

#if targetEnvironment(simulator)
enum LocationEngine {
    static func perform(_ command: LocationCommand?, pairingPath: String) async throws {
        throw FakeLocationError.tunnelUnavailable
    }
    static func disconnect() async {}
    static func lastFailureDetails() async -> String { "模拟器环境不支持定位模拟" }
    static func lastConnectedHost() async -> String? { nil }
}
#endif
