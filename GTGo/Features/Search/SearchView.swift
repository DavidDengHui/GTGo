import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    private enum TypeFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case image = "图片"
        case video = "视频"
        case audio = "音频"
        case doc = "文档"
        case sheet = "表格"
        case archive = "压缩包"
        case other = "其他"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .image: return "photo"
            case .video: return "video"
            case .audio: return "music.note"
            case .doc: return "doc.text"
            case .sheet: return "tablecells"
            case .archive: return "archivebox"
            case .other: return "doc"
            }
        }
    }

    private enum SourceFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case process = "流程/邮件"
        case folder = "聊天文件夹"
        case download = "下载缓存"
        case chat = "聊天文件"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .process: return "doc.text"
            case .folder: return "folder"
            case .download: return "arrow.down.circle"
            case .chat: return "bubble.left.and.bubble.right"
            }
        }
    }

    private enum SearchLimit: Int, CaseIterable, Identifiable {
        case thousand = 1000
        case tenThousand = 10000
        case hundredThousand = 100000
        case unlimited = 0

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .thousand: return "1,000"
            case .tenThousand: return "10,000"
            case .hundredThousand: return "100,000"
            case .unlimited: return "无限制"
            }
        }

        var symbol: String { self == .unlimited ? "infinity" : "number" }
    }

    private enum SearchSortKey: String, CaseIterable, Identifiable {
        case name, date, size, kind
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: return "名称"
            case .date: return "修改时间"
            case .size: return "大小"
            case .kind: return "种类"
            }
        }
        var symbol: String {
            switch self {
            case .name: return "textformat"
            case .date: return "clock"
            case .size: return "arrow.up.arrow.down"
            case .kind: return "square.grid.2x2"
            }
        }
    }

    @AppStorage("gt.searchLimit") private var searchLimitRaw = 1000
    @AppStorage("gt.searchSortKey") private var sortKeyRaw = "name"
    @AppStorage("gt.searchSortAscending") private var sortAscending = true

    @State private var query: String = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["GT_DEMO_QUERY"] ?? ""
        #else
        return ""
        #endif
    }()
    @State private var results: [SearchHit] = []
    @State private var allHits: [SearchHit]?
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var browseAll = false
    @State private var typeFilter: TypeFilter = .all
    @State private var sourceFilter: SourceFilter = .all
    @State private var debounce: Task<Void, Never>?
    @State private var selection: Set<String> = []
    @State private var selectionMode = false
    @State private var truncated = false
    @State private var transferAction: FileTransferAction?
    @State private var transferEntries: [FileEntry] = []
    @State private var deleteEntries: [FileEntry] = []
    @State private var showDeleteConfirm = false
    @State private var batchMessage: String?
    @State private var showBatchMessage = false
    @State private var mergeRequest: SearchMergeRequest?

    private var searchLimitValue: Int? {
        searchLimitRaw == 0 ? nil : searchLimitRaw
    }

    private var visibleResults: [SearchHit] {
        let filtered = results.filter { matchesType($0.entry) && matchesSource($0.entry) }
        let key = SearchSortKey(rawValue: sortKeyRaw) ?? .name
        let ascending = sortAscending
        return filtered.sorted { lhs, rhs in
            if lhs.entry.isDirectory != rhs.entry.isDirectory { return lhs.entry.isDirectory }
            let order: ComparisonResult
            switch key {
            case .name: order = lhs.entry.name.localizedStandardCompare(rhs.entry.name)
            case .date:
                let l = lhs.entry.modifiedAt ?? .distantPast
                let r = rhs.entry.modifiedAt ?? .distantPast
                order = l == r ? lhs.entry.name.localizedStandardCompare(rhs.entry.name) : (l < r ? .orderedAscending : .orderedDescending)
            case .size:
                let l = lhs.entry.size ?? 0
                let r = rhs.entry.size ?? 0
                order = l == r ? lhs.entry.name.localizedStandardCompare(rhs.entry.name) : (l < r ? .orderedAscending : .orderedDescending)
            case .kind:
                let l = lhs.entry.pathExtension
                let r = rhs.entry.pathExtension
                order = l == r ? lhs.entry.name.localizedStandardCompare(rhs.entry.name) : l.localizedStandardCompare(r)
            }
            if order == .orderedSame { return lhs.id < rhs.id }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private var rows: [NativeListRowItem] {
        visibleResults.map { hit in
            NativeListRowItem(
                id: hit.entry.id,
                title: hit.entry.name,
                subtitle: "\(hit.relativePath) · \(FileKind.description(for: hit.entry)) · \(Format.bytes(hit.entry.size))",
                monospacedSubtitle: true,
                symbol: FileKind.symbol(for: hit.entry),
                tint: UIColor(FileKind.tint(for: hit.entry)),
                showsChevron: hit.entry.isDirectory
            )
        }
    }

    var body: some View {
        Group {
            if isSearching && visibleResults.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleResults.isEmpty {
                placeholder
            } else {
                NativeSelectionListView(
                    rows: rows,
                    caption: (browseAll ? "所有文件 · \(visibleResults.count)" : "\(visibleResults.count) 个结果") + (truncated ? " · 已达上限" : ""),
                    accessibilityPrefix: "srow-",
                    editing: selectionMode,
                    selection: $selection,
                    onOpen: { id in open(id) },
                    menuActions: { id in menuActions(for: id) }
                )
            }
        }
        .navigationTitle("广铁通搜索")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: browseAll ? "在所有文件中过滤" : "搜索文件名")
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleResults.map(\.entry.id) }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(browseAll ? "返回搜索" : "所有文件") {
                    browseAll.toggle()
                    scheduleSearch(query, immediate: true)
                }
                .font(.footnote.weight(.semibold))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                typeMenu
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                sourceMenu
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                searchOptionsMenu
            }
        }
        .nativeBottomBar {
            if !selection.isEmpty {
                SelectionActionBar(
                    count: selectedEntries.count,
                    namesText: selectedEntries.map(\.name).joined(separator: "\n"),
                    pathsText: selectedEntries.map { $0.url.path }.joined(separator: "\n"),
                    onShare: {
                        let chosen = selectedEntries
                        clearSelection()
                        UISelectionFeedbackGenerator().selectionChanged()
                        model.share(chosen)
                    },
                    onCopy: {
                        transferEntries = selectedEntries
                        transferAction = .copy
                    },
                    onMove: {
                        transferEntries = selectedEntries
                        transferAction = .move
                    },
                    onDelete: {
                        deleteEntries = selectedEntries
                        showDeleteConfirm = true
                    }
                )
            }
        }
        .sheet(item: $transferAction) { action in
            let entries = transferEntries
            DestinationPickerView(start: transferStart, actionTitle: action.title) { folder in
                transferAction = nil
                let conflicts = model.folderCollisions(entries, in: folder)
                if conflicts.isEmpty {
                    Task { await performTransfer(action, entries: entries, folder: folder, merge: false) }
                } else {
                    let pending = SearchMergeRequest(action: action, entries: entries, destination: folder, conflicts: conflicts)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { mergeRequest = pending }
                }
            }
        }
        .confirmationDialog(
            "目标位置已有同名文件夹？",
            isPresented: Binding(
                get: { mergeRequest != nil },
                set: { if !$0 { mergeRequest = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let request = mergeRequest {
                Button("合并并替换") {
                    let current = request
                    mergeRequest = nil
                    Task { await performTransfer(current.action, entries: current.entries, folder: current.destination, merge: true) }
                }
                Button("保留两者") {
                    let current = request
                    mergeRequest = nil
                    Task { await performTransfer(current.action, entries: current.entries, folder: current.destination, merge: false) }
                }
            }
            Button("取消", role: .cancel) { mergeRequest = nil }
        } message: {
            if let request = mergeRequest {
                Text("将合并以下同名文件夹：\(request.conflicts.prefix(3).joined(separator: "、"))\(request.conflicts.count > 3 ? " 等" : "")。替换的文件会先备份。")
            }
        }
        .confirmationDialog(
            "删除选中的 \(deleteEntries.count) 项？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("移到最近删除") {
                let entries = deleteEntries
                Task { await performDelete(entries, permanently: false) }
            }
            Button("永久删除", role: .destructive) {
                let entries = deleteEntries
                Task { await performDelete(entries, permanently: true) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("移到最近删除后可在「最近删除」恢复；永久删除无法恢复。")
        }
        .alert("操作完成", isPresented: $showBatchMessage) {
            Button("好", role: .cancel) {}
        } message: {
            Text(batchMessage ?? "")
        }
        .onSubmit(of: .search) {
            scheduleSearch(query, immediate: true)
        }
        .compatOnChange(of: query) { newValue in
            scheduleSearch(newValue)
        }
        .compatOnChange(of: selectionMode) { _, active in
            if !active { selection = [] }
        }
        .onAppear {
            if let pending = router.pendingSearchQuery, !pending.isEmpty {
                router.pendingSearchQuery = nil
                query = pending
                scheduleSearch(pending, immediate: true)
            } else if !query.isEmpty || browseAll {
                scheduleSearch(query, immediate: true)
            }
        }
        .onDisappear {
            debounce?.cancel()
        }
    }

    private var transferStart: URL {
        model.documentsURL ?? model.rootURL ?? URL(fileURLWithPath: "/")
    }

    private var selectedEntries: [FileEntry] {
        visibleResults.map(\.entry).filter { selection.contains($0.id) }
    }

    private func clearSelection() {
        selection = []
        selectionMode = false
    }

    private var searchOptionsMenu: some View {
        Menu {
            Section("搜索上限") {
                ForEach(SearchLimit.allCases) { option in
                    Button {
                        searchLimitRaw = option.rawValue
                        scheduleSearch(query, immediate: true)
                    } label: {
                        Label(option.title, systemImage: searchLimitRaw == option.rawValue ? "checkmark" : option.symbol)
                    }
                }
            }
            Section("排序") {
                ForEach(SearchSortKey.allCases) { key in
                    Button {
                        sortKeyRaw = key.rawValue
                    } label: {
                        Label(key.title, systemImage: (SearchSortKey(rawValue: sortKeyRaw) ?? .name) == key ? "checkmark" : key.symbol)
                    }
                }
                Divider()
                Button {
                    sortAscending = true
                } label: {
                    Label("升序", systemImage: sortAscending ? "checkmark" : "arrow.up")
                }
                Button {
                    sortAscending = false
                } label: {
                    Label("降序", systemImage: !sortAscending ? "checkmark" : "arrow.down")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("搜索选项")
    }

    private var typeMenu: some View {
        Menu {
            ForEach(TypeFilter.allCases) { option in
                Button {
                    typeFilter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if typeFilter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(typeFilter == .all ? "类型" : typeFilter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("类型：\(typeFilter.rawValue)")
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(SourceFilter.allCases) { option in
                Button {
                    sourceFilter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if sourceFilter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(sourceFilter == .all ? "来源" : sourceFilter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("来源：\(sourceFilter.rawValue)")
    }

    private var placeholder: some View {
        VStack {
            if isSearching {
                ProgressView()
            } else if hasSearched || browseAll {
                EmptyHint(symbol: "magnifyingglass", title: "无匹配文件", message: "换个关键词或筛选试试")
            } else {
                EmptyHint(symbol: "text.magnifyingglass", title: "应用内搜索", message: "资源与聊天文件")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open(_ id: String) {
        guard let hit = visibleResults.first(where: { $0.entry.id == id }) else { return }
        if hit.entry.isDirectory {
            router.path.append(.browser(hit.entry.url))
        } else {
            model.preview(hit.entry)
        }
    }

    private func menuActions(for id: String) -> [NativeMenuAction] {
        guard let hit = visibleResults.first(where: { $0.entry.id == id }) else { return [] }
        let entry = hit.entry
        var actions: [NativeMenuAction] = [
            NativeMenuAction(title: selection.contains(id) ? "取消选择" : "选择", systemImage: "checkmark.circle") {
                selectionMode = true
                if selection.contains(id) {
                    selection.remove(id)
                } else {
                    selection.insert(id)
                }
            },
            NativeMenuAction(title: "分享", systemImage: "square.and.arrow.up") {
                model.share([entry])
            },
            NativeMenuAction(title: model.isFavorite(entry) ? "取消收藏" : "收藏",
                             systemImage: model.isFavorite(entry) ? "star.slash" : "star") {
                model.toggleFavorite(entry)
            },
            NativeMenuAction(title: "简介", systemImage: "info.circle") {
                model.showInfo(entry)
            },
            NativeMenuAction(title: "复制路径", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = entry.url.path
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            },
        ]
        if entry.isDirectory {
            actions.insert(NativeMenuAction(title: "打开", systemImage: "folder") {
                router.path.append(.browser(entry.url))
            }, at: 0)
        } else {
            actions.insert(NativeMenuAction(title: "预览", systemImage: "eye") {
                model.preview(entry)
            }, at: 0)
        }
        actions.insert(NativeMenuAction(title: "在文件夹中显示", systemImage: "folder") {
            router.path.append(.browserHighlight(entry.url.deletingLastPathComponent(), entry.id))
        }, at: 1)
        return actions
    }

    private func matchesType(_ entry: FileEntry) -> Bool {
        if typeFilter == .all { return true }
        guard let type = UTType(filenameExtension: entry.pathExtension) else {
            return typeFilter == .other
        }
        switch typeFilter {
        case .image: return type.conforms(to: .image)
        case .video: return type.conforms(to: .movie) || type.conforms(to: .video)
        case .audio: return type.conforms(to: .audio)
        case .doc: return type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
        case .sheet: return type.conforms(to: .spreadsheet)
        case .archive: return type.conforms(to: .archive)
        case .other:
            return !(type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
                || type.conforms(to: .audio) || type.conforms(to: .pdf) || type.conforms(to: .text)
                || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) || type.conforms(to: .archive))
        case .all: return true
        }
    }

    private func matchesSource(_ entry: FileEntry) -> Bool {
        if sourceFilter == .all { return true }
        return sourceCategory(entry) == sourceFilter
    }

    private func sourceCategory(_ entry: FileEntry) -> SourceFilter {
        let path = entry.url.path
        if path.contains("/wvim_chatAudioAndOtherFiles/") { return .chat }
        if path.contains("/download/") { return .download }
        let parent = entry.url.deletingLastPathComponent().lastPathComponent
        if parent.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil { return .folder }
        return .process
    }

    private func scheduleSearch(_ text: String, immediate: Bool = false) {
        debounce?.cancel()
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !browseAll && keyword.isEmpty {
            results = []
            hasSearched = false
            isSearching = false
            return
        }
        debounce = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 280_000_000)
            }
            guard !Task.isCancelled else { return }
            await performSearch(keyword)
        }
    }


    @MainActor
    private func performTransfer(_ action: FileTransferAction, entries: [FileEntry], folder: URL, merge: Bool) async {
        let result: BatchTransferResult?
        if action == .copy {
            result = await model.copy(entries, to: folder, mergeFolders: merge)
        } else {
            result = await model.move(entries, to: folder, mergeFolders: merge)
        }
        if let summary = result?.summary {
            batchMessage = summary
            showBatchMessage = true
        }
        clearSelection()
        allHits = nil
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || browseAll {
            await performSearch(query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    @MainActor
    private func performDelete(_ entries: [FileEntry], permanently: Bool) async {
        let result = await model.delete(entries, permanently: permanently)
        if let summary = result?.summary {
            batchMessage = summary
            showBatchMessage = true
        }
        clearSelection()
        allHits = nil
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || browseAll {
            await performSearch(query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    private func performSearch(_ keyword: String) async {
        isSearching = true
        if browseAll {
            if allHits == nil {
                let base = model.documentsURL ?? model.rootURL ?? URL(fileURLWithPath: "/")
                allHits = await model.allFiles().map {
                    SearchHit(entry: $0, relativePath: Format.relativePath($0.url, from: base))
                }
            }
            let all = allHits ?? []
            results = keyword.isEmpty ? all : all.filter { $0.entry.name.localizedCaseInsensitiveContains(keyword) }
            truncated = false
        } else {
            let result = await model.search(keyword, limit: searchLimitValue)
            results = result.hits
            truncated = result.truncated
        }
        guard !Task.isCancelled else { return }
        isSearching = false
        hasSearched = true
    }
private struct SearchMergeRequest: Identifiable {
    let id = UUID()
    let action: FileTransferAction
    let entries: [FileEntry]
    let destination: URL
    let conflicts: [String]
}

}
