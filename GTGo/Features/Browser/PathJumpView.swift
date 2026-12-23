import SwiftUI

/// 前往指定路径，并在输入时给出当前目录的匹配建议。
struct PathJumpView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let start: URL
    let onGo: (URL) -> Void

    @State private var text: String
    @State private var suggestions: [FileEntry] = []
    @State private var task: Task<Void, Never>?

    init(start: URL, onGo: @escaping (URL) -> Void) {
        self.start = start
        self.onGo = onGo
        _text = State(initialValue: start.path)
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    TextField("路径", text: $text)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { go() }
                } header: {
                    Text("路径")
                } footer: {
                    Text("支持绝对路径或相对当前目录的路径。")
                }

                if !suggestions.isEmpty {
                    Section("建议") {
                        ForEach(suggestions) { entry in
                            Button {
                                choose(entry)
                            } label: {
                                HStack(spacing: 10) {
                                    FileIcon(entry: entry)
                                    Text(entry.name)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    if entry.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("前往路径")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("前往") { go() }
                }
            }
            .onAppear { refreshSuggestions() }
            .compatOnChange(of: text) { _, _ in refreshSuggestions() }
            .onDisappear { task?.cancel() }
        }
    }

    private func resolveURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed) }
        return start.appendingPathComponent(trimmed)
    }

    private func refreshSuggestions() {
        task?.cancel()
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = start
        task = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let target: URL
            if raw.hasPrefix("/") {
                target = URL(fileURLWithPath: raw)
            } else {
                target = base.appendingPathComponent(raw)
            }
            let parent: URL
            let prefix: String
            if raw.isEmpty || raw.hasSuffix("/") {
                parent = target
                prefix = ""
            } else {
                parent = target.deletingLastPathComponent()
                prefix = target.lastPathComponent
            }
            let list = await model.listEntries(at: parent) ?? []
            let filtered = list.filter { entry in
                prefix.isEmpty || entry.name.localizedCaseInsensitiveContains(prefix)
            }.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                suggestions = Array(filtered.prefix(20))
            }
        }
    }

    private func choose(_ entry: FileEntry) {
        if entry.isDirectory {
            text = entry.url.path + "/"
            refreshSuggestions()
        } else {
            text = entry.url.path
            go()
        }
    }

    private func go() {
        guard let url = resolveURL(text) else { return }
        dismiss()
        onGo(url)
    }
}
