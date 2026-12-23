import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Merged selection toolbar cluster in ONE toolbar item so neighbouring
/// buttons never get collapsed: [✕ exit][选择/全选]. The ✕ slot is always
/// reserved (invisible when inactive) so 选择/全选 never shifts position.
/// Initial "选择" has no long-press action; in selection mode it becomes
/// "全选" (tap toggles all, long-press offers 反选/全不选).
struct SelectionToolbar: ToolbarContent {
    @Binding var selectionMode: Bool
    @Binding var selection: Set<String>
    let allIDs: () -> [String]

    private var allSelected: Bool {
        let ids = allIDs()
        return !ids.isEmpty && selection.count == ids.count
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            HStack(spacing: 10) {
                if selectionMode {
                    Button {
                        selectionMode = false
                        selection = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("退出选择")
                }

                if selectionMode {
                    Menu {
                        Button {
                            selection = Set(allIDs()).subtracting(selection)
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Label("反选", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            selection = []
                        } label: {
                            Label("全不选", systemImage: "xmark.circle")
                        }
                    } label: {
                        Text("全选")
                            .font(.footnote.weight(.semibold))
                    } primaryAction: {
                        selection = allSelected ? [] : Set(allIDs())
                    }
                } else {
                    Button("选择") {
                        selectionMode = true
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
    }
}

enum FileKind {
    static func symbol(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        guard let type = UTType(filenameExtension: entry.pathExtension) else { return "doc.fill" }
        if type.conforms(to: .image) { return "photo.fill" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "video.fill" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .pdf) { return "doc.richtext.fill" }
        if type.conforms(to: .spreadsheet) { return "tablecells.fill" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle.fill" }
        if type.conforms(to: .archive) { return "archivebox.fill" }
        if type.conforms(to: .plainText) || type.conforms(to: .text) { return "doc.plaintext.fill" }
        if type.conforms(to: .sourceCode) { return "chevron.left.forwardslash.chevron.right" }
        return "doc.fill"
    }

    static func tint(for entry: FileEntry) -> Color {
        if entry.isDirectory { return Theme.accent }
        guard let type = UTType(filenameExtension: entry.pathExtension) else { return .gray }
        if type.conforms(to: .image) { return Theme.adaptive(light: 0x9B51E0, dark: 0xC48CFF) }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return Theme.adaptive(light: 0xD6336C, dark: 0xFF7AA8) }
        if type.conforms(to: .audio) { return Theme.indigo }
        if type.conforms(to: .pdf) { return Theme.adaptive(light: 0xD63A3A, dark: 0xFF7A7A) }
        if type.conforms(to: .spreadsheet) { return Theme.green }
        if type.conforms(to: .presentation) { return Theme.adaptive(light: 0xE07A1F, dark: 0xFFB066) }
        if type.conforms(to: .archive) { return Theme.brown }
        if type.conforms(to: .plainText) || type.conforms(to: .text) { return Theme.adaptive(light: 0x5B6B7F, dark: 0xAAB7C7) }
        if type.conforms(to: .sourceCode) { return Theme.teal }
        return Theme.adaptive(light: 0x6B7684, dark: 0xA3ADBA)
    }

    static func description(for entry: FileEntry) -> String {
        if entry.isDirectory { return "文件夹" }
        let ext = entry.pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let description = type.localizedDescription else {
            return ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件"
        }
        return description
    }
}

struct FileIcon: View {
    let entry: FileEntry
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: FileKind.symbol(for: entry))
            .font(.system(size: size * 0.62, weight: .regular))
            .foregroundStyle(FileKind.tint(for: entry))
            .frame(width: size + 4, height: size)
    }
}

struct BusyOverlay: View {
    let isVisible: Bool
    let text: String

    var body: some View {
        ZStack {
            if isVisible {
                Color.black.opacity(0.06)
                    .ignoresSafeArea()
                    .transition(.opacity)
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                    if !text.isEmpty {
                        Text(text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .modifier(NativeGlassPanelBackground(cornerRadius: 16))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: isVisible)
        .allowsHitTesting(isVisible)
    }
}

struct AccountScopeMenu: View {
    @EnvironmentObject private var model: AppModel

    var showsLabel: Bool = false
    @State private var hashes: [String] = []

    var body: some View {
        Menu {
            Button {
                model.setAccountScope(nil)
            } label: {
                Label("全部账户", systemImage: model.accountScope == nil ? "checkmark" : "person.2")
            }

            if !hashes.isEmpty {
                Divider()
                ForEach(hashes, id: \.self) { hash in
                    Button {
                        model.setAccountScope(hash)
                    } label: {
                        Label(
                            AppModel.accountShortName(hash),
                            systemImage: model.accountScope == hash ? "checkmark" : "person.crop.circle"
                        )
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.accountScope == nil ? "person.crop.circle" : "line.3.horizontal.decrease.circle.fill")
                if showsLabel {
                    Text(model.accountScope == nil ? "来源" : AppModel.accountShortName(model.accountScope ?? ""))
                        .font(.footnote.weight(.semibold))
                }
            }
        }
        .accessibilityLabel("账户：\(model.accountScopeLabel)")
        .task(id: model.isResolved) {
            hashes = await model.accountHashes()
            model.validateAccountScope(against: hashes)
        }
    }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    var message: String = ""

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            if !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
    }
}

/// System Liquid Glass panel on iOS 26+; system material fallback otherwise.
struct NativeGlassPanelBackground: ViewModifier {
    var cornerRadius: CGFloat = 20

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

extension View {
    /// Native Liquid Glass button style on iOS 26+ (`.glass` / `.glassProminent`).
    @ViewBuilder
    func nativeGlassButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent).tint(Theme.accentFill)
            } else {
                buttonStyle(.glass)
            }
        } else {
            if prominent {
                buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Theme.accentFill)
            } else {
                buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
    }

    /// Native bottom action bar (Liquid Glass `safeAreaBar` on iOS 26+).
    @ViewBuilder
    func nativeBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom) { bar() }
        } else {
            safeAreaInset(edge: .bottom) {
                bar().frame(maxWidth: .infinity).background(.bar)
            }
        }
    }
}

/// Selection-mode share action rendered with the native glass bottom bar.
struct NativeShareBarButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "square.and.arrow.up")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .nativeGlassButtonStyle(prominent: true)
        .accessibilityIdentifier("shareBar")
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }
}

