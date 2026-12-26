import Foundation
import SwiftUI
import UIKit

/// 运行环境判断：LiveContainer 用 dlopen 把 App 装进自己的容器里跑，
/// 会注入 LC_HOME_PATH，App 的 bundle 也落在 LC 的 Documents/Applications 下面。
enum AppEnvironment {
    /// 判断是否作为外部 LiveContainer 的 guest 运行。
    /// 注意：GT Go 自身的子应用运行时会为宿主进程设置 LC_HOME_PATH 指向 SubApps 目录，
    /// 因此不能仅凭该环境变量判断，必须结合 bundle 路径或宿主元数据。
    static var isLiveContainer: Bool {
        let path = Bundle.main.bundlePath.lowercased()
        if path.contains("/livecontainer/") { return true }
        if path.contains("/documents/applications/") { return true }
        if getenv("LC_HOME_PATH") != nil,
           let host = liveContainerHostId,
           host.caseInsensitiveCompare("com.ddh.GTGo") != .orderedSame {
            return true
        }
        return false
    }

    /// LC 宿主包名：从 LC_HOME_PATH 指向的容器根目录元数据里读取。
    static var liveContainerHostId: String? {
        guard let home = getenv("LC_HOME_PATH") else { return nil }
        var root = URL(fileURLWithPath: String(cString: home))
        root.deleteLastPathComponent() // container root is one level up
        let candidates = [
            URL(fileURLWithPath: String(cString: home)).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"),
            root.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"),
        ]
        for url in candidates {
            if let dict = NSDictionary(contentsOf: url) as? [String: Any],
               let bid = dict["MCMMetadataIdentifier"] as? String, !bid.isEmpty {
                return bid
            }
        }
        return nil
    }
}

/// 打开「本 App 的权限页」：真机安装走系统设置的本 App 页；LiveContainer 内
/// 权限记在 LC 宿主名下，走不同跳转（iOS 18+ 无法直达别的 App 设置页，
/// 打开设置并把名称复制到剪贴板，粘贴搜索一步到达）。
enum PermissionSettingsRouter {
    @MainActor
    static func open() {
        guard AppEnvironment.isLiveContainer else {
            openAppSettings()
            return
        }
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if major >= 18 {
            openAppSettings()
            UIPasteboard.general.string = "LiveContainer"
            return
        }
        var urls: [String] = []
        if let host = AppEnvironment.liveContainerHostId {
            urls.append("App-Prefs:root=\(host)")
            urls.append("prefs:root=\(host)")
        }
        for bid in ["com.kdt.livecontainer", "com.kdt.livecontainer.dev", "com.kdtLiveContainerSwiftUI"]
        where bid != AppEnvironment.liveContainerHostId {
            urls.append("App-Prefs:root=\(bid)")
        }
        tryOpen(urls.isEmpty ? [UIApplication.openSettingsURLString] : urls)
    }

    private static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    @MainActor
    private static func tryOpen(_ urls: [String]) {
        var remaining = urls
        guard !remaining.isEmpty else {
            openAppSettings()
            UIPasteboard.general.string = "LiveContainer"
            return
        }
        let next = remaining.removeFirst()
        guard let url = URL(string: next) else {
            tryOpen(remaining)
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok {
                Task { @MainActor in tryOpen(remaining) }
            }
        }
    }
}

