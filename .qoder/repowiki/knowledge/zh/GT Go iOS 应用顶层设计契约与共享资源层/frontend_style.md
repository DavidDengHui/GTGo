# GT Go 前端样式体系

本仓库为纯 SwiftUI 原生 iOS 应用，无任何 CSS/SCSS/Web 样式文件（已验证不存在 `*.css`、`*.scss`）。样式体系由四层构成：**DESIGN.md 设计契约（规范文档）→ GTGo/Design/ 设计令牌与共享组件 + GTGo/Design/Compatibility.swift iOS 15 兼容封装 + Services/AppearanceStore 全局色彩模式 → Features/ 各视图按契约实现**。工程部署目标已降至 iOS 15.0（`IPHONEOS_DEPLOYMENT_TARGET = 15.0`），因此所有 iOS 16/17/26 才有的视觉与导航接口均通过 Compat 封装按需降级。

## 1. 设计契约：DESIGN.md

仓库根目录的 `DESIGN.md`（《通广铁 · 设计规范》）是权威样式规范，明确声明用于"约束 GT Go（通广铁）后续的界面与交互改动"，并附带提交前检查清单（第 9 节）。核心规则（均为文档明文规定）：

- **原生优先**：优先使用系统组件（`List`、`NavigationStack`、`TabView`、`Menu`、`alert`、`confirmationDialog`、`searchable`），不做过度自绘；不得自绘或改色导航栏，液态玻璃样式由系统 `TabView` 自带（iOS 26+）。
- **背景约束**：统一使用系统分组背景，禁止自定义渐变/粒子/循环动画背景；禁止 `repeatForever` 动画背景与全屏 `Material` 叠加；材质仅限一次性浮层（加载/复制提示），不得用于常驻列表或卡片。
- **液态玻璃约束**：第 5 节明文规定"液态玻璃仅由系统组件与系统 API 自带（TabView / 系统菜单 / 系统弹窗 / `glassEffect` / `buttonStyle(.glass)` / `safeAreaBar`），不自建玻璃卡片或自绘玻璃胶囊"；仅应用图标允许绘制液态玻璃质感。
- **选择态契约**：第 3 节要求列表（附件/搜索/聊天选择）与相册均使用原生 UICollectionView 多选机制——列表用系统 `.multiselect()` 勾选配件，相册用照片式网格与系统勾选圆点；轻点勾选，左侧勾选列（列表）/横向（相册）拖拽圈选，另一方向仍为原生滚动，拖到边缘持续自动滚动并继续切换选择；选择态底部使用原生液态玻璃底部操作栏（iOS 26 `safeAreaBar` + `glassProminent` 系统按钮，旧系统回退系统材质/系统按钮）。
- **收藏编辑契约**：第 3 节规定主页收藏为保留分组卡片底纹、每排最多 2 个纵向排列的卡片；长按收藏按钮使用系统液态玻璃 context menu（分享/简介/取消收藏）；仅在卡片空白处长按进入轻微抖动编辑态（右上角"管理"变"完成"），拖拽时被拖按钮跟随手指移动，松手后更新顺序并持久化。
- **设置页契约**：第 4 节规定设置按功能分组，选项卡开关、置顶排序与对应二级设置入口合并为同一行，行结构为左侧置顶按钮（`arrow.up.to.line`）、图标、标题、开关、右箭头，启用行点击进入对应设置；「应用快捷菜单」为分组最后一行，不参与排序、无开关，同样采用左侧置顶按钮、右侧加/减号逐个增删与置顶；设置页所有列表不再使用拖拽排序；「关于」展示应用（GT Go）、名称（广通铁）、包名、版本（含构建号）与权限。
- **外观契约**：第 4 节规定设置含「外观」分组，色彩模式（跟随系统 / 浅色 / 深色）修改后立即生效并作用于全部界面、弹窗与人资 WebView 注入。
- **图标**：一律使用 SF Symbols（代码验证：`systemName:` 多处出现，未见其他图标来源）。
- **字体层级**：正文与说明用 `.body` / `.caption` / `.caption2`；路径、版本等技术信息用等宽字体。
- **文案规范**：标题 2–6 字；同一分组内不逐行重复辅助提示，交互说明统一放分组页脚；所有描述、提醒、页脚说明每处最多一行；错误提示只说原因与下一步。
- **性能规范**：滚动容器必须使用 `List` / `LazyVGrid`；列表行不嵌套大面积模糊、阴影、渐变叠层。
- **外观检查**：清单要求新增或修改的页面在浅色/深色两种外观下逐页检查（背景、文字、图标、缩略图）。

