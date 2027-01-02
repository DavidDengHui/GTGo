## 1. 总体方式

仓库没有使用 CocoaPods、Carthage、Go modules 或 npm：根目录无 `Package.swift` / `Package.resolved` / `Podfile` / `Cartfile` / `go.mod` / `package.json` / `*.podspec`，`GTGo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/configuration` 仍为空目录。第三方依赖由三条并存路径构成：

1. **本地 SwiftPM 源码包（vendored SwiftPM packages）**：6.0 新增 `Vendor/SideSignPackages/`，按上游 commit 检入 SideSign、CodeSignKit、GSACryptoKit、AnisetteKit、libdeflate 源码，经 `GTGo.xcodeproj` 的 `XCLocalSwiftPackageReference`（`relativePath = Vendor/SideSignPackages/SideSign`）接入主 target，产品 `SideSign` 进入 `PBXFrameworksBuildPhase`（`XCSwiftPackageProductDependency`）。
2. **预编译二进制 vendoring**：`Vendor/idevice/` 中的 `idevice`（上游 Rust 项目，编译为 arm64 iOS 静态库 `libidevice_ffi.a`，经 C ABI + `module.modulemap` 暴露给 Swift）。
3. **源码级移植（vendored source port）**：`GTGo/Sandbox/Hotdog.{h,m}`、`HotdogShim.h`（hotd0g，移植自 WQ Files，GPL-3.0-or-later）以 ObjC 源码形式位于应用 target 内；`GTGo/Features/Location/` 的位置 Tab 为 Blink（MIT）移植。

Apple 系统框架通过 Swift `import` 自动链接，主 target 的 `PBXFrameworksBuildPhase` 的 `files` 列表中唯一的显式条目是 SideSign；未显式登记其他框架依赖。应用代码通过 `import SideSign` 使用侧载签名（`SideloadModels.swift`、`SideloadManager.swift`、`SideloadSigningService.swift`）。

## 2. Vendor/idevice：来源固定与版本策略

`Vendor/idevice/SOURCE.md` 把依赖来源、构建输入与产物哈希记录在一起：

- 上游：`https://github.com/jkcoxson/idevice.git`，提交固定为 `e98264c4194e6980173c576ac79a58adce95492b`。
- 补丁：`aurora-ios.patch`（C ABI 本地改动，范围包括可取消的配对接受、PIN/Bonjour/中继回调、配对文件序列化、受限的远程配对隧道与 RSD/DVT 位置操作、DVT set/clear 不等回复、借用式所有权、移除配对密钥日志；6.0 新增 iOS 上 VPN-free 本地回环传输（lo0 IPv4-mapped IPv6，源自 Wi-Fi/个人热点接口）与供侧载使用的 AFC/installation_proxy/misagent 服务）。
- 解析锁定：`Cargo.lock`（version = 4，含 crates.io registry checksum；头部记录的 Cargo.lock SHA-256 为 `735ead5f…f1131`，三次重建均未变）。
- 许可：上游 MIT 保留在 `LICENSE.idevice.txt`；`LICENSES.txt` 给出按目标与特性集选出的包清单（含 `cbindgen` 的 MPL-2.0 等非 MIT 条目）及原始许可/声明正文。
- 产物：`idevice.h`、`libidevice_ffi.a`、`module.modulemap` 均记录 SHA-256；记录中包含 2026-09-09、2026-09-17（新增同步 tunnel 阶段回调 ABI）与 2026-12-24（Xcode 27.3 / iPhoneOS 27.3 SDK，加入 AFC/installation_proxy/misagent 服务与本地回环传输）三次重建哈希。

2026-12-24 重建后补丁哈希为 `e6339b59…8849`，`libidevice_ffi.a` 哈希为 `962ffc28…7768`；`idevice.h`（`6c42d428…506d`）与 `module.modulemap`（`d98e2579…a300`）哈希与上次一致，即 C ABI 与头文件未变。

SOURCE.md 明确表述「源提交、锁文件和补丁是事实来源（source of truth），检入的头文件与静态库是由该组合产生的构建产物」；版本管理以「提交 + Cargo.lock + patch」为锚点，而非以二进制内容本身。

## 3. 构建目标与重建流程

SOURCE.md 记录的构建规格：`target: aarch64-apple-ios`、`profile: release`、`minimum deployment target: iOS 17.0`、`default features: disabled`、`features: ring,remote_pairing,tunnel_tcp_stack,dvt,location_simulation`；并说明 Aurora Location 自身为 iOS 18.0 部署目标，库的更低下限与该应用目标兼容。

