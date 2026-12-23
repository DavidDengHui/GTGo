import CoreLocation
import SwiftUI

/// 应用权限自检浮层：列出本 App 需要的关键权限，检查状态并支持快捷跳转
/// 系统设置的对应页面。LiveContainer 内运行时跳转策略不同（权限记在宿主名下）。
struct PermissionSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var locationStatus: CLAuthorizationStatus = .notDetermined
    @State private var copiedHint = false

    private let locManager = CLLocationManager()

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Button {
                        handleLocationTap()
                    } label: {
                        permissionRow(
                            symbol: "location.fill",
                            tint: Theme.teal,
                            title: "定位",
                            status: locationStatusText,
                            statusColor: locationStatusColor
                        )
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("必需权限")
                } footer: {
                    Text("位置模拟与打卡需定位权限，后台需「始终」。")
                }

                Section {
                    Button {
                        PermissionSettingsRouter.open()
                        if AppEnvironment.isLiveContainer {
                            copiedHint = true
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "wifi")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Theme.indigo, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("本地网络")
                                    .foregroundStyle(.primary)
                                Text("用于 LocalDevVPN 与设备配对")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("网络")
                }

                Section {
                    Button {
                        PermissionSettingsRouter.open()
                        if AppEnvironment.isLiveContainer {
                            copiedHint = true
                        }
                    } label: {
                        Label("打开系统权限设置", systemImage: "gearshape.2")
                            .frame(maxWidth: .infinity)
                    }
                } footer: {
                    if AppEnvironment.isLiveContainer {
                        Text(copiedHint
                             ? "已复制并打开设置，粘贴即可进权限页。"
                             : "点按复制「LiveContainer」并打开设置。")
                    } else {
                        Text("打开系统设置修改定位等权限。")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("应用权限")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { refreshLocation() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                refreshLocation()
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }

    private func permissionRow(symbol: String, tint: Color, title: String, status: String, statusColor: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
            Spacer()
            Text(status)
                .font(.subheadline)
                .foregroundStyle(statusColor)
        }
    }

    private var locationStatusText: String {
        switch locationStatus {
        case .authorizedAlways: return "始终"
        case .authorizedWhenInUse: return "使用中"
        case .denied: return "已拒绝"
        case .restricted: return "受限"
        case .notDetermined: return "未请求"
        @unknown default: return "未知"
        }
    }

    private var locationStatusColor: Color {
        switch locationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return Theme.green
        case .denied, .restricted: return Theme.red
        default: return .secondary
        }
    }

    private func refreshLocation() {
        locationStatus = locManager.authorizationStatus
    }

    private func handleLocationTap() {
        if locationStatus == .notDetermined {
            locManager.requestWhenInUseAuthorization()
            // Give the system dialog a moment, then re-read.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { refreshLocation() }
        } else {
            PermissionSettingsRouter.open()
        }
    }
}