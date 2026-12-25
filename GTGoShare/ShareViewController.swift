import UIKit

final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let doneButton = UIButton(type: .system)
    private var didStart = false

    private let appGroupBaseID = "group.com.ddh.GTGo"
    private let inboxFolderName = "ShareInbox"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 0, height: 168)

        titleLabel.text = "通广铁"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textAlignment = .center

        statusLabel.text = "正在读取分享的文件…"
        statusLabel.font = .systemFont(ofSize: 14)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center

        spinner.startAnimating()
        doneButton.setTitle("完成", for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneButton.addTarget(self, action: #selector(finish), for: .touchUpInside)
        doneButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [titleLabel, spinner, statusLabel, doneButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        Task { await processSharedItems() }
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func showError(_ message: String) {
        spinner.stopAnimating()
        statusLabel.text = message
        statusLabel.textColor = .systemRed
        doneButton.isHidden = false
    }

    private func processSharedItems() async {
        let providers = collectProviders()
        guard !providers.isEmpty else {
            showError("没有收到可导入的文件，请重试。")
            return
        }
        guard let inbox = inboxDirectory() else {
            showError("无法访问共享目录。当前签名未包含可用的 App Group（group.com.ddh.GTGo 或其团队后缀）；请用 GTGo 重新安装，或在 SideStore 安装时选择「Keep App Extensions (Register App ID for Each Extension)」。")
            return
        }

        var savedCount = 0
        var failures: [String] = []
        for provider in providers {
            do {
                let loaded = try await loadFile(from: provider)
                defer { try? FileManager.default.removeItem(at: loaded.url) }
                let fileName = safeFileName(loaded.fileName, fallbackURL: loaded.url)
                let destination = inbox.appendingPathComponent("\(UUID().uuidString)__\(fileName)")
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: loaded.url, to: destination)
                savedCount += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }

        if savedCount == 0 {
            let detail = failures.first ?? "无法读取分享内容"
            showError("导入失败：\(detail)")
            return
        }

        spinner.stopAnimating()
        statusLabel.textColor = .secondaryLabel
        if let url = URL(string: "gtgo://shared") {
            extensionContext?.open(url) { [weak self] opened in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if opened {
                        self.statusLabel.text = "已发送 \(savedCount) 个文件，正在打开通广铁…"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                            self?.finish()
                        }
                    } else {
                        self.promptOpenApp(savedCount: savedCount)
                    }
                }
            }
        } else {
            promptOpenApp(savedCount: savedCount)
        }
    }

    private func promptOpenApp(savedCount: Int) {
        statusLabel.text = "已保存 \(savedCount) 个文件\n请打开通广铁完成导入"
        doneButton.isHidden = false
    }

    private func collectProviders() -> [NSItemProvider] {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var providers: [NSItemProvider] = []
        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier("public.file-url")
                    || provider.hasItemConformingToTypeIdentifier("public.data")
                    || provider.hasItemConformingToTypeIdentifier("public.item")
                    || provider.hasItemConformingToTypeIdentifier("public.image")
                    || provider.hasItemConformingToTypeIdentifier("public.url") {
                    providers.append(provider)
                }
            }
        }
        return providers
    }

    /// 从嵌入式 provisioning profile 读取实际 App Group（SideStore 等会给标识追加 .TEAMID 后缀）。
    private func embeddedAppGroupIdentifiers() -> [String] {
        guard let profileURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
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

    private func appGroupIdentifiers() -> [String] {
        var result = embeddedAppGroupIdentifiers()
        if !result.contains(where: { $0.lowercased() == appGroupBaseID.lowercased() }) {
            result.append(appGroupBaseID)
        }
        return result
    }

    private func sharedContainerURL() -> URL? {
        let base = appGroupBaseID.lowercased()
        let candidates = appGroupIdentifiers().filter {
            $0.lowercased() == base || $0.lowercased().hasPrefix(base + ".")
        } + [appGroupBaseID]
        for identifier in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return url
            }
        }
        return nil
    }

    private func inboxDirectory() -> URL? {
        guard let container = sharedContainerURL() else {
            return nil
        }
        let dir = container.appendingPathComponent(inboxFolderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            return dir
        } catch {
            return nil
        }
    }

    private struct LoadedFile {
        let url: URL
        let fileName: String?
    }

    private enum ShareLoadError: LocalizedError {
        case unsupported
        case empty

        var errorDescription: String? {
            switch self {
            case .unsupported: return "不支持的文件类型"
            case .empty: return "分享内容为空"
            }
        }
    }

    private func loadFile(from provider: NSItemProvider) async throws -> LoadedFile {
        if provider.hasItemConformingToTypeIdentifier("public.file-url") {
            if let loaded = try? await loadURLItem(provider: provider, typeIdentifier: "public.file-url") {
                return loaded
            }
        }
        return try await loadFileRepresentation(provider: provider)
    }

    private func loadURLItem(provider: NSItemProvider, typeIdentifier: String) async throws -> LoadedFile {
        let url: URL = try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let url = item as? NSURL {
                    continuation.resume(returning: url as URL)
                } else {
                    continuation.resume(throwing: ShareLoadError.unsupported)
                }
            }
        }
        guard url.isFileURL else { throw ShareLoadError.unsupported }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("gtgo-share-\(UUID().uuidString)-\(url.lastPathComponent)")
        if FileManager.default.fileExists(atPath: temp.path) {
            try? FileManager.default.removeItem(at: temp)
        }
        try FileManager.default.copyItem(at: url, to: temp)
        return LoadedFile(url: temp, fileName: provider.suggestedName ?? url.lastPathComponent)
    }

    private func loadFileRepresentation(provider: NSItemProvider) async throws -> LoadedFile {
        try await withCheckedThrowingContinuation { continuation in
            let preferredTypes = ["public.data", "public.item", "public.image"]
            guard let loadType = preferredTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
                continuation.resume(throwing: ShareLoadError.unsupported)
                return
            }
            provider.loadFileRepresentation(forTypeIdentifier: loadType) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(throwing: ShareLoadError.empty)
                    return
                }
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("gtgo-share-\(UUID().uuidString)-\(url.lastPathComponent)")
                do {
                    if FileManager.default.fileExists(atPath: temp.path) {
                        try? FileManager.default.removeItem(at: temp)
                    }
                    try FileManager.default.copyItem(at: url, to: temp)
                    continuation.resume(returning: LoadedFile(url: temp, fileName: provider.suggestedName ?? url.lastPathComponent))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func safeFileName(_ raw: String?, fallbackURL: URL) -> String {
        var name = (raw ?? fallbackURL.lastPathComponent)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." {
            name = "分享文件-\(Int(Date().timeIntervalSince1970))"
        }
        if !name.contains(".") {
            let ext = fallbackURL.pathExtension
            if !ext.isEmpty { name += ".\(ext)" }
        }
        return name
    }
}
