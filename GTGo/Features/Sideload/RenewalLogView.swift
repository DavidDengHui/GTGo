import SwiftUI

struct RenewalLogView: View {
    @ObservedObject var manager: SideloadManager
    @State private var showClearConfirm = false

    private var entries: [SideloadRenewalLogEntry] {
        manager.renewalLogs
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                EmptyHint(symbol: "doc.text.magnifyingglass",
                          title: "暂无续签日志",
                          message: "记录手动、自动与定时续签结果及自动跳过原因。")
            } else {
                List {
                    Section {
                        ForEach(entries) { entry in
                            row(entry)
                        }
                    } header: {
                        Text("续签记录（\(entries.count)）")
                    } footer: {
                        Text("最多 300 条，含自动与定时续签及自动跳过原因。")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("续签日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("清空", role: .destructive) {
                    showClearConfirm = true
                }
                .disabled(entries.isEmpty)
                .accessibilityIdentifier("renewal-log-clear")
            }
        }
        .alert("清空续签日志？", isPresented: $showClearConfirm) {
            Button("清空", role: .destructive) {
                manager.clearRenewalLogs()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除全部 \(entries.count) 条记录，无法恢复。")
        }
    }

    private func row(_ entry: SideloadRenewalLogEntry) -> some View {
        let skipped = entry.action.contains("跳过")
        let statusText = skipped ? "跳过" : (entry.success ? "成功" : "失败")
        let statusColor: Color = skipped ? .secondary : (entry.success ? Theme.green : Theme.red)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: skipped ? "minus.circle.fill" : (entry.success ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(statusColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.appName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(entry.trigger)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                    Spacer(minLength: 4)
                    Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                if !entry.bundleIdentifier.isEmpty {
                    Text(entry.bundleIdentifier)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("\(entry.action) · \(statusText)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(statusColor)
                Text(entry.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