/// Selection actions: share files, batch copy/move, and text/delete overflow menu.
struct SelectionActionBar: View {
    let count: Int
    let namesText: String
    let pathsText: String
    let onShare: () -> Void
    let onCopy: () -> Void
    let onMove: () -> Void
    var onDelete: (() -> Void)? = nil
    @State private var legacyShareText: String?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onShare) {
                Label("分享 \(count)", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .nativeGlassButtonStyle(prominent: true)
            .accessibilityIdentifier("shareBar")

            Button(action: onCopy) {
                Label("复制", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .nativeGlassButtonStyle()

            Button(action: onMove) {
                Label("移动", systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .nativeGlassButtonStyle()

            Menu {
                if !namesText.isEmpty {
                    if #available(iOS 16.0, *) {
                        ShareLink(item: namesText) {
                            Label("分享名称", systemImage: "textformat")
                        }
                    } else {
                        Button { legacyShareText = namesText } label: {
                            Label("分享名称", systemImage: "textformat")
                        }
                    }
                }
                if !pathsText.isEmpty {
                    if #available(iOS 16.0, *) {
                        ShareLink(item: pathsText) {
                            Label("分享路径", systemImage: "folder")
                        }
                    } else {
                        Button { legacyShareText = pathsText } label: {
                            Label("分享路径", systemImage: "folder")
                        }
                    }
                }
                if let onDelete {
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("删除", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 40, height: 40)
            }
            .nativeGlassButtonStyle()
            .compatCircleButtonBorder()
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .sheet(item: Binding(
            get: { legacyShareText.map { LegacySharePayload(text: $0) } },
            set: { legacyShareText = $0?.text }
        )) { payload in
            ShareSheet(items: [payload.text])
        }
    }
}

private struct LegacySharePayload: Identifiable {
    let id = UUID()
    let text: String
}
