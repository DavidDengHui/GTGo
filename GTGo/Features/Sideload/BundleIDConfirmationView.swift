import SwiftUI

struct BundleIDConfirmationView: View {
    let appName: String
    let originalID: String
    let defaultID: String
    let suffixCandidate: String
    let onCancel: () -> Void
    let onConfirm: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bundleID: String
    @State private var suffixSelected: Bool

    init(appName: String, originalID: String, defaultID: String, suffixCandidate: String,
         onCancel: @escaping () -> Void, onConfirm: @escaping (String) -> Void) {
        self.appName = appName
        self.originalID = originalID
        self.defaultID = defaultID
        self.suffixCandidate = suffixCandidate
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

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("确认安装包名")
                    .font(.headline)
                Text("「\(appName)」")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("可编辑 Bundle ID；也可以勾选下方快捷尾缀，把带团队尾缀的包名填入输入框，再手动点「确认安装」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField(originalID, text: textBinding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .font(.system(.subheadline, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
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
                            Text("勾选后仅更新输入框，不会自动开始安装。")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bundle-id-suffix-toggle")
                .accessibilityValue(suffixSelected ? "已勾选" : "未勾选")

                HStack(spacing: 12) {
                    Button("取消") {
                        dismiss()
                        DispatchQueue.main.async { onCancel() }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("bundle-id-cancel")
                    Spacer()
                    Button("确认安装") {
                        let current = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        let value = current.isEmpty ? defaultID : current
                        dismiss()
                        DispatchQueue.main.async { onConfirm(value) }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("bundle-id-confirm")
                }
            }
            .padding(20)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
            .padding(24)
            .frame(maxWidth: 420)
        }
    }
}