## 2. 全局色彩模式：AppearanceStore（GTGo/Services/AppearanceStore.swift）

- `enum AppAppearanceMode: String, CaseIterable, Identifiable` 定义 `system` / `light` / `dark`，提供中文标题（跟随系统/浅色/深色）、SwiftUI `colorScheme: ColorScheme?`（system 为 nil）与 UIKit `interfaceStyle: UIUserInterfaceStyle`（system 为 `.unspecified`）双重映射。
- `@MainActor final class AppearanceStore: ObservableObject` 单例 `shared`，`@Published var mode` 在 `didSet` 中写入 `UserDefaults`（key `app.appearanceMode`）并调用 `Self.apply(mode:)`。
- 静态 `apply(mode:)` 遍历所有 `UIWindowScene` 的 `windows`，按需设置 `overrideUserInterfaceStyle`（确保 WebView、UIKit 弹层、覆盖窗口同步）以及 `tintColor = Theme.accentUIColor`。
- 注入与触发：`GTGoApp` 以 `@StateObject private var appearance = AppearanceStore.shared` 注入 `.environmentObject(appearance)`，并在 `WindowGroup` 根部 `.tint(Theme.accent)` 与 `.preferredColorScheme(appearance.mode.colorScheme)`；`RootView` 在 `.onAppear` 与 `compatOnChange(of: appearance.mode)`、`scenePhase == .active` 时调用 `appearance.apply()`（原 iOS 17 两参数 `onChange` 已改为 `compatOnChange`）。
- 设置入口：`SettingsDashboardView` 的「外观」Section 使用 `.pickerStyle(.menu)` 的 `Picker(selection: $appearance.mode)`，`Label("色彩模式", systemImage: "circle.lefthalf.filled")`，`accessibilityIdentifier("appearancePicker")`，页脚"修改后立即生效。"。
- `UpdateInstallingOverlay` 创建高优先级覆盖 `UIWindow` 时同样设置 `overrideUserInterfaceStyle = AppearanceStore.shared.mode.interfaceStyle` 与 `tintColor = Theme.accentUIColor`。

## 3. 设计令牌：GTGo/Design/Theme.swift

`enum Theme` 以静态常量集中定义语义色，全部采用 `adaptive(light:dark:)` 浅/深双色阶（经 `adaptiveUIColor` 生成 `UIColor { traits in ... }` 动态色，深色值整体提亮）：
- `accentUIColor`：light `0x1362DE` / dark `0x58A6FF`；`accent = Color(uiColor: accentUIColor)`。
- `accentFill`：light `0x1362DE` / dark `0x2E7CE8`，注释说明"实心高亮按钮填充色：深色模式保持白色文字有足够对比度"。
- 辅助色对：`teal` 0x009EB3/0x3DD6E8、`indigo` 0x525CF5/0x8A94FF、`amber` 0xF0991F/0xFFB84D、`green` 0x1A9E66/0x45D98C、`red` 0xDB3838/0xFF6B6B、`brown` 0x946B45/0xD5A572、`purple` 0x9B51E0/0xC48CFF。
- 同文件提供 `UIColor(hex:)` 与 `Color(hex:)` 扩展；旧 `Theme.deepBlue` 已在废代码清理中移除（第 4.8.1-beta.133 版记录）。
- **Asset Catalog**：`Assets.xcassets/AccentColor.colorset` 含浅色（0.075/0.384/0.869）与显式 `dark` luminosity 变体（0.345/0.651/1.000）；`LaunchBackground.colorset` 亦含显式 dark 变体。
- 跨模块使用：`Theme.*` 在 Home、Storage、Attendance、Search、Favorites 等业务线广泛使用，如 `HomeView` 中按访问状态映射语义色（direct→green、escaped→accent、unavailable→red）。

DESIGN.md 第 5 节明文规定"主题色沿用 `Theme`：主色 `accent`，辅助色 teal / indigo / amber / green / red / brown / purple；浅/深色模式使用自适应色阶，深色模式提亮文字与图标色以保证对比度，实心高亮按钮使用 `accentFill` 保持白色文字可读"。

