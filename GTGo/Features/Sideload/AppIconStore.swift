import Foundation
import UIKit
import Combine

/// 参考 WQ Files 的 App Store 图标获取方式：通过 iTunes Lookup 按 Bundle ID
/// 批量查询 artworkUrl100，缩略为 120px PNG 并缓存到本机。
@MainActor
final class AppIconStore: ObservableObject {
    static let shared = AppIconStore()

    @Published private(set) var icons: [String: UIImage] = [:]

    private var requested = Set<String>()
    private var pending = Set<String>()
    private var workerRunning = false
    private let cacheDirectory: URL?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let dir = support?.appendingPathComponent("GTGoAppIcons", isDirectory: true)
        try? dir.map { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
        cacheDirectory = dir
    }

    func icon(for bundleIdentifier: String) -> UIImage? {
        icons[bundleIdentifier.lowercased()]
    }

    func load(bundleIDs: [String]) {
        let eligible = bundleIDs.filter { Self.isEligible($0) }
        guard !eligible.isEmpty else { return }
        var added = false
        for raw in eligible {
            let key = raw.lowercased()
            if icons[key] != nil || requested.contains(key) || pending.contains(key) { continue }
            if let cached = Self.readCached(key, directory: cacheDirectory) {
                icons[key] = cached
                requested.insert(key)
                continue
            }
            pending.insert(key)
            added = true
        }
        guard added, !workerRunning else { return }
        workerRunning = true
        Task { await drain() }
    }

    private func drain() async {
        defer { workerRunning = false }
        while !pending.isEmpty {
            let batch = Array(pending.prefix(50))
            pending.subtract(batch)
            for key in batch { requested.insert(key) }
            await fetch(batch)
        }
    }

    private func fetch(_ keys: [String]) async {
        let country = Self.countryCode()
        guard let url = Self.lookupURL(bundleIDs: keys, country: country) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 4 * 1024 * 1024,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return
        }
        let wanted = Set(keys.map { $0.lowercased() })
        for result in results {
            guard let bundleID = result["bundleId"] as? String,
                  wanted.contains(bundleID.lowercased()) else { continue }
            let key = bundleID.lowercased()
            guard let artwork = (result["artworkUrl100"] as? String) ?? (result["artworkUrl60"] as? String),
                  let artURL = Self.artworkURL(artwork) else { continue }
            var artRequest = URLRequest(url: artURL)
            artRequest.timeoutInterval = 15
            guard let (imageData, artResponse) = try? await URLSession.shared.data(for: artRequest),
                  let artHTTP = artResponse as? HTTPURLResponse, (200...299).contains(artHTTP.statusCode),
                  imageData.count <= 512 * 1024,
                  let image = UIImage(data: imageData) else { continue }
            icons[key] = image
            Self.writeCached(imageData, key: key, directory: cacheDirectory)
        }
    }

    private static func isEligible(_ bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        guard lower.contains("."), lower.count <= 200 else { return false }
        return !lower.hasPrefix("com.apple.") && !lower.hasPrefix("group.") && !lower.hasPrefix("systemgroup.")
    }

    private static func countryCode() -> String {
        let code = (Locale.current.regionCode ?? "us").lowercased()
        return code.count == 2 ? code : "us"
    }

    private static func lookupURL(bundleIDs: [String], country: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "entity", value: "software")
        ]
        return components?.url
    }

    private static func artworkURL(_ raw: String) -> URL? {
        guard raw.count <= 2048, var url = URL(string: raw),
              url.scheme?.lowercased() == "https" else { return nil }
        let host = (url.host ?? "").lowercased()
        guard host == "mzstatic.com" || host.hasSuffix(".mzstatic.com") else { return nil }
        if url.lastPathComponent.hasPrefix("100x100") || url.lastPathComponent.hasPrefix("60x60") {
            url = url.deletingLastPathComponent().appendingPathComponent("120x120bb.png")
        }
        return url
    }

    private static func cacheURL(_ key: String, directory: URL?) -> URL? {
        guard let directory else { return nil }
        let safe = key.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return directory.appendingPathComponent(safe + ".png")
    }

    private static func readCached(_ key: String, directory: URL?) -> UIImage? {
        guard let url = cacheURL(key, directory: directory),
              let data = try? Data(contentsOf: url),
              data.count <= 512 * 1024 else { return nil }
        return UIImage(data: data)
    }

    private static func writeCached(_ data: Data, key: String, directory: URL?) {
        guard let url = cacheURL(key, directory: directory) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
