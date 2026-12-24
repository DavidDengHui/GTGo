import AVFoundation
import CoreLocation
import Photos
import SwiftUI
import UIKit
import UserNotifications

/// 应用权限自检浮层：全面展示并检测定位、通知、相机、相册、麦克风、
/// 本地网络与后台 App 刷新状态，支持快捷请求或跳转系统设置。
struct PermissionSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var locationStatus: CLAuthorizationStatus = .notDetermined
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var cameraStatus: AVAuthorizationStatus = .notDetermined
    @State private var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @State private var photoStatus: PHAuthorizationStatus = .notDetermined
    @State private var backgroundRefreshStatus: UIBackgroundRefreshStatus = .available
    @State private var copiedHint = false

    private let locManager = CLLocationManager()

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Button {
                        handleLocationTap()
                    } label: {
                        permissionRow(symbol: "location.fill", tint: Theme.teal, title: "定位",
                                      status: locationStatusText, statusColor: locationStatusColor)
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("定位")
                } footer: {
                    Text("位置模拟与打卡需定位权限，后台需「始终」。")
                }

                Section {
                    Button {
                        handleNotificationTap()
                    } label: {
                        permissionRow(symbol: "bell.badge.fill", tint: Theme.red, title: "通知",
                                      status: notificationStatusText, statusColor: notificationStatusColor)
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("通知")
                } footer: {
                    Text("用于侧载应用到期前一天推送续签提醒。")
                }

                Section {
                    Button {
                        handleCameraTap()
                    } label: {
                        permissionRow(symbol: "camera.fill", tint: Theme.accent, title: "相机",
                                      status: authorizationText(cameraStatus), statusColor: authorizationColor(cameraStatus))
                    }
                    .foregroundStyle(.primary)
                    Button {
                        handlePhotoTap()
                    } label: {
                        permissionRow(symbol: "photo.fill", tint: Theme.purple, title: "相册",
                                      status: photoStatusText, statusColor: photoStatusColor)
                    }
                    .foregroundStyle(.primary)
                    Button {
                        handleMicrophoneTap()
                    } label: {
                        permissionRow(systemImage: "mic.fill", tint: Theme.amber, title: "麦克风",
                                      status: authorizationText(microphoneStatus), statusColor: authorizationColor(microphoneStatus))
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("拍照与媒体")
                } footer: {
                    Text("打卡拍照、从相册选择照片与录制现场视频使用。")
                }

                Section {
                    Button {
                        PermissionSettingsRouter.open()
                        if AppEnvironment.isLiveContainer { copiedHint = true }
                    } label: {
                        permissionRow(symbol: "wifi", tint: Theme.indigo, title: "本地网络",
                                      status: "系统管理", statusColor: .secondary)
                    }
                    .foregroundStyle(.primary)
                    Button {
                        PermissionSettingsRouter.open()
                    } label: {
                        permissionRow(symbol: "arrow.clockwise.circle.fill", tint: Theme.green, title: "后台 App 刷新",
                                      status: backgroundRefreshText, statusColor: backgroundRefreshColor)
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("网络与后台")
                } footer: {
                    Text("本机配对、本地回环与定时续签依赖本地网络和后台刷新。")
                }

                Section {
                    Button {
                        refreshAll()
                    } label: {
                        Label("重新检测权限", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        PermissionSettingsRouter.open()
                        if AppEnvironment.isLiveContainer { copiedHint = true }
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
                        Text("已拒绝的权限需在系统设置中重新开启。")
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
            .onAppear { refreshAll() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                refreshAll()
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

    private func permissionRow(systemImage: String, tint: Color, title: String, status: String, statusColor: Color) -> some View {
        permissionRow(symbol: systemImage, tint: tint, title: title, status: status, statusColor: statusColor)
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

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized: return "已允许"
        case .provisional, .ephemeral: return "临时"
        case .denied: return "已拒绝"
        case .notDetermined: return "未请求"
        @unknown default: return "未知"
        }
    }

    private var notificationStatusColor: Color {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: return Theme.green
        case .denied: return Theme.red
        default: return .secondary
        }
    }

    private var photoStatusText: String {
        switch photoStatus {
        case .authorized: return "已允许"
        case .limited: return "有限访问"
        case .denied: return "已拒绝"
        case .restricted: return "受限"
        case .notDetermined: return "未请求"
        @unknown default: return "未知"
        }
    }

    private var photoStatusColor: Color {
        switch photoStatus {
        case .authorized, .limited: return Theme.green
        case .denied, .restricted: return Theme.red
        default: return .secondary
        }
    }

    private var backgroundRefreshText: String {
        switch backgroundRefreshStatus {
        case .available: return "可用"
        case .denied: return "已关闭"
        case .restricted: return "受限"
        @unknown default: return "未知"
        }
    }

    private var backgroundRefreshColor: Color {
        switch backgroundRefreshStatus {
        case .available: return Theme.green
        case .denied, .restricted: return Theme.red
        @unknown default: return .secondary
        }
    }

    private func authorizationText(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "已允许"
        case .denied: return "已拒绝"
        case .restricted: return "受限"
        case .notDetermined: return "未请求"
        @unknown default: return "未知"
        }
    }

    private func authorizationColor(_ status: AVAuthorizationStatus) -> Color {
        switch status {
        case .authorized: return Theme.green
        case .denied, .restricted: return Theme.red
        case .notDetermined: return .secondary
        @unknown default: return .secondary
        }
    }

    private func refreshAll() {
        locationStatus = locManager.authorizationStatus
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        backgroundRefreshStatus = UIApplication.shared.backgroundRefreshStatus
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                notificationStatus = settings.authorizationStatus
            }
        }
    }

    private func handleLocationTap() {
        if locationStatus == .notDetermined {
            locManager.requestWhenInUseAuthorization()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { refreshAll() }
        } else {
            PermissionSettingsRouter.open()
        }
    }

    private func handleNotificationTap() {
        if notificationStatus == .notDetermined {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                DispatchQueue.main.async { refreshAll() }
            }
        } else {
            PermissionSettingsRouter.open()
        }
    }

    private func handleCameraTap() {
        if cameraStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async { refreshAll() }
            }
        } else {
            PermissionSettingsRouter.open()
        }
    }

    private func handleMicrophoneTap() {
        if microphoneStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { refreshAll() }
            }
        } else {
            PermissionSettingsRouter.open()
        }
    }

    private func handlePhotoTap() {
        if photoStatus == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                DispatchQueue.main.async { refreshAll() }
            }
        } else {
            PermissionSettingsRouter.open()
        }
    }
}
