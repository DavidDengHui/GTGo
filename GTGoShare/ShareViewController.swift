import UIKit

private struct ShareTargetManifestItem: Codable {
    let bundleIdentifier: String
    let name: String
    let iconFileName: String?
}

private struct SharePendingTargetRequest: Codable {
    let targetBundleID: String?
    let targetName: String?
    let createdAt: Date
}

private struct ShareReceiverTarget {
    let bundleIdentifier: String?
    let name: String
    let subtitle: String
    let iconFileName: String?
    let isMain: Bool
}

private final class ShareTargetRow: UIControl {
    init(target: ShareReceiverTarget, icon: UIImage?) {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: 60).isActive = true

        let iconContainer = UIView()
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.layer.cornerRadius = 12
        iconContainer.layer.cornerCurve = .continuous
        iconContainer.clipsToBounds = true
        iconContainer.widthAnchor.constraint(equalToConstant: 44).isActive = true
        iconContainer.heightAnchor.constraint(equalToConstant: 44).isActive = true
        if let icon {
            let imageView = UIImageView(image: icon)
            imageView.contentMode = .scaleAspectFill
            imageView.translatesAutoresizingMaskIntoConstraints = false
            iconContainer.addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: iconContainer.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: iconContainer.trailingAnchor),
                imageView.topAnchor.constraint(equalTo: iconContainer.topAnchor),
                imageView.bottomAnchor.constraint(equalTo: iconContainer.bottomAnchor)
            ])
        } else {
            iconContainer.backgroundColor = target.isMain ? .systemBlue : .systemGray
            let label = UILabel()
            label.text = String(target.name.prefix(1)).uppercased()
            label.font = .systemFont(ofSize: 18, weight: .bold)
            label.textColor = .white
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            iconContainer.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor)
            ])
        }

        let titleLabel = UILabel()
        titleLabel.text = target.name
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail

        let subtitleLabel = UILabel()
        subtitleLabel.text = target.subtitle
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.widthAnchor.constraint(equalToConstant: 10).isActive = true
        chevron.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let stack = UIStackView(arrangedSubviews: [iconContainer, textStack, chevron])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 12
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.45 }
    }
}

