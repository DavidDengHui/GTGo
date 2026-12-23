import Foundation
import Combine

enum BackupReason: String, Codable, Sendable {
    case deleted
    case replaced

    var title: String {
        switch self {
        case .deleted: return "最近删除"
        case .replaced: return "覆盖备份"
        }
    }

    var symbol: String {
        switch self {
        case .deleted: return "trash"
        case .replaced: return "arrow.triangle.2.circlepath"
        }
    }
}

struct BackupRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var originalRelativePath: String
    var originalPath: String? = nil
    var isDirectory: Bool
    var reason: BackupReason
    var createdAt: Date
    var sizeBytes: Int64
}

/// 删除前备份与最近删除存储。数据保存在 App 自己的 Application Support 中，
/// 不依赖广铁通容器，删除/覆盖后仍可恢复。
final class BackupStore: ObservableObject, @unchecked Sendable {
    static let shared = BackupStore()

    @Published private(set) var items: [BackupRecord] = []

    private let queue = DispatchQueue(label: "com.ddh.GTGo.backupStore", qos: .utility)
    private let rootDir: URL
    private let indexURL: URL

    init(rootDir: URL? = nil) {
        if let rootDir {
            self.rootDir = rootDir
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let base = support.appendingPathComponent("GTGo", isDirectory: true)
            self.rootDir = base.appendingPathComponent("RecentlyDeleted", isDirectory: true)
        }
        self.indexURL = self.rootDir.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: self.rootDir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = self.rootDir
        try? mutableRoot.setResourceValues(values)
        self.items = queue.sync { Self.loadIndex(at: self.indexURL) }
    }

    func reload() {
        let loaded = queue.sync { Self.loadIndex(at: self.indexURL) }
        DispatchQueue.main.async { [weak self] in
            self?.items = loaded
        }
    }

    private func notifyReload() {
        reload()
    }

    private static func loadIndex(at url: URL) -> [BackupRecord] {
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([BackupRecord].self, from: data) else { return [] }
        return records.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveIndex(_ records: [BackupRecord]) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: indexURL, options: .atomic)
    }

    private func payloadURL(for id: UUID) -> URL {
        rootDir.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("payload")
    }

    func payloadURL(for record: BackupRecord) -> URL {
        payloadURL(for: record.id)
    }

    private static func allocatedBytes(of url: URL) -> Int64 {
        let fm = FileManager.default
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) else { return 0 }
        if values.isDirectory != true {
            return values.gtAllocatedBytes ?? 0
        }
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey], options: [], errorHandler: { _, _ in true }) else { return 0 }
        for case let item as URL in enumerator {
            guard let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]),
                  values.isDirectory != true else { continue }
            total += values.gtAllocatedBytes ?? 0
        }
        return total
    }

    /// 把源文件/文件夹移动到备份存储。失败时不破坏源文件。
    @discardableResult
    func backup(url: URL, originalRelativePath: String, reason: BackupReason, name: String? = nil, originalPath: String? = nil) throws -> BackupRecord {
        let record: BackupRecord = try queue.sync {
            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            let isDirectory = values?.isDirectory ?? false
            let id = UUID()
            let recordDir = rootDir.appendingPathComponent(id.uuidString, isDirectory: true)
            let payload = recordDir.appendingPathComponent("payload")
            try fm.createDirectory(at: recordDir, withIntermediateDirectories: true)
            do {
                try fm.moveItem(at: url, to: payload)
            } catch {
                // 跨卷或权限差异时退回复制后删除，复制失败则清理备份目录。
                do {
                    try fm.copyItem(at: url, to: payload)
                    try fm.removeItem(at: url)
                } catch {
                    try? fm.removeItem(at: recordDir)
                    throw error
                }
            }
            let size = Self.allocatedBytes(of: payload)
            let record = BackupRecord(
                id: id,
                name: name ?? url.lastPathComponent,
                originalRelativePath: originalRelativePath,
                originalPath: originalPath ?? url.path,
                isDirectory: isDirectory,
                reason: reason,
                createdAt: Date(),
                sizeBytes: size
            )
            var records = Self.loadIndex(at: indexURL)
            records.insert(record, at: 0)
            try? self.saveIndex(records)
            return record
        }
        notifyReload()
        return record
    }

    /// 恢复到原始相对路径；原位置已有同名项时自动生成不冲突的名称。
    @discardableResult
    func restore(_ record: BackupRecord, into documentsURL: URL) throws -> URL {
        let restored: URL = try queue.sync {
            let fm = FileManager.default
            let payload = payloadURL(for: record.id)
            guard fm.fileExists(atPath: payload.path) else { throw CocoaError(.fileNoSuchFile) }
            let relative = record.originalRelativePath.isEmpty ? record.name : record.originalRelativePath
            var target = documentsURL.appendingPathComponent(relative)
            if let originalPath = record.originalPath, !originalPath.isEmpty {
                let original = URL(fileURLWithPath: originalPath)
                let insideDocuments = original.standardizedFileURL.path.hasPrefix(documentsURL.standardizedFileURL.path + "/")
                if insideDocuments || fm.fileExists(atPath: original.deletingLastPathComponent().path) {
                    target = original
                }
            }
            let parent = target.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                target = Self.uniqueURL(named: target.lastPathComponent, in: parent, isDirectory: record.isDirectory)
            }
            do {
                try fm.moveItem(at: payload, to: target)
            } catch {
                try fm.copyItem(at: payload, to: target)
                try fm.removeItem(at: payload)
            }
            try? fm.removeItem(at: rootDir.appendingPathComponent(record.id.uuidString, isDirectory: true))
            var records = Self.loadIndex(at: indexURL)
            records.removeAll { $0.id == record.id }
            try? self.saveIndex(records)
            return target
        }
        notifyReload()
        return restored
    }

    /// 事务回滚专用：精确放回原目标位置，覆盖回滚时已有项。
    func restoreExact(_ record: BackupRecord, to target: URL) throws {
        try queue.sync {
            let fm = FileManager.default
            let payload = payloadURL(for: record.id)
            guard fm.fileExists(atPath: payload.path) else { throw CocoaError(.fileNoSuchFile) }
            let parent = target.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                try? fm.removeItem(at: target)
            }
            do {
                try fm.moveItem(at: payload, to: target)
            } catch {
                try fm.copyItem(at: payload, to: target)
                try fm.removeItem(at: payload)
            }
            try? fm.removeItem(at: rootDir.appendingPathComponent(record.id.uuidString, isDirectory: true))
            var records = Self.loadIndex(at: indexURL)
            records.removeAll { $0.id == record.id }
            try? self.saveIndex(records)
        }
        notifyReload()
    }

    func discard(_ ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try queue.sync {
            let fm = FileManager.default
            var records = Self.loadIndex(at: indexURL)
            for id in ids {
                try? fm.removeItem(at: rootDir.appendingPathComponent(id.uuidString, isDirectory: true))
                records.removeAll { $0.id == id }
            }
            try? self.saveIndex(records)
        }
        notifyReload()
    }

    func permanentlyDelete(_ ids: Set<UUID>) throws {
        try discard(ids)
    }

    func clearAll() throws {
        try queue.sync {
            let fm = FileManager.default
            let records = Self.loadIndex(at: indexURL)
            for record in records {
                try? fm.removeItem(at: rootDir.appendingPathComponent(record.id.uuidString, isDirectory: true))
            }
            try? self.saveIndex([])
        }
        notifyReload()
    }

    private static func uniqueURL(named name: String, in directory: URL, isDirectory: Bool) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            index += 1
        }
        return directory.appendingPathComponent(candidate)
    }
}
