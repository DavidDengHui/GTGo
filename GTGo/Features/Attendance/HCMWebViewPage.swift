import CoreLocation
import SwiftUI
import UIKit
import WebKit

/// 人资页可选的落地页面：人资首页或移动签到。
enum HCMPage: String, CaseIterable, Identifiable {
    case home
    case mobileSignIn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "人资首页"
        case .mobileSignIn: return "移动签到"
        }
    }

    var path: String {
        switch self {
        case .home:
            return "/hcm/v/"
        case .mobileSignIn:
            return "/hcm/v/#/common_model_nav/info?c_model=TimeSignIn&meta_state=punch_vue&base_object_str=time.sign.in&model=TimeSignIn&key=time_punch_in&caption=%E6%89%93%E5%8D%A1&nav_state=vue"
        }
    }

    var url: URL { URL(string: HCMWebViewPage.host + path)! }

    /// 「快捷人资」下拉快捷按钮中对应本页面的模式值。
    var quickMode: String {
        switch self {
        case .home: return "hcmHome"
        case .mobileSignIn: return "mobileSignIn"
        }
    }

    static func fromQuickMode(_ mode: String) -> HCMPage? {
        switch mode {
        case HCMPage.home.quickMode: return .home
        case HCMPage.mobileSignIn.quickMode: return .mobileSignIn
        case "fieldwork": return .mobileSignIn
        default: return nil
        }
    }
}

/// 人资：可见 HCM WebView 主页；顶部下拉出现「快捷人资」胶囊（点击经广铁通深链跳转），
/// 下拉超过阈值松手刷新，游客态右上角提供登录入口。
struct HCMWebViewPage: View {
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @AppStorage("hcm.reuseWeChatSession") private var reuseWeChatSession = false
    @AppStorage("hcm.tabPage") private var tabPageRaw = HCMPage.home.rawValue
    @ObservedObject private var weChatSync = WeChatSessionSync.shared
    /// 微信 UA 但未复用微信登录（或微信 OAuth 失效）时，回退 Safari UA 以保证登录页可用。
    @State private var browserLoginFallback = (UserDefaults.standard.string(forKey: "hcm.webUA") ?? "wechat") == "wechat"
        && !UserDefaults.standard.bool(forKey: "hcm.reuseWeChatSession")
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var isGuest = false
    @State private var showLoginChooser = false
    @State private var chooserShownForGuest = false
    /// 顶部下拉手势的实时距离（跟随手指），0 表示未在下拉。
    @State private var pullDistance: CGFloat = 0
    /// 本次下拉到达过的最大距离；松手不在最高点时视为回拉、不刷新。
    @State private var pullPeak: CGFloat = 0
    /// 短距离下拉松手后钉住的「快捷人资」胶囊。
    @State private var quickPill = false
    @State private var quickPillTask: Task<Void, Never>?
    @State private var webViewKey = UUID()

    /// 松手执行刷新的下拉距离：至少三分之一屏幕高度。
    static var refreshPullThreshold: CGFloat { max(200, UIScreen.main.bounds.height / 3) }
    /// 松手后出现「快捷人资」按钮的最小下拉距离（只要下拉过就显现）。
    static let pullShowThreshold: CGFloat = 4
    /// 胶囊跟随手指的最大位移。
    static let pullFollowMax: CGFloat = 140

    /// HCM 公网入口（镜像域名保留在 EmobileDeepLinks 之外，人资页固定主域名）。
    static let host = "https://wxd209e8d8d56cf2bf.hcmcloud.cn"