/// 检查更新（对齐 jsb 助手的更新逻辑）：
/// - 更新源可自定义（6.x 默认仓库 gtgo-side 分支的 appcast.json，留空恢复默认）；
/// - 访问时自动扩展为「直连 + 多个 gh-proxy 反代前缀 + jsDelivr/gitmirror 镜像」，
///   并发竞速，谁先返回合法源文件用谁；
/// - 兼容简易 appcast（version/build/url/note）与 AltStore 源（apps[].versions[]）；
/// - 版本号按点分段数值比较，版本相同再比构建号。
@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()

    enum CheckState: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, note: String)
        case failed(String)
    }

    struct UpdateInfo {
        let version: String
        let build: Int?
        let url: String?
        let note: String?
        /// appcast 中声明的纯 bundle ID（LiveContainer 下 Bundle.main 会带随机后缀，不能直接用）
        var bundleIdentifier: String? = nil
        /// 专供 SideStore URL 安装的地址：文件名（去扩展名）必须等于 bundle ID
        var sidestoreUrl: String? = nil
    }

    struct UpdatePrompt: Identifiable {
        let id = UUID()
        let version: String
        let note: String
        let url: String?
    }

    @Published var state: CheckState = .idle
    @Published var updatePrompt: UpdatePrompt?
    @Published private(set) var isInstalling = false
    @Published private(set) var installStatusText = "正在更新中…"
    private(set) var latestUpdate: UpdateInfo?
    /// AltStore 源中的最新正式版与测试版候选，按「采用测试版本」开关选择最新展示。
    private var latestFormalUpdate: UpdateInfo?
    private var latestBetaUpdate: UpdateInfo?
    /// 供「选择安装方式」弹窗定位：更新抽屉里「检查更新」行的全局坐标
    var chooserAnchorInWindow: CGRect?
    @Published private(set) var mutedVersion: String =
        UserDefaults.standard.string(forKey: AppUpdateService.mutedVersionKey) ?? ""
    private var didAutoCheck = false
    /// 本次检查中 appcast 竞速胜出的反代前缀（下载 IPA 时复用，避免直连 GitHub 超时）
    private var preferredDownloadPrefix: String?

    // MARK: - 更新源

    static let defaultSource = "https://raw.githubusercontent.com/DavidDengHui/GTGo/gtgo-side/appcast.json"
    static let sourceKey = "update.sourceURL"
    static let includeBetaKey = "update.includeBeta"
    static let autoCheckKey = "update.autoCheck"
    static let mutedVersionKey = "update.mutedVersion"

    /// 采用测试版本（默认关闭；关闭时忽略带 beta/alpha/rc/dev 标记的版本，只检查正式发布）
    static var includeBeta: Bool { UserDefaults.standard.bool(forKey: includeBetaKey) }
    /// 自动检查更新（默认开启）
    static var autoCheckEnabled: Bool {
        if let value = UserDefaults.standard.object(forKey: autoCheckKey) as? Bool { return value }
        return true
    }
    static func isTestVersion(_ version: String) -> Bool {
        let v = version.lowercased()
        return v.contains("beta") || v.contains("alpha") || v.contains("rc") || v.contains("dev")
    }
    var availableVersion: String? {
        if case .available(let version, _) = state { return version }
        return nil
    }
    /// 版本号行红点：有新版本、未「不再提醒」，且符合测试版本开关
    var shouldShowUpdateDot: Bool {
        guard let version = availableVersion else { return false }
        if version == mutedVersion { return false }
        if !Self.includeBeta && Self.isTestVersion(version) { return false }
        return true
    }
    func mute(_ version: String) {
        mutedVersion = version
        UserDefaults.standard.set(version, forKey: Self.mutedVersionKey)
    }

    static var sourceURL: String {
        let saved = UserDefaults.standard.string(forKey: sourceKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultSource : saved
    }

    static func setSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaults = UserDefaults.standard
        if trimmed.isEmpty || trimmed == defaultSource {
            defaults.removeObject(forKey: sourceKey)
        } else {
            defaults.set(trimmed, forKey: sourceKey)
        }
    }

    /// 供设置页展示：GitHub 原始地址显示「用户名/仓库名」，其余显示 host+path。
    static var sourceDisplay: String {
        let raw = sourceURL
        // 兼容用户粘贴了「反代前缀 + 完整地址」的写法，取内层真实地址展示
        var real = raw
        if let r1 = raw.range(of: "https://", options: .caseInsensitive) {
            let after = r1.upperBound
            if let r2 = raw.range(of: "https://", options: .caseInsensitive, range: after..<raw.endIndex) {
                real = String(raw[r2.lowerBound...])
            }
        }
        guard let url = URL(string: real), let host = url.host?.lowercased() else {
            return raw.count > 8 ? String(real.dropFirst(8)) : raw
        }
        let segments = url.path.split(separator: "/").map(String.init)
        if (host == "github.com" || host.hasSuffix("githubusercontent.com")), segments.count >= 2 {
            return segments[0] + "/" + segments[1]
        }
        return host + (url.path.isEmpty ? "" : url.path)
    }

    // MARK: - 候选线路

    /// gh-proxy 官方四节点 + 三家常用第三方；均为「前缀 + 完整原始地址」形式。
    private static let proxyPrefixes = [
        "https://gh-proxy.org/",
        "https://v4.gh-proxy.org/",
        "https://v6.gh-proxy.org/",
        "https://cdn.gh-proxy.org/",
        "https://gh-proxy.com/",
        "https://ghfast.top/",
        "https://ghproxy.net/",
    ]

    static func isGitHubURL(_ value: String) -> Bool {
        guard let host = URL(string: value)?.host?.lowercased() else { return false }
        return host == "github.com" || host == "raw.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
            || host == "gist.githubusercontent.com"
    }

    private static func expandProxies(_ base: String) -> [String] {
        var urls = [base]
        if base.contains("://"), isGitHubURL(base) {
            urls.append(contentsOf: proxyPrefixes.map { $0 + base })
        }
        return urls
    }

    /// jsDelivr / gitmirror 不是前缀拼接，要把 raw 路径重排；仅对 raw.githubusercontent.com 生效。
    private static func mirrors(_ base: String) -> [String] {
        guard let url = URL(string: base),
              url.host?.lowercased() == "raw.githubusercontent.com" else { return [] }
        let segments = url.path.split(separator: "/").map(String.init)
        guard segments.count >= 4 else { return [] }
        let owner = segments[0], repo = segments[1], branch = segments[2]
        let path = segments[3...].joined(separator: "/")
        return [
            "https://raw.gitmirror.com/\(owner)/\(repo)/\(branch)/\(path)",
            "https://fastly.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)",
            "https://gcore.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)",
        ]
    }

    // MARK: - 检查与解析

    static var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// 手动检查（更新抽屉里点「检查更新」）。
    func check() async { await performCheck(manual: true) }

    /// 启动时后台静默检查：受自动检查开关与测试版本开关影响；失败不提示，
    /// 只有发现新版本且未设置「不再提醒」时才弹升级提示。
    func autoCheckOnLaunch() {
        guard !didAutoCheck else { return }
        didAutoCheck = true
        guard Self.autoCheckEnabled else { return }
        Task { @MainActor in
            await performCheck(manual: false)
            if case .available(let version, let note) = state, version != mutedVersion {
                updatePrompt = UpdatePrompt(version: version, note: note, url: latestUpdate?.url)
            }
        }
    }

    private func performCheck(manual: Bool) async {
        guard state != .checking else { return }
        state = .checking
        let base = Self.sourceURL
        guard !base.isEmpty else {
            state = manual ? .failed("更新源无效，请检查地址。") : .idle
            return
        }
        // 第一梯队：直连 + 反代（快、实时）；第二梯队：镜像（稳，可能被缓存）
        var errors: [String] = []
        let first = await Self.race(Self.expandProxies(base), timeout: 6)
        errors.append(contentsOf: first.errors)
        if let info = first.info {
            recordWinner(first.winner)
            finish(info, beta: first.betaInfo)
            return
        }
        let mirrorURLs = Self.mirrors(base)
        if !mirrorURLs.isEmpty {
            let second = await Self.race(mirrorURLs, timeout: 8)
            errors.append(contentsOf: second.errors)
            if let info = second.info {
                recordWinner(second.winner)
                finish(info, beta: second.betaInfo)
                return
            }
        }
        if !manual {
            state = .idle
            return
        }
        let detail = errors.isEmpty ? "所有线路都没有响应" : errors.joined(separator: "\n")
        state = .failed("更新源连接失败：\n" + detail)
    }

    private func finish(_ info: UpdateInfo, beta: UpdateInfo? = nil) {
        latestFormalUpdate = info
        latestBetaUpdate = beta
        evaluateLatest()
    }

    private func evaluateLatest() {
        guard let formal = latestFormalUpdate else { return }
        let chosen: UpdateInfo
        if Self.includeBeta, let beta = latestBetaUpdate, Self.isNewerInfo(beta, than: formal) {
            chosen = beta
        } else {
            chosen = formal
        }
        latestUpdate = chosen
        if Self.isNewer(chosen) {
            state = .available(version: chosen.version, note: chosen.note ?? "")
        } else {
            state = .upToDate
        }
    }

    func reset() { state = .idle }

    /// 供本机自续签使用：检查更新源并返回适合当前通道的最新安装包信息。
    func infoForSelfRenew() async -> UpdateInfo? {
        await performCheck(manual: true)
        let useBeta = Self.includeBeta || Self.isTestVersion(Self.currentVersion)
        if useBeta, let beta = latestBetaUpdate {
            if let formal = latestFormalUpdate, Self.isNewerInfo(formal, than: beta) { return formal }
            return beta
        }
        return latestFormalUpdate ?? latestBetaUpdate ?? latestUpdate
    }

    /// 切换「采用测试版本」后，按当前记录的最新版本重新评估是否可用。
    func applyChannelFilter(reevaluate _: UpdateInfo) {
        evaluateLatest()
    }

    /// 记录 appcast 竞速胜出的反代前缀；直连/镜像胜出时置空回落默认反代。
    private func recordWinner(_ winner: String?) {
        guard let winner, let host = URL(string: winner)?.host?.lowercased() else { return }
        if host == "raw.githubusercontent.com" || host == "github.com"
            || host.hasSuffix("jsdelivr.net") || host == "raw.gitmirror.com" {
            preferredDownloadPrefix = nil
            return
        }
        // winner = 反代前缀 + 完整原始地址，取第二个 https:// 之前的部分作为前缀
        if let r1 = winner.range(of: "https://", options: .caseInsensitive),
           let r2 = winner.range(of: "https://", options: .caseInsensitive, range: r1.upperBound..<winner.endIndex) {
            preferredDownloadPrefix = String(winner[..<r2.lowerBound])
        }
    }

    /// SideStore 远程安装地址：优先用 appcast 的 sidestoreUrl；
    /// 否则把反代后 URL 的最后一段替换为 `<纯 bundleID>.ipa`（SideStore 用文件名校验 bundle ID）。
    /// 注意不能用 Bundle.main.bundleIdentifier：LiveContainer 运行时会追加 `.A8Z56T9V7S` 之类后缀。
    private func sideStoreDownloadURL(base rawURL: String, proxied: String) -> String {
        if let explicit = latestUpdate?.sidestoreUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return proxiedDownloadURL(explicit)
        }
        let name = (latestUpdate?.bundleIdentifier ?? "com.ddh.GTGo") + ".ipa"
        if let range = proxied.range(of: "/", options: .backwards) {
            return String(proxied[..<range.upperBound]) + name
        }
        if let range = rawURL.range(of: "/", options: .backwards) {
            return String(rawURL[..<range.upperBound]) + name
        }
        return proxied
    }

    /// 下载与 LiveContainer / AltStore 安装使用带具体版本的资产名：
    /// `GTGo-beta-<主.次.修订>-<构建号>.ipa` / `GTGo-release-...`。
    private func versionedDownloadURL(base rawURL: String) -> String {
        guard let info = latestUpdate, let build = info.build, !info.version.isEmpty else { return rawURL }
        let core = info.version.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? info.version
        let marker = info.version.contains("-beta") ? "beta" : "release"
        let filename = "GTGo-\(marker)-\(core)-\(build).ipa"
        guard let url = URL(string: rawURL) else { return rawURL }
        return url.deletingLastPathComponent().appendingPathComponent(filename).absoluteString
    }

    /// 根据 appcast 地址解析两类下载链接：
    /// - general：带版本号文件名的资产，用于 LiveContainer / AltStore / 直接下载；
    /// - sideStore：仅 SideStore 远程安装使用（优先 appcast 的 sidestoreUrl，否则使用 <bundleID>.ipa）。
    func updateDownloadURLs(rawURL: String) -> (general: String, sideStore: String) {
        let versionedRaw = versionedDownloadURL(base: rawURL)
        let general = proxiedDownloadURL(versionedRaw)
        let sideStore = sideStoreDownloadURL(base: versionedRaw, proxied: general)
        return (general, sideStore)
    }

    /// 安装/下载用的 IPA 地址：GitHub 链接统一拼上竞速胜出的反代前缀
    /// （缺失时回退 gh-proxy.org），避免直连 GitHub 超时；非 GitHub 链接原样返回。
    func proxiedDownloadURL(_ raw: String) -> String {
        guard Self.isGitHubURL(raw) else { return raw }
        if let prefix = preferredDownloadPrefix, !prefix.isEmpty {
            return prefix + raw
        }
        return "https://gh-proxy.org/" + raw
    }

    /// 语义版本比较：先比较主.次.修订数字段，再比较预发布标识（正式版高于同号 beta）。
    /// 返回 1（a 更新）/ 0（相同）/ -1（a 更旧）。
    static func compareVersion(_ a: String, _ b: String) -> Int {
        func split(_ value: String) -> (core: [Int], prerelease: [String]) {
            let parts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
            let numeric = (parts.first ?? value)
                .split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
            let pre = parts.count > 1
                ? parts[1].split(separator: ".").map(String.init)
                : []
            return (numeric, pre)
        }
        let lhs = split(a)
        let rhs = split(b)
        let count = max(lhs.core.count, rhs.core.count)
        for i in 0..<count {
            let x = i < lhs.core.count ? lhs.core[i] : 0
            let y = i < rhs.core.count ? rhs.core[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return 0 }
        if lhs.prerelease.isEmpty { return 1 }
        if rhs.prerelease.isEmpty { return -1 }
        let preCount = max(lhs.prerelease.count, rhs.prerelease.count)
        for i in 0..<preCount {
            if i >= lhs.prerelease.count { return -1 }
            if i >= rhs.prerelease.count { return 1 }
            let left = lhs.prerelease[i].lowercased()
            let right = rhs.prerelease[i].lowercased()
            if let leftNumber = Int(left), let rightNumber = Int(right) {
                if leftNumber != rightNumber { return leftNumber > rightNumber ? 1 : -1 }
            } else if left != right {
                return left > right ? 1 : -1
            }
        }
        return 0
    }

    private static func isNewer(_ info: UpdateInfo) -> Bool {
        if !includeBeta && isTestVersion(info.version) { return false }
        let cmp = compareVersion(info.version, currentVersion)
        if cmp != 0 { return cmp > 0 }
        if let build = info.build { return build > currentBuild }
        return false
    }

    private static func isNewerInfo(_ lhs: UpdateInfo, than rhs: UpdateInfo) -> Bool {
        let cmp = compareVersion(lhs.version, rhs.version)
        if cmp != 0 { return cmp > 0 }
        if let leftBuild = lhs.build, let rightBuild = rhs.build { return leftBuild > rightBuild }
        return lhs.build != nil && rhs.build == nil
    }

    struct RaceResult {
        let info: UpdateInfo?
        let betaInfo: UpdateInfo?
        let errors: [String]
        let winner: String?
    }

    /// 并发竞速：直连与所有反代同时发，谁先返回合法源文件用谁；超时后放弃。
    private static func race(_ urls: [String], timeout: TimeInterval) async -> RaceResult {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var ended = false
            var errors: [String] = []
            var fired = 0
            var win: String?

            func finish(_ info: UpdateInfo?, betaInfo: UpdateInfo? = nil, winner: String? = nil) {
                lock.lock()
                if ended { lock.unlock(); return }
                ended = true
                let snapshot = errors
                win = winner
                let winnerSnapshot = win
                lock.unlock()
                continuation.resume(returning: RaceResult(info: info, betaInfo: betaInfo, errors: snapshot, winner: winnerSnapshot))
            }

            for raw in urls {
                guard let url = URL(string: raw), url.host != nil else { continue }
                fired += 1
                var request = URLRequest(url: url)
                request.timeoutInterval = timeout
                request.cachePolicy = .reloadIgnoringLocalCacheData
                URLSession.shared.dataTask(with: request) { data, _, error in
                    if let data, error == nil, let parsed = parseSourceCandidates(data) {
                        finish(parsed.primary, betaInfo: parsed.beta, winner: raw)
                        return
                    }
                    let why = error?.localizedDescription ?? "返回内容不是有效的源文件"
                    lock.lock()
                    errors.append("\(url.host ?? "?") · \(why)")
                    lock.unlock()
                }.resume()
            }

            if fired == 0 {
                finish(nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }

    private static func parseVersionInfo(_ raw: [String: Any], app: [String: Any]) -> UpdateInfo? {
        guard let version = raw["version"] as? String, !version.isEmpty else { return nil }
        var build: Int?
        if let number = raw["buildVersion"] as? NSNumber {
            build = number.intValue
        } else if let text = raw["buildVersion"] as? String {
            build = Int(text)
        }
        let note = (raw["localizedDescription"] as? String)
            ?? (raw["description"] as? String)
            ?? (raw["releaseNotes"] as? String)
            ?? (app["subtitle"] as? String)
        return UpdateInfo(version: version,
                          build: build,
                          url: raw["downloadURL"] as? String,
                          note: note,
                          bundleIdentifier: app["bundleIdentifier"] as? String,
                          sidestoreUrl: raw["sidestoreUrl"] as? String)
    }

    /// 兼容两种源格式：
    /// 1) 简易 appcast：{ version, build?, url?, note? }
    /// 2) AltStore 源：{ apps: [ { bundleIdentifier, name, versions/releaseTracks } ] }
    /// 返回正式版候选与测试版候选；切换「采用测试版本」时无需重新请求源文件。
    static func parseSourceCandidates(_ data: Data) -> (primary: UpdateInfo, beta: UpdateInfo?)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let version = object["version"] as? String, !version.isEmpty {
            let build = (object["build"] as? NSNumber)?.intValue
            let info = UpdateInfo(version: version,
                                  build: build,
                                  url: object["url"] as? String,
                                  note: object["note"] as? String,
                                  bundleIdentifier: object["bundleIdentifier"] as? String,
                                  sidestoreUrl: object["sidestoreUrl"] as? String)
            return (info, nil)
        }
        guard let apps = object["apps"] as? [[String: Any]], !apps.isEmpty else { return nil }
        let myID = Bundle.main.bundleIdentifier ?? ""
        var suffixed: [String: Any]?
        var named: [String: Any]?
        var matched: [String: Any]?
        for app in apps {
            let bid = (app["bundleIdentifier"] as? String) ?? ""
            if !myID.isEmpty, bid == myID || (!bid.isEmpty && myID.hasPrefix(bid + ".")) { matched = app; break }
            if suffixed == nil, bid.lowercased().hasSuffix(".native") { suffixed = app }
            if named == nil {
                let name = (app["name"] as? String) ?? ""
                if name.contains("通广铁") || name.contains("GT Go") { named = app }
            }
        }
        guard let app = matched ?? suffixed ?? named else { return nil }

        var formal: [UpdateInfo] = []
        var beta: [UpdateInfo] = []
        if let tracks = app["releaseTracks"] as? [[String: Any]], !tracks.isEmpty {
            for track in tracks {
                let trackName = ((track["track"] as? String) ?? "").lowercased()
                let isBetaTrack = trackName.contains("nightly") || trackName.contains("alpha") || trackName.contains("beta")
                guard let releases = track["releases"] as? [[String: Any]] else { continue }
                for raw in releases {
                    guard let info = parseVersionInfo(raw, app: app) else { continue }
                    if isBetaTrack { beta.append(info) } else { formal.append(info) }
                }
            }
        } else if let versions = app["versions"] as? [[String: Any]] {
            for raw in versions {
                guard let info = parseVersionInfo(raw, app: app) else { continue }
                if isTestVersion(info.version) { beta.append(info) } else { formal.append(info) }
            }
        }
        let bestFormal = formal.sorted { isNewerInfo($0, than: $1) }.first
        let bestBeta = beta.sorted { isNewerInfo($0, than: $1) }.first
        if let primary = bestFormal {
            return (primary, bestBeta)
        }
        if let primary = bestBeta {
            return (primary, bestBeta)
        }
        return nil
    }

    static func parseSource(_ data: Data) -> UpdateInfo? {
        parseSourceCandidates(data)?.primary
    }

    // MARK: - 安装策略

    static let sideStorePendingKey = "update.sideStorePending"
    static let sideStoreAutoStartedVPNKey = "update.sideStoreAutoStartedVPN"

    private enum InstallKind { case direct, sideStore }

    /// 按运行环境识别侧载工具并安装：只发现一个时直接使用；
    /// 发现多个时弹窗让用户选择用哪个安装；均不可用时打开 IPA 下载链接。
    /// 当前安装是否来自可自更新的 GT Go（带侧载功能、原始包名、非外部 LiveContainer）。
    static var supportsSelfUpdateChannel: Bool {
        guard !AppEnvironment.isLiveContainer else { return false }
        let profile = SelfAppProfile.current()
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let profileID = profile.bundleIdentifier ?? bundleID
        return bundleID.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
            && profileID.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame
    }

    @MainActor
    func install(ipaURLString rawURL: String) {
        // 通用下载（LiveContainer / AltStore / 直接下载）始终使用带版本号文件名的资产；
        // 只有 SideStore 远程安装才使用 <bundleID>.ipa 的 ID 名链接（其会按文件名校验 bundle ID）。
        let urls = updateDownloadURLs(rawURL: rawURL)
        let ipaURLString = urls.general
        let sideStoreIPA = urls.sideStore
        // 渠道判断：安装了带侧载功能的独立版 GT Go 时，直接使用 GT Go 自更新（自续签）安装自己。
        if Self.supportsSelfUpdateChannel {
            runSelfUpdate(rawURL: rawURL, downloadURLString: ipaURLString)
            return
        }
        guard let ipa = URL(string: ipaURLString) else { return }
        let encoded = ipaURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipaURLString
        let sideStoreEncoded = sideStoreIPA.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sideStoreIPA
        var channels: [(title: String, url: URL, kind: InstallKind, ipa: String)] = []
        if let url = URL(string: "livecontainer://install?url=" + encoded), UIApplication.shared.canOpenURL(url) {
            channels.append(("LiveContainer", url, .direct, ipaURLString))
        }
        if let url = URL(string: "sidestore://install?url=" + sideStoreEncoded), UIApplication.shared.canOpenURL(url) {
            channels.append(("SideStore", url, .sideStore, sideStoreIPA))
        }
        if let url = URL(string: "altstore://install?url=" + encoded), UIApplication.shared.canOpenURL(url) {
            channels.append(("AltStore", url, .direct, ipaURLString))
        }
        guard !channels.isEmpty else {
            UIApplication.shared.open(ipa)
            return
        }
        if channels.count == 1 {
            performInstall(channel: channels[0], ipaURLString: ipaURLString)
            return
        }
        presentInstallerChooser(channels: channels, ipaURLString: ipaURLString)
    }

    /// 使用 GT Go 内置侧载能力下载 appcast IPA、重签并覆盖安装自身。
    @MainActor
    private func runSelfUpdate(rawURL: String, downloadURLString: String) {
        beginInstall("正在准备 GT Go 自更新…")
        Task { @MainActor in
            let progressTask = Task { @MainActor in
                while !Task.isCancelled {
                    if let text = SideloadManager.shared.busyText, !text.isEmpty {
                        self.updateInstallStatus(text)
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            let ok = await SideloadManager.shared.renewSelf(silent: false)
            progressTask.cancel()
            endInstall()
            if ok {
                let message = SideloadManager.shared.statusMessage ?? "已安装新版本，请重新打开应用后生效。"
                let alert = UIAlertController(title: "更新完成", message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .default))
                if let top = Self.topViewController() {
                    top.present(alert, animated: true)
                }
            } else {
                let message = SideloadManager.shared.errorMessage ?? "GT Go 自更新失败。"
                SideloadManager.shared.errorMessage = nil
                self.failInstall(title: "GT Go 自更新失败",
                                 message: message,
                                 downloadURL: downloadURLString,
                                 retry: { [weak self] in self?.install(ipaURLString: rawURL) })
            }
        }
    }

    @MainActor
    private func performInstall(channel: (title: String, url: URL, kind: InstallKind, ipa: String), ipaURLString: String) {
        switch channel.kind {
        case .direct:
            beginInstall("正在打开安装器…")
            UIApplication.shared.open(channel.url, options: [:]) { [weak self] opened in
                Task { @MainActor in
                    guard let self else { return }
                    self.endInstall()
                    if !opened {
                        self.failInstall(
                            title: "无法打开安装器",
                            message: "请确认已安装 \(channel.title)。",
                            downloadURL: ipaURLString,
                            retry: { [weak self] in self?.performInstall(channel: channel, ipaURLString: ipaURLString) }
                        )
                    }
                }
            }
        case .sideStore:
            Task { await runSideStoreUpdate(ipaURLString: channel.ipa, installURL: channel.url) }
        }
    }

    @MainActor
    private func presentInstallerChooser(channels: [(title: String, url: URL, kind: InstallKind, ipa: String)], ipaURLString: String) {
        guard let top = Self.topViewController() else {
            performInstall(channel: channels[0], ipaURLString: ipaURLString)
            return
        }
        let alert = UIAlertController(title: "选择安装方式",
                                      message: "检测到 \(channels.count) 个侧载工具，请选择用哪个安装新版本",
                                      preferredStyle: .actionSheet)
        for channel in channels {
            alert.addAction(UIAlertAction(title: "使用 \(channel.title) 安装", style: .default) { _ in
                Task { @MainActor in self.performInstall(channel: channel, ipaURLString: ipaURLString) }
            })
        }
        alert.addAction(UIAlertAction(title: "下载安装包", style: .default) { _ in
            if let url = URL(string: ipaURLString) { UIApplication.shared.open(url) }
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = alert.popoverPresentationController {
            pop.sourceView = top.view
            if let anchor = chooserAnchorInWindow, anchor.width > 0, anchor.height > 0 {
                pop.sourceRect = top.view.convert(anchor, from: nil)
            } else {
                pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            }
            pop.permittedArrowDirections = .any
        }
        top.present(alert, animated: true)
    }

    // MARK: - 安装中遮罩与错误提示

    @MainActor
    private func beginInstall(_ status: String) {
        installStatusText = status
        isInstalling = true
        UpdateInstallingOverlay.shared.show(text: status)
    }

    @MainActor
    private func updateInstallStatus(_ status: String) {
        installStatusText = status
        UpdateInstallingOverlay.shared.update(text: status)
    }

    @MainActor
    private func endInstall() {
        isInstalling = false
        installStatusText = "正在更新中…"
        UpdateInstallingOverlay.shared.hide()
    }

    @MainActor
    private func failInstall(title: String, message: String,
                             extraTitle: String? = nil, extraAction: (() -> Void)? = nil,
                             downloadURL: String, retry: @escaping () -> Void) {
        endInstall()
        Task { @MainActor in
            while UIApplication.shared.applicationState != .active {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            self.presentGuide(title: title, message: message,
                              extraTitle: extraTitle, extraAction: extraAction,
                              downloadURL: downloadURL, retry: retry)
        }
    }

    /// SideStore 全自动安装：先确认 Wi-Fi 与公网可达 Apple ID 服务，
    /// 再检测 LocalDevVPN 回环；未就绪时自动调用并等待，失败提供安装入口。
    @MainActor
    private func runSideStoreUpdate(ipaURLString: String, installURL: URL) async {
        beginInstall("正在检查网络…")
        let retry: () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self,
                      let ss = URL(string: "sidestore://install?url=" + (ipaURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipaURLString)),
                      UIApplication.shared.canOpenURL(ss) else { return }
                await self.runSideStoreUpdate(ipaURLString: ipaURLString, installURL: ss)
            }
        }
        // 1. Wi-Fi 与公网 → Apple ID 服务
        guard NetworkStatus.hasWiFiAddress else {
            failInstall(title: "Wi-Fi 未连接", message: "请连接 Wi-Fi 后重试。",
                        downloadURL: ipaURLString, retry: retry)
            return
        }
        guard await Self.appleReachable() else {
            failInstall(title: "网络不可用", message: "无法连接 Apple ID 服务，请检查网络。",
                        downloadURL: ipaURLString, retry: retry)
            return
        }
        // 2. 回环链路：判断 LocalDevVPN 回环，必要时自动调用并等待就绪。
        updateInstallStatus("正在检查回环…")
        var probe = await NetworkStatus.probeLoopbackVPN(timeout: 1.5)
        var autoStartedVPN = false
        if !probe.reachable {
            updateInstallStatus("正在启动 LocalDevVPN…")
            guard await LoopbackVPNLink.enable() else {
                failInstall(title: "LocalDevVPN 未启动",
                            message: "请确认已安装并允许 VPN 配置。",
                            extraTitle: "安装 LocalDevVPN",
                            extraAction: { Task { @MainActor in await LoopbackVPNLink.openAppStore() } },
                            downloadURL: ipaURLString, retry: retry)
                return
            }
            autoStartedVPN = true
            updateInstallStatus("正在等待 VPN 连接…")
            var ready = false
            var activeSeconds = 0.0
            while activeSeconds < 8.0 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !NetworkStatus.hasWiFiAddress {
                    _ = await LoopbackVPNLink.disable()
                    failInstall(title: "Wi-Fi 已断开", message: "请重新连接 Wi-Fi 后重试。",
                                downloadURL: ipaURLString, retry: retry)
                    return
                }
                guard UIApplication.shared.applicationState == .active else { continue }
                activeSeconds += 0.5
                probe = await NetworkStatus.probeLoopbackVPN(timeout: 1.0)
                if probe.reachable { ready = true; break }
            }
            if !ready {
                _ = await LoopbackVPNLink.disable()
                failInstall(title: "LocalDevVPN 启动失败",
                            message: "请确认已允许 VPN 配置后重试。",
                            extraTitle: "安装 LocalDevVPN",
                            extraAction: { Task { @MainActor in await LoopbackVPNLink.openAppStore() } },
                            downloadURL: ipaURLString, retry: retry)
                return
            }
        }
        UserDefaults.standard.set(autoStartedVPN, forKey: Self.sideStoreAutoStartedVPNKey)
        // 3. 条件全部满足 → 发起 SideStore 安装，并记录待收尾标记
        updateInstallStatus("正在启动 SideStore…")
        UserDefaults.standard.set(true, forKey: Self.sideStorePendingKey)
        let opened = await UIApplication.shared.open(installURL)
        if !opened {
            UserDefaults.standard.set(false, forKey: Self.sideStorePendingKey)
            if autoStartedVPN {
                _ = await LoopbackVPNLink.disable()
                UserDefaults.standard.set(false, forKey: Self.sideStoreAutoStartedVPNKey)
            }
            failInstall(title: "SideStore 未启动", message: "请确认已安装 SideStore 后重试。",
                        downloadURL: ipaURLString, retry: retry)
        }
    }

    /// 检查公网到 Apple ID 服务是否通畅（收到任意 HTTP 响应即视为可达）。
    private static func appleReachable() async -> Bool {
        for string in ["https://gsa.apple.com/", "https://appleid.apple.com/"] {
            guard let url = URL(string: string) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 4
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.httpMethod = "HEAD"
            if let (_, response) = try? await URLSession.shared.data(for: request),
               response is HTTPURLResponse {
                return true
            }
        }
        return false
    }

    /// 从 SideStore 安装返回前台后：若本次自动启动了 LocalDevVPN 则关闭，
    /// 随后释放安装态并软重启自身完成更新。
    @MainActor
    func handleForegroundAfterInstallIfNeeded() {
        guard UIApplication.shared.applicationState == .active else { return }
        guard UserDefaults.standard.bool(forKey: Self.sideStorePendingKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.sideStorePendingKey)
        let autoStartedVPN = UserDefaults.standard.bool(forKey: Self.sideStoreAutoStartedVPNKey)
        UserDefaults.standard.set(false, forKey: Self.sideStoreAutoStartedVPNKey)
        endInstall()
        Task { @MainActor in
            if autoStartedVPN {
                _ = await LoopbackVPNLink.disable()
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            } else {
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            AppRouter.shared.relaunch()
        }
    }

    @MainActor
    private func presentGuide(title: String, message: String, extraTitle: String? = nil,
                              extraAction: (() -> Void)? = nil,
                              downloadURL: String, retry: @escaping () -> Void) {
        guard let top = Self.topViewController() else {
            if let url = URL(string: downloadURL) { UIApplication.shared.open(url) }
            return
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "重试", style: .default) { _ in retry() })
        if let extraTitle, let extraAction {
            alert.addAction(UIAlertAction(title: extraTitle, style: .default) { _ in extraAction() })
        }
        alert.addAction(UIAlertAction(title: "下载安装包", style: .default) { _ in
            if let url = URL(string: downloadURL) { UIApplication.shared.open(url) }
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        top.present(alert, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}