重建流程（记录中的入口为 `scripts/build-idevice.sh`）包括：在忽略目录 `Vendor/idevice/.build/source` 检出具名提交、恢复固定锁文件、应用补丁、以 `--locked` 构建、校验期望 C 符号，并「成对替换」`libidevice_ffi.a` 与 `idevice.h`；同时重映射 Rust/C 源路径，使归档不泄露构建者本地用户/临时目录。`libidevice_ffi.a` 只包含 arm64 iOS 切片；记录中未承诺 Rust 归档可逐字节复现，而是以源/锁/补丁哈希确立可复现输入。SOURCE.md 还记录验证项（host `cargo check --offline --locked`、取消前单测、arm64 release 构建、`lipo`、`nm` 符号、clang 链接冒烟测试、真机签名安装启动），并注明实机远程配对与 DVT set/clear 仍属设备验收项。

## 4. Xcode 侧集成约定

`GTGo.xcodeproj/project.pbxproj` 的主 target（Debug/Release 两套配置）通过构建设置接入 vendored idevice 库：

- `HEADER_SEARCH_PATHS = $(PROJECT_DIR)/Vendor/idevice`
- `LIBRARY_SEARCH_PATHS[sdk=iphoneos*] = $(PROJECT_DIR)/Vendor/idevice`
- `OTHER_LDFLAGS[sdk=iphoneos*] = -lidevice_ffi -lc++ -lz -liconv -lresolv`
- `SWIFT_INCLUDE_PATHS = $(PROJECT_DIR)/Vendor/idevice`

链接与搜索路径均以 `sdk=iphoneos*` 条件限定，即真实设备构建链接该静态库；模拟器配置未声明对应库路径。`Vendor/idevice/module.modulemap` 将头文件声明为系统模块：`module idevice [system] { header "idevice.h" export * }`，Swift 代码直接 `import idevice`。

同一 target 的 `packageReferences` 只包含一条本地包引用 `XCLocalSwiftPackageReference "Vendor/SideSignPackages/SideSign"`，产品 `SideSign` 通过 `XCSwiftPackageProductDependency` 链接。

工程使用 `PBXFileSystemSynchronizedRootGroup`（`path = GTGo`）并通过 target 的 `fileSystemSynchronizedGroups` 挂载，因此新增的 Swift/ObjC 源文件随目录自动纳入编译，不需要显式 `PBXBuildFile`/文件条目；`Vendor/idevice` 与 `Vendor/SideSignPackages` 位于同步组之外，分别只经构建设置与本地包引用接入。`SWIFT_OBJC_BRIDGING_HEADER` 指向 `GTGo/Sandbox/GTGo-Bridging-Header.h`，该桥接头 `#import "SandboxEscape.h"` 与 `#import "Hotdog.h"`，使 ObjC 移植的 `wq_hotdog_*` 接口与沙箱逃逸接口对 Swift 可见。

当前工程版本为 `MARKETING_VERSION = "6.0.0-beta.173"`、`CURRENT_PROJECT_VERSION = 173`，`IPHONEOS_DEPLOYMENT_TARGET = 15.0`；`Config/Info.plist` 的 `CFBundleShortVersionString` / `CFBundleVersion` 引用这两个变量，并新增 `UIBackgroundModes`（`fetch`）与 `BGTaskSchedulerPermittedIdentifiers` 供续签后台任务使用。`scripts/build_unsigned_ipa.sh` 从构建设置读取 MARKETING_VERSION / CURRENT_PROJECT_VERSION 生成无签名 IPA。

## 5. Vendor/SideSignPackages：SwiftPM 本地 vendoring 与远程版本锁定

`Vendor/SideSignPackages/SOURCE.md` 以表格登记本地目录、上游 URL 与固定 commit：

| 本地目录 | 上游 | Commit |
|---|---|---|
| `SideSign` | `https://github.com/SideStore/SideSign` | `752d1ef602aa792a432ffa1e71646dc1ecf7363c` |
| `CodeSignKit` | `https://github.com/mahee96/CodeSignKit` | `d0c67710fda9a2646b9e829cb2cf443892728371` |
| `GSACryptoKit` | `https://github.com/mahee96/GSACryptoKit` | `eae2590eaf17fe98ce9c76b3ec2bd42b780eb123` |
| `AnisetteKit` | `https://github.com/mahee96/AnisetteKit` | `db8b41022697b6c19be8a5f01a1ce834145a2a26` |
| `libdeflate` | `https://github.com/SideStore/libdeflate` | `da6c7dae03b78dc71af973664575e4209786fbfe` |

