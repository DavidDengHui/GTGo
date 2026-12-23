import SwiftUI
import UIKit

/// 软件更新抽屉：由设置 → 关于 → 版本行进入。
/// 含检查更新、更新源、采用测试版本、自动检查更新；
/// 发现新版本时在下方展示版本号与格式化的更新内容，并提供立即安装 / 不再提醒。
struct UpdateSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var updater = AppUpdateService.shared
    @AppStorage(AppUpdateService.includeBetaKey) private var includeBeta = false
    @AppStorage(AppUpdateService.autoCheckKey) private var autoCheck = true
    @State private var showSourceEditor = false
    @State private var sourceDraft = ""

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Button {
                        Task { await updater.check() }
                    } label: {
                        HStack(spacing: 10) {
                            Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.primary)
                            Spacer()
                            if updater.state == .checking {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { updater.chooserAnchorInWindow = geo.frame(in: .global) }
                            .compatOnChange(of: geo.frame(in: .global)) { _, frame in
                                updater.chooserAnchorInWindow = frame
                            }
                    })

                    Button {
                        sourceDraft = AppUpdateService.sourceURL
                        showSourceEditor = true
                    } label: {
                        HStack(spacing: 8) {
                            Label("更新源", systemImage: "link")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(AppUpdateService.sourceDisplay)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section {
                    Toggle("采用测试版本", isOn: $includeBeta)
                        .compatOnChange(of: includeBeta) { _, _ in
                            // 切换后重新评估当前可用版本（红点与抽屉内容随之更新）
                            if let latest = updater.latestUpdate {
                                updater.applyChannelFilter(reevaluate: latest)
                            }
                        }
                    Toggle("自动检查更新", isOn: $autoCheck)
                } footer: {
                    Text("关闭测试版只查正式版；自动检查静默进行。")
                }

                updateResultSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("软件更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
        .alert("更新源", isPresented: $showSourceEditor) {
            TextField("https://raw.githubusercontent.com/…/appcast.json", text: $sourceDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存") { AppUpdateService.setSource(sourceDraft) }
            Button("恢复默认") {
                sourceDraft = ""
                AppUpdateService.setSource("")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("支持 appcast 与 AltStore 源。")
        }
    }

    @ViewBuilder
    private var updateResultSection: some View {
        switch updater.state {
        case .checking:
            Section {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在检查更新…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        case .available(let version, let note):
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("发现新版本")
                            .font(.headline)
                        Text("v\(version)")
                            .font(.headline)
                            .foregroundStyle(Theme.accent)
                    }
                    Text("当前版本 v\(AppUpdateService.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !note.isEmpty {
                        UpdateNoteView(note: note)
                    }
                    if updater.mutedVersion == version {
                        Text("已设置不再提醒。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if updater.isInstalling {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(updater.installStatusText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 12) {
                        Button {
                            install()
                        } label: {
                            HStack(spacing: 8) {
                                if updater.isInstalling {
                                    ProgressView().controlSize(.small).tint(.white)
                                }
                                Text(updater.isInstalling ? updater.installStatusText : "立即安装")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .nativeGlassButtonStyle(prominent: true)
                        .disabled(updater.isInstalling)

                        Button {
                            updater.mute(version)
                        } label: {
                            Text("不再提醒")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .nativeGlassButtonStyle()
                        .disabled(updater.mutedVersion == version || updater.isInstalling)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 4)
            }
        case .upToDate:
            Section {
                Label("已是最新版本", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.green)
            }
        case .failed(let message):
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("检查更新失败", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.red)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .idle:
            EmptyView()
        }
    }

    private func install() {
        if let url = updater.latestUpdate?.url, !url.isEmpty {
            updater.install(ipaURLString: url)
        }
    }
}

/// 更新内容排版：按换行与分号拆成条目，圆点列表展示。
struct UpdateNoteView: View {
    let note: String

    static func lines(_ note: String) -> [String] {
        note.split(whereSeparator: { $0 == "\n" || $0 == "；" || $0 == ";" })
            .map { raw -> String in
                var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                while line.hasPrefix("•") || line.hasPrefix("-") || line.hasPrefix("·") {
                    line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return line
            }
            .filter { !$0.isEmpty }
    }

    /// 弹窗用纯文本：每条一行「• xxx」。
    static func alertText(_ note: String) -> String {
        lines(note).map { "• " + $0 }.joined(separator: "\n")
    }

    var body: some View {
        let items = Self.lines(note)
        VStack(alignment: .leading, spacing: 8) {
            Text("更新内容")
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                            .font(.footnote)
                            .foregroundStyle(Theme.accent)
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}