## 4. iOS 15 兼容层：GTGo/Design/Compatibility.swift

该文件集中封装 iOS 16/17 才提供的 SwiftUI 接口，使部署目标 15.0 下仍可编译运行（`#available` 分支内用新 API，旧系统回退）：

- **视图扩展**：`compatOnChange`（两参数与单参数重载，iOS 17 两参数 `onChange`，iOS 15/16 回退单参数版本）、`compatSheetDetentsMediumLarge` / `compatSheetDetentsLarge` / `compatSheetDragIndicator`（iOS 16 `presentationDetents` / `presentationDragIndicator`）、`compatBottomContentMargin`（iOS 17 `contentMargins(.bottom, for: .scrollContent)`，旧系统 `.padding(.bottom)`）、`compatHideNavigationBar`（iOS 16 `toolbar(.hidden, for: .navigationBar)`，回退 `navigationBarHidden(true)`）、`compatToolbarBackgroundHiddenTabBar`（iOS 16 `toolbarBackground(.hidden, for: .tabBar)`，旧系统为空操作）、`compatNavigationDestination(isPresented:)`（iOS 16+ 原生，回退隐藏 `NavigationLink(isActive:)`）、`compatNavigationDestination(item:)`（iOS 17+ 原生，回退隐藏 `NavigationLink`）、`compatCircleButtonBorder`（iOS 17 `.circle`，回退 `.capsule`）、`compatFolderSearchScopes`（iOS 16 `searchScopes`，旧系统为空操作）。
- **容器与组件**：`CompatNavigationStack`（iOS 16+ `NavigationStack`，iOS 15 `NavigationView` + `.navigationViewStyle(.stack)`）、`CompatRouteNavigationStack`（`[Route]` 可编程路由栈）、`CompatURLNavigationStack`（`[URL]` 路径栈，用于 `DestinationPickerView`）、`CompatLabeledContent`（iOS 15 兼容的设置行：标题 `.primary` + 右侧值 `.secondary`，用于 `SettingsDashboardView` / `FileSettingsView` 的「关于」与文件设置行）。
- **工具函数**：`compatSleep(_:)` 以 `Task.sleep(nanoseconds:)` 替代 iOS 16+ 的 `Task.sleep(for:)`，供导航/位置模块的异步等待使用。
- **落地范围**：`GTGoApp` 改用 `CompatNavigationStack`、`CompatRouteNavigationStack` 与 `compatOnChange`；Home/Search/Favorites/Browser/DestinationPicker/附件/相册/预览/PathJump/FileInfo/设置与访问各视图均改用 `CompatNavigationStack`、`compatOnChange`、`compatSheetDetents*`、`compatCircleButtonBorder`、`compatBottomContentMargin` 等；`HCMWebViewPage` 使用 `compatHideNavigationBar`、`compatOnChange`、`compatCircleButtonBorder`（WebView 落页、注入脚本与 Cookie 契约未变）；`BrowserView` 使用 `compatFolderSearchScopes` 与 `compatOnChange`。
- **Siri 快捷指令**：`GTGo/Intents/GTIntents.swift` 为 9 个 AppIntent 与 `GTGoShortcuts` 标注 `@available(iOS 16.0, *)`，iOS 15 上不注册 Siri 快捷指令；图标快捷操作与 `gtgo://` 深链保留。

## 5. 共享组件层

### 5.1 GTGo/Design/Components.swift

