import SwiftUI
import UIKit

@MainActor
private final class GlobalBusyOverlayModel: ObservableObject {
    @Published var text = ""
}

private struct GlobalBusyOverlayView: View {
    @ObservedObject var model: GlobalBusyOverlayModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.06)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.large)
                if !model.text.isEmpty {
                    Text(model.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .modifier(NativeGlassPanelBackground(cornerRadius: 16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// 全局忙碌遮罩：独立高优先级 UIWindow，保证在抽屉、弹窗与子应用窗口之上显示。
@MainActor
final class GlobalBusyOverlay {
    static let shared = GlobalBusyOverlay()

    private let model = GlobalBusyOverlayModel()
    private var owners: [UUID: String] = [:]
    private var window: UIWindow?

    func set(owner: UUID, visible: Bool, text: String) {
        if visible {
            owners[owner] = text.isEmpty ? "正在处理…" : text
        } else {
            owners.removeValue(forKey: owner)
        }
        refresh()
    }

    func clear() {
        owners.removeAll()
        refresh()
    }

    func refreshVisibility() {
        refresh()
    }

    private func refresh() {
        if UpdateInstallingOverlay.shared.isPresented {
            hide()
            return
        }
        guard let text = owners.values.first else {
            hide()
            return
        }
        show(text: text)
    }

    private func show(text: String) {
        model.text = text
        if let window {
            window.isHidden = false
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let host = UIHostingController(rootView: GlobalBusyOverlayView(model: model))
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

    private func hide() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}
