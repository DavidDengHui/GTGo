import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SideloadHomeView: View {
    @ObservedObject private var manager = SideloadManager.shared
    @State private var showLogin = false
    @State private var showImporter = false
    @State private var showLinkImport = false
    @State private var showInstalledApps = false
    @State private var showSources = false
    @State private var selectedItemID: UUID?

    var body: some View {
        List {
            accountSection
            accountAppsSection
            librarySection
            sourcesSection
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
            if env["GT_SHOW_SOURCES"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showSources = true }
            }
            if let sourceURL = env["GT_SOURCE_ADD_URL"], !sourceURL.isEmpty {
                Task {
                    _ = try? await manager.addSource(url: sourceURL)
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
                        let error = await manager.downloadSourceApp(app: app, version: version, source: source)
                        print("GT_SOURCE_DOWNLOAD_RESULT: \(error ?? "ok")")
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
        .sheet(isPresented: $showSources) {
            SideloadSourcesSheet(manager: manager)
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
                if manager.accounts.count > 1 {
                    Menu {
                        ForEach(manager.accounts) { account in
                            Button {
                                manager.switchAccount(to: account.id)
                            } label: {
                                Label(account.appleID + (account.id == manager.activeAccount?.id ? " ✓" : ""),
                                      systemImage: account.id == manager.activeAccount?.id ? "checkmark.circle.fill" : "person.circle")
                            }
                        }
                        Divider()
                        Button {
                            showLogin = true
                        } label: {
                            Label("登录另一个 Apple ID", systemImage: "person.badge.plus")
                        }
                    } label: {
                        Label("切换 / 添加 Apple ID（\(manager.accounts.count)）", systemImage: "person.2")
                    }
                } else {
                    Button {
                        showLogin = true
                    } label: {
                        Label("登录另一个 Apple ID", systemImage: "person.badge.plus")
                    }
                }
                Button("退出当前账号", role: .destructive) {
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
            Text("来自 Apple Developer 账户的 App ID（主应用与扩展各占一个），包含未安装到本机的应用。免费账号最多 10 个 App ID，约一周后过期；相同包名会复用已有 App ID，不重复占用。")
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
                    HStack(spacing: 10) {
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
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            Task { _ = await manager.renewItem(id: item.id) }
                        } label: {
                            if manager.activeInstallItemID == item.id {
                                HStack(spacing: 4) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("安装中")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.accent.opacity(0.16), in: Capsule())
                            } else if item.expirationDate != nil {
                                HStack(spacing: 4) {
                                    Image(systemName: "clock")
                                        .font(.caption2)
                                    Text(expiryLabel(item))
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(expiryColor(item))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(expiryColor(item).opacity(0.12), in: Capsule())
                            } else {
                                Text("安装")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Theme.accent.opacity(0.12), in: Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(manager.isBusy)
                        .accessibilityLabel(manager.activeInstallItemID == item.id ? "正在安装 \(item.name)" : (item.expirationDate != nil ? "续签 \(item.name)，\(expiryLabel(item))" : "安装 \(item.name)"))
                    }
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
            Text("IPA 书库")
        } footer: {
            Text("点按应用名称查看详情；右侧有效期按钮可单独续签，未安装项显示「安装」。底部「全部续签」处理全部项；通过本 App 安装的包名统一追加 .GTGoXXXXXX 后缀。")
        }
    }

    private var sourcesSection: some View {
        Section {
            Button {
                showSources = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("软件源")
                            .foregroundStyle(.primary)
                        Text(manager.sources.isEmpty
                             ? "添加 AltStore 格式软件源，浏览并下载应用"
                             : "已添加 \(manager.sources.count) 个源，可浏览应用并下载 IPA")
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
            Text("软件源")
        } footer: {
            Text("支持 AltStore / SideStore 的 JSON 软件源，下载的 IPA 会校验包内真实 Bundle ID 后加入书库。")
        }
    }

    private var installedSummaryText: String {
        if manager.installedApps.isEmpty { return "打开应用抽屉并刷新列表" }
        let leftovers = manager.installedApps.filter { $0.isLeftoverData }.count
        let installedCount = manager.installedApps.count - leftovers
        if leftovers > 0 {
            return "已安装 \(installedCount) 个，残留数据 \(leftovers) 个，可搜索、筛选、续签或卸载"
        }
        return "已安装 \(installedCount) 个，可搜索、筛选、续签或卸载"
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
                        Text(installedSummaryText)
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
                        Text("首次安装后首次打开若提示「未受信任的开发者」，请到 设置 → 通用 → VPN 与设备管理 → 开发者 App，选择对应的 Apple ID 并点击「信任」。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("信任开发者证书")
                    }
                    Section {
                        Button {
                            Task {
                                if await manager.renewItem(id: item.id) { dismiss() }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if manager.isBusy {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Label("安装", systemImage: "arrow.down.circle")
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
                        } else if item.signedBundleIdentifier != nil {
                            Text("通过本 App 安装的包名统一带 .GTGoXXXXXX 后缀，方便辨认；续签会沿用该包名。")
                        } else {
                            Text("使用当前 Apple ID 与设备配对安装；通过本 App 安装会自动在包名末尾追加 .GTGoXXXXXX 后缀，后续续签沿用。")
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
            BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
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

struct SideloadSourcesSheet: View {
    @ObservedObject var manager: SideloadManager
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
                    Text("输入 AltStore / SideStore 格式的 JSON 源地址，确认格式有效后保存。")
                }

                Section {
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["GT_SOURCE_OPEN_FIRST"] != nil,
                       let first = manager.sources.first {
                        NavigationLink(isActive: $autoOpenFirstSource) {
                            SideloadSourceDetailView(manager: manager, sourceID: first.id)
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
                                SideloadSourceDetailView(manager: manager, sourceID: source.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(String(source.name.prefix(1)).uppercased())
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(Theme.indigo, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                    Text("左滑软件源可刷新或删除；点按进入应用列表，选择版本下载到 IPA 书库。")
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
                BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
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
    let sourceID: UUID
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
                            SideloadSourceAppDetailView(manager: manager, sourceID: sourceID, app: firstApp)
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
                                SideloadSourceAppDetailView(manager: manager, sourceID: sourceID, app: app)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(String(app.name.prefix(1)).uppercased())
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                    Text("点按应用查看介绍与各版本下载；下载后加入 IPA 书库。")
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
            BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
        }
    }
}

struct SideloadSourceAppDetailView: View {
    @ObservedObject var manager: SideloadManager
    let sourceID: UUID
    let app: AltStoreApp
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
                    Text(String(app.name.prefix(1)).uppercased())
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                                    Text("正在下载…")
                                } else {
                                    Label("下载到 IPA 书库", systemImage: "arrow.down.circle")
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.isBusy || downloadingVersionID != nil)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("版本（\(app.versions.count)）")
            } footer: {
                Text("下载后会校验包内真实 Bundle ID 与软件源声明一致，再加入 IPA 书库；可在侧载页重签名安装。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")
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
            let error = await manager.downloadSourceApp(app: app, version: version, source: source)
            downloadingVersionID = nil
            if let error {
                alertTitle = "下载未完成"
                alertMessage = error
            } else {
                alertTitle = "已加入 IPA 书库"
                alertMessage = "\(app.name) \(version.displayVersion) 已下载并校验，可在侧载页的 IPA 书库中重签名安装。"
            }
        }
    }
}

struct InstalledAppsSheet: View {
    @ObservedObject var manager: SideloadManager
    @Environment(\.dismiss) private var dismiss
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
    @State private var pendingLeftoverDeletion: InstalledDeviceApp?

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
        case lastUsed = "使用日期"
        case installDate = "安装日期"
        case size = "占用大小"
        case name = "应用名称"

        var id: String { rawValue }
        var title: String { rawValue }
    }

    private var ownerOptions: [String] {
        var set = Set(manager.accounts.map(\.appleID))
        for app in manager.installedApps {
            if let owner = manager.ownerAppleID(for: app), !owner.isEmpty {
                set.insert(owner)
            }
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var isFiltering: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || channelFilter != .all || ownerFilter != "all"
    }

    private var filteredApps: [InstalledDeviceApp] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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

    private var sortDirectionLabel: String {
        sortDescending ? "降序" : "升序"
    }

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
                    Picker("渠道", selection: $channelFilter) {
                        ForEach(ChannelFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Text("归属")
                        Spacer()
                        Menu {
                            Button("全部") { ownerFilter = "all" }
                            ForEach(ownerOptions, id: \.self) { owner in
                                Button(owner) { ownerFilter = owner }
                            }
                            Button("未知") { ownerFilter = "unknown" }
                        } label: {
                            HStack(spacing: 4) {
                                Text(ownerLabel)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                        }
                    }
                    HStack {
                        Text("排序")
                        Spacer()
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
                            HStack(spacing: 4) {
                                Text(sortKey.title)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                        }
                        Button {
                            sortDescending.toggle()
                        } label: {
                            Label(sortDirectionLabel, systemImage: sortDescending ? "arrow.down" : "arrow.up")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("切换为\(sortDescending ? "升序" : "降序")")
                    }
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
                        Text(isFiltering ? "没有匹配的应用" : "暂无可显示的应用")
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
                                            Text("\(app.bundleIdentifier) · \(app.shortVersion.isEmpty ? (app.version.isEmpty ? "—" : app.version) : app.shortVersion)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            Text("\(app.channel.rawValue) · 归属：\(manager.ownerAppleID(for: app) ?? "未知")")
                                                .font(.caption2)
                                                .foregroundStyle(app.isLeftoverData ? Theme.amber : .secondary)
                                                .lineLimit(1)
                                            Text("占用 \(sizeText(app.usageBytes)) · 安装 \(dateText(app.installDate))")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                            Text("最近使用 \(dateText(app.lastUsedDate))")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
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
                                            Task { _ = await manager.uninstall(bundleID: app.bundleIdentifier) }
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
                    }
                } header: {
                    Text("应用（\(filteredApps.count)）")
                } footer: {
                    Text("点击应用查看其数据文件夹；右侧菜单可续签或卸载。卸载由系统执行，会移除应用及其数据容器（Keychain/共享组数据可能保留）。已卸载但保留数据的应用会标为「残留数据」，可在筛选中查看或删除。")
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
                Text(pendingLeftoverDeletion.map { "将移除 \($0.name) 的数据容器，且无法恢复。" } ?? "")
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