    private var tabPage: HCMPage { HCMPage(rawValue: tabPageRaw) ?? .home }
    private var effectiveUA: String { browserLoginFallback ? "browser" : webUA }
    private var activePath: String {
        guard let request = UserDefaults.standard.string(forKey: Self.openRequestKey) else { return tabPage.path }
        if request == "fieldwork" { return HCMPage.mobileSignIn.path }
        if request.hasPrefix("page:"), let page = HCMPage(rawValue: String(request.dropFirst(5))) {
            return page.path
        }
        return tabPage.path
    }
    /// 冷启动/快捷入口的待打开人资页面，由 WebView 创建时消费，避免通知早于 WebView。
    static let openRequestKey = "hcm.openRequest"

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: activePath,
                uaMode: effectiveUA,
                isGuest: $isGuest,
                loadError: $loadError,
                isLoading: $isLoading,
                onPull: handlePull,
                onOAuthFallback: {
                    loadError = nil
                    if !browserLoginFallback { browserLoginFallback = true }
                }
            )
            .id(webViewKey)
            .ignoresSafeArea(.container, edges: [.top, .bottom])

            statusBarTapArea

            guestLoginButton

            if reuseWeChatSession && weChatSync.needsWeChatRelogin {
                weChatReloginCard
            }

            if isLoading && !(reuseWeChatSession && weChatSync.needsWeChatRelogin) {
                ProgressView()
                    .controlSize(.large)
                    .padding(10)
                    .modifier(NativeGlassPanelBackground(cornerRadius: 12))
                    .padding(.top, 64)
            }
            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
                    .padding(10)
                    .modifier(NativeGlassPanelBackground(cornerRadius: 12))
                    .padding(8)
                    .padding(.top, 56)
            }
        }
        .overlay(alignment: .top) {
            pullHeader
                .zIndex(1000)
        }
        .alert("登录广铁集团人力资源", isPresented: $showLoginChooser) {
            Button("验证码登录") {
                HCMWebViewPage.openLogin(mode: "GETCODE")
            }
            Button("账号密码登录") {
                HCMWebViewPage.openLogin(mode: "PWD")
            }
            Button("重置密码") {
                HCMWebViewPage.openLogin(mode: "GETCODE", reset: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("选择登录方式继续")
        }
        .compatHideNavigationBar()
        .compatOnChange(of: isGuest) { _, guest in
            if guest {
                if reuseWeChatSession {
                    weChatSync.markNeedsWeChatRelogin()
                } else if !chooserShownForGuest {
                    chooserShownForGuest = true
                    showLoginChooser = true
                }
            } else {
                chooserShownForGuest = false
                showLoginChooser = false
                if reuseWeChatSession { weChatSync.dismissReloginPrompt() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmWebReset)) { _ in
            resetWebView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmWeChatLoginExpired)) { _ in
            if reuseWeChatSession { weChatSync.markNeedsWeChatRelogin() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmWeChatLoginOK)) { _ in
            if reuseWeChatSession { weChatSync.dismissReloginPrompt() }
        }
        .compatOnChange(of: tabPageRaw) { _, _ in
            NotificationCenter.default.post(
                name: .hcmWebNavigate,
                object: nil,
                userInfo: ["url": tabPage.url.absoluteString]
            )
        }
    }

    private func resetWebView() {
        URLCache.shared.removeAllCachedResponses()
        let types: Set<String> = [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeFetchCache]
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {}
        loadError = nil
        isLoading = false
        isGuest = false
        chooserShownForGuest = false
        browserLoginFallback = webUA == "wechat" && !reuseWeChatSession
        webViewKey = UUID()
    }

    /// HCM 统一登录页（用户实测格式）。
    static func loginURL(mode: String) -> String {
        let next = (host + "/hcm/").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return host + "/hcm/login?app_type=pre_emp_enter&mode=" + mode + "&next=" + next
    }

    static func openLogin(mode: String, reset: Bool = false) {
        NotificationCenter.default.post(
            name: .hcmWebNavigate,
            object: nil,
            userInfo: ["url": loginURL(mode: mode), "reset": reset]
        )
    }

    /// 状态栏区域点击 → 页面回顶（WebView 不参与系统状态栏手势的兜底通道）。
    private var statusBarTapArea: some View {
        let top = (UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.keyWindow?.safeAreaInsets.top) ?? 47
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: max(24, top))
            .contentShape(Rectangle())
            .onTapGesture {
                NotificationCenter.default.post(name: .hcmWebScrollTop, object: nil)
            }
            .ignoresSafeArea(edges: .top)
    }

    /// 顶部下拉头：跟随手指出现「快捷人资」，拉过阈值变「松手刷新」。
    /// 松手后胶囊钉住 4 秒，可点击直接跳转。
    @ViewBuilder
    private var pullHeader: some View {
        if pullDistance > 4 || quickPill {
            let armed = pullDistance >= Self.refreshPullThreshold && pullDistance >= pullPeak - 4
            Button {
                guard quickPill else { return }
                dismissQuickPill()
                if !EmobileDeepLinks.openSaved() {
                    loadError = "未检测到广铁通，请在设置中配置跳转。"
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: armed ? "arrow.clockwise" : "checkmark.seal")
                    Text(armed ? "松手刷新" : "快捷人资")
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .nativeGlassButtonStyle()
            .buttonBorderShape(.capsule)
            .tint(armed ? Theme.accent : nil)
            .allowsHitTesting(quickPill)
            .offset(y: quickPill ? 8 : min(pullDistance, Self.pullFollowMax))
            .opacity(quickPill ? 1 : min(1, pullDistance / Self.pullShowThreshold))
            .animation(.easeOut(duration: 0.15), value: pullDistance)
            .animation(.easeInOut(duration: 0.2), value: quickPill)
        }
    }

    /// 游客态常驻登录入口：随时可重新唤起登录方式选择浮层。
    @ViewBuilder
    private var guestLoginButton: some View {
        if isGuest {
            HStack {
                Spacer()
                Button {
                    chooserShownForGuest = true
                    showLoginChooser = true
                } label: {
                    Image(systemName: "person.badge.key")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                }
                .nativeGlassButtonStyle()
                .compatCircleButtonBorder()
                .accessibilityLabel("登录")
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
    }

    /// 微信 Cookie 失效时的人资页提示，不再让用户干等加载。
    private var weChatReloginCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("微信登录已失效")
                    .font(.subheadline.weight(.semibold))
            }
            Text("请到微信重新打开一次人资页登录，再回来点「重新同步」。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("重新同步") {
                    weChatSync.importToWebView()
                }
                .buttonStyle(.borderedProminent)
                .disabled(weChatSync.isBusy)
                Button("关闭") {
                    weChatSync.dismissReloginPrompt()
                }
                .buttonStyle(.bordered)
            }
            if weChatSync.isBusy {
                ProgressView().controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: 330)
        .modifier(NativeGlassPanelBackground(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.top, 72)
    }

    private func handlePull(_ distance: CGFloat, _ isEnd: Bool, _ peak: CGFloat) {
        let peakValue = max(peak, distance)
        if isEnd {
            // 只有到达最高点后立即松手才刷新；任何回拉（松手点低于最高点 >4pt）都取消。
            let retreated = peakValue - distance > 4
            let refresh = !retreated && distance >= Self.refreshPullThreshold
            let anyPull = peakValue > Self.pullShowThreshold
            pullDistance = 0
            pullPeak = 0
            if anyPull {
                // 只要下拉过，「快捷人资」胶囊就钉住几秒供点击
                quickPill = true
                quickPillTask?.cancel()
                quickPillTask = Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { quickPill = false }
                }
            } else {
                dismissQuickPill()
            }
            if refresh {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                NotificationCenter.default.post(name: .hcmWebReload, object: nil)
            } else if anyPull {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        } else {
            if quickPill { dismissQuickPill() }
            pullDistance = max(0, distance)
            if pullDistance <= 4 { pullPeak = 0 } else { pullPeak = max(pullPeak, peakValue) }
        }
    }

    private func dismissQuickPill() {
        quickPillTask?.cancel()
        quickPillTask = nil
        quickPill = false
    }
}

