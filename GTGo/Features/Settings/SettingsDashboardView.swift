import SwiftUI
import UIKit

struct SettingsDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var appearance: AppearanceStore
    @ObservedObject var blinkModel: BlinkModel

    @State private var orderedTabs: [AppTab] = TabFeatureFlags.orderedTabs
    @State private var tabFlags: [AppTab: Bool] = [:]
    @State private var showMinTabAlert = false
    @State private var showPermissionSheet = false
    @State private var showUpdateSheet = false
    @State private var showPairingSheet = false
    @State private var blockedSideloadApps: [String] = []
    @State private var confirmRestart = false
    @State private var settingsTab: AppTab?
    @State private var showShortcutMenu = false
    @AppStorage("gt.pendingRestart") private var pendingRestart = false
    #if DEBUG
    @State private var debugShowAttendanceSettings = false
    @State private var debugShowFileSettings = false
    #endif

    @ObservedObject private var updater = AppUpdateService.shared
    @AppStorage(AppUpdateService.includeBetaKey) private var includeBeta = false

    var body: some View {
        List {
            if pendingRestart {
                restartSection
            }
            featureSection

            Section("关于") {
                CompatLabeledContent("应用", value: "GT Go")
                CompatLabeledContent("名称", value: "GT Go")
                CompatLabeledContent("包名", value: Bundle.main.bundleIdentifier ?? "com.ddh.GTGo")
                Button {
                    showUpdateSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Text("版本")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(versionText)
                            .foregroundStyle(.secondary)
                        if updater.shouldShowUpdateDot {
                            Circle()
                                .fill(Theme.red)
                                .frame(width: 8, height: 8)
                        }
                        rowChevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    showPermissionSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Text("权限")
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        rowChevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .compatBottomContentMargin(64)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for tab in AppTab.allCases {
                tabFlags[tab] = tab.isEnabled()
            }
            orderedTabs = TabFeatureFlags.orderedTabs
            blinkModel.refresh()
            if router.showDevicePairing {
                router.showDevicePairing = false
                if pairingEntryEnabled { showPairingSheet = true }
            }
            if router.pendingPermissionSheet {
                router.pendingPermissionSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { showPermissionSheet = true }
            }
            if let pending = router.pendingSettingsTab {
                router.pendingSettingsTab = nil
                settingsTab = pending
            }
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_SHORTCUT_MENU"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showShortcutMenu = true }
            }
            if env["GT_SHOW_PERMISSIONS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showPermissionSheet = true }
            }
            if env["GT_OPEN_TUNNEL"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugShowAttendanceSettings = true }
            }
            if env["GT_OPEN_FILE_SETTINGS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugShowFileSettings = true }
            }
            if env["GT_OPEN_LOCATION_SETTINGS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { settingsTab = .location }
            }
            if env["GT_OPEN_SIDELOAD_SETTINGS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { settingsTab = .sideload }
            }
            if env["GT_OPEN_PAIRING"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showPairingSheet = true }
            }
            if env["GT_OPEN_UPDATE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showUpdateSheet = true }
            }
            #endif
        }
        #if DEBUG
        .compatNavigationDestination(isPresented: $debugShowAttendanceSettings) {
            AttendanceSettingsView()
        }
        .compatNavigationDestination(isPresented: $debugShowFileSettings) {
            FileSettingsView()
        }
        #endif
        .compatOnChange(of: router.pendingSettingsTab) { _, pending in
            guard let pending else { return }
            router.pendingSettingsTab = nil
            settingsTab = pending
        }
        .compatOnChange(of: router.showDevicePairing) { _, show in
            guard show else { return }
            router.showDevicePairing = false
            if pairingEntryEnabled { showPairingSheet = true }
        }
        .compatOnChange(of: router.pendingPermissionSheet) { _, pending in
            guard pending else { return }
            router.pendingPermissionSheet = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { showPermissionSheet = true }
        }
        .compatNavigationDestination(isPresented: $showShortcutMenu) {
            ShortcutMenuSettingsView()
        }
        .compatNavigationDestination(item: $settingsTab) { tab in
            switch tab {
            case .files:
                FileSettingsView()
            case .attendance:
                AttendanceSettingsView()
            case .location:
                BlinkSettingsView(model: blinkModel, embedded: true)
                    .navigationTitle("位置设置")
            case .sideload:
                SideloadSettingsView()
            }
        }
        .sheet(isPresented: $showPermissionSheet) {
            PermissionSheetView()
        }
        .sheet(isPresented: $showUpdateSheet) {
            UpdateSheetView()
        }
        .sheet(isPresented: $showPairingSheet) {
            DevicePairingSheetView(pairing: blinkModel.pairing) {
                blinkModel.refresh()
            }
        }
        .alert("重启应用？", isPresented: $confirmRestart) {
            Button("立即重启", role: .destructive) {
                pendingRestart = false
                router.relaunch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("按新开关与顺序重建标签栏。")
        }
        .alert("至少保留一个功能", isPresented: $showMinTabAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("至少保留一个功能标签。")
        }
        .alert("无法关闭侧载", isPresented: Binding(
            get: { !blockedSideloadApps.isEmpty },
            set: { if !$0 { blockedSideloadApps = [] } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请先卸载 GT Go 侧载的应用：\(blockedSideloadApps.joined(separator: "、"))。")
        }
    }

    private var pairingEntryEnabled: Bool {
        let location = tabFlags[.location] ?? AppTab.location.isEnabled()
        let sideload = tabFlags[.sideload] ?? AppTab.sideload.isEnabled()
        return location || sideload
    }

    // MARK: - 重启入口

    private var restartSection: some View {
        Section {
            Button {
                confirmRestart = true
            } label: {
                Label("设置已变更，需重启", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            }
        }
    }

    // MARK: - 功能（开关 + 排序）

    private var featureSection: some View {
        Section {
            ForEach(orderedTabs) { tab in
                let enabled = tabFlags[tab] ?? tab.isEnabled()
                let isFirst = orderedTabs.first == tab
                HStack(spacing: 12) {
                    Button { pinTabTop(tab) } label: {
                        Image(systemName: "arrow.up.to.line")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isFirst ? .secondary.opacity(0.35) : Theme.accent)
                            .frame(width: 44, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isFirst)
                    .accessibilityLabel("置顶\(tab.title)")
                    .accessibilityIdentifier("tabPin-\(tab.rawValue)")
                    Image(systemName: tab.symbol)
                        .frame(width: 26)
                        .foregroundStyle(enabled ? Theme.accent : .secondary)
                    Text(tab.title)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Toggle(tab.title, isOn: Binding(
                        get: { tabFlags[tab] ?? tab.isEnabled() },
                        set: { newValue in
                            if tab == .sideload && !newValue {
                                let installedBlockers = SideloadManager.shared.installedGTGoAppNames()
                                let subAppBlockers = SubAppManager.shared.apps.map(\.name)
                                let blockers = installedBlockers + subAppBlockers
                                if !blockers.isEmpty {
                                    blockedSideloadApps = blockers
                                    tabFlags[tab] = true
                                    return
                                }
                            }
                            var flags = tabFlags
                            flags[tab] = newValue
                            let onCount = flags.values.filter { $0 }.count
                            if !newValue && onCount == 0 {
                                showMinTabAlert = true
                                tabFlags[tab] = true
                                return
                            }
                            tabFlags = flags
                            tab.setEnabled(newValue)
                            pendingRestart = true
                        }
                    ))
                    .labelsHidden()
                    rowChevron
                        .opacity(enabled ? 1 : 0.25)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard enabled else { return }
                    settingsTab = tab
                }
            }
            Button {
                showShortcutMenu = true
            } label: {
                HStack(spacing: 12) {
                    Color.clear
                        .frame(width: 44, height: 28)
                    Image(systemName: "contextualmenu.and.cursorarrow")
                        .frame(width: 26)
                        .foregroundStyle(Theme.accent)
                    Text("应用快捷菜单")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    rowChevron
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if pairingEntryEnabled {
                Button {
                    showPairingSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Color.clear
                            .frame(width: 44, height: 28)
                        Image(systemName: "link.badge.plus")
                            .frame(width: 26)
                            .foregroundStyle(Theme.accent)
                        Text("设备配对")
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Text(blinkModel.pairing.supportsDirectLink ? "已配对" : (blinkModel.pairing.hasPairing ? "需经典配对" : "未配对"))
                            .foregroundStyle(.secondary)
                        rowChevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                Color.clear
                    .frame(width: 44, height: 28)
                Image(systemName: "circle.lefthalf.filled")
                    .frame(width: 26)
                    .foregroundStyle(Theme.accent)
                Text("色彩模式")
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if #available(iOS 16.0, *) {
                    Picker("色彩模式", selection: $appearance.mode) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("appearancePicker")
                } else {
                    Menu {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Button {
                                appearance.mode = mode
                            } label: {
                                Label(mode.title, systemImage: appearance.mode == mode ? "checkmark" : "")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(appearance.mode.title)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("appearancePicker")
                }
            }
        } header: {
            Text("功能")
        } footer: {
            Text("点箭头置顶，点行进入设置；修改后重启。")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pinTabTop(_ tab: AppTab) {
        guard let index = orderedTabs.firstIndex(of: tab), index > 0 else { return }
        withAnimation(.snappy(duration: 0.2)) {
            var updated = orderedTabs
            updated.remove(at: index)
            updated.insert(tab, at: 0)
            orderedTabs = updated
        }
        TabFeatureFlags.setOrder(orderedTabs)
        pendingRestart = true
    }

    /// 完整版本号本身已含构建号（如 4.7.0-beta.118），不再重复追加 (build)。
    private var versionText: String { model.version }

    /// 与「功能设置」NavigationLink 同款的右箭头（caption 12pt semibold / tertiary）。
    private var rowChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
    }
}