- **`SelectionToolbar`**：合并式选择工具栏（选择态时含 ✕ 退出 + 选择/全选 Menu），占单一 toolbar item，`ToolbarItem(placement: .navigationBarTrailing)`。
- **`FileKind` + `FileIcon`**：按 UTType 统一映射文件类型 SF Symbol 与着色，色值改为浅/深自适应（image 0x9B51E0/0xC48CFF、video 0xD6336C/0xFF7AA8、pdf 0xD63A3A/0xFF7A7A、presentation 0xE07A1F/0xFFB066、文本 0x5B6B7F/0xAAB7C7、默认 0x6B7684/0xA3ADBA），目录/音频/表格/压缩包/源码复用 `Theme` 自适应常量；图标以 `foregroundStyle(FileKind.tint(for:))` 渲染。
- **`NativeGlassPanelBackground`**：iOS 26+ 用系统 `glassEffect(.regular, in: .rect(cornerRadius:))`，旧系统回退 `.regularMaterial` 圆角面板；注释明示"No custom strokes or shadows"。
- **`.nativeGlassButtonStyle(prominent:)`**：prominent 分支 iOS 26+ 为 `buttonStyle(.glassProminent).tint(Theme.accentFill)`，旧系统回退 `.borderedProminent` + `.capsule` + `.tint(Theme.accentFill)`；非 prominent 为 `.glass` / `.bordered` 回退。
- **`.nativeBottomBar { }`**：iOS 26+ 使用 `safeAreaBar(edge: .bottom)`，旧系统回退 `safeAreaInset(edge: .bottom)` + `.background(.bar)`。
- **`NativeShareBarButton`**：选择态分享按钮，`.nativeGlassButtonStyle(prominent: true)`，accessibilityIdentifier 为 `shareBar`。
- **`BusyOverlay`**：全局加载浮层，使用 `NativeGlassPanelBackground(cornerRadius: 16)`，是文档允许的"一次性浮层材质"实例。
- **`EmptyHint`**：统一空状态（tertiary 大图标 + secondary 标题 + footnote 说明）。
- **`AccountScopeMenu`**：账户筛选 Menu，统一 SF Symbol + footnote semibold 样式。
- **`SelectionActionBar`**：选择态操作条（分享/复制/移动 + 更多 Menu），iOS 16+ 使用 `ShareLink`，iOS 15 回退 `Button` 加 `.sheet` 调起系统 `ShareSheet`；按钮均走 `nativeGlassButtonStyle`，更多按钮额外使用 `compatCircleButtonBorder()`。

### 5.2 GTGo/Design/NativeSelection.swift

iOS 原生选择基础设施，提供 `NativeListRowItem`、`NativeMenuAction` 等共享模型与两类视图：
- **`NativeSelectionListView`**：Files 风格列表，`UICollectionViewDiffableDataSource` + `UICollectionViewListCell`，编辑态用 `.multiselect()` 配件与 `allowsMultipleSelectionDuringEditing`；自建 `stripOverlay` 手势层仅覆盖左侧勾选列，拖拽连续范围选择，`CADisplayLink` 驱动边缘自动滚动，拖拽区外仍由原生列表滚动。
- **`NativeMediaGridView`**：照片式媒体网格选择（供 `AllAttachmentsView` / `ImageGalleryView` 使用）。

### 5.3 视图内局部组件与交互

- `HomeView` 的 `FavoriteChip` 为 `Button` + `.nativeGlassButtonStyle()` + `.buttonBorderShape(.capsule)`，并按 `@Environment(\.colorScheme)` 在深色模式将 tint 设为 `Color.primary` 以保证胶囊文字对比度。
- `HomeView` 收藏区编辑态：容器统一挂载 `favoritePressGesture`（命名坐标空间 `favoritesCard` 的 `DragGesture(minimumDistance: 0)`，`.simultaneousGesture` 挂载）。非编辑态用 450ms 长按任务判定空白处长按进入抖动编辑态，移动超过 12pt 取消长按；编辑态按下命中 `favoriteItem` 后设置 `draggingFavorite` 与 `favoriteFrames` 快照，拖动中每次 `onChanged` 调用 `updateFavoriteDragOrder(at:)`，命中目标帧即以 `.spring(response: 0.36, dampingFraction: 0.62)` 调用 `model.favorites.move(...)` 实时重排并持久化，松手再按最终位置收尾并以 `.snappy(duration: 0.18)` 清理拖拽状态。长按卡片本身走原生 context menu（分享/简介/取消收藏）。
- `HomeView` 的 `ActionRowLabel` 为 30×30 **纯色**圆角图标底（`.background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))`，白色图标，无阴影），不再使用 `tint.gradient`（当前仓库 `GTGo/` 下已无 `.gradient` 调用；DESIGN.md 第 5 节仍写"圆角图标底可使用主题色渐变（30×30 以内），不加阴影"，代码实际统一为纯色填充）。
- `SettingsDashboardView` 功能行采用左侧置顶按钮（`arrow.up.to.line`）+ 主题色图标 + 标题 + `Toggle` + 右箭头，点击箭头以 `.snappy(duration: 0.2)` 将选项卡置顶并标记 `pendingRestart`；不再使用拖拽排序；已去掉主题色渐变填充。
- `ShortcutMenuView` 行结构为左侧置顶按钮（`arrow.up.to.line`，`accessibilityLabel("置顶…")`）与右侧 `minus.circle.fill` / `plus.circle.fill` 增删按钮，页脚分别为"点箭头置顶，点 − 移除。"与"点 + 添加，点箭头置顶。"。
- `HomeView` 等视图的字体权重改用 `.font(.footnote.weight(.semibold))` 之类写法以兼容 iOS 15。