extension Notification.Name {
    static let hcmWebReload = Notification.Name("hcm.web.reload")
    static let hcmWebReset = Notification.Name("hcm.web.reset")
    static let hcmWebNavigate = Notification.Name("hcm.web.navigate")
    static let hcmWebScrollTop = Notification.Name("hcm.web.scrollTop")
    static let hcmWebDidFinish = Notification.Name("hcm.web.didFinish")
    static let hcmWeChatLoginExpired = Notification.Name("hcm.wechat.login.expired")
    static let hcmWeChatLoginOK = Notification.Name("hcm.wechat.login.ok")
}

/// 通用可见 WebView：状态驱动加载（与 Tab 生命周期顺序无关），共享登录
/// Cookie，支持页内跳转与定位授权；注入微信定位桥与底部导航上移补丁。
private struct HCMWebViewHost: UIViewRepresentable {
    let path: String
    var uaMode: String = "browser"
    @Binding var isGuest: Bool
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    /// 滚动方向回调：true = 下滚（悬浮按钮避让），false = 上滚或停手恢复。
    var onPull: ((_ distance: CGFloat, _ isEnd: Bool, _ peak: CGFloat) -> Void)? = nil
    /// 微信 OAuth 跳转被拦下后回退 Safari UA 登录。
    var onOAuthFallback: (() -> Void)? = nil

