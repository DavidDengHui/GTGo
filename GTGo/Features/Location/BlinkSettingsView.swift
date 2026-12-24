import SwiftUI
import UIKit

struct BlinkSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: BlinkModel
    @ObservedObject var pairing: PairingService
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?
    @AppStorage(CellularDataSwitch.modeKey) private var cellularMode = "manual"

    /// When embedded in a parent NavigationStack, suppress the local NavigationStack and toolbar.
    var embedded = false

    var body: some View {
        let content = List {
                Section {
                    Picker("回环方式", selection: $model.loopbackMode) {
                        ForEach(LoopbackMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(model.isSimulating || model.isBusy || model.isPreparingLoopback || model.pairing.isBusy)
                    if model.loopbackMode == .local && !LocalLoopback.hasUsableInterface {
                        Label("未检测到 Wi-Fi 或个人热点", systemImage: "wifi.slash")
                            .font(.caption)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                } header: {
                    Text("回环方式")
                } footer: {
                    Text(model.loopbackMode.footer)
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
                    if model.loopbackMode == .thirdParty && NetworkStatus.isCellularOnlyWithData && model.tunnelState != .online {
                        Label("请先关闭蜂窝数据（保持 VPN）后重试。",
                              systemImage: "antenna.radiowaves.left.and.right.slash")
                            .font(.caption)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                    if model.loopbackMode == .thirdParty {
                        Button { model.checkLoopback() } label: {
                            Label("一键连接 LocalDevVPN", systemImage: "arrow.triangle.2.circlepath.circle")
                        }
                        .disabled(model.isPreparingLoopback || model.isBusy)
                        Button { model.openLocalDevVPNStore() } label: {
                            Label("安装 / 更新 LocalDevVPN（App Store）", systemImage: "arrow.down.circle")
                        }
                    }
                    backgroundRow
                } header: {
                    Text("连接状态")
                } footer: {
                    Text(model.loopbackMode == .local
                         ? "本地回环不占用系统 VPN。"
                         : "三方回环支持自动启停 LocalDevVPN。")
                }

                Section {
                    Picker("开关方式", selection: $cellularMode) {
                        Text("自动运行").tag("auto")
                        Text("手动操作").tag("manual")
                    }
                    .pickerStyle(.menu)
                    if cellularMode == "auto" {
                        Button {
                            Task { _ = await CellularDataSwitch.install(turnOn: false) }
                        } label: {
                            Label("添加关数据快捷指令", systemImage: "antenna.radiowaves.left.and.right.slash")
                        }
                        Button {
                            Task { _ = await CellularDataSwitch.install(turnOn: true) }
                        } label: {
                            Label("添加开数据快捷指令", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }
                    if cellularMode == "auto" {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("定位轮询间隔")
                                Spacer()
                                Text("\(Int(model.cellularCycleSeconds)) 秒")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $model.cellularCycleSeconds, in: 10...120, step: 5)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("线路发送间隔")
                                Spacer()
                                Text("\(Int(model.routeTransmitSeconds)) 秒")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $model.routeTransmitSeconds, in: 5...60, step: 5)
                        }
                    }
                } header: {
                    Text("蜂窝数据模拟")
                } footer: {
                    Text("自动模式用快捷指令开关数据。")
                }

                Section {
                    pairingContent
                } header: {
                    Text("设备配对")
                } footer: {
                    Text(pairing.hasPairing && model.isSimulating
                         ? "模拟中不能删除配对，请先恢复定位。"
                         : pairing.status)
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        step(1, model.loopbackMode == .local
                             ? "连接 Wi-Fi 或开启个人热点。"
                             : "安装 LocalDevVPN 并允许 VPN。")
                        step(2, "完成配对或导入文件。")
                        step(3, "地图选点后传送到此处。")
                        step(4, "DDI 提示用 StikDebug/Xcode。")
                        step(5, model.loopbackMode == .local
                             ? "恢复后无需关闭 Wi-Fi。"
                             : "恢复后断 VPN，后台需始终。")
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
            .sheet(isPresented: $importing) {
                DocumentPicker { url in
                    importing = false
                    do {
                        try pairing.importFile(url)
                        Task { await model.checkTunnel() }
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
                Button("删除配对", role: .destructive) { pairing.forget() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后需要重新配对才能继续使用。")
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
                .disabled(model.isSimulating)
        } else {
            Button { pairing.start() } label: {
                Label("开始本机配对（iOS 27+）", systemImage: "person.badge.key")
            }
            Button { importing = true } label: {
                Label("导入 RPPairing 文件…", systemImage: "doc.badge.plus")
            }
            Text("保持 Wi-Fi 与回环连接去系统配对。")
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