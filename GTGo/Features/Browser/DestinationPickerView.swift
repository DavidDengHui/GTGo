import SwiftUI

enum FileTransferAction: String, Identifiable {
    case copy
    case move
    var id: String { rawValue }
    var title: String { self == .copy ? "复制" : "移动" }
}

/// 选择目标文件夹（复制到 / 移动到）。
struct DestinationPickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let start: URL
    let actionTitle: String
    let onPick: (URL) -> Void

    @State private var path: [URL] = []

    var body: some View {
        CompatURLNavigationStack(path: $path) {
            DestinationFolderList(url: start) { path.append($0) }
                .navigationTitle("\(actionTitle)到…")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("选择此处") {
                            onPick(path.last ?? start)
                            dismiss()
                        }
                        .font(.body.weight(.semibold))
                    }
                }
        } destination: { url in
            DestinationFolderList(url: url) { path.append($0) }
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

}

private struct DestinationFolderList: View {
    @EnvironmentObject private var model: AppModel
    let url: URL
    let onOpen: (URL) -> Void

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    #if DEBUG
    @State private var didDebugPush = false
    #endif

    var body: some View {
        Group {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ScrollView { EmptyHint(symbol: "folder", title: "没有子文件夹", message: "可直接选择此处") }
            } else {
                List(entries) { entry in
                    if #available(iOS 16.0, *) {
                        NavigationLink(value: entry.url) { rowLabel(entry) }
                    } else {
                        Button { onOpen(entry.url) } label: { rowLabel(entry) }
                            .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
            }
        }
        .safeAreaInset(edge: .top) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Text(url.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .task(id: url) {
            isLoading = true
            let list = await model.listEntries(at: url)
            entries = (list ?? []).filter(\.isDirectory).sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            isLoading = false
            #if DEBUG
            if !didDebugPush, ProcessInfo.processInfo.environment["GT_DEST_DEMO_SUBPATH"] != nil,
               let first = entries.first {
                didDebugPush = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onOpen(first.url) }
            }
            #endif
        }
    }

    private func rowLabel(_ entry: FileEntry) -> some View {
        HStack(spacing: 10) {
            FileIcon(entry: entry)
            Text(entry.title).lineLimit(1).truncationMode(.middle)
        }
    }
}
