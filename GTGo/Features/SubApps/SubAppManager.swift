import Foundation
import UIKit

@MainActor
final class SubAppManager: ObservableObject {
    static let shared = SubAppManager()

    @Published private(set) var apps: [SubAppRecord] = []
    @Published private(set) var isBusy = false
    @Published var busyText: String?
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private init() {
        apps = SubAppStore.load()
        // 不在宿主常驻进程设置 LC_HOME_PATH，避免被误判为外部 LiveContainer guest；
        // 真正启动子应用前会在 SubAppRuntime.launch 中设置。
        if let guestError = GTGuestRuntime.consumeLastGuestError() {
            errorMessage = "上次启动失败：\(guestError)"
        }
        SubAppShareTargets.sync(from: apps)
        #if DEBUG
        if ProcessInfo.processInfo.environment["GT_SUBAPPS_DEMO"] != nil {
            installDemoRecords()
        }
        #endif
    }

    func refresh() {
        apps = SubAppStore.load()
        if let guestError = GTGuestRuntime.consumeLastGuestError() {
            errorMessage = "上次启动失败：\(guestError)"
        }
        publishShareTargets()
    }

    /// 把当前子应用列表同步给分享扩展（安装/删除/启动后调用）。
    func publishShareTargets() {
        SubAppShareTargets.sync(from: apps)
    }

    func app(bundleID: String) -> SubAppRecord? {
        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        return apps.first {
            $0.bundleIdentifier.caseInsensitiveCompare(target) == .orderedSame
                || $0.id.uuidString.caseInsensitiveCompare(target) == .orderedSame
        }
    }

    /// 判断 IPA 书库中的安装包是否已存在相同 Bundle ID 的子应用。
    func duplicateItems(for itemIDs: [UUID]) -> [SideloadedIPA] {
        let library = SideloadManager.shared.library
        return itemIDs.compactMap { id in
            library.first(where: { $0.id == id })
        }.filter { item in
            apps.contains { $0.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame }
        }
    }

    private func makeFreshBundleIdentifier(original: String) -> String {
        let used = Set(apps.map { $0.bundleIdentifier.lowercased() }
            + SideloadManager.shared.library.map { $0.bundleIdentifier.lowercased() })
        var candidate = ""
        repeat {
            let code = BundleIDRewriter.shortCode(UUID().uuidString)
            candidate = "\(original).GTGo\(code)"
        } while used.contains(candidate.lowercased())
        return candidate
    }

