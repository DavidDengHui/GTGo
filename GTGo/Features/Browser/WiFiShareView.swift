import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct WiFiShareView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var server = WiFiShareServer()
    @State private var showShare = false

    let folder: URL

    private var fullURL: String? {
        guard let base = server.baseURLString, server.isRunning else { return nil }
        return base + "?key=" + server.password
    }

    var body: some View {
        CompatNavigationStack {
            List {
                Section {
                    if let fullURL {
                        VStack(spacing: 12) {
                            if let image = Self.qrImage(from: fullURL) {
                                Image(uiImage: image)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 200, height: 200)
                                    .padding(10)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            Text(fullURL)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .multilineTextAlignment(.center)
                            HStack(spacing: 12) {
                                Button {
                                    UIPasteboard.general.string = fullURL
                                    UISelectionFeedbackGenerator().selectionChanged()
                                } label: {
                                    Label("复制地址", systemImage: "doc.on.doc")
                                }
                                .nativeGlassButtonStyle()
                                Button {
                                    showShare = true
                                } label: {
                                    Label("分享地址", systemImage: "square.and.arrow.up")
                                }
                                .nativeGlassButtonStyle()
                            }
                            HStack {
                                Text("访问密码")
                                Spacer()
                                Text(server.password)
                                    .font(.body.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    } else {
                        EmptyHint(symbol: "wifi",
                                  title: server.statusText,
                                  message: "请确认设备已连接 Wi-Fi，且允许访问本地网络。")
                    }
                } header: {
                    Text("共享地址")
                }

                Section {
                    Toggle("允许浏览器上传文件", isOn: $server.allowUploads)
                    if server.isRunning {
                        Button(role: .destructive) {
                            server.stop()
                        } label: {
                            Label("停止共享", systemImage: "stop.circle")
                        }
                    } else {
                        Button {
                            server.allowUploads = true
                            server.start(folder: folder, access: model.access)
                        } label: {
                            Label("开始共享", systemImage: "play.circle")
                        }
                    }
                } header: {
                    Text("操作")
                } footer: {
                    Text("同一 Wi-Fi 下的设备可用浏览器访问、下载文件并上传到当前文件夹。连接未加密，仅在可信网络使用。")
                }

                Section("共享文件夹") {
                    Text(folder.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("无线共享（Wi-Fi）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .compatSheetDetentsLarge()
        .onAppear {
            server.start(folder: folder, access: model.access)
        }
        .onDisappear {
            server.stop()
        }
        .sheet(isPresented: $showShare) {
            if let fullURL {
                ShareSheet(items: [fullURL])
            }
        }
    }

    private static func qrImage(from text: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let ciImage = filter.outputImage else { return nil }
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