本地改动限于构建配置（SOURCE.md 的表述）：`SideSign/Package.swift` 把上述依赖改为本地 `path` 引用（仍保留注释掉的 `../../local/...` 备选路径）；`CodeSignKit` 与 `GSACryptoKit` 不再声明 OpenSSL 二进制包（主目标不使用 OpenSSL）；`AnisetteKit` 的 Unicorn 二进制目标改为本地 `Unicorn.xcframework`（仅保留 iOS 设备与模拟器切片，上游 2.1.4-xcf-a53ddc9 重新封装）。`SideSign/Package.swift` 声明产品 `SideSign`（static）与 `SideSign-Dynamic`、可执行 `sidesign`，平台含 `.iOS(.v15)`，`swiftLanguageModes: [.v6]`。

远程 SwiftPM 依赖仅有两个：`swift-crypto` 固定 `exact: "4.3.1"`、`swift-asn1` 固定 `exact: "1.6.0"`，分别在 GTGo 工程级 `GTGo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`（也锁定了 swift-crypto `4.3.1` 与 swift-asn1 `1.6.0` 的 revision）以及 `SideSign`、`CodeSignKit`、`GSACryptoKit` 各自的 `Package.resolved` 中记录。`AnisetteKit` 无外部依赖、无 `Package.resolved`。

SOURCE.md 说明各包原始许可证/授权文件保留在各目录内；目录中可见 `CodeSignKit/LICENSE`、`GSACryptoKit/LICENSE`、`AnisetteKit/LICENSE`、`libdeflate/COPYING`，`SideSign` 目录无 LICENSE 文件但其 `README.md` 声明 GPL-3.0。SOURCE.md 界定职责：「SideSign 负责 Apple Developer Portal 认证、证书/描述文件与 IPA 重签名；GTGo 只负责 UI、持久化、续签调度与基于本地回环的设备安装/卸载」。

## 6. 源码移植依赖：hotd0g 与 Blink

**hotd0g（GPL-3.0-or-later）**：`GTGo/Sandbox/Hotdog.h`、`Hotdog.m`、`HotdogShim.h` 是从 WQ Files（`kolbicz/WQFiles`）及 Simon Münch（lostfnm）hotd0g 原始 PoC 移植的备用沙箱通道。实现经 `com.apple.siri.VoiceShortcuts.xpc` 的 `-resolveBookmarkData:`，伪造 FileProvider 标识符换取 sandbox extension token；`HotdogShim.h` 注明 `wq_log`、`WQSiriClientBundleID`、`WQSiriIDLooksLikeSignulous` 等 shim 源自 WQ Files 的 `WQAccessSafety.h`。模拟器分支将 `wq_hotdog_token` 等能力桩化为不可用。该通道由 `SandboxEscape.m` 的 `GTHotdogGrant` / `grantAccess` 包装调用。

**Blink（MIT）**：`THIRD_PARTY_NOTICES.md` 声明「位置」Tab 移植自 Blink（闪现）/ FakeLocation（`https://github.com/DavidDengHui/FakeLocation`，MIT），对应 `GTGo/Features/Location/` 下 `BlinkModel`、`BlinkTheme`、`BlinkGlass` 等命名。

**worse_query**：`THIRD_PARTY_NOTICES.md` 记录该通道（forcequitOS/worse_query，GPL-3.0-or-later）已于 v4.4.0 完整移除；`SandboxEscape.m` 首部注释说明 `worse_query` 已移除（iOS 27.3 beta 2+ 修复）。`README.md` 技术参考中仍列出 `kolbicz/WQFiles`、`lostfnm/hotd0g`、`zhosix/ldprobe`（回环思路）与 `SideStore/SideSign` 链接。

## 7. 沙箱通道的运行期依赖状态

当前 `SandboxEscape.m` 只保留 hotd0g 通道（`wq_hotdog_supports` / `wq_hotdog_token` / `wq_hotdog_has_carrier` 等），不再存在 `sandbox.accessRoute` 偏好键或 `worse_query`/`hotdog` 路由切换（`HotdogSupport.swift` 中已无路由设置接口）。`HotdogSupport` 仍提供载体状态、`setCarrier`、服务探测 `probeService`（返回 0–4 状态码）与状态文案；`HotdogCarrierPicker` 用 `UIDocumentPickerViewController` 选取 FileProvider 载体文件夹。

## 8. 依赖提供方文档化的接口契约

