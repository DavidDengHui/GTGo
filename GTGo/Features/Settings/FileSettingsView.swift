import SwiftUI

/// 文件功能的设置入口（设置 Tab → 文件设置）。
/// 访问状态明细平铺在本页，不再有「访问详情」三级页。
struct FileSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmClearFavorites = false

    var body: some View {
        List {
            AccessStatusSections(firstHeader: "数据与访问",
                                 footerNote: "文件修改会直接作用于广铁通 2.0。")

            Section("收藏") {
                CompatLabeledContent("已收藏", value: "\(model.favorites.items.count) 项")
                Button("清除全部收藏", role: .destructive) {
                    confirmClearFavorites = true
                }
                .disabled(model.favorites.items.isEmpty)
            }
        }
        .compatBottomContentMargin(64)
        .navigationTitle("文件设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除全部收藏？", isPresented: $confirmClearFavorites, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                model.favorites.clear()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除收藏记录，不影响文件。")
        }
    }
}
