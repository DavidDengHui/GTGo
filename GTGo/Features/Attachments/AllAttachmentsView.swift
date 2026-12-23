import SwiftUI
import UIKit

struct AllAttachmentsView: View {
    @EnvironmentObject private var model: AppModel

    let kind: AttachmentKind

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var selectionMode = false

    private var isChat: Bool { kind == .chat }

    private var visibleEntries: [FileEntry] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
    }

    private var rows: [NativeListRowItem] {
        visibleEntries.map { entry in
            NativeListRowItem(
                id: entry.id,
                title: entry.name,
                subtitle: "\(sourceLabel(for: entry)) · \(Format.bytes(entry.size)) · \(Format.listDate(entry.modifiedAt))",
                symbol: FileKind.symbol(for: entry),
                tint: UIColor(FileKind.tint(for: entry))
            )
        }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取附件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "tray", title: "暂无附件", message: "")
                }
                .refreshable { await load() }
            } else if visibleEntries.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "magnifyingglass", title: "无匹配文件", message: "换个关键词或筛选试试")
                }
                .refreshable { await load() }
            } else {
                NativeSelectionListView(
                    rows: rows,
                    caption: isChat ? "\(model.accountScopeLabel) · \(visibleEntries.count) 个文件" : "\(visibleEntries.count) 个文件",
                    accessibilityPrefix: "row-",
                    editing: selectionMode,
                    selection: $selection,
                    onOpen: { id in
                        if let entry = visibleEntries.first(where: { $0.id == id }) {
                            model.preview(entry)
                        }
                    },
                    menuActions: { id in menuActions(for: id) },
                    onRefresh: { await load() }
                )
            }
        }
        .navigationTitle(isChat ? "来自聊天的文件" : "来自流程/邮件的附件")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: isChat ? "搜索聊天文件" : "搜索流程/邮件附件")
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleEntries.map(\.id) }
            ToolbarItem(placement: .navigationBarTrailing) {
                if isChat {
                    AccountScopeMenu()
                }
            }
        }
        .nativeBottomBar {
            if !selection.isEmpty {
                NativeShareBarButton(title: "分享 \(selection.count) 个文件") {
                    let chosen = visibleEntries.filter { selection.contains($0.id) }
                    selection = []
                    UISelectionFeedbackGenerator().selectionChanged()
                    model.share(chosen)
                }
            }
        }
        .compatOnChange(of: selectionMode) { _, active in
            if !active { selection = [] }
        }
        .task(id: reloadKey) { await load() }
    }

    private var reloadKey: String {
        "\(kind)-\(model.accountScope ?? "all")"
    }

    private func menuActions(for id: String) -> [NativeMenuAction] {
        guard let entry = visibleEntries.first(where: { $0.id == id }) else { return [] }
        return [
            NativeMenuAction(title: "预览", systemImage: "eye") {
                model.preview(entry)
            },
            NativeMenuAction(title: "分享", systemImage: "square.and.arrow.up") {
                model.share([entry])
            },
            NativeMenuAction(title: model.isFavorite(entry) ? "取消收藏" : "收藏",
                             systemImage: model.isFavorite(entry) ? "star.slash" : "star") {
                model.toggleFavorite(entry)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            },
            NativeMenuAction(title: "简介", systemImage: "info.circle") {
                model.showInfo(entry)
            },
        ]
    }

    private func sourceLabel(for entry: FileEntry) -> String {
        let path = entry.url.path
        if path.contains("/wvim_chatAudioAndOtherFiles/") { return "聊天文件" }
        if path.contains("/download/") { return "下载缓存" }
        let parent = entry.url.deletingLastPathComponent().lastPathComponent
        if parent == "Resource" { return "流程/邮件附件" }
        if parent.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil {
            return isChat ? "聊天文件夹" : "资源 \(String(parent.suffix(6)))"
        }
        return "资源文件"
    }

    private func load() async {
        if entries.isEmpty { isLoading = true }
        let items = isChat ? await model.chatFiles() : await model.resourceFiles()
        entries = items
        selection.formIntersection(Set(items.map(\.id)))
        isLoading = false
    }
}
