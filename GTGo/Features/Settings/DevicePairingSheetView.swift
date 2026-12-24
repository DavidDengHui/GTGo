import SwiftUI

struct DevicePairingSheetView: View {
    @ObservedObject var pairing: PairingService
    var onChanged: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    pairingContent
                } header: {
                    Text("配对状态")
                } footer: {
                    Text(pairing.status)
                }

                Section {
                    step(1, "连接 Wi-Fi 或开启个人热点。")
                    step(2, "iOS 27+ 可直接本机配对，旧系统导入 RPPairing。")
                    step(3, "位置与侧载共用同一份配对记录。")
                } header: {
                    Text("说明")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设备配对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { url in
                    importing = false
                    do {
                        try pairing.importFile(url)
                        onChanged?()
                    } catch {
                        importError = error.localizedDescription
                    }
                } onCancel: {
                    importing = false
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog("删除配对文件？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("删除配对", role: .destructive) {
                    pairing.forget()
                    onChanged?()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后位置与侧载都需要重新配对。")
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
        .compatOnChange(of: pairing.hasPairing) { _, _ in
            onChanged?()
        }
        .onDisappear {
            pairing.refresh()
            onChanged?()
        }
    }

    @ViewBuilder
    private var pairingContent: some View {
        if pairing.isBusy {
            if let pin = pairing.pin {
                VStack(spacing: 8) {
                    Text(pin)
                        .font(.system(size: 38, weight: .bold, design: .monospaced))
                        .tracking(10)
                    Text("在系统提示中输入上面的 6 位数字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Text(pairing.status)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label("已保存配对文件", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Button { importing = true } label: {
                Label("导入其他配对文件…", systemImage: "doc.badge.plus")
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
        } else {
            Button { pairing.start() } label: {
                Label("开始本机配对（iOS 27+）", systemImage: "person.badge.key")
            }
            Button { importing = true } label: {
                Label("导入 RPPairing 文件…", systemImage: "doc.badge.plus")
            }
            Text("保持 Wi-Fi，到系统配对页输入验证码。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(index)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(BlinkTheme.accentFill, in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
