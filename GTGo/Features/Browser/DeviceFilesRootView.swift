import SwiftUI
import UIKit

/// 整机根目录与应用容器浏览器入口（参考 WQ Files 的最新实现）。
struct DeviceFilesRootView: View {
    @EnvironmentObject private var router: AppRouter

    @State private var roots: [DeviceRootEntry] = []
    @State private var containers: [DeviceContainerEntry] = []
    @State private var groups: [DeviceContainerEntry] = []
    @State private var isLoading = true
    @State private var query = ""

    private var filteredContainers: [DeviceContainerEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return containers }
        return containers.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.bundleID.localizedCaseInsensitiveContains(trimmed)
                || $0.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var filteredGroups: [DeviceContainerEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return groups }
        return groups.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        List {
            Section {
                if isLoading && roots.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在扫描整机根目录…")
                            .foregroundStyle(.secondary)
                    }
                } else if roots.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("无法访问整机根目录")
                            .font(.subheadline.weight(.semibold))
                        Text(SandboxEscape.shared().statusDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("打开访问设置") {
                            router.showAccessSetup = true
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(roots) { root in
                        Button {
                            open(root.url, title: root.title)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: root.symbol)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(root.title)
                                        .foregroundStyle(.primary)
                                    Text(root.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("device-root-\(root.path)")
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = root.path
                            } label: {
                                Label("复制路径", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            } header: {
                Text("整机根目录")
            } footer: {
                Text("直接浏览设备上可访问的系统根目录、媒体与应用容器。")
            }

            Section {
                if isLoading && containers.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在识别应用容器…")
                            .foregroundStyle(.secondary)
                    }
                } else if filteredContainers.isEmpty {
                    Text(query.isEmpty ? "未发现应用数据容器" : "没有匹配的应用容器")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredContainers) { entry in
                        containerRow(entry)
                    }
                }
            } header: {
                Text("应用数据容器（\(containers.count)）")
            } footer: {
                Text("包含应用与扩展容器，长按可复制 Bundle ID 或容器路径。")
            }

            if !groups.isEmpty {
                Section {
                    if filteredGroups.isEmpty {
                        Text("没有匹配的共享应用组")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredGroups) { entry in
                            containerRow(entry, symbol: "folder.badge.person.crop")
                        }
                    }
                } header: {
                    Text("共享应用组（\(groups.count)）")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("整机文件")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索应用名称或 Bundle ID")
        .task { await load() }
        .refreshable { await load() }
    }

    private func containerRow(_ entry: DeviceContainerEntry, symbol: String? = nil) -> some View {
        Button {
            open(entry.url, title: entry.name)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol ?? (entry.isExtension ? "puzzlepiece.extension" : "app.fill"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(entry.isExtension ? Theme.teal : Theme.indigo)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("device-container-\(entry.bundleID.isEmpty ? entry.path : entry.bundleID)")
        .contextMenu {
            if !entry.bundleID.isEmpty {
                Button {
                    UIPasteboard.general.string = entry.bundleID
                } label: {
                    Label("复制 Bundle ID", systemImage: "doc.on.doc")
                }
            }
            Button {
                UIPasteboard.general.string = entry.path
            } label: {
                Label("复制容器路径", systemImage: "folder")
            }
        }
    }

    private func open(_ url: URL, title: String) {
        SandboxEscape.shared().grantAccess(url.path)
        router.path.append(.titledBrowser(url, title))
    }

    @MainActor
    private func load() async {
        if roots.isEmpty { isLoading = true }
        let snapshot = await Task.detached(priority: .userInitiated) {
            (DeviceStorageService.availableRoots(),
             DeviceStorageService.containerEntries(),
             DeviceStorageService.groupEntries())
        }.value
        roots = snapshot.0
        containers = snapshot.1
        groups = snapshot.2
        isLoading = false
    }
}