## 6. 布局与导航约定（已在代码验证）

- 根容器为原生可开关 Tab `TabView`（文件/位置/人资 + 常驻设置），各 Tab 内嵌 `CompatNavigationStack`（iOS 16+ `NavigationStack`，iOS 15 `NavigationView`），人资/文件 tab 用 `CompatRouteNavigationStack(path:)`，`tabItem` 使用 `Label(title, systemImage: tab.symbol)`，`.compatToolbarBackgroundHiddenTabBar()` 使 iOS 16+ 页面透到底边。
- 分组列表统一 `.listStyle(.insetGrouped)`（HomeView、FavoritesView、StorageOverviewView、SettingsDashboardView 等），文件浏览器用 `.plain`。
- 页面用 `navigationTitle` 大标题，设置页及二级设置/快捷菜单页 `.inline`；弹窗/分享/预览统一走根视图的 `.sheet` / `.alert` / `.fullScreenCover` / `.quickLookPreview` 集中挂载，sheet 高度通过 `compatSheetDetentsMediumLarge()` / `compatSheetDragIndicator()` 声明（iOS 15 上为全屏/无把手）。
- `.searchable`、`.alert`、`.confirmationDialog`、`.contextMenu` 等系统交互修饰符广泛使用；长按多数场景用系统 `.contextMenu`。设置页二级跳转经 `compatNavigationDestination(isPresented:)` / `compatNavigationDestination(item:)`。
- 设置主列表由「功能」「外观」「关于」等分组构成（有待重启标记时顶部追加重启入口 Section）；点击已启用功能行跳转 `FileSettingsView` / `AttendanceSettingsView` / `BlinkSettingsView` 二级设置；重启按钮触发原生居中 `.alert`；`SettingsDashboardView` / `FileSettingsView` 的键值行改用 `CompatLabeledContent`。
- 选择态在 Features 各模块统一落地：`AllAttachmentsView` / `ImageGalleryView` / `SearchView` / `HomeView` 使用 `NativeSelectionListView`、`NativeMediaGridView`、`NativeShareBarButton`、`SelectionActionBar` 与 `.nativeBottomBar`。

## 7. 系统玻璃、地图与深色适配策略（跨模块一致）

玻璃效果均经 `#available(iOS 26.0, *)` 分支，Design 层统一封装，Features 直接调用 `nativeGlassButtonStyle` / `nativeBottomBar` / `NativeGlassPanelBackground`；prominent 玻璃/实心按钮统一使用 `Theme.accentFill`。

