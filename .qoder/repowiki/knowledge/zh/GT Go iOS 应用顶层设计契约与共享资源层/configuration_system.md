## 概述

GT Go（GTGo）的配置系统基于 iOS 原生机制，未引入第三方配置框架或 YAML/TOML 运行时配置文件。配置分为五层：**Xcode 构建时配置**（Info.plist + entitlements + PrivacyInfo）、**UserDefaults 功能 Tab 开关与顺序**、**UserDefaults 快捷菜单与模块级运行时偏好**、**appcast.json + AppUpdateService 更新检查**，以及**DEBUG 编译条件下的环境变量注入**。功能 Tab 已收敛为文件、考勤 WebView、位置三类，设置 Tab 始终存在。

## 构建时配置

### Info.plist（Config/Info.plist）

应用元数据的声明入口，版本号与构建号使用 Xcode 变量引用：

- `CFBundleShortVersionString` → `$(MARKETING_VERSION)`，`CFBundleVersion` → `$(CURRENT_PROJECT_VERSION)`，`CFBundleIdentifier` → `$(PRODUCT_BUNDLE_IDENTIFIER)`
- `CFBundleDisplayName` / `CFBundleName` 固定为「GT Go」
- `CFBundleURLTypes` 注册两个 scheme：`gtgo` 与 `blink`，`CFBundleURLName` 为 `com.ddh.GTGo`
- `LSApplicationQueriesSchemes` 声明 `localdevvpn`、`livecontainer`、`sidestore`、`altstore`，供更新安装时的侧载工具探测与本地 VPN 检测
- `NSBonjourServices` 声明 `_remotepairing-pairable-host._tcp`；`UIBackgroundModes` 声明 `location`
- 用途说明包含 `NSLocationWhenInUseUsageDescription`、`NSLocationAlwaysAndWhenInUseUsageDescription`、`NSLocalNetworkUsageDescription`
- `UILaunchScreen` 使用 Asset Catalog 的 `LaunchBackground` 颜色
- **不包含 `UIApplicationShortcutItems`**：主屏幕快捷项在运行时由 `ShortcutMenuStore.apply()` 写入 `UIApplication.shared.shortcutItems`；AppDelegate 在 `didFinishLaunching` 调用它，RootView 在 `onAppear`、`scenePhase == .active` 以及软重启后重新应用

### Entitlements 与隐私清单

`Config/GTGo.entitlements` 仅声明 `com.apple.security.application-groups` = `group.com.ddh.GTGo`，供 `SandboxEscape` 通过 App Group Caches 交换实现容器访问；构建脚本以 ad-hoc 签名嵌入该 entitlements，确保侧载签名工具保留 App Group 注册。`PrivacyInfo.xcprivacy` 声明 `NSPrivacyAccessedAPICategoryFileTimestamp`（理由码 `3B52.1`、`C617.1`）与 `NSPrivacyAccessedAPICategoryUserDefaults`（`CA92.1`），`NSPrivacyTracking` 为 false、不收集数据类型。

### 版本号

`project.pbxproj` 的 Debug/Release 两处一致：`MARKETING_VERSION = "3.0-beta.76"`、`CURRENT_PROJECT_VERSION = 76`（部署目标 iOS 18.0，`OTHER_LDFLAGS[sdk=iphoneos*]` 链接 `-lidevice_ffi -lc++ -lz -liconv -lresolv`）。DESIGN.md 第 8 节规定版本格式 `主.次.修订-beta.构建号`，规定构建号只增不减、发版时同步更新 MARKETING_VERSION 与 CURRENT_PROJECT_VERSION，并规定 IPA 命名 `GTGo-标记-版本号-构建号.ipa`。

## 更新清单与 AppUpdateService

根级 `appcast.json` 为 4 字段 JSON：`version`（`3.0-beta.76`）、`build`（`76`）、`url`（GitHub Release 上的 IPA，经 gh-proxy 前缀）、`note`（更新说明）。当前记录的版本/构建号与工程设置一致。

`GTGo/Services/AppUpdateService.swift` 的 `AppUpdateService.shared` 负责检查更新：

