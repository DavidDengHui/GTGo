import SwiftUI

struct CoordinateEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var name = ""
    @State private var error: String?
    @State private var useWgs84 = UserDefaults.standard.bool(forKey: "inputCoordinateSystemWgs84")

    let onSelect: (Coordinate, String?) -> Void

    var body: some View {
        CompatNavigationStack {
            Form {
                Section {
                    Picker("坐标系", selection: $useWgs84) {
                        Text("GCJ-02（中国地图）").tag(false)
                        Text("WGS-84（GPS）").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .compatOnChange(of: useWgs84) { _, value in
                        UserDefaults.standard.set(value, forKey: "inputCoordinateSystemWgs84")
                    }
                    TextField("", text: $latitude, prompt: Text("纬度，例如 39.90919").foregroundColor(.secondary))
                        .keyboardType(.numbersAndPunctuation)
                    TextField("", text: $longitude, prompt: Text("经度，例如 116.39746").foregroundColor(.secondary))
                        .keyboardType(.numbersAndPunctuation)
                } header: {
                    Text("坐标")
                } footer: {
                    Text("国内地图用 GCJ-02，GPS 坐标用 WGS-84。")
                }
                Section("名称（可选）") {
                    TextField("", text: $name, prompt: Text("例如：公司、家").foregroundColor(.secondary))
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("输入坐标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("使用") { submit() }
                }
            }
        }
    }

    private func submit() {
        guard let lat = Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)),
              let lon = Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = "请输入有效的数字。"
            return
        }
        let entered = Coordinate(latitude: lat, longitude: lon)
        guard entered.isValid else {
            error = "纬度 ±90，经度 ±180。"
            return
        }
        let coordinate = useWgs84 ? CoordinateTransform.wgs84ToGcj02(entered) : entered
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        onSelect(coordinate, trimmedName.isEmpty ? nil : trimmedName)
        dismiss()
    }
}