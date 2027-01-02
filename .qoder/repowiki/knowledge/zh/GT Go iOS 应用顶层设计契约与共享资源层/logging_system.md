## 概述

本仓库**不使用任何统一的日志框架**（无 `os_log`、无 SwiftyBeaver/CocoaLumberjack 等第三方库，Swift 代码中零 `print()` 调用）。日志功能由三个完全独立、目的各异的通道组成，均为专项诊断用途，面向侧载（TrollStore/越狱）场景下难以获取系统日志的痛点。

---

## 三个日志通道

### 1. 沙箱逃逸诊断日志（SandboxEscape `GTLog`）

- **实现位置**：`GTGo/Sandbox/SandboxEscape.m`（Objective-C）
- **机制**：C 函数 `GTLog(NSString *format, ...)` 将消息同时写入 `NSLog`（带 `[gtgo]` 标签）和一个内存环形缓冲区（`NSMutableString`，上限约 96 KB，超出时从头部截断）。
- **暴露接口**：`SandboxEscape` 类的 `logText` 只读属性返回缓冲区副本。
- **查看入口**：`AccessSetupView` 的「诊断日志」Section，通过 `SandboxEscape.shared().logText` 拉取并展示等宽字体文本，支持文本选择和复制到剪贴板。

### 2. HCM 考勤接口调用日志（API Log）

- **实现位置**：`GTGo/Services/HCM/HCMClient.swift` 的 `log(action:status:text:)` 私有方法
- **机制**：以追加模式写入 `Documents/api_log.txt` 文件。每条日志格式为 `日期 action -> HTTP状态码 响应摘要（截断160字符，换行替换为空格）`。
- **开关控制**：由 `UserDefaults.standard.bool(forKey: \"hcm.devMode\")` 守卫。该开关通过 `HCMSettingsView`（考勤设置页面）的「考勤接口诊断」Toggle 控制，默认关闭。
- **调用点**：`HCMClient` 中两处 API 调用方法——一个通用加密 API 调用（通过隐藏 WebView 引擎）和一个原生 URLSession GET 请求——在每次请求完成后调用 `log(action:status:text:)`。
- **查看入口**：`HCMSettingsView` → `ApiLogView`，以等宽字体展示日志全文，支持分享（`ShareSheet`）和清空。

### 3. 崩溃日志（Crash Report）

- **实现位置**：`GTGo/Support/CrashReporter.swift`
- **机制**：安装两类处理器：
  - `NSSetUncaughtExceptionHandler` 捕获未处理的 ObjC 异常
  - `signal()` 捕获 `SIGABRT`、`SIGSEGV`、`SIGBUS`、`SIGILL`、`SIGFPE`、`SIGTRAP` 信号
- **存储**：写入 `Documents/last_crash.txt`。异常信息包含名称、原因和调用栈符号；信号信息通过 `backtrace_symbols_fd` 写入原始回溯。
- **查看入口**：`HCMSettingsView` → `CrashLogView`，支持分享和清除。

---

## 架构特征

| 维度 | 现状 |
|------|------|
| 日志框架 | 无统一框架 |
| 日志级别 | 无分级机制 |
| 结构化字段 | 无（纯文本行） |
| 输出目标 | 内存缓冲区 + 文件系统（Documents 目录） |
| 持久化 | `api_log.txt` 和 `last_crash.txt` 持久化到文件；沙箱日志仅内存驻留 |
| 生产/调试开关 | 仅 HCM API 日志有 UserDefaults 开关，默认关闭 |

## 关键文件

- `GTGo/Sandbox/SandboxEscape.m` — 沙箱诊断日志的底层实现（`GTLog`、内存环形缓冲）
- `GTGo/Sandbox/SandboxEscape.h` — 暴露 `logText` 属性给 Swift 层
- `GTGo/Support/CrashReporter.swift` — 崩溃信号/异常捕获与文件写入
- `GTGo/Services/HCM/HCMClient.swift` — HCM API 日志的记录逻辑与 `hcm.devMode` 守卫
- `GTGo/Features/Attendance/HCMSettingsView.swift` — 考勤设置（含诊断开关和日志入口）
- `GTGo/Features/Settings/ApiLogView.swift` — HCM 接口日志查看界面
- `GTGo/Features/Settings/CrashLogView.swift` — 崩溃日志查看界面
- `GTGo/Features/Access/AccessSetupView.swift` — 沙箱诊断日志展示界面