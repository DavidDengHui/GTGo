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
    var pendingInstalls: [String] = []
    var pendingPairings: [String] = []
    var errors: [String] = []
    var skippedBusy = false

    var isEmpty: Bool {
        importedIPAs.isEmpty && importedSources.isEmpty && importedFiles.isEmpty
            && pendingInstalls.isEmpty && pendingPairings.isEmpty && errors.isEmpty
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
        if !pendingInstalls.isEmpty {
            lines.append("识别到安装包：\(pendingInstalls.joined(separator: "、"))")
        }
        if !pendingPairings.isEmpty {
            lines.append("识别到配对文件：\(pendingPairings.joined(separator: "、"))")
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
    private var pendingInstallIDs: [UUID] = []
    private var pendingInstallNames: [String] = []
    private var pendingPairingFiles: [(name: String, data: Data)] = []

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
        var summary = SharedInboxSummary()
        for file in pending {
            let original = SharedInboxFiles.originalName(for: file)
            let ext = file.pathExtension.lowercased()
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let smallData = size > 0 && size <= 8 * 1024 * 1024 ? try? Data(contentsOf: file) : nil

            // 配对文件不依赖后缀：按 plist 内容和配对记录字段识别。
            if let data = smallData, PairingFileKind.of(data: data).isUsable {
                pendingPairingFiles.append((original, data))
                _ = moveToSharedFiles(file, originalName: original)
                summary.pendingPairings.append(original)
                continue
            }

            let looksLikeIPA = ext == "ipa" || Self.fileHasZipMagic(file)
            if looksLikeIPA {
                guard !manager.isBusy else {
                    summary.skippedBusy = true
                    continue
                }
                let idsBefore = Set(manager.library.map(\.id))
                let ok = await manager.importIPA(from: file, autoInstall: false)
                if ok {
                    SharedInboxFiles.remove(file)
                    summary.importedIPAs.append(original)
                    if let item = manager.library.first(where: { !idsBefore.contains($0.id) }) {
                        pendingInstallIDs.append(item.id)
                        pendingInstallNames.append(item.name)
                        summary.pendingInstalls.append(item.name)
                    }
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

            // AltStore / SideStore JSON 源同样按内容识别，不依赖扩展名。
            if let data = smallData,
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

            if moveToSharedFiles(file, originalName: original) != nil {
                summary.importedFiles.append(original)
            } else {
                summary.errors.append("\(original)：无法保存到共享文件目录")
            }
        }
        refreshSharedFiles()
        return summary
    }

    var hasPendingPrompt: Bool {
        !pendingPairingFiles.isEmpty || !pendingInstallIDs.isEmpty
    }

    var pendingActionTitle: String {
        if !pendingPairingFiles.isEmpty { return "导入配对文件" }
        return "立即安装"
    }

    func discardPendingPrompt() {
        pendingInstallIDs.removeAll()
        pendingInstallNames.removeAll()
        pendingPairingFiles.removeAll()
    }

    /// 用户在提示框确认后执行：配对文件先备份再导入；安装包加入自动安装队列。
    func confirmPendingPrompt() async -> String {
        var messages: [String] = []
        if !pendingPairingFiles.isEmpty {
            var imported: [String] = []
            var failed: [String] = []
            for entry in pendingPairingFiles {
                guard PairingFileKind.of(data: entry.data).isUsable else {
                    failed.append(entry.name)
                    continue
                }
                PairingStore.backupCurrent()
                do {
                    try PairingStore.save(entry.data)
                    imported.append(entry.name)
                } catch {
                    failed.append(entry.name)
                }
            }
            if !imported.isEmpty {
                messages.append("已导入配对文件：\(imported.joined(separator: "、"))（旧配对已备份）")
            }
            if !failed.isEmpty {
                messages.append("配对文件无效或保存失败：\(failed.joined(separator: "、"))")
            }
        }
        if !pendingInstallIDs.isEmpty {
            let ids = pendingInstallIDs
            let names = pendingInstallNames
            if SideloadManager.shared.activeAccount != nil, PairingStore.hasClassicPairing {
                SideloadManager.shared.scheduleAutoInstall(for: ids)
                messages.append("已开始安装：\(names.joined(separator: "、"))")
            } else {
                messages.append("已加入独立应用：\(names.joined(separator: "、"))，登录并配对后可安装")
            }
        }
        discardPendingPrompt()
        return messages.joined(separator: "\n")
    }

    private static func fileHasZipMagic(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return false }
        return data[0] == 0x50 && data[1] == 0x4B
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
