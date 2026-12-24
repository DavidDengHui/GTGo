import Foundation

/// 本机回环连接方式：
/// - 本地回环：通过 Wi-Fi / 个人热点网卡直连本机开发者服务，不占用系统 VPN；
/// - 三方回环：使用外部回环 VPN 提供的 10.7.0.1 通道。
enum LoopbackMode: String, CaseIterable, Identifiable, Sendable {
    case local

    static let storageKey = "fakeLocation.loopbackMode"

    var id: String { rawValue }

    var title: String { "本地回环" }
    var footer: String { "Wi-Fi 或热点本地回环，不占用系统 VPN。" }

    /// 6.x 固定使用本地回环；5.x 保存的三方回环值不再生效。
    static var current: LoopbackMode { .local }

    static func store(_ mode: LoopbackMode) {
        UserDefaults.standard.set(LoopbackMode.local.rawValue, forKey: storageKey)
    }
}
