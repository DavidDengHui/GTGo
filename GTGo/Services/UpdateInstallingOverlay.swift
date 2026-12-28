import SwiftUI
import UIKit

@MainActor
private final class UpdateInstallingOverlayModel: ObservableObject {
    @Published var text = "正在更新中…"
}

private struct UpdateInstallingOverlayView: View {
    @ObservedObject var model: UpdateInstallingOverlayModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text(model.text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .modifier(NativeGlassPanelBackground(cornerRadius: 18))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// 全局更新中遮罩：独立高优先级 UIWindow，保证在设置抽屉/弹窗之上仍显示在屏幕中央并拦截交互。
@MainActor
final class UpdateInstallingOverlay {
    static let shared = UpdateInstallingOverlay()

    private let model = UpdateInstallingOverlayModel()
    private var window: UIWindow?
    private(set) var isPresented = false

    func show(text: String) {
        isPresented = true
        GlobalBusyOverlay.shared.refreshVisibility()
        model.text = text
        if let window {
            window.isHidden = false
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let host = UIHostingController(rootView: UpdateInstallingOverlayView(model: model))
        host.view.backgroundColor = .clear
        let overlay = UIWindow(windowScene: scene)
        overlay.windowLevel = .alert + 2
        overlay.backgroundColor = .clear
        overlay.overrideUserInterfaceStyle = AppearanceStore.shared.mode.interfaceStyle
        overlay.tintColor = Theme.accentUIColor
        overlay.rootViewController = host
        overlay.isHidden = false
        window = overlay
    }

    func update(text: String) {
        model.text = text
    }

    func hide() {
        isPresented = false
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            GlobalBusyOverlay.shared.refreshVisibility()
        }
    }
}
