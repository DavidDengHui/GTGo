import SwiftUI
import UIKit

struct FileInspectorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let entry: FileEntry
    @State private var kind: InspectorKind
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var truncated = false

    // 文本 / Hex
    @State private var textContent = ""
    @State private var hexData = Data()
    @State private var hexOffset = 0
    @State private var hexMatchOffset: Int?
    @State private var hexSearchMessage: String?

    // Plist
    @State private var plistRows: [PlistDisplayRow] = []

    // SQLite
    @State private var stagedURL: URL?
    @State private var tables: [SQLiteTableInfo] = []
    @State private var selectedTable: String?
    @State private var sqliteColumns: [String] = []
    @State private var sqliteRows: [[String]] = []
    @State private var sqliteTask: Task<Void, Never>?

    init(entry: FileEntry, initialKind: InspectorKind) {
        self.entry = entry
        _kind = State(initialValue: initialKind)
        #if DEBUG
        if let q = ProcessInfo.processInfo.environment["GT_INSPECTOR_QUERY"] {
            _searchText = State(initialValue: q)
        }
        #endif
    }

    var body: some View {
        CompatNavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在读取…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "无法查看", message: errorMessage)
                } else {
                    content
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("\(entry.name) · \(kind.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ForEach(InspectorKind.allCases) { candidate in
                            Button {
                                kind = candidate
                            } label: {
                                Label(candidate.title, systemImage: kind == candidate ? "checkmark" : candidate.symbol)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("打开方式")
                }
            }
        }
        .compatSheetDetentsLarge()
        .task(id: kind) { await load() }
        .compatOnChange(of: searchText) { _, _ in
            guard kind == .sqlite else { return }
            scheduleSQLiteRows()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .text: textViewer
        case .plist: plistViewer
        case .sqlite: sqliteViewer
        case .hex: hexViewer
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(kind == .hex ? "查找文本或十六进制" : "搜索内容", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    if kind == .hex { findInHex() }
                }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    if kind == .hex { hexMatchOffset = nil; hexSearchMessage = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var textViewer: some View {
        VStack(spacing: 0) {
            searchBar
            if truncated {
                Text("文件过大，仅显示前 2 MB。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            if !searchText.isEmpty {
                Text("匹配 \(matchCount(in: textContent, query: searchText)) 处")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }
            ScrollView {
                Text(highlighted(textContent, query: searchText))
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private var plistViewer: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rows = query.isEmpty ? plistRows : plistRows.filter {
            $0.path.lowercased().contains(query) || $0.value.lowercased().contains(query)
        }
        return VStack(spacing: 0) {
            searchBar
            if rows.isEmpty {
                EmptyHint(symbol: "list.bullet.rectangle", title: "无匹配内容", message: plistRows.isEmpty ? "无法解析该 Plist" : "")
            } else {
                List {
                    Section {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    if row.depth > 0 {
                                        Color.clear.frame(width: CGFloat(row.depth) * 12, height: 1)
                                    }
                                    Text(row.key)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.accent)
                                    Spacer(minLength: 0)
                                }
                                Text(row.value)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = row.value
                                } label: {
                                    Label("复制值", systemImage: "doc.on.doc")
                                }
                                Button {
                                    UIPasteboard.general.string = row.path
                                } label: {
                                    Label("复制路径", systemImage: "arrow.triangle.branch")
                                }
                            }
                        }
                    } footer: {
                        Text(query.isEmpty ? "共 \(plistRows.count) 项" : "匹配 \(rows.count) 项")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private var sqliteViewer: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(tables) { table in
                        Button {
                            selectedTable = table.name
                            scheduleSQLiteRows(immediate: true)
                        } label: {
                            Label("\(table.name)\(table.type == "view" ? "（视图）" : "")",
                                  systemImage: selectedTable == table.name ? "checkmark" : "tablecells")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "tablecells")
                        Text(selectedTable ?? "选择数据表")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                }
                Spacer()
                if let selectedTable {
                    Text("\(sqliteRows.count) 行")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            searchBar
            if tables.isEmpty {
                EmptyHint(symbol: "cylinder.split.1x2", title: "没有数据表", message: "数据库中没有可查看的表或视图")
            } else if sqliteRows.isEmpty {
                EmptyHint(symbol: "tablecells", title: "无数据", message: searchText.isEmpty ? "该表为空" : "没有匹配的行")
            } else {
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(sqliteColumns.joined(separator: " | "))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemGroupedBackground))
                        Divider()
                        ForEach(Array(sqliteRows.enumerated()), id: \.offset) { _, row in
                            Text(row.joined(separator: " | "))
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private var hexViewer: some View {
        let page = hexPageLines()
        return VStack(spacing: 0) {
            searchBar
            if truncated {
                Text("文件过大，仅显示前 8 MB。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }
            if let hexMatchOffset {
                Text(String(format: "找到匹配：0x%X", hexMatchOffset))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            } else if let hexSearchMessage {
                Text(hexSearchMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }
            ScrollView([.horizontal, .vertical]) {
                Text(page.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
            HStack {
                Button {
                    hexOffset = max(0, hexOffset - 512)
                } label: {
                    Label("上一页", systemImage: "chevron.left")
                }
                .disabled(hexOffset <= 0)
                Spacer()
                Text(String(format: "0x%X / %@", hexOffset, Format.bytes(Int64(hexData.count))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    hexOffset = min(max(0, hexData.count - 1) / 512 * 512, hexOffset + 512)
                } label: {
                    Label("下一页", systemImage: "chevron.right")
                }
                .disabled(hexOffset + 512 >= hexData.count)
            }
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        errorMessage = nil
        truncated = false
        hexMatchOffset = nil
        hexSearchMessage = nil
        switch kind {
        case .text:
            if let result = await model.readInspectionData(for: entry, maxBytes: 2 * 1024 * 1024) {
                textContent = String(data: result.data, encoding: .utf8) ?? String(decoding: result.data, as: UTF8.self)
                truncated = result.truncated
            } else {
                errorMessage = "无法读取文本内容。"
            }
        case .plist:
            if let result = await model.readInspectionData(for: entry, maxBytes: 8 * 1024 * 1024) {
                truncated = result.truncated
                do {
                    let plist = try PropertyListSerialization.propertyList(from: result.data, options: [], format: nil)
                    var rows: [PlistDisplayRow] = []
                    flattenPlist(plist, key: "root", path: "root", depth: 0, into: &rows)
                    plistRows = rows
                } catch {
                    errorMessage = "无法解析 Plist：\(error.localizedDescription)"
                }
            } else {
                errorMessage = "无法读取 Plist 文件。"
            }
        case .hex:
            if let result = await model.readInspectionData(for: entry, maxBytes: 8 * 1024 * 1024) {
                hexData = result.data
                truncated = result.truncated
                hexOffset = 0
                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { findInHex() }
            } else {
                errorMessage = "无法读取文件。"
            }
        case .sqlite:
            if let staged = await model.stageForInspection(entry) {
                stagedURL = staged
                do {
                    let list = try SQLiteInspector.tables(at: staged.path)
                    tables = list
                    selectedTable = list.first?.name
                    if selectedTable != nil { scheduleSQLiteRows(immediate: true) }
                } catch {
                    errorMessage = error.localizedDescription
                }
            } else {
                errorMessage = "无法准备数据库副本。"
            }
        }
        isLoading = false
    }

    private func scheduleSQLiteRows(immediate: Bool = false) {
        sqliteTask?.cancel()
        guard let stagedURL, let table = selectedTable else { return }
        let query = searchText
        sqliteTask = Task { @MainActor in
            if !immediate { try? await compatSleep(0.25) }
            guard !Task.isCancelled else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try SQLiteInspector.rows(at: stagedURL.path, table: table, search: query)
                }.value
                guard !Task.isCancelled else { return }
                sqliteColumns = result.columns
                sqliteRows = result.rows
            } catch {
                guard !Task.isCancelled else { return }
                sqliteColumns = []
                sqliteRows = []
                errorMessage = error.localizedDescription
            }
        }
    }

    private func flattenPlist(_ value: Any, key: String, path: String, depth: Int, into rows: inout [PlistDisplayRow]) {
        if let dict = value as? [String: Any] {
            rows.append(PlistDisplayRow(key: key, value: "Dictionary (\(dict.count))", path: path, depth: depth))
            for childKey in dict.keys.sorted() {
                let child = dict[childKey]!
                flattenPlist(child, key: childKey, path: path + "." + childKey, depth: depth + 1, into: &rows)
            }
        } else if let array = value as? [Any] {
            rows.append(PlistDisplayRow(key: key, value: "Array (\(array.count))", path: path, depth: depth))
            for (index, child) in array.enumerated() {
                flattenPlist(child, key: "[\(index)]", path: path + "[\(index)]", depth: depth + 1, into: &rows)
            }
        } else if let number = value as? NSNumber {
            let isBool = CFGetTypeID(number) == CFBooleanGetTypeID()
            rows.append(PlistDisplayRow(key: key, value: isBool ? (number.boolValue ? "true" : "false") : number.stringValue, path: path, depth: depth))
        } else if let date = value as? Date {
            rows.append(PlistDisplayRow(key: key, value: Format.detailDate(date), path: path, depth: depth))
        } else if let data = value as? Data {
            rows.append(PlistDisplayRow(key: key, value: "<Data \(data.count) bytes>", path: path, depth: depth))
        } else {
            rows.append(PlistDisplayRow(key: key, value: String(describing: value), path: path, depth: depth))
        }
    }

    private func hexPageLines() -> [String] {
        guard !hexData.isEmpty else { return ["(空文件)"] }
        let pageSize = 512
        let end = min(hexData.count, hexOffset + pageSize)
        guard hexOffset < end else { return [] }
        var lines: [String] = []
        var offset = hexOffset
        while offset < end {
            let lineEnd = min(end, offset + 16)
            let slice = hexData.subdata(in: offset..<lineEnd)
            var hex = ""
            var ascii = ""
            for byte in slice {
                hex += String(format: "%02X ", byte)
                if byte >= 0x20 && byte <= 0x7E {
                    ascii.append(Character(UnicodeScalar(byte)))
                } else {
                    ascii.append(".")
                }
            }
            let padded = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            lines.append(String(format: "%08X  ", offset) + padded + " |" + ascii + "|")
            offset += 16
        }
        return lines
    }

    private func findInHex() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        var needle: Data?
        let compact = query.replacingOccurrences(of: " ", with: "")
        if compact.count >= 2, compact.count % 2 == 0, compact.allSatisfy({ $0.isHexDigit }) {
            var bytes = Data()
            var index = compact.startIndex
            while index < compact.endIndex {
                let next = compact.index(index, offsetBy: 2)
                if let byte = UInt8(compact[index..<next], radix: 16) { bytes.append(byte) }
                index = next
            }
            if !bytes.isEmpty { needle = bytes }
        }
        if needle == nil { needle = query.data(using: .utf8) }
        guard let needle else { return }
        if let range = hexData.range(of: needle) {
            hexMatchOffset = range.lowerBound
            hexOffset = (range.lowerBound / 512) * 512
            hexSearchMessage = nil
        } else {
            hexMatchOffset = nil
            hexSearchMessage = "未找到匹配内容"
        }
    }

    private func matchCount(in text: String, query: String) -> Int {
        guard !query.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: query, options: [.caseInsensitive], range: searchRange) {
            count += 1
            searchRange = range.upperBound..<text.endIndex
            if count > 9999 { break }
        }
        return count
    }

    private func highlighted(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty else { return result }
        var searchStart = text.startIndex
        while let range = text.range(of: query, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
            if let lower = AttributedString.Index(range.lowerBound, within: result),
               let upper = AttributedString.Index(range.upperBound, within: result) {
                result[lower..<upper].foregroundColor = Theme.accent
                result[lower..<upper].backgroundColor = Color.yellow.opacity(0.35)
            }
            searchStart = range.upperBound
        }
        return result
    }
}

private struct PlistDisplayRow: Identifiable {
    let id = UUID()
    let key: String
    let value: String
    let path: String
    let depth: Int
}