- 数据源为固定 raw 地址 `raw.githubusercontent.com/DavidDengHui/GTGo/main/appcast.json`，并按顺序尝试 4 个 gh-proxy 反代前缀（`cdn.gh-proxy.org`、`gh-proxy.org`、`gh-proxy.com`、`v4.gh-proxy.org`），单次请求 8 秒超时、`reloadIgnoringLocalCacheData`
- 以 `appcast.build > CFBundleVersion` 判定有更新；`CheckState` 为 `idle / checking / upToDate / available(version, note) / failed(String)`
- 安装策略按 `UIApplication.canOpenURL` 依次探测 `livecontainer://install?url=`、`sidestore://install?url=`、`altstore://install?url=`；多通道时弹出选择，全部不可用时直接打开 IPA 下载链接
- `AppEnvironment.isLiveContainer` 通过环境变量 `LC_HOME_PATH` 或 bundle 路径包含 `/livecontainer/`、`/documents/applications/` 判断；`PermissionSettingsRouter` 在 LiveContainer 内采用不同设置跳转策略（iOS 18+ 打开设置并把 `LiveContainer` 写入剪贴板）

设置页「检查更新」按钮与「发现新版本 / 已是最新版本 / 检查更新失败」三个 alert 由 `SettingsDashboardView` 驱动。

## 运行时配置（UserDefaults）

所有持久化偏好与运行时状态均通过 `UserDefaults.standard` 存储（对应隐私清单中的 UserDefaults 理由码），未使用 Keychain 或自定义配置文件。键名按前缀分组。

### 功能 Tab 开关与顺序（Features/Settings/TabFeatureFlags.swift）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `gt.tab.files.enabled` | 文件 Tab 开关（tag 0） | `AppTab.storageKey`，`isEnabled()` 读取 |
| `gt.tab.attendance.enabled` | 考勤 Tab 开关（tag 1） | 同上 |
| `gt.tab.location.enabled` | 位置 Tab 开关（tag 2） | 同上 |
| `gt.tabOrder` | Tab 从左到右顺序的 rawValue 字符串数组 | `TabFeatureFlags.orderedTabs` / `setOrder` |
| `gt.pendingRestart` | 功能开关或顺序修改后待重启标记 | `@AppStorage("gt.pendingRestart")` |

`AppTab` 仅有 `files/attendance/location` 三个 case，tag 依次为 0/1/2；设置 Tab 固定为 `TabFeatureFlags.settingsTabTag = 4`（tag 3 不再使用）。`isEnabled()` 在键不存在时默认返回 `true`（`object(forKey:) as? Bool ?? true`）。`orderedTabs` 读取 `gt.tabOrder` 后丢弃未知 rawValue，并把缺失的新 Tab 追加到末尾；`enabledOrderedTabs` 过滤出启用项，`firstEnabledTag` 作为 `RootView.selectedTab` 初值。`validateAtLeastOneEnabled()` 提供「至少一个启用」判断，设置页在关闭最后一个开关时弹出「至少保留一个功能」并回滚。

设置页 `featureSection` 通过 `onDrag`/`onDrop` + `TabOrderDropDelegate` 实现行级拖拽排序，`moveTab` 更新内存顺序并调用 `TabFeatureFlags.setOrder`，随后置 `pendingRestart = true`；开关变更同样置位。页面 footer 写明「修改后需重启应用生效」，顶部重启横幅点击后经确认弹窗调用 `router.relaunch()`。

### 快捷菜单（Features/Settings/ShortcutMenuView.swift）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `gt.shortcutMenu` | 主屏幕快捷项的有序 action 原始值数组 | `ShortcutMenuStore.enabledActions`（`stringArray`/`set`） |

`ShortcutAction` 枚举当前为 10 种：latestChat、latestProcess、latestChatImage、latestMedia、search、favorites、browse、web、punch、location（`web` 显示名「考勤」，`punch` 显示名「打卡」；原 attendance/calendar 等已随原生考勤删除）。`shortcutType` 形如 `com.ddh.GTGo.action.<rawValue>`；`requiredTab` 把 action 映射到 files/attendance/location。默认列表为 `[.latestChat, .latestProcess, .search, .favorites]`。`apply()` 过滤依赖 Tab 被禁用的 action 后重建 `UIApplicationShortcutItem` 列表；编辑界面 `maxCount = 4`，达到上限时拒绝新增并提示。`toPendingAction()` 覆盖 latest*、search、favorites、browse；web/punch/location 返回 nil，由 `AppDelegate.handleTabShortcut` 转为 `gtgo://web|punch|location`。

