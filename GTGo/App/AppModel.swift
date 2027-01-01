import Foundation
import Combine
import ImageIO
import AVFoundation
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum AccessMode: Equatable {
        case direct
        case escaped
        case unavailable
    }

    @Published private(set) var mode: AccessMode = .unavailable
    @Published private(set) var isResolved = false
    @Published private(set) var accessLabel = "正在检测…"
    @Published private(set) var accessDetail = ""
    @Published private(set) var baseURL: URL?
    @Published private(set) var documentsURL: URL?
    @Published private(set) var resourceURL: URL?
    @Published private(set) var dataVersion = 0
    /// `nil` = 全部账户; otherwise only the chosen WVIM cache account is listed.
    @Published private(set) var accountScope: String?

    static let accountScopeKey = "GTAccountScope"

    @Published var isBusy = false
    @Published var busyText = ""
    @Published var alert: AlertPayload?
    @Published var share: SharePayload?
    @Published var chatSelection: ChatSelectionPayload?
    @Published var previewURL: URL?
    @Published var previewImage: PreviewImagePayload?
    @Published var info: InfoPayload?
    @Published var fileClipboard: FileClipboard?

    let favorites: FavoritesStore
    let backups: BackupStore
    let isExternalContainer: Bool
    let containerTitle: String

    private(set) var access: FileAccess?
    private var cancellables: Set<AnyCancellable> = []
    private var shareStagingRoot: URL?
    private var previewStagingRoot: URL?

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    init() {
        isExternalContainer = false
        containerTitle = "广铁通 2.0"
        favorites = FavoritesStore()
        backups = BackupStore.shared
        configureCommon()
        Task { await bootstrap() }
    }

    /// 以另一个应用的数据容器作为根目录，供侧载页“查看数据文件夹”复用文件浏览器。
    init(externalContainerURL: URL, title: String) {
        isExternalContainer = true
        containerTitle = title
        favorites = FavoritesStore()
        backups = BackupStore.shared
        configureCommon()
        let fm = FileManager.default
        let readableDirectly = fm.fileExists(atPath: externalContainerURL.path)
            && ((try? fm.contentsOfDirectory(atPath: externalContainerURL.path)) != nil)
        let fileAccess: FileAccess
        if readableDirectly {
            // 本 App 自己的目录与 App Group（例如共享文件目录）可直接访问，不调用 hotd0g。
            fileAccess = FileAccess(containerURL: externalContainerURL, mode: .direct)
            access = fileAccess
            baseURL = externalContainerURL
            documentsURL = externalContainerURL
            resourceURL = nil
            mode = .direct
            accessLabel = "本机目录"
            accessDetail = externalContainerURL.path
        } else {
            let sandbox = SandboxEscape.shared()
            _ = sandbox.grantAccess(externalContainerURL.path)
            fileAccess = FileAccess(containerURL: externalContainerURL, mode: .escaped)
            // 外部容器（其他 App 数据容器）不一定有 Documents 子目录，
            // 只要容器根目录可访问即可浏览。
            if fileAccess.ensureAccess() && FileManager.default.fileExists(atPath: externalContainerURL.path) {
                access = fileAccess
                baseURL = externalContainerURL
                documentsURL = externalContainerURL
                resourceURL = nil
                mode = .escaped
                accessLabel = "沙箱访问 · \(sandbox.route)"
                accessDetail = externalContainerURL.path
            } else {
                mode = .unavailable
                accessLabel = "无法访问应用数据"
                accessDetail = sandbox.statusDescription
            }
        }
        isResolved = true
    }

    private func configureCommon() {
        accountScope = UserDefaults.standard.string(forKey: Self.accountScopeKey)
        favorites.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        backups.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        Self.clearAllStaging()
    }

    var rootURL: URL? { baseURL }
    var isAuthorized: Bool {
        switch mode {
        case .direct, .escaped: return true
        case .unavailable: return false
        }
    }

    // MARK: - Bootstrap

    func bootstrap() async {
        #if DEBUG
        if let demo = Self.demoRoot() {
            activate(FileAccess(containerURL: demo, mode: .direct), mode: .direct)
            isResolved = true
            return
        }
        #endif

        let escape = SandboxEscape.shared()

        // 1. Try direct access first (TrollStore / jailbreak)
        let direct = await Task.detached(priority: .userInitiated) {
            GuangtieAccess.findDirectContainer()
        }.value
        if let direct {
            activate(FileAccess(containerURL: direct, mode: .direct), mode: .direct)
            isResolved = true
            return
        }

        // 2. Try hotd0g sandbox escape
        if escape.available {
            accessLabel = "正在获取访问权限…"
            accessDetail = escape.statusDescription

            let containerPath = await Task.detached(priority: .userInitiated) {
                escape.findContainer(forBundleID: GuangtieAccess.containerIdentifier)
            }.value
            accessDetail = escape.statusDescription

            if let containerPath {
                let fa = FileAccess(containerURL: URL(fileURLWithPath: containerPath), mode: .escaped)
                if fa.isContainerAccessible {
                    activate(fa, mode: .escaped)
                    isResolved = true
                    return
                }
            }
        }

        // 3. Unavailable
        accessLabel = "无法访问"
        accessDetail = escape.statusDescription
        mode = .unavailable
        isResolved = true
    }

    func retryBootstrap() {
        guard !isBusy else { return }
        accessLabel = "正在检测…"
        accessDetail = ""
        baseURL = nil
        documentsURL = nil
        resourceURL = nil
        access = nil
        isResolved = false
        dataVersion += 1
        Task { await bootstrap() }
    }

    // MARK: - Activation

    private func activate(_ fa: FileAccess, mode: AccessMode) {
        access = fa
        self.mode = mode
        baseURL = fa.containerURL
        documentsURL = fa.documentsURL
        resourceURL = fa.resourceURL
        switch mode {
        case .direct:
            accessLabel = "直达访问 · 完整应用目录"
        case .escaped:
            accessLabel = "沙箱访问 · \(SandboxEscape.shared().route)"
        case .unavailable:
            break
        }
        accessDetail = fa.containerURL.path
        isResolved = true
    }

    // MARK: - Reading

    func listEntries(at url: URL) async -> [FileEntry]? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await Task.detached(priority: .userInitiated) {
                try service.list(url)
            }.value
        } catch {
            presentError(error)
            return nil
        }
    }

    /// Search file names across Resource (root, chat folders, download caches)
    /// plus the chat file caches. Download caches are always searchable; the
    /// chat portion respects the active account scope.
    func search(_ keyword: String, limit: Int? = 1000) async -> SearchResult {
        guard let access, let resourceURL else { return SearchResult(hits: [], truncated: false) }
        let service = FileService(access: access)
        let scope = accountScope
        return await Task.detached(priority: .userInitiated) {
            var roots: [URL] = [resourceURL]
            roots.append(contentsOf: service.chatFileRoots(in: service.access.containerURL, accountHash: scope))
            return service.search(keyword, in: roots, limit: limit)
        }.value
    }

    func searchInFolder(_ keyword: String, root: URL, limit: Int? = 1000) async -> SearchResult {
        guard let access else { return SearchResult(hits: [], truncated: false) }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.search(keyword, in: [root], limit: limit)
        }.value
    }

    /// Chat files, newest first: Resource numeric-ID chat folders plus the
    /// wvim chat cache. Download caches are excluded (searchable via search).
    /// With an account scope active, only that account's wvim cache is listed.
    func chatFiles() async -> [FileEntry] {
        guard let access else { return [] }
        let service = FileService(access: access)
        let scope = accountScope
        return await Task.detached(priority: .userInitiated) {
            let chatCache = (try? service.chatAttachmentFiles(in: service.access.containerURL, accountHash: scope)) ?? []
            if scope != nil { return chatCache }
            let chatFolders = (try? service.chatFolderFiles(in: service.access.resourceURL)) ?? []
            return (chatFolders + chatCache).sorted { lhs, rhs in
                let left = lhs.modifiedAt ?? .distantPast
                let right = rhs.modifiedAt ?? .distantPast
                if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
                return left > right
            }
        }.value
    }

    /// Every file across Resource (root, chat folders, download caches) and
    /// the wvim chat cache, newest first. Used by the search "all files" view.
    func allFiles() async -> [FileEntry] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            let resource = (try? service.recursiveFiles(in: service.access.resourceURL)) ?? []
            let chat = (try? service.chatAttachmentFiles(in: service.access.containerURL)) ?? []
            return (resource + chat).sorted { lhs, rhs in
                let left = lhs.modifiedAt ?? .distantPast
                let right = rhs.modifiedAt ?? .distantPast
                if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
                return left > right
            }
        }.value
    }

    /// Process / mail attachments: top-level files directly under Resource.
    func resourceFiles() async -> [FileEntry] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            (try? service.rootResourceFiles(in: service.access.resourceURL)) ?? []
        }.value
    }

    // MARK: - Media

    static func isVideo(_ entry: FileEntry) -> Bool {
        FileService.videoExtensions.contains(entry.pathExtension.lowercased())
    }

    static func isImage(_ entry: FileEntry) -> Bool {
        FileService.imageExtensions.contains(entry.pathExtension.lowercased())
    }

    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    /// Images and videos anywhere in the app Documents tree (chat folders
    /// included), newest first. With an account scope active, only that
    /// account's cache folder is scanned.
    func allMedia() async -> (items: [FileEntry], truncated: Bool) {
        guard let access, let documentsURL else { return ([], false) }
        let service = FileService(access: access)
        let scope = accountScope
        let accountURL = scope.flatMap(accountCacheURL)
        do {
            return try await Task.detached(priority: .userInitiated) {
                if scope != nil {
                    guard let accountURL,
                          FileManager.default.fileExists(atPath: accountURL.path) else { return ([], false) }
                    return try service.media(in: accountURL)
                }
                return try service.media(in: documentsURL)
            }.value
        } catch {
            presentError(error)
            return ([], false)
        }
    }

    /// 最新图片媒体：整个相册（含视频）中修改时间最新的媒体，图片走交互预览、视频走系统预览。
    func previewLatestMedia() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.previewLatestMedia() }
            return
        }
        guard let access, let documentsURL else { showUnavailable(); return }
        let service = FileService(access: access)
        let scope = accountScope
        let accountURL = scope.flatMap(accountCacheURL)
        Task {
            do {
                guard let media = try await perform("正在定位最新媒体…", { () -> FileEntry? in
                    if scope != nil {
                        guard let accountURL,
                              FileManager.default.fileExists(atPath: accountURL.path) else { return nil }
                        return try service.latestMedia(in: accountURL)
                    }
                    return try service.latestMedia(in: documentsURL)
                }) else {
                    throw GTError.noImage
                }
                preview(media)
            } catch {
                presentError(error)
            }
        }
    }

    func imageThumbnail(for entry: FileEntry, maxPixel: CGFloat = 320) async -> UIImage? {
        let key = "\(entry.id)|\(entry.modifiedAt?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = Self.thumbnailCache.object(forKey: key) { return cached }
        guard let access else { return nil }
        let isVideo = Self.isVideo(entry)
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            _ = access.ensureAccess()
            if isVideo {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: entry.url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
                guard let frame = try? generator.copyCGImage(at: CMTime(seconds: 0.3, preferredTimescale: 600), actualTime: nil) else {
                    return nil
                }
                return UIImage(cgImage: frame)
            }
            guard let source = CGImageSourceCreateWithURL(entry.url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: thumbnail)
        }.value
        if let image { Self.thumbnailCache.setObject(image, forKey: key) }
        return image
    }

    func directoryStats(for url: URL) async -> DirectoryStats? {
        guard let access else { return nil }
        let service = FileService(access: access)
        return await Task.detached(priority: .utility) {
            service.directoryStats(url)
        }.value
    }

    // MARK: - Storage overview & export

    func storageOverview() async -> [StorageCategory] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.storageCategories(in: service.access.containerURL)
        }.value
    }

    func accountFolders() async -> [AccountFolder] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.accountFolders(in: service.access.containerURL)
        }.value
    }

    /// Account cache hashes only — cheap, no size scan.
    func accountHashes() async -> [String] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.accountHashes(in: service.access.containerURL)
        }.value
    }

    // MARK: - Account scope

    static func accountShortName(_ hash: String) -> String {
        hash.count > 10 ? "账户 \(hash.prefix(10))…" : "账户 \(hash)"
    }

    var accountScopeLabel: String {
        accountScope.map(Self.accountShortName) ?? "全部账户"
    }

    func setAccountScope(_ hash: String?) {
        let normalized = (hash?.isEmpty == false) ? hash : nil
        guard normalized != accountScope else { return }
        accountScope = normalized
        if let normalized {
            UserDefaults.standard.set(normalized, forKey: Self.accountScopeKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.accountScopeKey)
        }
        dataVersion += 1
    }

    /// Drops a persisted scope that no longer matches any existing account cache.
    /// Skipped while access is unresolved so a saved scope survives launch.
    func validateAccountScope(against hashes: [String]) {
        guard access != nil else { return }
        if let scope = accountScope, !hashes.contains(scope) {
            setAccountScope(nil)
        }
    }

    private func accountCacheURL(_ hash: String) -> URL? {
        documentsURL?
            .appendingPathComponent("WVIMCacheFolder", isDirectory: true)
            .appendingPathComponent(hash, isDirectory: true)
    }

    /// Deletes all IP-named download-cache folders. Caller must confirm first.
    func cleanDownloadCache() async -> (removedBytes: Int64, removedFolders: Int)? {
        guard let access else { showUnavailable(); return nil }
        let service = FileService(access: access)
        do {
            let result = try await perform("正在清理下载缓存…") {
                try service.cleanDownloadCache(in: service.access.containerURL)
            }
            dataVersion += 1
            alert = AlertPayload(
                title: "清理完成",
                message: "已清下载缓存，释放 \(Format.bytes(result.removedBytes))。"
            )
            return result
        } catch {
            presentError(error)
            return nil
        }
    }

    /// Clears the app's Library/Caches and tmp. Caller must confirm first.
    func cleanTempCaches() async -> (removedBytes: Int64, removedItems: Int)? {
        guard let access else { showUnavailable(); return nil }
        let service = FileService(access: access)
        do {
            let result = try await perform("正在清理临时缓存…") {
                try service.cleanTempCaches(in: service.access.containerURL)
            }
            dataVersion += 1
            alert = AlertPayload(
                title: "清理完成",
                message: "已清运行缓存，释放 \(Format.bytes(result.removedBytes))。"
            )
            return result
        } catch {
            presentError(error)
            return nil
        }
    }

    func exportFileList() {
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let url = try await perform("正在生成文件清单…") {
                    try service.exportChatFileList(in: service.access.containerURL)
                }
                cleanupShareStaging()
                shareStagingRoot = url.deletingLastPathComponent()
                share = SharePayload(urls: [url])
            } catch {
                presentError(error)
            }
        }
    }

    // MARK: - Quick share

    func shareLatestChat() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.shareLatestChat() }
            return
        }
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        let scope = accountScope
        Task {
            do {
                if let scope {
                    guard let wvimLatest = try await perform("正在定位最新聊天文件…", {
                        try service.latestChatFile(in: service.access.containerURL, accountHash: scope)
                    }) else {
                        throw GTError.chatFolderMissing
                    }
                    await stageAndShare([wvimLatest])
                    return
                }

                let (folderResult, wvimLatest) = try await perform("正在定位最新聊天文件…") {
                    let folderResult = try service.latestChatFolder(resourceURL: service.access.resourceURL)
                    let wvimLatest = try service.latestChatFile(in: service.access.containerURL)
                    return (folderResult, wvimLatest)
                }

                let resourceNewest = folderResult?.files.max(by: {
                    ($0.modifiedAt ?? .distantPast) < ($1.modifiedAt ?? .distantPast)
                })
                let wvimTime = wvimLatest?.modifiedAt ?? .distantPast
                let resourceTime = resourceNewest?.modifiedAt ?? .distantPast

                if wvimTime > resourceTime, let wvimLatest {
                    await stageAndShare([wvimLatest])
                } else if let folderResult {
                    guard !folderResult.files.isEmpty else { throw GTError.emptyChatFolder(folderResult.folder.name) }
                    if folderResult.files.count == 1 {
                        await stageAndShare(folderResult.files)
                    } else {
                        chatSelection = ChatSelectionPayload(folder: folderResult.folder, files: folderResult.files)
                    }
                } else if let wvimLatest {
                    await stageAndShare([wvimLatest])
                } else {
                    throw GTError.chatFolderMissing
                }
            } catch {
                presentError(error)
            }
        }
    }

    func shareLatestProcess() {
        guard isResolved else {
            waitForResolution { [weak self] in self?.shareLatestProcess() }
            return
        }
        guard let access, let resourceURL else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let found = try await perform("正在定位最新流程附件…") {
                    try service.latestProcessFile(resourceURL: resourceURL)
                }
                guard let found else { throw GTError.noProcessFile }
                await stageAndShare([found])
            } catch {
                presentError(error)
            }
        }
    }

    func share(_ entries: [FileEntry]) {
        guard !entries.isEmpty else { return }
        Task { await stageAndShare(entries) }
    }

    func shareChatFiles(_ files: [FileEntry]) {
        chatSelection = nil
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            await stageAndShare(files)
        }
    }

    private func stageAndShare(_ files: [FileEntry]) async {
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        do {
            let staged = try await perform("正在准备分享…") {
                try service.stageForSharing(files.map(\.url))
            }
            cleanupShareStaging()
            shareStagingRoot = staged.stagingDir
            share = SharePayload(urls: staged.items)
        } catch {
            presentError(error)
        }
    }

    func finishShare() {
        share = nil
        let root = shareStagingRoot
        shareStagingRoot = nil
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let root {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    // MARK: - Preview & info

    func preview(_ entry: FileEntry) {
        guard let access else { showUnavailable(); return }
        guard !entry.isDirectory else { return }
        let service = FileService(access: access)
        Task {
            do {
                let staged = try await perform("正在准备预览…") {
                    try service.stageForPreview(entry.url)
                }
                cleanupPreviewStaging()
                previewStagingRoot = staged.deletingLastPathComponent()
                if Self.isImage(entry) {
                    previewImage = PreviewImagePayload(url: staged, entry: entry)
                } else {
                    previewURL = staged
                }
            } catch {
                presentError(error)
            }
        }
    }

    func finishPreviewImage() {
        previewImage = nil
        let root = previewStagingRoot
        previewStagingRoot = nil
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let root {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    func fileInfo(for url: URL) async -> FileInfo? {
        guard let access else { return nil }
        let service = FileService(access: access)
        return await Task.detached(priority: .userInitiated) {
            service.info(for: url)
        }.value
    }

    func finishPreview() {
        previewURL = nil
        let root = previewStagingRoot
        previewStagingRoot = nil
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let root {
                try? FileManager.default.removeItem(at: root)
            }
        }
    }

    func showInfo(_ entry: FileEntry) {
        showInfo(forURL: entry.url)
    }

    func showInfo(forURL url: URL) {
        guard let access else { showUnavailable(); return }
        let service = FileService(access: access)
        Task {
            do {
                let info = try await perform("正在读取简介…") {
                    service.info(for: url)
                }
                self.info = InfoPayload(info: info)
            } catch {
                presentError(error)
            }
        }
    }

    // MARK: - File Tools

    func refreshInfo(forURL url: URL) async -> FileInfo? {
        guard let access else { return nil }
        let service = FileService(access: access)
        return try? await perform("正在读取简介…") { service.info(for: url) }
    }

    func setLocked(_ url: URL, locked: Bool) async -> FileInfo? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await perform(locked ? "正在锁定…" : "正在解锁…") {
                try service.setLocked(url, locked: locked)
                return service.info(for: url)
            }
        } catch {
            presentError(error)
            return nil
        }
    }

    func diskUsage(at url: URL) async -> [DiskUsageSlice]? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await perform("正在统计磁盘占用…") { try service.diskUsage(in: url) }
        } catch {
            presentError(error)
            return nil
        }
    }

    func largestFiles(in url: URL, limit: Int = 100) async -> [FileEntry]? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await perform("正在查找大文件…") { try service.largestFiles(in: url, limit: limit) }
        } catch {
            presentError(error)
            return nil
        }
    }

    func readInspectionData(for entry: FileEntry, maxBytes: Int) async -> (data: Data, truncated: Bool)? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await perform("正在读取文件…") { try service.readData(entry.url, maxBytes: maxBytes) }
        } catch {
            presentError(error)
            return nil
        }
    }

    func stageForInspection(_ entry: FileEntry) async -> URL? {
        guard let access else { return nil }
        let service = FileService(access: access)
        do {
            return try await perform("正在准备查看…") { try service.stageForInspection(entry.url) }
        } catch {
            presentError(error)
            return nil
        }
    }

    // MARK: - Mutations

    func delete(_ entry: FileEntry, permanently: Bool = false) async -> Bool {
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        let relative = Format.relativePath(entry.url, from: documentsURL)
        let store = backups
        do {
            try await perform(permanently ? "正在永久删除…" : "正在移到最近删除…") {
                if permanently {
                    try service.delete(entry.url)
                } else {
                    access.open()
                    access.grantAccess(to: entry.url.deletingLastPathComponent())
                    _ = try store.backup(url: entry.url, originalRelativePath: relative, reason: .deleted, name: entry.name, originalPath: entry.url.path)
                }
            }
            favorites.remove(relativePath: relative)
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func createFolder(in directory: URL) async -> Bool {
        guard let access else { return false }
        let service = FileService(access: access)
        do {
            _ = try await perform("正在新建文件夹…") {
                try service.createFolder(in: directory)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func createFile(in directory: URL, name: String) async -> Bool {
        guard let access else { return false }
        let service = FileService(access: access)
        do {
            _ = try await perform("正在新建文件…") {
                try service.createFile(in: directory, name: name)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func rename(_ entry: FileEntry, to newName: String) async -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            alert = AlertPayload(title: "名称无效", message: "名称不能为空或含 / :。")
            return false
        }
        guard trimmed != entry.name else { return true }
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        do {
            let newURL = try await perform("正在重命名…") {
                try service.rename(entry.url, to: trimmed)
            }
            if let newEntry = try? FileEntry(url: newURL) {
                favorites.rename(
                    from: Format.relativePath(entry.url, from: documentsURL),
                    to: Format.relativePath(newEntry.url, from: documentsURL),
                    name: newEntry.name
                )
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func duplicate(_ entry: FileEntry) async -> Bool {
        guard let access else { return false }
        let service = FileService(access: access)
        do {
            try await perform("正在创建副本…") {
                try service.duplicate(entry.url)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func setFileClipboard(paths: [String], mode: FileClipboard.Mode) {
        guard !paths.isEmpty else {
            fileClipboard = nil
            return
        }
        fileClipboard = FileClipboard(mode: mode, paths: paths)
    }

    func clearFileClipboard() {
        fileClipboard = nil
    }

    /// 目标目录中与待操作文件夹同名的文件夹名（用于询问合并或保留两者）。
    func folderCollisions(_ entries: [FileEntry], in directory: URL) -> [String] {
        guard let access else { return [] }
        let service = FileService(access: access)
        return service.folderCollisionNames(for: entries.map(\.url), in: directory)
    }

    private func backupHandlers(access: FileAccess, documentsURL: URL, store: BackupStore)
        -> (FileService.BackupHandler, FileService.RestoreHandler, FileService.DiscardHandler) {
        let backup: FileService.BackupHandler = { target in
            access.open()
            access.grantAccess(to: target.deletingLastPathComponent())
            let relative = Format.relativePath(target, from: documentsURL)
            return try store.backup(url: target, originalRelativePath: relative, reason: .replaced, name: target.lastPathComponent, originalPath: target.path)
        }
        let restore: FileService.RestoreHandler = { record, target in
            try store.restoreExact(record, to: target)
        }
        let discard: FileService.DiscardHandler = { ids in
            try store.discard(ids)
        }
        return (backup, restore, discard)
    }

    func copy(_ entry: FileEntry, to directory: URL, mergeFolders: Bool = false) async -> Bool {
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        let (backup, restore, discard) = backupHandlers(access: access, documentsURL: documentsURL, store: backups)
        do {
            try await perform("正在复制…") {
                try service.copy(entry.url, to: directory, mergeFolders: mergeFolders,
                                 backup: backup, restore: restore, discard: discard)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func move(_ entry: FileEntry, to directory: URL, mergeFolders: Bool = false) async -> Bool {
        guard let access, let documentsURL else { return false }
        let service = FileService(access: access)
        let (backup, restore, discard) = backupHandlers(access: access, documentsURL: documentsURL, store: backups)
        do {
            let destination = try await perform("正在移动…") {
                try service.move(entry.url, to: directory, mergeFolders: mergeFolders,
                                 backup: backup, restore: restore, discard: discard)
            }
            favorites.rename(
                from: Format.relativePath(entry.url, from: documentsURL),
                to: Format.relativePath(destination, from: documentsURL),
                name: destination.lastPathComponent
            )
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func copy(_ entries: [FileEntry], to directory: URL, mergeFolders: Bool = false) async -> BatchTransferResult? {
        guard let access, let documentsURL, !entries.isEmpty else { return nil }
        let service = FileService(access: access)
        let (backup, restore, discard) = backupHandlers(access: access, documentsURL: documentsURL, store: backups)
        do {
            let result = try await perform("正在复制…") {
                service.copyItems(entries.map(\.url), to: directory, mergeFolders: mergeFolders,
                                  backup: backup, restore: restore, discard: discard)
            }
            dataVersion += 1
            return result
        } catch {
            presentError(error)
            return nil
        }
    }

    func move(_ entries: [FileEntry], to directory: URL, mergeFolders: Bool = false) async -> BatchTransferResult? {
        guard let access, let documentsURL, !entries.isEmpty else { return nil }
        let service = FileService(access: access)
        let (backup, restore, discard) = backupHandlers(access: access, documentsURL: documentsURL, store: backups)
        do {
            let result = try await perform("正在移动…") {
                service.moveItems(entries.map(\.url), to: directory, mergeFolders: mergeFolders,
                                  backup: backup, restore: restore, discard: discard)
            }
            for (source, destination) in result.destinations {
                let oldURL = URL(fileURLWithPath: source)
                let newURL = URL(fileURLWithPath: destination)
                favorites.rename(
                    from: Format.relativePath(oldURL, from: documentsURL),
                    to: Format.relativePath(newURL, from: documentsURL),
                    name: newURL.lastPathComponent
                )
            }
            dataVersion += 1
            return result
        } catch {
            presentError(error)
            return nil
        }
    }

    func delete(_ entries: [FileEntry], permanently: Bool = false) async -> BatchTransferResult? {
        guard let access, let documentsURL, !entries.isEmpty else { return nil }
        let service = FileService(access: access)
        let store = backups
        do {
            let result = try await perform(permanently ? "正在永久删除…" : "正在移到最近删除…") {
                var result = BatchTransferResult()
                for entry in entries {
                    guard FileManager.default.fileExists(atPath: entry.url.path) else {
                        result.skipped.append(entry.name)
                        continue
                    }
                    do {
                        if permanently {
                            try service.delete(entry.url)
                        } else {
                            access.open()
                            access.grantAccess(to: entry.url.deletingLastPathComponent())
                            let relative = Format.relativePath(entry.url, from: documentsURL)
                            _ = try store.backup(url: entry.url, originalRelativePath: relative, reason: .deleted, name: entry.name, originalPath: entry.url.path)
                        }
                        result.succeeded += 1
                        result.deletedPaths.append(entry.url.path)
                    } catch {
                        result.failed.append(entry.name)
                    }
                }
                return result
            }
            for path in result.deletedPaths {
                favorites.remove(relativePath: Format.relativePath(URL(fileURLWithPath: path), from: documentsURL))
            }
            dataVersion += 1
            return result
        } catch {
            presentError(error)
            return nil
        }
    }

    // MARK: - Recently Deleted / Backups

    func restoreBackup(_ record: BackupRecord) async -> Bool {
        guard let documentsURL else { return false }
        if let originalPath = record.originalPath, !originalPath.isEmpty, let access {
            access.open()
            access.grantAccess(to: URL(fileURLWithPath: originalPath).deletingLastPathComponent())
        } else if let access {
            access.open()
            access.grantAccess(to: documentsURL)
        }
        let store = backups
        do {
            _ = try await perform("正在恢复…") {
                try store.restore(record, into: documentsURL)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func permanentlyDeleteBackup(_ record: BackupRecord) async -> Bool {
        let store = backups
        do {
            try await perform("正在永久删除…") {
                try store.permanentlyDelete([record.id])
            }
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func clearBackups() async -> Bool {
        let store = backups
        do {
            try await perform("正在清空…") {
                try store.clearAll()
            }
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func extractZip(_ entry: FileEntry) async -> Bool {
        guard let access else { return false }
        let service = FileService(access: access)
        do {
            try await perform("正在解压…") {
                try service.extractZip(entry.url)
            }
            dataVersion += 1
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    // MARK: - Favorites

    func isFavorite(_ entry: FileEntry) -> Bool {
        guard let documentsURL else { return false }
        return favorites.contains(relativePath: Format.relativePath(entry.url, from: documentsURL))
    }

    func toggleFavorite(_ entry: FileEntry) {
        guard let documentsURL else { return }
        let relative = Format.relativePath(entry.url, from: documentsURL)
        if favorites.contains(relativePath: relative) {
            favorites.remove(relativePath: relative)
        } else {
            favorites.add(FavoriteItem(relativePath: relative, name: entry.name, isDirectory: entry.isDirectory, addedAt: Date()))
        }
    }

    func favoriteURL(_ item: FavoriteItem) -> URL? {
        guard let access, let documentsURL else { return nil }
        let url = documentsURL.appendingPathComponent(item.relativePath)
        guard access.ensureAccess() else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func favoriteEntry(_ item: FavoriteItem) -> FileEntry? {
        guard let access, let url = favoriteURL(item) else { return nil }
        return access.ensureAccess() ? (try? FileEntry(url: url)) : nil
    }

    // MARK: - Helpers

    func presentError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert = AlertPayload(title: "操作失败", message: message)
    }

    private func showUnavailable() {
        alert = AlertPayload(
            title: "无法访问广铁通文件",
            message: SandboxEscape.shared().statusDescription
        )
    }

    private func waitForResolution(_ retry: @escaping () -> Void) {
        Task {
            for _ in 0..<40 {
                if isResolved { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            retry()
        }
    }

    private func perform<T: Sendable>(_ text: String, _ operation: @escaping @Sendable () throws -> T) async throws -> T {
        isBusy = true
        busyText = text
        defer { isBusy = false }
        return try await Task.detached(priority: .userInitiated) {
            try operation()
        }.value
    }

    private func cleanupShareStaging() {
        if let shareStagingRoot {
            try? FileManager.default.removeItem(at: shareStagingRoot)
            self.shareStagingRoot = nil
        }
    }

    private func cleanupPreviewStaging() {
        if let previewStagingRoot {
            try? FileManager.default.removeItem(at: previewStagingRoot)
            self.previewStagingRoot = nil
        }
    }

    private static func clearAllStaging() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("GTShare", isDirectory: true))
    }

    #if DEBUG
    private static func demoRoot() -> URL? {
        if let path = ProcessInfo.processInfo.environment["GT_DEMO_ROOT"] {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return Bundle.main.url(forResource: "DemoContainer", withExtension: nil)
    }
    #endif
    #if DEBUG
    /// 调试自测：强制生成 ZIP64 并立即解压校验。
    func debugZipSelfTest() async {
        do {
            try await perform("ZIP64 自测…") {
                let fm = FileManager.default
                let tmp = fm.temporaryDirectory.appendingPathComponent("gtgo-zip64-\(UUID().uuidString)", isDirectory: true)
                let source = tmp.appendingPathComponent("Zip64Sample", isDirectory: true)
                try fm.createDirectory(at: source, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: tmp) }
                try Data("hello zip64".utf8).write(to: source.appendingPathComponent("hello.txt"))
                let archive = tmp.appendingPathComponent("test.zip")
                try ZipWriter.zip(directory: source, to: archive, forceZIP64: true)
                let data = try Data(contentsOf: archive)
                let entries = try ZipReader.entries(in: data)
                let out = tmp.appendingPathComponent("out", isDirectory: true)
                try fm.createDirectory(at: out, withIntermediateDirectories: true)
                try ZipReader.extract(data: data, entries: entries, to: out)
                let restored = try String(contentsOf: out.appendingPathComponent("Zip64Sample/hello.txt"), encoding: .utf8)
                NSLog("[GT_ZIP64] entries=%d match=%@", entries.count, restored == "hello zip64" ? "YES" : "NO")
            }
        } catch {
            NSLog("[GT_ZIP64] error %@", error.localizedDescription)
        }
    }
    #endif

}