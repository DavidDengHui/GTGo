import SwiftUI
import UIKit

struct BlinkSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: BlinkModel

    /// When embedded in a parent NavigationStack, suppress the local NavigationStack and toolbar.
    var embedded = false

    var body: some View {
        let content = List {
                Section {
                    CompatLabeledContent("回环方式", value: "本地回环")
                    if !LocalLoopback.hasUsableInterface {
                        Label("未连接 Wi-Fi 或热点", systemImage: "wifi.slash")
                            .font(.caption)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                } header: {
                    Text("回环方式")
                } footer: {
                    Text("Wi-Fi/热点直连，不占 VPN。")
                }

                Section {
                    Button {
                        Task { _ = await HotspotSwitch.install() }
                    } label: {
                        Label("添加热点快捷指令", systemImage: "personalhotspot")
                    }
                    Toggle("传送时自动开启热点", isOn: Binding(
                        get: { HotspotSwitch.autoEnabled },
                        set: { HotspotSwitch.autoEnabled = $0 }
                    ))
                } header: {
                    Text("自动热点")
                } footer: {
                    Text("先添加快捷指令；无回环通道时自动开启，恢复位置后关闭。")
                }

                Section {
                    if let feedback = model.checkFeedback {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: model.checkFeedbackOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(model.checkFeedbackOK ? BlinkTheme.success : BlinkTheme.danger)
                            Text(feedback)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    tunnelRow
                    backgroundRow
                } header: {
                    Text("连接状态")
                } footer: {
                    Text("本机直连不占用 VPN。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        step(1, "连接 Wi-Fi 或热点。")
                        step(2, "在设置→设备配对完成配对。")
                        step(3, "地图选点后传送到此处。")
                        step(4, "DDI 提示用 StikDebug/Xcode。")
                        step(5, "恢复后无需关 Wi-Fi。")
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("使用步骤")
                }

                if !model.lastDiagnostic.isEmpty {
                    Section("诊断") {
                        Text(model.lastDiagnostic)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section {
                    CompatLabeledContent("地图", value: "Apple MapKit")
                    CompatLabeledContent("定位协议", value: "Aurora Location / idevice (MIT)")
                    Text("不收集数据，无订阅与广告。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("关于")
                }
            }
            .navigationTitle(embedded ? "位置设置" : "设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if !embedded {
                        Button("完成") { dismiss() }
                    }
                }
            }
        if embedded {
            content
        } else {
            CompatNavigationStack { content }
        }
    }

    private var tunnelRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(tunnelColor)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.tunnelTitle)
                if !model.lastProbeDetail.isEmpty {
                    Text(model.lastProbeDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("检测") {
                Task { await model.checkTunnel() }
            }
            .buttonStyle(.borderless)
            .disabled(model.tunnelState == .checking)
        }
    }

    private var backgroundRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: model.monitor.canRunInBackground ? "location.fill" : "location.slash")
                    .foregroundStyle(model.monitor.canRunInBackground ? BlinkTheme.success : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台保持")
                    Text("后台模拟需「始终」定位权限")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(model.backgroundDescription)
                    .foregroundStyle(.secondary)
            }
            if model.monitor.authorization != .authorizedAlways {
                Button("打开系统设置") { openSystemSettings() }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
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

    private var tunnelColor: Color {
        switch model.tunnelState {
        case .online: return BlinkTheme.success
        case .checking: return BlinkTheme.warning
        case .offline: return BlinkTheme.danger
        case .unknown: return .secondary
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}