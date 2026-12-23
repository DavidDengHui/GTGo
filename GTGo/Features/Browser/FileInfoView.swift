import SwiftUI
import UIKit

struct FileInfoView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var info: FileInfo
    @State private var copiedTitle: String?
    @State private var isUpdatingLock = false

    init(info: FileInfo) {
        _info = State(initialValue: info)
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    infoRow("路径", info.path)
                    infoRow("种类", info.kind)
                    infoRow("大小", info.sizeText)
                    if let onDisk = info.onDiskText {
                        infoRow("磁盘占用", onDisk)
                    }
                    infoRow("创建时间", info.createdText)
                    infoRow("修改时间", info.modifiedText)
                    infoRow("所有者", info.owner)
                    infoRow("权限", info.permissions)
                    infoRow("Inode", info.inode)
                    if let count = info.itemCount {
                        infoRow("文件", count)
                    }
                    if let sha = info.sha256 {
                        infoRow("SHA-256", sha)
                    }
                    infoRow("锁定", info.isLocked ? "已锁定" : "未锁定")
                } footer: {
                    Text("轻点一行即可复制。")
                }

                if !info.path.isEmpty {
                    Section {
                        Button {
                            guard !isUpdatingLock else { return }
                            isUpdatingLock = true
                            Task {
                                if let updated = await model.setLocked(URL(fileURLWithPath: info.path), locked: !info.isLocked) {
                                    info = updated
                                }
                                isUpdatingLock = false
                            }
                        } label: {
                            HStack {
                                Label(info.isLocked ? "解锁文件" : "锁定文件",
                                      systemImage: info.isLocked ? "lock.open" : "lock")
                                Spacer()
                                if isUpdatingLock { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isUpdatingLock)
                    } footer: {
                        Text("锁定后文件不能修改、重命名或删除；修改前请先解锁。")
                    }
                }
            }
            .overlay(alignment: .top) {
                if let copiedTitle {
                    Text("已复制 \(copiedTitle)")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .modifier(NativeGlassPanelBackground(cornerRadius: 18))
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .navigationTitle(info.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.15)) { copiedTitle = title }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                if copiedTitle == title {
                    withAnimation(.easeIn(duration: 0.15)) { copiedTitle = nil }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(value)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
