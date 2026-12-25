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

struct SharedInboxPreparation: Sendable {
    let message: String?
    let count: Int
}

struct SharedInboxOutcome: Sendable {
    var messages: [String] = []
    var requestedInstallChoice = false

    var message: String? {
        messages.isEmpty ? nil : messages.joined(separator: "\n")
    }
}

@MainActor
final class SharedInboxStore: ObservableObject {
    static let shared = SharedInboxStore()

    enum PendingKind {
        case ipa(name: String, info: SideloadIPAInfo)
        case pairing(name: String, data: Data)
        case source(name: String, data: Data)
        case sharedFile(name: String, note: String?)

        var actionDescription: String {
            switch self {
            case .ipa(let name, let info):
                return "「\(name)」→ 加入 IPA 书库（\(info.bundleIdentifier)），随后选择安装方式"
            case .pairing(let name, _):
                return "「\(name)」→ 备份当前配对后导入为新配对文件"
            case .source(let name, _):
                return "「\(name)」→ 添加为 AltStore / SideStore 软件源"
            case .sharedFile(let name, let note):
                let suffix = note.map { "（\($0)）" } ?? ""
                return "「\(name)」→ 保存到「共享文件」\(suffix)"
            }
        }
    }

    struct PendingItem {
        let id = UUID()
        let fileURL: URL
        let kind: PendingKind
    }

    @Published private(set) var sharedFiles: [URL] = []
    @Published private(set) var isProcessing = false
    private var stagedItems: [PendingItem] = []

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

    /// 只识别分享收件箱中的文件并列出即将执行的操作，不修改任何数据。
    func preparePending() async -> SharedInboxPreparation {
        guard !isProcessing else { return SharedInboxPreparation(message: nil, count: 0) }
        let pending = SharedInboxFiles.pendingFiles()
        guard !pending.isEmpty else {
            refreshSharedFiles()
            return SharedInboxPreparation(message: nil, count: 0)
        }
        isProcessing = true
        defer { isProcessing = false }
        stagedItems = []

        for file in pending {
            let original = SharedInboxFiles.originalName(for: file)
            let ext = file.pathExtension.lowercased()
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let smallData = size > 0 && size <= 8 * 1024 * 1024 ? try? Data(contentsOf: file) : nil

            if let data = smallData, PairingFileKind.of(data: data).isUsable {
                stagedItems.append(PendingItem(fileURL: file, kind: .pairing(name: original, data: data)))
                continue
            }

            if ext == "ipa" || Self.fileHasZipMagic(file) {
                do {
                    let info = try SideloadIPAInspector.inspect(file)
                    stagedItems.append(PendingItem(fileURL: file, kind: .ipa(name: original, info: info)))
                } catch {
                    stagedItems.append(PendingItem(fileURL: file, kind: .sharedFile(name: original, note: "未识别为有效 IPA，按普通文件保存")))
                }
                continue
            }

            if let data = smallData,
               (try? AltStoreSourceParser.parse(data: data, fallbackName: original)) != nil {
                stagedItems.append(PendingItem(fileURL: file, kind: .source(name: original, data: data)))
                continue
            }

            stagedItems.append(PendingItem(fileURL: file, kind: .sharedFile(name: original, note: nil)))
        }

        guard !stagedItems.isEmpty else {
            refreshSharedFiles()
            return SharedInboxPreparation(message: nil, count: 0)
        }
        let lines = stagedItems.map { $0.kind.actionDescription }
        let message = "收到 \(stagedItems.count) 个文件：\n" + lines.map { "• " + $0 }.joined(separator: "\n")
            + "\n\n确认后才会执行上述操作；取消将忽略并删除本次分享副本。"
        return SharedInboxPreparation(message: message, count: stagedItems.count)
    }

    /// 用户确认后执行已识别的操作。
    func confirmPending() async -> SharedInboxOutcome {
        guard !isProcessing else { return SharedInboxOutcome() }
        let items = stagedItems
        stagedItems = []
        guard !items.isEmpty else { return SharedInboxOutcome() }
        isProcessing = true
        defer { isProcessing = false }

        let manager = SideloadManager.shared
        var outcome = SharedInboxOutcome()
        var importedIPAs: [String] = []
        var importedSources: [String] = []
        var importedFiles: [String] = []
        var importedPairings: [String] = []
        var failedPairings: [String] = []
        var errors: [String] = []
        var installIDs: [UUID] = []
        var installNames: [String] = []

        for item in items {
            switch item.kind {
            case .pairing(let name, let data):
                guard PairingFileKind.of(data: data).isUsable else {
                    failedPairings.append(name)
                    SharedInboxFiles.remove(item.fileURL)
                    continue
                }
                PairingStore.backupCurrent()
                do {
                    try PairingStore.save(data)
                    importedPairings.append(name)
                    SharedInboxFiles.remove(item.fileURL)
                } catch {
                    errors.append("\(name)：保存配对文件失败")
                }

            case .ipa(let name, _):
                while manager.isBusy {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if Task.isCancelled { return outcome }
                }
                let idsBefore = Set(manager.library.map(\.id))
                let ok = await manager.importIPA(from: item.fileURL, autoInstall: false)
                if ok {
                    SharedInboxFiles.remove(item.fileURL)
                    importedIPAs.append(name)
                    if let added = manager.library.first(where: { !idsBefore.contains($0.id) }) {
                        installIDs.append(added.id)
                        installNames.append(added.name)
                    }
                } else {
                    let reason = manager.errorMessage ?? "IPA 无效"
                    manager.errorMessage = nil
                    if moveToSharedFiles(item.fileURL, originalName: name) != nil {
                        errors.append("\(name)：\(reason)，已放入共享文件")
                    } else {
                        SharedInboxFiles.remove(item.fileURL)
                        errors.append("\(name)：\(reason)")
                    }
                }

            case .source(let name, let data):
                do {
                    let source = try manager.importSharedSource(data: data, originalName: name)
                    SharedInboxFiles.remove(item.fileURL)
                    importedSources.append(source.name)
                } catch {
                    let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    errors.append("\(name)：\(reason)")
                }

            case .sharedFile(let name, _):
                if moveToSharedFiles(item.fileURL, originalName: name) != nil {
                    importedFiles.append(name)
                } else {
                    errors.append("\(name)：无法保存到共享文件目录")
                }
            }
        }
        refreshSharedFiles()

        if !importedIPAs.isEmpty {
            outcome.messages.append("已导入 IPA 书库：\(importedIPAs.joined(separator: "、"))")
        }
        if !importedSources.isEmpty {
            outcome.messages.append("已导入软件源：\(importedSources.joined(separator: "、"))")
        }
        if !importedFiles.isEmpty {
            outcome.messages.append("已保存到共享文件：\(importedFiles.joined(separator: "、"))")
        }
        if !importedPairings.isEmpty {
            outcome.messages.append("已导入配对文件：\(importedPairings.joined(separator: "、"))（旧配对已备份）")
        }
        if !failedPairings.isEmpty {
            outcome.messages.append("配对文件无效：\(failedPairings.joined(separator: "、"))")
        }
        if !errors.isEmpty {
            outcome.messages.append("未完成：\n" + errors.joined(separator: "\n"))
        }
        if !installIDs.isEmpty {
            manager.requestInstallChoice(for: installIDs)
            outcome.requestedInstallChoice = true
        }
        return outcome
    }

    /// 取消本次分享导入：删除分享扩展写入的收件箱副本，不执行任何操作。
    func discardPending() {
        for item in stagedItems {
            SharedInboxFiles.remove(item.fileURL)
        }
        stagedItems = []
        refreshSharedFiles()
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
