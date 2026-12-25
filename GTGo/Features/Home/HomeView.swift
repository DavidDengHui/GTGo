import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var sharedInbox = SharedInboxStore.shared

    @State private var accounts: [String] = []
    @State private var favoritesEditing = false
    @State private var favoriteFrames: [String: CGRect] = [:]
    @State private var favoriteDragSnapshot: [String: CGRect] = [:]
    @State private var draggingFavorite: String?
    @State private var favoriteDragPoint: CGPoint?
    @State private var favoritePressTask: Task<Void, Never>?
    @State private var favoritePressPoint: CGPoint?
    @State private var favoritePressFired = false

    var body: some View {
        List {
            if model.mode == .unavailable || !model.isResolved {
                statusSection
            }

            if model.accountScope != nil {
                scopeSection
            }

            Section {
                Button {
                    model.shareLatestChat()
                } label: {
                    ActionRowLabel(
                        title: "聊天文件",
                        symbol: "bubble.left.and.bubble.right.fill",
                        tint: Theme.accent
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.attachments(.chat))
                    } label: {
                        Label("查看全部聊天文件", systemImage: "tray.full")
                    }
                }

                Button {
                    model.shareLatestProcess()
                } label: {
                    ActionRowLabel(
                        title: "流程附件",
                        symbol: "doc.text.fill",
                        tint: Theme.teal
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.attachments(.resource))
                    } label: {
                        Label("查看全部流程/邮件附件", systemImage: "tray.full")
                    }
                }

                Button {
                    model.previewLatestMedia()
                } label: {
                    ActionRowLabel(
                        title: "图片媒体",
                        symbol: "photo.fill",
                        tint: Theme.purple
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.imageGallery)
                    } label: {
                        Label("浏览相册", systemImage: "photo.on.rectangle.angled")
                    }
                }
            } header: {
                Text("最新")
            } footer: {
                Text("长按查看全部")
            }

            Section("工具") {
                Button {
                    router.path.append(.search)
                } label: {
                    ActionRowLabel(title: "广铁通搜索", symbol: "magnifyingglass", tint: Theme.indigo, showsChevron: true)
                }
                .foregroundStyle(.primary)

                Button {
                    openBrowser()
                } label: {
                    ActionRowLabel(title: "浏览文件", symbol: "folder.fill", tint: Theme.accent, showsChevron: true)
                }
                .foregroundStyle(.primary)

                Button {
                    sharedInbox.refreshSharedFiles()
                    router.showSharedFiles = true
                } label: {
                    HStack(spacing: 12) {
                        ActionRowLabel(title: "共享文件", symbol: "tray.and.arrow.down.fill", tint: Theme.teal)
                        Spacer(minLength: 8)
                        if !sharedInbox.sharedFiles.isEmpty {
                            Text("\(sharedInbox.sharedFiles.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)

                Button {
                    router.path.append(.storage)
                } label: {
                    ActionRowLabel(title: "存储空间", symbol: "internaldrive.fill", tint: Theme.brown, showsChevron: true)
                }
                .foregroundStyle(.primary)

                Button {
                    router.path.append(.recentlyDeleted)
                } label: {
                    ActionRowLabel(
                        title: "最近删除",
                        symbol: "trash",
                        tint: Theme.red,
                        showsChevron: true
                    )
                }
                .foregroundStyle(.primary)
            }

            favoritesSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("广铁通2.0")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if accounts.count > 1 {
                    accountMenu
                }
            }
        }
        .task(id: model.isResolved) {
            sharedInbox.refreshSharedFiles()
            await loadAccounts()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            sharedInbox.refreshSharedFiles()
        }
        .sheet(isPresented: $router.showSharedFiles) {
            SharedFilesBrowserView()
        }
        .onDisappear { cancelFavoriteLongPress() }
    }

    private func loadAccounts() async {
        accounts = await model.accountHashes()
        model.validateAccountScope(against: accounts)
    }

    private var accountMenu: some View {
        Menu {
            Button {
                model.setAccountScope(nil)
            } label: {
                Label("全部账户", systemImage: model.accountScope == nil ? "checkmark" : "person.2")
            }

            Divider()

            ForEach(accounts, id: \.self) { hash in
                Button {
                    model.setAccountScope(hash)
                } label: {
                    Label(
                        AppModel.accountShortName(hash),
                        systemImage: model.accountScope == hash ? "checkmark" : "person.crop.circle"
                    )
                }
            }
        } label: {
            Image(systemName: model.accountScope == nil ? "person.crop.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("账户：\(model.accountScopeLabel)")
    }

    private var statusSection: some View {
        Section {
            Button {
                router.showAccessSetup = true
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(model.accessLabel)
                        .foregroundStyle(.primary)
                    Spacer()
                    if !model.isResolved {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var scopeSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(Theme.accent)
                Text("仅显示 \(model.accountScopeLabel)")
                    .font(.subheadline)
                Spacer()
                Button("全部") {
                    model.setAccountScope(nil)
                }
                .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        Section {
            if model.favorites.items.isEmpty {
                Button {
                    openBrowser()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "star")
                            .foregroundStyle(Theme.amber)
                        Text("暂无收藏")
                            .foregroundStyle(.secondary)
                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
            } else {
                ZStack(alignment: .leading) {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
                    ], alignment: .leading, spacing: 10) {
                        ForEach(Array(model.favorites.items.enumerated()), id: \.element.id) { index, item in
                            favoriteChipView(item, index: index)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .onPreferenceChange(FavoriteChipFramePreferenceKey.self) { frames in
                        favoriteFrames = frames
                    }
                    if let id = draggingFavorite,
                       let item = model.favorites.items.first(where: { $0.id == id }),
                       let point = favoriteDragPoint {
                        FavoriteChip(item: item, isEditing: true)
                            .frame(width: max(120, favoriteDragSnapshot[id]?.width ?? 150))
                            .scaleEffect(1.04)
                            .position(x: point.x, y: point.y)
                            .allowsHitTesting(false)
                            .zIndex(10)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .coordinateSpace(name: "favoritesCard")
                .contentShape(Rectangle())
                .simultaneousGesture(favoritePressGesture)
            }
        } header: {
            HStack {
                Text("收藏")
                Spacer()
                if !model.favorites.items.isEmpty {
                    if favoritesEditing {
                        Button("完成") {
                            withAnimation(.snappy(duration: 0.2)) { favoritesEditing = false }
                        }
                        .font(.footnote)
                        .textCase(nil)
                    } else {
                        Button("管理") {
                            router.path.append(.favorites)
                        }
                        .font(.footnote)
                        .textCase(nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func favoriteChipView(_ item: FavoriteItem, index: Int) -> some View {
        let entry = model.favoriteEntry(item)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !favoritesEditing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = favoritesEditing ? sin(t * 14 + Double(index) * 0.8) * 0.9 : 0
            FavoriteChip(item: item, isEditing: favoritesEditing)
                .rotationEffect(.degrees(angle))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: FavoriteChipFramePreferenceKey.self,
                    value: [item.id: geo.frame(in: .named("favoritesCard"))]
                )
            }
        )
        .contentShape(Rectangle())
        .opacity(favoritesEditing && draggingFavorite == item.id ? 0.2 : 1)
        .overlay {
            if !favoritesEditing {
                FavoriteContextMenuView(
                    onTap: { openFavorite(item) },
                    onShare: entry.map { entry in { model.share([entry]) } },
                    onInfo: entry.map { entry in { model.showInfo(entry) } },
                    onRemove: { model.favorites.remove(relativePath: item.relativePath) }
                )
            }
        }
    }

    private var favoritePressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("favoritesCard"))
            .onChanged { value in
                if favoritesEditing {
                    if draggingFavorite == nil {
                        guard let item = favoriteItem(at: value.startLocation) else { return }
                        draggingFavorite = item.id
                        favoriteDragSnapshot = favoriteFrames
                    }
                    favoriteDragPoint = value.location
                    updateFavoriteDragOrder(at: value.location)
                    return
                }
                if favoritePressPoint == nil {
                    favoritePressPoint = value.startLocation
                    favoritePressFired = false
                    scheduleFavoriteLongPress(at: value.startLocation)
                }
                if let start = favoritePressPoint,
                   hypot(value.location.x - start.x, value.location.y - start.y) > 12 {
                    favoritePressFired = true
                    cancelFavoriteLongPress()
                }
            }
            .onEnded { value in
                if favoritesEditing {
                    guard draggingFavorite != nil else { return }
                    updateFavoriteDragOrder(at: value.location)
                    withAnimation(.snappy(duration: 0.18)) {
                        draggingFavorite = nil
                        favoriteDragPoint = nil
                        favoriteDragSnapshot = [:]
                    }
                    return
                }
                cancelFavoriteLongPress()
                favoritePressFired = false
            }
    }

    private func scheduleFavoriteLongPress(at point: CGPoint) {
        favoritePressTask?.cancel()
        favoritePressTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { handleFavoriteLongPress(at: point) }
        }
    }

    private func cancelFavoriteLongPress() {
        favoritePressTask?.cancel()
        favoritePressTask = nil
        favoritePressPoint = nil
    }

    private func handleFavoriteLongPress(at point: CGPoint) {
        guard !Task.isCancelled else { return }
        favoritePressFired = true
        favoritePressTask = nil
        favoritePressPoint = nil
        guard !favoritesEditing else { return }
        // 收藏按钮上的长按交给原生 context menu；仅空白处进入编辑态。
        guard favoriteItem(at: point) == nil else { return }
        withAnimation(.snappy(duration: 0.2)) { favoritesEditing = true }
    }

    private func favoriteItem(at point: CGPoint) -> FavoriteItem? {
        model.favorites.items.first { item in
            guard let frame = favoriteFrames[item.id] else { return false }
            return frame.insetBy(dx: -4, dy: -4).contains(point)
        }
    }

    private func openFavorite(_ item: FavoriteItem) {
        if let entry = model.favoriteEntry(item) {
            if entry.isDirectory {
                router.path.append(.browser(entry.url))
            } else {
                model.preview(entry)
            }
        } else {
            model.alert = AlertPayload(title: "收藏已失效", message: item.name)
        }
    }

    private func updateFavoriteDragOrder(at point: CGPoint) {
        guard let id = draggingFavorite,
              let current = model.favorites.items.firstIndex(where: { $0.id == id }) else { return }
        let items = model.favorites.items
        guard let hit = items.first(where: { other in
            guard other.id != id, let frame = favoriteFrames[other.id] else { return false }
            return frame.insetBy(dx: -4, dy: -4).contains(point)
        }), let dest = items.firstIndex(where: { $0.id == hit.id }), dest != current else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.62)) {
            model.favorites.move(relativePath: items[current].relativePath, to: dest)
        }
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .unavailable: return Theme.red
        }
    }

    private func openBrowser() {
        if let root = model.rootURL {
            router.path.append(.browser(root))
        } else {
            router.showAccessSetup = true
        }
    }
}

private struct ActionRowLabel: View {
    let title: String
    let symbol: String
    let tint: Color
    var showsChevron = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(title)
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct FavoriteChip: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    let item: FavoriteItem
    var isEditing: Bool = false

    var body: some View {
        let entry = model.favoriteEntry(item)

        Button {} label: {
            chipLabel(entry: entry)
        }
        .nativeGlassButtonStyle()
        .buttonBorderShape(.capsule)
        .tint(colorScheme == .dark ? Color.primary : nil)
        .allowsHitTesting(false)
    }

    private func chipLabel(entry: FileEntry?) -> some View {
        HStack(spacing: 7) {
            if let entry {
                FileIcon(entry: entry, size: 20)
            } else {
                Image(systemName: "questionmark.folder")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            Text(item.name)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Capsule())
    }

}

private struct FavoriteContextMenuView: UIViewRepresentable {
    let onTap: () -> Void
    let onShare: (() -> Void)?
    let onInfo: (() -> Void)?
    let onRemove: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onShare = onShare
        context.coordinator.onInfo = onInfo
        context.coordinator.onRemove = onRemove
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var onTap: (() -> Void)?
        var onShare: (() -> Void)?
        var onInfo: (() -> Void)?
        var onRemove: (() -> Void)?

        @objc func handleTap() {
            onTap?()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var actions: [UIMenuElement] = []
                if let share = self?.onShare {
                    actions.append(UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { _ in share() })
                }
                if let info = self?.onInfo {
                    actions.append(UIAction(title: "简介", image: UIImage(systemName: "info.circle")) { _ in info() })
                }
                if let remove = self?.onRemove {
                    actions.append(UIAction(title: "取消收藏",
                                            image: UIImage(systemName: "star.slash"),
                                            attributes: .destructive) { _ in remove() })
                }
                return UIMenu(children: actions)
            }
        }
    }
}

private struct FavoriteChipFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ChatFilePickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let payload: ChatSelectionPayload
    @State private var selection: Set<String> = []

    private var rows: [NativeListRowItem] {
        payload.files.map { file in
            NativeListRowItem(
                id: file.id,
                title: file.name,
                subtitle: "\(Format.bytes(file.size)) · \(Format.listDate(file.modifiedAt))",
                symbol: FileKind.symbol(for: file),
                tint: UIColor(FileKind.tint(for: file))
            )
        }
    }

    var body: some View {
        CompatNavigationStack {
            NativeSelectionListView(
                rows: rows,
                caption: "“\(payload.folder.name)” · \(payload.files.count) 个文件",
                accessibilityPrefix: "pick-",
                editing: true,
                selection: $selection,
                onOpen: { _ in },
                menuActions: { _ in [] }
            )
            .navigationTitle("选择文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("全选") {
                        if selection.count == payload.files.count {
                            selection = []
                        } else {
                            selection = Set(payload.files.map(\.id))
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("分享 (\(selection.count))") {
                        let chosen = payload.files.filter { selection.contains($0.id) }
                        model.shareChatFiles(chosen)
                    }
                    .font(.body.weight(.semibold))
                    .disabled(selection.isEmpty)
                }
            }
            .nativeBottomBar {
                if !selection.isEmpty {
                    NativeShareBarButton(title: "分享 \(selection.count) 个文件") {
                        let chosen = payload.files.filter { selection.contains($0.id) }
                        model.shareChatFiles(chosen)
                    }
                }
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }
}
