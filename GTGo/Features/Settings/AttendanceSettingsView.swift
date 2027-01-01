import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// 人资（考勤网页）功能的设置入口（设置 Tab → 人资设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @AppStorage("hcm.tabPage") private var tabPageRaw = HCMPage.home.rawValue
    @AppStorage("punch.mode") private var punchMode = "deeplink"
    @AppStorage("punch.path") private var punchPath = "/mobile/uk/application"
    @AppStorage("punch.shortcutName") private var punchShortcutName = "广铁通快捷指令"
    @AppStorage("hcm.reuseWeChatSession") private var reuseWeChatSession = false
    @AppStorage("hcm.wechatContainerPath") private var weChatContainerPath = ""
    @AppStorage("hcm.punchCustomLocation") private var customPunchLocation = false
    @AppStorage("hcm.punchPlaceId") private var punchPlaceId = ""
    @ObservedObject private var weChatSync = WeChatSessionSync.shared
    @State private var favoritePlaces: [Place] = []
    @State private var showWeChatSyncSheet = false
    @State private var showPunchPlaceSheet = false
    @State private var confirmClearWeb = false
    @State private var clearDone = false
    @State private var autoFilledPunchPlaceID: String?

    private var selectedPunchPlace: Place? {
        favoritePlaces.first { $0.id.uuidString == punchPlaceId }
    }

    private var punchTargetName: String {
        EmobileDeepLinks.item(for: punchPath)?.name ?? punchPath
    }

    private var pageFooter: String {
        if webUA != "wechat" { return "切换后重开人资页生效。" }
        return reuseWeChatSession ? "复用微信登录前需先在页面确认登录。" : "关闭复用时按兼容模式加载。"
    }

    private var punchModeFooter: String {
        if let page = HCMPage.fromQuickMode(punchMode) { return "在本 App 打开\(page.title)。" }
        return "下拉胶囊按所选方式跳转。"
    }

    var body: some View {
        List {
            Section {
                Picker("进入页面", selection: $tabPageRaw) {
                    ForEach(HCMPage.allCases) { page in
                        Text(page.title).tag(page.rawValue)
                    }
                }
                Picker("网页标识", selection: $webUA) {
                    Text("微信内置").tag("wechat")
                    Text("兼容浏览器").tag("browser")
                }
                .compatOnChange(of: webUA) { _, newValue in
                    if newValue != "wechat", reuseWeChatSession {
                        reuseWeChatSession = false
                        weChatSync.disableReuse()
                    } else {
                        NotificationCenter.default.post(name: .hcmWebReset, object: nil)
                    }
                }
                if webUA == "wechat" {
                    Toggle("复用微信登录状态", isOn: $reuseWeChatSession)
                        .compatOnChange(of: reuseWeChatSession) { _, enabled in
                            if enabled {
                                weChatSync.importToWebView()
                            } else {
                                weChatSync.disableReuse()
                            }
                        }
                    if reuseWeChatSession {
                        Button {
                            showWeChatSyncSheet = true
                        } label: {
                            HStack {
                                Label("登录同步与高级选项", systemImage: "slider.horizontal.3")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                Toggle("自定义打卡位置", isOn: $customPunchLocation)
                if customPunchLocation {
                    if favoritePlaces.isEmpty {
                        Text("请先在「位置」页收藏地点。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            showPunchPlaceSheet = true
                        } label: {
                            HStack {
                                Text("打卡位置")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(selectedPunchPlace?.name ?? "未选择")
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            } header: {
                Text("人资网页")
            } footer: {
                Text(pageFooter)
            }

            Section {
                Picker("跳转方式", selection: $punchMode) {
                    Text("人资首页").tag(HCMPage.home.quickMode)
                    Text("移动签到").tag(HCMPage.mobileSignIn.quickMode)
                    Text("深链直达（推荐）").tag("deeplink")
                    Text("快捷指令").tag("shortcut")
                    Text("仅打开广铁通").tag("app")
                }
                if punchMode == "deeplink" {
                    NavigationLink {
                        DeepLinkTargetPicker(selected: $punchPath)
                    } label: {
                        HStack {
                            Text("跳转目标")
                            Spacer()
                            Text(punchTargetName)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if punchMode == "shortcut" {
                    TextField("快捷指令名称", text: $punchShortcutName)
                        .font(.footnote)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("下拉快捷按钮")
            } footer: {
                Text(punchModeFooter)
            }

            Section {
                Button("清除网页数据", role: .destructive) {
                    confirmClearWeb = true
                }
            } header: {
                Text("网站数据")
            } footer: {
                Text(clearDone ? "已清除，重开人资页需重新登录。" : "清除后需重新登录人资页。")
            }
        }
        .compatBottomContentMargin(64)
        .onAppear {
            if punchMode == "fieldwork" { punchMode = HCMPage.mobileSignIn.quickMode }
            favoritePlaces = WeChatJSBridge.favoritePlaces
            if customPunchLocation, punchPlaceId.isEmpty, let first = favoritePlaces.first {
                let id = first.id.uuidString
                autoFilledPunchPlaceID = id
                punchPlaceId = id
            }
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_OPEN_SYNC_DRAWER"] != nil {
                if !reuseWeChatSession { reuseWeChatSession = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showWeChatSyncSheet = true }
            }
            if env["GT_OPEN_PUNCH_PICKER"] != nil {
                if !customPunchLocation { customPunchLocation = true }
                if punchPlaceId.isEmpty, let first = favoritePlaces.first { punchPlaceId = first.id.uuidString }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showPunchPlaceSheet = true }
            }
            #endif
        }
        .compatOnChange(of: customPunchLocation) { _, enabled in
            if enabled, punchPlaceId.isEmpty, let first = favoritePlaces.first {
                punchPlaceId = first.id.uuidString
            }
            NotificationCenter.default.post(name: .hcmWebReload, object: nil)
        }
        .compatOnChange(of: punchPlaceId) { _, newValue in
            if autoFilledPunchPlaceID == newValue {
                autoFilledPunchPlaceID = nil
                return
            }
            NotificationCenter.default.post(name: .hcmWebReload, object: nil)
        }
        .navigationTitle("人资设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除网页数据？", isPresented: $confirmClearWeb, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                let store = WKWebsiteDataStore.default()
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                 modifiedSince: .distantPast) {
                    clearDone = true
                    NotificationCenter.default.post(name: .hcmWebReset, object: nil)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除 Cookie 与缓存。")
        }
        .sheet(isPresented: $showWeChatSyncSheet) {
            WeChatSyncDrawer(sync: weChatSync, containerPath: $weChatContainerPath)
                .compatSheetDetentsMediumLarge()
                .compatSheetDragIndicator()
        }
        .sheet(isPresented: $showPunchPlaceSheet) {
            CompatNavigationStack {
                PunchPlacePicker(places: favoritePlaces, selectedID: $punchPlaceId)
            }
            .compatSheetDetentsMediumLarge()
            .compatSheetDragIndicator()
        }
    }
}

/// 微信登录同步与高级选项抽屉。
private struct WeChatSyncDrawer: View {
    @ObservedObject var sync: WeChatSessionSync
    @Binding var containerPath: String
    @Environment(\.dismiss) private var dismiss
    @State private var exportedCookiesURL: URL?
    @State private var showCookieShare = false
    @State private var showCookieImporter = false

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 8) {
                        if sync.isBusy { ProgressView().controlSize(.small) }
                        Text(sync.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("同步状态")
                }

                Section {
                    Button {
                        sync.importToWebView()
                    } label: {
                        Label("重新同步微信登录", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(sync.isBusy)
                    Button {
                        sync.inspect()
                    } label: {
                        Label("仅检测", systemImage: "magnifyingglass")
                    }
                    .disabled(sync.isBusy)
                    Button {
                        sync.exportCookies { url in
                            guard let url else { return }
                            exportedCookiesURL = url
                            showCookieShare = true
                        }
                    } label: {
                        Label("导出 Cookie 文件", systemImage: "square.and.arrow.up")
                    }
                    .disabled(sync.isBusy)
                    Button {
                        showCookieImporter = true
                    } label: {
                        Label("导入 Cookie 文件", systemImage: "square.and.arrow.down")
                    }
                    .disabled(sync.isBusy)
                    Button {
                        sync.forceReload()
                    } label: {
                        Label("强制重载", systemImage: "arrow.clockwise")
                    }
                    .disabled(sync.isBusy)
                } header: {
                    Text("操作")
                }

                if !sync.details.isEmpty {
                    Section {
                        DisclosureGroup("检测详情（\(sync.details.count)）") {
                            ForEach(sync.details, id: \.self) { line in
                                Text(line)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }

                Section {
                    DisclosureGroup("高级：手动指定微信容器") {
                        TextField("容器路径或 UUID", text: $containerPath)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("自动失败时可填 WQ Files 路径或 UUID。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .compatBottomContentMargin(24)
            .navigationTitle("微信登录同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showCookieShare) {
                if let exportedCookiesURL {
                    ShareSheet(items: [exportedCookiesURL])
                }
            }
            .fileImporter(isPresented: $showCookieImporter, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result {
                    sync.importCookies(fromFile: url)
                }
            }
        }
    }
}

/// 人资自定义打卡位置：从「位置」收藏夹选择。
private struct PunchPlacePicker: View {
    let places: [Place]
    @Binding var selectedID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(places) { place in
            Button {
                selectedID = place.id.uuidString
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                            .foregroundStyle(.primary)
                        Text(place.coordinate.label)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selectedID == place.id.uuidString {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
        }
        .navigationTitle("选择打卡位置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
    }
}

/// 深链目标选择：支持自定义路径输入，也内置广铁通全部可跳转 Web 路由。
private struct DeepLinkTargetPicker: View {
    @Binding var selected: String

    private var isPreset: Bool {
        EmobileDeepLinks.items.contains { $0.path == selected }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("自定义路径")
                    Spacer(minLength: 8)
                    TextField("/mobile/…", text: $selected)
                        .multilineTextAlignment(.trailing)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if !isPreset, selected.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("留空将回退为广铁通工作台")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("自定义")
            } footer: {
                Text("输入广铁通路径或选择下方预设页面。")
            }

            Section {
                ForEach(EmobileDeepLinks.items) { item in
                    Button {
                        selected = item.path
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .foregroundStyle(.primary)
                                Text(item.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected == item.path {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("预设页面")
            } footer: {
                Text("使用广铁通内置路由，保留 id。")
            }
        }
        .compatBottomContentMargin(64)
        .navigationTitle("跳转目标")
        .navigationBarTitleDisplayMode(.inline)
    }
}
