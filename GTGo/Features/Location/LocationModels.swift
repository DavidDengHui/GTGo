import CoreLocation
import Foundation

struct Coordinate: Codable, Equatable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    var label: String { String(format: "%.5f, %.5f", latitude, longitude) }

    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static let beijing = Coordinate(latitude: 39.90919, longitude: 116.39746)
    static let guangzhouRailway = Coordinate(latitude: 23.12435, longitude: 113.30047)

    static func parse(_ text: String) -> Coordinate? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard parts.count == 2, let latitude = Double(parts[0]), let longitude = Double(parts[1]) else { return nil }
        let coordinate = Coordinate(latitude: latitude, longitude: longitude)
        return coordinate.isValid ? coordinate : nil
    }
}

extension Coordinate {
    static func observedLocation(_ location: CLLocation, now: Date = Date()) -> Coordinate? {
        let coordinate = Coordinate(latitude: location.coordinate.latitude,
                                    longitude: location.coordinate.longitude)
        guard coordinate.isValid, location.horizontalAccuracy.isFinite,
              location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSince(now)) <= 30 else { return nil }
        return coordinate
    }
}

struct Place: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    let coordinate: Coordinate
    var createdAt = Date()
}

enum LocationCommand: Equatable, Sendable {
    case set(Coordinate)
    case clear

    var coordinate: Coordinate? {
        if case .set(let coordinate) = self { return coordinate }
        return nil
    }
}

enum FakeLocationError: String, LocalizedError, Sendable {
    case invalidCoordinate
    case busy
    case pairingMissing
    case classicPairingRequired
    case pairingInvalid
    case pairingFailed
    case pairingCancelled
    case pairingSaveFailed
    case importFailed
    case wifiRequired
    case tunnelUnavailable
    case dvtConnectionFailed
    case developerImageUnavailable
    case locationSimulationFailed
    case clearSimulationFailed
    case storageFailed

    var errorDescription: String? {
        switch self {
        case .invalidCoordinate:
            return "坐标无效，请检查纬度和经度。"
        case .busy:
            return "正在处理，请稍后再试。"
        case .pairingMissing:
            return "请先完成设备配对。"
        case .classicPairingRequired:
            return "免 VPN 直连需要经典配对文件，请在设置→设备配对导入。"
        case .pairingInvalid:
            return "配对文件无效或已过期。"
        case .pairingFailed:
            return "配对未完成，请检查本地网络权限。"
        case .pairingCancelled:
            return "配对已取消。"
        case .pairingSaveFailed:
            return "配对文件保存失败，请解锁后重试。"
        case .importFailed:
            return "不是有效的 RPPairing 文件。"
        case .wifiRequired:
            return "本机配对需要 Wi-Fi。"
        case .tunnelUnavailable:
            return "无法连接本机回环服务，请检查回环方式与网络。"
        case .dvtConnectionFailed:
            return "无法连接定位服务，请检查开发者模式与回环连接。"
        case .developerImageUnavailable:
            return "DDI 未挂载，请用 Xcode 连接。"
        case .locationSimulationFailed:
            return "定位指令没有完成，请重试。"
        case .clearSimulationFailed:
            return "恢复定位未完成，请检查回环连接。"
        case .storageFailed:
            return "本地存储读写失败。"
        }
    }
}
