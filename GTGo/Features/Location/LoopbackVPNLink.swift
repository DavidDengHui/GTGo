import Darwin
import UIKit

// LocalDevVPN handles localdevvpn://enable|disable?scheme=X by starting or
// stopping its tunnel, then reopening X:// about a second later. canOpenURL is
// unreliable here: inside LiveContainer it consults the host's query whitelist,
// not the guest's, so installation is judged by whether open() succeeds.
enum LoopbackVPNLink {
    static let providerScheme = "localdevvpn"
    static let callbackScheme = "gtgo"
    private static let appStoreLink = URL(string: "https://apps.apple.com/app/id6755608044")!

    static var isLiveContainer: Bool {
        ProcessInfo.processInfo.environment["LC_HOME_PATH"] != nil
    }

    // A guest's own URL scheme is not registered system-wide by LiveContainer,
    // so the callback smuggles a livecontainer-launch deep link through the
    // scheme parameter. LocalDevVPN appends "://" to that value, which lands in
    // the harmless trailing lc-pad query item.
    static var callbackSchemeValue: String {
        guard isLiveContainer, let host = liveContainerHostScheme else { return callbackScheme }
        let payload = Data("\(callbackScheme)://vpn".utf8).base64EncodedString()
        // LC matches bundle-name against the guest's .app folder name, not CFBundleIdentifier.
        let bundleName = Bundle.main.bundleURL.lastPathComponent
        return "\(host)://livecontainer-launch?bundle-name=\(bundleName)&open-url=\(payload)&lc-pad="
    }

    private static var liveContainerHostScheme: String? {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "lcAppUrlScheme") else { return nil }
        return symbol.assumingMemoryBound(to: NSString?.self).pointee as String?
    }

    private static func providerURL(action: String) -> URL? {
        var components = URLComponents()
        components.scheme = providerScheme
        components.host = action
        components.queryItems = [URLQueryItem(name: "scheme", value: callbackSchemeValue)]
        return components.url
    }

    @MainActor
    static func enable() async -> Bool {
        guard let url = providerURL(action: "enable") else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func disable() async -> Bool {
        guard let url = providerURL(action: "disable") else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func openAppStore() async {
        _ = await UIApplication.shared.open(appStoreLink)
    }
}
