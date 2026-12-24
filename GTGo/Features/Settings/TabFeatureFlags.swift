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

    /// 新装默认值：文件/位置/侧载启用，人资默认不启用。
    var defaultEnabled: Bool { self != .attendance }

    func setEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: storageKey)
    }
}

enum TabFeatureFlags {
    static let settingsTabTag = 4
    private static let orderKey = "gt.tabOrder"

    /// 新装默认顺序：文件、位置、侧载、人资（设置固定末尾）。
    static let defaultOrder: [AppTab] = [.files, .location, .sideload, .attendance]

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