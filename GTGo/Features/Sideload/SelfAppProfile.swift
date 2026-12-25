import Foundation

/// 当前运行中的 GT Go 的签名信息（来自 embedded.mobileprovision）。
struct SelfAppProfileInfo: Sendable {
    let bundleIdentifier: String?
    let teamIdentifier: String?
    let expirationDate: Date?
    let applicationIdentifier: String?
}

enum SelfAppProfile {
    static func current(bundle: Bundle = .main) -> SelfAppProfileInfo {
        var team: String?
        var expiry: Date?
        var appIdentifier: String?
        var identifier: String?
        if let profileURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: profileURL),
           let xmlStart = data.range(of: Data("<?xml".utf8)),
           let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards,
                                   in: xmlStart.lowerBound..<data.endIndex) {
            let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
            if let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] {
                if let teams = plist["TeamIdentifier"] as? [String], let first = teams.first, !first.isEmpty {
                    team = first
                }
                expiry = plist["ExpirationDate"] as? Date
                if let entitlements = plist["Entitlements"] as? [String: Any] {
                    appIdentifier = entitlements["application-identifier"] as? String
                    if let appID = appIdentifier, let dot = appID.firstIndex(of: ".") {
                        identifier = String(appID[appID.index(after: dot)...])
                    }
                }
            }
        }
        if identifier == nil { identifier = bundle.bundleIdentifier }
        return SelfAppProfileInfo(bundleIdentifier: identifier,
                                  teamIdentifier: team,
                                  expirationDate: expiry,
                                  applicationIdentifier: appIdentifier)
    }
}
