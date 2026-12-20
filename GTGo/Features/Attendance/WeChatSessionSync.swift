import Foundation
import WebKit

/// 实验功能：通过 hotd0g 读取本机微信 WKWebView 的 Cookie，筛选 HCM 域名并导入人资 WebView。
/// Cookie 只在内存中使用，绝不打印、落盘或上传；仅用于真机验证微信组件会话是否可用。
final class WeChatSessionSync: ObservableObject {
    static let shared = WeChatSessionSync()

    @Published private(set) var isBusy = false
    @Published private(set) var status = "尚未检测"
    @Published private(set) var details: [String] = []

    static let weChatBundleIDs = ["com.tencent.xin", "com.tencent.xinWeChat"]
    static let manualPathKey = "hcm.wechatContainerPath"
    private static let hcmDomainToken = "wxd209e8d8d56cf2bf.hcmcloud.cn"
    private static let hcmProdHost = "hcm.gzrailway.com.cn"

    private static func isHCMDomain(_ domain: String) -> Bool {
        let d = domain.lowercased()
        return d.contains("hcmcloud.cn") || d.contains("wxd209e8d8d56cf2bf") || d.contains(hcmProdHost)
    }
    private static let tokenCookieName = "token"
    private static let ssoSuffix = "_sso"
    private static let ssoPrefix = "wechat_component_"

    private init() {}

    func inspect() {
        run(importing: false)
    }

    func importToWebView() {
        run(importing: true)
    }

    /// 导出当前微信容器内 HCM Cookie 到 JSON 文件，供调试复用。
    func exportCookies(completion: @escaping (URL?) -> Void) {
        guard !isBusy else { completion(nil); return }
        isBusy = true
        status = "正在导出微信 Cookie…"
        details = []
        let manual = UserDefaults.standard.string(forKey: Self.manualPathKey)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scan = Self.scan(manualContainerPath: manual)
            var url: URL?
            if scan.ok, !scan.cookies.isEmpty {
                let payload = Self.ExportPayload(
                    exportedAt: ISO8601DateFormatter().string(from: Date()),
                    domain: "wxd209e8d8d56cf2bf.hcmcloud.cn",
                    cookies: scan.cookies.map {
                        Self.ExportCookie(name: $0.name, value: $0.value, domain: $0.domain,
                                          path: $0.path, expires: $0.expires?.timeIntervalSince1970)
                    }
                )
                if let data = try? JSONEncoder().encode(payload),
                   let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let dir = docs.appendingPathComponent("GTGoExports", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent("hcm_wechat_cookies.json")
                    if (try? data.write(to: file, options: .atomic)) != nil {
                        try? (file as NSURL).setResourceValue(true, forKey: .isExcludedFromBackupKey)
                        url = file
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self else { completion(url); return }
                self.details = scan.details
                if let url {
                    self.status = "已导出 \(scan.cookies.count) 个 Cookie，仅调试用勿外传"
                    self.isBusy = false
                    completion(url)
                } else {
                    self.status = scan.ok ? "导出失败：无法写入文件" : scan.message
                    self.isBusy = false
                    completion(nil)
                }
            }
        }
    }

    /// 关闭「复用微信登录状态」时清除本 App 已导入的人资 Cookie 并重载。
    func disableReuse() {
        guard !isBusy else { return }
        isBusy = true
        status = "正在关闭复用并清除人资登录状态…"
        details = []
        Self.clearHCMCookies { [weak self] in
            DispatchQueue.main.async {
                self?.status = "已关闭复用并清除人资登录状态，重开人资页需重新登录"
                self?.isBusy = false
                NotificationCenter.default.post(name: .hcmWebReset, object: nil)
            }
        }
    }

    private static func clearHCMCookies(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { existing in
            let oldHCM = existing.filter { Self.isHCMDomain($0.domain) }
            let group = DispatchGroup()
            for cookie in oldHCM {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) { completion() }
        }
    }

    private func run(importing: Bool) {
        guard !isBusy else { return }
        isBusy = true
        status = importing ? "正在读取微信 Cookie 并导入…" : "正在检测微信 Cookie…"
        details = []
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let manual = UserDefaults.standard.string(forKey: Self.manualPathKey)
            let scan = Self.scan(manualContainerPath: manual)
            DispatchQueue.main.async {
                guard let self else { return }
                self.details = scan.details
                guard scan.ok else {
                    self.status = scan.message
                    self.isBusy = false
                    return
                }
                guard importing else {
                    self.status = "检测完成：找到 \(scan.cookies.count) 个 HCM Cookie（token=\(scan.hasToken ? "有" : "无")，组件 SSO=\(scan.hasSSO ? "有" : "无")）"
                    self.isBusy = false
                    return
                }
                guard scan.hasToken, scan.hasSSO else {
                    self.status = "未导入：缺少 \(!scan.hasToken ? "token" : "wechat_component_sso")，请先在微信内打开一次人资页并保持登录"
                    self.isBusy = false
                    return
                }
                self.importCookies(scan.cookies)
            }
        }
    }

