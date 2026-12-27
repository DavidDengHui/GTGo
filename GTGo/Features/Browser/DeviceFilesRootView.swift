import SwiftUI
import UIKit

/// WQ Files 风格的容器与目录入口页。
struct DeviceFilesRootView: View {
    @EnvironmentObject private var router: AppRouter

    private struct Entry: Identifiable, Hashable {
        let title: String
        let subtitle: String
        let symbol: String
        let tintKey: String
        let path: String

        var id: String { title }
        var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

        var tint: Color {
            switch tintKey {
            case "indigo": return Theme.indigo
            case "purple": return Theme.purple
            case "amber": return Theme.amber
            case "teal": return Theme.teal
            case "brown": return Theme.brown
            default: return Theme.accent
            }
        }
    }

    private let coreEntries: [Entry] = [
        Entry(title: "应用数据", subtitle: "Data/Application", symbol: "square.grid.2x2.fill",
              tintKey: "indigo", path: "/private/var/mobile/Containers/Data/Application"),
        Entry(title: "应用组", subtitle: "Shared/AppGroup", symbol: "square.stack.3d.up.fill",
              tintKey: "purple", path: "/private/var/mobile/Containers/Shared/AppGroup"),
        Entry(title: "扩展数据", subtitle: "Data/PluginKitPlugin", symbol: "puzzlepiece.extension.fill",
              tintKey: "amber", path: "/private/var/mobile/Containers/Data/PluginKitPlugin"),
        Entry(title: "内部守护进程", subtitle: "Data/InternalDaemon", symbol: "gearshape.2.fill",
              tintKey: "teal", path: "/private/var/mobile/Containers/Data/InternalDaemon")
    ]

    private let specialCandidates: [Entry] = [
        Entry(title: "设备媒体", subtitle: "Media", symbol: "photo.on.rectangle.fill",
              tintKey: "teal", path: "/private/var/mobile/Media"),
        Entry(title: "系统与用户数据", subtitle: "Library", symbol: "books.vertical.fill",
              tintKey: "purple", path: "/private/var/mobile/Library"),
        Entry(title: "用户数据", subtitle: "mobile", symbol: "house.fill",
              tintKey: "indigo", path: "/private/var/mobile"),
        Entry(title: "应用与共享容器", subtitle: "Containers", symbol: "square.stack.3d.up.fill",
              tintKey: "teal", path: "/private/var/mobile/Containers"),
        Entry(title: "应用包", subtitle: "Bundle/Application", symbol: "app.fill",
              tintKey: "amber", path: "/private/var/containers/Bundle/Application"),
        Entry(title: "系统数据", subtitle: "Data/System", symbol: "cpu.fill",
              tintKey: "brown", path: "/private/var/containers/Data/System"),
        Entry(title: "系统应用组", subtitle: "Shared/SystemGroup", symbol: "person.2.fill",
              tintKey: "purple", path: "/private/var/containers/Shared/SystemGroup"),
        Entry(title: "应用包与系统容器", subtitle: "containers", symbol: "shippingbox.fill",
              tintKey: "brown", path: "/private/var/containers")
    ]

    private let rootEntry = Entry(title: "整机根目录", subtitle: "/", symbol: "internaldrive.fill",
                                  tintKey: "brown", path: "/")

    @State private var extraEntries: [Entry] = []
    @State private var isDetectingExtras = true

    var body: some View {
        List {
            Section {
                ForEach(coreEntries) { entry in
                    entryRow(entry)
                }
                ForEach(extraEntries) { entry in
                    entryRow(entry)
                }
                if isDetectingExtras {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在检测其他可用目录…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                entryRow(rootEntry)
            } header: {
                Text("目录")
            } footer: {
                Text(SandboxEscape.shared().available
                     ? "经 hotd0g 访问容器与系统目录。"
                     : "请先在设置选择 hotd0g 载体。")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("浏览文件")
        .navigationBarTitleDisplayMode(.large)
        .task { await detectExtraEntries() }
    }

    private func entryRow(_ entry: Entry) -> some View {
        Button {
            open(entry)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: UIImage(systemName: entry.symbol) != nil ? entry.symbol : "folder.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(entry.tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .foregroundStyle(.primary)
                    Text(entry.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("device-entry-\(entry.title)")
        .contextMenu {
            Button {
                UIPasteboard.general.string = entry.path
            } label: {
                Label("复制路径", systemImage: "doc.on.doc")
            }
        }
    }

    private func open(_ entry: Entry) {
        _ = SandboxEscape.shared().grantAccess(entry.path)
        router.path.append(.titledBrowser(entry.url, entry.title))
    }

    @MainActor
    private func detectExtraEntries() async {
        let candidates = specialCandidates
        let accessiblePaths = await Task.detached(priority: .utility) {
            Set(candidates.map(\.path).filter { DeviceStorageService.canBrowseDirectory($0) })
        }.value
        extraEntries = candidates.filter { accessiblePaths.contains($0.path) }
        isDetectingExtras = false
    }
}
