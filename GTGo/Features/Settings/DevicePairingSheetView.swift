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
                    if pairing.isBusy {
                        Text(pairing.status)
                    } else if pairing.hasPairing && pairing.pairingKind.hasLockdown {
                        Text("此配对将同时用于位置与侧载，直连不占用 VPN。")
                    } else if pairing.hasPairing {
                        Text("请导入经典配对文件以启用免 VPN 直连。")
                    } else {
                        Text(pairing.status)
                    }
                }

                Section {
                    step(1, "连接 Wi-Fi 或开启个人热点。")
                    step(2, "导入经典配对文件，或尝试本机系统信任配对。")
                    step(3, "位置与侧载共用同一份配对记录，直连不占用 VPN。")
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
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(pairing.status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label(pairing.pairingKind.summary,
                  systemImage: pairing.pairingKind.hasLockdown
                    ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(pairing.pairingKind.hasLockdown ? Theme.green : Theme.amber)
            if !pairing.pairingKind.hasLockdown {
                Text("当前只有 RPPairing 记录，请导入经典配对文件后使用免 VPN 直连。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button { importing = true } label: {
                Label("导入/替换配对文件…", systemImage: "doc.badge.plus")
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
        } else {
            Button { importing = true } label: {
                Label("导入经典配对文件…", systemImage: "doc.badge.plus")
            }
            Button { pairing.start() } label: {
                Label("尝试本机配对（需系统信任）", systemImage: "person.badge.key")
            }
            Text("支持 .mobiledevicepairing 或配对 .plist；免 VPN 直连依赖经典配对记录。")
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
