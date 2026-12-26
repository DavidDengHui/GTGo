import SwiftUI

/// 浏览通过系统分享收到并保存在本机的文件，复用文件浏览器进行改名、移动、删除等操作。
struct SharedFilesBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: AppModel?
    @State private var errorMessage: String?
    @State private var path: [Route] = []

    var body: some View {
        Group {
            if let model, let root = model.baseURL {
                CompatRouteNavigationStack(path: $path) {
                    BrowserView(url: root, onOpenRoute: { path.append($0) })
                        .environmentObject(model)
                        .environmentObject(AppRouter.shared)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                } destination: { route in
                    ExternalBrowserRouteDestination(route: route, model: model, path: $path)
                }
            } else if let errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(28)
            } else {
                ProgressView("正在打开共享文件…")
            }
        }
        .task { await resolveDirectory() }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }

    @MainActor
    private func resolveDirectory() async {
        do {
            let dir = try LocalStore.directory(SharedInboxConstants.sharedFilesFolderName)
            let external = AppModel(externalContainerURL: dir, title: "共享文件")
            if external.mode == .unavailable {
                errorMessage = "无法访问共享文件目录：\(SandboxEscape.shared().statusDescription)"
            } else {
                model = external
            }
        } catch {
            errorMessage = "无法打开共享文件目录：\(error.localizedDescription)"
        }
    }
}

/// 供独立弹层内的 BrowserView 使用的本地路由目标（避免修改主 Tab 的 router.path）。
struct ExternalBrowserRouteDestination: View {
    let route: Route
    let model: AppModel
    @Binding var path: [Route]

    var body: some View {
        Group {
            switch route {
            case .browser(let url):
                BrowserView(url: url, onOpenRoute: { path.append($0) })
            case .browserHighlight(let url, let targetID):
                BrowserView(url: url, highlightID: targetID, onOpenRoute: { path.append($0) })
            default:
                EmptyView()
            }
        }
        .environmentObject(model)
        .environmentObject(AppRouter.shared)
    }
}