    /// 浏览器模式 UA：定位走 navigator.geolocation（带固定坐标兜底）。
    private static var osVersionToken: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.patchVersion > 0 { return "\(v.majorVersion)_\(v.minorVersion)_\(v.patchVersion)" }
        return "\(v.majorVersion)_\(v.minorVersion)"
    }
    static var safariUA: String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(osVersionToken) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Mobile/15E148 Safari/604.1"
    }
    /// 微信内置 UA（页面为微信环境设计，接口对微信 UA 放行）；OS 版本跟随当前系统，
    /// 与真实微信 UA 保持一致（真实抓包为 iPhone OS 27_2_1 + MicroMessenger/8.0.81）。
    static var wechatUA: String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(osVersionToken) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.81(0x1800512c) NetType/WIFI Language/zh_CN"
    }

    private var userAgent: String {
        uaMode == "wechat" ? Self.wechatUA : Self.safariUA
    }

    private var initialURL: URL { URL(string: HCMWebViewPage.host + path)! }

    func makeCoordinator() -> Coordinator { Coordinator(host: self) }

    /// 重新安装用户脚本，让最新固定坐标/注入逻辑在下一次 reload 前生效。
    private static func installUserScripts(on controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.shimJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.bottomFixJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.pullDetectJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.watermarkRemovalJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.topFixJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.timestampFixJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.darkModeJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        let controller = WKUserContentController()
        Self.installUserScripts(on: controller)
        controller.add(context.coordinator, name: WeChatJSBridge.handlerName)
        controller.add(context.coordinator, name: WeChatJSBridge.pullHandlerName)
#if DEBUG
        controller.add(context.coordinator, name: "gtDebug")
#endif
        cfg.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = userAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // 与原生列表一致：点选中的 Tab / 点状态栏时页面回顶。
        webView.scrollView.scrollsToTop = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        context.coordinator.attach(webView, uaMode: uaMode)
        let probeDelays: [Double] = [3, 8, 15, 25]
        for delay in probeDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView, weak coordinator = context.coordinator] in
                guard let webView, let coordinator else { return }
                coordinator.probeGuestState(webView)
            }
        }
        context.coordinator.requestLocationPermissionIfNeeded()
        let startURL = initialURL
        UserDefaults.standard.removeObject(forKey: HCMWebViewPage.openRequestKey)
        NotificationCenter.default.addObserver(forName: .hcmWebReload, object: nil, queue: .main) { [weak webView] _ in
            guard let webView else { return }
            HCMWebViewHost.installUserScripts(on: webView.configuration.userContentController)
            if webView.url == nil {
                webView.load(URLRequest(url: startURL))
            } else {
                webView.reload()
            }
        }
        let coordinator = context.coordinator
        NotificationCenter.default.addObserver(forName: .hcmWebNavigate, object: nil, queue: .main) { [weak webView, weak coordinator] note in
            guard let webView,
                  let string = note.userInfo?["url"] as? String,
                  let url = URL(string: string) else { return }
            coordinator?.pendingPasswordReset = note.userInfo?["reset"] as? Bool ?? false
            UserDefaults.standard.removeObject(forKey: HCMWebViewPage.openRequestKey)
            webView.load(URLRequest(url: url))
        }
        NotificationCenter.default.addObserver(forName: .hcmWebScrollTop, object: nil, queue: .main) { [weak webView] _ in
            webView?.evaluateJavaScript("window.__gtgoScrollTop && window.__gtgoScrollTop()")
        }
        return webView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.handlerName)
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.pullHandlerName)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.host = self
        let dark = context.environment.colorScheme == .dark
        uiView.overrideUserInterfaceStyle = dark ? .dark : .light
        context.coordinator.applyColorScheme(dark: dark)
        if context.coordinator.lastUA != uaMode {
            context.coordinator.lastUA = uaMode
            uiView.customUserAgent = userAgent
            uiView.reload()
            return
        }
        if !context.coordinator.hasRequestedInitialLoad {
            context.coordinator.hasRequestedInitialLoad = true
            uiView.load(URLRequest(url: initialURL))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, CLLocationManagerDelegate {
        var host: HCMWebViewHost
        private weak var webView: WKWebView?
        private let locationManager = CLLocationManager()
        private var pendingLocationIDs: [Int] = []
        private var pendingLocationTypes: [Int: String] = [:]

        init(host: HCMWebViewHost) {
            self.host = host
            super.init()
            locationManager.delegate = self
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
        }

        private var lastDark: Bool?
        var lastUA: String = "browser"
        var hasRequestedInitialLoad = false
        /// 本次登录导航是否指向「重置密码」入口（载入后点击 .password-forgotten）。
        var pendingPasswordReset = false
        var evalFileTimer: Timer?
        var evalFileMtime: Date?
        private var scrollObs: NSKeyValueObservation?
        private var scrollTopArmed = false
        private var lastOffsetY: CGFloat = 0
        private var lastTopFireAt = Date.distantPast
        private var latestKeyboardFrame: CGRect?

        @objc private func keyboardWillChangeFrame(_ note: Notification) {
            latestKeyboardFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            scheduleKeyboardInsetSync()
        }

        @objc private func keyboardWillHide(_ note: Notification) {
            latestKeyboardFrame = nil
            scheduleKeyboardInsetSync()
        }

        private func scheduleKeyboardInsetSync() {
            for delay in [0.0, 0.12, 0.32] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.applyKeyboardInsetToWebView()
                }
            }
        }

        private func applyKeyboardInsetToWebView() {
            guard let webView, let window = webView.window else { return }
            var overlap: CGFloat = 0
            var kbVisible = false
            if let kb = latestKeyboardFrame {
                kbVisible = kb.minY < window.bounds.maxY - 40
                let webRect = webView.convert(webView.bounds, to: window)
                let kbRect = CGRect(x: window.bounds.minX, y: kb.minY, width: window.bounds.width, height: kb.height)
                let inter = webRect.intersection(kbRect)
                if !inter.isNull, !inter.isEmpty {
                    overlap = max(0, inter.height)
                }
            }
            let css = overlap > 1 ? String(format: "%.1f", Double(overlap)) : "0"
            webView.evaluateJavaScript("window.__gtgoHandleKeyboard && window.__gtgoHandleKeyboard(\(css), \(kbVisible ? "true" : "false"))")
        }

        func detach() {
            NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillHideNotification, object: nil)
        }

        /// 不满屏页面垫 1pt 可滚动量：让系统「点选中的 Tab/状态栏回顶」能命中本 WebView，
        /// 再由 contentOffset 观察转发为页面内滚动容器回顶。
        private func armScrollTopNudge(_ webView: WKWebView) {
            let sv = webView.scrollView
            guard sv.contentSize.height <= sv.bounds.height + 0.5 else { return }
            sv.contentInset.bottom = max(sv.contentInset.bottom, 1)
            sv.setContentOffset(CGPoint(x: 0, y: 0.9), animated: false)
        }

        /// App 底部标签栏在窗口中的实际遮挡高度：只按这个高度抬高页面底部导航，
