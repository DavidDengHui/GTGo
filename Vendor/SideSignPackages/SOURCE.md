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

本地改动仅限构建配置：

- `SideSign/Package.swift` 将上述依赖改为本地路径；
- `CodeSignKit` 与 `GSACryptoKit` 移除仅测试目标使用的 OpenSSL 二进制包，主目标不使用 OpenSSL；
- `AnisetteKit` 的 Unicorn 二进制目标改为本地 `Unicorn.xcframework`；
- `Unicorn.xcframework` 仅保留 iOS 设备与 iOS 模拟器切片（上游 2.1.4-xcf-a53ddc9，下载后使用 xcodebuild 重新封装）。

各包原始许可证/授权文件保留在各目录内。SideSign 负责 Apple Developer Portal 认证、证书/描述文件与 IPA 重签名；GTGo 只负责 UI、持久化、续签调度与基于本地回环的设备安装/卸载。
