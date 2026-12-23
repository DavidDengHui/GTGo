import SwiftUI

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    Text("蜂窝数据会覆盖隧道，App 按需循环开关。")
                    Text("自动模式需安装关/开数据快捷指令。")
                } header: {
                    Text("蜂窝数据模拟")
                }
                Section {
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
                    Button("暂不安装，手动模式") {
                        UserDefaults.standard.set("manual", forKey: CellularDataSwitch.modeKey)
                        dismiss()
                    }
                } footer: {
                    Text("导入时点「添加」，Wi-Fi 下无需操作。")
                }
            }
            .navigationTitle("蜂窝数据模拟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