/// 不再硬编码 86 造成多余留白。找不到标签栏时返回 0，由 JS 回退默认值。
        private func tabBarOverlap() -> CGFloat {
            guard let window = webView?.window else { return 0 }
            var result: CGFloat = 0
            func inspect(_ view: UIView) {
                let name = String(describing: type(of: view))
                if name.contains("TabBar"), !view.isHidden, view.alpha > 0.01 {
                    let frame = view.convert(view.bounds, to: window)
                    let overlap = window.bounds.maxY - frame.minY
                    if overlap > 1, frame.height > 20, frame.height < 160 {
                        result = max(result, min(overlap, 140))
                    }
                }
                for sub in view.subviews { inspect(sub) }
            }
            inspect(window)
            return result
        }

        func applyColorScheme(dark: Bool, force: Bool = false) {
            guard force || lastDark != dark else { return }
            lastDark = dark
            webView?.evaluateJavaScript("window.__gtgoSetDark && window.__gtgoSetDark(\(dark ? "true" : "false"))")
        }

        func attach(_ webView: WKWebView, uaMode: String) {
            self.webView = webView
            self.lastUA = uaMode
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
            scrollObs?.invalidate()
            scrollObs = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak webView] sv, _ in
                guard let self, let webView, self.scrollTopArmed else { return }
                let y = sv.contentOffset.y + sv.adjustedContentInset.top
                let prev = self.lastOffsetY
                self.lastOffsetY = y
                // 系统回顶是一次上行跳变；手动拖动/惯性滚动均有对应标志位，不会误触。
                guard prev - y > 0.25, y < 1.2,
                      !sv.isDragging, !sv.isDecelerating, !sv.isTracking,
                      Date().timeIntervalSince(self.lastTopFireAt) > 1 else { return }
                self.lastTopFireAt = Date()
                webView.evaluateJavaScript("window.__gtgoScrollTop && window.__gtgoScrollTop()")
                self.armScrollTopNudge(webView)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
