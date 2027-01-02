import SwiftUI

struct BundleIDConfirmationView: View {
    let appName: String
    let originalID: String
    let defaultID: String
    let suffixCandidate: String
    let extensionBundleIDs: [String]
    let showsBundleIDEditor: Bool
    let onCancel: () -> Void
    let onConfirm: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bundleID: String
    @State private var suffixSelected: Bool
    @State private var sharedMainProfileForExtensions = true

    init(appName: String,
         originalID: String,
         defaultID: String,
         suffixCandidate: String,
         extensionBundleIDs: [String] = [],
         showsBundleIDEditor: Bool = true,
         onCancel: @escaping () -> Void,
         onConfirm: @escaping (String, Bool) -> Void) {
        self.appName = appName
        self.originalID = originalID
        self.defaultID = defaultID
        self.suffixCandidate = suffixCandidate
        self.extensionBundleIDs = extensionBundleIDs
        self.showsBundleIDEditor = showsBundleIDEditor
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _bundleID = State(initialValue: defaultID)
        _suffixSelected = State(initialValue: defaultID.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(suffixCandidate) == .orderedSame)
    }

    private var textBinding: Binding<String> {
        Binding(get: { bundleID }, set: { newValue in
            bundleID = newValue
            suffixSelected = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(suffixCandidate) == .orderedSame
        })
    }

    private var titleText: String {
        if !showsBundleIDEditor && !extensionBundleIDs.isEmpty {
            return "检测到应用扩展"
        }
        return "确认安装包名"
    }

    private var descriptionText: String {
        if extensionBundleIDs.isEmpty {
            return "可编辑 Bundle ID，或勾选快捷尾缀填入输入框。"
        }
        if showsBundleIDEditor {
            return "可编辑 Bundle ID，并选择应用扩展的签名方式。"
        }
        return "该应用包含 \(extensionBundleIDs.count) 个应用扩展，请选择签名方式。"
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(titleText)
                        .font(.headline)
                    Text("「\(appName)」")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if showsBundleIDEditor {
                        TextField(originalID, text: textBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .font(.system(.subheadline, design: .monospaced))
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(Color.primary.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                            }
                            .accessibilityIdentifier("bundle-id-text-field")

                        Button {
                            if suffixSelected {
                                suffixSelected = false
                                bundleID = defaultID
                            } else {
                                suffixSelected = true
                                bundleID = suffixCandidate
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: suffixSelected ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(suffixSelected ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("快捷加尾缀")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(suffixCandidate)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("勾选仅更新输入框，仍需手动确认。")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bundle-id-suffix-toggle")
                        .accessibilityValue(suffixSelected ? "已勾选" : "未勾选")
                    }

                    if !extensionBundleIDs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("扩展签名方式")
                                .font(.subheadline.weight(.semibold))
                            Text("包含 \(extensionBundleIDs.count) 个应用扩展")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            extensionOptionRow(
                                title: "共用主包名（推荐）",
                                subtitle: "扩展使用主描述文件签名，不额外注册 App ID，节省名额。",
                                selected: sharedMainProfileForExtensions,
                                identifier: "extension-share-main-option"
                            ) {
                                sharedMainProfileForExtensions = true
                            }
                            extensionOptionRow(
                                title: "分别注册扩展包名",
                                subtitle: "每个扩展单独创建/复用 App ID，可能占用免费账号 10 个名额。",
                                selected: !sharedMainProfileForExtensions,
                                identifier: "extension-register-separate-option"
                            ) {
                                sharedMainProfileForExtensions = false
                            }
                            if !extensionBundleIDs.isEmpty {
                                Text(extensionBundleIDs.prefix(4).joined(separator: "\n")
                                     + (extensionBundleIDs.count > 4 ? "\n…等共 \(extensionBundleIDs.count) 个扩展" : ""))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(6)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    HStack(spacing: 12) {
                        Button("取消") {
                            dismiss()
                            DispatchQueue.main.async { onCancel() }
                        }
                        .nativeGlassButtonStyle()
                        .controlSize(.large)
                        .accessibilityIdentifier("bundle-id-cancel")
                        Spacer()
                        Button(showsBundleIDEditor ? "确认安装" : "继续安装") {
                            let current = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                            let value = current.isEmpty ? defaultID : current
                            let shared = sharedMainProfileForExtensions
                            dismiss()
                            DispatchQueue.main.async { onConfirm(value, shared) }
                        }
                        .nativeGlassButtonStyle(prominent: true)
                        .controlSize(.large)
                        .accessibilityIdentifier("bundle-id-confirm")
                    }
                    .padding(.top, 2)
                }
                .padding(22)
                .frame(maxWidth: 420)
                .modifier(NativeGlassPanelBackground(cornerRadius: 28))
                .padding(24)
            }
        }
    }

    private func extensionOptionRow(title: String,
                                    subtitle: String,
                                    selected: Bool,
                                    identifier: String,
                                    action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected ? Theme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(selected ? 0.09 : 0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(selected ? "已选择" : "未选择")
    }
}
