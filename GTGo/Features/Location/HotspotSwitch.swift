import UIKit
import Foundation

// iOS exposes no API for toggling Personal Hotspot. A bundled, Apple-signed
// single-action shortcut (Set Personal Hotspot - Toggle) provides automation
// via x-callback-url; one shortcut handles both turning on and off.
enum HotspotSwitch {
    static let shortcutName = "HotspotToggle"
    static let autoKey = "fakeLocation.autoHotspot"
    static let preparedKey = "fakeLocation.hotspotShortcutPrepared"
    static let ownedKey = "fakeLocation.hotspotOwnedByApp"

    static var autoEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: autoKey) != nil else { return true }
            return defaults.bool(forKey: autoKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoKey) }
    }

    static var shortcutPrepared: Bool {
        get { UserDefaults.standard.bool(forKey: preparedKey) }
        set { UserDefaults.standard.set(newValue, forKey: preparedKey) }
    }

    static var ownsHotspot: Bool {
        get { UserDefaults.standard.bool(forKey: ownedKey) }
        set { UserDefaults.standard.set(newValue, forKey: ownedKey) }
    }

    static var bundledURL: URL? {
        Bundle.main.url(forResource: shortcutName, withExtension: "shortcut")
    }

    private static var successURL: String {
        LiveContainerBridge.callbackSchemeValue
    }

    @MainActor
    static func run() async -> Bool {
        guard let encodedName = shortcutName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedSuccess = successURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(encodedName)&x-success=\(encodedSuccess)&x-cancel=\(encodedSuccess)&x-error=\(encodedSuccess)")
        else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func install() async -> Bool {
        guard let url = bundledURL else { return false }
        let ok = await UIApplication.shared.open(url)
        if ok { shortcutPrepared = true }
        return ok
    }

    static var hasHotspotInterface: Bool {
        LocalLoopback.interfaces().contains { $0.name.hasPrefix("bridge") }
    }
}
