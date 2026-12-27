# 第三方组件声明

## idevice（MIT）
位置模拟（DVT/RemotePairing）使用预编译 Rust 静态库 `Vendor/idevice`。
上游：https://github.com/jkcoxson/idevice （固定提交见 `Vendor/idevice/SOURCE.md`），MIT。
另含 Aurora Location / Locus 的 MIT 代码（见 `Vendor/idevice/LICENSE.idevice.txt` 与 `LICENSES.txt`）。

## Blink（MIT）
「位置」Tab 移植自 Blink（闪现）/ FakeLocation：
- 上游：https://github.com/DavidDengHui/FakeLocation （MIT）

## hotd0g / WQ Files（GPL-3.0-or-later）
沙箱访问通道 hotd0g 移植自 WQ Files 的 hotd0g 实现：
- WQ Files：https://github.com/kolbicz/WQFiles （GPL-3.0-or-later）
- hotd0g 原始 PoC：Simon Münch (lostfnm)，https://github.com/lostfnm/hotd0g （GPL-3.0-or-later）
- 相关文件：`GTGo/Sandbox/Hotdog.h`、`GTGo/Sandbox/SandboxEscape.h`、`GTGo/Sandbox/SandboxEscape.m`、`GTGo/Sandbox/Hotdog.m`、`GTGo/Sandbox/HotdogShim.h`；本机应用名称/容器映射来自同项目的 `WQLaunchServices.h/.m`（经 `WQCompat.h/.m` 适配 GTGo 的 hotd0g 通道），容器标签/应用名称与应用图标解析移植自同项目的 `WQAccess.m` / `WQUI.m`（`GTGo/Sandbox/WQContainerLabels.h/.m`），目录测量与清理工具 `GTSandboxFileTools.h/.m` 亦参考其 getattrlistbulk 测量实现
- 该组件以 GPL-3.0-or-later 分发；GTGo 源码公开发布于 https://github.com/DavidDengHui/GTGo
  （含上述修改后的同源文件），满足 GPL 对源码可获得性的要求。完整 GPL-3.0 文本见
  https://www.gnu.org/licenses/gpl-3.0.txt

原先的 worse_query 沙箱通道（forcequitOS/worse_query，GPL-3.0-or-later）已于 v4.4.0 完整移除。

## LiveContainer / litehook（AGPL-3.0-or-later / MIT）
子应用运行时（全屏 guest 加载、TweakLoader 注入、LiveProcess 多窗口扩展与多窗口悬浮宿主）参考并移植自 LiveContainer：
- LiveContainer：https://github.com/LiveContainer/LiveContainer （AGPL-3.0-or-later，许可证见 `GuestRuntime/LICENSE-LiveContainer.txt`）
- litehook：https://github.com/LiveContainer/litehook （MIT，许可证见 `GuestRuntime/LICENSE-litehook.txt`）
- 相关文件：`GuestRuntime/Core/LiveContainer/`、`GuestRuntime/Core/litehook/`、`GuestRuntime/Core/codesign/`、`GuestRuntime/Core/LiveContainer/MultitaskSupport/`、`GuestRuntime/TweakLoader/`、`GuestRuntime/LiveProcess/` 及 GTGo 桥接文件 `GuestRuntime/Core/GTGuestRuntime.*`、`GTGuestWindowManager.*`。
- 移植修改包括：GTGo 宿主入口与重启逻辑、子应用存放路径（Application Support/SubApps/Documents）、GTGo 自建 Apple ID 证书签名（Python 侧 PKCS#12 身份改用系统 `SecPKCS12Import`）、去除外部 LiveContainer App/SideStore 依赖、精简多窗口 UI（浮窗拖动/缩放/最大化/切换全屏）与 App 内深链/快捷指令。
- 该组件以 AGPL-3.0-or-later 分发；GTGo 源码公开发布于 https://github.com/DavidDengHui/GTGo（含修改后的同源文件），完整许可证文本见 `GuestRuntime/LICENSE-LiveContainer.txt` 与 https://www.gnu.org/licenses/agpl-3.0.txt


## SideSign / AnisetteKit / CodeSignKit / GSACryptoKit / libdeflate
侧载签名与 Apple 认证使用本地 vendored 的 SideStore SideSign 及其依赖，固定提交与本地补丁见 `Vendor/SideSignPackages/SOURCE.md`：
- AnisetteKit：https://github.com/mahee96/AnisetteKit （AGPL-3.0-or-later，许可证见 `Vendor/SideSignPackages/AnisetteKit/LICENSE`）；本地补丁修复 Android ADI 本机 provisioning 平台声明、gsd→gsa 路由、独立短连接、错误响应摘要，并为 Anisette/Provisioning 请求增加带退避的重试与本机 ODA 下载进度回调。
- SideSign：https://github.com/SideStore/SideSign ；CodeSignKit / GSACryptoKit：https://github.com/mahee96 ；libdeflate：https://github.com/SideStore/libdeflate （各自许可证保留在对应目录）。
- GTGo 源码公开发布于 https://github.com/DavidDengHui/GTGo ，含对上述组件的本地修改，满足 AGPL/GPL 源码可获得性要求。