#if DEBUG
            if message.name == "gtDebug" {
                appendDebugMessage(message.body)
                return
            }
#endif
            if message.name == WeChatJSBridge.pullHandlerName,
               let body = message.body as? [String: Any] {
#if DEBUG
                NSLog("[GT_PULL] %@", String(describing: body))
#endif
                let peak = (body["pullMax"] as? NSNumber)?.doubleValue ?? 0
                let deliver: (CGFloat, Bool) -> Void = { distance, isEnd in
                    let fire: () -> Void = { [weak self] in
                        self?.host.onPull?(distance, isEnd, CGFloat(peak))
                    }
                    if Thread.isMainThread {
                        fire()
                    } else {
                        DispatchQueue.main.async { fire() }
                    }
                }
                if let end = body["pullEnd"] as? Double {
                    deliver(CGFloat(end), true)
                } else if let pull = body["pull"] as? Double {
                    deliver(CGFloat(pull), false)
                } else if let pull = body["pull"] as? Int {
                    deliver(CGFloat(pull), false)
                }
                return
            }
            guard message.name == WeChatJSBridge.handlerName,
                  let body = message.body as? [String: Any],
                  let id = body["id"] as? Int else { return }
            let type = (body["type"] as? String) ?? "wgs84"
            let status = locationManager.authorizationStatus
            if status == .notDetermined {
                pendingLocationIDs.append(id)
                pendingLocationTypes[id] = type
                locationManager.requestWhenInUseAuthorization()
                return
            }
            startLocationFix(id: id, type: type)
        }

        private func startLocationFix(id: Int, type: String) {
            guard locationManager.authorizationStatus == .authorizedWhenInUse
                    || locationManager.authorizationStatus == .authorizedAlways else {
                deliverLocation(id: id, data: nil)
                return
            }
            if let cached = locationManager.location,
               cached.horizontalAccuracy >= 0,
               abs(cached.timestamp.timeIntervalSinceNow) <= 120 {
                deliverLocation(id: id, location: cached, type: type)
                return
            }
            pendingLocationIDs.append(id)
            pendingLocationTypes[id] = type
            locationManager.requestLocation()
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard manager.authorizationStatus != .notDetermined else { return }
            let queued = pendingLocationIDs
            if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
                if !queued.isEmpty { manager.requestLocation() }
            } else {
                for id in queued { deliverLocation(id: id, data: nil) }
                pendingLocationIDs.removeAll()
                pendingLocationTypes.removeAll()
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let location = locations.last else {
                for id in pendingLocationIDs { deliverLocation(id: id, data: nil) }
                pendingLocationIDs.removeAll()
                pendingLocationTypes.removeAll()
                return
            }
            for id in pendingLocationIDs {
                let type = pendingLocationTypes[id] ?? "wgs84"
                deliverLocation(id: id, location: location, type: type)
            }
            pendingLocationIDs.removeAll()
            pendingLocationTypes.removeAll()
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
            for id in pendingLocationIDs { deliverLocation(id: id, data: nil) }
            pendingLocationIDs.removeAll()
            pendingLocationTypes.removeAll()
        }

        private func deliverLocation(id: Int, location: CLLocation? = nil, type: String = "wgs84", data: [String: Any]? = nil) {
            var payload: String = "null"
            if let data {
                if let json = try? JSONSerialization.data(withJSONObject: data),
                   let text = String(data: json, encoding: .utf8) {
                    payload = text
                }
            } else if let location {
                var coordinate = Coordinate(latitude: location.coordinate.latitude,
                                            longitude: location.coordinate.longitude)
                if type.lowercased() == "gcj02" {
                    coordinate = CoordinateTransform.wgs84ToGcj02(coordinate)
                }
                let object: [String: Any] = [
                    "latitude": coordinate.latitude,
                    "longitude": coordinate.longitude,
                    "speed": max(0, location.speed),
                    "accuracy": max(0, location.horizontalAccuracy)
                ]
                if let json = try? JSONSerialization.data(withJSONObject: object),
                   let text = String(data: json, encoding: .utf8) {
                    payload = text
                }
            }
            let js = "window.__gtgoGeo && window.__gtgoGeo.deliver(\(id), \(payload));"
            DispatchQueue.main.async { [weak self] in
                self?.webView?.evaluateJavaScript(js)
            }
        }

        func requestLocationPermissionIfNeeded() {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            }
        }