`AppDelegate` 处理冷启动 `launchOptions[.shortcutItem]` 与 `performActionFor`，并注册自定义 `GTSceneDelegate` 处理场景热启动的快捷项与 `openURLContexts`；未自定义场景代理时系统不会把热启动快捷项交给 App（代码注释说明）。

### HCM 考勤相关（键前缀 `hcm.`）

| 键 | 用途 | 存储方式 |
|---|---|---|
| `hcm.ua` | 隐藏 WebView 生成的 User-Agent，`HCMWebEngine`/`HCMSession` 写入，`HCMClient` 读取 | `UserDefaults.standard.string/set` |
| `hcm.mobile` | 手机号，登录成功后持久化，启动时恢复 | `string/set` |
| `hcm.loginMode` | 登录模式（`password`/`sms`），`HCMSession` 读写 | `string/set` |
| `hcm.hostMode` | 服务端选择 `auto`/`wx`/`railway`，`AttendanceSettingsView` 写入并调用 `HCMClient.setHostMode` | `@AppStorage` + `UserDefaults` |
| `hcm.activeHost` | auto 模式下最后一次可用域名（`wx`/`railway`） | `string/set` |
| `hcm.devMode` | 开发者模式开关：当前仅在 `HCMClient.log()` 读取（false 时跳过日志），Swift 源码中未发现写入路径 | `bool(forKey:)` |

`hcm.hostMode` 为共享键：`AttendanceSettingsView` 的 Picker 与 `HCMClient.hostMode`/`failoverHost()`/`setHostMode` 读写同一键；`HCMSession` 在切换时写 `hcm.ua`。设置页「考勤设置」还提供「清除网页数据」，通过 `WKWebsiteDataStore.default().removeData(ofTypes: .allWebsiteDataTypes, modifiedSince: .distantPast)` 清除 Cookie 与缓存。

### 文件浏览、访问与位置

- 文件浏览（BrowserView 专用）：`gt.sortKey` 默认 `date`、`gt.sortAscending` 默认 `false`、`gt.gridMode` 默认 `false`
- 沙箱通道：`sandbox.accessRoute`（`auto` / `worseQuery` / `hotdog`），`AccessSetupView` 的 `@AppStorage` 与 `SandboxEscape.m`、`HotdogSupport.routeKey` 共用；`GTContainerPath` 缓存广铁通 2.0 容器路径；`WQHotdogCarrierBookmark.v1` 保存 hotd0g carrier bookmark，`WQHotdogKeepExtensions` 为调试用保留扩展开关
- 账户范围：`GTAccountScope`（`AppModel.accountScopeKey`），`nil` 表示全部账户，变更时写入或移除
- 位置模块（前缀 `fakeLocation.`）：`joystickSpeed`、`cellularCycle`、`routeTransmit`、`cellularMode`、`cellularOnboarded`、`lastCoordinate`、`lastName`、`favorites`；数值键读取时以 `> 0` 判断有效存档，否则回退代码内默认值（0.2 / 30 / 10）；另有 `inputCoordinateSystemWgs84` 控制坐标输入是否按 WGS-84
- HCM Cookie：`HCMClient` 使用 `HTTPCookieStorage.shared`，并从 Application Support 下的 `hcm_cookies.json` 恢复；`adopt`/`clearCookies`/请求后调用 `persistCookies()` 原子写回

### 权限浮层

`PermissionSheetView` 读取 `CLLocationManager.authorizationStatus` 展示定位授权状态（始终/使用中/已拒绝/受限/未请求）；未决定时调用 `requestWhenInUseAuthorization`，否则经 `PermissionSettingsRouter.open()` 跳转系统设置；本地网络权限不直接检测，说明为「连接 LocalDevVPN 与设备配对时由系统询问」。LiveContainer 下会提示权限记在宿主名下并复制 `LiveContainer` 供搜索。

### 软重启

