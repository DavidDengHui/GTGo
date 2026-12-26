import SwiftUI
import UIKit

struct SubAppIconView: View {
    let app: SubAppRecord
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let url = SubAppStore.iconURL(for: app), let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(String(app.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

/// 安装 IPA 时选择：独立应用（Apple ID 重签）或子应用（保留原始 Bundle ID，不占签名名额）。
struct InstallChoiceSheet: View {
    @ObservedObject var manager: SideloadManager
    @ObservedObject var subApps: SubAppManager
    let request: SubAppInstallChoiceRequest
    @Environment(\.dismiss) private var dismiss
    @State private var installingSubApp = false
    @State private var localError: String?
    @State private var showDuplicateChoice = false

    private var items: [SideloadedIPA] {
        request.itemIDs.compactMap { id in manager.library.first(where: { $0.id == id }) }
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    if items.isEmpty {
                        Text("安装包已不在 IPA 书库中")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(items) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "shippingbox.fill")
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    Text("\(item.bundleIdentifier) · \(item.version)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("安装包")
                }

                Section {
                    Button {
                        installIndependent()
                    } label: {
                        installOption(symbol: "square.and.arrow.down.fill",
                                      title: "独立应用",
                                      subtitle: "使用当前 Apple ID 重签并安装到主屏幕，占用 App ID 名额。")
                    }
                    .buttonStyle(.plain)
                    .disabled(installingSubApp || subApps.isBusy)

                    Button {
                        installSubApp()
                    } label: {
                        installOption(symbol: "shippingbox.fill",
                                      title: "子应用",
                                      subtitle: "保留原始 Bundle ID，不占用签名/App ID 名额，从 GT Go 启动；安装后从独立应用书库移除。")
                    }
                    .buttonStyle(.plain)
                    .disabled(installingSubApp || subApps.isBusy)
                } header: {
                    Text("选择安装方式")
                } footer: {
                    Text("子应用不修改 IPA 内的 Bundle ID，也不走 Apple ID 签名；安装成功后不再显示在独立应用列表。")
                }

                if installingSubApp || subApps.isBusy {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(subApps.busyText ?? "正在安装子应用…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let localError, !localError.isEmpty {
                    Section {
                        Text(localError)
                            .font(.footnote)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("选择安装方式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(installingSubApp || subApps.isBusy)
                }
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
        .confirmationDialog("检测到已安装相同子应用",
                            isPresented: $showDuplicateChoice,
                            titleVisibility: .visible) {
            Button("覆盖安装（更新）") {
                performInstallSubApp(mode: .overwrite)
            }
            Button("全新安装（独立实例）") {
                performInstallSubApp(mode: .fresh)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("覆盖安装会替换已安装版本并保留原数据；全新安装会生成新的 Bundle ID 与独立数据容器，可与原版本共存。")
        }
    }

    private func installOption(symbol: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(.primary)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private func installIndependent() {
        guard manager.activeAccount != nil else {
            localError = "请先在侧载设置中登录 Apple ID。"
            return
        }
        guard PairingStore.hasClassicPairing else {
            localError = "免 VPN 安装需要经典配对文件，请先在设置 → 设备配对完成配对。"
            return
        }
        localError = nil
        manager.scheduleAutoInstall(for: request.itemIDs)
        dismiss()
    }

    private func installSubApp() {
        guard subApps.duplicateItems(for: request.itemIDs).isEmpty else {
            showDuplicateChoice = true
            return
        }
        performInstallSubApp(mode: .overwrite)
    }

    private func performInstallSubApp(mode: SubAppDuplicateMode) {
        installingSubApp = true
        localError = nil
        Task { @MainActor in
            let ok = await subApps.install(itemIDs: request.itemIDs, duplicateMode: mode)
            installingSubApp = false
            if ok {
                dismiss()
            } else {
                localError = subApps.errorMessage ?? "子应用安装失败。"
                subApps.errorMessage = nil
            }
        }
    }
}

/// 子应用兼容性防护：对应 LiveContainer 的 SDK 版本伪装与隐藏注入痕迹。
struct SubAppCompatibilitySheet: View {
    let app: SubAppRecord
    @ObservedObject var manager: SubAppManager = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var spoofSDKVersion: Bool
    @State private var hideInjection: Bool
    @State private var useHostBundleId: Bool
    @State private var noTweakLoaderInject: Bool

    init(app: SubAppRecord) {
        self.app = app
        _spoofSDKVersion = State(initialValue: app.isSDKVersionSpoofEnabled)
        _hideInjection = State(initialValue: app.isHideInjectionEnabled)
        _useHostBundleId = State(initialValue: app.isUseHostBundleIdEnabled)
        _noTweakLoaderInject = State(initialValue: app.isTweakLoaderInjectionDisabled)
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Toggle("伪装 SDK 版本", isOn: $spoofSDKVersion)
                        .compatOnChange(of: spoofSDKVersion) { _, newValue in
                            save(spoof: newValue, hide: hideInjection, hostBundleId: useHostBundleId, noInject: noTweakLoaderInject)
                        }
                    Toggle("隐藏注入痕迹", isOn: $hideInjection)
                        .compatOnChange(of: hideInjection) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: newValue, hostBundleId: useHostBundleId, noInject: noTweakLoaderInject)
                        }
                    Toggle("使用宿主 Bundle ID", isOn: $useHostBundleId)
                        .compatOnChange(of: useHostBundleId) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: newValue, noInject: noTweakLoaderInject)
                        }
                    Toggle("不注入 TweakLoader", isOn: $noTweakLoaderInject)
                        .compatOnChange(of: noTweakLoaderInject) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: useHostBundleId, noInject: newValue)
                        }
                } header: {
                    Text("反检测防护")
                } footer: {
                    Text("伪装 SDK 版本：让 dyld 按子应用构建时的 SDK 版本响应系统库，避免被识别为运行环境异常（LC 默认开启）。\n隐藏注入痕迹：从 dyld 镜像列表中隐藏 GT Go 宿主与注入的 TweakLoader，可能有助于绕过部分应用的注入检测（建议开启）。\n使用宿主 Bundle ID：用当前进程签名权限中的 Bundle ID 覆盖主 Bundle，修复部分应用因 Bundle ID 与进程权限不一致而判定异常的问题；开启后桌面快捷方式深链与列表仍按原标题 Bundle ID 识别，不影响启动。\n不注入 TweakLoader：移除主程序 Mach-O 的注入加载命令，改为运行时由引导代码加载钩子，规避检查主程序加载命令的注入检测；切换后下次启动会自动重写并重签，子应用内部分 GT Go 交互钩子可能受影响。\n修改将在下次启动该子应用时生效。")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("兼容性防护")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .compatSheetDragIndicator()
    }

    private func save(spoof: Bool, hide: Bool, hostBundleId: Bool, noInject: Bool) {
        manager.updateCompatibility(for: app,
                                    spoofSDKVersion: spoof,
                                    hideInjection: hide,
                                    useHostBundleId: hostBundleId,
                                    noTweakLoaderInject: noInject)
    }
}

/// 子应用列表、启动方式与深链/快捷指令入口。
struct SubAppsSheet: View {
    @ObservedObject var manager: SubAppManager = .shared
    @ObservedObject var router: AppRouter = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: SubAppRecord?
    @State private var compatibilityApp: SubAppRecord?
    @State private var copiedHint: String?

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    if manager.apps.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("暂无子应用")
                                .font(.subheadline.weight(.medium))
                            Text("在侧载页点右上角 + 导入 IPA，然后选择「子应用」。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(manager.apps) { app in
                            row(app)
                        }
                    }
                } header: {
                    Text("子应用")
                } footer: {
                    Text("保留原始 Bundle ID，不占用 Apple ID 签名名额；独占模式由 GT Go 内置运行时全屏启动，窗口模式在 GT Go 内悬浮运行（iOS 16+）。点按子应用按设置中的默认启动方式打开。")
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Button {
                        copy(SubAppManager.listDeepLink(), label: "子应用列表深链")
                    } label: {
                        Label("复制子应用列表深链", systemImage: "list.bullet.rectangle")
                    }
                    Text("gtgo://subapps")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("gtgo://subapp?bundle-id=<Bundle ID>&mode=fullscreen|window")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text("快捷指令：打开子应用列表 / 启动子应用（可指定 Bundle ID 和独占模式或窗口模式）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("深链与快捷指令")
                }

                if let copiedHint {
                    Section {
                        Text(copiedHint)
                            .font(.footnote)
                            .foregroundStyle(Theme.accent)
                    }
                }

                if let status = manager.statusMessage, !status.isEmpty {
                    Section {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("子应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .compatSheetDragIndicator()
        .sheet(item: $compatibilityApp) { app in
            SubAppCompatibilitySheet(app: app)
        }
        .overlay {
            BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
        }
        .onAppear {
            manager.refresh()
        }
        .alert("无法启动子应用", isPresented: Binding(
            get: { manager.errorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { manager.errorMessage = nil }
        } message: {
            Text(manager.errorMessage ?? "")
        }
        .confirmationDialog(
            pendingDelete.map { "删除「\($0.name)」？" } ?? "删除子应用？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除子应用", role: .destructive) {
                if let app = pendingDelete {
                    manager.delete(app)
                    manager.errorMessage = nil
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("同时删除该子应用的数据容器。")
        }
    }

    private func row(_ app: SubAppRecord) -> some View {
        HStack(spacing: 12) {
            SubAppIconView(app: app, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.body)
                Text("\(app.versionDisplay) · \(app.bundleIdentifier)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let last = app.lastLaunchedAt {
                    Text("上次启动 \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button {
                    launch(app, mode: .fullscreen)
                } label: {
                    Label(SubAppLaunchMode.fullscreen.menuTitle, systemImage: SubAppLaunchMode.fullscreen.symbol)
                }
                Button {
                    launch(app, mode: .window)
                } label: {
                    Label(SubAppLaunchMode.window.menuTitle, systemImage: SubAppLaunchMode.window.symbol)
                }
                Button {
                    sendToHomeScreen(app)
                } label: {
                    Label("添加到主屏幕", systemImage: "square.and.arrow.up.on.square")
                }
                Button {
                    compatibilityApp = app
                } label: {
                    Label("兼容性防护…", systemImage: "shield.lefthalf.filled")
                }
                Button {
                    copy(app.bundleIdentifier, label: "Bundle ID")
                } label: {
                    Label("复制 Bundle ID", systemImage: "doc.on.doc")
                }
                Button {
                    saveIcon(app)
                } label: {
                    Label("保存应用图标", systemImage: "square.and.arrow.down")
                }
                Divider()
                Button {
                    copy(SubAppManager.launchDeepLink(bundleID: app.bundleIdentifier, mode: .fullscreen),
                         label: "独占模式启动深链")
                } label: {
                    Label("复制独占模式启动深链", systemImage: "link")
                }
                Button {
                    copy(SubAppManager.launchDeepLink(bundleID: app.bundleIdentifier, mode: .window),
                         label: "窗口模式启动深链")
                } label: {
                    Label("复制窗口模式启动深链", systemImage: "link")
                }
                Divider()
                Button(role: .destructive) {
                    pendingDelete = app
                } label: {
                    Label("删除子应用", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            launch(app, mode: SubAppPreferences.defaultLaunchMode)
        }
        .contextMenu {
            Button {
                launch(app, mode: .fullscreen)
            } label: {
                Label(SubAppLaunchMode.fullscreen.menuTitle, systemImage: SubAppLaunchMode.fullscreen.symbol)
            }
            Button {
                launch(app, mode: .window)
            } label: {
                Label(SubAppLaunchMode.window.menuTitle, systemImage: SubAppLaunchMode.window.symbol)
            }
            Button {
                sendToHomeScreen(app)
            } label: {
                Label("添加到主屏幕", systemImage: "square.and.arrow.up.on.square")
            }
            Button {
                compatibilityApp = app
            } label: {
                Label("兼容性防护…", systemImage: "shield.lefthalf.filled")
            }
            Button {
                copy(app.bundleIdentifier, label: "Bundle ID")
            } label: {
                Label("复制 Bundle ID", systemImage: "doc.on.doc")
            }
            Button {
                saveIcon(app)
            } label: {
                Label("保存应用图标", systemImage: "square.and.arrow.down")
            }
            Button(role: .destructive) {
                pendingDelete = app
            } label: {
                Label("删除子应用", systemImage: "trash")
            }
        }
    }

    private func sendToHomeScreen(_ app: SubAppRecord) {
        SubAppShortcutPresenter.presentModeChooser(for: app)
    }

    private func saveIcon(_ app: SubAppRecord) {
        copiedHint = "正在保存应用图标…"
        Task { @MainActor in
            copiedHint = await SubAppIconSaver.saveIcon(for: app)
        }
    }

    private func launch(_ app: SubAppRecord, mode: SubAppLaunchMode) {
        copiedHint = nil
        if mode == .fullscreen {
            router.beginSubAppLaunch()
        }
        dismiss()
        Task { @MainActor in
            await manager.launch(app, mode: mode)
            if let error = manager.errorMessage, !error.isEmpty {
                manager.errorMessage = nil
                if mode == .fullscreen {
                    router.endSubAppLaunch(error: error)
                } else {
                    router.subAppLaunchError = error
                }
            } else if mode == .window {
                router.endSubAppLaunch()
            }
        }
    }

    private func copy(_ value: String, label: String) {
        UIPasteboard.general.string = value
        copiedHint = "已复制\(label)：\(value)"
    }
}