    /// 将无法由系统打开的 URL 转发给声明了对应 Scheme 的已安装子应用（如 BLink）。
    func deliverCallbackURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty, scheme != "gtgo" else { return false }
        guard let target = apps.first(where: { appDeclaresURLScheme($0, scheme: scheme) }) else { return false }
        if GTGuestWindowManager.shared().openURL(url.absoluteString, forContainer: target.dataFolderName) {
            return true
        }
        let mode: SubAppLaunchMode = {
            if #available(iOS 16.0, *) { return SubAppPreferences.defaultLaunchMode }
            return .fullscreen
        }()
        Task { await launch(target, mode: mode, launchURL: url.absoluteString) }
        return true
    }

    private func appDeclaresURLScheme(_ app: SubAppRecord, scheme: String) -> Bool {
        guard let bundle = SubAppStore.bundleURL(for: app),
              let data = try? Data(contentsOf: bundle.appendingPathComponent("Info.plist")),
              let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = parsed as? [String: Any],
              let types = plist["CFBundleURLTypes"] as? [[String: Any]] else { return false }
        for type in types {
            if let schemes = type["CFBundleURLSchemes"] as? [String],
               schemes.contains(where: { $0.caseInsensitiveCompare(scheme) == .orderedSame }) {
                return true
            }
        }
        return false
    }

    /// 安装完成后结束对应 Bundle ID 正在运行的子应用进程，避免继续停留在旧版本窗口。
    func terminateRunningSubApp(bundleIdentifier: String) {
        let target = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        for app in apps where app.bundleIdentifier.caseInsensitiveCompare(target) == .orderedSame {
            GTGuestWindowManager.shared().closeWindow(forContainer: app.dataFolderName)
        }
    }

    /// 从 IPA 书库把指定安装包安装为子应用（默认保留原始 Bundle ID，不走 Apple ID 重签）。
    @discardableResult
    func install(itemIDs: [UUID],
                 duplicateMode: SubAppDuplicateMode = .overwrite,
                 bundleIdentifierOverride: String? = nil) async -> Bool {
        guard !itemIDs.isEmpty else { return false }
        guard !isBusy else {
            errorMessage = "正在处理中，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "正在安装子应用…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }

        var installedCount = 0
        var failures: [String] = []
        let library = SideloadManager.shared.library

        for itemID in itemIDs {
            guard let item = library.first(where: { $0.id == itemID }) else {
                failures.append("安装包已不在 IPA 书库中")
                continue
            }
            do {
                let ipaURL = try SideloadStore.ipaURL(for: item)
                guard FileManager.default.fileExists(atPath: ipaURL.path) else {
                    throw SubAppStoreError.invalidInfoPlist
                }
                let override = try SubAppStore.validatedBundleIdentifier(bundleIdentifierOverride)
                let targetID = override ?? item.bundleIdentifier
                let existing = apps.first {
                    $0.bundleIdentifier.caseInsensitiveCompare(targetID) == .orderedSame
                } ?? apps.first {
                    $0.bundleIdentifier.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame
                }
                let reuseExisting: SubAppRecord? = existing != nil && (duplicateMode == .overwrite || override != nil)
                    ? existing : nil
                let freshID: String?
                if let override {
                    freshID = override
                } else if existing != nil && duplicateMode == .fresh {
                    freshID = makeFreshBundleIdentifier(original: item.bundleIdentifier)
                } else {
                    freshID = nil
                }
                let record = try await Task.detached(priority: .userInitiated) {
                    try SubAppStore.install(ipaURL: ipaURL,
                                            existing: reuseExisting,
                                            sourceItemID: item.id,
                                            originalFileName: item.fileName,
                                            freshBundleIdentifier: freshID)
                }.value
                if let index = apps.firstIndex(where: { $0.id == record.id }) {
                    apps[index] = record
                } else {
                    apps.insert(record, at: 0)
                }
                try SubAppStore.save(apps)
                publishShareTargets()
                terminateRunningSubApp(bundleIdentifier: record.bundleIdentifier)
                // 已通过子应用方式安装：从独立应用（IPA 书库）移除，避免误点再次独立安装占用 Apple ID 名额。
                if SideloadManager.shared.library.contains(where: { $0.id == item.id }) {
                    SideloadManager.shared.deleteIPA(item)
                }
                installedCount += 1
                statusMessage = "已安装 \(record.name) \(record.versionDisplay)"
            } catch {
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\(item.name)：\(reason)")
            }
        }

        if !failures.isEmpty {
            errorMessage = "部分子应用安装失败：\n" + failures.joined(separator: "\n")
        }
        if installedCount > 0 && failures.isEmpty {
            let override = try? SubAppStore.validatedBundleIdentifier(bundleIdentifierOverride)
            statusMessage = override != nil
                ? "已安装 \(installedCount) 个子应用。"
                : "已安装 \(installedCount) 个子应用，Bundle ID 不变。"
        }
        return failures.isEmpty
    }

    /// 直接从一个 IPA 文件安装为子应用（供调试或后续文件入口复用）。
    @discardableResult
    func install(ipaURL: URL, nameHint: String? = nil, duplicateMode: SubAppDuplicateMode = .overwrite) async -> Bool {
        guard !isBusy else {
            errorMessage = "正在处理中，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "正在安装子应用…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            let info = try SideloadIPAInspector.inspect(ipaURL)
            let existing = apps.first {
                $0.bundleIdentifier.caseInsensitiveCompare(info.bundleIdentifier) == .orderedSame
            }
            let reuseExisting: SubAppRecord? = existing != nil && duplicateMode == .overwrite ? existing : nil
            let freshID: String? = existing != nil && duplicateMode == .fresh
                ? makeFreshBundleIdentifier(original: info.bundleIdentifier) : nil
            let record = try await Task.detached(priority: .userInitiated) {
                try SubAppStore.install(ipaURL: ipaURL,
                                        existing: reuseExisting,
                                        sourceItemID: nil,
                                        originalFileName: nameHint ?? ipaURL.lastPathComponent,
                                        freshBundleIdentifier: freshID)
            }.value
            if let index = apps.firstIndex(where: { $0.id == record.id }) {
                apps[index] = record
            } else {
                apps.insert(record, at: 0)
            }
            try SubAppStore.save(apps)
            publishShareTargets()
            terminateRunningSubApp(bundleIdentifier: record.bundleIdentifier)
            statusMessage = "已安装 \(record.name) \(record.versionDisplay)"
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func updateCompatibility(for app: SubAppRecord,
                             spoofSDKVersion: Bool,
                             hideInjection: Bool,
                             useHostBundleId: Bool,
                             noTweakLoaderInject: Bool,
                             antiDetection: Bool,
                             antiDetectionBundleID: String?) {
        guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return }
        var updated = apps[index]
        updated.spoofSDKVersion = spoofSDKVersion
        updated.hideInjection = hideInjection
        // 防正版检测与宿主 Bundle ID 都会改写包名，二者互斥。
        let resolvedAntiDetection = antiDetection && !useHostBundleId
        updated.useHostBundleId = useHostBundleId
        updated.noTweakLoaderInject = noTweakLoaderInject
        updated.antiDetection = resolvedAntiDetection
        let trimmedSpoofID = antiDetectionBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if SubAppRecord.antiDetectionBundleIDValidationError(trimmedSpoofID) == nil {
            updated.antiDetectionBundleID = trimmedSpoofID == SubAppRecord.defaultAntiDetectionBundleID(for: updated.bundleIdentifier)
                ? nil : trimmedSpoofID
        }
        apps[index] = updated
        try? SubAppStore.save(apps)
        SubAppStore.applyCompatibilityOptions(for: updated)
        statusMessage = "已更新「\(updated.name)」防护设置"
    }

    func renameDisplayName(for app: SubAppRecord, to rawName: String) -> Bool {
        do {
            let updated = try SubAppStore.renameDisplayName(for: app, to: rawName)
            if let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index] = updated
            }
            try SubAppStore.save(apps)
            publishShareTargets()
            statusMessage = "已修改名称为 \(updated.name)"
            errorMessage = nil
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func updateIcon(for app: SubAppRecord, image: UIImage) async -> Bool {
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        isBusy = true
        busyText = "正在保存图标…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            let updated = try await Task.detached(priority: .userInitiated) {
                try SubAppStore.setCustomIcon(for: app, image: image)
            }.value
            if let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index] = updated
            }
            try SubAppStore.save(apps)
            publishShareTargets()
            statusMessage = "已更新「\(updated.name)」图标"
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func renameBundleIdentifier(for app: SubAppRecord, to rawIdentifier: String) async -> Bool {
        guard !isBusy else {
            errorMessage = "正在处理，请稍后再试。"
            return false
        }
        let newID = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if apps.contains(where: { $0.id != app.id && $0.bundleIdentifier.caseInsensitiveCompare(newID) == .orderedSame }) {
            errorMessage = "Bundle ID 已被其他子应用使用。"
            return false
        }
        isBusy = true
        busyText = "正在修改包名…"
        errorMessage = nil
        defer {
            isBusy = false
            busyText = nil
        }
        do {
            let updated = try await Task.detached(priority: .userInitiated) {
                try SubAppStore.renameBundleIdentifier(for: app, to: newID)
            }.value
            if let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index] = updated
            }
            try SubAppStore.save(apps)
            publishShareTargets()
            statusMessage = "已修改包名为 \(updated.bundleIdentifier)"
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func delete(_ app: SubAppRecord) {
        SubAppStore.delete(app)
        apps.removeAll { $0.id == app.id }
        try? SubAppStore.save(apps)
        publishShareTargets()
        statusMessage = "已删除子应用 \(app.name)"
    }

    func presentDeleteConfirmation(for app: SubAppRecord) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
            ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { return }
        let alert = UIAlertController(title: "删除「\(app.name)」？",
                                      message: "同时删除数据，无法恢复。",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "删除子应用", style: .destructive, handler: { [weak self] _ in
            self?.delete(app)
        }))
        top.present(alert, animated: true)
    }

    func launch(_ app: SubAppRecord, mode: SubAppLaunchMode, launchURL: String? = nil) async {
        errorMessage = nil
        let previousLaunch = app.lastLaunchedAt
        if mode == .fullscreen, let index = apps.firstIndex(where: { $0.id == app.id }) {
            // 全屏模式会重启进程，先在宿主侧记录启动时间。
            apps[index].lastLaunchedAt = Date()
            try? SubAppStore.save(apps)
        }
        do {
            try await SubAppRuntime.shared.launch(app, mode: mode, launchURL: launchURL)
            if mode == .window, let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index].lastLaunchedAt = Date()
                try? SubAppStore.save(apps)
            }
        } catch {
            if mode == .fullscreen, let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index].lastLaunchedAt = previousLaunch
                try? SubAppStore.save(apps)
            }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func launch(bundleID: String, mode: SubAppLaunchMode, launchURL: String? = nil) async {
        guard let target = app(bundleID: bundleID) else {
            errorMessage = "未找到：\(bundleID)"
            return
        }
        await launch(target, mode: mode, launchURL: launchURL)
    }

    // MARK: - 深链 / 快捷指令辅助

    nonisolated static func listDeepLink() -> String {
        "gtgo://subapps"
    }

    nonisolated static func launchDeepLink(bundleID: String, mode: SubAppLaunchMode) -> String {
        var components = URLComponents()
        components.scheme = "gtgo"
        components.host = "subapp"
        components.queryItems = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "mode", value: mode.deepLinkValue)
        ]
        return components.string ?? "gtgo://subapps"
    }

    #if DEBUG
    private func installDemoRecords() {
        guard apps.isEmpty else { return }
        let now = Date()
        apps = [
            SubAppRecord(id: UUID(),
                         bundleIdentifier: "com.example.demo.notes",
                         name: "示例笔记",
                         version: "2.4.1",
                         build: "241",
                         executableName: "DemoNotes",
                         bundleFolderName: "DemoNotes-AB12CD.app",
                         dataFolderName: UUID().uuidString,
                         installedAt: now,
                         lastLaunchedAt: nil,
                         sizeBytes: 18_400_000,
                         iconRelativePath: nil,
                         originalIPAFileName: "DemoNotes.ipa",
                         sourceItemID: nil),
            SubAppRecord(id: UUID(),
                         bundleIdentifier: "com.example.demo.reader",
                         name: "示例阅读器",
                         version: "1.0.8",
                         build: "108",
                         executableName: "DemoReader",
                         bundleFolderName: "DemoReader-EF34GH.app",
                         dataFolderName: UUID().uuidString,
                         installedAt: now.addingTimeInterval(-3600),
                         lastLaunchedAt: nil,
                         sizeBytes: 27_900_000,
                         iconRelativePath: nil,
                         originalIPAFileName: "DemoReader.ipa",
                         sourceItemID: nil)
        ]
    }
    #endif
}
