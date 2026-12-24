import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SideloadHomeView: View {
    @ObservedObject private var manager = SideloadManager.shared
    @State private var showLogin = false
    @State private var showImporter = false
    @State private var showLinkImport = false
    @State private var showInstalledApps = false
    @State private var selectedItemID: UUID?

    var body: some View {
        List {
            accountSection
            accountAppsSection
            SideloadSettingsSection(manager: manager)
            librarySection
            installedSection
            if let status = manager.statusMessage, !status.isEmpty {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("侧载")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("续签全部") {
                    Task { await manager.renewAll(force: true, silent: false) }
                }
                .disabled(manager.isBusy)
                .accessibilityLabel("一键续签全部应用")
                Button("刷新") {
                    Task {
                        await manager.refreshInstalledApps()
                        await manager.refreshAccountApps()
                    }
                }
                .disabled(manager.isBusy)
                .accessibilityLabel("刷新本机应用与账户应用")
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
            if env["GT_SHOW_LINK_IMPORT"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showLinkImport = true }
            }
            if env["GT_SHOW_SIDELOAD_2FA"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    manager.twoFactorChallenge = SideloadTwoFactorChallenge(request: .trustedDevice(error: nil))
                }
            }
            #endif
            Task { await manager.refreshInstalledApps() }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task { _ = await manager.importIPA(from: url) }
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
        .sheet(isPresented: $showInstalledApps) {
            InstalledAppsSheet(manager: manager)
        }
        .sheet(item: Binding(
            get: { selectedItemID.flatMap { id in manager.library.first { $0.id == id } } },
            set: { selectedItemID = $0?.id }
        )) { item in
            SideloadAppDetailView(manager: manager, itemID: item.id)
        }
        .alert("操作未完成", isPresented: Binding(
            get: { manager.errorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { manager.errorMessage = nil }
        } message: {
            Text(manager.errorMessage ?? "")
        }
        .overlay {
            BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
        }
    }

    private var accountSection: some View {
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
                        Text("证书有效期至 \(expiry.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("Anisette：\(manager.anisetteMode.title)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Button("退出登录", role: .destructive) {
                    manager.logout()
                }
            } else {
                Button {
                    showLogin = true
                } label: {
                    Label("登录 Apple ID", systemImage: "person.crop.circle.badge.plus")
                }
            }
        } header: {
            Text("Apple ID")
        } footer: {
            Text(manager.activeAccount == nil ? "登录后用于续签与重签名安装。" : "密码不会保存在本机。")
        }
    }

    private var accountAppsSection: some View {
        Section {
            if manager.isLoadingAccountApps {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在查询账户应用…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if manager.accountApps.isEmpty {
                Text(manager.activeAccount == nil ? "登录后查询账户应用" : "暂无账户应用数据")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.accountApps) { app in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                            Text("\(app.bundleIdentifier) · 描述文件 \(app.profileCount)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(app.isInstalled ? "已安装" : (app.isInLibrary ? "书库" : "未安装"))
                            .font(.caption)
                            .foregroundStyle(app.isInstalled ? BlinkTheme.success : .secondary)
                    }
                }
            }
            Button {
                Task { await manager.refreshAccountApps() }
            } label: {
                Label("刷新账户应用", systemImage: "arrow.clockwise")
            }
            .disabled(manager.activeAccount == nil || manager.isLoadingAccountApps)
        } header: {
            Text("账户应用（\(manager.accountApps.count)）")
        } footer: {
            Text("来自 Apple Developer 账户的 App ID，包含未安装到本机的应用。")
        }
    }

    private var librarySection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("从文件导入 IPA", systemImage: "doc.badge.plus")
            }
            Button {
                showLinkImport = true
            } label: {
                Label("从链接导入 IPA", systemImage: "link.badge.plus")
            }
            if manager.library.isEmpty {
                Text("暂无 IPA 文件")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.library) { item in
                    Button {
                        selectedItemID = item.id
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox.fill")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .foregroundStyle(.primary)
                                Text("\(item.bundleIdentifier) · \(item.version)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text(expiryLabel(item))
                                .font(.caption)
                                .foregroundStyle(expiryColor(item))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("IPA 书库")
        } footer: {
            Text("点按查看重签名安装、续签与删除；按包内 Info.plist 的真实 Bundle ID 识别，不依赖文件名。")
        }
    }

    private var installedSection: some View {
        Section {
            if !PairingStore.hasClassicPairing {
                Button {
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
            Button {
                showInstalledApps = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2.fill")
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("查看本机应用")
                            .foregroundStyle(.primary)
                        Text(manager.installedApps.isEmpty
                             ? "打开应用抽屉并刷新列表"
                             : "已安装 \(manager.installedApps.count) 个，可搜索、续签或卸载")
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
        } header: {
            Text("本机应用")
        } footer: {
            Text("与位置共用经典配对，通过 Wi-Fi/热点本机直连操作，不占用 VPN。")
        }
    }

    private func expiryLabel(_ item: SideloadedIPA) -> String {
        guard let date = item.expirationDate else { return "未安装" }
        if date <= Date() { return "已到期" }
        let days = max(0, Int(ceil(date.timeIntervalSinceNow / 86400)))
        return days == 0 ? "即将到期" : "剩余 \(days) 天"
    }

    private func expiryColor(_ item: SideloadedIPA) -> Color {
        guard let date = item.expirationDate else { return .secondary }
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
                    ForEach([1, 2, 3, 7], id: \.self) { days in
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
                    ForEach(manager.library) { item in
                        Button("\(item.name) (\(item.bundleIdentifier))") {
                            manager.quickActionBundleID = item.bundleIdentifier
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
            }
        } header: {
            Text("续签设置")
        } footer: {
            Text(manager.scheduleFooter)
        }
    }
}

struct SideloadSettingsView: View {
    @ObservedObject private var manager = SideloadManager.shared

    var body: some View {
        List {
            Section {
                if let account = manager.activeAccount {
                    CompatLabeledContent("Apple ID", value: account.appleID)
                    CompatLabeledContent("团队", value: account.teamName)
                    if let expiry = account.certificateExpiry {
                        CompatLabeledContent("证书有效期", value: expiry.formatted(date: .abbreviated, time: .omitted))
                    }
                } else {
                    Text("尚未登录 Apple ID")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("账户")
            }
            SideloadSettingsSection(manager: manager)
            SideloadAnisetteSection(manager: manager)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("侧载设置")
        .navigationBarTitleDisplayMode(.inline)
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
                    Text("仅保存会话与证书；失败会自动切换线路并清理临时状态，直接重试即可。")
                }
                Section {
                    Button {
                        Task {
                            if await manager.login(appleID: appleID, password: password) {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(manager.isBusy ? "正在登录…" : "登录")
                            Spacer()
                        }
                    }
                    .disabled(manager.isBusy || appleID.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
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
                    Button("取消") { dismiss() }
                }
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
                    case .selectDeliveryMethod(_, let phones):
                        Button("发送到受信任设备") {
                            manager.respondTwoFactor(.requestTrustedDevice)
                        }
                        ForEach(phones) { phone in
                            Button("短信 \(phone.number)") {
                                manager.respondTwoFactor(.requestSMS(phoneID: phone.id))
                            }
                            Button("语音电话 \(phone.number)") {
                                manager.respondTwoFactor(.requestVoice(phoneID: phone.id))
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
                    Text("输入发送到 Apple 设备的 6 位验证码。")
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
                        Button {
                            Task {
                                if await manager.renewItem(id: item.id) { dismiss() }
                            }
                        } label: {
                            Label("重签名安装 / 续签", systemImage: "arrow.triangle.2.circlepath")
                        }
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
                            Text("使用当前 Apple ID 与设备配对重签名后安装。")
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
                    Text("下载后按包内 Info.plist 的真实 Bundle ID 识别，不使用文件名校验。")
                }
                Section {
                    Button {
                        Task {
                            localError = nil
                            if let message = await manager.importIPAFromLink(link) {
                                localError = message
                            } else {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if manager.isBusy { ProgressView().controlSize(.small) }
                            Spacer()
                            Text(manager.isBusy ? (manager.busyText ?? "正在下载…") : "下载并导入")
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

struct InstalledAppsSheet: View {
    @ObservedObject var manager: SideloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var browsingApp: InstalledDeviceApp?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case inLibrary = "书库"
        case other = "其他"

        var id: String { rawValue }
    }

    private var filteredApps: [InstalledDeviceApp] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let libraryIDs = Set(manager.library.map { $0.bundleIdentifier.lowercased() })
        return manager.installedApps.filter { app in
            let inLibrary = libraryIDs.contains(app.bundleIdentifier.lowercased())
            switch filter {
            case .all: break
            case .inLibrary: guard inLibrary else { return false }
            case .other: guard !inLibrary else { return false }
            }
            guard !trimmed.isEmpty else { return true }
            return app.name.lowercased().contains(trimmed)
                || app.bundleIdentifier.lowercased().contains(trimmed)
        }
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索应用名称或 Bundle ID", text: $query)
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
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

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
                        Text(query.isEmpty && filter == .all
                             ? "暂无可显示的应用"
                             : "没有匹配的应用")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredApps) { app in
                            HStack(spacing: 12) {
                                Button {
                                    browsingApp = app
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(String(app.name.prefix(1)).uppercased())
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 32, height: 32)
                                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.name)
                                                .foregroundStyle(.primary)
                                            Text("\(app.bundleIdentifier) · \(app.shortVersion.isEmpty ? app.version : app.shortVersion)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 8)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Menu {
                                    Button {
                                        browsingApp = app
                                    } label: {
                                        Label("查看数据文件夹", systemImage: "folder")
                                    }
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
                                        Task { _ = await manager.uninstall(bundleID: app.bundleIdentifier) }
                                    } label: {
                                        Label("卸载", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.body)
                                        .frame(width: 36, height: 36)
                                }
                                .accessibilityLabel("应用操作")
                            }
                        }
                    }
                } header: {
                    Text("应用（\(filteredApps.count)）")
                } footer: {
                    Text("点击应用查看其数据文件夹；右侧菜单可续签或卸载。卸载由系统执行，会移除应用及其数据容器（Keychain/共享组数据可能保留）。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("本机应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await manager.refreshInstalledApps() }
            .sheet(item: $browsingApp) { app in
                AppDataBrowserView(app: app)
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }
}

struct AppDataBrowserView: View {
    let app: InstalledDeviceApp
    @Environment(\.dismiss) private var dismiss
    @State private var model: AppModel?
    @State private var errorMessage: String?
    @State private var loading = true

    var body: some View {
        Group {
            if let model, let root = model.baseURL {
                CompatNavigationStack {
                    BrowserView(url: root)
                        .environmentObject(model)
                        .environmentObject(AppRouter.shared)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                }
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
