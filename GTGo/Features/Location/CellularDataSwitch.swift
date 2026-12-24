import UIKit

// iOS exposes no API for toggling cellular data. Two bundled, Apple-signed
// single-action shortcuts (Set Cellular Data off / on) provide full automation
// via x-callback-url; without them the flow guides manual toggles and detects
// the change through NWPathMonitor.
enum CellularDataSwitch {
    static let modeKey = "fakeLocation.cellularMode"

    // Shortcuts imports name the file basename, ignoring WFWorkflowName.
    static func name(turnOn: Bool) -> String {
        turnOn ? "CellularDataOn" : "CellularDataOff"
    }

    static var automationEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: modeKey) != nil else { return false }
        return defaults.string(forKey: modeKey) != "manual"
    }

    static func bundledURL(turnOn: Bool) -> URL? {
        Bundle.main.url(forResource: turnOn ? "CellularDataOn" : "CellularDataOff",
                        withExtension: "shortcut")
    }

    // Inside LiveContainer the guest scheme is not registered system-wide, so
    // the return trip must ride the host's livecontainer-launch deep link.
    private static var successURL: String {
        LiveContainerBridge.callbackSchemeValue
    }

    @MainActor
    static func run(turnOn: Bool) async -> Bool {
        guard automationEnabled else { return false }
        guard let encodedName = name(turnOn: turnOn).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedSuccess = successURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(encodedName)&x-success=\(encodedSuccess)&x-cancel=\(encodedSuccess)&x-error=\(encodedSuccess)")
        else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func install(turnOn: Bool) async -> Bool {
        guard let url = bundledURL(turnOn: turnOn) else { return false }
        return await UIApplication.shared.open(url)
    }
}
