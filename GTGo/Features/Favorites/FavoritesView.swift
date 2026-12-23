import SwiftUI
import UIKit

struct FavoritesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    private var folders: [FavoriteItem] {
        model.favorites.items.filter { $0.isDirectory }
    }

    private var files: [FavoriteItem] {
        model.favorites.items.filter { !$0.isDirectory }
    }

    var body: some View {
        List {
            if model.favorites.items.isEmpty {
                EmptyHint(
                    symbol: "star",
                    title: "暂无收藏",
                    message: ""
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                if !folders.isEmpty {
                    Section("文件夹") {
                        ForEach(folders) { item in
                            row(item)
                        }
                    }
                }
                if !files.isEmpty {
                    Section("文件") {
                        ForEach(files) { item in
                            row(item)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("收藏")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !model.favorites.items.isEmpty {
                    Menu {
                        Button(role: .destructive) {
                            model.favorites.clear()
                        } label: {
                            Label("清除全部收藏", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    private func row(_ item: FavoriteItem) -> some View {
        let entry = model.favoriteEntry(item)

        return Button {
            if let entry {
                if entry.isDirectory {
                    router.path.append(.browser(entry.url))
                } else {
                    model.preview(entry)
                }
            }
        } label: {
            HStack(spacing: 12) {
                if let entry {
                    FileIcon(entry: entry)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.amber)
                        .frame(width: 44)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .foregroundStyle(entry == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail(item, entry: entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if item.isDirectory, entry != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let entry {
                Button {
                    model.share([entry])
                } label: {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                Button {
                    model.showInfo(entry)
                } label: {
                    Label("简介", systemImage: "info.circle")
                }
            }
            Button(role: .destructive) {
                model.favorites.remove(relativePath: item.relativePath)
            } label: {
                Label("取消收藏", systemImage: "star.slash")
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                model.favorites.remove(relativePath: item.relativePath)
            } label: {
                Label("取消收藏", systemImage: "star.slash")
            }
        }
    }

    private func detail(_ item: FavoriteItem, entry: FileEntry?) -> String {
        guard let entry else { return "文件已不存在" }
        if entry.isDirectory {
            return "文件夹 · 收藏于 \(Format.listDate(item.addedAt))"
        }
        return "\(Format.bytes(entry.size)) · 收藏于 \(Format.listDate(item.addedAt))"
    }
}
