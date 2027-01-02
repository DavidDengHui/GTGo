# GTGo 错误处理体系

## 1. 总体方案

纯 Swift/SwiftUI 原生机制，无第三方错误框架。核心是三件事：
- 两个按业务域划分的 `LocalizedError` 枚举，`errorDescription` 直接返回中文用户文案；
- 文件业务线的错误经 `AppModel.presentError` 汇聚为单一 `AlertPayload`，由根视图统一弹窗展示；考勤（HCM）视图则各自用本地 `@State` 字符串展示错误；
- `CrashReporter` 通过 ObjC 异常处理器 + POSIX 信号处理器把致命崩溃栈写入 Documents，供设置页导出。

## 2. 错误类型定义（两个域错误枚举）

**文件域 `GTError`**（`GTGo/Support/GTError.swift`）：`enum GTError: LocalizedError`，10 个 case（`noAccess`、`resourceMissing`、`chatFolderMissing`、`emptyChatFolder(String)`、`noProcessFile`、`noImage`、`fileMissing(String)`、`renameConflict(String)`、`invalidName`、`bookmarkFailed`），带关联值携带文件名等上下文，`errorDescription` 为完整中文句子（如「文件“\(name)”已不存在。」）。

**考勤域 `HCMError`**（定义在 `GTGo/Services/HCM/HCMCrypto.swift` 末尾，被整个 `Services/HCM/` 目录共 7 个文件引用）：5 个 case——`crypto`（加解密失败）、`blocked`（站点安全校验/反爬 412）、`notLoggedIn`、`server(String)`（透传服务端 message，缺省「操作失败」）、`badResponse`（接口未开放或返回异常）。同样以中文 `errorDescription` 面向用户。

## 3. 传播与展示架构

### 文件业务线：集中式弹窗管道
- 服务层（`FileService`）在入口校验失败时 `throw GTError.xxx`（如 `resourceMissing`、`renameConflict`）。
- `AppModel`（`GTGo/App/AppModel.swift`，`@MainActor ObservableObject`）的每个用户操作用 `do/catch` 包裹 `Task.detached` 的服务调用，catch 中统一调用 `presentError(error)`；该方法取 `(error as? LocalizedError)?.errorDescription ?? error.localizedDescription`，写入 `@Published var alert: AlertPayload?`，标题固定「操作失败」。
- `AlertPayload`（`GTGo/Models/Payloads.swift`）：`Identifiable` 结构，含 title/message 及可选 `actionTitle` + `action` 闭包（支持带重试/确认动作的双按钮弹窗）。
- `RootView`（`GTGo/App/GTGoApp.swift`）在 TabView 根部挂一个 `.alert(item: $model.alert)`：有 action 时渲染 default+cancel 双按钮，否则单个「好」按钮。这是文件线所有错误弹窗的唯一展示点。
- 个别视图直接构造 `AlertPayload` 走同一管道（如 `HomeView` 的「收藏已失效」）。

### HCM 考勤线：视图本地错误状态 + 降级链
- 各视图（`HCMCalendarView`、`HCMAccountView`、`HCMModelFormView` 等）用 `@State` 错误字符串，catch 中赋 `error.localizedDescription`，先清空再加载。
- 存在显式降级链：`HCMSignInView` 签到先走 `HCMModelService.signInSubmit`（原生 API），catch 后改走 `HCMDOMService.submitPunch`（隐藏 WebView 网页透传），两层都失败才把 `localizedDescription` 展示给用户。

## 4. 重试与恢复策略（HCM 反爬场景）

- `HCMClient.call/get`（`GTGo/Services/HCM/HCMClient.swift`）：HTTP 412 视为反爬拦截，先 `syncCookies` 重试一次（`retryOnBlock` 参数在递归调用时置 `false`，实现单次重试上限）；仍 412 且 `allowRefresh` 时调用注入的 `refreshClearance` 闭包刷新反爬 clearance 后再试一次；最终失败 `throw HCMError.blocked`。
- `HCMModelService.signInSubmit`：对 4 个候选 API action 各尝试 3 次，412 时 `client.recover()` 后继续，其他失败记录截断的服务端文本为 `HCMError.server(String(text.prefix(120)))`，全部失败后 `throw last`（保留最后一个错误）。

## 5. 容错式忽略（try? 惯例）

文件系统扫描类代码大量使用 `try?` + `guard ... else { continue }` / `?? []`：`FileService` 的目录枚举、聊天缓存扫描对单个条目失败静默跳过，只在关键前置条件（Resource 目录存在等）上抛 `GTError`；`AppModel` 中聚合列表用 `(try? service.xxx) ?? []`；临时目录清理、cookie 持久化等副作用一律 `try?`。即「扫描尽力而为、入口条件才报错」的分层容错。

## 6. 崩溃兜底：CrashReporter

`GTGo/Support/CrashReporter.swift`：
- `install()` 在 `AppDelegate.didFinishLaunchingWithOptions` 中最先调用；注册 `NSSetUncaughtExceptionHandler` 与 6 个信号处理器（SIGABRT/SIGSEGV/SIGBUS/SIGILL/SIGFPE/SIGTRAP）。
- ObjC 异常：写入异常名、reason、`callStackSymbols`；信号：用 async-signal-safe 的 `open/write/backtrace_symbols_fd` 写栈，随后恢复 `SIG_DFL` 并 `raise` 让进程按默认行为终止。
- 报告落盘 `Documents/last_crash.txt`。源码注释明确说明意图：侧载/容器安装设备难以取到系统分析日志，故写入 Documents 供设置页导出。
- `CrashLogView`（`GTGo/Features/Settings/CrashLogView.swift`）读取 `CrashReporter.lastReport()` 展示，支持分享与清除；无记录时显示「暂无崩溃记录」空态。

## 7. 调试诊断（DEBUG-only）

`HCMClient` 在 `#if DEBUG` 下 `dumpFailure`（NSError domain/code/userInfo 序列化）与 `dumpRaw`（响应 JSON 落盘），配合 `ApiLogView` 供应用内查看；HCM 调用还有 `log(action:status:text:)` 记录。这些诊断代码不参与发布路径的错误展示。

## 8. 文档化约定

`DESIGN.md`（第 83 行）明确规定错误文案风格：**「错误提示只说原因与下一步，例如“收藏已失效”“删除后无法恢复。”」**——两个错误枚举的中文文案（如「无法保存文件夹授权，请重试」「登录已失效，请重新登录」）与 `presentError`/弹窗实现均符合该契约。这是仓库中唯一成文的错误处理规范。

## 9. 约束小结（有依据的规则）

- 错误文案「只说原因与下一步」——`DESIGN.md` 明文规定。
- 412 重试至多一轮——`HCMClient` 通过 `retryOnBlock: false` / `allowRefresh: false` 的递归参数在实现上强制。
- 崩溃信号处理后恢复默认处理并重新 raise——`CrashReporter.handleSignal` 实现保证不吞掉致命信号。
- 其余（LocalizedError 中文文案、AppModel 集中 catch、扫描 try? 跳过）为跨模块一致的观察到的惯例，非成文强制。