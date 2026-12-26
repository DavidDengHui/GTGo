import SwiftUI

enum ShortcutAction: String, CaseIterable, Identifiable {
    case latestChat
    case latestProcess
    case latestMedia
    case search
    case favorites
    case browse
    case web
    case quickAttendance
    case selfFieldwork
    case location
    case renew
    case appList

    var id: String { rawValue }

    var title: String {
        switch self {
        case .latestChat: return "最新聊天文件"
        case .latestProcess: return "最新流程附件"
        case .latestMedia: return "最新图片媒体"
        case .search: return "广铁通搜索"
        case .favorites: return "我的收藏"
        case .browse: return "浏览目录"
        case .web: return "人资主页"
        case .quickAttendance: return "快捷人资"
        case .selfFieldwork: return "移动签到"
        case .location: return "位置模拟"
        case .renew: return "一键续签"
        case .appList: return "应用列表"
        }
    }

    var symbol: String {
        switch self {
        case .latestChat: return "bubble.left.and.bubble.right.fill"
        case .latestProcess: return "doc.text.fill"
        case .latestMedia: return "photo.stack"
        case .search: return "magnifyingglass"
        case .favorites: return "star.fill"
        case .browse: return "folder"
        case .web: return "calendar"
        case .quickAttendance: return "checkmark.seal"
        case .selfFieldwork: return "figure.walk"
        case .location: return "location"
        case .renew: return "arrow.triangle.2.circlepath"
        case .appList: return "square.grid.2x2.fill"
        }
    }

    var requiredTab: AppTab? {
        switch self {
        case .latestChat, .latestProcess, .latestMedia, .browse: return .files
        case .search, .favorites: return .files
        case .web, .selfFieldwork: return .attendance
        case .quickAttendance, .appList: return nil
        case .location: return .location
        case .renew: return .sideload
        }
    }

    var shortcutType: String { "com.ddh.GTGo.action.\(rawValue)" }

    func toPendingAction() -> PendingAction? {
        switch self {
        case .latestChat: return .latestChat
        case .latestProcess: return .latestProcess
        case .latestMedia: return .latestMedia
        case .search: return .search
        case .favorites: return .favorites
        case .browse: return .browse
        case .selfFieldwork: return .openHCMPage(.mobileSignIn)
        case .renew: return .renewSideload(bundleID: SideloadQuickTarget.current)
        case .appList: return .openSubApps
        case .web, .location, .quickAttendance: return nil
        }
    }

    /// Returns true if the action requires an enabled tab that is currently disabled.
    func isDisabledByFeatureFlag() -> Bool {
        guard let tab = requiredTab else { return false }
        return !tab.isEnabled()
    }
}

/// Persisted list of shortcut action identifiers for the home-screen quick menu.
enum ShortcutMenuStore {
    private static let key = "gt.shortcutMenu"

    static var enabledActions: [ShortcutAction] {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: key) else { return defaultActions }
            let legacyDefault = [ShortcutAction.latestChat, .latestProcess, .latestMedia, .location].map(\.rawValue)
            if raw == legacyDefault { return defaultActions }
            return raw.compactMap(ShortcutAction.init(rawValue:))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.rawValue), forKey: key)
            apply()
        }
    }

    static var defaultActions: [ShortcutAction] {
        [.latestChat, .latestProcess, .renew, .location]
    }

    /// Apply the current selection as UIApplicationShortcutItems.
    static func apply() {
        let actions = enabledActions.filter { !$0.isDisabledByFeatureFlag() }
        let items = actions.map { action -> UIApplicationShortcutItem in
            UIApplicationShortcutItem(
                type: action.shortcutType,
                localizedTitle: action.title,
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: action.symbol),
                userInfo: nil
            )
        }
        UIApplication.shared.shortcutItems = items.isEmpty ? nil : items
    }
}

struct ShortcutMenuSettingsView: View {
    @State private var rows: [ShortcutAction] = Self.makeRows()
    @State private var selectedCount: Int = ShortcutMenuStore.enabledActions.count
    @State private var showMaxHint = false

    private let maxCount = 4

    private static func makeRows() -> [ShortcutAction] {
        let selected = ShortcutMenuStore.enabledActions
        return selected + ShortcutAction.allCases.filter { !selected.contains($0) }
    }

