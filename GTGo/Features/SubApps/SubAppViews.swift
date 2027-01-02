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
                                    if !item.extensionBundleIdentifiers.isEmpty {
                                        Text("含 \(item.extensionBundleIdentifiers.count) 个扩展，安装时可选择共用主包名或分别注册 App ID")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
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
                                      subtitle: "用当前账号重签并安装，占用 App ID。")
                    }
                    .buttonStyle(.plain)
                    .disabled(installingSubApp || subApps.isBusy)

                    Button {
                        installSubApp()
                    } label: {
                        installOption(symbol: "shippingbox.fill",
                                      title: "子应用",
                                      subtitle: "保留原 Bundle ID，不占签名名额，从 GT Go 启动。")
                    }
                    .buttonStyle(.plain)
                    .disabled(installingSubApp || subApps.isBusy)
                } header: {
                    Text("选择安装方式")
                } footer: {
                    Text("不修改原 Bundle ID，无需 Apple ID 签名。")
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
            Text("覆盖：保留数据更新版本；全新：新 Bundle ID，可共存。")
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
            localError = "请先在设置 → 设备配对导入经典配对。"
            return
        }
        localError = nil
        manager.scheduleAutoInstall(for: request.itemIDs,
                                    bundleIDOverride: request.bundleIDOverride,
                                    forceBundleIDConfirmation: request.forceBundleIDConfirmation)
        dismiss()
    }

    private func installSubApp() {
        if request.bundleIDOverride == nil,
           !subApps.duplicateItems(for: request.itemIDs).isEmpty {
            showDuplicateChoice = true
            return
        }
        performInstallSubApp(mode: .overwrite)
    }

    private func performInstallSubApp(mode: SubAppDuplicateMode) {
        installingSubApp = true
        localError = nil
        Task { @MainActor in
            let ok = await subApps.install(itemIDs: request.itemIDs,
                                           duplicateMode: mode,
                                           bundleIdentifierOverride: request.bundleIDOverride)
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
    @State private var antiDetection: Bool
    @State private var antiDetectionBundleID: String
    @State private var antiDetectionBundleIDError: String?

    init(app: SubAppRecord) {
        self.app = app
        _spoofSDKVersion = State(initialValue: app.isSDKVersionSpoofEnabled)
        _hideInjection = State(initialValue: app.isHideInjectionEnabled)
        _useHostBundleId = State(initialValue: app.isUseHostBundleIdEnabled)
        _noTweakLoaderInject = State(initialValue: app.isTweakLoaderInjectionDisabled)
        _antiDetection = State(initialValue: app.isAntiDetectionEnabled)
        _antiDetectionBundleID = State(initialValue: app.effectiveAntiDetectionBundleID)
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Toggle("防正版检测（伪装 Bundle ID）", isOn: $antiDetection)
                        .disabled(useHostBundleId)
                        .compatOnChange(of: antiDetection) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: useHostBundleId,
                                 noInject: noTweakLoaderInject, antiDetection: newValue)
                        }
                    Toggle("伪装 SDK 版本", isOn: $spoofSDKVersion)
                        .compatOnChange(of: spoofSDKVersion) { _, newValue in
                            save(spoof: newValue, hide: hideInjection, hostBundleId: useHostBundleId,
                                 noInject: noTweakLoaderInject, antiDetection: antiDetection)
                        }
                    Toggle("隐藏注入痕迹", isOn: $hideInjection)
                        .compatOnChange(of: hideInjection) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: newValue, hostBundleId: useHostBundleId,
                                 noInject: noTweakLoaderInject, antiDetection: antiDetection)
                        }
                    Toggle("使用宿主 Bundle ID", isOn: $useHostBundleId)
                        .disabled(antiDetection)
                        .compatOnChange(of: useHostBundleId) { _, newValue in
                            let resolvedAntiDetection = newValue ? false : antiDetection
                            if newValue { antiDetection = false }
                            save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: newValue,
                                 noInject: noTweakLoaderInject, antiDetection: resolvedAntiDetection)
                        }
                    Toggle("不注入 TweakLoader", isOn: $noTweakLoaderInject)
                        .compatOnChange(of: noTweakLoaderInject) { _, newValue in
                            save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: useHostBundleId,
                                 noInject: newValue, antiDetection: antiDetection)
                        }
                } header: {
                    Text("反检测防护")
                } footer: {
                    Text("防正版检测与隐藏注入默认开启，启动前可在本页关闭。\n防正版检测与「使用宿主 Bundle ID」都会改写子应用包名，二者互斥：开启一个时另一个不可用。\n防正版检测：改写 Info.plist 的 Bundle ID，用于绕过番茄小说等应用的官方包名/自签名检测。\n伪装 SDK 版本：按构建 SDK 响应系统库。\n隐藏注入痕迹：从 dyld 镜像列表隐藏宿主与 TweakLoader，可与「不注入 TweakLoader」同时开启。\n不注入 TweakLoader：改为运行时加载钩子，下次启动生效。")
                        .fixedSize(horizontal: false, vertical: true)
                }

                if antiDetection && !useHostBundleId {
                    Section {
                        TextField("伪装 Bundle ID", text: $antiDetectionBundleID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .compatOnChange(of: antiDetectionBundleID) { _, newValue in
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                if let error = SubAppRecord.antiDetectionBundleIDValidationError(trimmed) {
                                    antiDetectionBundleIDError = error
                                } else {
                                    antiDetectionBundleIDError = nil
                                    save(spoof: spoofSDKVersion, hide: hideInjection, hostBundleId: useHostBundleId,
                                         noInject: noTweakLoaderInject, antiDetection: antiDetection,
                                         antiDetectionBundleID: trimmed)
                                }
                            }
                        if let antiDetectionBundleIDError {
                            Text(antiDetectionBundleIDError)
                                .font(.footnote)
                                .foregroundColor(.red)
                        }
                    } header: {
                        Text("自定义伪装 Bundle ID")
                    } footer: {
                        Text("默认显示当前伪装后的具体 Bundle ID（原包名 + 😡😡😡😡😡）；可改为其他非官方包名，需包含点号且不能以 com.apple. 开头，修改后下次启动生效。")
                            .fixedSize(horizontal: false, vertical: true)
                    }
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

    private func save(spoof: Bool, hide: Bool, hostBundleId: Bool, noInject: Bool,
                      antiDetection: Bool, antiDetectionBundleID: String? = nil) {
        manager.updateCompatibility(for: app,
                                    spoofSDKVersion: spoof,
                                    hideInjection: hide,
                                    useHostBundleId: hostBundleId,
                                    noTweakLoaderInject: noInject,
                                    antiDetection: antiDetection,
                                    antiDetectionBundleID: antiDetectionBundleID ?? self.antiDetectionBundleID)
    }
}

/// 子应用列表、启动方式与深链/快捷指令入口。
struct SubAppsSheet: View {
    @ObservedObject var manager: SubAppManager = .shared
    @ObservedObject var router: AppRouter = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: SubAppRecord?
    @State private var compatibilityApp: SubAppRecord?
    @State private var renameApp: SubAppRecord?
    @State private var renameBundleID = ""
    @State private var showRenameBundleID = false
    @State private var renameNameApp: SubAppRecord?
    @State private var newAppName = ""
    @State private var showRenameName = false
    @State private var copiedHint: String?

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    if manager.apps.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("暂无子应用")
                                .font(.subheadline.weight(.medium))
                            Text("侧载页右上角 + 导入 IPA，选「子应用」。")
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
                    Text("保留原 Bundle ID，不占签名名额；独占全屏，窗口悬浮（iOS 16+）。")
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
                    Text("快捷指令：打开列表 / 启动子应用。")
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
            Text("同时删除数据容器。")
        }
        .alert("修改应用名称", isPresented: $showRenameName) {
            TextField("应用名称", text: $newAppName)
            Button("取消", role: .cancel) { renameNameApp = nil }
            Button("修改") {
                guard let target = renameNameApp else { return }
                let name = newAppName
                renameNameApp = nil
                _ = manager.renameDisplayName(for: target, to: name)
            }
        } message: {
            Text("无需重装，仅修改子应用显示名称。")
        }
        .alert("修改包名", isPresented: $showRenameBundleID) {
            TextField("Bundle ID", text: $renameBundleID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { renameApp = nil }
            Button("修改") {
                guard let target = renameApp else { return }
                let newID = renameBundleID
                renameApp = nil
                Task { @MainActor in
                    _ = await manager.renameBundleIdentifier(for: target, to: newID)
                }
            }
        } message: {
            Text("无需重装，保留原数据容器，仅修改 Bundle ID。")
        }
    }

    private func beginRename(_ app: SubAppRecord) {
        renameApp = app
        renameBundleID = app.bundleIdentifier
        showRenameBundleID = true
    }

    private func beginRenameName(_ app: SubAppRecord) {
        renameNameApp = app
        newAppName = app.name
        showRenameName = true
    }

    private func pickIcon(_ app: SubAppRecord) {
        IconPhotoPickerPresenter.shared.present { image in
            guard let image else { return }
            Task { @MainActor in
                _ = await manager.updateIcon(for: app, image: image)
            }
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
                    Label("兼容性防护", systemImage: "shield.lefthalf.filled")
                }
                Button {
                    beginRenameName(app)
                } label: {
                    Label("修改名称", systemImage: "pencil")
                }
                Button {
                    pickIcon(app)
                } label: {
                    Label("修改图标", systemImage: "photo")
                }
                Button {
                    beginRename(app)
                } label: {
                    Label("修改包名", systemImage: "pencil")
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
                Label("兼容性防护", systemImage: "shield.lefthalf.filled")
            }
            Button {
                beginRenameName(app)
            } label: {
                Label("修改名称", systemImage: "pencil")
            }
            Button {
                pickIcon(app)
            } label: {
                Label("修改图标", systemImage: "photo")
            }
            Button {
                beginRename(app)
            } label: {
                Label("修改包名", systemImage: "pencil")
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
