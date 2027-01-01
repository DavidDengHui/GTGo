import Foundation

struct FileEntry: Identifiable, Hashable, Sendable {
    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .contentModificationDateKey,
        .creationDateKey,
        .isHiddenKey,
    ]

    let url: URL
    let name: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    let size: Int64?
    let createdAt: Date?
    let modifiedAt: Date?
    var displayName: String? = nil
    var containerIdentifier: String? = nil
    var appBundleIdentifier: String? = nil
    var appIconPath: String? = nil
    var containerSizeBytes: Int64? = nil

    var id: String { url.path }
    var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return name
    }
    var pathExtension: String { url.pathExtension.lowercased() }

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: FileEntry.resourceKeys)
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = values.isDirectory ?? false
        self.isSymbolicLink = values.isSymbolicLink ?? false
        self.size = values.gtAllocatedBytes
        self.createdAt = values.creationDate
        self.modifiedAt = values.contentModificationDate
    }

    init(limitedDirectoryURL url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = true
        self.isSymbolicLink = false
        self.size = nil
        self.createdAt = nil
        self.modifiedAt = nil
    }
}

extension URLResourceValues {
    var gtAllocatedBytes: Int64? {
        if let total = totalFileAllocatedSize, total > 0 { return Int64(total) }
        if let allocated = fileAllocatedSize, allocated > 0 { return Int64(allocated) }
        return fileSize.map(Int64.init)
    }

    var gtLogicalBytes: Int64 { Int64(fileSize ?? 0) }
}

/// 内部文件剪贴板：只记录路径与操作类型，供跨文件夹粘贴/移动使用。
struct FileClipboard: Equatable, Sendable {
    enum Mode: String, Equatable, Sendable {
        case copy
        case move
    }

    let mode: Mode
    let paths: [String]

    var count: Int { paths.count }
    var isMove: Bool { mode == .move }
    var actionTitle: String { mode == .copy ? "粘贴" : "移动" }
    var menuTitle: String { mode == .copy ? "粘贴 \(count) 项" : "移动 \(count) 项到此处" }
    var symbol: String { mode == .copy ? "doc.on.clipboard" : "folder.badge.plus" }
}
