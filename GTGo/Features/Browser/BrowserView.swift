import SwiftUI
import UIKit

struct BrowserView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    let url: URL
    var highlightID: String? = nil
    var onOpenRoute: ((Route) -> Void)? = nil
    var titleOverride: String? = nil

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var query = ""
    @StateObject private var stats = DirectoryStatsStore()
    @StateObject private var iconStore = AppIconStore.shared

    @AppStorage("gt.sortKey") private var sortKeyRaw = "date"
    @AppStorage("gt.sortAscending") private var sortAscending = false
    @AppStorage("gt.gridMode") private var gridMode = false
    @AppStorage("gt.browserSearchScope") private var searchScope = "folder"
    @AppStorage("gt.searchLimit") private var searchLimitRaw = 1000

    @State private var highlightedID: String?
    @State private var didScrollToHighlight = false
    @State private var subfolderResults: [FileEntry] = []
    @State private var subfolderTruncated = false
    @State private var isSearchingSubfolders = false
    @State private var subfolderTask: Task<Void, Never>?
    @State private var selectionMode = false
    @State private var selection: Set<String> = []

    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var deleteTarget: FileEntry?
    @State private var showDeleteConfirm = false
    @State private var destinationRequest: DestinationRequest?
    @State private var showBatchDeleteConfirm = false
    @State private var batchDeleteEntries: [FileEntry] = []
    @State private var batchMessage: String?
    @State private var showBatchMessage = false
    @State private var showPathJump = false
    @State private var mergeRequest: MergeRequest?
    @State private var browserPanel: BrowserPanel?
    #if DEBUG
    @State private var didDebugApply = false
    #endif

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .frame(width: 180)
                    Text("正在读取…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                EmptyHint(
                    symbol: "folder",
                    title: "空文件夹",
                    message: ""
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayedEntries.isEmpty, isFilteringSubfolders {
                if isSearchingSubfolders {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyHint(symbol: "magnifyingglass", title: "无匹配文件", message: "")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if gridMode {
                gridView
            } else {
                listView
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: searchScope == "subfolders" ? "搜索此文件夹及子文件夹" : "搜索此文件夹")
        .compatFolderSearchScopes($searchScope)
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) {
                displayedEntries.map(\.id)
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                sortMenu

                Menu {
                    if let clipboard = model.fileClipboard {
                        Button {
                            pasteClipboard(clipboard)
                        } label: {
                            Label(clipboard.menuTitle, systemImage: clipboard.symbol)
                        }
                        Button(role: .destructive) {
                            model.clearFileClipboard()
                        } label: {
                            Label("清除剪贴板", systemImage: "xmark.circle")
                        }
                        Divider()
                    }
                    Button {
                        Task {
                            if await model.createFolder(in: url) {
                                await load()
                            }
                        }
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        newFileName = "新建文件.txt"
                        showNewFile = true
                    } label: {
                        Label("新建文件", systemImage: "doc.badge.plus")
                    }
                    Button {
                        gridMode.toggle()
                    } label: {
                        Label(gridMode ? "列表视图" : "网格视图", systemImage: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                    Button {
                        showPathJump = true
                    } label: {
                        Label("前往路径…", systemImage: "arrow.right.square")
                    }
                    Divider()
                    Button {
                        Task { await load() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    Button {
                        UIPasteboard.general.string = url.path
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label("复制路径", systemImage: "doc.on.doc")
                    }
                    Button {
                        model.showInfo(forURL: url)
                    } label: {
                        Label("简介", systemImage: "info.circle")
                    }
                    Divider()
                    Button {
                        browserPanel = .diskUsage(url)
                    } label: {
                        Label("磁盘占用", systemImage: "chart.pie")
                    }
                    Button {
                        browserPanel = .largestFiles(url)
                    } label: {
                        Label("最大文件", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        browserPanel = .wifiShare(url)
                    } label: {
                        Label("无线共享（Wi-Fi）…", systemImage: "wifi")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多")
            }
        }
        .task(id: url) {
            await load()
            #if DEBUG
            applyDebugStateIfNeeded()
            #endif
        }
        .task(id: containerIconRequestKey) {
            let ids = containerIconRequestKey.isEmpty ? [] : containerIconRequestKey.components(separatedBy: ",")
            iconStore.load(bundleIDs: ids)
        }
        .compatOnChange(of: model.dataVersion) { _ in
            stats.reset()
            Task { await load() }
        }
        .compatOnChange(of: query) { _, _ in
            scheduleSubfolderSearch()
        }
        .compatOnChange(of: searchScope) { _, _ in
            scheduleSubfolderSearch()
        }
        .compatOnChange(of: searchLimitRaw) { _, _ in
            scheduleSubfolderSearch()
        }
        .compatOnChange(of: selectionMode) { _, active in
            if !active { selection = [] }
        }
        .compatOnChange(of: displayedEntries) { _, list in
            let ids = Set(list.map(\.id))
            selection.formIntersection(ids)
        }
        .onDisappear {
            subfolderTask?.cancel()
        }
        .alert("重命名", isPresented: $showRename, presenting: renameTarget) { entry in
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("确定") {
                let name = renameText
                Task {
                    if await model.rename(entry, to: name) {
                        await load()
                    }
                }
            }
        } message: { entry in
            Text("输入新名称")
        }
        .alert("新建文件", isPresented: $showNewFile) {
            TextField("文件名", text: $newFileName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newFileName
                Task {
                    if await model.createFile(in: url, name: name) {
                        await load()
                    }
                }
            }
        } message: {
            Text("输入完整文件名，不覆盖同名文件。")
        }
        .confirmationDialog(
            "删除“\(deleteTarget?.name ?? "")”？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("移到最近删除") {
                guard let entry = deleteTarget else { return }
                deleteTarget = nil
                Task {
                    if await model.delete(entry) {
                        await load()
                    }
                }
            }
            Button("永久删除", role: .destructive) {
                guard let entry = deleteTarget else { return }
                deleteTarget = nil
                Task {
                    if await model.delete(entry, permanently: true) {
                        await load()
                    }
                }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("移到最近删除可恢复；永久删除不可恢复。")
        }
        .sheet(item: $destinationRequest) { request in
            DestinationPickerView(start: url, actionTitle: request.action.title) { folder in
                destinationRequest = nil
                handleDestination(request, folder: folder)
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
                    Task { await performTransfer(current.action, entries: current.entries, folder: current.destination, merge: true, clearsClipboard: current.clearsClipboard) }
                }
                Button("保留两者") {
                    let current = request
                    mergeRequest = nil
                    Task { await performTransfer(current.action, entries: current.entries, folder: current.destination, merge: false, clearsClipboard: current.clearsClipboard) }
                }
            }
            Button("取消", role: .cancel) { mergeRequest = nil }
        } message: {
            if let request = mergeRequest {
                Text("将合并以下同名文件夹：\(request.conflicts.prefix(3).joined(separator: "、"))\(request.conflicts.count > 3 ? " 等" : "")。替换的文件会先备份。")
            }
        }
        .sheet(item: $browserPanel) { panel in
            switch panel {
            case .diskUsage(let target):
                DiskUsageView(folder: target)
            case .largestFiles(let target):
                LargestFilesView(folder: target)
            case .inspector(let entry, let kind):
                FileInspectorView(entry: entry, initialKind: kind)
            case .wifiShare(let target):
                WiFiShareView(folder: target)
            }
        }
        .sheet(isPresented: $showPathJump) {
            PathJumpView(start: url) { target in
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) {
                    if isDir.boolValue {
                        navigate(to: .browser(target))
                    } else if let entry = try? FileEntry(url: target) {
                        open(entry)
                    }
                } else {
                    model.alert = AlertPayload(title: "路径不存在", message: target.path)
                }
            }
        }
        .confirmationDialog(
            "删除选中的 \(batchDeleteEntries.count) 项？",
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("移到最近删除") {
                let entries = batchDeleteEntries
                Task {
                    let result = await model.delete(entries)
                    if let summary = result?.summary {
                        batchMessage = summary
                        showBatchMessage = true
                    }
                    selection = []
                    selectionMode = false
                    await load()
                }
            }
            Button("永久删除", role: .destructive) {
                let entries = batchDeleteEntries
                Task {
                    let result = await model.delete(entries, permanently: true)
                    if let summary = result?.summary {
                        batchMessage = summary
                        showBatchMessage = true
                    }
                    selection = []
                    selectionMode = false
                    await load()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("移到最近删除可恢复；永久删除不可恢复。")
        }
        .alert("操作完成", isPresented: $showBatchMessage) {
            Button("好", role: .cancel) {}
        } message: {
            Text(batchMessage ?? "")
        }
        .nativeBottomBar {
            if !selection.isEmpty {
                let chosen = selectedEntries
                SelectionActionBar(
                    count: chosen.count,
                    namesText: chosen.map(\.name).joined(separator: "\n"),
                    pathsText: chosen.map { $0.url.path }.joined(separator: "\n"),
                    onShare: {
                        let items = chosen
                        selection = []
                        selectionMode = false
                        UISelectionFeedbackGenerator().selectionChanged()
                        model.share(items)
                    },
                    onCopy: {
                        model.setFileClipboard(paths: chosen.map { $0.url.path }, mode: .copy)
                        selection = []
                        selectionMode = false
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    },
                    onMove: {
                        model.setFileClipboard(paths: chosen.map { $0.url.path }, mode: .move)
                        selection = []
                        selectionMode = false
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    },
                    onDelete: {
                        batchDeleteEntries = chosen
                        showBatchDeleteConfirm = true
                    }
                )
            }
        }
    }

    private var listView: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    pathHeader
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    ForEach(displayedEntries) { entry in
                        row(entry)
                            .id(entry.id)
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
            .onAppear { scrollToHighlight(proxy) }
            .compatOnChange(of: entries.count) { _, _ in scrollToHighlight(proxy) }
        }
    }

    private var gridView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pathHeader
                        .padding(.horizontal, 20)
                        .padding(.top, 6)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 152), spacing: 12)], spacing: 12) {
                        ForEach(displayedEntries) { entry in
                            gridItem(entry)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 28)
            }
            .refreshable { await load() }
            .onAppear { scrollToHighlight(proxy) }
            .compatOnChange(of: entries.count) { _, _ in scrollToHighlight(proxy) }
        }
    }

    private var pathHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(url.path)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(summaryText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var isFilteringSubfolders: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && searchScope == "subfolders"
    }

    private var displayedEntries: [FileEntry] {
        isFilteringSubfolders ? sorted(subfolderResults) : visibleEntries
    }

    private var summaryText: String {
        var text = "\(displayedEntries.count) 项"
        if !query.isEmpty { text += " · 匹配“\(query)”" }
        if isFilteringSubfolders { text += " · 含子文件夹" }
        if isFilteringSubfolders && subfolderTruncated { text += " · 已达上限" }
        return text
    }

    private var title: String {
        if let titleOverride, !titleOverride.isEmpty { return titleOverride }
        let standardized = url.standardizedFileURL
        if let base = model.baseURL?.standardizedFileURL, standardized == base {
            return model.containerTitle
        }
        if let documents = model.documentsURL?.standardizedFileURL, standardized == documents {
            return model.isExternalContainer ? model.containerTitle : "广铁通文件"
        }
        return url.lastPathComponent
    }

    private var containerIconRequestKey: String {
        var seen = Set<String>()
        var ids: [String] = []
        for entry in entries {
            guard let bid = entry.appBundleIdentifier, !bid.isEmpty else { continue }
            let key = bid.lowercased()
            if seen.insert(key).inserted { ids.append(bid) }
        }
        return ids.joined(separator: ",")
    }

    private var visibleEntries: [FileEntry] {
        let filtered: [FileEntry]
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = entries
        } else {
            filtered = entries.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.name.localizedCaseInsensitiveContains(query)
                    || ($0.appBundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        return sorted(filtered)
    }

    private func row(_ entry: FileEntry) -> some View {
        let isSelected = selection.contains(entry.id)
        let isHighlighted = highlightedID == entry.id
        return Button {
            if selectionMode {
                toggleSelection(entry.id)
            } else {
                open(entry)
            }
        } label: {
            HStack(spacing: 12) {
                BrowserThumbnailView(entry: entry, appIcon: iconStore.icon(for: entry.appBundleIdentifier ?? ""))

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle(for: entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if selectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Theme.accent : .secondary)
                } else if entry.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 4)
            .background((isSelected || isHighlighted) ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if !selectionMode { menu(for: entry) } }
        .onAppear { requestStats(entry) }
    }

    private func gridItem(_ entry: FileEntry) -> some View {
        let isSelected = selection.contains(entry.id)
        let isHighlighted = highlightedID == entry.id
        return Button {
            if selectionMode {
                toggleSelection(entry.id)
            } else {
                open(entry)
            }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    BrowserThumbnailView(entry: entry, size: 44, appIcon: iconStore.icon(for: entry.appBundleIdentifier ?? ""))
                    Spacer()
                    if selectionMode {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    } else if entry.isDirectory {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(entry.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(shortSubtitle(for: entry))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .background((isSelected || isHighlighted) ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if !selectionMode { menu(for: entry) } }
        .onAppear { requestStats(entry) }
    }

    @ViewBuilder
    private func menu(for entry: FileEntry) -> some View {
        Button {
            open(entry)
        } label: {
            Label(entry.isDirectory ? "打开" : "预览", systemImage: entry.isDirectory ? "folder" : "eye")
        }

        Button {
            model.share([entry])
        } label: {
            Label("分享", systemImage: "square.and.arrow.up")
        }

        if !model.isExternalContainer {
            Button {
                model.toggleFavorite(entry)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } label: {
                Label(model.isFavorite(entry) ? "取消收藏" : "收藏", systemImage: model.isFavorite(entry) ? "star.slash" : "star")
            }
        }

        Button {
            model.showInfo(entry)
        } label: {
            Label("简介", systemImage: "info.circle")
        }

        Button {
            UIPasteboard.general.string = entry.url.path
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } label: {
            Label("复制路径", systemImage: "doc.on.doc")
        }

        Button {
            renameText = entry.name
            renameTarget = entry
            showRename = true
        } label: {
            Label("重命名", systemImage: "pencil")
        }

        Button {
            Task {
                if await model.duplicate(entry) {
                    await load()
                }
            }
        } label: {
            Label("创建副本", systemImage: "plus.square.on.square")
        }

        Button {
            destinationRequest = DestinationRequest(action: .copy, entries: [entry])
        } label: {
            Label("复制到…", systemImage: "doc.on.doc")
        }

        Button {
            destinationRequest = DestinationRequest(action: .move, entries: [entry])
        } label: {
            Label("移动到…", systemImage: "folder.badge.gearshape")
        }

        if entry.pathExtension == "zip" {
            Button {
                Task {
                    if await model.extractZip(entry) {
                        await load()
                    }
                }
            } label: {
                Label("解压到此处", systemImage: "doc.zipper")
            }
        }

        if !entry.isDirectory {
            Button {
                browserPanel = .inspector(entry, InspectorKind.detect(entry))
            } label: {
                Label("查看内容", systemImage: "doc.text.magnifyingglass")
            }
        }

        Divider()

        Button(role: .destructive) {
            deleteTarget = entry
            showDeleteConfirm = true
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private var sortMenu: some View {
        let directions = sortDirections(for: sortKey)
        return Menu {
            ForEach(SortKey.allCases) { key in
                Button {
                    if sortKey != key {
                        sortKeyRaw = key.rawValue
                        sortAscending = defaultAscending(for: key)
                    }
                } label: {
                    Label(key.title, systemImage: sortKey == key ? "checkmark" : key.symbol)
                }
            }
            Divider()
            Button {
                sortAscending = true
            } label: {
                Label(directions.ascending, systemImage: sortAscending ? "checkmark" : "arrow.up")
            }
            Button {
                sortAscending = false
            } label: {
                Label(directions.descending, systemImage: !sortAscending ? "checkmark" : "arrow.down")
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("排序")
    }

    private func defaultAscending(for key: SortKey) -> Bool {
        switch key {
        case .name, .kind: return true
        case .date, .size: return false
        }
    }

    private func sortDirections(for key: SortKey) -> (ascending: String, descending: String) {
        switch key {
        case .name, .kind: return ("A–Z", "Z–A")
        case .date: return ("最新在前", "最旧在前")
        case .size: return ("从小到大", "从大到小")
        }
    }

    private var sortKey: SortKey {
        SortKey(rawValue: sortKeyRaw) ?? .date
    }

    private func sorted(_ list: [FileEntry]) -> [FileEntry] {
        let key = sortKey
        let ascending = sortAscending
        return list.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let order: ComparisonResult
            switch key {
            case .name:
                order = lhs.title.localizedStandardCompare(rhs.title)
            case .date:
                let left = lhs.modifiedAt ?? .distantPast
                let right = rhs.modifiedAt ?? .distantPast
                if left == right {
                    order = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    order = left < right ? .orderedAscending : .orderedDescending
                }
            case .size:
                let left = lhs.size ?? 0
                let right = rhs.size ?? 0
                if left == right {
                    order = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    order = left < right ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let left = lhs.pathExtension
                let right = rhs.pathExtension
                order = left == right ? lhs.name.localizedStandardCompare(rhs.name) : left.localizedStandardCompare(right)
            }
            if order == .orderedSame {
                return lhs.id < rhs.id
            }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private func subtitle(for entry: FileEntry) -> String {
        if entry.isDirectory {
            if let identifier = entry.containerIdentifier, !identifier.isEmpty {
                let date = Format.listDate(entry.modifiedAt)
                if let bytes = entry.containerSizeBytes {
                    return "\(identifier) · \(Format.bytes(bytes)) · \(date)"
                }
                return "\(identifier) · \(date)"
            }
            var details: String
            if let stats = stats.stats[entry.id] {
                let count = stats.truncated ? "\(stats.itemCount)+" : "\(stats.itemCount)"
                details = "\(Format.bytes(stats.bytes)) · \(Format.listDate(entry.modifiedAt)) · \(count) 个项目"
            } else {
                details = "— · \(Format.listDate(entry.modifiedAt))"
            }
            return details
        }
        return "\(FileKind.description(for: entry)) · \(Format.bytes(entry.size)) · \(Format.listDate(entry.modifiedAt))"
    }

    private func shortSubtitle(for entry: FileEntry) -> String {
        if entry.isDirectory {
            if let identifier = entry.containerIdentifier, !identifier.isEmpty {
                return identifier
            }
            if let stats = stats.stats[entry.id] {
                return "\(stats.itemCount) 个项目 · \(Format.bytes(stats.bytes))"
            }
            return "文件夹"
        }
        return "\(FileKind.description(for: entry)) · \(Format.bytes(entry.size))"
    }

    private func requestStats(_ entry: FileEntry) {
        guard entry.isDirectory,
              entry.containerIdentifier == nil,
              entry.appBundleIdentifier == nil else { return }
        let entryURL = entry.url
        stats.request(id: entry.id) {
            await model.directoryStats(for: entryURL)
        }
    }

    private func navigate(to route: Route) {
        if let onOpenRoute {
            onOpenRoute(route)
        } else {
            router.path.append(route)
        }
    }

    private func open(_ entry: FileEntry) {
        if entry.isDirectory {
            navigate(to: .browser(entry.url))
        } else {
            model.preview(entry)
        }
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var selectedEntries: [FileEntry] {
        displayedEntries.filter { selection.contains($0.id) }
    }


    #if DEBUG
    private func applyDebugStateIfNeeded() {
        guard !didDebugApply else { return }
        didDebugApply = true
        let env = ProcessInfo.processInfo.environment
        if env["GT_BROWSER_SELECT"] != nil {
            selectionMode = true
            selection = Set(entries.prefix(2).map(\.id))
        }
        if let sheet = env["GT_BROWSER_SHEET"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                switch sheet {
                case "pathJump": showPathJump = true
                case "destination":
                    if let first = entries.first {
                        destinationRequest = DestinationRequest(action: .copy, entries: [first])
                    }
                default: break
                }
            }
        }
        if let panel = env["GT_BROWSER_PANEL"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                switch panel {
                case "diskUsage": browserPanel = .diskUsage(url)
                case "largestFiles": browserPanel = .largestFiles(url)
                case "wifi": browserPanel = .wifiShare(url)
                default:
                    if panel.hasPrefix("inspector:") {
                        let name = String(panel.dropFirst("inspector:".count))
                        if let entry = entries.first(where: { $0.name == name }) {
                            browserPanel = .inspector(entry, InspectorKind.detect(entry))
                        }
                    }
                }
            }
        }
        if let action = env["GT_BROWSER_DEBUG"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                switch action {
                case "deleteFirst":
                    if let target = entries.first(where: { $0.name == "deleteMe.txt" }) ?? entries.first {
                        Task { _ = await model.delete(target); await load() }
                    }
                case "deleteFirstPermanent":
                    if let target = entries.first(where: { $0.name == "permanentMe.txt" }) ?? entries.first {
                        Task { _ = await model.delete(target, permanently: true); await load() }
                    }
                case "mergeFirstIntoSecond":
                    if let source = entries.first(where: { $0.name == "moveSource" }),
                       let target = entries.first(where: { $0.name == "moveTarget" }) {
                        Task { _ = await model.move(source, to: target.url, mergeFolders: true); await load() }
                    }
                case "zipSelfTest":
                    Task { await model.debugZipSelfTest(); await load() }
                case "extractZip":
                    if let zip = entries.first(where: { $0.pathExtension == "zip" }) {
                        Task { _ = await model.extractZip(zip); await load() }
                    }
                case "lockView":
                    if let target = entries.first(where: { $0.name == "view.txt" }) {
                        Task { _ = await model.setLocked(target.url, locked: true) }
                    }
                case "unlockView":
                    if let target = entries.first(where: { $0.name == "view.txt" }) {
                        Task { _ = await model.setLocked(target.url, locked: false) }
                    }
                case "showMergePrompt":
                    if let source = entries.first(where: { $0.name == "moveSource" }),
                       let target = entries.first(where: { $0.name == "moveTarget" }) {
                        let conflicts = model.folderCollisions([source], in: target.url)
                        mergeRequest = MergeRequest(action: .move, entries: [source], destination: target.url, conflicts: conflicts)
                    }
                default: break
                }
            }
        }
    }
    #endif

    private func handleDestination(_ request: DestinationRequest, folder: URL) {
        let conflicts = model.folderCollisions(request.entries, in: folder)
        if conflicts.isEmpty {
            Task { await performTransfer(request.action, entries: request.entries, folder: folder, merge: false, clearsClipboard: request.clearsClipboard) }
            return
        }
        let pending = MergeRequest(action: request.action, entries: request.entries,
                                   destination: folder, conflicts: conflicts,
                                   clearsClipboard: request.clearsClipboard)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            mergeRequest = pending
        }
    }

    private func pasteClipboard(_ clipboard: FileClipboard) {
        let entries = clipboard.paths.compactMap { path -> FileEntry? in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return try? FileEntry(url: URL(fileURLWithPath: path))
        }
        guard !entries.isEmpty else {
            model.clearFileClipboard()
            model.alert = AlertPayload(title: "无法\(clipboard.actionTitle)", message: "剪贴板中的文件已不存在。")
            return
        }
        let sourceParents = Set(entries.map { $0.url.deletingLastPathComponent().standardizedFileURL.path })
        if sourceParents.count == 1, sourceParents.contains(url.standardizedFileURL.path) {
            model.alert = AlertPayload(title: "无法\(clipboard.actionTitle)",
                                       message: "目标文件夹与所选文件当前所在位置相同。")
            return
        }
        let action: FileTransferAction = clipboard.isMove ? .move : .copy
        handleDestination(DestinationRequest(action: action, entries: entries, clearsClipboard: true), folder: url)
    }

    @MainActor
    private func performTransfer(_ action: FileTransferAction, entries: [FileEntry], folder: URL, merge: Bool, clearsClipboard: Bool = false) async {
        let result = action == .copy
            ? await model.copy(entries, to: folder, mergeFolders: merge)
            : await model.move(entries, to: folder, mergeFolders: merge)
        if let summary = result?.summary {
            batchMessage = summary
            showBatchMessage = true
        }
        if clearsClipboard, let result {
            if action == .move || (result.failed.isEmpty && result.skipped.isEmpty) {
                model.clearFileClipboard()
            }
        }
        selection = []
        selectionMode = false
        await load()
    }
    private func load() async {
        if entries.isEmpty { isLoading = true }
        let list = await model.listEntries(at: url)
        if let list {
            entries = list
        }
        if highlightedID == nil, let highlightID {
            highlightedID = highlightID
        }
        isLoading = false
    }

    private func scrollToHighlight(_ proxy: ScrollViewProxy) {
        guard let target = highlightedID, !didScrollToHighlight else { return }
        didScrollToHighlight = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(target, anchor: .center)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if highlightedID == target {
                withAnimation(.easeOut(duration: 0.25)) { highlightedID = nil }
            }
        }
    }

    private func scheduleSubfolderSearch() {
        subfolderTask?.cancel()
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, searchScope == "subfolders" else {
            subfolderResults = []
            subfolderTruncated = false
            isSearchingSubfolders = false
            return
        }
        subfolderTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { isSearchingSubfolders = true }
            let limit: Int? = searchLimitRaw == 0 ? nil : searchLimitRaw
            let result = await model.searchInFolder(keyword, root: url, limit: limit)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                subfolderResults = result.hits.map(\.entry)
                subfolderTruncated = result.truncated
                isSearchingSubfolders = false
            }
        }
    }
}

private enum SortKey: String, CaseIterable, Identifiable {
    case name
    case date
    case size
    case kind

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

private struct BrowserThumbnailView: View {
    @EnvironmentObject private var model: AppModel
    let entry: FileEntry
    var size: CGFloat = 40
    var appIcon: UIImage? = nil
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let shown = image ?? appIcon {
                Image(uiImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if entry.isDirectory,
                      let identifier = entry.appBundleIdentifier ?? entry.containerIdentifier,
                      !identifier.isEmpty {
                ContainerServiceIcon(identifier: identifier, size: size)
            } else {
                FileIcon(entry: entry, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: entry.appBundleIdentifier != nil ? 9 : 6, style: .continuous))
        .task(id: "\(entry.id)|\(entry.modifiedAt?.timeIntervalSince1970 ?? 0)") {
            guard image == nil, appIcon == nil else { return }
            if let bundleID = entry.appBundleIdentifier, !bundleID.isEmpty {
                if let local = await Task.detached(priority: .utility, operation: {
                    wq_container_app_icon(bundleID)
                }).value {
                    image = local
                }
                return
            }
            guard !entry.isDirectory,
                  (entry.size ?? 0) <= 40 * 1024 * 1024,
                  AppModel.isImage(entry) || AppModel.isVideo(entry) else { return }
            image = await model.imageThumbnail(for: entry, maxPixel: size * UIScreen.main.scale)
        }
    }
}

private struct ContainerServiceIcon: View {
    let identifier: String
    var size: CGFloat = 40

    var body: some View {
        let style = Self.style(for: identifier)
        Image(systemName: style.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(style.color, in: RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
    }

    private static func style(for identifier: String) -> (symbol: String, color: Color) {
        let lower = identifier.lowercased()
        if lower.contains("accessibility") { return ("accessibility", .blue) }
        if lower.contains("fraud") || lower.contains("security") || lower.contains("shield") || lower.contains("lock") {
            return ("lock.shield.fill", .blue)
        }
        if lower.contains("cipher") || lower.contains("crypt") || lower.contains("key") { return ("key.fill", .gray) }
        if lower.contains("messag") || lower.contains("share") || lower.contains("chat") { return ("message.fill", .green) }
        if lower.contains("health") || lower.contains("fitness") { return ("heart.fill", .red) }
        if lower.contains("file") || lower.contains("index") || lower.contains("doc") { return ("doc.on.doc.fill", .orange) }
        if lower.contains("network") || lower.contains("wifi") || lower.contains("connect") || lower.contains("internet") {
            return ("network", .blue)
        }
        if lower.contains("photo") || lower.contains("camera") || lower.contains("media") { return ("photo.fill", .orange) }
        if lower.contains("location") || lower.contains("map") { return ("location.fill", .blue) }
        if lower.contains("audio") || lower.contains("music") || lower.contains("sound") { return ("music.note", .pink) }
        if lower.contains("call") || lower.contains("phone") || lower.contains("telephony") { return ("phone.fill", .green) }
        if lower.contains("group.") || lower.contains("systemgroup.") { return ("square.stack.3d.up.fill", .purple) }
        if lower.contains("com.apple.") { return ("gearshape.2.fill", .teal) }
        return ("folder.fill", Theme.accent)
    }
}

private struct DestinationRequest: Identifiable {
    let id = UUID()
    let action: FileTransferAction
    let entries: [FileEntry]
    let clearsClipboard: Bool

    init(action: FileTransferAction, entries: [FileEntry], clearsClipboard: Bool = false) {
        self.action = action
        self.entries = entries
        self.clearsClipboard = clearsClipboard
    }
}

private struct MergeRequest: Identifiable {
    let id = UUID()
    let action: FileTransferAction
    let entries: [FileEntry]
    let destination: URL
    let conflicts: [String]
    let clearsClipboard: Bool

    init(action: FileTransferAction, entries: [FileEntry], destination: URL, conflicts: [String], clearsClipboard: Bool = false) {
        self.action = action
        self.entries = entries
        self.destination = destination
        self.conflicts = conflicts
        self.clearsClipboard = clearsClipboard
    }
}

private enum BrowserPanel: Identifiable {
    case diskUsage(URL)
    case largestFiles(URL)
    case inspector(FileEntry, InspectorKind)
    case wifiShare(URL)

    var id: String {
        switch self {
        case .diskUsage(let url): return "usage-\(url.path)"
        case .largestFiles(let url): return "largest-\(url.path)"
        case .inspector(let entry, _): return "inspect-\(entry.id)"
        case .wifiShare(let url): return "wifi-\(url.path)"
        }
    }
}
