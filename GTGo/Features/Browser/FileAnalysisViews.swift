import SwiftUI

struct DiskUsageView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let folder: URL
    @State private var slices: [DiskUsageSlice] = []
    @State private var isLoading = true

    private let palette: [Color] = [Theme.accent, Theme.indigo, Theme.teal, Theme.green, Theme.amber, Theme.purple, Theme.red, Theme.brown]

    private var totalBytes: Int64 {
        slices.reduce(0) { $0 + max(0, $1.bytes) }
    }

    private var chartSlices: [(slice: DiskUsageSlice, color: Color)] {
        let positives = slices.filter { $0.bytes > 0 }
        guard positives.count > 8 else {
            return positives.enumerated().map { ($0.element, palette[$0.offset % palette.count]) }
        }
        let kept = Array(positives.prefix(7)).enumerated().map { ($0.element, palette[$0.offset % palette.count]) }
        let rest = positives.dropFirst(7)
        let restBytes = rest.reduce(Int64(0)) { $0 + $1.bytes }
        var result = kept
        if restBytes > 0 {
            let restSlice = DiskUsageSlice(name: "其他", url: folder, bytes: restBytes, isDirectory: true)
            result.append((restSlice, palette[7 % palette.count]))
        }
        return result
    }

    var body: some View {
        CompatNavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在统计磁盘占用…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if slices.isEmpty {
                    EmptyHint(symbol: "folder", title: "没有可统计的内容", message: "")
                } else {
                    List {
                        Section {
                            VStack(spacing: 16) {
                                pieChart
                                    .frame(width: 190, height: 190)
                                Text("合计 \(Format.bytes(totalBytes))")
                                    .font(.headline)
                                if totalBytes == 0 {
                                    Text("目录中的文件为空或暂无可统计大小。")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }

                        Section("占用排行") {
                            ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                                Button {
                                    model.showInfo(forURL: slice.url)
                                } label: {
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(palette[index % palette.count])
                                            .frame(width: 10, height: 10)
                                        Image(systemName: slice.isDirectory ? "folder.fill" : FileIcon.fileSymbol(for: slice.url))
                                            .foregroundStyle(palette[index % palette.count])
                                            .frame(width: 20)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(slice.name)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if totalBytes > 0 {
                                                Text(String(format: "%.1f%%", Double(slice.bytes) / Double(totalBytes) * 100))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        Text(Format.bytes(slice.bytes))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("磁盘占用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .task { await load() }
    }

    private var pieChart: some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(Color(uiColor: .secondarySystemFill))
                if totalBytes > 0 {
                    let size = min(geo.size.width, geo.size.height)
                    let center = CGPoint(x: size / 2, y: size / 2)
                    let radius = size / 2 - 2
                    let total = Double(totalBytes)
                    ForEach(Array(chartSlices.enumerated()), id: \.offset) { index, item in
                        let startAngle = chartSlices.prefix(index).reduce(0.0) { $0 + Double(max(0, $1.slice.bytes)) / total * 360.0 }
                        let sweep = Double(max(0, item.slice.bytes)) / total * 360.0
                        Path { path in
                            path.move(to: center)
                            path.addArc(center: center,
                                        radius: radius,
                                        startAngle: .degrees(startAngle - 90),
                                        endAngle: .degrees(startAngle + sweep - 90),
                                        clockwise: false)
                            path.closeSubpath()
                        }
                        .fill(item.color)
                        .overlay(
                            Path { path in
                                path.move(to: center)
                                path.addArc(center: center,
                                            radius: radius,
                                            startAngle: .degrees(startAngle - 90),
                                            endAngle: .degrees(startAngle + sweep - 90),
                                            clockwise: false)
                                path.closeSubpath()
                            }
                            .stroke(Color(uiColor: .systemBackground), lineWidth: 1)
                        )
                    }
                }
            }
            .frame(width: min(geo.size.width, geo.size.height), height: min(geo.size.width, geo.size.height))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        let loaded = await model.diskUsage(at: folder) ?? []
        slices = loaded
        isLoading = false
    }
}

private extension FileIcon {
    static func fileSymbol(for url: URL) -> String {
        if let entry = try? FileEntry(url: url) { return FileKind.symbol(for: entry) }
        return "doc.fill"
    }
}

struct LargestFilesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let folder: URL
    @State private var files: [FileEntry] = []
    @State private var isLoading = true

    var body: some View {
        CompatNavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在查找大文件…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if files.isEmpty {
                    EmptyHint(symbol: "doc", title: "没有找到文件", message: "")
                } else {
                    List(files) { entry in
                        Button {
                            model.showInfo(entry)
                        } label: {
                            HStack(spacing: 12) {
                                FileIcon(entry: entry)
                                VStack(alignment: .leading, spacing: 3) {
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
                                Spacer(minLength: 0)
                                Text(Format.bytes(entry.size ?? 0))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                model.showInfo(entry)
                            } label: {
                                Label("简介", systemImage: "info.circle")
                            }
                            Button {
                                model.share([entry])
                            } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("最大文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .task { await load() }
    }

    @MainActor
    private func load() async {
        isLoading = true
        files = await model.largestFiles(in: folder, limit: 100) ?? []
        isLoading = false
    }
}