SOURCE.md 对 idevice 补丁暴露的 C ABI 给出调用约束：`aurora_pairable_host_accept` 的所有回调都在该函数返回前完成；回调字符串仅在回调期间借用，调用方必须复制；返回的错误与句柄需使用 `idevice.h` 中声明的对应释放函数；配对槽位为进程级单槽，并发配对会话需要未来的 session-handle ABI。`Hotdog.h` 同样声明 hotd0g 的契约：路径须为 `/private/var/...` 形式，句柄使用 `sandbox_extension_release` 释放，并用负码区分不支持、服务不可达、目标不可定位、无 token、token 无法消费等失败。上述为依赖提供方文档化的接口契约，而非本仓库代码强制校验。

## 9. 许可与声明约定

`THIRD_PARTY_NOTICES.md` 是仓库级第三方组件登记表：按组件列出上游 URL、许可证与相关文件路径——idevice（MIT，含 Aurora Location / Locus 的 MIT 代码，指向 `Vendor/idevice/SOURCE.md` 与 `LICENSES.txt`）、Blink（MIT）、hotd0g / WQ Files（GPL-3.0-or-later，列出 `Hotdog.h`、`SandboxEscape.h`、`SandboxEscape.m`、`Hotdog.m`、`HotdogShim.h`），并记录 worse_query 的移除。对 GPL 组件，该文件说明 GTGo 源码公开发布于 GitHub（含修改后的同源文件）以满足 GPL 源码可获得性，并给出 GPL-3.0 文本链接。该文件当前未列出 `Vendor/SideSignPackages` 各组件；其来源由该目录的 `SOURCE.md` 记录，许可文本分散在各包目录。仓库根目录未检入通用 `LICENSE` 文件（`LICENSE*` 仅存在于 `Vendor/idevice/` 与 SideSignPackages 各包目录）。idevice 的 Rust 依赖许可由 `Vendor/idevice/LICENSES.txt` 逐包汇总。

## 10. 仓库卫生与记录差异

- 根 `.gitignore` 新增若干知识库同步条目与 `Vendor/sangfor/`、`GTGo/Services/Tunnel/TunnelLocalDefaults.swift`、`test-reports-site/`；`Vendor/idevice/` 与 `Vendor/SideSignPackages/` 未被忽略或排除，vendored 头文件、modulemap、`Cargo.lock`、补丁、许可、`.xcframework` 与（文档所称的）静态归档随仓库存在，其中 SideSignPackages 各包自带上游 `.gitignore`。
- SOURCE.md 将 `Vendor/idevice/.build/source` 描述为「ignored」的临时检出目录，但根 `.gitignore` 未出现该路径条目，仓库中也未见 `.build` 目录。
- SOURCE.md 引用的重建入口为 `scripts/build-idevice.sh`，当前 `scripts/` 目录中只有 `build_unsigned_ipa.sh`（该打包脚本只做 `xcodebuild` + ad-hoc `codesign` + zip，不参与依赖获取）。
- `Vendor/SideSignPackages/SideSign/Package.resolved` 仍包含指向远端 Upstream 的 `anisettekit` / `codesignkit` / `gsacryptokit` / `libdeflate` 旧解析记录，而本地 `Package.swift` 已改为 `path` 引用；实际主工程锁文件只记录 `swift-asn1` 与 `swift-crypto`。
- hotd0g / Blink 没有类似 `SOURCE.md` 的独立来源与哈希记录，来源信息记录在 `THIRD_PARTY_NOTICES.md` 与文件头注释中。

## 11. 小结

该仓库的依赖管理是「无外部包管理器 + SwiftPM 本地 vendored 包 + 二进制 vendoring + 源码移植」模式：idevice 的升级路径是更新上游提交、重新求解并锁定 `Cargo.lock`、调整 `aurora-ios.patch`、以固定特性集重建静态库，再同步更新头文件、产物哈希与许可清单；SideSignPackages 的升级路径是按固定 commit 替换本地包源码、仅保留构建配置改动，并通过 `Package.resolved` 锁定 `swift-crypto` / `swift-asn1`；hotd0g / Blink 的维护体现为仓库内的源码移植文件与 `THIRD_PARTY_NOTICES.md` 中的来源/许可记录。日常构建依赖工程内已检入的 `Vendor/idevice` 产物、`-lidevice_ffi` 链接设置、本地 SwiftPM 包引用以及同步目录中的移植源码，不存在构建时下载本地源码的步骤（仅远程 `swift-crypto` / `swift-asn1` 由 SwiftPM 解析）。