import Foundation
import SwiftUI

/// iOS 15 兼容封装：集中处理 iOS 16/17 才提供的 SwiftUI 接口。

extension View {
    /// iOS 17 的两参数 onChange 在 iOS 15/16 回退为单参数版本（旧值传给新值占位，现有调用均忽略旧值）。
    @ViewBuilder
    func compatOnChange<V: Equatable>(of value: V, perform action: @escaping (V, V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value, initial: false) { oldValue, newValue in
                action(oldValue, newValue)
            }
        } else {
            self.onChange(of: value) { newValue in
                action(newValue, newValue)
            }
        }
    }

    @ViewBuilder
    func compatOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value, initial: false) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }

    @ViewBuilder
    func compatSheetDetentsMediumLarge() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.medium, .large])
        } else {
            self
        }
    }

    @ViewBuilder
    func compatSheetDetentsLarge() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.large])
        } else {
            self
        }
    }

    @ViewBuilder
    func compatSheetDragIndicator() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDragIndicator(.visible)
        } else {
            self
        }
    }

    @ViewBuilder
    func compatBottomContentMargin(_ value: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            self.contentMargins(.bottom, value, for: .scrollContent)
        } else {
            self.padding(.bottom, value)
        }
    }

    @ViewBuilder
    func compatHideNavigationBar() -> some View {
        if #available(iOS 16.0, *) {
            self.toolbar(.hidden, for: .navigationBar)
        } else {
            self.navigationBarHidden(true)
        }
    }

    @ViewBuilder
    func compatToolbarBackgroundHiddenTabBar() -> some View {
        if #available(iOS 16.0, *) {
            self.toolbarBackground(.hidden, for: .tabBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func compatNavigationDestination<D: View>(isPresented: Binding<Bool>,
                                             @ViewBuilder destination: @escaping () -> D) -> some View {
        if #available(iOS 16.0, *) {
            self.navigationDestination(isPresented: isPresented, destination: destination)
        } else {
            self.background(
                NavigationLink(isActive: isPresented, destination: destination) { EmptyView() }
                    .opacity(0)
                    .frame(width: 0, height: 0)
            )
        }
    }

    @ViewBuilder
    func compatNavigationDestination<Item: Hashable, D: View>(item: Binding<Item?>,
                                                             @ViewBuilder destination: @escaping (Item) -> D) -> some View {
        if #available(iOS 17.0, *) {
            self.navigationDestination(item: item, destination: destination)
        } else {
            self.background(
                NavigationLink(
                    isActive: Binding(
                        get: { item.wrappedValue != nil },
                        set: { active in if !active { item.wrappedValue = nil } }
                    )
                ) {
                    if let value = item.wrappedValue { destination(value) }
                } label: {
                    EmptyView()
                }
                .opacity(0)
                .frame(width: 0, height: 0)
            )
        }
    }
}

/// iOS 15 使用 NavigationView，iOS 16+ 使用 NavigationStack。
struct CompatNavigationStack<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack(root: content)
        } else {
            NavigationView { content() }
                .navigationViewStyle(.stack)
        }
    }
}

/// 与系统 LabeledContent 接近的 iOS 15 兼容行。
struct CompatLabeledContent<Value: View>: View {
    let title: String
    let value: Value

    init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            value
                .foregroundStyle(.secondary)
        }
    }
}

extension CompatLabeledContent where Value == Text {
    init(_ title: String, value: String) {
        self.title = title
        self.value = Text(value)
    }
}


/// 人资/文件 tab 的可编程路由栈，iOS 15 回退 NavigationView + 隐藏 NavigationLink。
struct CompatRouteNavigationStack<Root: View, Destination: View>: View {
    @Binding var path: [Route]
    private let root: () -> Root
    private let destination: (Route) -> Destination

    init(path: Binding<[Route]>,
         @ViewBuilder root: @escaping () -> Root,
         @ViewBuilder destination: @escaping (Route) -> Destination) {
        self._path = path
        self.root = root
        self.destination = destination
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack(path: $path) {
                root()
                    .navigationDestination(for: Route.self, destination: destination)
            }
        } else {
            NavigationView {
                root()
                    .background(
                        ForEach(Array(path.enumerated()), id: \.offset) { index, route in
                            NavigationLink(
                                isActive: Binding(
                                    get: { path.indices.contains(index) },
                                    set: { active in
                                        if !active, path.indices.contains(index) {
                                            path = Array(path.prefix(index))
                                        }
                                    }
                                ),
                                destination: { destination(route) },
                                label: { EmptyView() }
                            )
                            .opacity(0)
                            .frame(width: 0, height: 0)
                        }
                    )
            }
            .navigationViewStyle(.stack)
        }
    }
}


/// URL 路径栈，iOS 15 回退 NavigationView + 隐藏 NavigationLink。
struct CompatURLNavigationStack<Root: View, Destination: View>: View {
    @Binding var path: [URL]
    private let root: () -> Root
    private let destination: (URL) -> Destination

    init(path: Binding<[URL]>,
         @ViewBuilder root: @escaping () -> Root,
         @ViewBuilder destination: @escaping (URL) -> Destination) {
        self._path = path
        self.root = root
        self.destination = destination
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack(path: $path) {
                root()
                    .navigationDestination(for: URL.self, destination: destination)
            }
        } else {
            NavigationView {
                root()
                    .background(
                        ForEach(Array(path.enumerated()), id: \.offset) { index, url in
                            NavigationLink(
                                isActive: Binding(
                                    get: { path.indices.contains(index) },
                                    set: { active in
                                        if !active, path.indices.contains(index) {
                                            path = Array(path.prefix(index))
                                        }
                                    }
                                ),
                                destination: { destination(url) },
                                label: { EmptyView() }
                            )
                            .opacity(0)
                            .frame(width: 0, height: 0)
                        }
                    )
            }
            .navigationViewStyle(.stack)
        }
    }
}


/// iOS 15 兼容的异步睡眠（替代 iOS 16 的 Task.sleep(for:)）。
func compatSleep(_ seconds: TimeInterval) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
}


extension View {
    @ViewBuilder
    func compatCircleButtonBorder() -> some View {
        if #available(iOS 17.0, *) {
            self.buttonBorderShape(.circle)
        } else {
            self.buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    func compatFolderSearchScopes(_ selection: Binding<String>) -> some View {
        if #available(iOS 16.0, *) {
            self.searchScopes(selection) {
                Text("当前文件夹").tag("folder")
                Text("包含子文件夹").tag("subfolders")
            }
        } else {
            self
        }
    }
}