    private func importCookies(_ cookies: [BinaryCookie]) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { [weak self] existing in
            let oldHCM = existing.filter { Self.isHCMDomain($0.domain) }
            let deleteGroup = DispatchGroup()
            for cookie in oldHCM {
                deleteGroup.enter()
                store.delete(cookie) { deleteGroup.leave() }
            }
            deleteGroup.notify(queue: .main) {
                guard let self else { return }
                let setGroup = DispatchGroup()
                var imported = 0
                for item in cookies {
                    guard let cookie = Self.makeHTTPCookie(item) else { continue }
                    imported += 1
                    setGroup.enter()
                    store.setCookie(cookie) { setGroup.leave() }
                }
                setGroup.notify(queue: .main) {
                    self.status = "已导入 \(imported) 个 HCM Cookie，正在重载人资页"
                    self.isBusy = false
                    NotificationCenter.default.post(name: .hcmWebReset, object: nil)
                }
            }
        }
    }

    private struct ExportPayload: Codable {
        let exportedAt: String
        let domain: String
        let cookies: [ExportCookie]
    }

    private struct ExportCookie: Codable {
        let name: String
        let value: String
        let domain: String
        let path: String
        let expires: Double?
    }

    private static func makeHTTPCookie(_ item: BinaryCookie) -> HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: item.name,
            .value: item.value,
            .domain: item.domain,
            .path: item.path.isEmpty ? "/" : item.path,
            .secure: "TRUE"
        ]
        if let expires = item.expires { props[.expires] = expires }
        props[HTTPCookiePropertyKey(rawValue: "HttpOnly")] = "TRUE"
        return HTTPCookie(properties: props)
    }

    private struct ScanResult {
        let ok: Bool
        let message: String
        let cookies: [BinaryCookie]
        let details: [String]
        let hasToken: Bool
        let hasSSO: Bool
    }

    private static func scan(manualContainerPath: String?) -> ScanResult {
        let sandbox = SandboxEscape.shared()
        var containerPath: String?
        var pathSource = "自动查找"
        if let raw = manualContainerPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            pathSource = "手动路径"
            containerPath = raw.hasPrefix("/") ? raw : "/private/var/mobile/Containers/Data/Application/" + raw
        } else {
            // WQ Files 显示的微信容器标识可能为 com.tencent.xin 或 com.tencent.xinWeChat。
            for bundleID in weChatBundleIDs {
                if let found = sandbox.findContainer(forBundleID: bundleID) {
                    containerPath = found
                    break
                }
            }
            if containerPath == nil, !sandbox.hotdogHasCarrier {
                return ScanResult(ok: false, message: "未找到微信数据容器，且 hotd0g 载体不可用，请先在文件功能中配置载体或手动填写容器路径", cookies: [], details: [], hasToken: false, hasSSO: false)
            }
        }
        guard let containerPath else {
            return ScanResult(ok: false, message: "未找到微信数据容器（com.tencent.xin / com.tencent.xinWeChat），可在高级中填写容器路径", cookies: [], details: [], hasToken: false, hasSSO: false)
        }
        let grantOK = sandbox.grantAccess(containerPath)
        let containerURL = URL(fileURLWithPath: containerPath, isDirectory: true)
        let files = cookieFiles(in: containerURL)
        var details: [String] = ["微信容器（\(pathSource)）：\(containerPath)"]
        if !grantOK { details.append("hotd0g 授权返回失败，仍尝试读取") }
        guard !files.isEmpty else {
            details.append("未发现 Library/Cookies 或 Library/WebKit/WebsiteDataStore 下的 binarycookies")
            return ScanResult(ok: false, message: "微信容器中未找到 Cookies 文件", cookies: [],
                              details: details, hasToken: false, hasSSO: false)
        }
        // 以 domain + name + path 去重：hcmcloud.cn 与 hcm.gzrailway.com.cn 可能存在同名 Cookie，
        // 不能按 name 全局去重，否则会丢失主站登录 Cookie。
        var byKey: [String: BinaryCookie] = [:]
        var scanned = 0
        for file in files {
            _ = sandbox.grantAccess(file.path)
            guard let data = try? Data(contentsOf: file, options: [.mappedIfSafe]), data.count <= 8 * 1024 * 1024 else { continue }
            scanned += 1
            let parsed = BinaryCookieParser.parse(data: data)
            let matches = parsed.filter { item in
                let d = item.domain.lowercased()
                return d.contains(hcmDomainToken) || isHCMDomain(d)
            }
            let relative = file.path.hasPrefix(containerPath) ? String(file.path.dropFirst(containerPath.count)) : file.lastPathComponent
            let names = matches.map(\.name).sorted()
            details.append("文件 \(relative)：\(parsed.count) 个 Cookie，HCM \(matches.count) 个")
            if !names.isEmpty { details.append("  HCM 名称：\(names.joined(separator: ", "))") }
            if data.count <= 8 * 1024 * 1024 {
                for item in matches {
                    let path = item.path.isEmpty ? "/" : item.path
                    let key = "\(item.domain.lowercased())|\(item.name.lowercased())|\(path)"
                    if let old = byKey[key] {
                        if let newExp = item.expires, let oldExp = old.expires, newExp < oldExp { continue }
                        if old.expires == nil && item.expires == nil { continue }
                        if old.expires != nil && item.expires == nil { continue }
                    }
                    byKey[key] = item
                }
            }
        }

        guard scanned > 0 else {
            return ScanResult(ok: false, message: "找到了 Cookies 文件但无法读取（\(files.count) 个）", cookies: [], details: details, hasToken: false, hasSSO: false)
        }
        let cookies = byKey.values.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.domain < $1.domain
        }
        let names = Set(cookies.map { $0.name.lowercased() })
        let hasToken = names.contains(tokenCookieName)
        let hasSSO = cookies.contains { $0.name.lowercased().hasPrefix(ssoPrefix) && $0.name.lowercased().hasSuffix(ssoSuffix) }
        if cookies.isEmpty {
            return ScanResult(ok: false, message: "未读到 HCM Cookie（已扫描 \(scanned) 个 Cookies 文件）", cookies: [], details: details, hasToken: false, hasSSO: false)
        }
        return ScanResult(ok: true, message: "检测完成", cookies: cookies, details: details, hasToken: hasToken, hasSSO: hasSSO)
    }

    private static func cookieFiles(in containerURL: URL) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            guard !seen.contains(url.path), url.pathExtension == "binarycookies" else { return }
            seen.insert(url.path)
            result.append(url)
        }

        let cookiesDir = containerURL.appendingPathComponent("Library/Cookies", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: cookiesDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for item in items { add(item) }
        }
        let webKitDir = containerURL.appendingPathComponent("Library/WebKit/WebsiteDataStore", isDirectory: true)
        if FileManager.default.fileExists(atPath: webKitDir.path) {
            let keys: [URLResourceKey] = [.isRegularFileKey]
            if let enumerator = FileManager.default.enumerator(at: webKitDir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
                var count = 0
                for case let url as URL in enumerator {
                    count += 1
                    if count > 5000 { break }
                    if url.pathExtension == "binarycookies" { add(url) }
                }
            }
        }
        return result
    }
}
