import SwiftUI
import WebKit

/// 人资（考勤网页）功能的设置入口（设置 Tab → 人资设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @AppStorage("punch.mode") private var punchMode = "deeplink"
    @AppStorage("punch.path") private var punchPath = "/mobile/uk/application"
    @AppStorage("punch.shortcutName") private var punchShortcutName = "广铁通快捷指令"
    @AppStorage("hcm.wechatCookieExperiment") private var weChatCookieExperiment = false
    @AppStorage("hcm.wechatContainerPath") private var weChatContainerPath = ""
    @ObservedObject private var weChatSync = WeChatSessionSync.shared
    @State private var confirmClearWeb = false
    @State private var clearDone = false

    private var punchTargetName: String {
        EmobileDeepLinks.item(for: punchPath)?.name ?? punchPath
    }

    var body: some View {
        List {
            Section {
                Picker("网页标识", selection: $webUA) {
                    Text("微信内置").tag("wechat")
                    Text("兼容浏览器").tag("browser")
                }
                .onChange(of: webUA) { _, _ in
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                }
            } header: {
                Text("人资网页")
            } footer: {
                Text("默认微信内置；切换后重开人资页生效。")
            }

            Section {
                Picker("跳转方式", selection: $punchMode) {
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
                Text("右上角按钮跳转")
            } footer: {
                Text("深链直达小组件页面；快捷指令运行指定指令。")
            }

            Section {
                Button("清除网页数据", role: .destructive) {
                    confirmClearWeb = true
                }
            } header: {
                Text("网站数据")
            } footer: {
                Text(clearDone
                     ? "已清除，重开人资页需重新登录。"
                     : "清除 Cookie 与缓存后需重新登录。")
            }

            Section {
                Toggle("启用实验面板", isOn: $weChatCookieExperiment)
                if weChatCookieExperiment {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("微信容器路径或 UUID（可选）", text: $weChatContainerPath)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("自动查找失败时，可粘贴 WQ Files 顶部显示的容器路径或 UUID。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        weChatSync.inspect()
                    } label: {
                        Label("仅检测微信 Cookie", systemImage: "magnifyingglass")
                    }
                    .disabled(weChatSync.isBusy)
                    Button {
                        weChatSync.importToWebView()
                    } label: {
                        Label("同步到人资页并重载", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(weChatSync.isBusy)
                    HStack(alignment: .top, spacing: 8) {
                        if weChatSync.isBusy { ProgressView().controlSize(.small) }
                        Text(weChatSync.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !weChatSync.details.isEmpty {
                        DisclosureGroup("检测详情（\(weChatSync.details.count)）") {
                            ForEach(weChatSync.details, id: \.self) { line in
                                Text(line)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            } header: {
                Text("实验：微信组件会话同步")
            } footer: {
                Text("通过 hotd0g 读取本机微信的 WKWebView Cookie 并导入人资页，仅用于真机验证；Cookie 只在内存中使用，不打印、不保存。读取/导入可能使微信内人资页掉线，请谨慎开启。")
            }
        }
        .contentMargins(.bottom, 64, for: .scrollContent)
        .navigationTitle("人资设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除网页数据？", isPresented: $confirmClearWeb, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                let store = WKWebsiteDataStore.default()
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                 modifiedSince: .distantPast) {
                    clearDone = true
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除 Cookie 与缓存。")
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
                Text("可输入广铁通 Web 路径，下方为预设页面。")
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
                Text("路径来自广铁通内置路由，含 id 需补全。")
            }
        }
        .contentMargins(.bottom, 64, for: .scrollContent)
        .navigationTitle("跳转目标")
        .navigationBarTitleDisplayMode(.inline)
    }
}
