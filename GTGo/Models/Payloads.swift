import Foundation

struct FavoriteItem: Codable, Identifiable, Hashable, Sendable {
    var relativePath: String
    var name: String
    var isDirectory: Bool
    var addedAt: Date

    var id: String { relativePath }
}

struct AlertPayload: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var onCancel: (() -> Void)? = nil
}

struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct InfoPayload: Identifiable {
    let id = UUID()
    let info: FileInfo
}

struct ChatSelectionPayload: Identifiable {
    let id = UUID()
    let folder: FileEntry
    let files: [FileEntry]
}

struct PreviewImagePayload: Identifiable {
    let id = UUID()
    let url: URL
    let entry: FileEntry
}

struct SearchHit: Identifiable, Sendable {
    let entry: FileEntry
    let relativePath: String
    var id: String { entry.id }
}

struct DirectoryStats: Sendable {
    var bytes: Int64 = 0
    var itemCount: Int = 0
    var truncated: Bool = false
}

struct StorageCategory: Identifiable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let url: URL?
    var bytes: Int64
    var itemCount: Int
}

struct AccountFolder: Identifiable, Sendable {
    let id: String
    let hash: String
    let url: URL
    let bytes: Int64
    let itemCount: Int
}

struct FileInfo: Sendable {
    var name: String
    var path: String
    var kind: String
    var sizeText: String
    var onDiskText: String?
    var createdText: String
    var modifiedText: String
    var owner: String
    var permissions: String
    var inode: String
    var itemCount: String?
    var sha256: String? = nil
    var isLocked: Bool = false
}

struct SearchResult: Sendable {
    let hits: [SearchHit]
    let truncated: Bool
}

struct BatchTransferResult: Sendable {
    var succeeded: Int = 0
    var skipped: [String] = []
    var failed: [String] = []
    var destinations: [String: String] = [:]
    var deletedPaths: [String] = []

    var summary: String? {
        guard !skipped.isEmpty || !failed.isEmpty else { return nil }
        var parts: [String] = []
        if !skipped.isEmpty { parts.append("跳过 \(skipped.count) 项：\(skipped.prefix(3).joined(separator: "、"))") }
        if !failed.isEmpty { parts.append("失败 \(failed.count) 项：\(failed.prefix(3).joined(separator: "、"))") }
        return parts.joined(separator: "；")
    }
}