- **Location 模块**：`BlinkGlass.swift` 的 `BlinkTheme` 为浅/深自适应（`accent` 0x1F85FA/0x58A6FF、`accentFill` 0x1F85FA/0x2E7CE8、`success` 0x29C270/0x45D98C、`warning` 0xFAA329/0xFFB84D、`danger` 0xF0474D/0xFF6B6B、`dangerFill` 0xF0474D/0xD94A4F），`blinkGlassPanel` / `blinkGlassCapsule` 基于系统 `glassEffect`，旧系统回退 `.regularMaterial`；`MapCircleButton` 在 `nativeGlassButtonStyle()` 后加 `compatCircleButtonBorder()`。`MapScreen` 按系统版本拆分：iOS 17+ 使用 `ModernMapPanel`（SwiftUI `Map`），iOS 15/16 走 `LegacyMapView`（`UIViewRepresentable` 包装 `MKMapView` + `MKMapViewDelegate`/`MKOverlayRenderer`），两者共用同一套 `blinkGlassPanel`、`blinkGlassCapsule` 与 `nativeGlassButtonStyle` 外观；`MapScreen` 通过 `@Environment(\.colorScheme)` 调整搜索占位与玻璃胶囊 tint（深色用 `Color.black.opacity(0.16)`、浅色 `Color.white.opacity(0.10)`），危险/主操作按钮分别 tint `BlinkTheme.dangerFill` / `BlinkTheme.accentFill`；`CoordinateEntryView` 的 TextField 占位统一 `foregroundStyle(.secondary)`；`RoutePlanningView` 使用 `BlinkTheme.accentFill` 作为主按钮 tint。位置模块的异步等待改用 `compatSleep`/`Date` 以兼容 iOS 15。
- **Attendance 模块**：`WeChatJSBridge.darkModeJS` 于 `atDocumentStart` 注入，幂等标记 `window.__gtgoDarkPatched`：写入 `#gtgo-dark-style`，在 `html.gtgo-dark` 上用 `filter: invert(1) hue-rotate(180deg)` 整体反转并对 `img/video/canvas/iframe/picture` 再次反转保持原色；强制 `meta[name="color-scheme"]` 与 `root.style.colorScheme = 'light'`，并对输入控件 `color-scheme: light`、placeholder 设为 `#666 !important; opacity: 1 !important`；监听 `prefers-color-scheme` 变化并暴露 `window.__gtgoSetDark`。`HCMWebViewPage` 在 `makeUIView`/`updateUIView` 按环境 `colorScheme` 设置 `webView.overrideUserInterfaceStyle` 并调用 `coordinator.applyColorScheme(dark:)` 切换反转；视图层使用 `compatHideNavigationBar()`、`compatOnChange`、`compatCircleButtonBorder()`。
- **设置/存储/更新**：`UpdateInstallingOverlay` 覆盖窗口应用色彩模式与 `Theme.accentUIColor`；`UpdateSheetView` 使用原生玻璃按钮与 `CompatNavigationStack` + `compatSheetDetentsMediumLarge`；`StorageOverviewView` 使用系统 `ProgressView(value:total:)` 线性进度与纯文字标签。
- **预览/信息**：`FileInfoView` / `InteractivePreviewView` 使用系统玻璃与 `Button`；`BrowserView` 网格卡无背景圆角。

## 8. 响应式与深色模式策略

未见自定义断点/尺寸类系统；适配依赖 SwiftUI 原生布局与系统语义色（`.primary` / `.secondary` / `.tertiary`、`systemBackground`、`tertiarySystemGroupedBackground`）。深色模式由三层配合：系统语义色自动适配 + `Theme`/`BlinkTheme`/`FileKind` 浅深双色阶令牌 + Asset Catalog 显式 dark 变体（AccentColor、LaunchBackground、AppIcon Dark 1024）；用户可在设置「外观」显式覆盖为跟随系统/浅色/深色，经 `AppearanceStore` 持久化并同步到所有 UIWindow 与人资 WebView。尺寸与系统特性适配采用"iOS 15 最低基线 + `#available` 能力升级"策略（iOS 16 导航栈与 sheet detents、iOS 17 地图与 buttonBorderShape、iOS 26 液态玻璃）。DESIGN.md 检查清单将双外观逐页检查列为提交前必查项，第 5 节要求人资 WebView 注入随有效色彩模式切换深色反转样式并保持图片/视频原色与输入框占位文字清晰。

## 9. 约定强度与版本同步说明

上述"禁止/必须/不得"类规则均直接引自 DESIGN.md 明文（含提交前检查清单），属于文档化的项目约束，而非 lint/CI 自动强制；`Theme`/`BlinkTheme` 自适应令牌、`AppearanceStore` 全局色彩模式、Design 层系统玻璃封装、Compatibility 兼容封装与原生选择组件的跨模块一致使用是已验证的代码约定。DESIGN.md 第 8 节规定发版时同步写入版本号与构建号；当前仓库实测：`project.pbxproj` 的 Debug/Release 为 `MARKETING_VERSION=5.0.0-beta.166` / `CURRENT_PROJECT_VERSION=166` 且 `IPHONEOS_DEPLOYMENT_TARGET=15.0`（主 app target；其他 target 仍为 1.0/1），`appcast.json` 的 `nightly` 轨道首条为 `5.0.0-beta.166`（`minOSVersion` 为 15.0，`size` 2395430，下载地址 `v5.0.0-beta.166/com.ddh.GTGo.ipa`），`stable` 轨道最新为 `4.14.0`（build 164，minOSVersion 18.0）；README 标注"最低系统：iOS 15.0（iPhone / iPad 通用）"与"当前：5.0.0-beta.166（Build 166）"，`ATTENDANCE_ANALYSIS.md` 版本表已收录至 `5.0.0-beta.166`。