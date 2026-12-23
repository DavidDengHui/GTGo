import SwiftUI
import UIKit

struct ImageGalleryView: View {
    @EnvironmentObject private var model: AppModel

    private enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case images = "图片"
        case videos = "视频"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .images: return "photo"
            case .videos: return "video"
            }
        }
    }

    private enum GallerySource: String, CaseIterable, Identifiable {
        case all = "全部"
        case chat = "聊天"
        case process = "流程/邮件"
        case download = "下载缓存"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .chat: return "bubble.left.and.bubble.right"
            case .process: return "doc.text"
            case .download: return "arrow.down.circle"
            }
        }
    }

    @State private var sourceFilter: GallerySource = .all
    @State private var media: [FileEntry] = []
    @State private var truncated = false
    @State private var isLoading = true
    @State private var filter: MediaFilter = .all
    @State private var selection: Set<String> = []
    @State private var selectionMode = false

    private var visibleMedia: [FileEntry] {
        let byType: [FileEntry]
        switch filter {
        case .all: byType = media
        case .images: byType = media.filter { !AppModel.isVideo($0) }
        case .videos: byType = media.filter { AppModel.isVideo($0) }
        }
        guard sourceFilter != .all else { return byType }
        return byType.filter { sourceCategory($0) == sourceFilter }
    }

    private func sourceCategory(_ entry: FileEntry) -> GallerySource {
        let path = entry.url.path
        if path.contains("/wvim_ChatImages/") { return .chat }
        if path.contains("/download/") { return .download }
        return .process
    }

    private var selectionActive: Bool { selectionMode }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在收集媒体…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleMedia.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "photo.on.rectangle.angled", title: emptyTitle, message: "")
                }
                .refreshable { await load() }
            } else {
                VStack(spacing: 0) {
                    if truncated || model.accountScope != nil || selectionActive {
                        Text(gridCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                    }
                    NativeMediaGridView(
                        items: visibleMedia,
                        editing: selectionActive,
                        accessibilityPrefix: "tile-",
                        selection: $selection,
                        onOpen: { entry in model.preview(entry) },
                        menuActions: { entry in menuActions(for: entry) },
                        thumbnail: { entry in await model.imageThumbnail(for: entry) },
                        onRefresh: { await load() }
                    )
                }
            }
        }
        .navigationTitle("广铁通相册")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleMedia.map(\.id) }
            ToolbarItem(placement: .navigationBarTrailing) {
                sourceMenu
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                filterMenu
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                AccountScopeMenu()
            }
        }
        .nativeBottomBar {
            if !selection.isEmpty {
                NativeShareBarButton(title: "分享 \(selection.count) 个媒体") {
                    let chosen = visibleMedia.filter { selection.contains($0.id) }
                    selection = []
                    UISelectionFeedbackGenerator().selectionChanged()
                    model.share(chosen)
                }
            }
        }
        .compatOnChange(of: selectionMode) { _, active in
            if !active { selection = [] }
        }
        .task(id: model.accountScope) { await load() }
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "暂无内容"
        case .images: return "暂无图片"
        case .videos: return "暂无视频"
        }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(GallerySource.allCases) { option in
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

    private var filterMenu: some View {
        Menu {
            ForEach(MediaFilter.allCases) { option in
                Button {
                    filter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if filter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(filter == .all ? "类型" : filter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("类型：\(filter.rawValue)")
    }

    private var gridCaption: String {
        if selectionActive {
            return "已选 \(selection.count) 项"
        }
        return truncated ? "\(visibleMedia.count) 项 · 仅最新部分" : "\(visibleMedia.count) 项"
    }

    private func menuActions(for entry: FileEntry) -> [NativeMenuAction] {
        [
            NativeMenuAction(title: "选择", systemImage: "checkmark.circle") {
                guard model.isResolved else { return }
                selectionMode = true
                selection.insert(entry.id)
                UISelectionFeedbackGenerator().selectionChanged()
            },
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

    private func load() async {
        if media.isEmpty { isLoading = true }
        let result = await model.allMedia()
        media = result.items
        truncated = result.truncated
        selection.formIntersection(Set(result.items.map(\.id)))
        isLoading = false
    }
}
