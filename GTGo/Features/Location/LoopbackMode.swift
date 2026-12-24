import Foundation

/// 本机回环连接方式：
/// - 本地回环：通过 Wi-Fi / 个人热点网卡直连本机开发者服务，不占用系统 VPN；
/// - 三方回环：使用外部回环 VPN 提供的 10.7.0.1 通道。
enum LoopbackMode: String, CaseIterable, Identifiable, Sendable {
    case local
    case thirdParty

    static let storageKey = "fakeLocation.loopbackMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "本地回环"
        case .thirdParty: return "三方回环"
        }
    }

    var footer: String {
        switch self {
        case .local: return "无需第三方 VPN，需连接 Wi-Fi 或开启个人热点。"
        case .thirdParty: return "使用 LocalDevVPN 本机通道，支持自动启停。"
        }
    }

    static var current: LoopbackMode {
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? ""
        return LoopbackMode(rawValue: raw) ?? .local
    }

    static func store(_ mode: LoopbackMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: storageKey)
    }
}