    private var selectedActions: [ShortcutAction] { Array(rows.prefix(selectedCount)) }
    private var availableActions: [ShortcutAction] { Array(rows.dropFirst(selectedCount)) }

    var body: some View {
        List {
            Section {
                ForEach(selectedActions) { action in
                    row(action, isSelected: true)
                }
            } header: {
                Text("已添加（最多 \(maxCount) 个）")
            } footer: {
                Text("点箭头置顶，点 − 移除。")
            }

            Section {
                if availableActions.isEmpty {
                    Button {
                        // no-op: all actions already in the menu
                    } label: {
                        HStack {
                            Spacer()
                            Text("全部快捷操作均已添加")
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .disabled(true)
                }
                ForEach(availableActions) { action in
                    row(action, isSelected: false)
                }
            } header: {
                Text("可选操作")
            } footer: {
                Text("点 + 添加，点箭头置顶。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("应用快捷菜单")
        .navigationBarTitleDisplayMode(.inline)
        .alert("最多添加 \(maxCount) 个", isPresented: $showMaxHint) {
            Button("好", role: .cancel) {}
        } message: {
            Text("最多显示 \(maxCount) 项，请先移除。")
        }
    }

    private func row(_ action: ShortcutAction, isSelected: Bool) -> some View {
        let disabled = !isSelected && action.isDisabledByFeatureFlag()
        let currentIndex = rows.firstIndex(of: action) ?? 0
        let canPin = isSelected ? currentIndex > 0 : currentIndex > selectedCount
        return HStack(spacing: 12) {
            Button { pinToTop(action, isSelected: isSelected) } label: {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canPin ? Theme.accent : Color.secondary.opacity(0.35))
                    .frame(width: 44, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canPin)
            .accessibilityLabel("置顶\(action.title)")
            .accessibilityIdentifier("shortcutPin-\(action.rawValue)")

            Image(systemName: action.symbol)
                .frame(width: 24)
                .foregroundStyle(disabled ? .secondary : Theme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .foregroundStyle(disabled ? .secondary : .primary)
                if disabled, let tab = action.requiredTab {
                    Text("需要启用「\(tab.title)」功能")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                if isSelected {
                    remove(action)
                } else {
                    add(action, disabled: disabled)
                }
            } label: {
                Image(systemName: isSelected ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(isSelected ? Color.red : (disabled ? Color.secondary : Theme.accent))
                    .frame(width: 44, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(disabled)
            .accessibilityLabel(isSelected ? "移除\(action.title)" : "添加\(action.title)")
        }
        .contentShape(Rectangle())
        .opacity(disabled ? 0.55 : 1)
    }

    // MARK: - 增删

    private func add(_ action: ShortcutAction, disabled: Bool) {
        guard !disabled else { return }
        if selectedCount >= maxCount {
            showMaxHint = true
            return
        }
        guard let idx = rows.firstIndex(of: action), idx >= selectedCount else { return }
        withAnimation(.snappy(duration: 0.25)) {
            rows.remove(at: idx)
            rows.insert(action, at: selectedCount)
            selectedCount += 1
        }
        persist()
    }

    private func remove(_ action: ShortcutAction) {
        guard let idx = rows.firstIndex(of: action), idx < selectedCount else { return }
        withAnimation(.snappy(duration: 0.25)) {
            rows.remove(at: idx)
            rows.append(action)
            selectedCount -= 1
        }
        persist()
    }

    // MARK: - 置顶

    private func pinToTop(_ action: ShortcutAction, isSelected: Bool) {
        guard let index = rows.firstIndex(of: action) else { return }
        if isSelected {
            guard index > 0, index < selectedCount else { return }
            withAnimation(.snappy(duration: 0.2)) {
                rows.remove(at: index)
                rows.insert(action, at: 0)
            }
        } else {
            guard index > selectedCount else { return }
            withAnimation(.snappy(duration: 0.2)) {
                rows.remove(at: index)
                rows.insert(action, at: selectedCount)
            }
        }
        persist()
    }

    private func persist() {
        ShortcutMenuStore.enabledActions = selectedActions
    }
}
