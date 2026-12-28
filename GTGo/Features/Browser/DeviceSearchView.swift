import SwiftUI

struct DeviceSearchView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var model: AppModel
    let query: String

    @State private var results: [FileEntry] = []
    @State private var isSearching = true
    @State private var truncated = false

    private static let roots: [String] = [
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
        "/private/var/mobile/Containers/Data/InternalDaemon",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/private/var/mobile/Media",
        "/private/var/mobile/Library",
        "/private/var/containers/Bundle/Application",
        "/private/var/containers/Data/System",
        "/private/var/containers/Shared/SystemGroup"
    ]

    var body: some View {
        Group {
            if isSearching && results.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .frame(width: 180)
                    Text("正在全盘搜索…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                EmptyHint(symbol: "magnifyingglass", title: "未找到文件", message: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(results) { entry in
                            Button {
                                open(entry)
                            } label: {
                                HStack(spacing: 12) {
                                    FileIcon(entry: entry, size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text(entry.url.path)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 4)
                                    if entry.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("“\(query)” · \(results.count) 项\(truncated ? " · 已达上限" : "")")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("全盘搜索")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: query) {
            await search()
        }
    }

    private func open(_ entry: FileEntry) {
        if entry.isDirectory {
            _ = SandboxEscape.shared().grantAccess(entry.url.path)
            router.path.append(.titledBrowser(entry.url, entry.title))
        } else {
            model.preview(entry)
        }
    }

    private func search() async {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        truncated = false
        let found = await Task.detached(priority: .userInitiated) { () -> (entries: [FileEntry], truncated: Bool) in
            let sandbox = SandboxEscape.shared()
            let fm = FileManager.default
            let limit = 3000
            var hits: [FileEntry] = []
            var truncated = false
            outer: for root in Self.roots {
                if Task.isCancelled { break }
                _ = sandbox.grantAccess(root)
                guard let enumerator = fm.enumerator(
                    at: URL(fileURLWithPath: root, isDirectory: true),
                    includingPropertiesForKeys: Array(FileEntry.resourceKeys),
                    options: [.skipsHiddenFiles],
                    errorHandler: { _, _ in true }
                ) else { continue }
                while let url = enumerator.nextObject() as? URL {
                    if Task.isCancelled { break }
                    guard url.lastPathComponent.localizedCaseInsensitiveContains(keyword) else { continue }
                    guard let entry = try? FileEntry(url: url) else { continue }
                    if hits.count >= limit {
                        truncated = true
                        break outer
                    }
                    hits.append(entry)
                }
            }
            hits.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return (hits, truncated)
        }.value
        guard !Task.isCancelled else { return }
        results = found.entries
        truncated = found.truncated
        isSearching = false
    }
}
