import Foundation

enum SharedInboxConstants {
    static let appGroupID = "group.com.ddh.GTGo"
    static let folderName = "ShareInbox"
    static let sharedFilesFolderName = "SharedFiles"
}

/// 系统分享扩展与主 App 之间的文件交换目录（App Group 容器）。
enum SharedInboxFiles {
    /// 从嵌入式 provisioning profile 读取实际 App Group（SideStore 等签名工具会追加 .TEAMID 后缀）。
    static func embeddedAppGroupIdentifiers(bundle: Bundle = .main) -> [String] {
        guard let profileURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: profileURL),
              let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards,
                                      in: xmlStart.lowerBound..<data.endIndex) else {
            return []
        }
        let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups
    }

    /// SideStore 等签名工具会把 App Group 标识追加 `.TEAMID` 后缀，
    /// 因此优先从嵌入式描述文件读取真实 App Group 标识。
    static var appGroupIdentifiers: [String] {
        var result = embeddedAppGroupIdentifiers()
        if !result.contains(where: { $0.lowercased() == SharedInboxConstants.appGroupID.lowercased() }) {
            result.append(SharedInboxConstants.appGroupID)
        }
        return result
    }

    static var sharedContainerURL: URL? {
        let base = SharedInboxConstants.appGroupID.lowercased()
        let candidates = appGroupIdentifiers.filter { $0.lowercased() == base || $0.lowercased().hasPrefix(base + ".") }
            + [SharedInboxConstants.appGroupID]
        for identifier in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return url
            }
        }
        return nil
    }

    static var groupDirectory: URL? {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["GT_SHARE_INBOX_DIR"], !override.isEmpty {
            let dir = URL(fileURLWithPath: override, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        #endif
        guard let container = sharedContainerURL else {
            return nil
        }
        let dir = container.appendingPathComponent(SharedInboxConstants.folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            return dir
        } catch {
            return nil
        }
    }

    static func pendingFiles() -> [URL] {
        guard let dir = groupDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                       includingPropertiesForKeys: [.creationDateKey],
                                                                       options: [.skipsHiddenFiles]) else {
            return []
        }
        return files.filter { !$0.hasDirectoryPath }.sorted { lhs, rhs in
            let ld = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rd = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return ld < rd
        }
    }

    /// 分享扩展保存格式为 `<uuid>__<原始文件名>`，还原展示名称。
    static func originalName(for storedFile: URL) -> String {
        let name = storedFile.lastPathComponent
        guard let range = name.range(of: "__") else { return name }
        let original = String(name[range.upperBound...])
        return original.isEmpty ? name : original
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

struct SharedInboxSummary: Sendable {
    var importedIPAs: [String] = []
    var importedSources: [String] = []
    var importedFiles: [String] = []
    var errors: [String] = []
    var skippedBusy = false

    var isEmpty: Bool {
        importedIPAs.isEmpty && importedSources.isEmpty && importedFiles.isEmpty && errors.isEmpty
    }

    var message: String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !importedIPAs.isEmpty {
            lines.append("已自动导入 IPA：\(importedIPAs.joined(separator: "、"))")
        }
        if !importedSources.isEmpty {
            lines.append("已导入软件源：\(importedSources.joined(separator: "、"))")
        }
        if !importedFiles.isEmpty {
            lines.append("已保存到共享文件：\(importedFiles.joined(separator: "、"))")
        }
        if !errors.isEmpty {
            lines.append("未完成：\n" + errors.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class SharedInboxStore: ObservableObject {
    static let shared = SharedInboxStore()

    @Published private(set) var sharedFiles: [URL] = []
    @Published private(set) var isProcessing = false

    private init() {
        refreshSharedFiles()
    }

    var sharedDirectory: URL? {
        try? LocalStore.directory(SharedInboxConstants.sharedFilesFolderName)
    }

    func refreshSharedFiles() {
        guard let dir = sharedDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                       includingPropertiesForKeys: [.contentModificationDateKey],
                                                                       options: [.skipsHiddenFiles]) else {
            sharedFiles = []
            return
        }
        sharedFiles = files.sorted(by: { (lhs: URL, rhs: URL) -> Bool in
            let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ld > rd
        })
    }

    /// 扫描分享收件箱：IPA 自动进入 IPA 书库，AltStore 源 JSON 自动加入软件源，
    /// 其他文件移入「共享文件」目录供文件功能继续操作。
    func processPending() async -> SharedInboxSummary {
        guard !isProcessing else { return SharedInboxSummary() }
        let pending = SharedInboxFiles.pendingFiles()
        guard !pending.isEmpty else {
            refreshSharedFiles()
            return SharedInboxSummary()
        }
        isProcessing = true
        defer { isProcessing = false }

        let manager = SideloadManager.shared
        let idsBefore = Set(manager.library.map(\.id))
        var summary = SharedInboxSummary()
        for file in pending {
            let original = SharedInboxFiles.originalName(for: file)
            let ext = file.pathExtension.lowercased()
            if ext == "ipa" {
                guard !manager.isBusy else {
                    summary.skippedBusy = true
                    continue
                }
                let ok = await manager.importIPA(from: file, autoInstall: false)
                if ok {
                    SharedInboxFiles.remove(file)
                    summary.importedIPAs.append(original)
                } else {
                    let reason = manager.errorMessage ?? "IPA 无效"
                    manager.errorMessage = nil
                    if let moved = moveToSharedFiles(file, originalName: original) {
                        summary.errors.append("\(original)：\(reason)，已放入共享文件")
                        _ = moved
                    } else {
                        SharedInboxFiles.remove(file)
                        summary.errors.append("\(original)：\(reason)")
                    }
                }
                continue
            }

            if ext == "json" || ext == "altstore" {
                if let data = try? Data(contentsOf: file),
                   (try? AltStoreSourceParser.parse(data: data, fallbackName: original)) != nil {
                    do {
                        let source = try manager.importSharedSource(data: data, originalName: original)
                        SharedInboxFiles.remove(file)
                        summary.importedSources.append(source.name)
                    } catch {
                        let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                        summary.errors.append("\(original)：\(reason)")
                    }
                    continue
                }
            }

            if moveToSharedFiles(file, originalName: original) != nil {
                summary.importedFiles.append(original)
            } else {
                summary.errors.append("\(original)：无法保存到共享文件目录")
            }
        }
        let newIPAs = manager.library.map(\.id).filter { !idsBefore.contains($0) }
        if !newIPAs.isEmpty {
            manager.scheduleAutoInstall(for: newIPAs)
        }
        refreshSharedFiles()
        return summary
    }

    @discardableResult
    private func moveToSharedFiles(_ source: URL, originalName: String) -> URL? {
        guard let dir = sharedDirectory else { return nil }
        let destination = uniqueDestination(in: dir, name: originalName)
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                SharedInboxFiles.remove(source)
            } catch {
                return nil
            }
        }
        return destination
    }

    private func uniqueDestination(in directory: URL, name rawName: String) -> URL {
        var name = rawName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "共享文件-\(Int(Date().timeIntervalSince1970))" }
        if name.hasPrefix(".") { name = "_" + name.dropFirst() }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var candidate = directory.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = directory.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}
