import SwiftUI
import UIKit

struct StorageOverviewView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var items: [DeviceCacheItem] = []
    @State private var selected: Set<String> = []
    @State private var isLoading = true
    @State private var scanProgress: DeviceScanProgress?
    @State private var isCleaning = false
    @State private var scannedContainers = 0
    @State private var failedContainers = 0
    @State private var showCleanConfirm = false
    @State private var cleanResult: String?

    private var selectedItems: [DeviceCacheItem] {
        items.filter { selected.contains($0.id) }
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.bytes }
    }

    private var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text(scanProgress?.title ?? "正在扫描全部应用缓存…")
                        .font(.subheadline.weight(.medium))
                    if let detail = scanProgress?.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    } else {
                        Text("扫描所有应用与扩展的 Library/Caches 和 tmp")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    if let progress = scanProgress {
                        if let fraction = progress.fraction {
                            VStack(spacing: 6) {
                                ProgressView(value: fraction)
                                    .progressViewStyle(.linear)
                                    .frame(maxWidth: 280)
                                HStack {
                                    Text("\(progress.completed) / \(progress.total)")
                                    Spacer()
                                    Text("\(Int((fraction * 100).rounded()))%")
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: 280)
                            }
                            .padding(.top, 4)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .frame(maxWidth: 280)
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("storage-scan-progress")
            } else {
                list
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
        .alert("清理选中缓存？", isPresented: $showCleanConfirm) {
            Button("清理", role: .destructive) {
                Task { await cleanSelected() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清理 \(selectedItems.count) 个应用的缓存，预计释放 \(Format.bytes(selectedBytes))。只删除 Library/Caches 与 tmp 中的内容，不影响应用数据与文稿。")
        }
        .alert("清理完成", isPresented: Binding(
            get: { cleanResult != nil },
            set: { if !$0 { cleanResult = nil } }
        )) {
            Button("好", role: .cancel) { cleanResult = nil }
        } message: {
            Text(cleanResult ?? "")
        }
    }

    private var list: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Format.bytes(totalBytes))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                        Text("可清理缓存")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("已扫描 \(scannedContainers) 个应用/扩展容器" + (failedContainers > 0 ? " · \(failedContainers) 个部分受限" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button {
                            Task { await load() }
                        } label: {
                            Label("重新扫描", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        Button {
                            toggleAll()
                        } label: {
                            Label(selected.count == items.count && !items.isEmpty ? "取消全选" : "全选",
                                  systemImage: selected.count == items.count && !items.isEmpty ? "circle.dashed" : "checkmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .disabled(items.isEmpty)
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("整机应用缓存")
            } footer: {
                Text("统一扫描所有应用与扩展的 Library/Caches 与 tmp；GT Go 自身缓存已自动保护。")
            }

            Section {
                if items.isEmpty {
                    Text("未发现可清理的应用缓存")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        Button {
                            toggle(item.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selected.contains(item.id) ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if item.isExtension {
                                            Text("扩展")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(Theme.teal)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Theme.teal.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    Text(item.bundleID.isEmpty ? item.detail : "\(item.bundleID) · \(item.detail)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                Text(Format.bytes(item.bytes))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("cache-item-\(item.bundleID.isEmpty ? item.id : item.bundleID)")
                        .contextMenu {
                            Button {
                                let url = item.cachesURL ?? item.containerURL
                                SandboxEscape.shared().grantAccess(item.containerPath)
                                router.path.append(.titledBrowser(url, item.name))
                            } label: {
                                Label("查看缓存目录", systemImage: "folder")
                            }
                            Button {
                                SandboxEscape.shared().grantAccess(item.containerPath)
                                router.path.append(.titledBrowser(item.containerURL, item.name))
                            } label: {
                                Label("查看应用容器", systemImage: "externaldrive")
                            }
                            Button {
                                UIPasteboard.general.string = item.containerPath
                            } label: {
                                Label("复制容器路径", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("可清理应用（\(items.count)）")
                    Spacer()
                    if !selected.isEmpty {
                        Text("已选 \(selected.count) 项")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    showCleanConfirm = true
                } label: {
                    HStack {
                        Label(isCleaning ? "正在清理…" : "清理选中缓存", systemImage: "trash")
                            .foregroundStyle(selected.isEmpty ? .secondary : Theme.red)
                        Spacer()
                        Text(Format.bytes(selectedBytes))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .disabled(selected.isEmpty || isCleaning)
            } footer: {
                Text("清理时只删除缓存目录内的内容，保留目录本身；正在运行的应用可能拒绝部分文件，将在结果中提示。")
            }

            Section("广铁通文件") {
                Button {
                    model.exportFileList()
                } label: {
                    Label("导出清单（CSV）", systemImage: "square.and.arrow.up")
                }

                Button {
                    router.path.append(.accounts)
                } label: {
                    Label("按账户查看", systemImage: "person.crop.rectangle.stack")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }

    private func toggleAll() {
        if selected.count == items.count && !items.isEmpty {
            selected.removeAll()
        } else {
            selected = Set(items.map(\.id))
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        scanProgress = DeviceScanProgress(title: "正在扫描全部应用缓存…", detail: "准备读取应用与扩展容器…",
                                          completed: 0, total: 0)
        let progressHandler: @Sendable (DeviceScanProgress) -> Void = { update in
            Task { @MainActor in
                scanProgress = update
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            DeviceStorageService.scanCaches(progress: progressHandler)
        }.value
        items = result.items
        scannedContainers = result.scannedContainers
        failedContainers = result.failedContainers
        selected = selected.intersection(Set(items.map(\.id)))
        scanProgress = nil
        isLoading = false
    }

    @MainActor
    private func cleanSelected() async {
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        isCleaning = true
        let result = await Task.detached(priority: .userInitiated) {
            DeviceStorageService.cleanCaches(items: targets)
        }.value
        isCleaning = false
        await load()
        var text = "已清理 \(result.removedItems) 项缓存，释放 \(Format.bytes(result.freedBytes))。"
        if result.failedDirectories > 0 {
            text += " 有 \(result.failedDirectories) 个缓存目录的部分文件无法删除。"
        }
        cleanResult = text
    }
}

struct AccountFilesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var folders: [AccountFolder] = []
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在统计账户…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if folders.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "person.crop.rectangle.stack",
                        title: "暂无账户缓存",
                        message: ""
                    )
                }
                .refreshable { await load() }
            } else {
                list
            }
        }
        .navigationTitle("按账户查看")
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
    }

    private var list: some View {
        List {
            Section {
                ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                    Button {
                        router.path.append(.browser(folder.url))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.square.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(index == 0 ? Theme.accent : Theme.teal)
                                .frame(width: 34)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(shortHash(folder.hash))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if model.accountScope == folder.hash {
                                        Text("当前")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Theme.green)
                                    } else if index == 0 {
                                        Text("最大")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                Text("\(Format.bytes(folder.bytes)) · \(folder.itemCount) 个项目")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if model.accountScope != folder.hash {
                            Button {
                                model.setAccountScope(folder.hash)
                            } label: {
                                Label("仅显示此账户数据", systemImage: "line.3.horizontal.decrease.circle")
                            }
                        }
                        if model.accountScope != nil {
                            Button {
                                model.setAccountScope(nil)
                            } label: {
                                Label("显示全部账户", systemImage: "person.2")
                            }
                        }
                    }
                }
            } header: {
                Text("账户缓存")
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
    }

    private func shortHash(_ hash: String) -> String {
        hash.count > 12 ? "账户 \(hash.prefix(10))…" : "账户 \(hash)"
    }

    private func load() async {
        if folders.isEmpty { isLoading = true }
        folders = await model.accountFolders()
        isLoading = false
    }
}
