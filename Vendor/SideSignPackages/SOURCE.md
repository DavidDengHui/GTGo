# SideSign vendored packages

6.0 测试分支的「侧载」功能使用 SideStore 的 SideSign 及其依赖。源码按上游 commit 保存在本目录，以便离线/固定构建：

| 本地目录 | 上游 | Commit |
|---|---|---|
| `SideSign` | https://github.com/SideStore/SideSign | `752d1ef602aa792a432ffa1e71646dc1ecf7363c` |
| `CodeSignKit` | https://github.com/mahee96/CodeSignKit | `d0c67710fda9a2646b9e829cb2cf443892728371` |
| `GSACryptoKit` | https://github.com/mahee96/GSACryptoKit | `eae2590eaf17fe98ce9c76b3ec2bd42b780eb123` |
| `AnisetteKit` | https://github.com/mahee96/AnisetteKit | `db8b41022697b6c19be8a5f01a1ce834145a2a26` |
| `libdeflate` | https://github.com/SideStore/libdeflate | `da6c7dae03b78dc71af973664575e4209786fbfe` |

`swift-crypto` 4.3.1 与 `swift-asn1` 1.6.0 由 SwiftPM 以源码包解析，锁定于 `GTGo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`。

本地构建配置改动：

- `SideSign/Package.swift` 将上述依赖改为本地路径；
- `CodeSignKit` 与 `GSACryptoKit` 移除仅测试目标使用的 OpenSSL 二进制包，主目标不使用 OpenSSL；
- `AnisetteKit` 的 Unicorn 二进制目标改为本地 `Unicorn.xcframework`；
- `Unicorn.xcframework` 仅保留 iOS 设备与 iOS 模拟器切片（上游 2.1.4-xcf-a53ddc9，下载后使用 xcodebuild 重新封装）。

本地功能补丁（6.13.0-beta.198，本机 ODA 登录修复）：

- `AnisetteKit/Sources/Constants.swift`：新增 `localODAClientInfo` / `localODAUserAgent`（Android Apple Music ADI 平台声明）；保留默认 Mac OS X 客户端标识用于远程及登录阶段。
- `AnisetteKit/Sources/AnisetteClient.swift`：provisioning 的 Android URL bag 返回 `gsd.apple.com` 时统一改走 `gsa.apple.com`；Anisette HTTP 请求改用独立 ephemeral URLSession 短连接；HTTP 非 200 错误附带 Apple 响应体摘要便于诊断。
- `SideSign/Sources/Constants.swift` 与 `Anisette/AnisetteDataManager.swift`：本机 ODA/remoteODA（Android ADI 库）在 provisioning 阶段使用 Android 平台声明，取得 adi.pb 后最终返回给登录流程的请求头切回调用方自定义或默认 Mac 平台声明。原因是 Apple 校验 provisioning 平台与 ADI 库来源一致（否则 PTM/TK HTTP 401/-29003），而 GSA 拒绝 Android 声明（HTTP 503）。
- 本地测试已验证：本机 provisioning PTM/TK HTTP 200 并生成 `adi.pb`，GSA 正常返回凭据校验错误码 `-20970`；真机完整 Apple ID 登录仍需验收。

本地功能补丁（6.13.1-beta.199，Anisette 登录稳定性修复）：

- `AnisetteKit/Sources/AnisetteClient.swift`：远程/本机 Anisette HTTP 请求改为 4 次尝试并带 700/1500/2500ms 退避，每次使用独立 ephemeral URLSession（30s/60s 超时、无 cookie），仅对 408/5xx 与可恢复网络错误重试，响应体摘要保留以便诊断。
- `SideSign/Sources/Anisette/RemoteAnisetteDataProvider.swift`：v3 `/v3/get_headers` 与应用 v1 回退 GET 共用带重试的请求器；`GetHeadersError` 直接上报，其余异常回退 v1；`/v3/provisioning_session` WebSocket 增加 3 次连接重试（600/1500ms）并仅对传输错误重试。
- `SideSign/Sources/Anisette/AnisetteDataManager.swift`：本机 ODA 组件下载与 metadata/config/package 获取增加重试；`downloadAndCacheLibs` / `setupFromRemote` 增加进度回调，供登录页实时显示组件检查/获取/下载/解压/校验状态。
- `SideSign/Sources/SideSign.swift`：导出 `AnisetteProvisioningError` 类型别名，供 App 判断 Anisette 线路错误并轮换线路重试。

本地功能补丁（6.14.0-beta.201，Apple ID 登录与 2FA 对齐 siboot）：

- `SideSign/Sources/Constants.swift`、`SideSignHeaders.swift`：GrandSlam 增加 `clientAppName`（`GTGo`）与 `xcodeVersion`（`14.2 (14C18)`）。
- `SideSign/Sources/DeveloperPortal/Authentication.swift`：SRP `init` / `complete` 请求携带 `X-Apple-Client-App-Name`（2026-12-25 起 Apple 对缺少应用名声明的登录直接返回 -20970）、`X-Apple-App-Info`、`X-Xcode-Version`，其余请求不带应用名；完整登录后调用 `GET https://gsa.apple.com/auth` 查询受信任号码（含 `pushMode=voice` 仅语音）与 `noTrustedDevices`，再由用户手动选择验证码方式；受信任设备请求按 `text/x-xml-plist` 发送并容忍 403（验证码可能已推送）；手机验证码改为 `PUT /auth/verify/phone` 与 `POST /auth/verify/phone/securitycode` JSON（对齐 siboot），处理 412 号码纠正重试与 -22979/-22981 已发送场景；手机验证码验证成功不再强制要求 `X-Apple-PE-Token`。
- `SideSign/Sources/DeveloperPortal/DeveloperPortalAPI.swift`、`SideSign/CLI/CommandHandler.swift`：`TrustedPhoneNumber` 增加 `callsOnly`；`TwoFactorRequest.selectDeliveryMethod` 增加 `canUseTrustedDevice`。

本地功能补丁（6.33.0-beta.259，独立应用 App Group 权限保留）：

- `SideSign/Sources/CodeSigning/CodeSignerAPI.swift`：`AppBundleSigner.prepare` 在按应用 entitlements 过滤描述文件权限时保留 `com.apple.security.application-groups`，即使应用二进制未声明该键，也将描述文件中已分配的 App Group 写入最终签名 entitlements；用于 LiveContainer+SideStore 等依赖共享 App Group 容器的独立应用。

本地功能补丁（6.34.0-beta.260，后台驻留内存能力）：

- `SideSign/Sources/CodeSigning/CodeSignerAPI.swift`：`AppBundleSigner.prepare` 同样保留描述文件中的 `com.apple.developer.kernel.increased-memory-limit` 与 `com.apple.developer.kernel.extended-virtual-addressing`（即使应用二进制未声明），使 GT Go、GTLiveProcess 与独立重签应用都能获得更大的内存上限，降低锁屏后被 jetsam 回收的概率。

各包原始许可证/授权文件保留在各目录内。SideSign 负责 Apple Developer Portal 认证、证书/描述文件与 IPA 重签名；GTGo 只负责 UI、持久化、续签调度与基于本地回环的设备安装/卸载。
