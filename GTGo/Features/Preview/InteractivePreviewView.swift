import SwiftUI
import UIKit

/// Photos-style image preview: unzoomed drag-down shrinks and dismisses,
/// drag-up reveals the info sheet; pinch zooms and zoomed drag pans.
struct InteractivePreviewView: View {
    let payload: PreviewImagePayload

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero
    @State private var drag: CGSize = .zero
    @State private var info: InfoPayload?

    private var zoomed: Bool { scale > 1.01 }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(max(drag.height, 0) / 500, 0.7))
                .ignoresSafeArea()

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityIdentifier("previewImage")
                    .scaleEffect(scale * (1 - min(max(drag.height, 0) / 1500, 0.25)))
                    .offset(x: pan.width + drag.width, y: pan.height + drag.height)
                    .gesture(dragGesture)
                    .simultaneousGesture(magnifyGesture)
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            if zoomed {
                                scale = 1
                                lastScale = 1
                                pan = .zero
                                lastPan = .zero
                            } else {
                                scale = 2.5
                                lastScale = 2.5
                            }
                        }
                    }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 12) {
                Button {
                    model.share([payload.entry])
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .nativeGlassButtonStyle()
                .compatCircleButtonBorder()
                .accessibilityLabel("分享")
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .nativeGlassButtonStyle()
                .compatCircleButtonBorder()
                .accessibilityLabel("关闭")
            }
            .padding()
        }
        .sheet(item: $info) { payload in
            FileInfoView(info: payload.info)
        }
        .task {
            image = UIImage(contentsOfFile: payload.url.path)
        }
    }

    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = max(1, lastScale * value)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.01 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        scale = 1
                        lastScale = 1
                        pan = .zero
                        lastPan = .zero
                    }
                }
            }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if zoomed {
                    pan = CGSize(width: lastPan.width + value.translation.width, height: lastPan.height + value.translation.height)
                } else {
                    drag = value.translation
                }
            }
            .onEnded { value in
                if zoomed {
                    lastPan = pan
                    return
                }
                if value.translation.height > 120 {
                    dismiss()
                } else if value.translation.height < -120 {
                    drag = .zero
                    Task {
                        if let fi = await model.fileInfo(for: payload.entry.url) {
                            info = InfoPayload(info: fi)
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        drag = .zero
                    }
                }
            }
    }
}
