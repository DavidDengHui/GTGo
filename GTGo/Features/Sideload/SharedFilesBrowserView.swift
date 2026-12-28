import SwiftUI

struct SharedFileLocation: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let url: URL
}

struct SharedFileSection: Identifiable {
    let id: String
    let title: String
    let locations: [SharedFileLocation]
}

/// 汇总 GTGo 自身接收、存档和备份的全部文件目录。
struct SharedFilesBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [SharedFileSection] = []
    @State private var path: [Route] = []

    var body: some View {
        CompatRouteNavigationStack(path: $path) {
            List {
                if sections.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在汇总共享与备份目录…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    ForEach(sections) { section in
                        Section(section.title) {
                            ForEach(section.locations) { location in
                                Button {
                                    path.append(.titledBrowser(location.url, location.title))
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: location.symbol)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 30, height: 30)
                                            .background(Theme.teal, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(location.title)
                                                .foregroundStyle(.primary)
                                            Text(location.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        Spacer(minLength: 8)
                                        Text("\(itemCount(at: location.url))")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("shared-location-\(location.title)")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("共享文件")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        } destination: { route in
            ExternalBrowserRouteDestination(route: route, path: $path, onClose: { dismiss() })
        }
        .task { buildSections() }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }

    private func itemCount(at url: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.count
    }

    @MainActor
    private func buildSections() {
        SharedInboxStore.shared.refreshSharedFiles()
        let fm = FileManager.default
        func prepared(_ url: URL?) -> URL? {
            guard let url else { return nil }
            if !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: url, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete,
                                                     .posixPermissions: 0o700])
            }
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue ? url : nil
        }
        let sharedFiles = prepared(try? LocalStore.directory(SharedInboxConstants.sharedFilesFolderName))
        let shareInbox = prepared(SharedInboxFiles.groupDirectory)
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first
        let sideloadRoot = try? SideloadStore.rootDirectory()
        let ipaDir = prepared(try? SideloadStore.ipaDirectory())
        let appBackups = prepared(try? SideloadStore.appBackupsDirectory())
        let sourceFiles = prepared(sideloadRoot?.appendingPathComponent("SourceFiles", isDirectory: true))
        let profiles = prepared(sideloadRoot?.appendingPathComponent("RefreshedProfiles", isDirectory: true))
        let docsBackups = prepared(documents?.appendingPathComponent("GTGoAppBackups", isDirectory: true))
        let subApps = prepared(try? SubAppStore.rootDirectory())
        let libraryDirectory = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
        let cachesDirectory = prepared(libraryDirectory?.appendingPathComponent("Caches", isDirectory: true))
        let appSupportDirectory = prepared(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let iconCacheDirectory = prepared(appSupportDirectory?.appendingPathComponent("GTGoAppIcons", isDirectory: true))
        let tempDirectory = prepared(URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))

        var result: [SharedFileSection] = []
        func addSection(_ id: String, _ title: String, _ entries: [(String, String, String, URL?)]) {
            let locations = entries.compactMap { item -> SharedFileLocation? in
                guard let url = item.3 else { return nil }
                return SharedFileLocation(id: url.path, title: item.0, subtitle: item.1, symbol: item.2, url: url)
            }
            if !locations.isEmpty {
                result.append(SharedFileSection(id: id, title: title, locations: locations))
            }
        }

        addSection("receive", "接收与分享", [
            ("共享文件", "系统分享与导入保存的文件", "tray.and.arrow.down.fill", sharedFiles),
            ("分享收件箱", "分享扩展待处理的临时文件", "tray.fill", shareInbox)
        ])
        addSection("packages", "安装包与备份", [
            ("IPA 书库存档", "侧载书库中的 IPA 文件", "shippingbox.fill", ipaDir),
            ("已签应用副本", "续签缓存的应用包", "app.badge.checkmark", appBackups),
            ("应用 ZIP 备份", "Documents/GTGoAppBackups 中的备份", "archivebox.fill", docsBackups),
            ("软件源缓存", "软件源 JSON 存档", "doc.text.fill", sourceFiles)
        ])
        addSection("runtime", "续签与子应用", [
            ("续签描述文件", "本机续签缓存的描述文件", "checkmark.seal.fill", profiles),
            ("子应用与数据", "子应用安装包与数据", "square.grid.2x2.fill", subApps)
        ])
        addSection("documents", "其他 GTGo 文件", [
            ("文稿目录", "Documents 目录", "folder.fill", prepared(documents)),
            ("应用图标缓存", "GTGoAppIcons 本地图标缓存", "photo.on.rectangle.angled", iconCacheDirectory),
            ("应用支持", "Application Support 数据与缓存", "square.stack.3d.up.fill", appSupportDirectory),
            ("本地缓存", "Library/Caches 缓存", "internaldrive.fill", cachesDirectory),
            ("临时文件", "tmp 临时目录", "clock.arrow.circlepath", tempDirectory)
        ])
        sections = result
    }
}

private struct ExternalBrowserPresentationModifier: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content
            .overlay {
                BusyOverlay(isVisible: model.isBusy, text: model.busyText)
            }
            .sheet(item: $model.share) { payload in
                ShareSheet(items: payload.urls) { model.finishShare() }
                    .compatSheetDetentsMediumLarge()
            }
            .sheet(item: $model.info) { payload in
                FileInfoView(info: payload.info)
                    .environmentObject(model)
            }
            .quickLookPreview($model.previewURL)
            .fullScreenCover(item: $model.previewImage, onDismiss: { model.finishPreviewImage() }) { payload in
                InteractivePreviewView(payload: payload)
                    .environmentObject(model)
            }
            .alert(item: $model.alert) { payload in
                if let actionTitle = payload.actionTitle, let action = payload.action {
                    return Alert(
                        title: Text(payload.title),
                        message: Text(payload.message),
                        primaryButton: .default(Text(actionTitle), action: action),
                        secondaryButton: Alert.Button.cancel(Text("取消"), action: { payload.onCancel?() })
                    )
                }
                return Alert(
                    title: Text(payload.title),
                    message: Text(payload.message),
                    dismissButton: .default(Text("好"))
                )
            }
    }
}

