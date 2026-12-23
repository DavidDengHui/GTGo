import SwiftUI
import UIKit

/// 访问状态明细区块：平铺进「文件设置」二级页，也被访问状态弹层复用。
struct AccessStatusSections: View {
    @EnvironmentObject private var model: AppModel
    var firstHeader: String = "状态"
    var footerNote: String?

    @State private var logText = ""
    @State private var logCopied = false
    @State private var showCarrierPicker = false
    @State private var hotdogMessage: String?
    @State private var probing = false

    var body: some View {
        Group {
            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(model.accessLabel)
                    Spacer()
                    if !model.isResolved {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                if model.isAuthorized {
                    CompatLabeledContent("路径") {
                        Text(model.accessDetail)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                } else {
                    if !SandboxEscape.shared().statusDescription.isEmpty {
                        Text(SandboxEscape.shared().statusDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("重新检测") {
                        retry()
                    }
                    .disabled(!model.isResolved)
                }
            } header: {
                Text(firstHeader)
            } footer: {
                if let footerNote {
                    Text(footerNote)
                }
            }

            Section("说明") {
                Label("通过 hotd0g 获取容器访问权限。", systemImage: "checkmark.shield")
                    .font(.footnote)
                Label("选择「我的 iPhone」中的文件夹作载体。", systemImage: "folder.badge.plus")
                    .font(.footnote)
                Label("连接失败请确认已登录广铁通 2.0。", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }

            Section {
                HStack(spacing: 8) {
                    Text("hotd0g")
                    Spacer()
                    Text(HotdogSupport.hasCarrier ? "载体已就绪" : "未设置载体")
                        .foregroundStyle(HotdogSupport.hasCarrier ? Theme.green : .secondary)
                }
                .font(.footnote)
                Button {
                    showCarrierPicker = true
                } label: {
                    Label("选择载体文件夹…", systemImage: "folder.badge.plus")
                        .font(.footnote)
                }
                Button {
                    probing = true
                    hotdogMessage = nil
                    Task {
                        let result = await HotdogSupport.probeService()
                        hotdogMessage = HotdogSupport.probeText(code: result.code, detail: result.detail)
                        probing = false
                    }
                } label: {
                    HStack {
                        Label("检测 Siri 快捷指令服务", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.footnote)
                        if probing { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(probing)
                if let hotdogMessage {
                    Text(hotdogMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let problem = HotdogSupport.identityProblem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(Theme.red)
                }
            } header: {
                Text("访问通道 · hotd0g")
            } footer: {
                Text("状态：\(HotdogSupport.status)")
            }

            Section {
                ScrollView {
                    Text(logText.isEmpty ? "暂无日志" : logText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 200)
            } header: {
                HStack {
                    Text("诊断日志")
                    Spacer()
                    Button(logCopied ? "已复制" : "复制") {
                        UIPasteboard.general.string = logText
                        logCopied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            logCopied = false
                        }
                    }
                    .font(.footnote)
                    .textCase(nil)
                    .disabled(logText.isEmpty)
                    Button {
                        refreshLog()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.footnote)
                    }
                    .textCase(nil)
                }
            }
        }
        .onAppear { refreshLog() }
        .sheet(isPresented: $showCarrierPicker) {
            HotdogCarrierPicker { url in
                showCarrierPicker = false
                hotdogMessage = HotdogSupport.setCarrier(url)
                    ? "载体已保存"
                    : "请选择「我的 iPhone」中的文件夹"
                retry()
            } onCancel: {
                showCarrierPicker = false
            }
        }
    }

    private func retry() {
        model.retryBootstrap()
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            refreshLog()
        }
    }

    private func refreshLog() {
        logText = SandboxEscape.shared().logText
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .unavailable: return Theme.red
        }
    }
}

/// 访问状态弹层（访问不可用时的引导入口）。
struct AccessSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatNavigationStack {
            List {
                AccessStatusSections()
            }
            .navigationTitle("访问状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