#if DEBUG
        private func appendDebugMessage(_ body: Any) {
            let text: String
            if let string = body as? String {
                text = string
            } else if JSONSerialization.isValidJSONObject(body),
                      let data = try? JSONSerialization.data(withJSONObject: body),
                      let string = String(data: data, encoding: .utf8) {
                text = string
            } else {
                text = String(describing: body)
            }
            guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let url = documents.appendingPathComponent("gt_debug.log")
            guard let data = (text + "\n").data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
#endif

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let host = navigationAction.request.url?.host?.lowercased(), host == "open.weixin.qq.com" {
                let isMain = navigationAction.targetFrame?.isMainFrame ?? true
                decisionHandler(.cancel)
                DispatchQueue.main.async {
                    self.host.isGuest = true
                    if isMain { self.host.onOAuthFallback?() }
                }
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = true
            scrollTopArmed = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = false
            NotificationCenter.default.post(name: .hcmWebDidFinish, object: nil)
            scheduleWeChatLoginProbe(webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.scrollTopArmed = true
                let sv = webView.scrollView
                self.lastOffsetY = sv.contentOffset.y + sv.adjustedContentInset.top
                self.armScrollTopNudge(webView)
            }
            if let lastDark { applyColorScheme(dark: lastDark, force: true) }
            webView.evaluateJavaScript("window.__gtgoTabInset = \(Double(tabBarOverlap()))")
            let topInset = webView.safeAreaInsets.top > 0 ? webView.safeAreaInsets.top : (webView.window?.safeAreaInsets.top ?? 0)
            webView.evaluateJavaScript("window.__gtgoTopInset = \(Double(topInset)); window.__gtgoApplyTopInset && window.__gtgoApplyTopInset();")
            let fixed = WeChatJSBridge.fixedCoordinate
            let forceFixed = WeChatJSBridge.usesCustomPunchLocation
            webView.evaluateJavaScript("window.__gtgoSetFixedLocation && window.__gtgoSetFixedLocation(\(fixed.latitude),\(fixed.longitude),60,\(forceFixed ? "true" : "false"))")
            probeGuestState(webView)
#if DEBUG
            NSLog("[GT_TABINSET] %.1f", tabBarOverlap())
            webView.evaluateJavaScript("JSON.stringify({pull:!!window.__gtgoPullDetect,wm:!!window.__gtgoNoWatermark,bf:!!window.__gtgoBottomFix,handler:!!window.webkit.messageHandlers.gtPull})") { result, error in
                NSLog("[GT_FLAGS] %@ %@", String(describing: result ?? "nil"), error.map { $0.localizedDescription } ?? "nil")
            }
            if let script = ProcessInfo.processInfo.environment["GT_HCM_EVAL"], !script.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    webView.evaluateJavaScript(script) { result, error in
                        if let error {
                            NSLog("[GT_HCM_EVAL] error %@", error.localizedDescription)
                        } else {
                            NSLog("[GT_HCM_EVAL] %@", String(describing: result ?? "nil"))
                        }
                    }
                }
            }
            if let evalPath = ProcessInfo.processInfo.environment["GT_HCM_EVAL_FILE"], !evalPath.isEmpty {
                evalFileTimer?.invalidate()
                let timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak webView] _ in
                    guard let webView else { return }
                    let attrs = try? FileManager.default.attributesOfItem(atPath: evalPath)
                    let mtime = attrs?[.modificationDate] as? Date ?? .distantPast
                    guard mtime != self.evalFileMtime else { return }
                    self.evalFileMtime = mtime
                    guard let script = try? String(contentsOfFile: evalPath, encoding: .utf8), !script.isEmpty else { return }
                    webView.evaluateJavaScript(script) { result, error in
                        if let error {
                            NSLog("[GT_EVAL_FILE] error %@", error.localizedDescription)
                        } else {
                            NSLog("[GT_EVAL_FILE] %@", String(describing: result ?? "nil"))
                        }
                    }
                }
                self.evalFileTimer = timer
            }