extension View {
    func externalBrowserPresentation(model: AppModel) -> some View {
        modifier(ExternalBrowserPresentationModifier(model: model))
    }
}

/// 供独立弹层下的 BrowserView 使用的本地路由目标（避免修改主 Tab 的 router.path）。
struct ExternalBrowserRouteDestination: View {
    let route: Route
    let model: AppModel?
    @Binding var path: [Route]
    var onClose: (() -> Void)? = nil

    init(route: Route, model: AppModel? = nil, path: Binding<[Route]>, onClose: (() -> Void)? = nil) {
        self.route = route
        self.model = model
        self._path = path
        self.onClose = onClose
    }

    var body: some View {
        Group {
            switch route {
            case .browser(let url):
                destinationBrowser(url: url, title: nil)
            case .titledBrowser(let url, let title):
                destinationBrowser(url: url, title: title)
            case .browserHighlight(let url, let targetID):
                if let model {
                    BrowserView(url: url, highlightID: targetID, onOpenRoute: { path.append($0) })
                        .environmentObject(model)
                        .environmentObject(AppRouter.shared)
                } else {
                    ExternalDirectoryBrowser(url: url, title: url.lastPathComponent, path: $path, onClose: onClose)
                }
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func destinationBrowser(url: URL, title: String?) -> some View {
        if let model {
            BrowserView(url: url, onOpenRoute: { path.append($0) }, titleOverride: title)
                .environmentObject(model)
                .environmentObject(AppRouter.shared)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if let onClose {
                            Button("完成") { onClose() }
                        }
                    }
                }
        } else {
            ExternalDirectoryBrowser(url: url, title: title ?? url.lastPathComponent,
                                     path: $path, onClose: onClose)
        }
    }
}

/// 为共享文件入口中的任意目录创建独立数据模型并复用 BrowserView。
private struct ExternalDirectoryBrowser: View {
    let url: URL
    let title: String
    @Binding var path: [Route]
    var onClose: (() -> Void)? = nil
    @StateObject private var model: AppModel

    init(url: URL, title: String, path: Binding<[Route]>, onClose: (() -> Void)? = nil) {
        self.url = url
        self.title = title
        self._path = path
        self.onClose = onClose
        _model = StateObject(wrappedValue: AppModel(externalContainerURL: url, title: title))
    }

    var body: some View {
        Group {
            if model.mode == .unavailable {
                VStack(spacing: 14) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("无法访问：\(SandboxEscape.shared().statusDescription)")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding(28)
            } else {
                BrowserView(url: url, onOpenRoute: { path.append($0) }, titleOverride: title)
                    .environmentObject(model)
                    .environmentObject(AppRouter.shared)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if let onClose {
                    Button("完成") { onClose() }
                }
            }
        }
        .externalBrowserPresentation(model: model)
    }
}
