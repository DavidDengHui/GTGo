import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SideloadHomeView: View {
    @ObservedObject private var manager = SideloadManager.shared
    @ObservedObject private var subApps = SubAppManager.shared
    @ObservedObject private var router = AppRouter.shared
    @StateObject private var iconStore = AppIconStore.shared
    @State private var showLogin = false
    @State private var showImporter = false
    @State private var showLinkImport = false
    @State private var showInstalledApps = false
    @State private var showAccountApps = false
    @State private var showSources = false
    @State private var selectedItemID: UUID?
    @State private var selectedInstalledBundleID: String?
    @State private var profileSheetApp: InstalledDeviceApp?
    @State private var bundleSheetApp: InstalledDeviceApp?
    @State private var backupNotice: String?
    @State private var pendingUninstallApp: InstalledDeviceApp?
    @State private var subAppCompatibilityTarget: SubAppRecord?
    @State private var renameSubAppNameTarget: SubAppRecord?
    @State private var renameSubAppNameDraft = ""
    @State private var showRenameSubAppName = false
    @State private var renameSubAppIDTarget: SubAppRecord?
    @State private var renameSubAppIDDraft = ""
    @State private var showRenameSubAppID = false
    @State private var subAppActionNotice: String?

    var body: some View {
        List {
            librarySection
            subAppsSection
            appToolsSection
            ipaLibrarySection
            if let status = manager.visibleStatusMessage, !status.isEmpty {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .task(id: sideloadIconRequestKey) {
            iconStore.load(bundleIDs: sideloadIconRequestKey.isEmpty ? [] : sideloadIconRequestKey.components(separatedBy: ","))
        }
        .task(id: manager.installedApps.count) {
            await manager.preloadInstalledAppIcons(for: manager.installedApps)
        }
        .task {
            // 启动后先以已持久化缓存秒显，再用快速定向扫描校正独立应用与描述文件状态。
            await manager.refreshManagedSideloadAppsFast()
        }
        .navigationTitle("侧载")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("安装 IPA")
                .contextMenu {
                    Button {
                        showImporter = true
                    } label: {
                        Label("从文件安装", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showLinkImport = true
                    } label: {
                        Label("从 URL 安装", systemImage: "link.badge.plus")
                    }
                }
            }
        }
        .onAppear {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_SHOW_SIDELOAD_LOGIN"] != nil {
                showLogin = true
            }
            if let path = env["GT_SIDELOAD_IMPORT"], !path.isEmpty {
                Task { _ = await manager.importIPA(from: URL(fileURLWithPath: path)) }
            }
            if let link = env["GT_SIDELOAD_IMPORT_LINK"], !link.isEmpty {
                Task { _ = await manager.importIPAFromLink(link) }
            }
            if env["GT_SHOW_INSTALLED_APPS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showInstalledApps = true }
            }
            if env["GT_SHOW_ACCOUNT_APPS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showAccountApps = true }
            }
            if env["GT_SHOW_SOURCES"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showSources = true }
            }
            if env["GT_SHOW_SUBAPPS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { router.openSubAppsList() }
            }
            if env["GT_SHOW_BUNDLE_ID_CONFIRM"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    manager.debugShowBundleIDConfirmation()
                }
            }
            if env["GT_SHOW_EXTENSION_CHOICE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    manager.debugShowExtensionSigningChoice()
                }
            }
            if env["GT_SHOW_SUBAPP_SHORTCUT"] != nil, let app = subApps.apps.first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 11.5) { sendToHomeScreen(app) }
            }
            if env["GT_SHOW_SUBAPP_COMPAT"] != nil, let app = subApps.apps.first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 11.5) { subAppCompatibilityTarget = app }
            }
            if let sourceURL = env["GT_SOURCE_ADD_URL"], !sourceURL.isEmpty {
                Task {
                    _ = try? await manager.addSource(url: sourceURL)
                    if env["GT_SHOW_ACCOUNT_APPS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showAccountApps = true }
            }
            if env["GT_SHOW_SOURCES"] != nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showSources = true }
                    }
                }
            }
            if env["GT_SOURCE_DOWNLOAD_FIRST"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    Task {
                        guard let source = manager.sources.last,
                              let feed = manager.sourceFeeds[source.id],
                              let app = feed.apps.first,
                              let version = app.latestVersion else { return }
                        let result = await manager.downloadSourceApp(app: app, version: version, source: source)
                        if let itemID = result.itemID {
                            manager.requestInstallChoice(for: [itemID])
                        }
                        print("GT_SOURCE_DOWNLOAD_RESULT: \(result.error ?? "ok")")
                    }
                }
            }
            if env["GT_SHOW_LINK_IMPORT"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showLinkImport = true }
            }
            if env["GT_SHOW_SIDELOAD_2FA"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    manager.twoFactorChallenge = SideloadTwoFactorChallenge(request: .trustedDevice(error: nil))
                }
            }
            if env["GT_SHOW_SIDELOAD_2FA_METHOD"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showLogin = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    manager.twoFactorChallenge = SideloadTwoFactorChallenge(
                        request: .selectDeliveryMethod(
                            preferredMode: .trustedDevice,
                            phoneNumbers: [
                                .init(id: "1", number: "+86 138••••0000"),
                                .init(id: "2", number: "+86 139••••1111", callsOnly: true)
                            ]
                        )
                    )
                }
            }
            #endif
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in
                    let idsBefore = Set(manager.library.map(\.id))
                    let ok = await manager.importIPA(from: url, autoInstall: false)
                    guard ok, let item = manager.library.first(where: { !idsBefore.contains($0.id) }) else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        manager.requestInstallChoice(for: [item.id])
                    }
                }
            case .failure(let error):
                manager.errorMessage = "导入失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showLogin) {
            SideloadLoginView(manager: manager)
        }
        .sheet(isPresented: $showLinkImport) {
            IPAURLImportSheet(manager: manager)
        }
        .sheet(isPresented: $showAccountApps) {
            AccountAppsSheet(manager: manager)
        }
        .sheet(isPresented: $showInstalledApps) {
            InstalledAppsSheet(manager: manager)
        }
        .sheet(isPresented: $showSources) {
            SideloadSourcesSheet(manager: manager)
        }
        .sheet(item: $subAppCompatibilityTarget) { app in
            SubAppCompatibilitySheet(app: app)
        }
        .sheet(item: Binding(
            get: { selectedItemID.flatMap { id in manager.library.first { $0.id == id } } },
            set: { selectedItemID = $0?.id }
        )) { item in
            SideloadAppDetailView(manager: manager, itemID: item.id)
        }
        .sheet(item: Binding(
            get: { selectedInstalledBundleID.flatMap { id in
                manager.installedApps.first { $0.bundleIdentifier == id }
            } },
            set: { selectedInstalledBundleID = $0?.bundleIdentifier }
        )) { app in
            InstalledSideloadAppDetailView(manager: manager, bundleID: app.bundleIdentifier)
        }
        .sheet(item: $profileSheetApp) { app in
            InstalledAppProfileSheet(manager: manager, app: app)
        }
        .sheet(item: $bundleSheetApp) { app in
            InstalledAppBundleSheet(manager: manager, app: app)
        }
        .alert("应用备份", isPresented: Binding(
            get: { backupNotice != nil },
            set: { if !$0 { backupNotice = nil } }
        )) {
            Button("好", role: .cancel) { backupNotice = nil }
        } message: {
            Text(backupNotice ?? "")
        }
        .confirmationDialog(
            pendingUninstallApp.map { "卸载「\($0.name)」？" } ?? "卸载应用？",
            isPresented: Binding(
                get: { pendingUninstallApp != nil },
                set: { if !$0 { pendingUninstallApp = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("卸载应用", role: .destructive) {
                guard let target = pendingUninstallApp else { return }
                pendingUninstallApp = nil
                Task { _ = await manager.uninstall(bundleID: target.bundleIdentifier) }
            }
            Button("取消", role: .cancel) { pendingUninstallApp = nil }
        } message: {
            if let target = pendingUninstallApp {
                Text(target.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
                     ? "将卸载当前 GT Go，完成后退出并清除数据。"
                     : "卸载 \(target.name) 并删除数据，无法恢复。")
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { manager.visibleErrorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { manager.errorMessage = nil }
        } message: {
            Text(manager.visibleErrorMessage ?? "")
        }
        .alert("修改子应用名称", isPresented: $showRenameSubAppName) {
            TextField("应用名称", text: $renameSubAppNameDraft)
            Button("取消", role: .cancel) { renameSubAppNameTarget = nil }
            Button("修改") {
                guard let target = renameSubAppNameTarget else { return }
                let name = renameSubAppNameDraft
                renameSubAppNameTarget = nil
                let ok = subApps.renameDisplayName(for: target, to: name)
                subAppActionNotice = ok ? (subApps.statusMessage ?? "已修改名称") : (subApps.errorMessage ?? "修改失败")
                subApps.errorMessage = nil
            }
        } message: {
            Text("无需重装，仅修改子应用显示名称。")
        }
        .alert("修改子应用包名", isPresented: $showRenameSubAppID) {
            TextField("Bundle ID", text: $renameSubAppIDDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { renameSubAppIDTarget = nil }
            Button("修改") {
                guard let target = renameSubAppIDTarget else { return }
                let newID = renameSubAppIDDraft
                renameSubAppIDTarget = nil
                Task { @MainActor in
                    let ok = await subApps.renameBundleIdentifier(for: target, to: newID)
                    subAppActionNotice = ok ? (subApps.statusMessage ?? "已修改包名") : (subApps.errorMessage ?? "修改失败")
                    subApps.errorMessage = nil
                }
            }
        } message: {
            Text("无需重装，保留原数据容器，仅修改 Bundle ID。")
        }
        .alert("子应用", isPresented: Binding(
            get: { subAppActionNotice != nil },
            set: { if !$0 { subAppActionNotice = nil } }
        )) {
            Button("好", role: .cancel) { subAppActionNotice = nil }
        } message: {
            Text(subAppActionNotice ?? "")
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay || subApps.isBusy,
                        text: manager.showsBusyOverlay ? (manager.busyText ?? "") : (subApps.busyText ?? ""))
        }
    }

    private var accountAppsSubtitle: String {
        if manager.activeAccount == nil { return "查看当前账号的全部 App ID" }
        if manager.isLoadingAccountApps { return "正在查询账户应用…" }
        if manager.accountApps.isEmpty { return "查看当前账号的 App ID 与描述文件" }
        return "已加载 \(manager.accountApps.count) 个 App ID"
    }

    private var installedAppsSubtitle: String {
        if manager.installedAppsScanning { return "正在扫描应用列表…" }
        if manager.installedApps.isEmpty { return "查看本机应用与残留数据" }
        let leftovers = manager.installedApps.filter { $0.isLeftoverData }.count
        let installed = manager.installedApps.count - leftovers
        if leftovers > 0 {
            return "已安装 \(installed) · 残留 \(leftovers)"
        }
        return "已安装 \(installed) 个"
    }

    private var sideloadIconRequestKey: String {
        let libraryIDs = manager.library.map(\.bundleIdentifier)
        let installedIDs = manager.managedInstalledSideloadApps.map(\.bundleIdentifier)
        return (libraryIDs + installedIDs).joined(separator: ",")
    }

    private func effectiveExpiration(for app: InstalledDeviceApp) -> Date? {
        if let date = app.profileExpiration { return date }
        if app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame {
            return SelfAppProfile.current().expirationDate
        }
        return nil
    }

    private func signingAccountEmail(for app: InstalledDeviceApp) -> String {
        if let owner = manager.ownerAppleID(for: app), !owner.isEmpty { return owner }
        if let owner = app.ownerAppleID, !owner.isEmpty { return owner }
        if let team = app.teamIdentifier?.uppercased(),
           let account = manager.accounts.first(where: { $0.teamIdentifier.uppercased() == team }) {
            return account.appleID
        }
        return manager.activeAccount?.appleID ?? "当前账号"
    }

    private func iconImage(for app: InstalledDeviceApp?) -> UIImage? {
        guard let app else { return nil }
        if app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame {
            if let path = Bundle.main.path(forResource: "AppIcon60x60@2x", ofType: "png"),
               let image = UIImage(contentsOfFile: path) {
                return image
            }
        }
        if let image = manager.installedAppIcon(for: app) {
            return image
        }
        return iconStore.icon(for: app.bundleIdentifier)
    }

    private func libraryIconImage(_ item: SideloadedIPA, installed: InstalledDeviceApp?) -> UIImage? {
        if let installed, let image = iconImage(for: installed) { return image }
        if let image = iconStore.icon(for: item.bundleIdentifier) { return image }
        if let signed = item.signedBundleIdentifier, let image = iconStore.icon(for: signed) { return image }
        return nil
    }

    private var installedLibraryItems: [SideloadedIPA] {
        var seen = Set<String>()
        return manager.library.filter { item in
            guard let app = manager.installedApp(matching: item) else { return false }
            return seen.insert(app.bundleIdentifier.lowercased()).inserted
        }
    }

    private var uninstalledLibraryItems: [SideloadedIPA] {
        manager.library.filter { manager.installedApp(matching: $0) == nil }
    }

    private var librarySection: some View {
        let installedItems = installedLibraryItems.compactMap { manager.installedApp(matching: $0) }
        var seen = Set(installedItems.map { $0.bundleIdentifier.lowercased() })
        let installedExtras = manager.managedInstalledSideloadApps.filter {
            seen.insert($0.bundleIdentifier.lowercased()).inserted
        }
        return Section {
            if installedItems.isEmpty && installedExtras.isEmpty {
                Text(manager.installedAppsScanning ? "正在扫描本机已安装应用…" : "暂无独立应用")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(installedItems) { app in
                    installedRow(app)
                }
                ForEach(installedExtras) { app in
                    installedRow(app)
                }
                Button {
                    Task { await manager.renewAll(force: true, silent: false) }
                } label: {
                    HStack {
                        Spacer()
                        Label("全部续签", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                    }
                }
                .disabled(manager.isBusy)
                .accessibilityLabel("全部续签")
            }
        } header: {
            Text("独立应用")
        }
    }

    @ViewBuilder
    private var ipaLibrarySection: some View {
        let items = uninstalledLibraryItems
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    libraryRow(item)
                }
            } header: {
                Text("IPA 书库")
            } footer: {
                Text("点按安装，长按删除。")
            }
        }
    }

    private func libraryRow(_ item: SideloadedIPA) -> some View {
        let installed = manager.installedApp(matching: item)
        let expiry = installed.flatMap { effectiveExpiration(for: $0) }
        let busy = manager.activeInstallItemID == item.id
            || (installed.map { manager.activeRenewBundleID == $0.bundleIdentifier } ?? false)
        return HStack(spacing: 10) {
            Button {
                selectedItemID = item.id
            } label: {
                HStack(spacing: 12) {
                    AppIconView(image: libraryIconImage(item, installed: installed), name: item.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .foregroundStyle(.primary)
                        Text("\(item.bundleIdentifier) · \(item.version)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let installed {
                            Text("已安装 · \(expiry.map { expiryText($0) } ?? "描述文件未知")")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if let installed {
                    Task { _ = await manager.renewInstalledApp(installed) }
                } else {
                    manager.requestInstallChoice(for: [item.id])
                }
            } label: {
                if busy {
                    busyBadge
                } else if let installed {
                    if let expiry { expiryBadge(expiry) } else { actionBadge("续签") }
                } else {
                    actionBadge("安装")
                }
            }
            .buttonStyle(.plain)
            .disabled(manager.isBusy)
            .accessibilityLabel(busy ? "正在续签 \(item.name)" : (installed != nil ? "续签 \(item.name)" : "安装 \(item.name)"))
        }
        .contextMenu {
            if let installed {
                Button {
                    _ = manager.openInstalledApp(installed)
                } label: {
                    Label("打开应用", systemImage: "arrow.up.forward.app")
                }
                Button {
                    Task { _ = await manager.renewInstalledApp(installed) }
                } label: {
                    Label("续签", systemImage: "arrow.triangle.2.circlepath")
                }
                Button(role: .destructive) {
                    pendingUninstallApp = installed
                } label: {
                    Label("卸载", systemImage: "trash")
                }
            } else {
                Button {
                    manager.requestInstallChoice(for: [item.id])
                } label: {
                    Label("安装", systemImage: "arrow.down.circle")
                }
            }
            Divider()
            Button(role: .destructive) {
                manager.deleteIPA(item)
            } label: {
                Label("从 IPA 书库删除", systemImage: "trash")
            }
        }
    }

    private func installedRow(_ app: InstalledDeviceApp) -> some View {
        let busy = manager.activeRenewBundleID == app.bundleIdentifier
        let version = app.shortVersion.isEmpty ? app.version : app.shortVersion
        let expiry = effectiveExpiration(for: app)
        return HStack(spacing: 10) {
            Button {
                selectedInstalledBundleID = app.bundleIdentifier
            } label: {
                HStack(spacing: 12) {
                    AppIconView(image: iconImage(for: app), name: app.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .foregroundStyle(.primary)
                        Text("\(app.bundleIdentifier) · \(version.isEmpty ? "—" : version)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("已安装 · \(signingAccountEmail(for: app))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Task { _ = await manager.renewInstalledApp(app) }
            } label: {
                if busy {
                    busyBadge
                } else if let expiry {
                    expiryBadge(expiry)
                } else {
                    actionBadge("续签")
                }
            }
            .buttonStyle(.plain)
            .disabled(manager.isBusy)
            .accessibilityLabel(busy ? "正在续签 \(app.name)" : (expiry != nil ? "续签 \(app.name)，\(expiryText(expiry))" : "续签 \(app.name)"))
        }
        .contextMenu {
            Button {
                _ = manager.openInstalledApp(app)
            } label: {
                Label("打开应用", systemImage: "arrow.up.forward.app")
            }
            Button {
                selectedInstalledBundleID = app.bundleIdentifier
            } label: {
                Label("应用信息", systemImage: "info.circle")
            }
            Button {
                profileSheetApp = app
            } label: {
                Label("描述文件", systemImage: "doc.text.below.ecg")
            }
            Button {
                bundleSheetApp = app
            } label: {
                Label("浏览应用包内容", systemImage: "shippingbox")
            }
            Button {
                backupInstalledApp(app)
            } label: {
                Label("备份应用包", systemImage: "archivebox")
            }
            Button {
                Task { _ = await manager.renewInstalledApp(app) }
            } label: {
                Label("续签", systemImage: "arrow.triangle.2.circlepath")
            }
            Button {
                Task { _ = await manager.resignInstalledApp(app) }
            } label: {
                Label("重新签名（本地副本）", systemImage: "signature")
            }
            Button {
                Task { _ = await manager.reinstallInstalledApp(app) }
            } label: {
                Label("重新安装", systemImage: "arrow.clockwise.circle")
            }
            Button(role: .destructive) {
                pendingUninstallApp = app
            } label: {
                Label("卸载", systemImage: "trash")
            }
        }
    }

    private var busyBadge: some View {
        HStack(spacing: 4) {
            ProgressView()
                .controlSize(.mini)
            Text("续签中")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.accent.opacity(0.16), in: Capsule())
    }

    private func expiryBadge(_ date: Date) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.caption2)
            Text(expiryText(date))
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(expiryColor(date))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(expiryColor(date).opacity(0.12), in: Capsule())
    }

    private func actionBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.accent.opacity(0.12), in: Capsule())
    }

    private func sendToHomeScreen(_ app: SubAppRecord) {
        SubAppShortcutPresenter.presentModeChooser(for: app)
    }

    private func backupInstalledApp(_ app: InstalledDeviceApp) {
        Task {
            let result = await manager.backupInstalledApp(app)
            if let path = result.path {
                backupNotice = "已备份应用包到：\n\(path)"
            } else {
                backupNotice = result.error ?? "备份失败"
            }
        }
    }

    private func saveSubAppIcon(_ app: SubAppRecord) {
        subApps.statusMessage = "正在保存应用图标…"
        Task { @MainActor in
            subApps.statusMessage = await SubAppIconSaver.saveIcon(for: app)
        }
    }

    private var subAppsSection: some View {
        Section {
            if subApps.apps.isEmpty {
                Text("暂无子应用")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(subApps.apps) { app in
                    subAppRow(app)
                }
            }
        } header: {
            Text("子应用")
        } footer: {
            Text("保留原 Bundle ID，不占签名名额。")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func subAppRow(_ app: SubAppRecord) -> some View {
        HStack(spacing: 12) {
            SubAppIconView(app: app, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .foregroundStyle(.primary)
                Text("\(app.versionDisplay) · \(app.bundleIdentifier)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("点按：\(SubAppPreferences.defaultLaunchMode.title)启动")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Menu {
                subAppActionMenu(app)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            launchSubApp(app, mode: SubAppPreferences.defaultLaunchMode)
        }
        .contextMenu {
            subAppActionMenu(app)
        }
    }

    private func beginRenameSubAppName(_ app: SubAppRecord) {
        renameSubAppNameTarget = app
        renameSubAppNameDraft = app.name
        showRenameSubAppName = true
    }

    private func beginRenameSubAppID(_ app: SubAppRecord) {
        renameSubAppIDTarget = app
        renameSubAppIDDraft = app.bundleIdentifier
        showRenameSubAppID = true
    }

    private func pickSubAppIcon(_ app: SubAppRecord) {
        IconPhotoPickerPresenter.shared.present { image in
            guard let image else { return }
            Task { @MainActor in
                let ok = await subApps.updateIcon(for: app, image: image)
                subAppActionNotice = ok ? (subApps.statusMessage ?? "已更新图标") : (subApps.errorMessage ?? "修改失败")
                subApps.errorMessage = nil
            }
        }
    }

    private func launchSubApp(_ app: SubAppRecord, mode: SubAppLaunchMode) {
        if mode == .fullscreen {
            AppRouter.shared.beginSubAppLaunch()
        }
        Task { @MainActor in
            await subApps.launch(app, mode: mode)
            if let error = subApps.errorMessage, !error.isEmpty {
                subApps.errorMessage = nil
                if mode == .fullscreen {
                    AppRouter.shared.endSubAppLaunch(error: error)
                } else {
                    manager.errorMessage = error
                }
            } else if mode == .window {
                AppRouter.shared.endSubAppLaunch()
            }
        }
    }

    @ViewBuilder
    private func subAppActionMenu(_ app: SubAppRecord) -> some View {
        Button {
            launchSubApp(app, mode: .fullscreen)
        } label: {
            Label(SubAppLaunchMode.fullscreen.menuTitle, systemImage: SubAppLaunchMode.fullscreen.symbol)
        }
        Button {
            launchSubApp(app, mode: .window)
        } label: {
            Label(SubAppLaunchMode.window.menuTitle, systemImage: SubAppLaunchMode.window.symbol)
        }
        Button {
            sendToHomeScreen(app)
        } label: {
            Label("添加到主屏幕", systemImage: "square.and.arrow.up.on.square")
        }
        Button {
            subAppCompatibilityTarget = app
        } label: {
            Label("兼容性防护", systemImage: "shield.lefthalf.filled")
        }
        Button {
            beginRenameSubAppName(app)
        } label: {
            Label("修改名称", systemImage: "pencil")
        }
        Button {
            pickSubAppIcon(app)
        } label: {
            Label("修改图标", systemImage: "photo")
        }
        Button {
            beginRenameSubAppID(app)
        } label: {
            Label("修改包名", systemImage: "tag")
        }
        Button {
            UIPasteboard.general.string = app.bundleIdentifier
            subApps.statusMessage = "已复制 Bundle ID：\(app.bundleIdentifier)"
        } label: {
            Label("复制 Bundle ID", systemImage: "doc.on.doc")
        }
        Button {
            saveSubAppIcon(app)
        } label: {
            Label("保存应用图标", systemImage: "square.and.arrow.down")
        }
        Button {
            UIPasteboard.general.string = SubAppManager.launchDeepLink(bundleID: app.bundleIdentifier,
                                                                        mode: SubAppPreferences.defaultLaunchMode)
            subApps.statusMessage = "已复制启动深链"
        } label: {
            Label("复制启动深链", systemImage: "link")
        }
        Divider()
        Button(role: .destructive) {
            subApps.presentDeleteConfirmation(for: app)
        } label: {
            Label("删除子应用", systemImage: "trash")
        }
    }

    private var appToolsSection: some View {
        Section {
            Button {
                showAccountApps = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.text.rectangle.fill")
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("查看账户应用")
                            .foregroundStyle(.primary)
                        Text(accountAppsSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showSources = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("软件源")
                            .foregroundStyle(.primary)
                        Text(manager.sources.isEmpty
                             ? "添加 AltStore 源"
                             : "已添加 \(manager.sources.count) 个源")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if manager.installedAppManagementEnabled {
                Button {
                    showInstalledApps = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.grid.2x2.fill")
                            .foregroundStyle(Theme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("查看本机应用")
                                .foregroundStyle(.primary)
                            Text(installedAppsSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !PairingStore.hasClassicPairing {
                Button {
                    AppRouter.shared.goToDevicePairing()
                } label: {
                    Label("打开设备配对", systemImage: "link.badge.plus")
                }
            }
        } header: {
            Text("应用管理")
        } footer: {
            Text("管理 App ID、软件源、本机应用与缓存。")
        }
    }

    private func expiryText(_ date: Date?) -> String {
        guard let date else { return "未安装" }
        if date <= Date() { return "已到期" }
        let days = max(0, Int(ceil(date.timeIntervalSinceNow / 86400)))
        return days == 0 ? "即将到期" : "剩余 \(days) 天"
    }

    private func expiryColor(_ date: Date?) -> Color {
        guard let date else { return .secondary }
        if date <= Date() { return BlinkTheme.danger }
        if date.timeIntervalSinceNow <= 24 * 3600 { return BlinkTheme.warning }
        return .secondary
    }
}

struct SideloadSettingsSection: View {
    @ObservedObject var manager: SideloadManager

    var body: some View {
        Section {
            Toggle("到期提醒", isOn: $manager.notificationsEnabled)
            Toggle("自动续签", isOn: $manager.autoRenewEnabled)
            HStack {
                Text("提前续签")
                Spacer()
                Menu {
                    ForEach(Array(1...7), id: \.self) { days in
                        Button("提前 \(days) 天") { manager.renewLeadDays = days }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(manager.renewLeadDays) 天")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            HStack {
                Text("定时续签")
                Spacer()
                Menu {
                    ForEach(SideloadSchedule.allCases) { schedule in
                        Button(schedule.title) { manager.scheduledRenewal = schedule }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(manager.scheduledRenewal.title)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            if manager.scheduledRenewal == .custom {
                Stepper(value: $manager.customIntervalValue, in: 1...manager.customIntervalMaxValue) {
                    Text("间隔 \(manager.customIntervalValue) \(manager.customIntervalUnit.title)")
                }
                HStack {
                    Text("间隔单位")
                    Spacer()
                    Menu {
                        ForEach(SideloadIntervalUnit.allCases) { unit in
                            Button(unit.title) { manager.setCustomIntervalUnit(unit) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(manager.customIntervalUnit.title)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(Theme.accent)
                    }
                }
                Toggle("时间窗口", isOn: $manager.customWindowEnabled)
                if manager.customWindowEnabled {
                    DatePicker("开始时间",
                               selection: Binding(
                                   get: { manager.customWindowStartDate },
                                   set: { manager.setCustomWindowStart($0) }
                               ),
                               displayedComponents: .hourAndMinute)
                    DatePicker("结束时间",
                               selection: Binding(
                                   get: { manager.customWindowEndDate },
                                   set: { manager.setCustomWindowEnd($0) }
                               ),
                               displayedComponents: .hourAndMinute)
                }
            }
            HStack {
                Text("快捷续签目标")
                Spacer()
                Menu {
                    Button("全部应用") { manager.quickActionBundleID = "" }
                    ForEach(manager.quickRenewTargets) { app in
                        Button("\(app.name) (\(app.bundleIdentifier))") {
                            manager.quickActionBundleID = app.bundleIdentifier
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(manager.quickActionTargetTitle)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(Theme.accent)
                }
                .accessibilityIdentifier("quick-renew-target-menu")
            }
        } header: {
            Text("续签设置")
        } footer: {
            Text(manager.scheduleFooter)
        }
    }
}

struct ExportedCertificate: Identifiable {
    let id = UUID()
    let url: URL
}

struct SideloadAccountSettingsSection: View {
    @ObservedObject var manager: SideloadManager
    @Binding var showLogin: Bool
    @Binding var showCertificateImporter: Bool
    @Binding var exportedCertificate: ExportedCertificate?
    var onCertificateAlert: (String) -> Void

    var body: some View {
        Section {
            if let account = manager.activeAccount {
                VStack(alignment: .leading, spacing: 4) {
                    Text(account.displayName)
                        .font(.headline)
                    Text(account.appleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("团队：\(account.teamName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let expiry = account.certificateExpiry {
                        Text("有效期至 \(expiry.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if manager.accounts.count > 1 {
                    Menu {
                        ForEach(manager.accounts) { item in
                            Button {
                                manager.switchAccount(to: item.id)
                            } label: {
                                Label(item.appleID + (item.id == account.id ? " ✓" : ""),
                                      systemImage: item.id == account.id ? "checkmark.circle.fill" : "person.circle")
                            }
                        }
                        Divider()
                        Button {
                            showLogin = true
                        } label: {
                            Label("添加账号", systemImage: "person.badge.plus")
                        }
                    } label: {
                        Label("切换账号（\(manager.accounts.count)）", systemImage: "person.2")
                    }
                } else {
                    Button {
                        showLogin = true
                    } label: {
                        Label("添加账号", systemImage: "person.badge.plus")
                    }
                }
                if account.certificateFileName != nil {
                    Button {
                        if let url = manager.exportActiveCertificate() {
                            exportedCertificate = ExportedCertificate(url: url)
                        } else {
                            onCertificateAlert("当前没有可导出的证书文件。")
                        }
                    } label: {
                        Label("导出当前证书", systemImage: "square.and.arrow.up")
                    }
                }
            } else {
                Button {
                    showLogin = true
                } label: {
                    Label("登录 Apple ID", systemImage: "person.crop.circle.badge.plus")
                }
            }
            Button {
                showCertificateImporter = true
            } label: {
                Label("导入证书 P12", systemImage: "square.and.arrow.down")
            }
            if manager.activeAccount != nil {
                Button("退出当前账号", role: .destructive) {
                    manager.logout()
                }
            }
        } header: {
            Text("Apple ID")
        } footer: {
            Text("可导出备份，重登自动复用。")
        }
    }
}

struct SideloadSettingsView: View {
    @ObservedObject private var manager = SideloadManager.shared
    @State private var alertTitle = "本机续签"
    @State private var alertMessage: String?
    @State private var exportedCertificate: ExportedCertificate?
    @State private var showLogin = false
    @State private var showCertificateImporter = false
    @State private var pendingDeleteCertificate: SideloadCertificateInfo?
    @AppStorage(SubAppPreferences.defaultLaunchModeKey) private var subAppDefaultModeRaw = SubAppLaunchMode.window.rawValue

    var body: some View {
        List {
            SideloadAccountSettingsSection(
                manager: manager,
                showLogin: $showLogin,
                showCertificateImporter: $showCertificateImporter,
                exportedCertificate: $exportedCertificate,
                onCertificateAlert: { message in
                    alertTitle = "证书"
                    alertMessage = message
                }
            )
            certificateSection
            selfRenewSection
            Section {
                Toggle("本机应用管理", isOn: $manager.installedAppManagementEnabled)
            } header: {
                Text("本机应用")
            } footer: {
                Text("关闭全量扫描，仅快速刷新。")
            }
            Section {
                Picker("默认启动方式", selection: Binding(
                    get: { SubAppLaunchMode(rawValue: subAppDefaultModeRaw) ?? .window },
                    set: { subAppDefaultModeRaw = $0.rawValue }
                )) {
                    ForEach(SubAppLaunchMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Toggle("窗口圆角", isOn: $manager.windowRoundedCornersEnabled)
            } header: {
                Text("子应用")
            } footer: {
                Text("设置默认启动方式与窗口圆角。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle("安装时确认包名", isOn: $manager.confirmBundleIDOnInstall)
            } header: {
                Text("安装")
            } footer: {
                Text("安装/续签时确认包名。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            SideloadSettingsSection(manager: manager)
            Section {
                NavigationLink {
                    RenewalLogView(manager: manager)
                } label: {
                    HStack(spacing: 12) {
                        Label("续签日志", systemImage: "list.bullet.rectangle")
                        Spacer(minLength: 8)
                        Text(manager.renewalLogs.isEmpty ? "暂无" : "\(manager.renewalLogs.count) 条")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("诊断")
            } footer: {
                Text("查看并清空续签记录。")
            }
            SideloadAnisetteSection(manager: manager)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("侧载设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            manager.reloadLocalCertificates()
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_SHOW_SIDELOAD_SETTINGS_LOGIN"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showLogin = true }
            }
            #endif
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .sheet(isPresented: $showLogin) {
            SideloadLoginView(manager: manager)
        }
        .sheet(item: $exportedCertificate) { item in
            ShareSheet(items: [item.url])
        }
        .fileImporter(isPresented: $showCertificateImporter,
                      allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                alertTitle = "证书"
                if let error = manager.importCertificate(from: url) {
                    alertMessage = error
                } else {
                    alertMessage = "已导入，下次登录自动复用。"
                }
            case .failure(let error):
                alertTitle = "证书"
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        }
        .confirmationDialog(
            pendingDeleteCertificate.map { "删除导入的证书「\($0.commonName)」？" } ?? "删除导入的证书？",
            isPresented: Binding(
                get: { pendingDeleteCertificate != nil },
                set: { if !$0 { pendingDeleteCertificate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除证书", role: .destructive) {
                if let cert = pendingDeleteCertificate {
                    if let error = manager.deleteCertificate(cert) {
                        alertTitle = "证书"
                        alertMessage = error
                    }
                }
                pendingDeleteCertificate = nil
            }
            Button("取消", role: .cancel) { pendingDeleteCertificate = nil }
        } message: {
            Text("仅删除导入的 P12，不影响账号证书。")
        }
    }

    @ViewBuilder
    private var certificateSection: some View {
        Section {
            if manager.localCertificates.isEmpty {
                Text("暂无本地证书")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.localCertificates) { cert in
                    let active = cert.isActive(for: manager.activeAccount)
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(cert.commonName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                if active {
                                    Text("当前账号")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                }
                                if cert.isImported {
                                    Text("已导入")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text("团队 \(cert.teamIdentifier) · \(certExpiryText(cert))")
                                .font(.caption2)
                                .foregroundStyle(cert.isExpired ? BlinkTheme.danger : .secondary)
                            Text("序列号 \(cert.serialNumber)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 12) {
                            Button {
                                if let url = manager.exportCertificate(cert) {
                                    exportedCertificate = ExportedCertificate(url: url)
                                } else {
                                    alertTitle = "证书"
                                    alertMessage = "无法导出该证书文件。"
                                }
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 30, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("导出证书")
                            if cert.isImported {
                                Button(role: .destructive) {
                                    pendingDeleteCertificate = cert
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(BlinkTheme.danger)
                                        .frame(width: 30, height: 30)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除证书")
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("本地证书（\(manager.localCertificates.count)）")
        } footer: {
            Text("含导入与账号证书，同团队自动复用。")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func certExpiryText(_ cert: SideloadCertificateInfo) -> String {
        guard let expiry = cert.expiryDate else { return "到期时间未知" }
        if expiry <= Date() { return "已到期 \(expiry.formatted(date: .abbreviated, time: .omitted))" }
        return "到期 \(expiry.formatted(date: .abbreviated, time: .omitted))"
    }

    @ViewBuilder
    private var selfRenewSection: some View {
        let profile = SelfAppProfile.current()
        Section {
            if let expiry = profile.expirationDate {
                CompatLabeledContent("到期时间", value: expiry.formatted(date: .abbreviated, time: .shortened))
            }
            if let team = profile.teamIdentifier {
                CompatLabeledContent("签名团队", value: team)
            }
            Button {
                Task {
                    let ok = await manager.refreshSelfProfile()
                    alertTitle = "本机续签"
                    alertMessage = ok ? (manager.statusMessage ?? "已更新描述文件。") : (manager.errorMessage ?? "续签失败。")
                }
            } label: {
                Label(manager.showsBusyOverlay ? "正在续签…" : "续签本机 GT Go", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(manager.isBusy)
        } header: {
            Text("本机续签")
        } footer: {
            Text("仅更新描述文件，需经典配对。")
        }
    }
}

struct SideloadAnisetteSection: View {
    @ObservedObject var manager: SideloadManager

    var body: some View {
        Section {
            HStack {
                Text("Anisette 模式")
                Spacer()
                Menu {
                    ForEach(SideloadAnisetteMode.allCases) { mode in
                        Button(mode.title) { manager.anisetteMode = mode }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(manager.anisetteMode.title)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            if manager.anisetteMode == .manual {
                HStack {
                    Text("服务器")
                    Spacer()
                    Menu {
                        ForEach(SideloadSigningService.knownAnisetteServers) { server in
                            Button("\(server.name) · \(server.address)") {
                                manager.anisetteManualServer = server.address
                            }
                        }
                    } label: {
                        Text(manager.manualServerTitle)
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                }
            }
            if manager.anisetteMode == .custom {
                TextField("https://example.com", text: $manager.anisetteCustomServer)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            Text("Anisette")
        } footer: {
            Text(manager.anisetteMode.footer)
        }
    }
}

struct SideloadLoginView: View {
    @ObservedObject var manager: SideloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var appleID = ""
    @State private var password = ""
    @State private var loginTask: Task<Void, Never>?

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    TextField("Apple ID", text: $appleID)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                } footer: {
                    Text("仅保存会话与证书，不保存密码。")
                }
                Section {
                    Button {
                        loginTask = Task {
                            if await manager.login(appleID: appleID, password: password) {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(manager.showsBusyOverlay ? "正在登录…" : "登录")
                            Spacer()
                        }
                    }
                    .disabled(manager.isBusy || appleID.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                }
                if manager.showsBusyOverlay {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text(manager.busyText ?? "正在登录 Apple ID…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } header: {
                        Text("登录进度")
                    }
                }
                if let error = manager.errorMessage {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                }
            }
            .navigationTitle("登录 Apple ID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        manager.cancelTwoFactor()
                        loginTask?.cancel()
                        dismiss()
                    }
                }
            }
        }
        .onDisappear {
            manager.cancelTwoFactor()
            if loginTask != nil {
                loginTask?.cancel()
            }
        }
        .sheet(item: $manager.twoFactorChallenge) { challenge in
            SideloadTwoFactorView(manager: manager, challenge: challenge)
        }
    }
}

struct SideloadTwoFactorView: View {
    @ObservedObject var manager: SideloadManager
    let challenge: SideloadTwoFactorChallenge
    @State private var code = ""

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    switch challenge.request {
                    case .selectDeliveryMethod(_, let phones, let canUseTrustedDevice):
                        if canUseTrustedDevice {
                            Button {
                                manager.respondTwoFactor(.requestTrustedDevice)
                            } label: {
                                Label("发送到受信任设备", systemImage: "iphone")
                            }
                        }
                        ForEach(phones) { phone in
                            if !phone.callsOnly {
                                Button {
                                    manager.respondTwoFactor(.requestSMS(phoneID: phone.id))
                                } label: {
                                    Label("短信 \(phone.number)", systemImage: "message.fill")
                                }
                            }
                            Button {
                                manager.respondTwoFactor(.requestVoice(phoneID: phone.id))
                            } label: {
                                Label("语音电话 \(phone.number)", systemImage: "phone.fill")
                            }
                        }
                    case .trustedDevice(let error):
                        if let error { errorText(error) }
                        codeEntry
                    case .sms(_, let activeID, let error):
                        if let error { errorText(error) }
                        codeEntry
                        Button("重新发送短信") { manager.respondTwoFactor(.requestSMS(phoneID: activeID)) }
                    case .voice(_, let activeID, let error):
                        if let error { errorText(error) }
                        codeEntry
                        Button("重新拨打电话") { manager.respondTwoFactor(.requestVoice(phoneID: activeID)) }
                    }
                } header: {
                    Text("双重认证")
                } footer: {
                    switch challenge.request {
                    case .selectDeliveryMethod:
                        Text("选择后才会向 Apple 发送验证码。")
                    default:
                        Text("输入 6 位验证码。")
                    }
                }
                if requiresCode {
                    Section {
                        Button {
                            let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !value.isEmpty else { return }
                            manager.respondTwoFactor(.verificationCode(value))
                        } label: {
                            Text("验证")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section {
                    Button("取消登录", role: .destructive) {
                        manager.cancelTwoFactor()
                    }
                }
            }
            .navigationTitle("双重认证")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var requiresCode: Bool {
        if case .selectDeliveryMethod = challenge.request { return false }
        return true
    }

    private var codeEntry: some View {
        TextField("6 位验证码", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .onAppear { code = "" }
    }

    private func errorText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(BlinkTheme.danger)
    }
}

struct SideloadAppDetailView: View {
    @ObservedObject var manager: SideloadManager
    let itemID: UUID
    @Environment(\.dismiss) private var dismiss

    private var item: SideloadedIPA? {
        manager.library.first { $0.id == itemID }
    }

    var body: some View {
        CompatNavigationStack {
            List {
                if let item {
                    Section {
                        CompatLabeledContent("名称", value: item.name)
                        CompatLabeledContent("Bundle ID", value: item.bundleIdentifier)
                        if let signed = item.signedBundleIdentifier,
                           signed.caseInsensitiveCompare(item.bundleIdentifier) != .orderedSame {
                            CompatLabeledContent("安装 Bundle ID", value: signed)
                        }
                        CompatLabeledContent("版本", value: item.version)
                        CompatLabeledContent("到期时间", value: item.expirationDate.map {
                            $0.formatted(date: .abbreviated, time: .shortened)
                        } ?? "未安装")
                        if let renewed = item.lastRenewedAt {
                            CompatLabeledContent("上次续签", value: renewed.formatted(date: .abbreviated, time: .shortened))
                        }
                        if !item.extensionBundleIdentifiers.isEmpty {
                            CompatLabeledContent("扩展", value: "\(item.extensionBundleIdentifiers.count) 个")
                        }
                    } header: {
                        Text("IPA 信息")
                    }

                    Section {
                        Text("首次打开请在 设置 → 通用 → VPN 与设备管理 信任证书。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button {
                            SideloadManager.openTrustSettings()
                        } label: {
                            Label("打开信任设置", systemImage: "gear")
                        }
                    } header: {
                        Text("信任开发者证书")
                    }
                    Section {
                        Button {
                            let targetID = item.id
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                manager.requestInstallChoice(for: [targetID])
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if manager.showsBusyOverlay {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Label(item.expirationDate != nil ? "重新安装" : "安装",
                                      systemImage: item.expirationDate != nil ? "arrow.clockwise.circle" : "arrow.down.circle")
                            }
                        }
                        .disabled(manager.isBusy)
                        Button(role: .destructive) {
                            manager.deleteIPA(item)
                            dismiss()
                        } label: {
                            Label("删除 IPA", systemImage: "trash")
                        }
                    } header: {
                        Text("操作")
                    } footer: {
                        if let error = item.lastError {
                            Text(error).foregroundStyle(BlinkTheme.danger)
                        } else {
                            Text("可选独立应用（原 Bundle ID 优先）或子应用（不改 Bundle ID）。")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(item?.name ?? "IPA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
        }
    }
}

struct IPAURLImportSheet: View {
    @ObservedObject var manager: SideloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var localError: String?

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    TextField("https://example.com/app.ipa", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("粘贴剪贴板链接") {
                        if let text = UIPasteboard.general.string {
                            link = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                } header: {
                    Text("IPA 链接")
                } footer: {
                    Text("按包内 Info.plist 识别 Bundle ID，不校验文件名。")
                }
                Section {
                    Button {
                        Task {
                            localError = nil
                            let idsBefore = Set(manager.library.map(\.id))
                            if let message = await manager.importIPAFromLink(link, autoInstall: false) {
                                localError = message
                            } else {
                                let itemID = manager.library.first(where: { !idsBefore.contains($0.id) })?.id
                                dismiss()
                                if let itemID {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                        manager.requestInstallChoice(for: [itemID])
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if manager.showsBusyOverlay { ProgressView().controlSize(.small) }
                            Spacer()
                            Text(manager.showsBusyOverlay ? (manager.busyText ?? "下载中…") : "下载并导入")
                                .font(.body.weight(.semibold))
                            Spacer()
                        }
                    }
                    .disabled(manager.isBusy || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let localError {
                    Section {
                        Text(localError)
                            .font(.footnote)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("从链接导入 IPA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }
}

struct SideloadSourcesSheet: View {
    @ObservedObject var manager: SideloadManager
    @ObservedObject private var iconStore = AppIconStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var sourceURL = ""
    @State private var adding = false
    @State private var addError: String?
    @State private var autoOpenFirstSource = false

    private var trimmedURL: String {
        sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "globe")
                            .foregroundStyle(.secondary)
                        TextField("https://example.com/source.json", text: $sourceURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if adding {
                            ProgressView()
                        } else {
                            Button("添加") {
                                addSource()
                            }
                            .disabled(trimmedURL.isEmpty || manager.isBusy)
                        }
                    }
                    if let addError, !addError.isEmpty {
                        Text(addError)
                            .font(.footnote)
                            .foregroundStyle(Theme.red)
                    }
                } header: {
                    Text("添加软件源")
                } footer: {
                    Text("输入 AltStore / SideStore JSON 源地址。")
                }

                Section {
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["GT_SOURCE_OPEN_FIRST"] != nil,
                       let first = manager.sources.first {
                        NavigationLink(isActive: $autoOpenFirstSource) {
                            SideloadSourceDetailView(manager: manager, sourceID: first.id,
                                                     onCloseSourcesForInstall: { dismiss() })
                        } label: {
                            EmptyView()
                        }
                        .hidden()
                    }
                    #endif
                    if manager.sources.isEmpty {
                        Text("还没有添加软件源")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(manager.sources) { source in
                            NavigationLink {
                                SideloadSourceDetailView(manager: manager, sourceID: source.id,
                                                         onCloseSourcesForInstall: { dismiss() })
                            } label: {
                                HStack(spacing: 12) {
                                    AppIconView(image: iconStore.remoteIcon(for: source.iconURL),
                                                name: source.name, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.name)
                                            .foregroundStyle(.primary)
                                        Text(source.displaySubtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let error = manager.sourceErrors[source.id], !error.isEmpty {
                                            Text(error)
                                                .font(.caption2)
                                                .foregroundStyle(Theme.red)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if manager.sourceLoadingIDs.contains(source.id) {
                                        ProgressView()
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    manager.removeSource(source.id)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    Task { await manager.refreshSource(source.id) }
                                } label: {
                                    Label("刷新", systemImage: "arrow.clockwise")
                                }
                                .tint(Theme.accent)
                            }
                        }
                    }
                } header: {
                    Text("已添加（\(manager.sources.count)）")
                } footer: {
                    Text("左滑刷新或删除；点按查看应用。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("软件源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("刷新全部") {
                        Task { await manager.refreshAllSources() }
                    }
                    .disabled(manager.sources.isEmpty || manager.isBusy)
                }
            }
            .task { await manager.refreshSourcesIfNeeded() }
            .task(id: manager.sources.map { $0.iconURL ?? "" }.joined(separator: "|")) {
                iconStore.loadRemote(urlStrings: manager.sources.map(\.iconURL))
            }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.environment["GT_SOURCE_OPEN_FIRST"] != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        autoOpenFirstSource = true
                    }
                }
                #endif
            }
            .overlay {
                BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }

    private func addSource() {
        let raw = trimmedURL
        guard !raw.isEmpty else { return }
        adding = true
        addError = nil
        Task { @MainActor in
            do {
                _ = try await manager.addSource(url: raw)
                sourceURL = ""
            } catch {
                addError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            adding = false
        }
    }
}

struct SideloadSourceDetailView: View {
    @ObservedObject var manager: SideloadManager
    @ObservedObject private var iconStore = AppIconStore.shared
    let sourceID: UUID
    var onCloseSourcesForInstall: (() -> Void)? = nil
    @State private var query = ""
    @State private var autoOpenFirstApp = false

    private var source: SideloadSource? {
        manager.sources.first(where: { $0.id == sourceID })
    }

    private var feed: AltStoreFeed? {
        manager.sourceFeeds[sourceID]
    }

    private var filteredApps: [AltStoreApp] {
        guard let feed else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return feed.apps }
        return feed.apps.filter { app in
            app.name.lowercased().contains(trimmed)
                || app.bundleIdentifier.lowercased().contains(trimmed)
                || (app.developerName ?? "").lowercased().contains(trimmed)
        }
    }

    private var sourceIconRequestKey: String {
        let feedURLs = (feed?.apps ?? []).map { $0.iconURL ?? "" }
        return ([source?.iconURL ?? ""] + feedURLs).joined(separator: "|")
    }

    private func sourceAppIcon(_ app: AltStoreApp) -> UIImage? {
        iconStore.remoteIcon(for: app.iconURL) ?? iconStore.icon(for: app.bundleIdentifier)
    }

    var body: some View {
        List {
            if let source {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name)
                            .font(.headline)
                        if let subtitle = source.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let identifier = source.identifier, !identifier.isEmpty {
                            Text("标识：\(identifier)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(source.displayURL)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if let refreshed = source.lastRefreshedAt {
                            Text("最近刷新：\(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Button {
                        Task { await manager.refreshSource(sourceID) }
                    } label: {
                        if manager.sourceLoadingIDs.contains(sourceID) {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在刷新…")
                            }
                        } else {
                            Label("刷新软件源", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(manager.sourceLoadingIDs.contains(sourceID))
                } header: {
                    Text("软件源")
                }
            }

            if let error = manager.sourceErrors[sourceID], !error.isEmpty {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                    Button {
                        Task { await manager.refreshSource(sourceID) }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("加载失败")
                }
            }

            if manager.sourceLoadingIDs.contains(sourceID) && feed == nil {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在读取软件源…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if feed != nil {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索应用名称、Bundle ID 或开发者", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索")
                        }
                    }
                }
                Section {
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["GT_SOURCE_OPEN_APP"] != nil,
                       let firstApp = filteredApps.first {
                        NavigationLink(isActive: $autoOpenFirstApp) {
                            SideloadSourceAppDetailView(manager: manager, sourceID: sourceID, app: firstApp,
                                                        onCloseSourcesForInstall: onCloseSourcesForInstall)
                        } label: {
                            EmptyView()
                        }
                        .hidden()
                    }
                    #endif
                    if filteredApps.isEmpty {
                        Text(query.isEmpty ? "软件源中没有应用" : "没有匹配的应用")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredApps) { app in
                            NavigationLink {
                                SideloadSourceAppDetailView(manager: manager, sourceID: sourceID, app: app,
                                                            onCloseSourcesForInstall: onCloseSourcesForInstall)
                            } label: {
                                HStack(spacing: 12) {
                                    AppIconView(image: sourceAppIcon(app), name: app.name, size: 32, fallbackColor: sourceTintColor(app))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name)
                                        Text(app.bundleIdentifier)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let developer = app.developerName, !developer.isEmpty {
                                            Text(developer)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if let latest = app.latestVersion {
                                        Text(latest.version)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("应用（\(filteredApps.count)）")
                } footer: {
                    Text("点按查看介绍与版本，安装时选择独立或子应用。")
                }
            } else if source == nil {
                Section {
                    Text("软件源已被删除")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(source?.name ?? "软件源")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if manager.sourceFeeds[sourceID] == nil && manager.sourceErrors[sourceID] == nil {
                await manager.refreshSource(sourceID)
            }
        }
        .task(id: sourceIconRequestKey) {
            iconStore.loadRemote(urlStrings: [source?.iconURL] + (feed?.apps ?? []).map(\.iconURL))
            iconStore.load(bundleIDs: (feed?.apps ?? []).map(\.bundleIdentifier))
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["GT_SOURCE_OPEN_APP"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    autoOpenFirstApp = true
                }
            }
            #endif
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
        }
    }
}

struct SideloadSourceAppDetailView: View {
    @ObservedObject var manager: SideloadManager
    @ObservedObject private var iconStore = AppIconStore.shared
    let sourceID: UUID
    let app: AltStoreApp
    var onCloseSourcesForInstall: (() -> Void)? = nil
    @State private var downloadingVersionID: String?
    @State private var alertTitle = ""
    @State private var alertMessage: String?

    private func sizeText(_ bytes: Int64?) -> String {
        guard let bytes else { return "未知" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "日期未知" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    AppIconView(image: iconStore.remoteIcon(for: app.iconURL) ?? iconStore.icon(for: app.bundleIdentifier),
                                name: app.name, size: 52, fontSize: 20, cornerRadius: 12,
                                fallbackColor: sourceTintColor(app))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name)
                            .font(.headline)
                        if let developer = app.developerName, !developer.isEmpty {
                            Text(developer)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(app.bundleIdentifier)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                }
                if let description = app.localizedDescription, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(app.versions) { version in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(version.displayVersion)
                                .font(.headline)
                            Spacer()
                            Text(dateText(version.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            Label(sizeText(version.size), systemImage: "internaldrive")
                            if let minOS = version.minOSVersion, !minOS.isEmpty {
                                Label("iOS \(minOS)+", systemImage: "iphone")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        if let note = version.localizedDescription, !note.isEmpty {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            download(version)
                        } label: {
                            HStack(spacing: 6) {
                                if downloadingVersionID == version.id {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(.white)
                                    Text("正在下载安装包…")
                                } else {
                                    Image(systemName: "arrow.down.circle")
                                        .symbolRenderingMode(.monochrome)
                                    Text("安装")
                                }
                            }
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accentFill)
                        .disabled(manager.isBusy || downloadingVersionID != nil)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("版本（\(app.versions.count)）")
            } footer: {
                Text("校验 Bundle ID 后选择安装方式。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.iconURL ?? "") {
            iconStore.loadRemote(urlStrings: [app.iconURL])
            iconStore.load(bundleIDs: [app.bundleIdentifier])
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func download(_ version: AltStoreVersion) {
        guard let source = manager.sources.first(where: { $0.id == sourceID }) else {
            alertTitle = "下载未完成"
            alertMessage = "软件源已被删除，请返回后重新添加。"
            return
        }
        downloadingVersionID = version.id
        Task { @MainActor in
            let result = await manager.downloadSourceApp(app: app, version: version, source: source)
            downloadingVersionID = nil
            if let error = result.error {
                alertTitle = "下载未完成"
                alertMessage = error
            } else if let itemID = result.itemID {
                if let closeSources = onCloseSourcesForInstall {
                    closeSources()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        manager.requestInstallChoice(for: [itemID])
                    }
                } else {
                    manager.requestInstallChoice(for: [itemID])
                }
            }
        }
    }
}

struct InstalledSideloadAppDetailView: View {
    @ObservedObject var manager: SideloadManager
    let bundleID: String
    @Environment(\.dismiss) private var dismiss
    @State private var showUninstallConfirm = false
    @State private var showRenameBundleID = false
    @State private var renameBundleIDDraft = ""
    @State private var showRenameAppName = false
    @State private var renameAppNameDraft = ""
    @State private var showRestoreDefaultConfirm = false
    @State private var customizationNotice: String?
    @State private var showDataBrowser = false
    @State private var showBundleBrowser = false
    @State private var bundleURL: URL?
    @State private var infoPlist: [String: Any]?
    @State private var profile: InstalledAppProfileDetails?
    @State private var extensions: [InstalledAppExtensionInfo] = []
    @State private var backupNotice: String?

    private var app: InstalledDeviceApp? {
        manager.installedApps.first {
            $0.bundleIdentifier.caseInsensitiveCompare(bundleID) == .orderedSame
        }
    }

    private var inspectionKey: String {
        guard let app else { return bundleID }
        return [
            bundleID,
            app.path,
            app.version,
            app.shortVersion,
            String(app.profileExpiration?.timeIntervalSince1970 ?? 0)
        ].joined(separator: "|")
    }

    var body: some View {
        CompatNavigationStack {
            List {
                if let app {
                    let isSelf = app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
                    Section {
                        HStack(spacing: 14) {
                            AppIconView(image: manager.installedAppIcon(for: app),
                                name: app.name, size: 60, fontSize: 24, cornerRadius: 14)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name)
                                    .font(.title3.weight(.semibold))
                                Text(app.bundleIdentifier)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                if isSelf {
                                    Text("当前运行的 GT Go")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section {
                        CompatLabeledContent("状态", value: statusText(app))
                        CompatLabeledContent("版本", value: versionText(app))
                        if let owner = manager.ownerAppleID(for: app) ?? app.ownerAppleID, !owner.isEmpty {
                            CompatLabeledContent(app.channel == .appStore ? "Apple ID" : "签名账号", value: owner)
                        }
                        if app.channel == .appStore, let region = AppStoreRegion.displayName(for: app.storeFront) {
                            CompatLabeledContent("商店区域", value: region)
                        }
                        if let teamName = profile?.teamName, !teamName.isEmpty {
                            CompatLabeledContent("团队名称", value: teamName)
                        }
                        if let team = profile?.teamID ?? app.teamIdentifier, !team.isEmpty {
                            CompatLabeledContent("团队 ID", value: team)
                        }
                        CompatLabeledContent("有效期", value: installedExpiryText(app))
                        if let created = profile?.creationDate {
                            CompatLabeledContent("刷新时间", value: InstalledAppInspector.formattedDate(created))
                        }
                        if let installed = app.installDate {
                            CompatLabeledContent("安装时间", value: InstalledAppInspector.formattedDate(installed))
                        }
                        if let executable = infoPlist?["CFBundleExecutable"] as? String, !executable.isEmpty {
                            CompatLabeledContent("可执行文件", value: executable)
                        }
                        if let appID = profile?.applicationIdentifier, !appID.isEmpty {
                            CompatLabeledContent("应用标识", value: appID)
                        }
                        if let summary = manager.customizationSummary(for: app) {
                            CompatLabeledContent("自定义", value: summary)
                        }
                    } header: {
                        Text("通用信息")
                    }

                    Section {
                        if let profile {
                            NavigationLink {
                                InstalledAppProfileDetailView(appName: app.name, details: profile)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.name)
                                        .foregroundStyle(.primary)
                                    if let uuid = profile.uuid {
                                        Text("描述文件标识：\(uuid)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        } else {
                            Text("未读取到描述文件")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("描述文件（已重签）")
                    }

                    Section {
                        if let infoPlist {
                            NavigationLink {
                                InstalledAppPlistView(title: "Info.plist", plist: infoPlist)
                            } label: {
                                Text("查看应用配置（\(infoPlist.count) 项）")
                            }
                        } else {
                            Text("未读取到应用配置")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("应用配置（已重签）")
                    }

                    Section {
                        if extensions.isEmpty {
                            Text("无应用扩展")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(extensions) { ext in
                                NavigationLink {
                                    InstalledAppExtensionDetailView(ext: ext)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(ext.name)
                                            .foregroundStyle(.primary)
                                        Text(ext.bundleIdentifier)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if !ext.version.isEmpty {
                                            Text("版本 \(ext.version)\(ext.build.isEmpty ? "" : " (\(ext.build))")")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("应用扩展")
                    }

                    Section {
                        if bundleURL != nil {
                            Button {
                                showBundleBrowser = true
                            } label: {
                                Label("浏览应用包内容", systemImage: "folder")
                            }
                        }
                        Button {
                            showDataBrowser = true
                        } label: {
                            Label("查看数据文件夹", systemImage: "internaldrive")
                        }
                    } header: {
                        Text("资源")
                    }

                    Section {
                        Button {
                            _ = manager.openInstalledApp(app)
                        } label: {
                            Label("打开应用", systemImage: "arrow.up.forward.app")
                        }
                        if app.channel != .appStore {
                            Button {
                                Task { _ = await manager.renewInstalledApp(app) }
                            } label: {
                                HStack(spacing: 8) {
                                    if manager.showsBusyOverlay {
                                        ProgressView().controlSize(.small)
                                    }
                                    Label(isSelf ? "续签本机 GT Go" : "更新描述",
                                          systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            .disabled(manager.isBusy)
                            Button {
                                Task { _ = await manager.resignInstalledApp(app) }
                            } label: {
                                Label("重新签名（本地副本）", systemImage: "signature")
                            }
                            .disabled(manager.isBusy)
                            Button {
                                Task { _ = await manager.reinstallInstalledApp(app) }
                            } label: {
                                Label("重新安装", systemImage: "arrow.clockwise.circle")
                            }
                            .disabled(manager.isBusy)
                            if !isSelf && !app.isLeftoverData {
                                Button {
                                    renameAppNameDraft = app.name
                                    showRenameAppName = true
                                } label: {
                                    Label("修改名称", systemImage: "pencil")
                                }
                                .disabled(manager.isBusy)
                                Button {
                                    pickInstalledAppIcon(app)
                                } label: {
                                    Label("修改图标", systemImage: "photo")
                                }
                                .disabled(manager.isBusy)
                                Button {
                                    renameBundleIDDraft = app.bundleIdentifier
                                    showRenameBundleID = true
                                } label: {
                                    Label("修改包名", systemImage: "tag")
                                }
                                .disabled(manager.isBusy)
                                if manager.hasInstalledAppCustomization(for: app) {
                                    Button(role: .destructive) {
                                        showRestoreDefaultConfirm = true
                                    } label: {
                                        Label("还原默认名称与图标", systemImage: "arrow.uturn.backward")
                                    }
                                    .disabled(manager.isBusy)
                                }
                            }
                        }
                        Button {
                            Task {
                                let result = await manager.backupInstalledApp(app)
                                if let path = result.path {
                                    backupNotice = "已备份应用包到：\n\(path)"
                                } else {
                                    backupNotice = result.error ?? "备份失败"
                                }
                            }
                        } label: {
                            Label("备份应用包（ZIP 到 Documents）", systemImage: "archivebox")
                        }
                        .disabled(manager.isBusy)
                        Button(role: .destructive) {
                            showUninstallConfirm = true
                        } label: {
                            Label("卸载应用", systemImage: "trash")
                        }
                        .disabled(manager.isBusy)
                    } header: {
                        Text("操作")
                    } footer: {
                        Text(isSelf ? "仅更新描述文件，不重启。" : "续签只更新描述；重签/重装会覆盖应用包。")
                    }
                } else {
                    Section {
                        Text("该应用已不在本机应用列表，可能已被卸载。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("应用详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .compatSheetDragIndicator()
        .task(id: inspectionKey) {
            loadInspection()
        }
        .sheet(isPresented: $showDataBrowser) {
            if let app {
                AppDataBrowserView(app: app)
            }
        }
        .sheet(isPresented: $showBundleBrowser) {
            if let bundleURL, let app {
                InstalledAppBundleBrowserView(bundleURL: bundleURL, title: app.name)
            }
        }
        .confirmationDialog("卸载「\(app?.name ?? "")」？",
                            isPresented: $showUninstallConfirm,
                            titleVisibility: .visible) {
            Button("卸载应用", role: .destructive) {
                let target = bundleID
                Task {
                    if await manager.uninstall(bundleID: target) {
                        dismiss()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(app?.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
                 ? "将卸载当前 GT Go，完成后退出并清除数据。"
                 : "将卸载该应用并移除其应用数据，且无法恢复。")
        }
        .alert("应用备份", isPresented: Binding(
            get: { backupNotice != nil },
            set: { if !$0 { backupNotice = nil } }
        )) {
            Button("好", role: .cancel) { backupNotice = nil }
        } message: {
            Text(backupNotice ?? "")
        }
        .alert("修改包名", isPresented: $showRenameBundleID) {
            TextField("Bundle ID", text: $renameBundleIDDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("修改") {
                guard let app else { return }
                let newID = renameBundleIDDraft
                Task { @MainActor in
                    if await manager.renameBundleIdentifier(for: app, to: newID) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("独立应用无法不重装改包名：将用新包名重签安装、迁移数据并卸载旧应用。")
        }
        .alert("修改应用名称", isPresented: $showRenameAppName) {
            TextField("应用名称", text: $renameAppNameDraft)
            Button("取消", role: .cancel) {}
            Button("修改") {
                guard let app else { return }
                let name = renameAppNameDraft
                customizationNotice = nil
                Task { @MainActor in
                    let ok = await manager.renameInstalledAppDisplayName(for: app, to: name)
                    if ok {
                        loadInspection()
                        customizationNotice = "已修改名称，原应用已备份到 Documents/GTGoAppBackups/OriginalApps，可随时还原默认。"
                    } else {
                        customizationNotice = manager.errorMessage ?? "修改失败"
                    }
                }
            }
        } message: {
            Text("修改前会自动备份原应用包，重签安装并保留数据。")
        }
        .alert("还原默认名称与图标？", isPresented: $showRestoreDefaultConfirm) {
            Button("取消", role: .cancel) {}
            Button("还原默认", role: .destructive) {
                guard let app else { return }
                Task { @MainActor in
                    let ok = await manager.restoreInstalledAppDefaultCustomization(for: app)
                    if ok {
                        loadInspection()
                        customizationNotice = "已还原默认名称与图标，数据已保留。"
                    } else {
                        customizationNotice = manager.errorMessage ?? "还原失败"
                    }
                }
            }
        } message: {
            Text("将使用原应用备份重签安装，并保留当前数据。")
        }
        .alert("修改应用", isPresented: Binding(
            get: { customizationNotice != nil },
            set: { if !$0 { customizationNotice = nil } }
        )) {
            Button("好", role: .cancel) { customizationNotice = nil }
        } message: {
            Text(customizationNotice ?? "")
        }
    }

    private func pickInstalledAppIcon(_ app: InstalledDeviceApp) {
        IconPhotoPickerPresenter.shared.present { image in
            guard let image else { return }
            Task { @MainActor in
                let ok = await manager.setInstalledAppIcon(for: app, image: image)
                if ok {
                    loadInspection()
                    customizationNotice = "已修改图标，原应用已备份到 Documents/GTGoAppBackups/OriginalApps，可随时还原默认。"
                } else {
                    customizationNotice = manager.errorMessage ?? "修改失败"
                }
            }
        }
    }

    private func loadInspection() {
        guard let app else {
            bundleURL = nil
            infoPlist = nil
            profile = nil
            extensions = []
            return
        }
        guard let url = manager.installedAppBundleURL(for: app) else {
            bundleURL = nil
            infoPlist = nil
            profile = nil
            extensions = []
            return
        }
        bundleURL = url
        let inspection = InstalledAppInspector.inspect(bundleAt: url)
        infoPlist = inspection.infoPlist
        profile = manager.installedAppProfileDetails(for: app) ?? inspection.profile
        extensions = inspection.extensions
    }

    private func versionText(_ app: InstalledDeviceApp) -> String {
        let short = app.shortVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let build = app.version.trimmingCharacters(in: .whitespacesAndNewlines)
        if short.isEmpty && build.isEmpty { return "—" }
        if short.isEmpty { return build }
        if build.isEmpty || build == short { return short }
        return "\(short) (\(build))"
    }

    private func effectiveExpiration(_ app: InstalledDeviceApp) -> Date? {
        if let date = app.profileExpiration { return date }
        if app.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame {
            return SelfAppProfile.current().expirationDate
        }
        return profile?.expirationDate
    }

    private func statusText(_ app: InstalledDeviceApp) -> String {
        guard let date = effectiveExpiration(app) else { return "已安装" }
        return date > Date() ? "有效" : "已过期"
    }

    private func installedExpiryText(_ app: InstalledDeviceApp) -> String {
        guard let date = effectiveExpiration(app) else {
            return "未读取到描述文件"
        }
        if date <= Date() { return "已到期（\(date.formatted(date: .abbreviated, time: .shortened))）" }
        let days = max(0, Int(ceil(date.timeIntervalSinceNow / 86400)))
        let remaining = days == 0 ? "即将到期" : "剩余 \(days) 天"
        return "\(remaining) · 到期 \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

struct AccountAppsSheet: View {
    @ObservedObject var manager: SideloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeleteAccountApp: SideloadAccountApp?
    @State private var accountNotice: String?

    private static let expiryFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        CompatNavigationStack {
            List {
                if let accountNotice {
                    Section {
                        Text(accountNotice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    if manager.activeAccount == nil {
                        Text("请先登录 Apple ID")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if manager.isLoadingAccountApps {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在查询账户应用…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if manager.accountApps.isEmpty {
                        Text("暂无账户应用数据")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button {
                            Task { await manager.refreshAccountApps() }
                        } label: {
                            Label("查询账户应用", systemImage: "arrow.clockwise")
                        }
                    } else {
                        ForEach(manager.accountApps) { app in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                    Text(app.bundleIdentifier)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(profileSummary(for: app))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 8)
                                Text(app.isInstalled ? "已安装" : (app.isInLibrary ? "书库" : "未安装"))
                                    .font(.caption)
                                    .foregroundStyle(app.isInstalled ? BlinkTheme.success : .secondary)
                            }
                            .contentShape(Rectangle())
                            .contextMenu {
                                if app.canDeleteAppID {
                                    Button(role: .destructive) {
                                        pendingDeleteAccountApp = app
                                    } label: {
                                        Label("注销 App ID", systemImage: "trash")
                                    }
                                } else {
                                    Button {} label: {
                                        Label("已安装且关联描述文件，需先卸载应用", systemImage: "lock.fill")
                                    }
                                    .disabled(true)
                                }
                            }
                        }
                    }
                } header: {
                    Text("账户应用（\(manager.accountApps.count)）")
                } footer: {
                    Text("长按无描述文件或未安装项可注销；免费账号最多 10 个，约 7 天过期。")
                }
            }
            .listStyle(.insetGrouped)
            .confirmationDialog(
                pendingDeleteAccountApp.map { "注销 App ID「\($0.bundleIdentifier)」？" } ?? "注销 App ID？",
                isPresented: Binding(
                    get: { pendingDeleteAccountApp != nil },
                    set: { if !$0 { pendingDeleteAccountApp = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("注销 App ID", role: .destructive) {
                    guard let target = pendingDeleteAccountApp else { return }
                    pendingDeleteAccountApp = nil
                    Task {
                        if await manager.deleteAccountApp(target) {
                            accountNotice = "已注销 App ID：\(target.bundleIdentifier)"
                        }
                    }
                }
                Button("取消", role: .cancel) { pendingDeleteAccountApp = nil }
            } message: {
                if let target = pendingDeleteAccountApp {
                    if target.hasProvisioningProfile {
                        Text("将移除「\(target.bundleIdentifier)」，相关描述文件会失效；已安装应用请先卸载。")
                    } else {
                        Text("将移除「\(target.bundleIdentifier)」。该 App ID 没有关联描述文件，可直接注销。")
                    }
                }
            }
            .navigationTitle("账户应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("刷新") {
                        Task { await manager.refreshAccountApps() }
                    }
                    .disabled(manager.activeAccount == nil || manager.isLoadingAccountApps)
                }
            }
            .task {
                if manager.activeAccount != nil && !manager.isLoadingAccountApps {
                    await manager.refreshAccountApps()
                }
            }
            .alert("操作未完成", isPresented: Binding(
                get: { manager.visibleErrorMessage != nil },
                set: { if !$0 { manager.errorMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(manager.visibleErrorMessage ?? "")
            }
        }
        .overlay {
            BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
        }
        .compatSheetDetentsLarge()
        .compatSheetDragIndicator()
    }

    private func profileSummary(for app: SideloadAccountApp) -> String {
        guard let expiry = app.latestExpiration else {
            return app.profileCount > 0 ? "描述文件 \(app.profileCount) 个" : "暂无有效描述文件"
        }
        let count = app.profileCount > 0 ? "描述文件 \(app.profileCount) 个 · " : ""
        let dateText = Self.expiryFormatter.string(from: expiry)
        if expiry <= Date() {
            return "\(count)已到期（\(dateText)）"
        }
        let days = max(0, Int(ceil(expiry.timeIntervalSinceNow / 86400)))
        let remaining = days == 0 ? "不足 1 天" : "剩余 \(days) 天"
        return "\(count)\(remaining) · 到期 \(dateText)"
    }
}

private func sourceTintColor(_ app: AltStoreApp) -> Color {
    var hex = (app.tintColor ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if hex.hasPrefix("#") { hex.removeFirst() }
    if hex.count == 6, let value = UInt32(hex, radix: 16) {
        return Color(hex: value)
    }
    return Theme.accent
}

struct AppIconView: View {
    let image: UIImage?
    let name: String
    var size: CGFloat = 36
    var fontSize: CGFloat = 15
    var cornerRadius: CGFloat = 8
    var fallbackColor: Color = Theme.accent

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(fallbackColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct InstalledAppsSheet: View {
    @ObservedObject var manager: SideloadManager
    @StateObject private var iconStore = AppIconStore.shared
    @Environment(\.dismiss) private var dismiss

    private enum ViewMode: String, CaseIterable, Identifiable {
        case apps = "应用"
        case cache = "缓存清理"
        var id: String { rawValue }
    }

    @State private var mode: ViewMode = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["GT_SHOW_CACHE_CLEANER"] != nil {
            return .cache
        }
        #endif
        return .apps
    }()
    @State private var query = ""
    @State private var channelFilter: ChannelFilter = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["GT_SIDELOAD_FILTER"] == "leftover" {
            return .leftover
        }
        #endif
        return .all
    }()
    @State private var ownerFilter = "all"
    @State private var sortKey: SortKey = .installDate
    @State private var sortDescending = true
    @State private var browsingApp: InstalledDeviceApp?
    @State private var detailApp: InstalledDeviceApp?
    @State private var profileApp: InstalledDeviceApp?
    @State private var bundleApp: InstalledDeviceApp?
    @State private var backupNotice: String?
    @State private var pendingLeftoverDeletion: InstalledDeviceApp?

    @State private var isSelecting = false
    @State private var selectedAppIDs = Set<String>()
    @State private var pendingBatchUninstall = false

    @State private var cacheSelection = Set<String>()
    @State private var pendingCacheClean = false

    @State private var operationTitle = ""
    @State private var operationMessage = ""
    @State private var showOperationAlert = false

    enum ChannelFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case sideload = "侧载"
        case enterprise = "企业"
        case appStore = "商店"
        case leftover = "残留数据"

        var id: String { rawValue }

        var channel: InstalledAppChannel? {
            switch self {
            case .all: return nil
            case .sideload: return .sideload
            case .enterprise: return .enterprise
            case .appStore: return .appStore
            case .leftover: return .leftover
            }
        }
    }

    enum SortKey: String, CaseIterable, Identifiable {
        case installDate = "安装日期"
        case lastUsed = "使用日期"
        case size = "占用大小"
        case name = "应用名称"

        var id: String { rawValue }
        var title: String { rawValue }
    }

    private var iconRequestKey: String {
        let ids: [String]
        if mode == .apps {
            ids = filteredApps.filter { $0.channel == .appStore || $0.channel == .leftover }.map(\.bundleIdentifier)
        } else {
            ids = filteredCacheItems.map(\.bundleIdentifier)
        }
        return ids.joined(separator: ",")
    }

    private var ownerOptions: [String] {
        var set = Set(manager.accounts.map(\.appleID))
        for app in manager.installedApps {
            if let owner = app.ownerAppleID ?? manager.ownerAppleID(for: app), !owner.isEmpty {
                set.insert(owner)
            }
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var isFiltering: Bool {
        !trimmedQuery.isEmpty || channelFilter != .all || ownerFilter != "all"
    }

    private var filteredApps: [InstalledDeviceApp] {
        let trimmed = trimmedQuery
        let filtered = manager.installedApps.filter { app in
            if let channel = channelFilter.channel, app.channel != channel { return false }
            if ownerFilter != "all" {
                let owner = manager.ownerAppleID(for: app)
                if ownerFilter == "unknown" {
                    guard owner == nil || owner?.isEmpty == true else { return false }
                } else if owner != ownerFilter {
                    return false
                }
            }
            guard !trimmed.isEmpty else { return true }
            return app.name.lowercased().contains(trimmed)
                || app.bundleIdentifier.lowercased().contains(trimmed)
        }
        return filtered.sorted(by: sortComparator)
    }

    private var filteredCacheItems: [AppCacheItem] {
        let trimmed = trimmedQuery
        let filtered = manager.appCacheItems.filter { item in
            guard !trimmed.isEmpty else { return true }
            return item.name.lowercased().contains(trimmed)
                || item.bundleIdentifier.lowercased().contains(trimmed)
        }
        return filtered.sorted { $0.totalBytes > $1.totalBytes }
    }

    private var selectedApps: [InstalledDeviceApp] {
        manager.installedApps.filter { selectedAppIDs.contains($0.id) }
    }

    private var selectedCacheItems: [AppCacheItem] {
        manager.appCacheItems.filter { cacheSelection.contains($0.id) }
    }

    private var totalCacheBytes: Int64 {
        manager.appCacheItems.reduce(Int64(0)) { $0 + $1.totalBytes }
    }

    private var selectedCacheBytes: Int64 {
        selectedCacheItems.reduce(Int64(0)) { $0 + $1.totalBytes }
    }

    private func sortComparator(_ lhs: InstalledDeviceApp, _ rhs: InstalledDeviceApp) -> Bool {
        switch sortKey {
        case .lastUsed, .installDate:
            let l = (sortKey == .lastUsed ? lhs.lastUsedDate : lhs.installDate) ?? .distantPast
            let r = (sortKey == .lastUsed ? rhs.lastUsedDate : rhs.installDate) ?? .distantPast
            if l == r {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return sortDescending ? l > r : l < r
        case .size:
            let l = lhs.usageBytes ?? -1
            let r = rhs.usageBytes ?? -1
            if l == r {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return sortDescending ? l > r : l < r
        case .name:
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if cmp == .orderedSame {
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
            return sortDescending ? cmp == .orderedDescending : cmp == .orderedAscending
        }
    }

    private var ownerLabel: String {
        if ownerFilter == "all" { return "全部" }
        if ownerFilter == "unknown" { return "未知" }
        return ownerFilter
    }

    private var sortDirectionLabel: String { sortDescending ? "降序" : "升序" }

    private func sizeText(_ bytes: Int64?) -> String {
        guard let bytes else { return "未知" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "未知" }
        return Self.dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func filterPillLabel(icon: String, title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption)
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
        }
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Picker("应用管理", selection: $mode) {
                        ForEach(ViewMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if mode == .apps && manager.installedAppsScanning {
                    Section {
                        scanProgressView(status: manager.installedAppsStatus,
                                         progress: manager.installedAppsProgress)
                    }
                }
                if mode == .cache && (manager.appCacheScanning || manager.appCacheCleaning) {
                    Section {
                        scanProgressView(status: manager.appCacheStatus,
                                         progress: manager.appCacheProgress)
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(mode == .apps ? "搜索应用名称或 Bundle ID" : "搜索 App", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索")
                        }
                    }
                    if mode == .apps {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Menu {
                                    ForEach(ChannelFilter.allCases) { item in
                                        Button {
                                            channelFilter = item
                                        } label: {
                                            if channelFilter == item {
                                                Label(item.rawValue, systemImage: "checkmark")
                                            } else {
                                                Text(item.rawValue)
                                            }
                                        }
                                    }
                                } label: {
                                    filterPillLabel(icon: "line.3.horizontal.decrease",
                                                    title: channelFilter.rawValue)
                                }
                                .nativeGlassButtonStyle()
                                .controlSize(.small)
                                .accessibilityLabel("渠道筛选：\(channelFilter.rawValue)")

                                Menu {
                                    Button("全部") { ownerFilter = "all" }
                                    ForEach(ownerOptions, id: \.self) { owner in
                                        Button(owner) { ownerFilter = owner }
                                    }
                                    Button("未知") { ownerFilter = "unknown" }
                                } label: {
                                    filterPillLabel(icon: "person.crop.circle",
                                                    title: ownerLabel == "全部" ? "归属" : ownerLabel)
                                }
                                .nativeGlassButtonStyle()
                                .controlSize(.small)
                                .accessibilityLabel("归属筛选：\(ownerLabel)")

                                Menu {
                                    ForEach(SortKey.allCases) { key in
                                        Button {
                                            sortKey = key
                                        } label: {
                                            if key == sortKey {
                                                Label(key.title, systemImage: "checkmark")
                                            } else {
                                                Text(key.title)
                                            }
                                        }
                                    }
                                } label: {
                                    filterPillLabel(icon: "arrow.up.arrow.down",
                                                    title: sortKey.title)
                                }
                                .nativeGlassButtonStyle()
                                .controlSize(.small)
                                .accessibilityLabel("排序：\(sortKey.title)")

                                Button {
                                    sortDescending.toggle()
                                } label: {
                                    Image(systemName: sortDescending ? "arrow.down" : "arrow.up")
                                        .font(.footnote.weight(.semibold))
                                        .frame(minWidth: 18)
                                }
                                .nativeGlassButtonStyle()
                                .controlSize(.small)
                                .accessibilityLabel(sortDirectionLabel)
                                .accessibilityHint("切换为\(sortDescending ? "升序" : "降序")")
                            }
                            .padding(.vertical, 1)
                        }
                    }
                }

                if mode == .apps {
                    appsContent
                } else {
                    cacheContent
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("本机应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        Button {
                            selectAllCurrentMode()
                        } label: {
                            Label("全选", systemImage: "checkmark.circle")
                        }
                        Button {
                            invertCurrentModeSelection()
                        } label: {
                            Label("反选", systemImage: "circle.lefthalf.filled")
                        }
                        Button {
                            clearCurrentModeSelection()
                        } label: {
                            Label("全不选", systemImage: "circle")
                        }
                    } label: {
                        Text(isSelecting ? "取消" : "选择")
                    } primaryAction: {
                        toggleSelectionMode()
                    }
                    .disabled(currentSelectableIDs.isEmpty || selectionBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if mode == .apps && isSelecting {
                        Button("卸载（\(selectedAppIDs.count)）") {
                            pendingBatchUninstall = true
                        }
                        .disabled(selectedAppIDs.isEmpty || manager.isBusy)
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task {
                if mode == .cache {
                    await refreshCachesThenSelect()
                } else if manager.installedAppManagementEnabled && (manager.installedApps.isEmpty || manager.installedAppsCacheStale) && !manager.installedAppsScanning {
                    await manager.refreshInstalledApps()
                }
            }
            .task(id: iconRequestKey) {
                iconStore.load(bundleIDs: iconRequestKey.isEmpty ? [] : iconRequestKey.components(separatedBy: ","))
            }
            .task(id: manager.installedApps.count) {
                await manager.preloadInstalledAppIcons(for: manager.installedApps)
            }
            .refreshable {
                if mode == .apps {
                    await manager.refreshInstalledApps()
                } else {
                    await refreshCachesThenSelect()
                }
            }
            .compatOnChange(of: mode) { _, newValue in
                isSelecting = false
                selectedAppIDs.removeAll()
                cacheSelection.removeAll()
                if newValue == .cache {
                    cacheSelection.removeAll()
                    if manager.appCacheItems.isEmpty {
                        Task { await refreshCachesThenSelect() }
                    }
                } else {
                    cacheSelection.removeAll()
                    if (manager.installedApps.isEmpty || manager.installedAppsCacheStale) && !manager.installedAppsScanning {
                        Task { await manager.refreshInstalledApps() }
                    }
                }
            }

            .sheet(item: $browsingApp) { app in
                AppDataBrowserView(app: app)
            }
            .sheet(item: $detailApp) { app in
                InstalledSideloadAppDetailView(manager: manager, bundleID: app.bundleIdentifier)
            }
            .sheet(item: $profileApp) { app in
                InstalledAppProfileSheet(manager: manager, app: app)
            }
            .sheet(item: $bundleApp) { app in
                InstalledAppBundleSheet(manager: manager, app: app)
            }
            .alert("应用备份", isPresented: Binding(
                get: { backupNotice != nil },
                set: { if !$0 { backupNotice = nil } }
            )) {
                Button("好", role: .cancel) { backupNotice = nil }
            } message: {
                Text(backupNotice ?? "")
            }
            .confirmationDialog("卸载所选应用？",
                                isPresented: $pendingBatchUninstall,
                                titleVisibility: .visible) {
                Button("卸载 \(selectedAppIDs.count) 个项目", role: .destructive) {
                    performBatchUninstall()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(batchUninstallMessage)
            }
            .confirmationDialog("清理所选缓存？",
                                isPresented: $pendingCacheClean,
                                titleVisibility: .visible) {
                Button("清理 \(cacheSelection.count) 个应用（\(sizeText(selectedCacheBytes))）", role: .destructive) {
                    performCacheClean()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空所选应用的 Caches 与 tmp。")
            }
            .confirmationDialog("删除残留数据？",
                                isPresented: Binding(
                                    get: { pendingLeftoverDeletion != nil },
                                    set: { if !$0 { pendingLeftoverDeletion = nil } }
                                ),
                                titleVisibility: .visible) {
                Button("删除残留数据", role: .destructive) {
                    guard let target = pendingLeftoverDeletion else { return }
                    pendingLeftoverDeletion = nil
                    Task { _ = await manager.deleteLeftoverData(for: target) }
                }
                Button("取消", role: .cancel) { pendingLeftoverDeletion = nil }
            } message: {
                Text(pendingLeftoverDeletion.map { "将移除 \($0.name) 的数据，无法恢复。" } ?? "")
            }
            .alert(operationTitle, isPresented: $showOperationAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(operationMessage)
            }
            .overlay {
                BusyOverlay(isVisible: manager.showsBusyOverlay, text: manager.busyText ?? "")
            }
        }
        .compatSheetDetentsLarge()
        .compatSheetDragIndicator()
    }

    @ViewBuilder
    private func scanProgressView(status: String, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(status.isEmpty ? "正在扫描…" : status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: max(0.01, min(1, progress)))
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var appsContent: some View {
        Section {
            if !PairingStore.hasClassicPairing {
                Button {
                    dismiss()
                    AppRouter.shared.goToDevicePairing()
                } label: {
                    Label("打开设备配对", systemImage: "link.badge.plus")
                }
            }
            if !manager.deviceMessage.isEmpty {
                Text(manager.deviceMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if filteredApps.isEmpty {
                Text(manager.installedAppsScanning ? "正在读取应用列表…" : (isFiltering ? "没有匹配的应用" : "暂无可显示的应用"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredApps) { app in
                    HStack(spacing: 12) {
                        if isSelecting {
                            Button {
                                toggleAppSelection(app)
                            } label: {
                                Image(systemName: selectedAppIDs.contains(app.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAppIDs.contains(app.id) ? Theme.accent : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            if isSelecting {
                                toggleAppSelection(app)
                            } else {
                                browsingApp = app
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AppIconView(image: manager.installedAppIcon(for: app) ?? iconStore.icon(for: app.bundleIdentifier), name: displayName(for: app))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName(for: app))
                                        .foregroundStyle(.primary)
                                    Text("\(app.bundleIdentifier) · \(app.shortVersion.isEmpty ? (app.version.isEmpty ? "—" : app.version) : app.shortVersion)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text("\(ownershipSummary(for: app)) · 占用 \(sizeText(app.usageBytes))")
                                        .font(.caption2)
                                        .foregroundStyle(app.isLeftoverData ? Theme.amber : .secondary)
                                        .lineLimit(1)
                                    Text("安装 \(dateText(app.installDate)) · 最近使用 \(dateText(app.lastUsedDate))")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if !isSelecting {
                            Menu {
                                if !app.isLeftoverData {
                                    Button {
                                        _ = manager.openInstalledApp(app)
                                    } label: {
                                        Label("打开应用", systemImage: "arrow.up.forward.app")
                                    }
                                }
                                Button {
                                    detailApp = app
                                } label: {
                                    Label("应用信息", systemImage: "info.circle")
                                }
                                Button {
                                    browsingApp = app
                                } label: {
                                    Label("查看数据文件夹", systemImage: "folder")
                                }
                                Button {
                                    bundleApp = app
                                } label: {
                                    Label("浏览应用包内容", systemImage: "shippingbox")
                                }
                                if !app.isLeftoverData {
                                    Button {
                                        profileApp = app
                                    } label: {
                                        Label("描述文件", systemImage: "doc.text.below.ecg")
                                    }
                                    Button {
                                        backupApp(app)
                                    } label: {
                                        Label("备份应用包", systemImage: "archivebox")
                                    }
                                }
                                if app.isLeftoverData {
                                    Button(role: .destructive) {
                                        pendingLeftoverDeletion = app
                                    } label: {
                                        Label("删除残留数据", systemImage: "trash")
                                    }
                                } else {
                                    if let item = manager.library.first(where: {
                                        $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                                    }) {
                                        Button {
                                            Task { _ = await manager.renewItem(id: item.id) }
                                        } label: {
                                            Label("续签", systemImage: "arrow.triangle.2.circlepath")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        Task { await uninstallSingle(app) }
                                    } label: {
                                        Label("卸载", systemImage: "trash")
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.body)
                                    .frame(width: 36, height: 36)
                            }
                            .accessibilityLabel("应用操作")
                        }
                    }
                    .contentShape(Rectangle())
                    .contextMenu {
                        if !app.isLeftoverData {
                            Button {
                                _ = manager.openInstalledApp(app)
                            } label: {
                                Label("打开应用", systemImage: "arrow.up.forward.app")
                            }
                        }
                        Button {
                            detailApp = app
                        } label: {
                            Label("应用信息", systemImage: "info.circle")
                        }
                        Button {
                            browsingApp = app
                        } label: {
                            Label("查看数据文件夹", systemImage: "folder")
                        }
                        Button {
                            bundleApp = app
                        } label: {
                            Label("浏览应用包内容", systemImage: "shippingbox")
                        }
                        if !app.isLeftoverData {
                            Button {
                                profileApp = app
                            } label: {
                                Label("描述文件", systemImage: "doc.text.below.ecg")
                            }
                            Button {
                                backupApp(app)
                            } label: {
                                Label("备份应用包", systemImage: "archivebox")
                            }
                        }
                        if app.isLeftoverData {
                            Button(role: .destructive) {
                                pendingLeftoverDeletion = app
                            } label: {
                                Label("删除残留数据", systemImage: "trash")
                            }
                        } else {
                            if let item = manager.library.first(where: {
                                $0.bundleIdentifier.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                            }) {
                                Button {
                                    Task { _ = await manager.renewItem(id: item.id) }
                                } label: {
                                    Label("续签", systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            Button(role: .destructive) {
                                Task { await uninstallSingle(app) }
                            } label: {
                                Label("卸载", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        } header: {
            Text(isSelecting ? "已选择（\(selectedAppIDs.count)）" : "应用（\(filteredApps.count)）")
        } footer: {
            Text("点按查看数据；「选择」可多选，长按全选/反选。")
        }
    }

    @ViewBuilder
    private var cacheContent: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("可释放")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(sizeText(totalCacheBytes))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("\(manager.appCacheItems.count) 个应用/扩展有可清理缓存")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        Section {
            Button(role: .destructive) {
                pendingCacheClean = true
            } label: {
                Label("清理已选缓存（\(cacheSelection.count)）", systemImage: "trash")
            }
            .disabled(cacheSelection.isEmpty || manager.appCacheScanning || manager.appCacheCleaning)
        }
        Section {
            if filteredCacheItems.isEmpty {
                Text(manager.appCacheScanning ? "正在统计缓存…" : (trimmedQuery.isEmpty ? "暂无缓存可清理" : "没有匹配的应用"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredCacheItems) { item in
                    HStack(spacing: 12) {
                        if isSelecting {
                            Image(systemName: cacheSelection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(cacheSelection.contains(item.id) ? Theme.accent : .secondary)
                        }
                        AppIconView(image: iconStore.icon(for: item.bundleIdentifier), name: item.name)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text("缓存 \(sizeText(item.cacheBytes)) · 临时 \(sizeText(item.tempBytes))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(sizeText(item.totalBytes))
                            .font(.subheadline.weight(.semibold))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard isSelecting else { return }
                        toggleCacheSelection(item)
                    }
                }
            }
        } header: {
            Text(isSelecting ? "已选择（\(cacheSelection.count)）" : "应用缓存（\(filteredCacheItems.count)）")
        } footer: {
            Text("「选择」可多选，长按全选/反选；扫描 Caches 与 tmp，自动跳过 GT Go。")
        }
    }

    private var selectionBusy: Bool {
        mode == .apps ? manager.installedAppsScanning : (manager.appCacheScanning || manager.appCacheCleaning)
    }

    private var currentSelectableIDs: [String] {
        mode == .apps ? filteredApps.map(\.id) : filteredCacheItems.map(\.id)
    }

    private func toggleSelectionMode() {
        isSelecting.toggle()
        if !isSelecting {
            selectedAppIDs.removeAll()
            cacheSelection.removeAll()
        }
    }

    private func selectAllCurrentMode() {
        isSelecting = true
        if mode == .apps {
            selectedAppIDs = Set(filteredApps.map(\.id))
        } else {
            cacheSelection = Set(filteredCacheItems.map(\.id))
        }
    }

    private func invertCurrentModeSelection() {
        isSelecting = true
        if mode == .apps {
            let all = Set(filteredApps.map(\.id))
            selectedAppIDs = all.subtracting(selectedAppIDs)
        } else {
            let all = Set(filteredCacheItems.map(\.id))
            cacheSelection = all.subtracting(cacheSelection)
        }
    }

    private func clearCurrentModeSelection() {
        if mode == .apps {
            selectedAppIDs.removeAll()
        } else {
            cacheSelection.removeAll()
        }
    }

    private func toggleCacheSelection(_ item: AppCacheItem) {
        if cacheSelection.contains(item.id) {
            cacheSelection.remove(item.id)
        } else {
            cacheSelection.insert(item.id)
        }
    }

    private func backupApp(_ app: InstalledDeviceApp) {
        Task {
            let result = await manager.backupInstalledApp(app)
            if let path = result.path {
                backupNotice = "已备份应用包到：\n\(path)"
            } else {
                backupNotice = result.error ?? "备份失败"
            }
        }
    }

    private func displayName(for app: InstalledDeviceApp) -> String {
        if app.name.caseInsensitiveCompare(app.bundleIdentifier) != .orderedSame {
            return app.name
        }
        return iconStore.name(for: app.bundleIdentifier) ?? app.name
    }

    private func ownershipSummary(for app: InstalledDeviceApp) -> String {
        let owner = app.ownerAppleID ?? manager.ownerAppleID(for: app) ?? ""
        switch app.channel {
        case .sideload:
            return owner.isEmpty ? "侧载" : owner
        case .enterprise:
            return owner.isEmpty ? "企业" : "企业 · 企业：\(owner)"
        case .appStore:
            let region = AppStoreRegion.displayName(for: app.storeFront)
            var parts = ["商店"]
            if !owner.isEmpty { parts.append("Apple ID：\(owner)") }
            if let region, !region.isEmpty { parts.append(region) }
            return parts.joined(separator: " · ")
        case .leftover:
            return owner.isEmpty ? "残留数据" : "残留数据 · 原归属：\(owner)"
        }
    }

    private var batchUninstallMessage: String {
        let selected = selectedApps
        let leftovers = selected.filter { $0.isLeftoverData }.count
        let installed = selected.count - leftovers
        var parts: [String] = []
        if installed > 0 { parts.append("卸载 \(installed) 个已安装应用") }
        if leftovers > 0 { parts.append("删除 \(leftovers) 个残留数据容器") }
        if parts.isEmpty { return "请选择要卸载的项目。" }
        return "将" + parts.joined(separator: "，并") + "，操作无法恢复。"
    }

    private func toggleAppSelection(_ app: InstalledDeviceApp) {
        if selectedAppIDs.contains(app.id) {
            selectedAppIDs.remove(app.id)
        } else {
            selectedAppIDs.insert(app.id)
        }
    }

    private func refreshCachesThenSelect() async {
        cacheSelection.removeAll()
        await manager.refreshAppCaches()
    }

    private func uninstallSingle(_ app: InstalledDeviceApp) async {
        let ok = await manager.uninstall(bundleID: app.bundleIdentifier)
        if !ok {
            operationTitle = "操作未完成"
            operationMessage = manager.errorMessage ?? "卸载失败"
            manager.errorMessage = nil
            showOperationAlert = true
        }
    }

    private func performBatchUninstall() {
        let selected = selectedApps
        guard !selected.isEmpty else { return }
        Task {
            let result = await manager.uninstall(apps: selected)
            selectedAppIDs.removeAll()
            isSelecting = false
            if result.failed.isEmpty {
                operationTitle = "卸载完成"
                operationMessage = "已移除 \(result.removed) 个项目。"
            } else {
                operationTitle = "部分项目未卸载"
                operationMessage = "已移除 \(result.removed) 个，未完成：\(result.failed.joined(separator: "、"))" + (manager.errorMessage.map { "\n\($0)" } ?? "")
                manager.errorMessage = nil
            }
            showOperationAlert = true
        }
    }

    private func performCacheClean() {
        let items = selectedCacheItems
        guard !items.isEmpty else { return }
        Task {
            let result = await manager.cleanCaches(items)
            cacheSelection.removeAll()
            operationTitle = result.failed.isEmpty ? "清理完成" : "部分缓存未清理"
            var text = "已释放 \(sizeText(result.freed))"
            if !result.failed.isEmpty {
                text += "；未完全清理：\(result.failed.prefix(6).joined(separator: "、"))"
                if result.failed.count > 6 { text += " 等 \(result.failed.count) 个" }
            }
            operationMessage = text
            showOperationAlert = true
        }
    }
}

struct AppDataBrowserView: View {
    let app: InstalledDeviceApp
    @Environment(\.dismiss) private var dismiss
    @State private var model: AppModel?
    @State private var errorMessage: String?
    @State private var loading = true
    @State private var path: [Route] = []

    var body: some View {
        Group {
            if let model, let root = model.baseURL {
                CompatRouteNavigationStack(path: $path) {
                    BrowserView(url: root, onOpenRoute: { path.append($0) })
                        .environmentObject(model)
                        .environmentObject(AppRouter.shared)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                } destination: { route in
                    ExternalBrowserRouteDestination(route: route, model: model, path: $path)
                }
                .externalBrowserPresentation(model: model)
            } else if let errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(28)
            } else {
                ProgressView("正在定位应用数据文件夹…")
            }
        }
        .task(id: app.bundleIdentifier) {
            await resolveContainer()
        }
    }

    @MainActor
    private func resolveContainer() async {
        loading = true
        errorMessage = nil
        model = nil
        let sandbox = SandboxEscape.shared()
        var path: String?
        if !app.container.isEmpty, sandbox.grantAccess(app.container) {
            path = app.container
        }
        if path == nil {
            path = await Task.detached(priority: .userInitiated) {
                sandbox.findContainer(forBundleID: app.bundleIdentifier)
            }.value
        }
        guard let path else {
            errorMessage = sandbox.hotdogHasCarrier
                ? "未找到该应用的数据容器，可能已被系统清理或尚未创建。"
                : "需要在文件功能中启用 hotd0g 沙箱访问后，才能查看其他应用的数据文件夹。"
            loading = false
            return
        }
        _ = sandbox.grantAccess(path)
        let containerURL = URL(fileURLWithPath: path, isDirectory: true)
        let external = AppModel(externalContainerURL: containerURL, title: app.name)
        if external.mode == .unavailable {
            errorMessage = "无法访问该应用的数据文件夹：\(sandbox.statusDescription)"
        } else {
            model = external
        }
        loading = false
    }
}
