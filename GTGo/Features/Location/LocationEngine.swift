import Foundation
#if !targetEnvironment(simulator)
import idevice
import Darwin

/// 通过本机回环直连 lockdownd（62078）→ CoreDeviceProxy → RSD → DVT，
/// 不经过 RemotePairing 49152，也不依赖第三方 VPN。
enum LocationEngine {
    private static let queue = DispatchQueue(label: "com.ddh.blink.dvt", qos: .userInitiated)
    private static let linkLabel = "GTGoLocation"
    private static var tunnel: DirectDeviceTunnel?
    private static var server: OpaquePointer?
    private static var simulation: OpaquePointer?
    private static var failureDetails = ""
    private static var connectedHost: String?

    static func perform(_ command: LocationCommand?, pairingPath: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                failureDetails = ""
                do {
                    try execute(command, pairingPath: pairingPath)
                    continuation.resume()
                } catch {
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
        let openedSession = simulation == nil
        if openedSession { try connect(pairingPath: pairingPath) }
        switch command {
        case .set(let coordinate):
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
        do {
            let opened = try DirectDeviceTunnel.open(pairingPath: pairingPath, label: linkLabel)
            tunnel = opened
            try call(as: .dvtConnectionFailed) {
                remote_server_connect_rsd(opened.adapter, opened.handshake, &server)
            }
            try call(as: .developerImageUnavailable) {
                location_simulation_new(server, &simulation)
            }
            connectedHost = "本机直连"
            failureDetails = ""
        } catch {
            if let linkError = error as? DeviceLinkError {
                failureDetails = linkError.diagnostic
            } else if failureDetails.isEmpty {
                failureDetails = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            cleanup()
            throw error
        }
    }

    private static func call(as failure: FakeLocationError,
                             operation: () -> UnsafeMutablePointer<IdeviceFfiError>?) throws {
        guard let error = operation() else { return }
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
        failureDetails = "\(failure.rawValue): \(category), code \(error.pointee.code), sub \(error.pointee.sub_code)"
        idevice_error_free(error)
        throw failure
    }

    private static func cleanup() {
        if let simulation { location_simulation_free(simulation) }
        simulation = nil
        if let server { remote_server_free(server) }
        server = nil
        if let tunnel {
            tunnel.close()
            self.tunnel = nil
        }
    }
}
#else
enum LocationEngine {
    static func perform(_ command: LocationCommand?, pairingPath: String) async throws {
        throw FakeLocationError.tunnelUnavailable
    }
    static func disconnect() async {}
    static func lastFailureDetails() async -> String { "模拟器环境不支持定位模拟" }
    static func lastConnectedHost() async -> String? { nil }
}
#endif
