import Foundation
import UIKit
import Combine

/// 参考 WQ Files 的 App Store 图标获取方式：通过 iTunes Lookup 按 Bundle ID
/// 批量查询 artworkUrl100，缩略为 120px PNG 并缓存到本机。
@MainActor
final class AppIconStore: ObservableObject {
    static let shared = AppIconStore()

    @Published private(set) var icons: [String: UIImage] = [:]
    @Published private(set) var names: [String: String] = [:]
    /// 软件源 description 中 iconURL 指向的远程图标，键为规范化后的 URL 字符串。
    @Published private(set) var remoteIcons: [String: UIImage] = [:]

    private var requested = Set<String>()
    private var pending = Set<String>()
    private var workerRunning = false
    private var remoteRequested = Set<String>()
    private var remotePending = Set<String>()
    private var remoteWorkerRunning = false
    private let cacheDirectory: URL?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let dir = support?.appendingPathComponent("GTGoAppIcons", isDirectory: true)
        try? dir.map { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
        cacheDirectory = dir
        // 同步预热磁盘缓存，列表首帧即可显示已缓存图标，不再每次进入重新异步加载。
        if let dir,
           let files = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                    includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles]) {
            for file in files where file.pathExtension.lowercased() == "png" {
                let key = file.deletingPathExtension().lastPathComponent.lowercased()
                guard !key.hasPrefix("remote-"),
                      let data = try? Data(contentsOf: file),
                      data.count <= 512 * 1024,
                      let image = UIImage(data: data) else { continue }
                icons[key] = image
                requested.insert(key)
            }
        }
    }

    func icon(for bundleIdentifier: String) -> UIImage? {
        icons[bundleIdentifier.lowercased()]
    }

    func name(for bundleIdentifier: String) -> String? {
        names[bundleIdentifier.lowercased()]
    }

    /// 保存从 IPA 提取或外部获取的图标到内存与磁盘缓存。
    func storeIconData(_ data: Data, for bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty, data.count <= 2 * 1024 * 1024,
              let image = UIImage(data: data) else { return }
        let key = bundleIdentifier.lowercased()
        icons[key] = image
        requested.insert(key)
        Self.writeCached(data, key: key, directory: cacheDirectory)
    }

    func storeIcon(_ image: UIImage, for bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty else { return }
        let key = bundleIdentifier.lowercased()
        icons[key] = image
        requested.insert(key)
        if let data = image.pngData(), data.count <= 512 * 1024 {
            Self.writeCached(data, key: key, directory: cacheDirectory)
        }
    }

    func removeIcon(for bundleIdentifier: String) {
        let key = bundleIdentifier.lowercased()
        icons.removeValue(forKey: key)
        requested.remove(key)
        if let url = Self.cacheURL(key, directory: cacheDirectory) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func remoteIcon(for rawURL: String?) -> UIImage? {
        guard let key = Self.normalizedRemoteURL(rawURL) else { return nil }
        return remoteIcons[key]
    }

    /// 按软件源描述中的 iconURL 预取并缓存图标，支持软件源与应用图标。
    func loadRemote(urlStrings: [String?]) {
        var added = false
        for raw in urlStrings {
            guard let urlString = Self.normalizedRemoteURL(raw) else { continue }
            if remoteIcons[urlString] != nil || remoteRequested.contains(urlString) || remotePending.contains(urlString) {
                continue
            }
            if let cached = Self.readRemoteCached(urlString, directory: cacheDirectory) {
                remoteIcons[urlString] = cached
                remoteRequested.insert(urlString)
                continue
            }
            remotePending.insert(urlString)
            added = true
        }
        guard added, !remoteWorkerRunning else { return }
        remoteWorkerRunning = true
        Task { await drainRemote() }
    }

    private func drainRemote() async {
        defer { remoteWorkerRunning = false }
        while !remotePending.isEmpty {
            let batch = Array(remotePending.prefix(12))
            remotePending.subtract(batch)
            for key in batch { remoteRequested.insert(key) }
            await withTaskGroup(of: (String, UIImage?, Data?).self) { group in
                for urlString in batch {
                    group.addTask {
                        let result = await Self.fetchRemoteImage(urlString)
                        return (urlString, result.0, result.1)
                    }
                }
                for await (urlString, image, data) in group {
                    if let image {
                        remoteIcons[urlString] = image
                        if let data {
                            Self.writeRemoteCached(data, urlString: urlString, directory: cacheDirectory)
                        }
                    }
                }
            }
        }
    }

    nonisolated private static func fetchRemoteImage(_ urlString: String) async -> (UIImage?, Data?) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { return (nil, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 2 * 1024 * 1024,
              let image = UIImage(data: data) else { return (nil, nil) }
        return (image, data)
    }

    nonisolated private static func normalizedRemoteURL(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed.count <= 2048,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url.absoluteString
    }

    func load(bundleIDs: [String]) {
        let eligible = bundleIDs.filter { Self.isEligible($0) }
        guard !eligible.isEmpty else { return }
        var added = false
        for raw in eligible {
            let key = raw.lowercased()
            if icons[key] != nil || requested.contains(key) || pending.contains(key) { continue }
            pending.insert(key)
            added = true
        }
        guard added, !workerRunning else { return }
        workerRunning = true
        Task { await drain() }
    }

    private func drain() async {
        defer { workerRunning = false }
        let directory = cacheDirectory
        while !pending.isEmpty {
            let batch = Array(pending.prefix(50))
            pending.subtract(batch)
            for key in batch { requested.insert(key) }
            let cached = await Task.detached(priority: .utility) { () -> [String: UIImage] in
                var result: [String: UIImage] = [:]
                for key in batch {
                    if let image = Self.readCached(key, directory: directory) {
                        result[key] = image
                    }
                }
                return result
            }.value
            if !cached.isEmpty {
                icons.merge(cached) { _, new in new }
            }
            let missing = batch.filter { cached[$0] == nil }
            if !missing.isEmpty {
                await fetch(missing)
            }
        }
    }

    /// 按当前区域 → 国区 → 港区 → 美区 → 泰区等顺序查询，直到所有 Bundle ID 找到图标。
    nonisolated private static func lookupCountries() -> [String] {
        let current = countryCode()
        let fallback = ["cn", "hk", "tw", "us", "th", "jp", "kr", "sg", "gb", "ca", "au", "de", "fr", "it", "es", "nl", "ru", "br", "mx", "in", "id", "my", "ph", "vn"]
        var result: [String] = [current]
        for code in fallback where !result.contains(code) {
            result.append(code)
        }
        return result
    }

    private func fetch(_ keys: [String]) async {
        var remaining = Set(keys.map { $0.lowercased() })
        for country in Self.lookupCountries() {
            guard !remaining.isEmpty else { break }
            let outcome = await fetchCountry(country, keys: Array(remaining))
            remaining.subtract(outcome.found)
            if !outcome.images.isEmpty {
                icons.merge(outcome.images) { _, new in new }
            }
            if !outcome.names.isEmpty {
                names.merge(outcome.names) { _, new in new }
            }
            if outcome.transportFailed { break }
        }
    }

    private func fetchCountry(_ country: String, keys: [String]) async
        -> (found: Set<String>, images: [String: UIImage], names: [String: String], transportFailed: Bool) {
        let directory = cacheDirectory
        return await Task.detached(priority: .utility) {
            await Self.fetchCountryOffMain(country, keys: keys, directory: directory)
        }.value
    }

    nonisolated private static func fetchCountryOffMain(_ country: String, keys: [String],
                                                        directory: URL?) async
        -> (found: Set<String>, images: [String: UIImage], names: [String: String], transportFailed: Bool) {
        guard let url = Self.lookupURL(bundleIDs: keys, country: country) else {
            return ([], [:], [:], true)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 4 * 1024 * 1024,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return ([], [:], [:], true)
        }
        let wanted = Set(keys.map { $0.lowercased() })
        var found = Set<String>()
        var images: [String: UIImage] = [:]
        var names: [String: String] = [:]
        for result in results {
            guard let bundleID = result["bundleId"] as? String,
                  wanted.contains(bundleID.lowercased()) else { continue }
            let key = bundleID.lowercased()
            if let trackName = (result["trackName"] as? String) ?? (result["trackCensoredName"] as? String),
               !trackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                names[key] = trackName
            }
            guard let artwork = (result["artworkUrl100"] as? String) ?? (result["artworkUrl60"] as? String),
                  let artURL = Self.artworkURL(artwork) else { continue }
            var artRequest = URLRequest(url: artURL)
            artRequest.timeoutInterval = 12
            guard let (imageData, artResponse) = try? await URLSession.shared.data(for: artRequest),
                  let artHTTP = artResponse as? HTTPURLResponse, (200...299).contains(artHTTP.statusCode),
                  imageData.count <= 512 * 1024,
                  let image = UIImage(data: imageData) else { continue }
            images[key] = image
            Self.writeCached(imageData, key: key, directory: directory)
            found.insert(key)
        }
        return (found, images, names, false)
    }

    nonisolated private static func isEligible(_ bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        guard lower.contains("."), lower.count <= 200 else { return false }
        return !lower.hasPrefix("com.apple.") && !lower.hasPrefix("group.") && !lower.hasPrefix("systemgroup.")
    }

    nonisolated private static func countryCode() -> String {
        let code = (Locale.current.regionCode ?? "us").lowercased()
        return code.count == 2 ? code : "us"
    }

    nonisolated private static func lookupURL(bundleIDs: [String], country: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "entity", value: "software")
        ]
        return components?.url
    }

    nonisolated private static func artworkURL(_ raw: String) -> URL? {
        guard raw.count <= 2048, var url = URL(string: raw),
              url.scheme?.lowercased() == "https" else { return nil }
        let host = (url.host ?? "").lowercased()
        guard host == "mzstatic.com" || host.hasSuffix(".mzstatic.com") else { return nil }
        if url.lastPathComponent.hasPrefix("100x100") || url.lastPathComponent.hasPrefix("60x60") {
            url = url.deletingLastPathComponent().appendingPathComponent("120x120bb.png")
        }
        return url
    }

    nonisolated private static func cacheURL(_ key: String, directory: URL?) -> URL? {
        guard let directory else { return nil }
        let safe = key.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return directory.appendingPathComponent(safe + ".png")
    }

    nonisolated private static func readCached(_ key: String, directory: URL?) -> UIImage? {
        guard let url = cacheURL(key, directory: directory),
              let data = try? Data(contentsOf: url),
              data.count <= 512 * 1024 else { return nil }
        return UIImage(data: data)
    }

    nonisolated private static func writeCached(_ data: Data, key: String, directory: URL?) {
        guard let url = cacheURL(key, directory: directory) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func remoteCacheURL(_ urlString: String, directory: URL?) -> URL? {
        guard let directory else { return nil }
        var hash: UInt64 = 1469598103934665603
        for byte in urlString.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return directory.appendingPathComponent(String(format: "remote-%016llx.img", hash))
    }

    private static func readRemoteCached(_ urlString: String, directory: URL?) -> UIImage? {
        guard let url = remoteCacheURL(urlString, directory: directory),
              let data = try? Data(contentsOf: url),
              data.count <= 2 * 1024 * 1024 else { return nil }
        return UIImage(data: data)
    }

    private static func writeRemoteCached(_ data: Data, urlString: String, directory: URL?) {
        guard let url = remoteCacheURL(urlString, directory: directory) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