`AppRouter.relaunchToken` 为整数计数，`relaunch()` 自增。RootView 以 `.id(router.relaunchToken)` 重建整个 Tab 树，并在变化时重置 `selectedTab = TabFeatureFlags.firstEnabledTag`、清空 `router.path`、重新 `ShortcutMenuStore.apply()`。代码注释说明这是软重启：不杀进程，因而在 LiveContainer 内可用（`exit(0)` 会杀掉宿主）。

## DEBUG 环境变量

仅在 `#if DEBUG` 下通过 `ProcessInfo.processInfo.environment` 读取，Release 构建中不生效：

| 变量 | 用途 | 使用位置 |
|---|---|---|
| `GT_DEMO_ROOT` | 覆盖容器根路径指向本地 Demo 目录，未设置时回退 `DemoContainer` Bundle 资源 | `AppModel` |
| `GT_DEMO_SCREEN` | 启动后跳转：`browser`/`search`/`favorites`/`attachments`/`gallery`/`storage`/`accounts`/`settings`/`access`/`info`/`latestChat`/`latestChatImage`/`attendance`/`hcmWeb`（考勤 Tab）/`blinkLocation`（位置 Tab） | `GTGoApp.applyDebugRouteIfNeeded()` |
| `GT_DEMO_QUERY` | 预填充搜索关键词 | `SearchView` |
| `GT_SHORTCUT_MENU` | 启动后自动打开快捷菜单设置页 | `SettingsDashboardView` |
| `GT_SHOW_PERMISSIONS` | 启动后自动弹出权限浮层 | `SettingsDashboardView` |

## 硬编码常量

- **HCM 双域名**：`HCMClient.hosts` 为字典，`wx` → `https://wxd209e8d8d56cf2bf.hcmcloud.cn`，`railway` → `https://hcm.gzrailway.com.cn`；`failoverHost()` 只在 auto 模式下切换
- **主题色板**：`Theme.swift` 中的静态颜色常量（accent、deepBlue、teal、indigo、amber、green、red、brown、purple）
- **更新源**：raw appcast 地址与 4 个 gh-proxy 前缀硬编码在 `AppUpdateService`；IPA 命名示例 `GTGo-beta-3.0-76.ipa`（`scripts/build_unsigned_ipa.sh` 通过 `xcodebuild -showBuildSettings` 读取 MARKETING_VERSION/CURRENT_PROJECT_VERSION）

## 架构特点与约束

- 无集中式配置管理类或配置加载层：各模块自行读取所需 UserDefaults 键；Tab 开关/顺序与快捷菜单是唯一带有独立枚举与存储封装的配置域
- Tab 装配由 `TabFeatureFlags.enabledOrderedTabs` 驱动，设置 Tab（tag 4）始终渲染；`.settings` 路由目标为 `FileSettingsView`，`router.showSettings` 属性仍存在但 RootView 不再以其呈现 sheet
- 开关与排序的生效依赖重启：界面 footer 与确认弹窗文案（「标签栏会按新的功能开关与顺序重建」）说明该约定，实现为 `gt.pendingRestart` 横幅 + `relaunchToken` 软重启，代码中无自动强制重启
- 功能开关同时约束快捷项可用性（`requiredTab` + `isDisabledByFeatureFlag()`），关闭的功能不会出现在 `apply()` 生成的快捷项中
- 深链 `gtgo://attendance` 与 `gtgo://web` 均切到考勤 Tab（不再有独立人资 Tab）；`gtgo://punch` 切到考勤 Tab 后延迟 0.3s 发 `.hcmOpenPunchSheet`；`blink://` 与 `gtgo://location|cellular` 切到位置 Tab
- `onOpenURL` 与 `GTSceneDelegate.scene(openURLContexts:)` 双通道统一走 `AppRouter.handleExternalURL`，1.5 秒内同 URL 去重（代码注释明确该去重策略）
- 会话凭据不写入 Keychain：登录密码经 Security framework 的 RSA 公钥加密传输，HCM cookies 落盘为 JSON
- DESIGN.md 第 8 节的版本号/构建号规则与第 9 节检查清单为文档约束；代码中未做版本号自动校验（AppUpdateService 仅读取 Info.plist 值用于与 appcast 比较）