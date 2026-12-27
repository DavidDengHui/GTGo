import SwiftUI
import UIKit

/// WQ Files 风格的容器入口页：应用数据、应用组、扩展数据、内部守护进程，以及整机根目录。
struct DeviceFilesRootView: View {
    @EnvironmentObject private var router: AppRouter

    private struct Entry: Identifiable {
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let path: String

        var id: String { title }
        var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    }

    private let containerEntries: [Entry] = [
        Entry(title: "应用数据", subtitle: "Data/Application", symbol: "square.grid.2x2.fill",
              tint: Theme.indigo, path: "/private/var/mobile/Containers/Data/Application"),
        Entry(title: "应用组", subtitle: "Shared/AppGroup", symbol: "square.stack.3d.up.fill",
              tint: Theme.purple, path: "/private/var/mobile/Containers/Shared/AppGroup"),
        Entry(title: "扩展数据", subtitle: "Data/PluginKitPlugin", symbol: "puzzlepiece.extension.fill",
              tint: Theme.amber, path: "/private/var/mobile/Containers/Data/PluginKitPlugin"),
        Entry(title: "内部守护进程", subtitle: "Data/InternalDaemon", symbol: "gearshape.2.fill",
              tint: Theme.teal, path: "/private/var/mobile/Containers/Data/InternalDaemon")
    ]

    private let rootEntry = Entry(title: "整机根目录", subtitle: "/",
                                  symbol: "internaldrive.fill", tint: Theme.brown, path: "/")

    var body: some View {
        List {
            Section {
                ForEach(containerEntries) { entry in
                    entryRow(entry)
                }
            } header: {
                Text("容器")
            } footer: {
                Text(SandboxEscape.shared().statusDescription)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("整机") {
                entryRow(rootEntry)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("浏览文件")
        .navigationBarTitleDisplayMode(.large)
    }

    private func entryRow(_ entry: Entry) -> some View {
        Button {
            open(entry)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.symbol)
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
}
