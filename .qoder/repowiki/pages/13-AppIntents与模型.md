# App Intents 与快捷指令

> 文件: `GTGo/Intents/GTIntents.swift`

## 概述

通过 App Intents (iOS 16+) 提供 Siri 和快捷指令集成，同时支持桌面长按快捷项 (UIApplicationShortcutItem) 和 gtgo:// URL Scheme。

## App Intents

### LatestChatFileIntent
```
标题: 最新聊天文件
操作: 定位并分享广铁通中最新的聊天文件
```

### LatestProcessFileIntent
```
标题: 最新流程附件
操作: 定位并分享广铁通中最新的流程/邮件附件
```

### PreviewLatestMediaIntent
```
标题: 查看最新图片媒体
操作: 在整个相册（图片与视频）中定位最新媒体并预览
```

### BrowseDirectoryIntent
```
标题: 浏览文件
操作: 打开广铁通文件浏览器
参数: direcotry (可选, 起始目录)
```

### SearchFilesIntent
```
标题: 搜索文件
操作: 在广铁通中搜索文件
参数: keyword (搜索关键词)
```

### FavoritesIntent
```
标题: 我的收藏
操作: 打开收藏文件列表
```

### SelfFieldworkIntent
```
标题: 自助外勤
操作: 用预选地址/经纬度/地点名称（搜索第一结果，二选一）开始模拟位置，成功后深链跳转广铁通控制台
```

### StartLocationSimulationIntent
```
标题: 位置模拟（经纬度）
参数: latitude, longitude, name(可选)
操作: 打开 App 并立即开始位置模拟
```

### Sideload / SubApp Intents（6.x）
```
「续签侧载应用」：可选指定应用 ID（bundleId），调用 AppRouter.enqueue(.renewSideload(bundleID:))
「打开子应用列表」：进入子应用列表（gtgo://subapps）
「启动子应用」：参数 Bundle ID 与启动方式（显示为「独占模式 / 窗口模式」），调用 requestSubAppLaunch(bundleID:mode:)
```
另有「打开子应用列表」「启动子应用」「一键续签」等主屏快捷目标，目标可在设置→侧载设置中选择。App Intents 需 iOS 16+ 才可注册；iOS 15 仅支持深链/应用内入口。

## UIApplicationShortcutItem (桌面长按)

快捷项由设置中的「快捷菜单」自定义（`ShortcutMenuStore`，`gt.shortcutMenu`），默认包含 最新聊天文件 / 最新流程附件 / 最新图片媒体 / 位置模拟；排序与删除在设置页完成，与功能 Tab 开关联动。

## URL Scheme

```
gtgo://latestChat      → 文件 Tab, shareLatestChat
gtgo://latestProcess   → 文件 Tab, shareLatestProcess
gtgo://search          → 文件 Tab, router.path = [.search]
gtgo://favorites       → 文件 Tab, router.path = [.favorites]
gtgo://browse          → 文件 Tab, openBrowse()
gtgo://attendance|web  → 人资 Tab
gtgo://location|cellular → 位置 Tab
gtgo://selffieldwork → 自助外勤
gtgo://sideload        → 侧载 Tab
gtgo://renew[?bundleId=<Bundle ID>] → 续签侧载应用（可选指定应用）
gtgo://subapps         → 子应用列表
gtgo://subapp?bundle-id=<Bundle ID>&mode=fullscreen|window → 启动指定子应用
gtgo://shared          → 处理系统分享收件箱（回到前台弹确认框）
gtgo://settings|access|storage|gallery|accounts|info → 对应页面
```

## Payloads.swift

```swift
struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ChatSelectionPayload: Identifiable {
    let id = UUID()
    let folder: URL
    let files: [FileEntry]
}

struct InfoPayload: Identifiable {
    let id = UUID()
    let info: FileInfo
}

struct PreviewImagePayload: Identifiable {
    let id = UUID()
    let url: URL
    let entry: FileEntry
}

struct AlertPayload: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?
    let onCancel: (() -> Void)?   // 分享导入确认取消时调用 discardPending
}
```

分享收件箱相关模型（`Features/Sideload/SharedInbox.swift`）：`SharedInboxPreparation(message:count:)` 为只读准备结果；`SharedInboxOutcome(messages:requestedInstallChoice:)` 为确认后的结果；`SharedInboxStore.PendingKind` 区分 `.ipa/.pairing/.source/.sharedFile`，每项提供 `actionDescription` 用于确认框逐条列出操作；新增 `SharedSubAppTarget(bundleIdentifier:name:iconFileName:)` 描述同步到 App Group 的分享接收子应用，`SharedPendingShareTarget(targetBundleID:targetName:createdAt:)` 描述扩展选择的接收目标（`ShareTargets/pending.json`，5 分钟过期）。

侧载相关模型（`Features/Sideload/SideloadModels.swift`）：`SideloadCertificateInfo`（id/fileName/commonName/teamIdentifier/serialNumber/expiryDate/isImported，`isActive(for:)`）、`SideloadAccount`、`SideloadedIPA`、`SideloadSource`、`InstalledDeviceApp`（channel/signerIdentity/ownerAppleID/isLeftoverData）、`InstalledAppChannel`、`SideloadAnisetteMode`/`Configuration`。子应用模型（`Features/SubApps/SubAppModels.swift`）：`SubAppRecord`、`SubAppLaunchMode`、`SubAppLaunchRequest`、`SubAppInstallChoiceRequest`。

## 数据模型

### FileEntry

```swift
struct FileEntry: Identifiable, Hashable {
    let id: String
    let url: URL
    let name: String
    let pathExtension: String
    let isDirectory: Bool
    let fileSize: Int64?
    let createdAt: Date?
    let modifiedAt: Date?
}
```

### GTError

```swift
enum GTError: LocalizedError {
    case noImage
    case chatFolderMissing
    case emptyChatFolder(String)
    case noProcessFile
    // ...
}
```

### Formatters

```swift
enum Format {
    static func bytes(_ size: Int64) -> String      // "1.2 MB"
    static func relativePath(_ url: URL, from base: URL) -> String
    static func date(_ date: Date) -> String
    static func dateTime(_ date: Date) -> String
}
```