final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let hintLabel = UILabel()
    private let scrollView = UIScrollView()
    private let listStack = UIStackView()
    private let statusRow = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private var scrollHeightConstraint: NSLayoutConstraint?
    private var targets: [ShareReceiverTarget] = []
    private var providers: [NSItemProvider] = []
    private var didStart = false
    private var isSending = false

    private let appGroupBaseID = "group.com.ddh.GTGo"
    private let inboxFolderName = "ShareInbox"
    private let shareTargetsFolderName = "ShareTargets"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 0, height: 310)
        buildLayout()
        targets = loadTargets()
        rebuildTargetList()
        providers = collectProviders()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        if providers.isEmpty {
            providers = collectProviders()
        }
        if providers.isEmpty {
            showError("没有收到可分享的文件，请重试。")
        }
    }

    private func buildLayout() {
        titleLabel.text = "分享到 GT Go"
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textAlignment = .left

        hintLabel.text = "选择由本体接收，或直接发送到子应用并自动打开"
        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .left

        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false

        listStack.axis = .vertical
        listStack.spacing = 8
        listStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: scrollView.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            listStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let heightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 128)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        scrollHeightConstraint = heightConstraint

        spinner.hidesWhenStopped = true
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 8
        statusRow.addArrangedSubview(spinner)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.isHidden = true

        doneButton.setTitle("完成", for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneButton.addTarget(self, action: #selector(finish), for: .touchUpInside)
        doneButton.isHidden = true

        let rootStack = UIStackView(arrangedSubviews: [titleLabel, hintLabel, scrollView, statusRow, doneButton])
        rootStack.axis = .vertical
        rootStack.spacing = 10
        rootStack.alignment = .fill
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            rootStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16)
        ])
    }

    private func rebuildTargetList() {
        listStack.arrangedSubviews.forEach {
            listStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for target in targets {
            let row = ShareTargetRow(target: target, icon: iconImage(for: target))
            row.addAction(UIAction { [weak self] _ in
                self?.select(target: target)
            }, for: .touchUpInside)
            listStack.addArrangedSubview(row)
        }
        let rowCount = max(targets.count, 1)
        let listHeight = CGFloat(rowCount) * 60 + CGFloat(max(rowCount - 1, 0)) * 8
        // 旧系统按 preferredContentSize 给出紧凑高度；新系统分享面板通常是整页，内容统一顶部对齐。
        let visibleHeight = min(listHeight, 340)
        scrollHeightConstraint?.constant = visibleHeight
        preferredContentSize = CGSize(width: 0, height: min(168 + visibleHeight, 540))
        view.layoutIfNeeded()
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func select(target: ShareReceiverTarget) {
        guard !isSending else { return }
        if providers.isEmpty {
            providers = collectProviders()
        }
        guard !providers.isEmpty else {
            showError("没有收到可分享的文件，请重试。")
            return
        }
        isSending = true
        setBusy(text: "正在发送 \(providers.count) 个文件到「\(target.name)」…")
        Task { @MainActor [weak self] in
            await self?.send(to: target)
        }
    }

    private func setBusy(text: String) {
        statusRow.isHidden = false
        spinner.startAnimating()
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = text
        doneButton.isHidden = true
        listStack.isUserInteractionEnabled = false
        listStack.alpha = 0.45
    }

    private func showError(_ message: String) {
        isSending = false
        spinner.stopAnimating()
        statusRow.isHidden = false
        statusLabel.textColor = .systemRed
        statusLabel.text = message
        doneButton.isHidden = false
        listStack.isUserInteractionEnabled = false
        listStack.alpha = 0.45
    }

    private func promptOpenApp(savedCount: Int, target: ShareReceiverTarget) {
        isSending = false
        spinner.stopAnimating()
        statusRow.isHidden = false
        statusLabel.textColor = .secondaryLabel
        if target.isMain {
            statusLabel.text = "已保存 \(savedCount) 个文件\n请打开 GT Go 完成导入"
        } else {
            statusLabel.text = "已保存 \(savedCount) 个文件\n请打开 GT Go，将自动启动「\(target.name)」"
        }
        doneButton.isHidden = false
    }

    private func send(to target: ShareReceiverTarget) async {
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

        guard savedCount > 0 else {
            let detail = failures.first ?? "无法读取分享内容"
            showError("导入失败：\(detail)")
            return
        }

        // 写入接收目标：本体接收时清除目标，子应用接收时记录 Bundle ID。
        if let targetID = target.bundleIdentifier, !targetID.isEmpty {
            let request = SharePendingTargetRequest(targetBundleID: targetID,
                                                    targetName: target.name,
                                                    createdAt: Date())
            if let url = pendingTargetURL(), let data = try? JSONEncoder().encode(request) {
                try? data.write(to: url, options: .atomic)
            }
        } else {
            clearPendingTarget()
        }

        spinner.stopAnimating()
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = "正在打开 GT Go…"

        guard let openURL = URL(string: "gtgo://shared") else {
            promptOpenApp(savedCount: savedCount, target: target)
            return
        }
        GTShareLauncher.openHostApp(with: openURL) { [weak self] opened in
            guard let self else { return }
            if opened {
                self.statusLabel.text = "正在打开 GT Go…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    self?.finish()
                }
            } else {
                self.extensionContext?.open(openURL) { fallbackOpened in
                    DispatchQueue.main.async {
                        if fallbackOpened {
                            self.statusLabel.text = "正在打开 GT Go…"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                                self?.finish()
                            }
                        } else {
                            self.promptOpenApp(savedCount: savedCount, target: target)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 目标清单 / App Group

    private func loadTargets() -> [ShareReceiverTarget] {
        var result: [ShareReceiverTarget] = [
            ShareReceiverTarget(bundleIdentifier: nil,
                                name: "GT Go",
                                subtitle: "本体接收 · 打开导入确认窗口",
                                iconFileName: nil,
                                isMain: true)
        ]
        for item in loadManifest() where !item.bundleIdentifier.isEmpty {
            if item.bundleIdentifier.caseInsensitiveCompare("com.ddh.GTGo") == .orderedSame { continue }
            result.append(ShareReceiverTarget(bundleIdentifier: item.bundleIdentifier,
                                              name: item.name,
                                              subtitle: "子应用 · 自动启动并接收文件",
                                              iconFileName: item.iconFileName,
                                              isMain: false))
        }
        return result
    }

    private func loadManifest() -> [ShareTargetManifestItem] {
        guard let url = targetsDirectoryURL()?.appendingPathComponent("apps.json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([ShareTargetManifestItem].self, from: data) else {
            return []
        }
        return items
    }

    private func iconImage(for target: ShareReceiverTarget) -> UIImage? {
        if target.isMain, let icon = UIImage(named: "ShareHostIcon") {
            return icon
        }
        guard let fileName = target.iconFileName, !fileName.isEmpty,
              let iconsDirectory = targetsDirectoryURL()?.appendingPathComponent("icons", isDirectory: true) else {
            return nil
        }
        return UIImage(contentsOfFile: iconsDirectory.appendingPathComponent(fileName).path)
    }

    private func targetsDirectoryURL() -> URL? {
        guard let container = sharedContainerURL() else { return nil }
        let dir = container.appendingPathComponent(shareTargetsFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    private func pendingTargetURL() -> URL? {
        targetsDirectoryURL()?.appendingPathComponent("pending.json")
    }

    private func clearPendingTarget() {
        guard let url = pendingTargetURL() else { return }
        try? FileManager.default.removeItem(at: url)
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

    // MARK: - 读取分享内容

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
