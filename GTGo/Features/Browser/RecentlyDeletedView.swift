import SwiftUI

struct RecentlyDeletedView: View {
    @EnvironmentObject private var model: AppModel

    @State private var deleteTarget: BackupRecord?
    @State private var showDeleteConfirm = false
    @State private var showClearConfirm = false

    var body: some View {
        Group {
            if model.backups.items.isEmpty {
                EmptyHint(symbol: "trash", title: "最近删除为空", message: "删除的文件会先保存在这里，可随时恢复。")
            } else {
                List {
                    Section {
                        ForEach(model.backups.items) { record in
                            row(record)
                        }
                    } footer: {
                        Text("删除和覆盖前的备份会保留，恢复后可继续使用；彻底删除后无法恢复。")
                    }
                }
                .listStyle(.insetGrouped)
                .compatBottomContentMargin(64)
            }
        }
        .navigationTitle("最近删除")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清空全部", systemImage: "trash.slash")
                    }
                    .disabled(model.backups.items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog(
            "彻底删除“\(deleteTarget?.name ?? "")”？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("彻底删除", role: .destructive) {
                guard let target = deleteTarget else { return }
                deleteTarget = nil
                Task { _ = await model.permanentlyDeleteBackup(target) }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("彻底删除后无法恢复。")
        }
        .confirmationDialog("清空最近删除？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                Task { _ = await model.clearBackups() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有备份将被永久删除，无法恢复。")
        }
        .task {
            model.backups.reload()
            #if DEBUG
            if ProcessInfo.processInfo.environment["GT_RECENT_RESTORE_FIRST"] != nil,
               let first = model.backups.items.first {
                _ = await model.restoreBackup(first)
            }
            #endif
        }
    }

    private func row(_ record: BackupRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: record.isDirectory ? "folder.fill" : "doc.fill")
                .font(.system(size: 20))
                .foregroundStyle(record.reason == .deleted ? Theme.red : Theme.amber)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !record.originalRelativePath.isEmpty {
                    Text(record.originalRelativePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 6) {
                    Label(record.reason.title, systemImage: record.reason.symbol)
                    Text("·")
                    Text(Format.bytes(record.sizeBytes))
                    Text("·")
                    Text(Format.listDate(record.createdAt))
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            Task { _ = await model.restoreBackup(record) }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteTarget = record
                showDeleteConfirm = true
            } label: {
                Label("彻底删除", systemImage: "trash")
            }
            Button {
                Task { _ = await model.restoreBackup(record) }
            } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
            }
            .tint(Theme.green)
        }
        .contextMenu {
            Button {
                Task { _ = await model.restoreBackup(record) }
            } label: {
                Label("恢复到原位置", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) {
                deleteTarget = record
                showDeleteConfirm = true
            } label: {
                Label("彻底删除", systemImage: "trash")
            }
        }
    }
}
