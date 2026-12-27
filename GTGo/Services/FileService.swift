import Foundation
import Darwin
import CryptoKit
import UniformTypeIdentifiers

struct FileService: Sendable {
    typealias BackupHandler = (URL) throws -> BackupRecord
    typealias RestoreHandler = (BackupRecord, URL) throws -> Void
    typealias DiscardHandler = (Set<UUID>) throws -> Void

    let access: FileAccess

    private var fileManager: FileManager { FileManager.default }

    func list(_ directory: URL) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        access.grantAccess(to: directory)
        if AppContainerIndex.isContainerParent(directory.path) {
            AppContainerIndex.shared.ensurePrepared()
        }
        do {
            let urls = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                options: []
            )
            let entries = urls.compactMap { try? FileEntry(url: $0) }
            return enrichContainerEntries(entries, in: directory)
        } catch {
            if let fallback = containerDirectoryListing(directory) {
                return enrichContainerEntries(fallback, in: directory)
            }
            throw error
        }
    }

    private func enrichContainerEntries(_ entries: [FileEntry], in directory: URL) -> [FileEntry] {
        guard AppContainerIndex.isContainerParent(directory.path) else { return entries }
        let index = AppContainerIndex.shared
        return entries.map { entry in
            guard let meta = index.resolveMetadata(forContainerPath: entry.url.path) else { return entry }
            var updated = entry
            updated.displayName = meta.displayName
            updated.containerIdentifier = meta.identifier
            updated.appBundleIdentifier = meta.bundleIdentifier
            updated.appIconPath = meta.iconPath
            updated.containerSizeBytes = meta.usageBytes
            return updated
        }
    }

    private func normalizedDirectoryPath(_ path: String) -> String {
        var normalized = (path as NSString).standardizingPath
        if normalized.hasPrefix("/var/") {
            normalized = "/private" + normalized
        }
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    private func containerDirectoryListing(_ directory: URL) -> [FileEntry]? {
        let normalized = normalizedDirectoryPath(directory.path)
        let parents: Set<String> = [
            "/private/var/mobile/Containers/Data/Application",
            "/private/var/mobile/Containers/Data/PluginKitPlugin",
            "/private/var/mobile/Containers/Data/InternalDaemon",
            "/private/var/mobile/Containers/Shared/AppGroup"
        ]
        guard parents.contains(normalized) else { return nil }
        var paths = Set<String>()
        if let names = wq_list(directory.path, nil) {
            for name in names where !name.isEmpty {
                paths.insert(normalized + "/" + name)
            }
        }
        if let listed = wq_hotdog_list_dir(normalized) {
            paths.formUnion(listed)
        }
        if normalized == "/private/var/mobile/Containers/Shared/AppGroup" {
            if !wq_display_names_loaded() { wq_load_display_names() }
            for path in wq_ls_group_folders().keys {
                paths.insert(normalizedDirectoryPath(path))
            }
            for path in (wq_ls_container_paths(nil) ?? []) {
                let p = normalizedDirectoryPath(path)
                if (p as NSString).deletingLastPathComponent == normalized {
                    paths.insert(p)
                }
            }
        }
        let children = paths.compactMap { raw -> String? in
            let p = normalizedDirectoryPath(raw)
            guard p != normalized, (p as NSString).deletingLastPathComponent == normalized else { return nil }
            return p
        }.sorted()
        guard !children.isEmpty else { return nil }
        let sandbox = SandboxEscape.shared()
        return children.map { path in
            _ = sandbox.grantAccess(path)
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if let entry = try? FileEntry(url: url) { return entry }
            return FileEntry(limitedDirectoryURL: url)
        }
    }

    func latestChatFolder(resourceURL: URL) throws -> (folder: FileEntry, files: [FileEntry])? {
        guard fileManager.fileExists(atPath: resourceURL.path) else { throw GTError.resourceMissing }
        let items = try list(resourceURL)
        let numeric = items.filter { $0.isDirectory && GuangtieAccess.isNumericChatFolder($0.name) }
        let candidates: [FileEntry]
        if numeric.isEmpty {
            candidates = items.filter {
                $0.isDirectory
                    && !GuangtieAccess.isIPNamedFolder($0.name)
                    && !$0.name.hasPrefix(".")
                    && $0.name != "backgroudTask"
            }
        } else {
            candidates = numeric
        }
        guard let folder = candidates.max(by: { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left < right
        }) else {
            return nil
        }
        let files = try list(folder.url).filter { !$0.isDirectory }
        return (folder, files)
    }

    /// Files inside Resource numeric-ID "chat folders", newest first.
    /// These are the same folders `latestChatFolder` treats as chat sources.
    func chatFolderFiles(in resourceURL: URL, limit: Int = 2000) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        guard fileManager.fileExists(atPath: resourceURL.path) else { return [] }
        let items = try list(resourceURL)
        let numeric = items.filter { $0.isDirectory && GuangtieAccess.isNumericChatFolder($0.name) }

        var files: [FileEntry] = []
        for folder in numeric {
            let contents = (try? fileManager.contentsOfDirectory(
                at: folder.url,
                includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                options: [.skipsHiddenFiles]
            )) ?? []
            for fileURL in contents {
                guard let entry = try? FileEntry(url: fileURL), !entry.isDirectory else { continue }
                files.append(entry)
                if files.count >= limit { break }
            }
            if files.count >= limit { break }
        }
        files.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
        return files
    }

    /// Top-level files directly under Resource (process / mail attachments),
    /// newest first. Subfolders (chat folders, download caches) are excluded.
    func rootResourceFiles(in resourceURL: URL) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        guard fileManager.fileExists(atPath: resourceURL.path) else { return [] }
        let files = try list(resourceURL).filter { !$0.isDirectory }
        return files.sorted { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
    }

    func latestProcessFile(resourceURL: URL) throws -> FileEntry? {
        guard fileManager.fileExists(atPath: resourceURL.path) else { throw GTError.resourceMissing }
        let items = try list(resourceURL)
        let files = items.filter { !$0.isDirectory && $0.name != ".DS_Store" }
        return files.max(by: { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left < right
        })
    }

    // MARK: - Comprehensive file collection

    /// Recursively collect all non-directory files under a root directory,
    /// newest first, capped at `limit`. Database artifacts (`DB/` folders,
    /// `*.sqlite*` files) are skipped.
    func recursiveFiles(in root: URL, limit: Int = 3000) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: [.skipsPackageDescendants, .skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var files: [FileEntry] = []
        while let item = enumerator.nextObject() as? URL {
            let path = item.path
            if path.contains("/DB/") { continue }
            if path.hasSuffix(".sqlite") || path.hasSuffix(".sqlite-shm") || path.hasSuffix(".sqlite-wal") { continue }
            guard let entry = try? FileEntry(url: item), !entry.isDirectory else { continue }
            files.append(entry)
            if files.count >= limit { break }
        }
        files.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
        return files
    }

    /// Collect chat attachment files from `wvim_chatAudioAndOtherFiles`
    /// directories, newest first. When `accountHash` is set, only that
    /// account's cache is scanned.
    func chatAttachmentFiles(in containerURL: URL, accountHash: String? = nil, limit: Int = 2000) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        let wvimRoot = containerURL.appendingPathComponent("Documents/WVIMCacheFolder", isDirectory: true)
        guard fileManager.fileExists(atPath: wvimRoot.path) else { return [] }

        var accountDirs: [URL]
        if let accountHash {
            let dir = wvimRoot.appendingPathComponent(accountHash, isDirectory: true)
            guard fileManager.fileExists(atPath: dir.path) else { return [] }
            accountDirs = [dir]
        } else {
            accountDirs = (try? fileManager.contentsOfDirectory(
                at: wvimRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }

        var files: [FileEntry] = []
        for accountDir in accountDirs {
            let audioDir = accountDir.appendingPathComponent("wvim_chatAudioAndOtherFiles", isDirectory: true)
            guard fileManager.fileExists(atPath: audioDir.path) else { continue }
            let subDirs = (try? fileManager.contentsOfDirectory(
                at: audioDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for subDir in subDirs {
                guard (try? subDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let contents = (try? fileManager.contentsOfDirectory(
                    at: subDir,
                    includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                    options: [.skipsHiddenFiles]
                )) ?? []
                for fileURL in contents {
                    guard let entry = try? FileEntry(url: fileURL), !entry.isDirectory else { continue }
                    files.append(entry)
                    if files.count >= limit { break }
                }
                if files.count >= limit { break }
            }
            if files.count >= limit { break }
        }
        files.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
        return files
    }

    /// Newest single file from wvim_chatAudioAndOtherFiles.
    /// When `accountHash` is set, only that account's cache is checked.
    func latestChatFile(in containerURL: URL, accountHash: String? = nil) throws -> FileEntry? {
        access.open()
        defer { access.close() }

        var best: FileEntry?
        let wvimRoot = containerURL.appendingPathComponent("Documents/WVIMCacheFolder", isDirectory: true)
        guard fileManager.fileExists(atPath: wvimRoot.path) else { return nil }
        var accountDirs: [URL]
        if let accountHash {
            let dir = wvimRoot.appendingPathComponent(accountHash, isDirectory: true)
            guard fileManager.fileExists(atPath: dir.path) else { return nil }
            accountDirs = [dir]
        } else {
            accountDirs = (try? fileManager.contentsOfDirectory(
                at: wvimRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }
        for accountDir in accountDirs {
            let audioDir = accountDir.appendingPathComponent("wvim_chatAudioAndOtherFiles", isDirectory: true)
            guard fileManager.fileExists(atPath: audioDir.path) else { continue }
            let subDirs = (try? fileManager.contentsOfDirectory(
                at: audioDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for subDir in subDirs {
                guard (try? subDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let contents = (try? fileManager.contentsOfDirectory(
                    at: subDir,
                    includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                    options: [.skipsHiddenFiles]
                )) ?? []
                for fileURL in contents {
                    guard let entry = try? FileEntry(url: fileURL), !entry.isDirectory else { continue }
                    let t = entry.modifiedAt ?? .distantPast
                    let bestT = best?.modifiedAt ?? .distantPast
                    if t > bestT { best = entry }
                }
            }
        }
        return best
    }

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff",
    ]

    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp", "avi", "mkv", "webm",
    ]

    /// Every image under the given root (usually the app Documents folder),
    /// newest first. See `scanMedia(in:extensions:limit:scanCap:)` for the
    /// shared cap and dedupe behavior.
    func images(in root: URL, limit: Int = 3000, scanCap: Int = 20000) throws -> (items: [FileEntry], truncated: Bool) {
        try scanMedia(in: root, extensions: Self.imageExtensions, limit: limit, scanCap: scanCap)
    }

    /// Every image and video under the given root, newest first.
    func media(in root: URL, limit: Int = 3000, scanCap: Int = 20000) throws -> (items: [FileEntry], truncated: Bool) {
        try scanMedia(in: root, extensions: Self.imageExtensions.union(Self.videoExtensions), limit: limit, scanCap: scanCap)
    }

    /// Work is capped at `scanCap` candidates; at most `limit` items are
    /// returned, `truncated` reports that either cap was hit.
    ///
    /// Deduplication: inside `wvim_ChatImages/<id>/`, `big/`, `default/`,
    /// `small/` variants are skipped when the same-named file exists under
    /// `original/`; a variant is kept when no original was downloaded.
    /// Avatar caches (`wvim_HeadImages/`) are excluded entirely.
    private func scanMedia(in root: URL, extensions: Set<String>, limit: Int, scanCap: Int) throws -> (items: [FileEntry], truncated: Bool) {
        access.open()
        defer { access.close() }
        guard fileManager.fileExists(atPath: root.path) else { throw GTError.resourceMissing }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: [.skipsPackageDescendants, .skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return ([], false) }

        var media: [FileEntry] = []
        var truncated = false
        while let item = enumerator.nextObject() as? URL {
            guard extensions.contains(item.pathExtension.lowercased()) else { continue }

            let path = item.path
            if path.contains("/wvim_HeadImages/") { continue }

            if path.contains("/wvim_ChatImages/") {
                let variantDir = item.deletingLastPathComponent()
                let variant = variantDir.lastPathComponent
                if variant == "big" || variant == "default" || variant == "small" {
                    let original = variantDir.deletingLastPathComponent()
                        .appendingPathComponent("original", isDirectory: true)
                        .appendingPathComponent(item.lastPathComponent, isDirectory: false)
                    if fileManager.fileExists(atPath: original.path) { continue }
                }
            }

            guard let entry = try? FileEntry(url: item), !entry.isDirectory else { continue }
            media.append(entry)
            if media.count >= scanCap {
                truncated = true
                break
            }
        }
        media.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }
        if media.count > limit {
            media = Array(media.prefix(limit))
            truncated = true
        }
        return (media, truncated)
    }

    /// 整个相册（图片 + 视频）中修改时间最新的媒体。
    func latestMedia(in root: URL) throws -> FileEntry? {
        try media(in: root, limit: 1).items.first
    }

    // MARK: - Storage overview

    /// Category-level storage usage across the container.
    func storageCategories(in containerURL: URL) -> [StorageCategory] {
        access.open()
        defer { access.close() }

        let documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)
        let wvimRoot = documentsURL.appendingPathComponent("WVIMCacheFolder", isDirectory: true)
        let resourceURL = documentsURL.appendingPathComponent("Resource", isDirectory: true)
        let libraryCaches = containerURL.appendingPathComponent("Library/Caches", isDirectory: true)

        var chatImageDirs: [URL] = []
        var chatFileDirs: [URL] = []
        let wvimChildren = (try? fileManager.contentsOfDirectory(
            at: wvimRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in wvimChildren {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let name = child.lastPathComponent
            if name == "wvim_ChatImages" {
                chatImageDirs.append(child)
                continue
            }
            guard name != "imsdk_data" else { continue }
            let images = child.appendingPathComponent("wvim_ChatImages", isDirectory: true)
            if fileManager.fileExists(atPath: images.path) { chatImageDirs.append(images) }
            let files = child.appendingPathComponent("wvim_chatAudioAndOtherFiles", isDirectory: true)
            if fileManager.fileExists(atPath: files.path) { chatFileDirs.append(files) }
        }

        var categories: [StorageCategory] = []
        categories.append(accumulateCategory(
            id: "chatImages", name: "聊天图片", symbol: "photo.on.rectangle.angled",
            dirs: chatImageDirs
        ))
        categories.append(accumulateCategory(
            id: "chatFiles", name: "聊天文件", symbol: "doc.text",
            dirs: chatFileDirs
        ))

        // 下载缓存：Resource 下 <IP>_<orgId> 账户目录，即「清理下载缓存」会删除的内容。
        var downloadDirs: [URL] = []
        let resourceChildren = (try? fileManager.contentsOfDirectory(
            at: resourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in resourceChildren {
            guard GuangtieAccess.isIPNamedFolder(child.lastPathComponent),
                  (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            downloadDirs.append(child)
        }
        categories.append(accumulateCategory(
            id: "downloadCache", name: "下载缓存", symbol: "arrow.down.circle",
            dirs: downloadDirs
        ))

        categories.append(measureCategory(
            id: "resource", name: "附件资源", symbol: "tray.full", url: resourceURL
        ))
        categories.append(accumulateCategory(
            id: "caches", name: "应用缓存", symbol: "internaldrive",
            dirs: [libraryCaches, containerURL.appendingPathComponent("tmp", isDirectory: true)]
        ))
        return categories.filter { $0.bytes > 0 || $0.itemCount > 0 }
    }

    /// Account hash folders under WVIMCacheFolder, largest first.
    /// Cheap list of account cache folder hashes (no size scan).
    /// Excludes `imsdk_data` and the legacy root-level `wvim_*` cache dirs.
    func accountHashes(in containerURL: URL) -> [String] {
        access.open()
        defer { access.close() }
        let wvimRoot = containerURL.appendingPathComponent("Documents/WVIMCacheFolder", isDirectory: true)
        guard fileManager.fileExists(atPath: wvimRoot.path) else { return [] }
        let children = (try? fileManager.contentsOfDirectory(
            at: wvimRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var hashes: [String] = []
        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let name = child.lastPathComponent
            guard name != "imsdk_data", !name.hasPrefix("wvim_") else { continue }
            hashes.append(name)
        }
        return hashes.sorted()
    }

    func accountFolders(in containerURL: URL) -> [AccountFolder] {
        access.open()
        defer { access.close() }
        let wvimRoot = containerURL.appendingPathComponent("Documents/WVIMCacheFolder", isDirectory: true)
        guard fileManager.fileExists(atPath: wvimRoot.path) else { return [] }
        let children = (try? fileManager.contentsOfDirectory(
            at: wvimRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var folders: [AccountFolder] = []
        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let name = child.lastPathComponent
            guard name != "imsdk_data", !name.hasPrefix("wvim_") else { continue }
            let stats = directoryStats(child, maxItems: 30000)
            folders.append(AccountFolder(
                id: name,
                hash: name,
                url: child,
                bytes: stats.bytes,
                itemCount: stats.itemCount
            ))
        }
        return folders.sorted { $0.bytes > $1.bytes }
    }

    /// Remove all IP-named download-cache folders under Resource.
    func cleanDownloadCache(in containerURL: URL) throws -> (removedBytes: Int64, removedFolders: Int) {
        access.open()
        defer { access.close() }
        let resourceURL = containerURL.appendingPathComponent("Documents/Resource", isDirectory: true)
        guard fileManager.fileExists(atPath: resourceURL.path) else { throw GTError.resourceMissing }
        let children = try fileManager.contentsOfDirectory(
            at: resourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        var removedBytes: Int64 = 0
        var removedFolders = 0
        for child in children {
            guard GuangtieAccess.isIPNamedFolder(child.lastPathComponent) else { continue }
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let stats = directoryStats(child, maxItems: 20000)
            try fileManager.removeItem(at: child)
            removedBytes += stats.bytes
            removedFolders += 1
        }
        return (removedBytes, removedFolders)
    }

    /// Clear the app's runtime caches (`Library/Caches`) and temp files (`tmp`).
    /// Contents are removed, the directories themselves are kept.
    func cleanTempCaches(in containerURL: URL) throws -> (removedBytes: Int64, removedItems: Int) {
        access.open()
        defer { access.close() }
        var removedBytes: Int64 = 0
        var removedItems = 0
        for rel in ["Library/Caches", "tmp"] {
            let dir = containerURL.appendingPathComponent(rel, isDirectory: true)
            guard fileManager.fileExists(atPath: dir.path) else { continue }
            let stats = directoryStats(dir, maxItems: 20000)
            let children = (try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []
            for child in children {
                try? fileManager.removeItem(at: child)
            }
            removedBytes += stats.bytes
            removedItems += stats.itemCount
        }
        return (removedBytes, removedItems)
    }

    /// Generate a UTF-8 CSV list of all chat files (images, audio/files, resource attachments).
    func exportChatFileList(in containerURL: URL) throws -> URL {
        access.open()
        defer { access.close() }
        let documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)

        struct Row {
            let kind: String
            let name: String
            let bytes: Int64
            let modifiedAt: Date?
            let relativePath: String
        }

        var rows: [Row] = []
        let formatter = ISO8601DateFormatter()

        // 1. Chat images (original variants only)
        let wvimRoot = documentsURL.appendingPathComponent("WVIMCacheFolder", isDirectory: true)
        var chatImageDirs: [URL] = []
        let rootChatImages = wvimRoot.appendingPathComponent("wvim_ChatImages", isDirectory: true)
        if fileManager.fileExists(atPath: rootChatImages.path) { chatImageDirs.append(rootChatImages) }
        let wvimChildren = (try? fileManager.contentsOfDirectory(
            at: wvimRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in wvimChildren {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard child.lastPathComponent != "imsdk_data" else { continue }
            let images = child.appendingPathComponent("wvim_ChatImages", isDirectory: true)
            if fileManager.fileExists(atPath: images.path) { chatImageDirs.append(images) }
        }
        for chatImagesDir in chatImageDirs {
            let idDirs = (try? fileManager.contentsOfDirectory(
                at: chatImagesDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for idDir in idDirs {
                let originalDir = idDir.appendingPathComponent("original", isDirectory: true)
                let contents = (try? fileManager.contentsOfDirectory(
                    at: originalDir,
                    includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                    options: [.skipsHiddenFiles]
                )) ?? []
                for fileURL in contents {
                    guard Self.imageExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
                    guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey]),
                          values.isDirectory != true else { continue }
                    rows.append(Row(
                        kind: "聊天图片",
                        name: fileURL.lastPathComponent,
                        bytes: values.gtAllocatedBytes ?? 0,
                        modifiedAt: values.contentModificationDate,
                        relativePath: Format.relativePath(fileURL, from: documentsURL)
                    ))
                }
            }
        }

        // 2. Chat files (audio and other files)
        for child in wvimChildren {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard child.lastPathComponent != "imsdk_data" else { continue }
            let audioDir = child.appendingPathComponent("wvim_chatAudioAndOtherFiles", isDirectory: true)
            guard fileManager.fileExists(atPath: audioDir.path) else { continue }
            let subDirs = (try? fileManager.contentsOfDirectory(
                at: audioDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for subDir in subDirs {
                guard (try? subDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let contents = (try? fileManager.contentsOfDirectory(
                    at: subDir,
                    includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                    options: [.skipsHiddenFiles]
                )) ?? []
                for fileURL in contents {
                    guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey]),
                          values.isDirectory != true else { continue }
                    rows.append(Row(
                        kind: "聊天文件",
                        name: fileURL.lastPathComponent,
                        bytes: values.gtAllocatedBytes ?? 0,
                        modifiedAt: values.contentModificationDate,
                        relativePath: Format.relativePath(fileURL, from: documentsURL)
                    ))
                }
            }
        }

        // 3. Resource attachments (recursive, DB artifacts skipped)
        let resourceURL = documentsURL.appendingPathComponent("Resource", isDirectory: true)
        if let enumerator = fileManager.enumerator(
            at: resourceURL,
            includingPropertiesForKeys: Array(FileEntry.resourceKeys),
            options: [.skipsPackageDescendants, .skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) {
            while let item = enumerator.nextObject() as? URL {
                let path = item.path
                if path.contains("/DB/") { continue }
                if path.hasSuffix(".sqlite") || path.hasSuffix(".sqlite-shm") || path.hasSuffix(".sqlite-wal") { continue }
                guard let values = try? item.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey]),
                      values.isDirectory != true else { continue }
                rows.append(Row(
                    kind: "附件",
                    name: item.lastPathComponent,
                    bytes: values.gtAllocatedBytes ?? 0,
                    modifiedAt: values.contentModificationDate,
                    relativePath: Format.relativePath(item, from: documentsURL)
                ))
            }
        }

        rows.sort { lhs, rhs in
            let left = lhs.modifiedAt ?? .distantPast
            let right = rhs.modifiedAt ?? .distantPast
            if left == right { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return left > right
        }

        var csv = "\u{FEFF}类型,文件名,大小(字节),修改时间,相对路径\n"
        for row in rows {
            let date = row.modifiedAt.map { formatter.string(from: $0) } ?? ""
            csv += "\(csvEscape(row.kind)),\(csvEscape(row.name)),\(row.bytes),\(date),\(csvEscape(row.relativePath))\n"
        }

        let stagingDir = try makeStagingDirectory(prefix: "Export")
        let csvURL = stagingDir.appendingPathComponent("广铁通文件清单.csv")
        try csv.write(to: csvURL, atomically: true, encoding: .utf8)
        return csvURL
    }

    private func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private func accumulateCategory(id: String, name: String, symbol: String, dirs: [URL]) -> StorageCategory {
        var bytes: Int64 = 0
        var itemCount = 0
        for dir in dirs {
            let stats = directoryStats(dir, maxItems: 30000)
            bytes += stats.bytes
            itemCount += stats.itemCount
        }
        return StorageCategory(id: id, name: name, symbol: symbol, url: dirs.first, bytes: bytes, itemCount: itemCount)
    }

    private func measureCategory(id: String, name: String, symbol: String, url: URL) -> StorageCategory {
        guard fileManager.fileExists(atPath: url.path) else {
            return StorageCategory(id: id, name: name, symbol: symbol, url: nil, bytes: 0, itemCount: 0)
        }
        let stats = directoryStats(url, maxItems: 30000)
        return StorageCategory(id: id, name: name, symbol: symbol, url: url, bytes: stats.bytes, itemCount: stats.itemCount)
    }

    /// Match file and folder names under the given roots, case-insensitively.
    /// `limit` applies to the combined result.
    func search(_ keyword: String, in roots: [URL], limit: Int? = 500) -> SearchResult {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchResult(hits: [], truncated: false) }
        access.open()
        defer { access.close() }
        for root in roots { access.grantAccess(to: root) }
        let documents = access.documentsURL
        let maxHits: Int? = {
            guard let limit, limit > 0 else { return nil }
            return limit
        }()

        var hits: [SearchHit] = []
        var truncated = false
        outer: for root in roots {
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                options: [.skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            while let item = enumerator.nextObject() as? URL {
                guard item.lastPathComponent.localizedCaseInsensitiveContains(trimmed) else { continue }
                guard let entry = try? FileEntry(url: item) else { continue }
                if let maxHits, hits.count >= maxHits {
                    truncated = true
                    break outer
                }
                hits.append(SearchHit(entry: entry, relativePath: Format.relativePath(item, from: documents)))
            }
        }
        let sorted = hits.sorted { lhs, rhs in
            if lhs.entry.isDirectory != rhs.entry.isDirectory { return lhs.entry.isDirectory }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
        return SearchResult(hits: sorted, truncated: truncated)
    }

    /// Existing `WVIMCacheFolder/<account>/wvim_chatAudioAndOtherFiles` roots
    /// to search — all accounts, or a single account when `accountHash` is set.
    func chatFileRoots(in containerURL: URL, accountHash: String? = nil) -> [URL] {
        access.open()
        defer { access.close() }
        let wvimRoot = containerURL.appendingPathComponent("Documents/WVIMCacheFolder", isDirectory: true)
        guard fileManager.fileExists(atPath: wvimRoot.path) else { return [] }

        var accountDirs: [URL]
        if let accountHash {
            let dir = wvimRoot.appendingPathComponent(accountHash, isDirectory: true)
            guard fileManager.fileExists(atPath: dir.path) else { return [] }
            accountDirs = [dir]
        } else {
            accountDirs = (try? fileManager.contentsOfDirectory(
                at: wvimRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }

        var roots: [URL] = []
        for accountDir in accountDirs {
            let audioDir = accountDir.appendingPathComponent("wvim_chatAudioAndOtherFiles", isDirectory: true)
            if fileManager.fileExists(atPath: audioDir.path) {
                roots.append(audioDir)
            }
        }
        return roots
    }

    func stageForSharing(_ urls: [URL]) throws -> (items: [URL], stagingDir: URL) {
        access.open()
        defer { access.close() }
        let stagingDir = try makeStagingDirectory(prefix: "Share")
        var staged: [URL] = []
        for url in urls {
            access.grantAccess(to: url)
            access.grantAccess(to: url.deletingLastPathComponent())
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw GTError.fileMissing(url.lastPathComponent)
            }
            if isDirectory.boolValue {
                let name = uniqueName(url.lastPathComponent + ".zip", in: stagingDir)
                let destination = stagingDir.appendingPathComponent(name)
                try ZipWriter.zip(directory: url, to: destination)
                staged.append(destination)
            } else {
                let destination = uniqueName(url.lastPathComponent, in: stagingDir)
                let target = stagingDir.appendingPathComponent(destination)
                try fileManager.copyItem(at: url, to: target)
                staged.append(target)
            }
        }
        return (staged, stagingDir)
    }

    func stageForPreview(_ url: URL) throws -> URL {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url)
        access.grantAccess(to: url.deletingLastPathComponent())
        let stagingDir = try makeStagingDirectory(prefix: "Preview")
        let destination = stagingDir.appendingPathComponent(uniqueName(url.lastPathComponent, in: stagingDir))
        try fileManager.copyItem(at: url, to: destination)
        return destination
    }

    func directoryStats(_ directory: URL, maxItems: Int = 20000) -> DirectoryStats {
        access.open()
        defer { access.close() }
        access.grantAccess(to: directory)
        var stats = DirectoryStats()
        stats.itemCount = (try? fileManager.contentsOfDirectory(atPath: directory.path).count) ?? 0
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else { return stats }

        var total = 0
        while let item = enumerator.nextObject() as? URL {
            total += 1
            if total >= maxItems {
                stats.truncated = true
                break
            }
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            if values?.isDirectory != true {
                stats.bytes += values?.gtAllocatedBytes ?? 0
            }
        }
        return stats
    }

    func info(for url: URL) -> FileInfo {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url.deletingLastPathComponent())
        access.grantAccess(to: url)
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        let values = try? url.resourceValues(forKeys: FileEntry.resourceKeys)
        let isDirectory = values?.isDirectory ?? false

        let size: Int64
        var itemCount: String?
        var onDiskText: String?
        if isDirectory {
            let stats = directoryStats(url, maxItems: 5000)
            size = stats.bytes
            itemCount = stats.truncated ? "\(stats.itemCount)+" : "\(stats.itemCount)"
        } else {
            let logical = values?.gtLogicalBytes ?? 0
            let allocated = values?.gtAllocatedBytes ?? logical
            size = logical
            if allocated != logical {
                onDiskText = Format.bytes(allocated)
            }
        }

        let permissionsValue = (attributes?[.posixPermissions] as? NSNumber)?.intValue
        let permissions: String
        if let permissionsValue {
            permissions = (isDirectory ? "d" : "-") + permissionString(permissionsValue) + " (" + String(permissionsValue, radix: 8) + ")"
        } else {
            permissions = "—"
        }

        let ownerID = (attributes?[.ownerAccountID] as? NSNumber)?.intValue
        let groupID = (attributes?[.groupOwnerAccountID] as? NSNumber)?.intValue
        let ownerName = attributes?[.ownerAccountName] as? String
        var owner = "—"
        if let ownerID, let groupID {
            owner = "uid \(ownerID), gid \(groupID)"
        } else if let ownerName {
            owner = ownerName
        }

        let inode = (attributes?[.systemFileNumber] as? NSNumber)?.intValue
        let device = (attributes?[.systemNumber] as? NSNumber)?.intValue
        let inodeText: String
        if let inode {
            inodeText = device != nil ? "\(inode)（device \(device!)）" : "\(inode)"
        } else {
            inodeText = "—"
        }

        let hash = isDirectory ? nil : sha256(of: url)
        let locked = isLocked(url)
        return FileInfo(
            name: url.lastPathComponent,
            path: url.path,
            kind: kindDescription(url: url, isDirectory: isDirectory),
            sizeText: Format.bytes(size),
            onDiskText: onDiskText,
            createdText: Format.detailDate(values?.creationDate),
            modifiedText: Format.detailDate(values?.contentModificationDate),
            owner: owner,
            permissions: permissions,
            inode: inodeText,
            itemCount: itemCount,
            sha256: hash,
            isLocked: locked
        )
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain {
            return ns.code == Int(EPERM) || ns.code == Int(EACCES)
        }
        if ns.domain == NSCocoaErrorDomain {
            return ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError
        }
        return false
    }

    private func withGrantRetry<T>(for directory: URL, _ operation: () throws -> T) throws -> T {
        do {
            return try operation()
        } catch {
            guard isPermissionDenied(error), access.grantAccess(to: directory) else { throw error }
            return try operation()
        }
    }

    func delete(_ url: URL) throws {
        access.open()
        defer { access.close() }
        try withGrantRetry(for: url.deletingLastPathComponent()) {
            try fileManager.removeItem(at: url)
        }
    }

    func copyItems(_ urls: [URL], to directory: URL, mergeFolders: Bool = false,
                   backup: BackupHandler? = nil, restore: RestoreHandler? = nil,
                   discard: DiscardHandler? = nil) -> BatchTransferResult {
        access.open()
        defer { access.close() }
        var result = BatchTransferResult()
        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else {
                result.skipped.append(url.lastPathComponent)
                continue
            }
            do {
                _ = try copy(url, to: directory, mergeFolders: mergeFolders, backup: backup, restore: restore, discard: discard)
                result.succeeded += 1
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        return result
    }

    func moveItems(_ urls: [URL], to directory: URL, mergeFolders: Bool = false,
                   backup: BackupHandler? = nil, restore: RestoreHandler? = nil,
                   discard: DiscardHandler? = nil) -> BatchTransferResult {
        access.open()
        defer { access.close() }
        var result = BatchTransferResult()
        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else {
                result.skipped.append(url.lastPathComponent)
                continue
            }
            do {
                let destination = try move(url, to: directory, mergeFolders: mergeFolders, backup: backup, restore: restore, discard: discard)
                result.succeeded += 1
                result.destinations[url.path] = destination.path
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        return result
    }

    /// 目标文件夹中与待复制/移动文件夹同名的文件夹名称。
    func folderCollisionNames(for urls: [URL], in directory: URL) -> [String] {
        access.open()
        defer { access.close() }
        return urls.compactMap { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDirectory else { return nil }
            let target = directory.appendingPathComponent(url.lastPathComponent)
            let targetIsDirectory = (try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            return targetIsDirectory ? url.lastPathComponent : nil
        }
    }

    func deleteItems(_ urls: [URL]) -> BatchTransferResult {
        access.open()
        defer { access.close() }
        var result = BatchTransferResult()
        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else {
                result.skipped.append(url.lastPathComponent)
                continue
            }
            do {
                try delete(url)
                result.succeeded += 1
                result.deletedPaths.append(url.path)
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        return result
    }

    func createFolder(in directory: URL, preferredName: String = "新建文件夹") throws -> URL {
        access.open()
        defer { access.close() }
        access.grantAccess(to: directory)
        var name = preferredName
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "\(preferredName) \(index)"
            index += 1
        }
        let url = directory.appendingPathComponent(name)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func createFile(in directory: URL, name: String) throws -> URL {
        access.open()
        defer { access.close() }
        access.grantAccess(to: directory)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..",
              !trimmed.contains("/"), !trimmed.contains(":") else {
            throw GTError.invalidName
        }
        let url = directory.appendingPathComponent(trimmed)
        guard !fileManager.fileExists(atPath: url.path) else {
            throw GTError.renameConflict(trimmed)
        }
        guard fileManager.createFile(atPath: url.path, contents: Data(), attributes: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    func duplicate(_ url: URL) throws -> URL {
        access.open()
        defer { access.close() }
        let directory = url.deletingLastPathComponent()
        access.grantAccess(to: url)
        access.grantAccess(to: directory)
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let base = (url.lastPathComponent as NSString).deletingPathExtension
        let ext = (url.lastPathComponent as NSString).pathExtension
        let suffix = isDirectory ? "副本" : "副本"
        var candidate = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(suffix) \(index)" : "\(base) \(suffix) \(index).\(ext)"
            index += 1
        }
        let destination = directory.appendingPathComponent(candidate)
        try fileManager.copyItem(at: url, to: destination)
        return destination
    }

    private func ensureDestination(_ url: URL, inside directory: URL, isFolder: Bool) throws {
        let target = directory.standardizedFileURL.path
        let source = url.standardizedFileURL.path
        if isFolder && (target == source || target.hasPrefix(source + "/")) {
            throw GTError.copyIntoSelf
        }
        if target == url.deletingLastPathComponent().standardizedFileURL.path {
            // Same directory: still allowed, gets a unique name.
        }
    }

    /// Copy（保留原名，冲突自动改名）到一个文件夹。mergeFolders 为真时同名文件夹合并。
    @discardableResult
    func copy(_ url: URL, to directory: URL, mergeFolders: Bool = false,
              backup: BackupHandler? = nil, restore: RestoreHandler? = nil,
              discard: DiscardHandler? = nil) throws -> URL {
        access.open()
        defer { access.close() }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        try ensureDestination(url, inside: directory, isFolder: isDirectory)
        let sameName = directory.appendingPathComponent(url.lastPathComponent)
        let sameNameIsDirectory = (try? sameName.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if mergeFolders, isDirectory, sameNameIsDirectory {
            try mergeDirectory(source: url, destination: sameName, moveSource: false,
                               backup: backup, restore: restore, discard: discard)
            return sameName
        }
        let name = uniqueName(url.lastPathComponent, in: directory)
        let destination = directory.appendingPathComponent(name)
        try withGrantRetry(for: directory) {
            try fileManager.copyItem(at: url, to: destination)
        }
        return destination
    }

    /// Move 到一个文件夹（把整个文件夹/文件移动过去）。mergeFolders 为真时同名文件夹合并。
    @discardableResult
    func move(_ url: URL, to directory: URL, mergeFolders: Bool = false,
              backup: BackupHandler? = nil, restore: RestoreHandler? = nil,
              discard: DiscardHandler? = nil) throws -> URL {
        access.open()
        defer { access.close() }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        try ensureDestination(url, inside: directory, isFolder: isDirectory)
        var destination = directory.appendingPathComponent(url.lastPathComponent)
        let destinationIsDirectory = (try? destination.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if mergeFolders, isDirectory, destinationIsDirectory {
            try mergeDirectory(source: url, destination: destination, moveSource: true,
                               backup: backup, restore: restore, discard: discard)
            return destination
        }
        if fileManager.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent(uniqueName(url.lastPathComponent, in: directory))
        }
        try withGrantRetry(for: url.deletingLastPathComponent()) {
            try fileManager.moveItem(at: url, to: destination)
        }
        return destination
    }

    private func mergeDirectory(source: URL, destination: URL, moveSource: Bool,
                                backup: BackupHandler?, restore: RestoreHandler?,
                                discard: DiscardHandler?) throws {
        access.open()
        access.grantAccess(to: source)
        access.grantAccess(to: destination)
        var created: [URL] = []
        var moved: [(source: URL, destination: URL)] = []
        var replaced: [(record: BackupRecord, target: URL)] = []
        do {
            let children = try fileManager.contentsOfDirectory(
                at: source,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            )
            for child in children {
                let target = destination.appendingPathComponent(child.lastPathComponent)
                let childIsDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let targetExists = fileManager.fileExists(atPath: target.path)
                let targetIsDirectory = (try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if childIsDirectory, targetExists, targetIsDirectory {
                    try mergeDirectory(source: child, destination: target, moveSource: moveSource,
                                       backup: backup, restore: restore, discard: discard)
                    continue
                }
                if targetExists {
                    guard let backup else { throw CocoaError(.fileWriteUnknown) }
                    let record = try backup(target)
                    replaced.append((record, target))
                }
                if moveSource {
                    try fileManager.moveItem(at: child, to: target)
                    moved.append((child, target))
                } else {
                    try fileManager.copyItem(at: child, to: target)
                    created.append(target)
                }
            }
            if moveSource {
                try fileManager.removeItem(at: source)
            }
        } catch {
            // 回滚：移除新增项、把移动项搬回源目录、把覆盖备份放回目标位置。
            for target in created.reversed() {
                try? fileManager.removeItem(at: target)
            }
            for pair in moved.reversed() {
                if fileManager.fileExists(atPath: pair.destination.path) {
                    try? fileManager.createDirectory(at: pair.source.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fileManager.moveItem(at: pair.destination, to: pair.source)
                }
            }
            var restoredIDs = Set<UUID>()
            for item in replaced.reversed() {
                if let restore {
                    try? restore(item.record, item.target)
                    restoredIDs.insert(item.record.id)
                }
            }
            let remaining = Set(replaced.map(\.record.id)).subtracting(restoredIDs)
            try? discard?(remaining)
            throw error
        }
    }

    /// 解压 ZIP 到其所在目录下的同名文件夹（自动去重），返回解压出的文件夹。
    @discardableResult
    func extractZip(_ url: URL) throws -> URL {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url)
        access.grantAccess(to: url.deletingLastPathComponent())
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let entries = try ZipReader.entries(in: data)
        let base = (url.lastPathComponent as NSString).deletingPathExtension
        let directory = url.deletingLastPathComponent()
        let folderName = uniqueName(base.isEmpty ? "解压" : base, in: directory)
        let destination = directory.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            try ZipReader.extract(data: data, entries: entries, to: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        return destination
    }

    func rename(_ url: URL, to name: String) throws -> URL {
        access.open()
        defer { access.close() }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw GTError.renameConflict(name)
        }
        try withGrantRetry(for: url.deletingLastPathComponent()) {
            try fileManager.moveItem(at: url, to: destination)
        }
        return destination
    }

    // MARK: - Disk usage / Largest files / Hash / Lock

    private func recursiveBytes(of url: URL, isDirectory: Bool) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        if !isDirectory {
            return (try? url.resourceValues(forKeys: keys))?.gtAllocatedBytes ?? 0
        }
        var total: Int64 = 0
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else { return 0 }
        for case let item as URL in enumerator {
            guard let values = try? item.resourceValues(forKeys: keys), values.isDirectory != true else { continue }
            total += values.gtAllocatedBytes ?? 0
        }
        return total
    }

    func diskUsage(in directory: URL) throws -> [DiskUsageSlice] {
        access.open()
        defer { access.close() }
        access.grantAccess(to: directory)
        let urls = try fileManager.contentsOfDirectory(at: directory,
                                                       includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                                                       options: [])
        var slices: [DiskUsageSlice] = []
        slices.reserveCapacity(urls.count)
        for url in urls {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let bytes = recursiveBytes(of: url, isDirectory: isDirectory)
            slices.append(DiskUsageSlice(name: url.lastPathComponent, url: url, bytes: bytes, isDirectory: isDirectory))
        }
        return slices.sorted { $0.bytes > $1.bytes }
    }

    func largestFiles(in root: URL, limit: Int = 100) throws -> [FileEntry] {
        access.open()
        defer { access.close() }
        access.grantAccess(to: root)
        guard let enumerator = fileManager.enumerator(at: root,
                                                      includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                                                      options: [.skipsPackageDescendants],
                                                      errorHandler: { _, _ in true }) else { return [] }
        var files: [FileEntry] = []
        var scanned = 0
        for case let item as URL in enumerator {
            scanned += 1
            if scanned > 50000 { break }
            guard let values = try? item.resourceValues(forKeys: FileEntry.resourceKeys),
                  values.isDirectory != true else { continue }
            if let entry = try? FileEntry(url: item) { files.append(entry) }
        }
        files.sort { ($0.size ?? 0) > ($1.size ?? 0) }
        return Array(files.prefix(max(1, limit)))
    }

    func sha256(of url: URL) -> String? {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? handle.read(upToCount: 1 << 20)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func isLocked(_ url: URL) -> Bool {
        access.open()
        defer { access.close() }
        var st = stat()
        guard stat(url.path, &st) == 0 else { return false }
        return (st.st_flags & UInt32(UF_IMMUTABLE)) != 0
    }

    func setLocked(_ url: URL, locked: Bool) throws {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url.deletingLastPathComponent())
        var st = stat()
        guard stat(url.path, &st) == 0 else { throw CocoaError(.fileNoSuchFile) }
        var flags = st.st_flags
        if locked {
            flags |= UInt32(UF_IMMUTABLE)
        } else {
            flags &= ~UInt32(UF_IMMUTABLE)
        }
        if chflags(url.path, flags) != 0 {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func readData(_ url: URL, maxBytes: Int = 2 * 1024 * 1024) throws -> (data: Data, truncated: Bool) {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url.deletingLastPathComponent())
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let raw = try handle.read(upToCount: maxBytes + 1) ?? Data()
        let truncated = raw.count > maxBytes
        return (truncated ? Data(raw.prefix(maxBytes)) : raw, truncated)
    }

    func stageForInspection(_ url: URL) throws -> URL {
        access.open()
        defer { access.close() }
        access.grantAccess(to: url.deletingLastPathComponent())
        let dir = try makeStagingDirectory(prefix: "Inspect")
        let destination = dir.appendingPathComponent(uniqueName(url.lastPathComponent, in: dir))
        try fileManager.copyItem(at: url, to: destination)
        for suffix in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if fileManager.fileExists(atPath: side.path) {
                try? fileManager.copyItem(at: side, to: URL(fileURLWithPath: destination.path + suffix))
            }
        }
        return destination
    }

    private func kindDescription(url: URL, isDirectory: Bool) -> String {
        if isDirectory { return "文件夹" }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let description = type.localizedDescription else {
            return ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件"
        }
        return description
    }

    private func permissionString(_ value: Int) -> String {
        let masks: [(Int, Character)] = [(0o400, "r"), (0o200, "w"), (0o100, "x"), (0o040, "r"), (0o020, "w"), (0o010, "x"), (0o004, "r"), (0o002, "w"), (0o001, "x")]
        return String(masks.map { value & $0.0 != 0 ? $0.1 : "-" })
    }

    private func makeStagingDirectory(prefix: String) throws -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let root = caches.appendingPathComponent("GTShare", isDirectory: true)
        let directory = root.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func uniqueName(_ name: String, in directory: URL) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            index += 1
        }
        return candidate
    }
}
