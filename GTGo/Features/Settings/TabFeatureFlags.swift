import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case files, attendance, location, sideload

    var id: String { rawValue }

    var storageKey: String { "gt.tab.\(rawValue).enabled" }
    var title: String {
        switch self {
        case .files: return "文件"
        case .attendance: return "人资"
        case .location: return "位置"
        case .sideload: return "侧载"
        }
    }
    var symbol: String {
        switch self {
        case .files: return "folder"
        case .attendance: return "calendar"
        case .location: return "location"
        case .sideload: return "shippingbox"
        }
    }
    var tag: Int {
        switch self {
        case .files: return 0
        case .attendance: return 1
        case .location: return 2
        case .sideload: return 3
        }
    }

    func isEnabled() -> Bool {
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? defaultEnabled
    }

    /// 新装默认值：只启用文件与位置；人资、侧载可在设置中按需开启。
    var defaultEnabled: Bool { self == .files || self == .location }

    func setEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: storageKey)
        NotificationCenter.default.post(name: Notification.Name("GTGoTabFeatureDidChange"),
                                        object: nil,
                                        userInfo: ["tab": rawValue])
    }
}

enum TabFeatureFlags {
    static let settingsTabTag = 4
    private static let orderKey = "gt.tabOrder"
    private static let defaultsVersionKey = "gt.tab.defaults.version"

    /// 新装默认顺序：文件、位置、侧载、人资（设置固定末尾）。
    static let defaultOrder: [AppTab] = [.files, .location, .sideload, .attendance]

    /// 旧版本默认启用侧载；升级时保留这一默认，只有全新安装才隐藏侧载与人资。
    static func migrateDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        let version = defaults.integer(forKey: defaultsVersionKey)
        if version < 2 {
            if version == 0,
               defaults.object(forKey: AppTab.sideload.storageKey) == nil,
               hasExistingAppState(defaults) {
                AppTab.sideload.setEnabled(true)
            }
            defaults.set(2, forKey: defaultsVersionKey)
        }
    }

    private static func hasExistingAppState(_ defaults: UserDefaults) -> Bool {
        let appPrefixes = ["gt.", "sideload.", "fakeLocation.", "hcm.", "punch.", "update.", "GTAccountScope", "blink"]
        let domain = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        if domain.keys.contains(where: { key in
            appPrefixes.contains(where: { key == $0 || key.hasPrefix($0) })
        }) {
            return true
        }
        // 已存在的用户文件（收藏、备份索引、侧载书库/账号/软件源、配对）说明不是全新安装。
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let markers = [
                "GTGo/favorites.json",
                "GTGo/RecentlyDeleted/index.json",
                "Sideload/library.json",
                "Sideload/sources.json",
                "Sideload/accounts.json",
                "Pairing/rp_pairing_file.plist"
            ]
            if markers.contains(where: { FileManager.default.fileExists(atPath: support.appendingPathComponent($0).path) }) {
                return true
            }
        }
        return false
    }

    /// User-defined tab order (drag in settings). Unknown values dropped, new tabs appended.
    static var orderedTabs: [AppTab] {
        let saved = UserDefaults.standard.stringArray(forKey: orderKey) ?? []
        var result = saved.compactMap(AppTab.init(rawValue:))
        for tab in defaultOrder where !result.contains(tab) {
            result.append(tab)
        }
        return result
    }

    static func setOrder(_ tabs: [AppTab]) {
        UserDefaults.standard.set(tabs.map(\.rawValue), forKey: orderKey)
    }

    static var enabledOrderedTabs: [AppTab] {
        orderedTabs.filter { $0.isEnabled() }
    }

    /// Returns the first enabled tab tag in display order.
    static var firstEnabledTag: Int {
        enabledOrderedTabs.first?.tag ?? 0
    }

    static func isEnabled(tag: Int) -> Bool {
        guard let tab = AppTab.allCases.first(where: { $0.tag == tag }) else { return false }
        return tab.isEnabled()
    }
}