import SwiftUI

struct DevicePairingSheetView: View {
    @ObservedObject var pairing: PairingService
    var onChanged: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?
    @State private var exportError: String?
    @State private var exportURL: URL?
    @State private var showExportOptions = false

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
                        Text("配对供位置与侧载共用，不占 VPN。")
                    } else if pairing.hasPairing {
                        Text("导入经典配对以启用直连。")
                    } else {
                        Text(pairing.status)
                    }
                }

                Section {
                    step(1, "连接 Wi-Fi 或热点。")
                    step(2, "自动配对：优先用 SideStore，否则本机配对（仅 RPPairing）。")
                    step(3, "位置与侧载共用此配对，不占 VPN。")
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
            .alert(exportError != nil ? "导出失败" : "导入失败", isPresented: Binding(
                get: { importError != nil || exportError != nil },
                set: {
                    if !$0 {
                        importError = nil
                        exportError = nil
                    }
                }
            )) {
                Button("好", role: .cancel) {
                    importError = nil
                    exportError = nil
                }
            } message: {
                Text(exportError ?? importError ?? "")
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let exportURL {
                    ShareSheet(items: [exportURL])
                }
            }
            .confirmationDialog("导出配对文件", isPresented: $showExportOptions, titleVisibility: .visible) {
                if pairing.pairingKind.hasLockdown {
                    Button("导出经典配对") { exportPairing(.classic) }
                }
                if pairing.pairingKind.hasRemotePairing {
                    Button("导出 RPPairing") { exportPairing(.remote) }
                }
                if pairing.pairingKind.hasLockdown && pairing.pairingKind.hasRemotePairing {
                    Button("导出完整配对文件") { exportPairing(.all) }
                }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("删除配对文件？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("删除配对", role: .destructive) {
                    pairing.forget()
                    onChanged?()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后需重新配对。")
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
        .compatOnChange(of: pairing.hasPairing) { _, _ in
            onChanged?()
        }
        .onAppear {
            pairing.refresh()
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
                    Text("在系统配对页输入上面的 6 位数字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(pairing.status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label(pairing.pairingKind.summary,
                  systemImage: pairing.pairingKind.hasLockdown
                    ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(pairing.pairingKind.hasLockdown ? Theme.green : Theme.amber)
            if !pairing.pairingKind.hasLockdown {
                Text("仅 RPPairing；可从 SideStore 获取经典配对。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button { pairing.requestSideStorePairing() } label: {
                    Label("从 SideStore 获取", systemImage: "arrow.down.doc")
                }
            }
            Button { importing = true } label: {
                Label("导入/替换配对文件…", systemImage: "doc.badge.plus")
            }
            Button {
                if pairing.pairingKind.hasLockdown && pairing.pairingKind.hasRemotePairing {
                    showExportOptions = true
                } else if pairing.pairingKind.hasLockdown {
                    exportPairing(.classic)
                } else {
                    exportPairing(.remote)
                }
            } label: {
                Label("导出配对文件…", systemImage: "square.and.arrow.up")
            }
            if pairing.hasBackup {
                Button {
                    pairing.restoreBackup()
                    onChanged?()
                    importError = nil
                } label: {
                    Label("还原上次配对备份", systemImage: "arrow.uturn.backward")
                }
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
        } else {
            Button { pairing.startAutomatic() } label: {
                Label("自动配对", systemImage: "sparkles")
            }
            Button { importing = true } label: {
                Label("导入配对文件…", systemImage: "doc.badge.plus")
            }
            if pairing.hasBackup {
                Button {
                    pairing.restoreBackup()
                    onChanged?()
                } label: {
                    Label("还原上次配对备份", systemImage: "arrow.uturn.backward")
                }
            }
            Button { pairing.startClassicPairing() } label: {
                Label("本机配对（需系统信任）", systemImage: "person.badge.key")
            }
            Text("直连需 iLoader / idevice_pair 的经典配对；iOS 27 本机配对仅生成 RPPairing。")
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

    private func exportPairing(_ kind: PairingExportKind) {
        do {
            exportError = nil
            exportURL = try PairingStore.writeExportFile(for: kind)
        } catch {
            exportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
