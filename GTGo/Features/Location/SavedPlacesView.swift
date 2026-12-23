import SwiftUI

struct SavedPlacesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: BlinkModel
    let onSelect: (Place) -> Void

    var body: some View {
        CompatNavigationStack {
            List {
                if model.favorites.isEmpty {
                    EmptyHint(symbol: "star", title: "还没有收藏", message: "在主界面点星标即可收藏地点。")
                } else {
                    ForEach(model.favorites) { place in
                        Button {
                            onSelect(place)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(BlinkTheme.warning)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name).foregroundStyle(.primary)
                                    Text(place.coordinate.label)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                model.removeFavorite(id: place.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("收藏地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}