#endif
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.probeGuestState(webView)
            }
            if pendingPasswordReset {
                pendingPasswordReset = false
                let js = """
                (function () {
                  var tries = 0;
                  var timer = setInterval(function () {
                    tries += 1;
                    try {
                      var el = document.querySelector('.password-forgotten');
                      if (el && el.getClientRects().length) {
                        el.click();
                        clearInterval(timer);
                        return;
                      }
                    } catch (e) {}
                    if (tries > 8) { clearInterval(timer); }
                  }, 500);
                })();
                """
                webView.evaluateJavaScript(js)
            }
        }

        private func scheduleWeChatLoginProbe(_ webView: WKWebView) {
            for delay in [6.0, 12.0, 20.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView] in
                    guard let webView else { return }
                    let js = """
                    (function(){
                      try {
                        var host = (location.hostname || '').toLowerCase();
                        if (host.indexOf('hcmcloud.cn') < 0 && host.indexOf('hcm.gzrailway.com.cn') < 0) return 'expired';
                        if ((location.pathname || '').indexOf('/login') >= 0) return 'expired';
                        if (document.querySelector('input[type=password]')) return 'expired';
                        var text = (document.body && document.body.innerText || '').slice(0, 3000);
                        if (text.indexOf('正在为您奋力加载') >= 0 || text.indexOf('帧框加载已中断') >= 0 || text.indexOf('网络开小差了') >= 0 || text.indexOf('Request failed with status code') >= 0) return 'expired';
                        return 'ok';
                      } catch (e) { return 'ok'; }
                    })()
                    """
                    webView.evaluateJavaScript(js) { result, _ in
                        guard let state = result as? String else { return }
                        DispatchQueue.main.async {
                            if state == "expired" {
                                NotificationCenter.default.post(name: .hcmWeChatLoginExpired, object: nil)
                            } else {
                                NotificationCenter.default.post(name: .hcmWeChatLoginOK, object: nil)
                            }
                        }
                    }
                }
            }
        }

        private func shouldIgnoreNavigationError(_ error: Error) -> Bool {
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled { return true }
            if ns.code == 102 { return true } // WebKit frameLoadInterruptedByPolicyChange
            return false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            pendingPasswordReset = false
            if shouldIgnoreNavigationError(error) { return }
            host.loadError = error.localizedDescription
            host.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            pendingPasswordReset = false
            if shouldIgnoreNavigationError(error) { return }
            host.loadError = error.localizedDescription
            host.isLoading = false
        }

        /// 未登录检测：落在 /login 或页面出现密码框即视为游客。
        func probeGuestState(_ webView: WKWebView) {
            let js = """
            (function () {
              try {
                var host = (location.hostname || '').toLowerCase();
                if (host.indexOf('hcmcloud.cn') < 0 && host.indexOf('hcm.gzrailway.com.cn') < 0) { return 'guest'; }
                var hasPassword = !!document.querySelector('input[type=password]');
                var onLogin = location.pathname.indexOf('/login') >= 0;
                return (hasPassword || onLogin) ? 'guest' : 'in';
              } catch (e) { return 'in'; }
            })()
            """
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    if let text = result as? String {
                        self.host.isGuest = (text == "guest")
                    }
                }
            }
        }

        // iOS 27 SDK 定位授权回调。
        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.grant)
        }
    }
}
