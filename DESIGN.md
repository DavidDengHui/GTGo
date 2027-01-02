# GT Go · 设计规范

本规范用于约束 GT Go 后续的界面与交互改动，保证风格统一、界面极简、性能稳定。

## 1. 核心原则

1. **极简**：一屏只保留必要信息，能删的文字不留，能合并的按钮不拆。
2. **原生优先**：优先使用系统组件（`List`、`NavigationStack`、`TabView`、`Menu`、`alert`、`confirmationDialog`、`searchable`），不做过度自绘。
3. **性能优先**：禁止全屏动态背景、大面积实时模糊叠加；滚动界面使用原生列表与懒加载。
4. **文案克制**：标题 2–6 个字，说明只保留一行；操作提示融入交互，不写大段解释。
5. **一次操作**：主操作单击直达；次级功能放进长按菜单、上下文菜单或"更多"菜单。

## 2. 导航结构

- 根容器为原生 `TabView`，系统自动提供液态玻璃样式（iOS 26+），不得自绘或改色导航栏。
- 可开关、可置顶排序的功能选项卡（文件 / 位置 / 侧载 / 人资），外加常驻设置选项卡：
  - **文件**：应用主功能，内含 `NavigationStack`。
  - **位置**：地图选点与模拟传送（idevice DVT），6.x 固定免 VPN 本机直连（lockdownd → CoreDeviceProxy → RSD）。
  - **侧载**：多 Apple ID 登录与切换、IPA 书库、AltStore 格式软件源、重签名安装、续签、账户应用与本机应用管理（真机 installation_proxy 精准扫描/分类/归属，模拟器本地扫描仅用于界面验证，另含缓存清理与多选卸载）；续签设置统一收口到「设置 → 侧载设置」，主页不重复展示。
  - **人资**：广铁通人资 WebView（默认不启用，需在设置中开启）。
  - 全新安装默认只启用文件与位置（人资、侧载默认关闭，可在设置中开启；旧版本升级保留原有侧载默认启用状态）；选项卡默认顺序为 文件 / 位置 / 侧载 / 人资，至少保留一个功能选项卡，开关与置顶排序在设置页调整，改动后经软重启重建 `TabView`。
- 页面标题使用 `navigationTitle`，大标题风格；文件页大标题为「文件」，「最新」分组标题为「广铁通2.0」，底部 Tab 名称保持「文件」；工具按钮统一放右侧 toolbar，最多两个（账户筛选、其他）。
- 设置以常驻选项卡呈现（功能入口按功能分组，右侧进入各自设置页），`navigationBarTitleDisplayMode(.inline)`。

## 3. 文件页布局

按分组列表（`List` + `.insetGrouped`）从上到下：

1. **状态**（仅异常时显示）：一行状态，点击进入"访问状态"。
2. **账户筛选**（仅激活时显示）：一行提示 + "全部"按钮。
3. **广铁通2.0**（原「最新」分组，组内各行不再重复该标题）：
   - 聊天文件：单击分享最新；长按原生菜单 → 查看全部聊天文件。
   - 流程附件：单击分享最新；长按原生菜单 → 查看全部流程/邮件附件。
   - 分组页脚统一一行："长按查看全部"。
   - 图片媒体：单击预览最新；长按菜单 → 浏览相册。
4. **工具**：应用内搜索、浏览文件（二级页标题「浏览文件」，同一分组显示 WQ Files 四容器入口、检测可用的系统目录与最后的「整机根目录（/）」，不预先扫描）、共享文件（汇总 GT Go 全部接收、存档与备份目录）、存储空间（快速扫描并清理整机所有应用与扩展的 Library/Caches + tmp，扫描时显示阶段/当前项/完成数/百分比/进度条；账户查看、导出清单收在存储页内）。
5. **收藏**：保留分组卡片底纹，每排最多 2 个按钮、纵向排列不超宽；右上角"管理"进入收藏页；空状态仅显示"暂无收藏"。长按收藏按钮使用系统 iOS 27 液态玻璃 context menu（分享/简介/取消收藏），按住手指可直接滑到菜单项选中；仅在卡片空白处长按进入轻微抖动编辑态（右上角变"完成"），拖拽时被拖按钮跟随手指移动，松手后更新展示顺序并持久化；图标与文字尺寸保持协调。

相册页：标题「广铁通相册」，类型筛选（全部 / 图片 / 视频，默认全部）与账户筛选并列于 toolbar；视频显示首帧缩略图与播放角标，轻点预览。

选择态（对标系统相册/文件）：右上按钮初始为"选择"（长按无动作），点击进入选择态后变为"全选"（轻点全选/全不选、长按弹出反选/全不选），旁边出现圆叉 ✕ 退出并清空；退出后按钮回到"选择"。列表（附件/搜索/聊天选择）与相册均使用原生 UICollectionView 多选机制：列表使用系统 `.multiselect()` 勾选配件，相册使用照片式网格与系统勾选圆点；轻点勾选、左侧勾选列（列表）/横向（相册）拖拽圈选，另一方向仍为原生滚动，拖到上下边缘持续自动滚动并继续切换选择。选择态底部使用原生液态玻璃底部操作栏（iOS 26 `safeAreaBar` + `glassProminent` 系统按钮，旧系统回退系统材质/系统按钮）。

附件列表：带 `.searchable` 列表内文件名搜索；聊天列表右上角保留账户筛选（下载缓存不在聊天列表展示）。

搜索页：工具栏提供"所有文件"按钮（全量浏览）、格式类型筛选与来源筛选（含下载缓存）；下载缓存统一经搜索页检索；同样支持选择态与多选分享。

图片预览（对标系统相册）：未放大时下滑缩回退出、上滑弹出简介 sheet；双指放大、放大后拖动平移、双击切换放大；分享/关闭用系统按钮。非图片文件仍用 QuickLook。

按钮合并规则：

- 一个入口只保留一个主操作；"最新 + 全部"这类同源功能合并为"单击最新、长按全部"。
- 长按统一使用系统 `.contextMenu`，保留整行原生浮起动画；不自绘按压、缩放或浮起效果。
- 低频动作（排序、网格切换、刷新、复制路径、简介）收进"更多"菜单，不单独占工具栏。
- 列表/表单内**不得把 `.sheet` / `.fileImporter` / `.alert` 等弹层修饰符挂在 `Section` 上**（iOS 18+/27 会首次点击弹出后立即自动收起），必须上移到外层 `List` 或页面容器承载；工具栏多选入口使用原生 `Menu`（`primaryAction` 轻点切换选择/取消，长按弹出全选/反选/全不选），与右侧按钮保持同一套系统液态玻璃样式。

## 4. 设置页

设置以常驻选项卡呈现，按功能分组，每个已启用功能一个入口：

1. **功能**：选项卡开关、置顶排序与对应二级设置入口合并为同一行（至少保留一个）；行结构为左侧置顶按钮（箭头向上，逐个置顶）、图标、标题、开关、右箭头；启用行点击进入对应设置（文件设置 / 人资设置 / 位置设置 / 侧载设置）；位置与侧载任一启用时，在功能分组下方显示「设备」分组的「设备配对」一级入口，点按以底部抽屉管理位置与侧载共用的经典配对（导入经典 lockdown 配对文件或尝试本机系统信任配对，免 VPN 直连）；「应用快捷菜单」为分组最后一行，不参与排序、无开关。设置页所有列表不再使用拖拽排序；应用快捷菜单同样使用左侧置顶按钮、右侧加/减号逐个增删与置顶；可选操作包含「应用列表」，触发后无论当前处于哪个 Tab/弹层都强制进入侧载功能页（侧载 Tab 未启用时自动启用并切换，清理其他弹层），若当前有全屏运行的子应用则先弹窗确认是否中断。
2. **外观**：色彩模式（跟随系统 / 浅色 / 深色），修改后立即生效并作用于全部界面、弹窗与人资 WebView 注入。
3. **文件设置**：访问状态与通道诊断（hotd0g）、收藏管理、存储空间入口。
4. **人资设置**：网页标识、跳转方式与跳转目标、清除网页数据。
5. **位置设置**：本机直连状态、配对、默认坐标等位置模拟配置（6.x 不提供三方回环选项）。

> 侧载 Apple ID 登录优先使用非 Android（macOS ADI kind）的远程 Anisette 服务器与独立 GSA 短连接，自动模式按推荐顺序轮换有效线路；Anisette 请求/Provisioning WebSocket/整次登录均对 Apple 随机断连（URLError、408/429/5xx）做带退避的有限重试；SRP 登录请求（init/complete）携带 `X-Apple-Client-App-Name`、`X-Apple-App-Info` 与 `X-Xcode-Version`（2026-12-25 起 Apple 对缺少应用名声明的登录直接返回 -20970），-29004 临时身份被拒时自动更换新身份重试；双重认证发送前通过 `GET /auth` 获取受信任号码与是否有受信任设备，由用户手动选择受信任设备/短信/语音（`pushMode=voice` 仅语音）后才发送验证码请求；本机 ODA 模式使用 Android ADI 库，首次在线下载/解压组件并在登录页显示组件检查、获取、下载、解压、校验及凭据生成进度，provisioning 阶段按 Android 平台声明并把 Android URL bag 的 gsd.apple.com 改走 gsa.apple.com（避免 Apple PTM/TK HTTP 401/-29003），生成登录请求头时切回 Mac 平台声明（避免 GSA 对 Android 声明的 HTTP 503）；本机 ODA 模式仅使用本机 ADI 组件（首次需联网下载），不会自动回退远程 Anisette 服务器；密码/验证码错误或用户取消等终止性错误直接上报；登录页显示实时进度，取消/关闭登录页会取消登录任务与双重认证等待并清理状态；失败自动清理缓存/2FA 并轮换服务器与临时身份重试，常见 GSA 错误码显示中文提示。设置→设备配对的「自动配对」优先从 SideStore 自动获取经典配对（URL 回调或 LiveContainer 内置 SideStore），否则启动本机 RPPairing 自动配对（iOS 27+）。iOS 27 手机自配对只生成 RPPairing 记录，无法生成完整经典 lockdown 配对记录；免 VPN 经典直连仍需电脑 iLoader / idevice_pair 的经典配对文件（可同时包含两类记录）。
6. **侧载设置**：多 Apple ID 账户切换与退出、证书复用/旧证书自动替换、AltStore 软件源（首次启动默认加入一次「阿灰de小黑屋」源 `https://thub-sajbma2ryjz.qoder.zone/functions/v1/app/altstore.json`，用户删除后不再恢复）、账户应用与 IPA 书库入口（IPA 书库下方「应用管理」分组：查看账户应用上浮抽屉展示账户下全部 App ID/描述文件；查看本机应用上浮抽屉真机经经典配对调用 installation_proxy 读取系统安装服务返回的应用列表与安装信息（模拟器保留本地容器扫描用于界面验证），结合 hotd0g 容器扫描残留数据，顶部进度条、缓存上次扫描结果；渠道按 ProfileValidated/SignerIdentity/Entitlements/iTunesMetadata 与 LSApplicationProxy 字段精确区分侧载/企业/商店/残留，应用归属按渠道显示：侧载显示签名账号（已登录账户按 TeamID 匹配 Apple ID，否则显示 LSApplicationProxy `signerOrganization` / 描述文件 TeamName / TeamID）、企业显示企业名称、商店显示 iTunesMetadata / 购买者 DSID；支持渠道/归属/排序筛选、多选卸载、残留数据删除；抽屉内「缓存清理」模式按 WQ Files 原理统计并清理各应用 `Library/Caches` 与 `tmp`，支持搜索与多选清理；本机应用与缓存清理均使用左上角系统液态玻璃「选择」菜单，轻点切换选择/取消并进入多选，长按弹出全选/反选/全不选）、本地证书列表（名称/团队/到期/序列号/当前账号/已导入；按序列号去重并优先显示账号证书，所有证书含登录生成的账号证书均提供导出按钮，手动导入证书另提供删除操作，删除仅移除导入 P12；登录/签发后自动清理同序列号重复证书文件）、到期提醒、自动续签、提前天数（1–7 天）、定时续签（含自定义间隔与时间窗口）、快捷续签目标（与独立应用列表一致的已安装书库应用与当前账号已安装侧载应用）、续签日志（手动/自动/定时续签逐条记录应用、动作、结果、有效期与错误，支持清空）与 Anisette（自动/手动/自定义/本机）。

> 系统分享：`GTGoShare` Share Extension 提供接收目标选择面板（「GT Go」本体或已安装子应用），选择后通过私有 LaunchServices（`LSApplicationWorkspace` + `_LSOpenConfiguration` 的 `__PayloadURL`，失败回退 `openURL:` 与 `extensionContext.open`）自动拉起宿主；子应用目标写入 `ShareTargets/pending.json`，主 App 启动/回前台优先把 `ShareInbox` 文件移入对应子应用 `Documents/Inbox` 并通过 `launchURL` 全屏启动，否则走本体确认弹窗。扩展接收文件并写入 App Group 的 `ShareInbox`；主 App 同步已安装子应用清单与 128px 图标到 `ShareTargets/`；本机续签仅在真实 LiveContainer 或子应用路径内提示宿主负责续签，独立版正常进入 Apple ID/配对检查。App 与扩展从嵌入式 `embedded.mobileprovision` 动态读取实际 App Group 标识（兼容 SideStore 等追加的 `group.com.ddh.GTGo.<TEAMID>`，找不到时回退 `group.com.ddh.GTGo`），SideStore 扩展选项「Keep App Extensions (Use Main Profile)」也可正常共享；主 App 启动/回前台先由 SharedInboxStore.preparePending 按内容分类并弹出确认框逐项列出将执行的操作（IPA 加入书库后选择安装方式、配对文件导入且先备份旧配对、AltStore JSON 加源、其他文件移入 `SharedFiles`），确认后才执行，取消会删除本次分享副本；共享文件在「文件 → 共享文件」中用文件浏览器操作。中文应用名创建 App ID 时名称统一转为 ASCII 安全字符。安装 IPA 时优先使用原始 Bundle ID，仅在原始包名被占用/无法安装时回退到 `BundleIDRewriter` 的单节 `.GTGoXXXXXX` 尾缀（覆盖已有旧包名时沿用当前包名保留数据）；同步映射扩展包名、改写 Info.plist 后重签，替换包名持久化到 `SideloadedIPA.signedBundleIdentifier` 供续签沿用。手动安装前查询本机已安装应用，命中相同包名或 `.GTGo` 变体时弹窗选择覆盖安装（优先复用已记录的 `.GTGoXXXXXX` 包名或本渠道包名直接覆盖并保留数据；现有安装非本渠道包名时改用 `.GTGoXXXXXX` 并在安装成功后移除被覆盖旧版，原数据无法迁移）或全新安装（原安装保持不变，通过 `freshMainCandidates` 避开已安装 Bundle ID 生成新的 `.GTGoXXXXXX` 独立包名，系统创建空数据容器、不继承旧数据）；自动续签保持无提示覆盖。IPA 导入（文件/链接/分享/软件源下载）成功后若已登录且配对，自动排队进入安装流程。安装成功后首次按证书弹出信任引导，提示到「设置 → 通用 → VPN 与设备管理 → 开发者 App」信任对应 Apple ID，并尝试打开管理页；详情页附信任说明。侧载主页移除 Apple ID 区块与旧工具栏，右上角提供 +（点击从文件安装、长按选择 URL 安装），仅保留独立应用、应用管理、软件源；独立应用列表除 IPA 书库外还纳入本机由当前账号签名的已安装侧载应用（GT Go 自身、LiveContainer 等，显示有效期倒计时，支持续签/卸载/详情）；续签直接读取已安装 `.app` 重签覆盖并沿用旧 Bundle ID 与数据容器（不再追加后缀），GT Go 走自续签，续签全部/定时续签覆盖已安装应用与自续签；账户应用（App ID）列表显示描述文件有效期倒计时，远端描述文件解析兼容多种日期格式并在缺失时回退本机 embedded.mobileprovision/书库到期时间；Apple ID 登录/切换/导入证书 P12/退出当前账号（导入证书位于退出账号之前）、证书导出与本机 GT Go 自续签统一放在设置 → 侧载设置；侧载设置同时提供子应用默认启动方式与「安装时确认包名」开关（开启后手动安装/续签弹窗可编辑 Bundle ID，支持快捷加尾缀或直接使用原包名，自动续签沿用旧包名）。设置页「设备配对」仅在位置或侧载任一启用时显示；关闭侧载功能前检查本机仍安装的 GT Go 渠道应用（`.GTGoXXXXXX` 包名或书库已安装项），存在时禁止关闭并提示先卸载。本机应用支持多选卸载、缓存清理与 App Store 图标；已安装项目详情按钮显示「重新安装」。配对文件导入前自动备份、可还原；分享收件箱按内容识别安装包/配对文件并弹窗确认。相同 Team ID 下已存在的同名 App ID 在签名前会直接复用，不重复消耗配额。安装上传/安装逻辑与 SideInstaller、siboot 对齐：签名后的 `.app` 目录逐文件以 AFC `AfcWrOnly` 上传到 `/PublicStaging/<AppName>.app`（单连接顺序、1 MB 分块、显示 MB/百分比进度），逐文件校验大小，再调用 `installation_proxy_install_with_callback`（`PackageType: Developer`）安装并回传安装进度，完成后清理 staging。安装/续签流程内 `SideloadDeviceEngine` 复用同一持久 CoreDeviceProxy 隧道与心跳（空闲 180 秒自动关闭，流程结束显式关闭），避免反复开关心跳导致 iOS 关闭隧道；本机回环 socket 优先采用与 SideInstaller 相同的无显式源绑定方式。`libidevice_ffi.a` 的 CoreDeviceProxy adapter 将 MSS 上限钳为 `min(MTU, 8192) - 60`，修复大文件上传初期跳进度后因 MTU 过大卡死的问题；安装中对应书库行按钮显示「安装中」，进度浮层前缀软件名。
7. **权限自检**：定位、通知、相机、相册、麦克风、本地网络与后台 App 刷新逐项检测与跳转。
7. **检查更新**：appcast 线路与安装策略；渠道判断优先——安装了带侧载功能的独立版原始包名 GT Go（非外部 LiveContainer）时，直接使用 GT Go 自更新（自续签下载 IPA、重签并覆盖安装自身），其余环境才使用 SideStore/LiveContainer/AltStore 或下载安装包；SideStore 自动更新前通过 10.7.0.1:49152 判断 LocalDevVPN 回环，未就绪时自动调用并等待，失败提供安装入口，本次自动启动的 VPN 在返回前台后关闭。
8. **关于**：应用（GT Go）、名称（GT Go）、包名、版本（含构建号）、权限。

以下内容不要放回设置页：快捷操作说明、设计理念、兼容性说明、大段隐私与风险提示。需要排障的信息统一放在"访问状态"页。

## 5. 视觉规范

- 背景统一使用系统分组背景，不添加自定义渐变、粒子、循环动画背景。
- 卡片、按钮、列表行使用系统默认外观；圆角图标底可使用主题色渐变（30×30 以内），不加阴影。
- 液态玻璃仅由系统组件与系统 API 自带（TabView / 系统菜单 / 系统弹窗 / `glassEffect` / `buttonStyle(.glass)` / `safeAreaBar`），不自建玻璃卡片或自绘玻璃胶囊。仅应用图标允许绘制液态玻璃质感。
- 主题色沿用 `Theme`：主色 `accent`，辅助色 teal / indigo / amber / green / red / brown / purple；浅/深色模式使用自适应色阶，深色模式提亮文字与图标色以保证对比度，实心高亮按钮使用 `accentFill` 保持白色文字可读。
- 深色模式逐页检查所有界面；人资 WebView 注入随有效色彩模式切换深色反转样式，并保持图片/视频原色与输入框占位文字清晰。
- 图标一律使用 SF Symbols。
- 正文与说明层级：`.body` / `.caption` / `.caption2`，路径、版本等技术信息用等宽字体。
- 允许的少量材质：仅限一次性浮层（如加载提示、复制提示），不得出现在常驻列表或卡片上。

### 应用图标

- 以参考素材「铁路文件夹图标」为唯一形象（不透明满版，同 Blink/官方"文件"观感）：浅色玻璃底板 + 蓝色文件夹 + 白色液态玻璃铁路徽标。
- 图标沿用 WQ Files 的声明方式：`Assets.xcassets/AppIcon.appiconset` 提供三张 universal 1024 图片——Any 浅色、Dark 深色变体（深色背景 + 深蓝文件夹 + 白色徽标）与 Tinted 着色变体（黑底灰度图形）；由 `ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon` 编入 `Assets.car` 并在 Info.plist 生成 `CFBundleIcons/CFBundleIconName=AppIcon`，系统随外观直接读取软件包内对应图标，不依赖系统重绘。
- 采用方案 1 纯扁平设计：纯色背景、双色文件夹块面与**纯色铁路标志**（无高光/光斑），边缘经超采样平滑；深浅色图标的所有元素形状与位置完全一致，仅颜色不同；三张源图均为 1024×1024 纯正方形满版背景，不绘制外层圆角边框/圆角遮罩，圆角由系统桌面裁切，避免双重圆角；PNG 不带 Alpha。
- 浅色、深色、着色源图均用 Pillow 预处理 + Zopfli/oxipng 无损压缩（当前约 30.4 KB / 32.0 KB / 12.8 KB）；源图存于 [DesignAssets/appicon-src](DesignAssets/appicon-src)，铁路徽标源文件见 [DesignAssets/tielu.svg](DesignAssets/tielu.svg)。

## 6. 文案规范

- 按钮与标题：2–6 个字，例如"访问详情""存储空间""导出清单（CSV）"。
- 同一分组内不逐行重复辅助提示；交互说明（如"长按查看全部"）统一放在分组页脚，一行以内。
- 不写功能教学式长句；不重复 UI 已表达的信息；所有描述、提醒、页脚说明每处最多一行。
- 错误提示只说原因与下一步，例如"收藏已失效""删除后无法恢复。"
- 危险说明只在设置页保留一行，不再多处重复。

## 7. 性能规范

- 滚动容器必须使用 `List` / `LazyVGrid`，避免一次性构建大视图树。
- 禁止 `repeatForever` 动画背景与全屏 `Material` 叠加。
- 缩略图走异步加载 + `NSCache`（见 `AppModel.imageThumbnail`）。
- 列表行保持轻量：不嵌套大面积模糊、阴影、渐变叠层。

### 6.35.0 自动续签跳过原因日志

- `SideloadManager.performHourlyAutoRenewProbe` 的所有条件跳过分支改为记录日志：`logAutoRenewSkip(_:now:)` 生成 `action = "自动续签跳过"`、`trigger = "自动续签"`、`success = false`、`message = 具体原因` 的条目，写入统一 `renewalLogs`（最多 300 条）。
- 覆盖原因：正在执行其他任务；今日已成功续期；未到定时续签间隔（含剩余小时/天）；当前不在自定义续签时间窗口内；未导入经典配对文件；尚未登录 Apple ID；当前没有到期或达到定时周期的应用；Apple 服务网络不可达；本机回环接口不可用；本机回环连接不可用；后台续签任务被系统中断。
- 通过 UserDefaults `sideload.lastAutoRenewSkipSignature` 按「当前小时起点 + 原因」去重，同一小时同一原因只记一次，清空续签日志时重置；跳过条目 `success = false` 且 action 非实际续签动作，不参与 `hasCompletedRenewalToday` 判定；取消/实际续签失败仍沿用既有失败日志。
- `RenewalLogView` 将 action 含「跳过」的条目显示为灰色减号图标与「跳过」状态（不再显示为红色失败），空状态与页脚文案补充自动跳过原因说明。
- 验证：Debug 编译与 Release IPA 打包通过；自动跳过日志展示与真机自动续签待验收。

### 6.34.0 后台驻留、内存上限与自动续签兜底

- 内存权限：`Config/GTGo.entitlements` 增加 `com.apple.developer.kernel.increased-memory-limit` 与 `com.apple.developer.kernel.extended-virtual-addressing`，打包脚本对主 App 与 `GTLiveProcess.appex` 使用同一份 entitlements；appcast 应用条目声明 `appPermissions.entitlements` 两项权限。`SideloadSigningService.prepareMemoryCapabilities` 在 `prepareOwnAppGroup` / `prepareAppGroups` / 扩展刷新路径中为 App ID 开启 `.increasedMemoryLimit` 与 `.extendedVirtualAddressing` 后再下载描述文件；vendored `SideSign/CodeSigning/CodeSignerAPI.swift` 保留描述文件中的两项内存权限写入签名 entitlements（独立应用即使未声明也获得）。
- 后台模式：`Config/Info.plist` 的 `UIBackgroundModes` 与 `GuestRuntime/LiveProcess/Info.plist` 对齐 LiveContainer（audio / bluetooth-central / external-accessory / fetch / location / nearby-interaction / remote-notification / voip；宿主另含 processing）；独立应用重签在 Info.plist 中补齐 `UIBackgroundModes` 的 `audio`（保留原格式与已有项）。
- 后台保活：`GTBackgroundKeepAlive`（`GuestRuntime/Core/GTBackgroundKeepAlive.{h,m}`，同时编入宿主与 GTLiveProcess）+ `GTBackgroundKeepAlive installHostGuard`（宿主：仅在有打开/待恢复子应用窗口时，后台以 8kHz 单声道静音 WAV + `AVAudioPlayer` 循环 + `AVAudioSessionCategoryPlayback`（必要时 `.mixWithOthers`）保持进程存活，回前台停止并保留 guest 自身音频会话）与 `installGuestProcessGuard`（全屏 guest 进程）/`installExtensionGuard`（GTLiveProcess 扩展进程，因 guest scene 始终保持 foreground 无自身后台通知，启动后即保持静音保活直到扩展退出）；处理 AVAudioSession 中断结束/路由丢失/媒体服务重置后重启播放。
- 窗口/Dock 恢复：`GTGuestWindowManager` 持久化 `GTGuestActiveWindows`（displayName/bundleFolderName/containerFolderName/homePath/minimized）与 `GTGuestFocusedWindow`；窗口启动成功、最小化/恢复、焦点、关闭时更新；显式关闭移除记录，后台期间 guest 进程意外退出保留记录（含回前台 10 秒宽限），宿主启动/回前台（`restoreWindowsIfNeeded`，由 RootView onAppear、scenePhase active 与 `GTGuestWindowManager` 自身 `UIApplicationDidBecomeActiveNotification` 触发）按记录重新拉起窗口并恢复最小化与焦点，缺失应用记录自动清理；Dock 由恢复后的 live controllers 自动重建。
- 自动续签：整点 Timer 在宿主/扩展被后台保活期间继续运行；`SideloadRenewScheduler` 注册并调度 `BGAppRefreshTask`（`com.ddh.GTGo.sideload.renew`）与 `BGProcessingTask`（`com.ddh.GTGo.sideload.renew.processing`，`requiresNetworkConnectivity = true`、`requiresExternalPower = false`），`Config/Info.plist` 的 `BGTaskSchedulerPermittedIdentifiers` 同步加入第二个标识；自动探测仍要求侧载功能/自动续签/定时续签开启、经典配对与账号、时间窗口/间隔满足、当天无成功续期日志（手动/自动均计入）、目标到期或达到定时间隔、Apple 网络可达且本机回环可用，任一条件不满足静默跳过且不写日志。
- 说明：已安装的 GT Go 与独立应用需重新侧载/重签一次使新内存权限进入描述文件；自动续签的 BGTask 仍由 iOS 择机调度，不保证准点。
- 验证：Debug 编译、Release IPA 打包、iOS 27.2 模拟器启动与后台静音音频保活（后台存活/回前台停止）通过；真机锁屏后的窗口/全屏子应用驻留、内存权限分配、独立应用后台播放、窗口/Dock 恢复与自动续签触发待验收。

### 6.33.0 独立应用 App Group 权限自动配置

- `SideloadSigningService.resignAndInstall` 解包后通过 `requestedAppGroupIdentifiers(in:)` 从 `AppBundle` 主应用与全部 `.appex` 的二进制 entitlements 及原 `embedded.mobileprovision` 中提取 `com.apple.security.application-groups`（过滤占位符与非法标识）。
- `adjustedAppGroupIdentifier` 遵循 SideStore 规则为个人团队追加 Team ID：通用分组为 `group.<原标识>.<TeamID>`；`group.com.SideStore.SideStore` 与 `group.com.rileytestut.AltStore` 规范化为对应大小写前缀（含 `.AltWidget` 后缀）；GTGo 本体 `group.com.ddh.GTGo` 保持精确分组不追加 Team ID。
- `prepareAppGroups` 在 `resolveAppID` / 续签既有 App ID 后为 App ID 打开 `.appGroups` 功能、按需 `addAppGroup` 创建分组、`assignAppGroups` 分配分组，主应用与所有扩展（共用一个主描述文件时使用并集）在下载描述文件前完成分配；`preserveBundleIdentifiers` 的既有扩展也同步更新分组后重新下载描述文件。
- 本地 vendored `SideSign/Sources/CodeSigning/CodeSignerAPI.swift` 保留描述文件中的 `com.apple.security.application-groups`（即使应用二进制本身未声明该键），保证已分配的 App Group 写入最终签名 entitlements；GTGo 自身分享扩展仍使用既有 `group.com.ddh.GTGo`。
- 该改动修复 LiveContainer+SideStore 组合包作为独立应用签入后无法访问共享 App Group 容器（数据库拒绝回退私有沙箱）的问题；已安装的该类应用需要更新 GT Go 后重新安装/重签一次。
- 验证：Debug 编译与 Release IPA 打包通过；真机描述文件 App Group 分配与 LC+SS 启动待验收。

### 6.32.1-beta.258 修复安装确认卡死与扩展签名合并确认

- 修复 `6.32.1-beta.257` 选择 Bundle ID 后弹窗与忙碌遮罩消失、安装卡住的问题：将 `BundleIDConfirmationView` 扩展为合并确认弹窗，可在同一界面编辑 Bundle ID / 选择快捷尾缀并选择扩展签名方式（共用主包名（推荐）或分别注册扩展包名），`SideloadManager.askInstallConfirmation` 一次返回 `bundleID + sharedMainProfileForExtensions`，不再在包名模态退场动画期间连续 present 第二个 UIKit 弹窗导致 continuation 永不恢复与 `awaitingUserConfirmation` 卡住。
- 新增 `readyTopViewController` 等待当前模态完全退场后再展示确认弹窗，并在获取不到可展示控制器时使用默认共用主包名兜底继续安装；`askInstallChoice` 同步使用该等待逻辑。
- 说明：WebClip 描述文件会由 iOS 创建独立 Web App 容器并驻留后台（空白窗口），Profile 无法省略该容器或从描述文件直接无容器启动自定义 scheme；该限制属于 iOS 系统行为。
- 验证：Debug 编译与 iOS 27.2 模拟器合并确认弹窗（Bundle ID 输入框 + 扩展签名方式）验证通过；真机安装确认流程待验收。

### 6.32.1-beta.257 扩展签名方式选择与独立应用列表去重

- `SideloadSigningService.resignAndInstall` 新增 `sharedMainProfileForExtensions`：为 true 时不解析/注册扩展 App ID，扩展 Bundle ID 经 `mappedExtensionBundleIdentifier` 映射到主包名前缀并共用主描述文件签名（与 SideStore Use Main Profile 一致）；保留原有 `preserveBundleIdentifiers` 续签复用与分别注册扩展 App ID 的路径。
- `SideloadManager` 在非静默安装且非沿用既有包名、检测到 `extensionBundleIdentifiers` 非空时，通过 `askExtensionSigningChoice` 弹出「检测到应用扩展」选择：共用主包名（推荐，不额外占用 App ID，默认）或分别注册扩展包名（可能占用免费账号 10 个名额），支持取消；IPA 书库旧条目缺扩展列表时从 IPA 重新解析并回填。`InstallChoiceSheet` 安装包行提示扩展数量。
- `SideloadHomeView.installedLibraryItems` 与 `librarySection` 按已安装 Bundle ID 去重，避免 IPA 书库重复条目全部匹配同一已安装应用时独立应用列表出现两行；`managedInstalledSideloadApps` 同步排除已显示条目。
- 验证：Debug/Release IPA 编译与 iOS 27.2 模拟器扩展选择弹窗验证；真机共用主描述文件签名/安装与 App ID 名额节省待验收。

### 6.32.1-beta.256 独立应用安装即时写入与启动自动校正

- `SideloadManager` 新增 `recordInstalledAppAfterInstall` 与 `persistInstalledAppCaches`：独立应用安装/重签成功后读取实际安装快照（失败时回退已签副本与入参）并立即更新 `installedApps`，写入完整 `installedApps` 缓存与 `managed-sideload-cache`，同时更新 `AppContainerIndex` 与账户应用安装标记；`tryRenewUsingDevice`、`renewInstalledAppUnlocked`、自定义名称/图标重签、修改包名均统一走该流程，卸载/批量卸载/残留清理也同步双缓存，重启后不会丢失新包名或回退旧信息。
- 安装/重签结果中的主描述文件数据写入 `RefreshedProfiles/<Bundle ID>`，`installedApps` 立即记录最新 `profileExpiration` 与团队；`scanManagedSideloadAppsFast` 仅在没有任何最新来源时才回退上次缓存的到期时间，避免旧缓存覆盖最新描述文件；`ownerAppleID` 同时匹配书库 `signedBundleIdentifier`。
- `reloadFromDisk` 加载缓存后标记 `installedAppsCacheStale = true`：`SideloadHomeView` 出现时先秒显缓存并执行快速定向刷新，打开本机应用管理时自动全量重扫；快速刷新与重扫结果写入双缓存，及时清理已卸载的旧侧载条目并补齐新安装应用。
- 验证：Debug/Release IPA 编译与 iOS 27.2 模拟器启动通过；真机新安装即时入列表、重启信息保持最新与旧侧载清理待验收。

### 6.32.1-beta.255 子应用兼容性约束、自定义伪装 ID 与窗口启动白板修复

- 兼容性防护入口（子应用菜单、侧载主页长按菜单）与面板导航标题移除末尾省略号，统一为「兼容性防护」。
- `SubAppRecord` 新增可选 `antiDetectionBundleID` 与 `defaultAntiDetectionBundleID`/`antiDetectionBundleIDValidationError(_:)`/`effectiveAntiDetectionBundleID`；`effectiveLaunchBundleIdentifier` 在防正版检测开启且未使用宿主 Bundle ID 时返回自定义伪装包名（默认原 Bundle ID 追加 `😡😡😡😡😡`）。校验要求非空、≤155 字符、包含点号、不含空格/控制字符/斜杠、不以 `com.apple.` 开头；`SubAppManager.updateCompatibility` 仅在合法时保存自定义值（等于默认值则归一为 nil），非法输入不覆盖上次有效值。
- 防正版检测与「使用宿主 Bundle ID」均会改写子应用包名，二者互斥：`SubAppCompatibilitySheet` 中开启一个时另一个禁用并同步状态，`SubAppManager.updateCompatibility` 强制 `antiDetection && !useHostBundleId`，`SubAppRecord.isAntiDetectionEnabled` 同时排除宿主 Bundle ID 开启场景以兼容旧记录；隐藏注入痕迹与不注入 TweakLoader 可同时开启，面板说明补全各开关用途与关联。
- 防正版检测开启且未使用宿主 Bundle ID 时显示「自定义伪装 Bundle ID」输入框，默认预填当前生效伪装包名（已有自定义值或默认表情后缀），合法修改即时保存并在下次启动经 `applyCompatibilityOptions` 写入 Info.plist、清除签名指纹后重签生效。
- `AppRouter.handleExternalURL` 与 `GTGoApp.handleOpenURL` 仅在 `.fullscreen` 启动时调用 `beginSubAppLaunch()` 显示全屏空白遮罩；窗口模式桌面 WebClip/深链启动直接进入小窗流程，宿主界面保持可见直到小窗出现，不再闪现全屏白板。独占模式仍受 iOS 启动宿主应用与系统 LaunchScreen 约束，无法完全移除启动过渡。
- 验证：Release IPA 打包通过；iOS 27.2 模拟器验证兼容性面板（无省略号、互斥禁用、自定义 ID 预填当前 `com.dragon.read.customspoof`）与自定义 ID 窗口启动番茄小说隐私页；窗口模式桌面快捷方式/深链无额外全屏白板。

### 6.32.1 应用名称统一 GT Go、分享图标与人资下拉修复

- 应用名称统一为 `GT Go`：`Config/Info.plist`、`Config/GTGoShare-Info.plist`、`zh-Hans.lproj/InfoPlist.strings`、分享扩展标题与状态文案、设置关于页、定位/配对提示、侧载自续签与更新匹配、文档、软件源与 RepoWiki 均不再使用旧中文名；业务对象「广铁通 2.0」保留。
- `GTGoShare` 新增 `ShareHostIcon` 图片资源（打包于扩展 `Assets.car`），接收目标列表的本体入口改从扩展内置图标加载，不再回退首字「通」占位。
- 人资页 `pullHeader` 从 ZStack 同层改为页面顶层 `.overlay(alignment: .top)` 并设置高 zIndex；`WKScriptMessageHandler` 收到 `gtPull` 后统一主线程派发 `onPull`，恢复下拉时「快捷人资 / 松手刷新」胶囊可见。
- 子应用 Keychain：`Config/GTGo.entitlements` 增加 128 个 `keychain-access-groups`（`com.ddh.GTGo.shared[.n]`，占位团队前缀由 SideSign 等重签工具替换）；`SecItemGuestHooksInit` 读取自身签名权限并匹配 `.com.ddh.GTGo.shared[.n]` 后缀，同时更新 `SecItem.m` 分组前缀。
- 与最新 LC 精确对齐：撤回 6.32.0 的 LiveProcess `TMPDIR` 容器化、`GuestExtensionHooksInit` 调用与 `__CFBundleIdentifier`/`__CFBundleName` 环境变量清理；`LCBootstrap` 使用 `LC_TWEAKS_FOLDER_ROOT`，`TweakLoader` 改读 `root/global` 与 `root/<selected>` 布局。
- 验证：Debug 编译与 Release IPA 打包通过；iOS 27.2 模拟器验证系统权限弹窗名称为 GT Go、编译产物含 `ShareHostIcon`、人资页 `gtPull` 消息链路；真机分享面板图标、人资下拉胶囊与番茄小说环境待验收。

### 6.32.0 子应用环境兼容、文件剪贴板与窗口接缝修复

- 对比最新 LiveContainer（commit `9e6197d`）子应用安装/构建流程：`SubAppRecord.spoofSDKVersion`/`hideInjection` 默认改为关闭，`GTGuestRuntime.prepareGuestBundleAtPath` 不再强制 `hideLiveContainer=YES` 或自动写入伪装 SDK，`SubAppStore.applyCompatibilityOptions` 在启动前按记录写回 `LCAppInfo.plist`。
- `GTGuestRuntime` 仅在应用以 SDK 26+ 构建、缺少场景清单且未声明 `UIDesignRequiresCompatibility` 时注入最小 UIScene 配置与 `GTGuestSceneDelegate`；旧版注入过 `GTGuestSceneDelegate` 的应用启动前自动移除 `UIApplicationSceneManifest` 并清除 `GTInjectedSceneManifest`。
- LiveProcess 窗口子应用沿用扩展模式环境：`LCBootstrap` 在 `isLiveProcess` 时把 `TMPDIR` 指向子应用数据容器 `tmp/` 并调用 `GuestExtensionHooksInit`；`TweakLoader` 先过滤自身符号链接与 `.disabled`，无真实 tweak 时不加载 CydiaSubstrate。
- `DestinationPickerView` 在起始目录与每个子目录列表顶部显示「上一级文件夹」行（非根目录），可导航到并选择上级目录；工具栏「选择此处」继续选择当前目录。
- 新增 `FileClipboard`（`AppModel.fileClipboard`）内部文件剪贴板：选择态底部「复制/移动」记录路径与模式并退出选择；进入目标文件夹后右上角「…」菜单显示「粘贴 N 项」/「移动 N 项到此处」与「清除剪贴板」，沿用冲突合并确认；同目录目标阻止并提示，移动或完整复制成功后清空剪贴板；文件长按菜单保留直接「复制到…/移动到…」。
- `GTGuestWindowManager` 在 `applyCornerRadius:`/`updateCornerMasks`/`layoutContentFrames` 中按标题栏可见性分配遮罩圆角：标题栏可见时标题栏仅圆顶部、内容区仅圆底部（接缝无空隙）；标题栏隐藏且非最大化/伪独占时内容区圆四角；最大化/伪独占半径为 0。
- 验证：Debug 编译与 Release IPA 打包通过；iOS 27.2 模拟器验证目标选择器「上一级文件夹」行与选择态底部操作栏；番茄小说等真机子应用环境待验收。

### 6.31.2 配对导出回调兼容 BLink 子应用

- `GTGuestWindowManager` 新增 `openURL:forContainer:` 向已运行小窗转发 URL；新增带 `launchURL` 的 `launchGuestWithDisplayName:...` 重载，创建窗口前写入标准 `launchAppUrlScheme`，由 `AppSceneViewController` 启动时消费；`SubAppRuntime.launchSmallWindow` 透传 `launchURL`。
- `SubAppManager.deliverCallbackURL(_:)` 按 URL scheme 查找 Info.plist 声明对应 `CFBundleURLSchemes` 的已安装子应用：运行中则转发 URL，否则按默认/全屏模式带 `launchURL` 启动。
- `GTGoApp.openPairingCallback` 使用 `UIApplication.open` 完成回调：打开失败先尝试 `deliverCallbackURL`（解决 BLink 仅作为 GT Go 子应用时系统无法打开 `blink://` 的问题），仍失败则成功导出回退分享面板、失败弹窗，不再无反应。
- 验证：Debug 编译与 Release IPA 打包通过。

### 6.31.1 移除 blink 深链兼容

- `Config/Info.plist` 的 `CFBundleURLSchemes` 移除 `blink`，只保留 `gtgo`；`GTGoApp.handleOpenURL` 删除 `blink://` scheme 分支，非 `gtgo` scheme 直接忽略；移除 `BlinkModel.handleOpenURL` 空实现及 `gtgo://location` 中的调用。
- BLink（com.ddh.BLink）独占 `blink://` 回调，GT Go 通过 `gtgo://exportpairing` 深链与其交互。
- 验证：Debug 编译与 Release IPA 打包通过。

### 6.31.0 配对文件导出与获取深链

- `PairingStore` 新增 `PairingExportKind`（classic / remote / all）与 `exportData(for:)`/`writeExportFile(for:)`：classic 校验 `hasLockdown` 并移除 `public_key`/`private_key`/`identifier` 后输出 XML plist；remote 要求 `hasRemotePairing` 并只保留三个 RPPairing 键；all 返回原始完整配对文件；导出文件写入临时目录 `GTGoPairingExport/`（complete protection、0700）。
- `DevicePairingSheetView` 在已配对状态新增「导出配对文件…」：同时具备两种记录时弹出选择经典/RPPairing/完整文件，否则按现有类型直接导出并通过 `ShareSheet` 分享；错误复用统一失败弹窗。
- `GTGoApp.handleOpenURL` 新增 `exportpairing`/`pairingexport`/`getpairing`/`pairing` 分支并扩展 `pairingfile`（有 `data` 仍走 SideStore 导入；无 data 且带回调/type/action=export 时走导出）：`type` 支持 classic/lockdown/经典 与 rp/rppairing/remote/远程，默认 all；回调键支持 `x-success`/`callback`/`return`/`redirect` 等，向回调 URL 追加百分号编码的 `data=<标准 Base64>`、`type`、`filename` 并 `UIApplication.open`；失败优先回 `x-error`，否则回调追加 `error`/`error-message`，无回调则写入 `model.share` 弹出系统分享面板；参数名大小写/连字符/下划线归一。
- 验证：Debug 编译与 Release IPA 打包通过。

### 6.30.2 人资页仅设置变更时重载

- `RootView` 移除 `syncWeChatSessionOnLaunchIfNeeded()` 与 `syncWeChatSessionOnEntryIfNeeded()` 调用（启动、人资 Tab 进入与回前台不再自动扫描微信 Cookie 并 post `.hcmWebReset`/`.hcmWebReload`），删除对应辅助方法及 `didAutoSyncWeChat`；`WeChatSessionSync` 仅保留设置调整、显式同步、强制重载与清除数据等用户动作触发。
- `AttendanceSettingsView.onAppear` 自动填充默认打卡地点时记录 `autoFilledPunchPlaceID`，对应 `punchPlaceId` 变更跳过 `.hcmWebReload`，避免仅打开设置页即重载人资页。
- 验证：Debug 编译与 Release IPA 打包通过；真机人资页行为待验收。

### 6.30.1 软件源入口并入应用管理

- `SideloadHomeView` 移除独立 `sourcesSection`，将「软件源」Button 行并入 `appToolsSection`，紧跟在「查看账户应用」行下一行、位于「查看本机应用」之前；保留 `showSources` 弹层、源数量/添加 AltStore 源提示与 chevron 样式，应用管理 footer 改为「管理 App ID、软件源、本机应用与缓存。」。
- 验证：Debug 编译、iOS 27.2 模拟器界面验证（软件源行显示在查看账户应用下方）与 Release IPA 打包通过。

### 6.30.0 前台自动续签探测、开关控制与 Dock 任意角度拖动

- `SideloadManager` 新增 `autoRenewSchedulerActive`（`AppTab.sideload.isEnabled() && autoRenewEnabled && scheduledRenewal != .off`）：`init` 只在激活时创建整点 Timer，`refreshHourlyAutoRenewScheduler()` 在开关变化、前后台切换时启动/停止 Timer 并调用 `SideloadRenewScheduler.scheduleIfNeeded()`（同样守卫侧载功能开关，关闭时取消 BGTask）；`handleForeground()` 每次前台展示都会调用 `performHourlyAutoRenewProbe(ignoreHourlyDedupe: true)`，侧载功能关闭时直接返回且不探测；`performHourlyAutoRenewProbe` 开头再次检查激活状态。
- `AppTab.setEnabled` 发送 `GTGoTabFeatureDidChange` 通知，`SideloadManager` 监听后立即刷新定时器与 BGTask，关闭侧载功能时不会遗留任何自动续签检查任务。
- Dock 手势：`GTGuestDockEffectView` 折叠态命中区改为边缘向内 36pt、垂直扩展 16pt；`handleDockPan:` 取消方向锁定，折叠与展开状态均按手指二维位移自由拖动（`applyDockWidth` 夹在屏幕内），松手按最近边缘吸附并保留 `dockCenterY`：折叠态横跨半屏切换贴边侧、小位移（<9pt）视作点按展开、朝内拖动超过 12pt 或速度超过 220 则展开；展开态朝外拖动超过 18pt 或速度超过 320 则折叠，否则吸附最近侧并保持展开。
- 验证：Debug 编译通过；Release IPA 打包通过。

### 6.29.1 子应用安装后结束运行进程

- `GTGuestWindowManager.h` 暴露 `closeWindowForContainer:`；`SubAppManager` 新增 `terminateRunningSubApp(bundleIdentifier:)`，按安装记录的 Bundle ID 找到对应 `dataFolderName` 并调用窗口管理器关闭窗口（`closeWindow` → `AppSceneViewController.terminate` 发送 SIGTERM/SIGKILL）。
- `SubAppManager.install(itemIDs:duplicateMode:bundleIdentifierOverride:)` 与 `install(ipaURL:nameHint:duplicateMode:)` 在记录保存与分享目标同步后调用 `terminateRunningSubApp(bundleIdentifier: record.bundleIdentifier)`，覆盖更新和新装后立即结束该 Bundle ID 的运行中子应用。
- 验证：Debug 编译与 Release IPA 打包通过。

### 6.29.0 安装深链选项、液态玻璃包名弹窗与遮罩修复

- `GTGoApp.handleOpenURL` 的 `install`/`installipa` 分支解析 `URLComponents.queryItems`（键名小写并去掉 `-`/`_`）：`url`/`link`/`ipa` 取直链；`type`/`installType`/`mode`/`target`/`kind` 支持 `independent`/`standalone`/`app`/`独立应用` 与 `subapp`/`sub`/`子应用`；`bundleId`/`bundle-id`/`bundle`/`bid`/`appId`/`package`/`包名` 取包名。先切侧载页并 `router.enqueue(.sideload)`，再用 `importIPAFromLink(link, autoInstall: false)` 下载解析入库并捕获错误弹窗提示。指定 `type=subapp` 时直接 `SubAppManager.install(itemIDs:duplicateMode:.overwrite,bundleIdentifierOverride:)`，不弹安装方式抽屉；指定 `type=independent` 时直接 `scheduleAutoInstall(bundleIDOverride:forceBundleIDConfirmation:)`，不弹抽屉且指定包名时跳过包名确认；无 `type` 时 `requestInstallChoice` 弹安装方式抽屉，未指定包名则强制包名确认（已指定则携带到选择结果中跳过确认），即未指定参数时全部手动确认。
- `SubAppInstallChoiceRequest` 新增 `bundleIDOverride`/`forceBundleIDConfirmation` 并贯穿 `InstallChoiceSheet` → `scheduleAutoInstall` → 自动安装队列（`AutoInstallRequest`）→ `renewItem`/`tryRenewUsingDevice`。`tryRenewUsingDevice` 收到明确 `requestedBundleID` 时直接作为 `resignAndInstall` 的 `bundleIDOverride` 并跳过 `askBundleIDConfirmation`；`forceBundleIDConfirmation` 为真时即使 `confirmBundleIDOnInstall` 关闭也弹包名确认。子应用通过 `SubAppStore.validatedBundleIdentifier` 校验后改写 `Info.plist`/LC 元数据并使用指定 Bundle ID。
- 下载校验与错误反馈：`importIPAFromLink` 对 `text/html`/`text/plain`/`application/json` 响应直接提示「下载内容是网页而不是 IPA，请检查直链。」，`ZipReader.ZipError.invalidArchive` 映射为「下载内容不是有效 IPA，请检查直链。」；深链/自动安装失败通过 `SideloadManager.errorMessage` 弹窗，不再静默结束。
- 弹窗与遮罩：`BundleIDConfirmationView` 改为 `NativeGlassPanelBackground` 玻璃面板 + `nativeGlassButtonStyle` 玻璃按钮与玻璃内输入框；`SideloadManager` 新增 `awaitingUserConfirmation`，在 `askBundleIDConfirmation`/`askInstallChoice` 呈现前置位并等待 60ms，使 `showsBusyOverlay` 为 false、关闭 `GlobalBusyOverlay` 窗口，确认或取消后恢复，修复书库安装包名确认弹窗被「重签并安装…」遮罩挡住无法操作。
- 验证：Debug 编译通过；iOS 27.2 模拟器验证液态玻璃包名确认弹窗显示；Release IPA 打包通过。

### 6.28.1 软件源安装按钮图标对比度修复

- `SideloadSourceAppDetailView` 每个版本的「安装」按钮改为显式 `Image(systemName: "arrow.down.circle")` + `Text("安装")`，`HStack` 统一 `.font(.body.weight(.semibold)).foregroundStyle(.white)`，按钮 `.tint(Theme.accentFill)`；下载中 `ProgressView` 同步 `.tint(.white)`，修复深色模式下左侧图标与按钮底色混淆不可辨认。
- 验证：Debug 编译与 Release IPA 打包通过。

### 6.28.0 URL 安装深链与 Dock 图标切换

- `GTGoApp.handleOpenURL` 新增 `install` / `installipa` 分支：读取 `URLComponents.queryItems` 中的 `url`（回退 `link`、`ipa`，参数名大小写不敏感、空白过滤），先 `switchToTab(.sideload)` 并 `router.enqueue(.sideload)`，非空时 `Task { await SideloadManager.shared.importIPAFromLink(link) }` 复用现有下载、IPA 解析、书库入库与 `scheduleAutoInstall`；参数为空仅打开侧载页。
- `GTGuestWindowManager.dockButtonTapped:` 增加 Dock 图标重复点击切换：点击当前焦点可见窗口对应图标时调用 `minimizeWindow` 缩回 Dock；再次点击同一图标（`lastDockTappedContainer`）恢复从 Dock 放大显示，不连带最小化其他可见窗口；点击其他应用仍走原有窗口切换动画。
- 验证：Debug 编译、iOS 27.2 模拟器启动与 Release IPA 打包通过；真机深链与 Dock 手势待验收。

### 6.27.1 关闭/Dock 动画与整点自动续签

- `GTGuestWindowManager.m`：`closeWindow` 从 Dock 锚点缩回改为向窗口自身中心缩放淡出（`CGAffineTransformScale(identity, 0.10, 0.10)` + alpha 0）；`refreshDock` 在无子应用时不再立即移除 Dock，而是按当前贴边方向以边缘中点为锚点缩放淡出（0.22s，结合 `dockHideGeneration` 取消过期完成回调），新子应用出现时取消隐藏动画并重置 Dock 状态。
- `SideloadManager` 自动续签改为应用存活期间每小时整点探测：`scheduleNextHourlyProbe` 用一次性 Timer 对齐下一个整点并在触发后续排；`performHourlyAutoRenewProbe` 依次检查自动续签/定时开关、自定义时间窗与间隔（`lastScheduledRun`）、当天无成功续期日志（动作含续签、更新描述文件或重签并安装，手动/自动均计入）、经典配对与账号、到期/定时/已安装扩展/自续签目标、`AppUpdateService.appleReachable()`、`LocalLoopback.hasUsableInterface` 与 `NetworkStatus.probe` 回环连通；全部满足时以静默模式续期，抑制本地通知并隐藏忙碌遮罩/状态与错误提示，只写入续签日志。任一条件不满足跳过本次；当天成功一次后不再探测。`handleForeground` 不再直接补续签；`BGAppRefreshTask` 调度对齐整点并复用同一探测逻辑作系统唤醒兜底。
- 验证：Debug 编译通过；真机自动续期条件与窗口/Dock 动画手感待验收。

### 6.27.0 深链 appsettings/settings 与子应用窗口动画

- `GTGoApp.handleOpenURL` 新增 `settings` / `appsettings` / `app-settings` 分支：`appsettings` 默认调用 `PermissionSettingsRouter.open()` 精准打开系统设置 GT Go 权限页；`settings` 切换到应用内设置 Tab；`?panel=permissions`/`permissions=1`/`panel=1` 等参数或路径包含 permission 时打开设置页并通过 `AppRouter.pendingPermissionSheet` 弹出 `PermissionSheetView`。命中后立即 return，不落入子应用启动目标。
- `SettingsDashboardView` 监听 `router.pendingPermissionSheet` 并弹出权限抽屉。
- `GTGuestWindowManager.m`：新增 `dockAnchorRectForContainer:inView:` 计算 Dock 按钮锚点；`minimizeToDockAnimatedWithCompletion:` / `animateGrowFromDockWithCompletion:` 使用 transform+alpha 实现缩到 Dock 与从 Dock 放大；Dock 点击切换应用时当前窗口缩回并隐藏、目标窗口从 Dock 放大或恢复居中/最大化窗口；`minimizeWindow` 与 `closeWindow` 增加过渡动画（`closeWindowImmediately` 用于独占切换不阻塞重启）；`closeWindowForContainer`/`dockMinimizeAllTapped` 复用动画。
- `SettingsDashboardView`：移除独立「设备」与「外观」Section，将「设备配对」行与「色彩模式」Picker 行并入「功能」分组，排列在「应用快捷菜单」行下方，保持行样式与图标对齐。
- 验证：Debug 编译通过；真机深链与窗口动画手感待验收。



### 6.26.9 残留大小统计与缓存清理统一

- 真机 `refreshInstalledApps`：合并安装应用与残留数据后调用 `measureInstalledAppSizes` 统计每个应用/残留容器体积并写回 `usageBytes`，修复残留数据与已安装应用「占用未知」。
- `SideloadManager.refreshAppCaches`：改用 `DeviceStorageService.scanCaches` 扫描 Data/Application 与 PluginKitPlugin 全部容器（含应用扩展与残留容器），跳过 GT Go，与「文件-存储空间」缓存清理结果一致；`AppCacheItem` 增加 `isExtension`、id 改按容器路径；清理保留扩展标记。
- `InstalledAppsSheet` 缓存列表显示「应用/扩展」计数与扩展标签，footer 说明扫描 Caches 与 tmp 并自动跳过 GT Go。
- 验证：Debug 编译通过；真机残留大小与两处缓存清理一致性待验收。

### 6.26.8 残留数据目录直举修复

- `SideloadManager.scanLeftoverDataApps`：除 `AppContainerIndex.snapshot().containers` 外，直接通过 `wq_list` 与 `wq_hotdog_list_dir` 枚举 `Data/Application` 下全部容器目录，仅保留直接子目录，逐项调用 `resolveMetadata` 与 `metadataCandidates` 解析名称/版本/归属，修复容器管理器索引为空时残留数据全部消失。
- `SideloadStore.installedAppsCacheVersion` 升至 6 丢弃 6.26.7 仅含已安装应用的空残留缓存并触发一次重扫。
- 验证：Debug 编译通过；真机残留数据与名称显示待验收。

### 6.26.7 残留应用名称修复与缓存失效

- `AppContainerIndex`：`storeResolvedName` 仅写入非空成功名称，不再缓存失败 nil；`resolveMetadata` 提前返回条件改为显示名有效（不再仅凭 `resolvedBundles` 返回可能为 Bundle ID 的旧元数据），修复残留应用名称固定为 Bundle ID。
- `scanLeftoverDataApps` 遍历完整 `metadataCandidates` 不提前中断，优先复用 `resolveMetadata` 名称并读取 `itemName`/显示名/版本/归属。
- `SideloadStore.installedAppsCacheVersion` 升至 5 丢弃旧名称缓存；`SideloadManager.installedAppsCacheStale` 在本机应用缓存不可用时置位，`InstalledAppsSheet` 打开时自动重扫一次。
- 验证：Debug 编译通过；真机本机应用残留名称显示待验收。

### 6.26.6 无 Wi-Fi 自动热点（内嵌签名快捷指令）

- 新增 `GTGo/Features/Location/Resources/HotspotToggle.shortcut`：用 `scripts`/`shortcuts sign --mode anyone` 生成并签名的单动作快捷指令，动作 `is.workflow.actions.personalhotspot.set`，参数 `operation = "toggle"`，一个快捷指令即可切换个人热点开/关。
- 新增 `HotspotSwitch`（`GTGo/Features/Location/HotspotSwitch.swift`）：`install()` 打开内嵌 shortcut 引导导入；`run()` 通过 `shortcuts://x-callback-url/run-shortcut?name=HotspotToggle` 调用并回跳 GT Go；`hasHotspotInterface` 检测 `bridge*` 个人热点接口；持久化 `autoEnabled`（默认开）、`shortcutPrepared`、`ownsHotspot`。
- `BlinkModel.ensureHotspotForTransmit` / `closeHotspotAfterSession`：仅在点击传送（位置/路线）且 `LocalLoopback.hasUsableInterface == false` 时运行 `HotspotToggle` 并等待 25 秒出现热点/回环接口；点击恢复位置成功后关闭热点（若回环接口存在）；失败终止仅关闭由本 App 开启的热点。
- `BlinkSettingsView` 新增「自动热点」区：按钮「添加热点快捷指令」与开关「传送时自动开启热点」，footer 提示先添加快捷指令、无回环通道时自动开启、恢复位置后关闭。
- 验证：Debug 编译通过且 `HotspotToggle.shortcut` 已打入 App 包；真机快捷指令导入、热点切换与自动触发待验收。

### 6.26.5 更新加载窗去重

- `UpdateInstallingOverlay` 增加 `isPresented`，`show` 时通知 `GlobalBusyOverlay.refreshVisibility()` 隐藏其他全局忙碌遮罩，`hide` 后延迟刷新恢复；`GlobalBusyOverlay.refresh` 在更新遮罩展示期间直接隐藏，解决软件更新时独立更新遮罩与后台侧载页 `BusyOverlay` 重叠。
- 验证：Debug 编译通过；真机软件更新遮罩显示待验收。

### 6.26.4 残留应用名称修复

- `SideloadManager.scanLeftoverDataApps`：残留数据容器先调用 `AppContainerIndex.resolveMetadata(forContainerPath:)` 取得与「文件-应用数据」一致的显示名称，再遍历 `metadataCandidates(container:bundlePath:)` 全部位置读取 `iTunesMetadata.plist` 的 `itemName`/`CFBundleDisplayName`、版本与归属；仍为 Bundle ID 时回退 `wq_container_display_name`。
- 验证：Debug 编译通过；真机残留应用名称显示待验收。

### 6.26.3 应用图标缓存预热与预加载

- `AppIconStore.init` 同步读取 `Application Support/GTGoAppIcons` 中的 PNG 缓存（跳过 `remote-*.img`），填充 `icons`/`requested`，本机应用（App Store/残留）与容器列表首帧即可显示已有图标，不再等列表 `.task` 异步读盘。
- `AppIconStore.storeIcon(_:for:)` 与 `removeIcon(for:)`：支持把本地解析出的图标写入内存与磁盘缓存，并在自定义/还原图标时清除旧缓存。
- `SideloadManager.loadInstalledAppIcon`/`preloadInstalledAppIcons`：本地图标解析后回写 `AppIconStore`（自定义图标除外）；`SideloadHomeView` 增加 `.task(id: installedApps.count)` 预加载独立应用图标，修复侧载独立应用列表每次显示字母占位或延迟加载。
- 验证：Debug 编译通过；真机首次解析后二次进入图标缓存命中待验收。

### 6.26.2 共享文件直接读取与预览修复

- `FileAccess.grantAccess(to:)` 在 `.direct` 模式只检查路径存在，不再调用 `SandboxEscape.grantAccess`；`AppModel(externalContainerURL:title:)` 改用 `FileManager.contentsOfDirectory` 探测直接可读性（覆盖本 App Documents/Application Support/Library/Caches/tmp 与 App Group），仅不可直接读取的外部应用容器才初始化 hotd0g 逃逸。
- 新增 `ExternalBrowserPresentationModifier` / `.externalBrowserPresentation(model:)`（`SharedFilesBrowserView.swift`）：为 `ExternalDirectoryBrowser`、`InstalledAppBundleBrowserView`、`AppDataBrowserView` 的独立 `AppModel` 挂载 `quickLookPreview`、`fullScreenCover` 图片交互预览（`InteractivePreviewView` 注入模型）、资料/分享/错误弹窗与忙碌遮罩，复用主文件区同一套预览。
- 验证：Debug 编译与共享文件/浏览文件回归测试通过；真机共享文件读取速度与预览待验收。

### 6.26.1 子应用修改入口与容器名称图标修复

- 侧载主页 `SideloadHomeView.subAppActionMenu`（行内更多与长按菜单）补齐「修改名称」「修改图标」「修改包名」入口并复用 `SubAppManager.renameDisplayName/updateIcon/renameBundleIdentifier`，新增对应弹窗、相册选图与结果提示；忙碌遮罩同时观察 `subApps.isBusy`。
- `AppContainerIndex.resolveMetadata`：应用组解析新增 `knownGroupTargets`（`photolibraryd`→照片、`com.apple.tv`/`tvappservices`→TV）、`wq_bundle_path_for_id` 应用包路径与 `wq_container_display_name` 直接解析、无匹配时 `readableGroupName` 可读回退；`associatedBundleID` 支持映射到父应用与已知应用集合。
- 扩展数据容器（`Data/PluginKitPlugin`）：通过 `associatedParentBundleID` 将扩展标识逐级回退到父应用 Bundle ID，`AppContainerMetadata.bundleIdentifier` 使用父应用供图标加载（`FileEntry.appBundleIdentifier`），显示名仍保留扩展名称、标识保留扩展 Bundle ID。
- 验证：Debug 编译与回归测试通过；真机应用组名称与扩展图标待验收。

### 6.26.0 独立应用名称与图标自定义（备份与还原默认）

- `SideloadAppCustomizationStore`（`GTGo/Features/Sideload/SideloadAppCustomizationStore.swift`）：首次修改前将当前安装包完整复制备份到 `Documents/GTGoAppBackups/OriginalApps/<UUID>/Original.app`，元数据与 60/120/180 px 自定义图标存放在同目录 `.meta`；`apply(restoreBaseline:)` 在清除或还原自定义时按备份恢复默认名称/图标键与本地化 `InfoPlist.strings`，续签时仅覆盖当前自定义项，避免回退新版应用的图标键或本地化；再写入自定义 `CFBundleDisplayName`/`CFBundleName` 与 `GTGoCustomIcon60x60` 系列 PNG（移除 `CFBundleIconName` 避免 Assets.car 覆盖）。
- `SideloadManager.renameInstalledAppDisplayName` / `setInstalledAppIcon` / `restoreInstalledAppDefaultCustomization`：复制已安装包并应用自定义后进行同 Bundle ID 重签覆盖安装（保留数据容器），成功后更新安装列表、书签缓存与图标缓存；修改包名后迁移自定义记录；`restoreInstalledAppDefaultCustomization` 以当前版本应用搭配原备份名称/图标键恢复默认并删除自定义状态。
- `SideloadSigningService.resignAndInstall` 新增 `skipCustomization` 参数；常规续签/重签/重装自动查找并应用已保存的自定义名称与图标，避免续签后丢失。`SideloadManager.loadInstalledAppIcon`/`loadInstalledAppIconImage` 优先读取自定义图标，避免被 App Store 图标缓存覆盖。
- `InstalledSideloadAppDetailView` 操作区新增「修改名称」「修改图标」「还原默认名称与图标」，通用信息显示自定义摘要；相册选图复用 `IconPhotoPickerPresenter`。
- 验证：Debug 编译与回归测试通过；真机独立应用改名称/图标、备份还原与续签保持待验收。

### 6.25.0 文件搜索、图标补全与缓存入口

- 文件首页：`HomeView`「广铁通搜索」改名「附件搜索」并移入「广铁通2.0」分组；`SearchView` 标题同步改为「附件搜索」。
- 浏览文件：`DeviceFilesRootView` 移除「目录」分组标题与底部访问方式文案，顶部 `.searchable` 全盘搜索框只在回车或点按「搜索」后推入新增 `Route.deviceSearch(String)` → `DeviceSearchView`（后台枚举 /private/var/mobile 与 /private/var/containers 已知容器根，限制 3000 项，不实时搜索）。
- 容器图标与名称：`WQContainerLabels` 增加占位图指纹检测（原始 UIKit 图标与 LS 代理图标返回占位时返回 nil）；`BrowserView` 观察 `AppIconStore`，按容器条目的 Bundle ID 批量加载/缓存 App Store 图标并用 `ContainerServiceIcon` 回退；`AppContainerIndex` 将 AppGroup ID 关联到已安装应用 Bundle ID（显示应用名与应用图标），InternalDaemon 在缺少系统名称时使用可读服务名，应用组未匹配时显示分组图标。
- 本机应用：`scanLeftoverDataApps` 重新读取 `iTunesMetadata.plist` 取名称/版本/归属；`AppIconStore` 记录 lookup 返回的 `trackName` 并暴露 `name(for:)`，本机应用行在名称为 Bundle ID 时显示缓存名称；`InstalledAppsSheet` 图标请求纳入残留数据；`SideloadManager.iconImageFromBundle` 读取前补 hotd0g 授权并增加 WQ 代理图标回退，修复企业应用无图标。
- 共享文件：「其他 GTGo 文件」新增应用图标缓存（GTGoAppIcons）、应用支持（Application Support）、本地缓存（Library/Caches）、临时文件（tmp）。
- 自定义路径与包名修改：`DeviceFilesRootView` 在整机根目录后增加「自定义路径」输入弹窗；`SubAppStore.renameBundleIdentifier` 改写 Info.plist 与 LCContainerInfo/LCAppInfo 保留数据容器实现子应用免重装改包名（`SubAppsSheet` 菜单入口）；`SideloadManager.renameBundleIdentifier` 用新包名重签安装独立应用、复制旧容器数据到新容器、卸载旧应用并更新书库 `signedBundleIdentifier`（应用详情入口）；独立应用签名描述直接显示签名账号邮箱。
- 子应用免重装修改名称与图标：`SubAppStore.renameDisplayName` 同步 Info.plist 的 CFBundleDisplayName/CFBundleName；`SubAppStore.setCustomIcon` 将相册图片渲染为 160px PNG 写入子应用包并更新 `iconRelativePath`；`SubAppsSheet` 菜单/长按菜单新增「修改名称」「修改图标」，相册选择经 `SubAppIconPickerPresenter` 调起；`SubAppManager` 统一更新记录并发布分享目标。
- 子应用窗口按钮置灰：`GTGuestCircleActionButton updateDimming` 在失焦时改用 `systemGrayColor` 半透明圆盘与 `secondaryLabelColor` 图标，保持与左侧三个按钮一致的纯灰度。
- 验证：Debug 编译与 `testFileHomeTitlesAndDeviceFilesBrowser`、`testSharedFilesShowsAllGTGoSources`、`testBundleIDSuffixCheckboxUpdatesTextFieldOnly` 回归通过；真机完整图标/名称、全盘搜索与子应用改名改图标表现待验收。

### 6.24.0 WQ Files 容器标签/名称/图标核心移植

- `WQContainerLabels`（Objective-C，移植 WQ Files `WQAccess.m` / `WQUI.m`）：`container_query` 枚举容器路径到标识映射（60 秒缓存）、xattr `containermanager.identifier` 与 `containermanager.identity` 解析、`LSApplicationWorkspace` data/bundle container 映射、LaunchServices 数据库与 metadata plist 兜底；`wq_container_display_name` 组合 `wq_display_name` 与 `LSApplicationProxy.localizedName`；`wq_container_app_icon` 通过 UIKit 图标 API、`iconDataForVariant:` 与应用包 PNG 加载圆角图标。
- `AppContainerIndex` 改为容器管理器快速映射一次建立、具体目录条目按需解析名称与图标；`FileEntry` 使用标准显示名 + Bundle ID/分组 ID，`BrowserView` 跳过重复目录统计并为容器行异步加载图标。
- 子应用窗口（`GTGuestWindowManager.m`）：Dock 长按菜单按「切换到该应用 / 还原中心小窗 / 隐藏或显示标题栏 / 进入或退出画中画 / 进入或退出全屏（伪独占） / 进入独占模式 / 最大化或还原窗口 / 最小化窗口 / 关闭应用」排序，使用 `GTGuestAction` 为各操作设置标题栏对应 SF Symbol 图标；`switchToFullscreen` 先弹确认框说明会结束其他所有子应用进程，确认后 `performSwitchToFullscreen` 才重启；标题改为胶囊背景 + 右侧 `arrowtriangle.right.fill`，打开布局菜单时旋转 90°，菜单关闭恢复。
- 全局忙碌遮罩：`BusyOverlay` 改为通过 `GlobalBusyOverlay` 在 `UIWindow.Level.alert + 2` 窗口显示，`UpdateInstallingOverlay` 同步升至 `alert + 2`，解决应用详情等抽屉内操作加载弹窗被覆盖的问题。
- 验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testInstalledAppsSelectionControls` 通过；真机容器名称、图标、窗口菜单/独占确认与遮罩层级待验收。

### 6.23.0 共享容器索引、应用名称解析与列表性能

- 共享容器索引：新增 `AppContainerIndex`，懒加载 LaunchServices 容器/应用组/包路径与显示名称，合并 `InstalledDeviceApp` 缓存；`FileService.list` 在打开容器父目录时解析为显示名称、Bundle ID/分组 ID 与缓存体积，写入 `FileEntry` 扩展字段；`BrowserView` 使用标准名称展示、搜索与排序，容器条目跳过逐目录递归统计，加载态使用线性进度条。
- 按需扫描：移除应用启动与侧载页自动全量扫描，本机应用仅在打开抽屉（无缓存）或下拉刷新时扫描；`SideloadManager` 图标改为异步加载/后台预加载并缓存，移除行内同步磁盘/图片解码；扫描精简逐应用元数据与备份读取，残留数据与安装扫描复用共享容器索引。
- 图标修复：`DeviceFilesRootView` 更换缺失/不兼容的 SF Symbols 并增加 `UIImage(systemName:)` 回退，避免空白白板图标。
- 验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testInstalledAppsSelectionControls` 通过；真机容器命名、列表滚动与安装扫描性能待验收。

### 6.22.1 全应用文案精简与自更新提示去重

- 软件更新：`UpdateSheetView` 安装中移除卡片内的重复状态行，按钮改为「安装中…」，详细阶段只保留全局 `UpdateInstallingOverlay`；`AppUpdateService` 同步精简准备更新、打开安装器与安装器选择提示。
- 本机续签：`SideloadManager.renewSelf` 阶段提示压缩为「准备续签 / 获取安装包 / 解析安装包 / 安装中」，`SideloadSigningService`、`SideloadDeviceEngine` 与续签状态/日志文案统一缩短。
- 全应用：精简侧载、子应用、位置、设置、存储、浏览器、人资、快捷指令与错误提示中冗长说明，保留必要操作信息与 UI 测试依赖文案。

### 6.22.0 目录入口合并、应用组访问、商店字段清理与列表性能

- 浏览文件入口：`DeviceFilesRootView` 将四个核心容器、异步检测可访问的系统目录（设备媒体 Media、系统与用户数据 Library、用户数据 mobile、应用与共享容器 Containers、应用包 Bundle/Application、系统数据 Data/System、系统应用组 Shared/SystemGroup、应用包与系统容器 containers）与「整机根目录（/）」合并在同一「目录」分组，整机根目录固定最后；`DeviceStorageService.canBrowseDirectory` 用 `wq_list`/LaunchServices 应用组检测，访问不到的目录不显示，页脚不再显示原始 hotd0g 错误日志。
- 应用组访问：`FileService.list` 对容器父目录增加回退，使用 `wq_list`、`wq_hotdog_list_dir`、`wq_ls_group_folders` 与 `wq_ls_container_paths` 合并 `Shared/AppGroup` 子目录列表，子目录授权失败时用 `FileEntry(limitedDirectoryURL:)` 仍可显示条目，修复应用组文件夹打不开的问题。
- 本机应用界面：排序枚举改为安装日期第一（默认仍是安装日期），商店应用归属摘要仅显示实际存在的 Apple ID/商店区域，不再显示「未知」；详情页签名账号/Apple ID 与商店区域仅在存在时显示。`AppIconStore` 将磁盘缓存读取、App Store 查询、JSON/图片解码移至后台任务并批量发布结果，`InstalledAppsSheet` 仅对 App Store 应用请求图标，显著减少长列表滚动卡顿。
- 验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testInstalledAppsSortMenuStartsWithInstallDate`、`testInstalledAppsSelectionControls` 全部通过并归档新截图；真机应用组目录打开、特殊根目录可用性检测与真实长列表滑动性能待验收。

### 6.21.0 WQ Files 风格入口、快速缓存扫描与包名尾缀勾选

- 浏览文件入口：`DeviceFilesRootView` 改为固定的容器入口页（`navigationTitle("浏览文件")`），直接展示「应用数据（Data/Application）」「应用组（Shared/AppGroup）」「扩展数据（Data/PluginKitPlugin）」「内部守护进程（Data/InternalDaemon）」四项及「整机根目录（/）」，点按即打开对应路径的 `BrowserView`（标题与入口一致），不再启动时枚举根目录、应用容器与共享应用组，消除等待。
- 存储空间快速扫描：`DeviceStorageService.scanCaches` 不再调用 `dataContainers`/`extensionDataContainers` 逐个读取容器元数据，改为直接列举 `Data/Application` 与 `PluginKitPlugin` 容器目录，逐容器 grant 后使用 `gt_measure_directory`（getattrlistbulk）测量 `Library/Caches` 与 `tmp`，仅对合计 ≥64KB 的容器解析 Bundle ID/应用名并生成条目，跳过 GT Go 自身；通过 `DeviceScanProgress` 回调阶段标题、当前应用、完成数/总数与百分比，`StorageOverviewView` 全屏进度页展示进度条与 `completed/total`；清理改用 `gt_purge_directory` 快速清空目录内容。
- 安装时确认包名：`askBundleIDConfirmation` 由 `UIAlertController` 改为 `BundleIDConfirmationView`（overFullScreen 模态卡片）；「快捷加尾缀」变为带方框勾选的选择条目，勾选仅把候选（如 `.GTGoXXXXXX`）填入输入框并反映勾选状态，不自动确认或开始安装，需手动点「确认安装」；取消/确认时关闭弹层并恢复 continuation。DEBUG `GT_SHOW_BUNDLE_ID_CONFIRM` 用于模拟器验证。
- 验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testStorageScansAndCleansAllAppCaches`、`testBundleIDSuffixCheckboxUpdatesTextFieldOnly` 全部通过并归档 4 张截图（浏览文件入口页、缓存扫描进度、包名确认弹窗初始/勾选尾缀）；真机四容器路径浏览、真实扫描性能与真实安装包名确认待验收。

### 6.20.1 无描述文件 App ID 支持注销

- `SideloadAccountApp` 新增 `hasProvisioningProfile`（`profileCount > 0`）与 `canDeleteAppID`（`!isInstalled || !hasProvisioningProfile`）；账户应用长按菜单对没有关联描述文件的 App ID（即使本地检测为已安装，例如随主应用安装的历史扩展 ID）提供「注销 App ID」，仅保留对「已安装且有关联描述文件」项的禁用提示。
- `SideloadManager.deleteAccountApp` 改用 `canDeleteAppID` 校验，不再拦截无描述文件的已安装扩展 ID；确认对话框对无描述文件项提示可直接注销，有描述文件项继续提示相关描述文件失效及需先卸载。账户应用页脚同步说明「长按无描述文件或未安装项可注销 App ID」。
- 验证：iOS 27.2 模拟器 XCUITest `testInstalledExtensionAppIDWithoutProfileCanBeDeleted` 覆盖已安装且无描述文件 App ID 的长按注销、确认提示与列表更新，已通过并归档 2 张截图；真机真实 Developer Portal 注销扩展 App ID 待验收。

### 6.20.0 续签日志、快捷续签目标与应用包内容浏览修复

- 续签日志：`SideloadRenewalLogEntry`（Codable/Identifiable）记录时间、应用名、Bundle ID、动作、触发方式（手动/自动）、成功标记与详情；`SideloadStore` 持久化 `Application Support/Sideload/renewal-log.json`（最多保留 300 条）；`SideloadManager.renewalLogs` 与 `appendRenewalLog`/`clearRenewalLogs` 统一记录 `refreshInstalledAppProfileUnlocked`（本机续签/更新描述文件）、`renewInstalledAppUnlocked`（重签并安装）、`renewItemUnlocked`/`tryRenewUsingDevice`（书库续签）、`renewSelf`（自续签）及指定续签未找到应用的成败结果；设置 → 侧载设置新增「诊断 → 续签日志」入口与 `RenewalLogView`，支持查看列表、二次确认清空与空状态。
- 快捷续签目标：`SideloadManager.quickRenewTargets` 改为合并「书库中已安装应用」与 `managedInstalledSideloadApps`（当前账号签名的已安装侧载应用，含 GT Go 自身/LiveContainer 等），`quickActionTargetTitle` 同步解析已安装应用名称；侧载设置「快捷续签目标」菜单与独立应用列表保持一致。
- 应用包内容首点黑屏：`InstalledAppBundleBrowserView` 改为在 init 中同步创建 `@StateObject AppModel` 并直接渲染访问结果（失败显示原因而非空白）；`InstalledSideloadAppDetailView` 的「浏览应用包内容」改为独立 sheet 呈现，避免在详情 NavigationStack 内嵌套第二个 RouteNavigationStack 导致首次 push 黑屏、返回后第二次才显示。
- 验证：iOS 27.2 模拟器 UI 测试覆盖续签日志查看/清空、快捷续签目标与独立应用一致、应用详情直接打开应用包内容；`testRenewalLogViewAndClear`、`testQuickRenewTargetsMatchInstalledApps`、`testAppDetailBundleBrowserOpensDirectly` 全部通过并归档 4 张截图；真机续签日志持久化与各个真实续签路径待真机验收。

### 6.19.0 整机文件浏览、全机缓存清理与共享文件汇总

- 文件页文案：主页大标题改为「文件」，「最新」分组标题改为「广铁通2.0」；底部 Tab 仍为「文件」。
- 整机根目录浏览：新增 `DeviceFilesRootView` 与 `DeviceStorageService`，首页「浏览文件」和 `gtgo://browse` 均进入整机文件浏览器；优先列出 hotd0g 可达的 `/private/var/mobile`、`Containers`、`Media`、`Library`、`/private/var/containers`，无法访问根目录时仍列出 `Data/Application`、`PluginKitPlugin` 扩展容器与 `SharedGroup` 共享应用组（使用 `SandboxEscape.extensionDataContainers`、`wq_display_name`、`wq_ls_group_folders`），支持搜索应用名称/Bundle ID 与长按复制信息；任意路径进入后复用 `BrowserView`（新增 `Route.titledBrowser` 可指定标题），`FileService` 在列举、统计、简介、预览、分享、搜索与变更操作前对目标路径补 `grantAccess`。
- 全机缓存清理：`StorageOverviewView` 重写为统一扫描所有应用与扩展容器的 `Library/Caches` 与 `tmp`，按占用排序展示名称/Bundle ID/缓存与临时大小，支持多选、全选、重新扫描、查看缓存/容器目录与复制路径；清理仅删除目录内容并保留目录，跳过 GT Go 自身，二次确认后重新扫描并报告释放量/删除项数/受限目录数；保留导出清单与按账户查看入口。
- 共享文件汇总：`SharedFilesBrowserView` 改为多分组入口，汇总共享文件、App Group 分享收件箱、IPA 书库存档、已签应用副本、Documents/GTGoAppBackups、软件源缓存、续签描述文件、子应用与数据、文稿目录，点击进入独立浏览器模型（`ExternalBrowserRouteDestination` 支持 `.titledBrowser` 与可选关闭回调）。
- WQ Files 近期能力评估后移植「新建文件」：`FileService.createFile(in:name:)` / `AppModel.createFile(in:name:)` 与 `BrowserView` 更多菜单「新建文件」，校验名称并拒绝覆盖已有文件；WQ Files 的磁盘占用饼图、同名文件夹合并、永久删除、文件锁定、ZIP64 已在 GT Go 既有文件工具中实现，文本/plist 搜索、全屏图片缩放、Save to Files、行号等未在本版移植。

### 6.18.1 浮层窗口置顶与注销遮罩修复

- 独立浮层窗口：`GTGuestWindowManager` 新增 `GTGuestOverlayWindow : UIWindow`（`windowLevel = UIWindowLevelNormal + 1`）与 `GTGuestOverlayViewController`/`GTGuestOverlayRootView`，`hostViewController` 返回浮层根控制器，所有 `GTGuestWindowController.view` 作为其子视图直接受控层叠；`GTGuestOverlayWindow`、`GTGuestOverlayRootView` 的 `hitTest:withEvent:` 仅返回子视图命中，其余返回 `nil` 使触摸透传给宿主 SwiftUI 窗口；`keyWindow` 跳过浮层窗口，Dock 以 `dockHostWindow` 挂载在浮层窗口内并保持在窗口之上。
- 焦点即置顶：`focusWindowController:` 在浮层根视图的直接子视图上执行 `bringSubviewToFront:`，触碰后台窗口即置顶并高亮操作按钮；修复此前挂载到 `UIHostingController.view` 导致 SwiftUI 警告与背景窗口无法前置的问题。
- 注销 App ID 遮罩：`AccountAppsSheet` 添加 `BusyOverlay(isVisible: manager.isBusy, text: manager.busyText ?? "")` 覆盖整个抽屉，`deleteAccountApp` 的 isBusy/busyText 状态现在显示在抽屉上层，不再被抽屉遮挡。

### 6.18.0 窗口布局菜单、LC 显示比例与 App ID 注销

- 标题布局菜单：`GTGuestWindowController` 为标题增加点击手势与辅助功能按钮语义，弹出 `GTGuestLayoutMenuController`；菜单含半屏（左/右/上/下）与 1/4 屏（左上/右上/左下/右下）八种填充按钮、`UISlider` 显示比例（50%–200%，1% 步进显示）、「还原窗口」「隐藏标题栏」按钮；窄窗口（<320pt）隐藏标题栏六个操作按钮并把它们按原从左到右顺序（关闭/最小化/最大化/独占/伪独占/画中画）加入菜单「窗口操作」行。`applyTileLayout:` 按窗口 bounds 计算半屏/四分之一屏 frame，`layoutContentFrames` 对贴顶布局叠加安全区顶栏，`updateSceneFrameIfNeeded` 让 guest 场景铺满选定区域；标题栏高度压缩为 36pt（`GTGuestHeaderHeight`），按钮保持 28pt 与足够间距。
- 显示比例：沿用 LC 逻辑，`AppSceneViewController.scaleRatio`（0.5–2.0）参与 `updateFrameWithSettingsBlock` 场景逻辑 frame 除法，`applyScaleRatioTransform` 在 hosting API 下以中心锚点/缩放变换将逻辑内容铺满物理窗口（旧路径使用 `sublayerTransform`）；`GTGuestWindowController.setGuestScaleRatio:` 持久化 `GTGuestWindowScale.<identity>` 并触发 `shouldSkipDebounceOnce` 实时刷新；拖动时应用布局随逻辑尺寸自适应重排且视觉填满窗口，不改变窗口 frame。
- 标题栏与 Dock：`titleBarHidden` 独立于 `pseudoExclusive`，隐藏后内容铺满当前窗口；标题菜单「隐藏标题栏」与 Dock 长按「显示窗口标题栏」/「还原到中心小窗」/「还原窗口」互通，`resetToCenterSmallWindow` 恢复标题栏并回到默认中心小窗；Dock 长按操作表在任何状态下都包含切换、还原中心小窗、独占、伪独占、画中画、最小化、最大化/还原、关闭及（隐藏时）显示标题栏。
- 窗口圆角：`SideloadSettingsKeys.windowCornerRadiusEnabled`（UserDefaults `sideload.windowCornerRadiusEnabled`，默认 true）与 `SideloadManager.windowRoundedCornersEnabled`；侧载设置「子应用」新增「窗口圆角」开关，变更后发出 `GTGuestWindowAppearanceDidChange`；`GTGuestWindowController.normalWindowCornerRadius` 返回 14 或 0，`applyNormalWindowChrome` / `refreshWindowCornerStyle` / 伪独占还原统一应用，关闭时四角纯直角。
- App ID 注销：`AccountAppsSheet` 行支持长按上下文菜单，已安装项仅提示需先卸载，未安装项提供「注销 App ID」并经确认对话框二次确认；`SideloadManager.deleteAccountApp(_:)` 用当前账号会话调用 `DeveloperPortal.deleteAppID`，成功后移除列表项并显示提示，失败写入中文错误。

### 6.17.13 闪退修复、窗口状态记忆与书库整理

- 应用信息/描述文件闪退：`InstalledAppInspector.localizedFieldName` 的字段映射字典移除重复的 `CFBundleLocalizations` 键；`InstalledAppPlistView` 与 `InstalledAppProfileDetailView` 在真机 Info.plist/描述文件数据下正常渲染（已通过模拟器 UI 回归测试）。
- 子应用窗口三态记忆：`GTGuestWindowManager` 用单一 `GTGuestWindowState.<identity>` 持久化 `small` / `maximized` / `pseudo`；`buildUIInHostViewController:` 在窗口创建后恢复上次状态，`toggleMaximize`、`setPseudoExclusiveMode:` 与 `cleanupWindow` 同步持久化。多个窗口可同时保持伪独占；Dock 点按只调用 `bringWindowToFrontForContainer:` 不改变伪独占，长按 Dock 菜单追加「退出伪独占模式」。
- IPA 书库整理：`SideloadHomeView.body` 顺序调整为独立应用、子应用、应用管理、软件源、IPA 书库；`installedRow` 长按菜单移除「从 IPA 书库删除」，仅未安装的 `libraryRow` 保留删除书库操作。
- 续签本机 GT Go：`SideloadSettingsView.selfRenewSection` 改调 `SideloadManager.refreshSelfProfile()`，仅执行描述文件刷新与 misagent 安装，不重新签名或覆盖安装宿主应用包。
- 快速刷新安装判定：`scanManagedSideloadAppsFast` 仅在自身、LaunchServices 路径、代理名称/路径信息、仍存在的上一版本地路径或 DEBUG 演示数据存在时才纳入独立应用；仅存在于 IPA 书库/备份/SideStore 缓存的未安装项不再误显示为已安装。

### 6.17.12 IPA 书库分离与快速刷新信息补全

- 导入 IPA 图标：`extractIconData(fromIPAAt:)` 先通过 `iconImageFromBundle`（Bundle/Assets.car）提取并输出 PNG，再回退 APK 内松散 PNG；`importIPA`、`importIPAFromLink` 入库后调用 `cacheIconFromStoredIPA` 写入 `AppIconStore`，安装后独立应用立即显示图标。
- 已安装书库行统一：`librarySection` 对已安装书库条目改用 `installedRow`（显示已安装/有效期并复用完整长按菜单），未安装条目留在「IPA 书库」；`installedRow` 长按菜单补充重新签名、重新安装与从 IPA 书库删除。

- 列表拆分：`SideloadHomeView.installedLibraryItems` 仅保留 `manager.installedApp(matching:) != nil` 的书库条目并显示「已安装」行；`uninstalledLibraryItems` 独立渲染为「IPA 书库」Section；`libraryRow` 未安装时固定显示「安装」并调用 `requestInstallChoice`，不再因残留 `expirationDate` 显示续签；长按菜单对未安装项提供安装与从书库删除。
- 全部续签筛选：`SideloadManager.libraryItemIsInstalled` 按书库条目 bundleIdentifier/signedBundleIdentifier 与 installedApps 匹配；`renewAll(force:)`、`dueItemIDs`、`scheduledItemIDs` 均只处理已安装书库条目，避免把未安装 IPA 一起续签/安装。
- 快速刷新信息补全：`SideloadStore.appBackupURL` 增加目录大小写不敏感回退；`scanManagedSideloadAppsFast` 汇总安装路径、`wq_bundle_path_for_id`、已签副本与 SideStore 缓存 App.app，读取 Info.plist 的名称/版本作为代理回退，并对全部候选路径及 RefreshedProfiles 读取描述文件取最新到期时间；修复 LiveContainer 名称显示为完整 Bundle ID、版本「—」、到期缺失。

### 6.17.11 对齐 SideStore 真实 Refresh / Resign / Reinstall

- SideStore 源码核对：`RefreshAppOperation` 仅 `installProvisioningProfiles`（minimuxer misagent）并更新数据库/缓存描述，不重签也不上传应用包；`Resign` 流水线为 stageApp（本地缓存）→更新证书→fetchProvisioningProfiles→resignApp→sendApp/installApp；`Reinstall` 使用 install 流水线（downloadApp/原始 IPA→完整签装）。
- GTGo Refresh：`SideloadDeviceEngine.installProvisioningProfiles` 通过 `misagent_connect_rsd` + `misagent_install` 安装描述文件；`SideloadSigningService.fetchFreshProvisioningProfilesForRefresh` 为已注册主/扩展 App ID 下载新描述（不创建 App ID、不重签）；`refreshInstalledAppProfileUnlocked` 保存 `Sideload/RefreshedProfiles/<bundleID>.mobileprovision`，更新 installedApps/library 到期时间与缓存，不重装应用；`renewInstalledApp`、`refreshSelfProfile`、已安装书库项续签与自动/定时/快捷指令续签均走该路径。
- GTGo Resign：`resignInstalledApp`/`renewInstalledAppUnlocked` 使用当前安装包、本地已签副本或 SideStore 缓存应用重新签名并覆盖安装；`reinstallInstalledApp` 优先使用 IPA 书库原始 IPA（`renewItem`），缺失时回退本地副本；详情页三按钮对应 Refresh/Resign/Reinstall；明确版本检查自更新仍由 `renewSelf` 独立处理。
- 描述文件显示：`installedAppProfileDetails`、快速刷新、`applyingLocalBackupMetadata` 同时考虑 `RefreshedProfiles` 与安装包内描述并取到期时间更新者；避免 Refresh 后仍显示旧 embedded 描述。

### 6.17.10 配置页闪退、秒显缓存与续签/重装区分

- 配置查看器防崩溃：`InstalledAppPlistView` 改为 `init(title:plist:)` 阶段生成 `InstalledAppPlistRow`（纯 String id/title/rawKey/value），不再把 `[String: Any]` 或递归对象传入 SwiftUI 视图，移除列表中的 textSelection；`InstalledAppInspector.summaryValue` 增加 depth ≤ 5、数组最多 20、字典最多 6 键与长度上限。
- 快速刷新 canonical ID：`scanExternalCachedStoreEntries` 映射记录真实 `bundleID`；`scanManagedSideloadAppsFast` 建立 lowercase→canonical 映射，用原始大小写 Bundle ID 调 `gt_ls_proxy_info`、解析安装路径、查询 `AppBackups` 与 SideStore 缓存，修复 LiveContainer 显示小写包名/版本横线/到期缺失。
- 独立应用秒显：新增 `managed-sideload-cache.json` 持久化轻量侧载列表；`reloadFromDisk` 在全量缓存不可用或关闭本机应用管理时同步读取；关闭开关时先载入内存缓存再异步快速刷新；`refreshManagedSideloadAppsFast` 完成后回写该缓存。
- 续签与重新安装语义：`renewInstalledAppUnlocked` 不再优先跳转书库 IPA，`renewSourceURL` 顺序为已安装包→本地已签副本→SideStore 缓存（保持当前版本，仅更新描述并重签覆盖）；新增 `reinstallInstalledApp` 优先使用书库原始 IPA，否则回退本地副本；详情操作改为「刷新 / 续签（更新描述）」「重新安装（原始 IPA / 本地副本）」，移除重复「重新签名」。

### 6.17.9 独立应用描述文件快速定向刷新

- 缓存风险与修复：全量扫描缓存仅保留上次结果；新增 `SideloadManager.refreshManagedSideloadAppsFast()` 在启动/前台/SideloadHomeView 任务/toggle 切换时刷新侧载独立应用，不依赖全量设备扫描。
- 刷新数据源：候选 Bundle ID 来自自身、`library`（含 signedBundleIdentifier）、已扫描侧载应用、`SideloadStore.appBackupBundleIDs()` 与 SideStore App Group `Apps` 缓存；`scanManagedSideloadAppsFast` 对每个候选读取实际安装包 embedded.mobileprovision、SideStore 缓存目录 `ProvisioningProfiles/*.mobileprovision`、缓存 App.app 描述与 AppBackups 描述，按最新到期时间选取并更新 `profileExpiration`、团队、名称/版本、图标与 owner；全量扫描结果仍可合并，但旧缓存仅在最后兜底。
- 关闭本机应用管理后的行为：`installedAppManagementEnabled=false` 时不再扫描 68/81 个全量应用，但 `refreshManagedSideloadAppsFast` 仍运行并把轻量侧载列表放在 `installedApps` 中，`managedInstalledSideloadApps` 因此继续显示独立应用与实时描述；侧载设置 footer 改为「关闭全量扫描，仅快速刷新独立应用。」

### 6.17.8 本机应用性能、开关与汉化修复

- 修复打开本机应用卡死：`InstalledAppsSheet.task` 仅在 `installedApps.isEmpty` 时调用 `refreshInstalledApps()`，避免每次打开重新走 installation_proxy/体积统计；`SideloadManager.installedAppIcon` 增加内存缓存，App Store 应用只走 `iconPath`/AppIconStore 异步多区域图标，不再同步解析系统 Bundle 或扫描 SideStore 缓存；仅侧载应用按已签副本、安装路径、SideStore 缓存顺序提取 Assets.car。
- 本机应用管理开关：`SideloadSettingsKeys.installedAppManagementEnabled`（默认 true）与 `SideloadManager.installedAppManagementEnabled`；侧载设置增加 `Toggle("本机应用管理")`；关闭时清空内存 installedApps、取消扫描、清空外部/图标缓存并隐藏侧载页本机应用入口；`reloadFromDisk`/`refreshInstalledApps`/`managedInstalledSideloadApps` 均受开关控制。
- 升级后描述文件恢复：`applyingLocalBackupMetadata(to:)` 从本地已签副本 `AppBackups/<bundleID>/App.app` 读取 embedded.mobileprovision 与图标，在 `reloadFromDisk` 缓存加载和 `applyInstalledAppMetadata` 扫描合并时自动补齐 `profileExpiration`/`teamIdentifier`/`iconPath`/`iconName` 并回写缓存；详情页到期回退解析后的 profile.expirationDate，修复升级后 LiveContainer 描述文件失效。
- 全面汉化与精简：应用详情、描述文件详情、配置查看器、扩展详情、资源与操作区全部改为中文标题/字段；`InstalledAppInspector.localizedFieldName` 映射常用 Info.plist 与描述文件键（保留原始键小字）；各页 footer 精简为单行说明。

### 6.17.7 SideStore 风格应用详情与操作

- 新增 `InstalledAppInspector.swift`：`InstalledAppProfileDetails`/`InstalledAppExtensionInfo`/`InstalledAppInspection` 解析 embedded.mobileprovision（名称、UUID、团队名称/ID、Application ID、创建/到期时间、Platform、登记设备数、get-task-allow 与原始字段）、Bundle Info.plist、`PlugIns/*.appex` 扩展；视图含 `InstalledAppProfileDetailView`/`InstalledAppProfileSheet`、`InstalledAppPlistView`（全部键值、可选中）、`InstalledAppExtensionDetailView`、`InstalledAppBundleBrowserView`/`InstalledAppBundleSheet`（复用 `AppModel(externalContainerURL:)` 与 `BrowserView` 浏览应用包内容）。
- `SideloadManager.installedAppBundleURL(for:)` 按安装路径→本机已签副本 `AppBackups/<bundleID>/App.app`→SideStore 缓存解析可读应用包；`backupInstalledApp(_:)` 用 `ZipWriter.zip` 异步导出已签应用包到 `Documents/GTGoAppBackups/<名称>-<版本>.zip`。
- `InstalledSideloadAppDetailView` 重写为 SideStore 风格：应用头部、General Metadata（状态、版本、签名账号、商店区域、团队名称/ID、有效期、刷新/安装时间、可执行文件、Application ID）、Provisioning Profile（已重签）导航、Info.plist（已重签）导航、App Extensions、Resources（浏览应用包内容/查看数据文件夹）、操作（打开应用、刷新/续签、重新签名、本地副本重新安装、备份应用包 ZIP、卸载）。
- `InstalledAppsSheet` 长按菜单与省略号菜单、`SideloadHomeView.installedRow` 长按菜单新增「应用信息」「描述文件」「浏览应用包内容」「备份应用包」等入口并绑定对应 sheet；未移植依赖电脑调试器的 JIT 附加、需目标 App 支持 alternate icon 的换图标，以及 SideStore 专属的停用操作。

### 6.17.6 商店归属、区域图标与本机应用长按启动

- 商店账户/区域解析：`WQCompat.gt_ls_proxy_info` 通过 `bundleURL` 记录 `bundlePath`，新增 `storeFront`/`storeFrontIdentifier`/`storefrontId`/`storefront` 与 Apple ID/DSID selector 和 KVC 回退，并先尝试 selector 调 `iTunesMetadata`/`_iTunesMetadata`/`storeMetadata`；`GTMetadataSerialize` 增加 appleAccountName/appleIdEmail/purchaserEmail/storefrontId 等 commonKeys，并在有字段时附加 `description` 供邮箱正则兜底。`SideloadManager.metadataCandidates` 覆盖数据容器、Bundle 父目录与 `.app` 内，以及 `/private/var/(mobile/)?containers/Bundle/Application/<UUID>/iTunesMetadata.plist`；`readStoreMetadata` 一次返回 owner/storeFront；`inferOwnerAppleID` 去除键名前导 `_` 并支持邮箱提取；`inferStoreFront` 解析 `storeFront` 字段。`InstalledDeviceApp.storeFront` + `AppStoreRegion` 在 Apple ID 未知时显示「商店 · 中国区（143465）」等区域信息，详情显示「商店区域」行。
- 商店图标多区域回退：`AppIconStore.lookupCountries()` 按当前区域、`cn`、`hk`、`tw`、`us`、`th`、`jp`、`kr`、`sg`、`gb`、`ca`、`au`、`de` 等顺序逐区查询，已找到的 Bundle ID 从待匹配集合移除；网络请求失败时停止后续地区，避免离线时多倍等待；图标仍按 Bundle ID 缓存。
- 本机应用长按打开：`InstalledAppsSheet` 全部应用行新增 `contextMenu` 与省略号菜单「打开应用」，调用 `SideloadManager.openInstalledApp` 经私有 LaunchServices 打开；独立应用列表已安装/书库行与详情操作区同步支持。

### 6.17.5 快捷指令后台化、状态返回与续签图标修复

- 快捷指令运行时模式：13 个 `AppIntent` 均声明 iOS 26+ `supportedModes = [.background, .foreground(.immediate)]`（默认后台，关闭「运行时显示」），`openAppWhenRun` 保持编译期常量以满足 AppIntents 元数据导出；`AppIntent.gtgoRunsInBackground` 读取 `systemContext.currentMode`；界面类动作在后台直接返回 `false` 与「请开启运行时显示」提示，不产生界面跳转；前台模式继续经 `AppRouter.enqueue`。
- 续签与安装后台化：`RenewSideloadedAppsIntent.perform` 标记 `@MainActor`，调用 `SideloadManager.renewForShortcut(bundleID:)`（`renewAll(force:true,silent:true)` 或 `renew(appID:silent:true)`），不触发信任引导/弹窗；`InstallIPAIntent` 后台用 `autoInstall: true` 导入并排队安装，前置校验未登录 Apple ID/未配对时返回失败，前台才 `requestInstallChoice`；所有快捷指令 `perform` 返回 `IntentResultContainer<Bool, Never, Never, IntentDialog>`，布尔值可供「如果」判断。
- 长按打开应用：`SideloadManager.openInstalledApp(_:)` 经私有 `LSApplicationWorkspace.openApplicationWithBundleID:` 打开已安装应用；独立应用列表 `installedRow`/`libraryRow` 长按菜单和 `InstalledSideloadAppDetailView` 操作区新增「打开应用」。
- 续签有效期保留：`SideloadStore.loadInstalledAppsCache` 兼容 v3/v4 避免升级强制重扫；`refreshInstalledApps` 记录上次 `installedApps`，扫描结果经 `mergingPreviousMetadata` 保留旧 `profileExpiration`/`iconPath`/`iconName`/`teamIdentifier`；`enrichInstalledAppsMetrics` 在系统安装包读取不到描述文件时回退 `SideloadStore.appBackupURL` 的 embedded.mobileprovision 与图标信息；续签成功路径继续写回 installedApps 缓存。
- 已安装图标：`SideloadManager.installedAppIcon(for:)` 依次解析安装路径、已签副本与 SideStore App Group/Application Support 缓存的 `App.app`（`Bundle(path:)` + `UIImage(named:in:)` 读取 Assets.car 图标，再回退目录内 PNG），最后回退 `AppIconStore`；缓存外部 bundle 查找结果避免列表渲染重复扫描；`iconImage(for:)` 与 `InstalledAppsSheet` 统一改用该方法。

### 6.17.4 信任跳转、自身版本与续签有效期修复

- 信任设置跳转：`SideloadManager.openTrustSettings()` 先通过私有 `LSApplicationWorkspace` 的 `openSensitiveURL:withOptions:`（回退 `openURL:withOptions:`）尝试 `prefs:root=General&path=ManagedConfigurationList`、`settings-navigation://com.apple.Settings.General/vpnAndDeviceManagement` 及完整标识、`App-prefs:root=General&path=VPN`/`vpnAndDeviceManagement`；iOS 27 对第三方子页面深链受限时回退 `App-prefs:root=General`（只进入设置通用入口，避免旧 `ManagedConfigurationList` 落点误跳「设置 → App」列表），仍保留公开 `UIApplication.open` 兜底。
- GT Go 自身版本：`InstalledDeviceApp.version`/`shortVersion` 改为可变；`SideloadManager.applyingCurrentAppVersion(to:)` 对自身 Bundle ID 条目始终写入 `Bundle.main` 的 `CFBundleShortVersionString`/`CFBundleVersion`，在 `reloadFromDisk` 读取缓存及 `applyInstalledAppMetadata` 扫描合并时生效，并把修正写回缓存；`installedAppsCacheVersion` 3→4 使旧安装列表缓存失效重扫。
- 续签到期时间持久化：`renewItemUnlocked` 在 `resignAndInstall` 成功后按 `result.signedBundleIdentifier`/原与已签 Bundle ID 找 installedApps 条目写入 `profileExpiration` 并保存缓存；`renewSelf` 同样写回自身条目；`applyInstalledAppMetadata` 在 installedApps 无到期时间时回退匹配书库条目 `expirationDate`，修复书库内应用（如 LiveContainer）续签成功但重启后显示「未读取到描述文件」。

### 6.17.3 多窗口焦点、导航与图标修复

- 多窗口焦点：`GTGuestWindowManager.focusedController` 跟踪当前焦点；`GTGuestWindowManager.focusWindowController:` 置顶并重排 `GTGuestWindowRootView.hitTest` 观察触摸（异步聚焦），各操作按钮入口先 `focusSelf`；`setFocused:` 将左侧关闭/最小化/最大化 tint 切为 `systemGray3Color`，右侧 `GTGuestCircleActionButton.forcedInactive` 同步置灰；最小化/关闭自动把焦点交给下一个可见窗口，后台窗口操作按钮点击后该窗口置前、原窗口变灰。
- 续签扩展前缀：`resignAndInstall(preserveBundleIdentifiers:)` 读取源 Info.plist `sourceMain`，扩展 ID 若已以目标主包名为前缀则保持，若以源主包名为前缀则替换前缀，否则按与目标主包名的公共点分前缀取扩展后缀映射为 `newMain.<后缀>`；只复用已有扩展 App ID 描述文件，否则使用主描述文件，不创建扩展 App ID。
- 应用容器/共享文件浏览：`BrowserView` 新增 `onOpenRoute` 回调与 `navigate(to:)`，独立弹层改用 `CompatRouteNavigationStack(path:)` + `ExternalBrowserRouteDestination`，解决只能显示目录列表、点击文件夹/文件无响应。
- 软件源图标：`AppIconView` 支持 `fallbackColor` 使用 `AltStoreApp.tintColor`；`SideloadManager.extractIconData(fromIPAAt:)` 在源码下载校验后解包 IPA 提取主图标并经 `AppIconStore.storeIconData` 写入内存与磁盘缓存。
- Dock 圆角：`applyDockWidth...` 展开态 `cornerRadius = min(width/2, 11.0)`，与应用图标 34pt/9pt 圆角比例一致；折叠态保持 `min(width,height)/2`。
- 桌面快捷方式直达：`AppRouter.handleExternalURL` 解析 `gtgo://subapp?bundle-id=&mode=` 为 `launchSubApp` 并立即置 `isLaunchingSubApp`；`RootView` 在空白遮罩下仍监听 `router.pending` 并在首次出现时消费，`GTGoApp.startSubAppFromPending` 直接调用 `SubAppManager.launch`（不切 Tab、不设置 `showSubAppsSheet`、不读取已删除的 `pendingSubAppLaunch`），失败经 `subAppLaunchError` 弹窗；`SubAppsSheet.launch` 先按模式启动遮罩并 `dismiss()`，再异步准备，独占模式由 `GTGuestRuntime.relaunchIntoGuest` 进入 guest。WebClip 描述文件由 `SubAppHomeShortcut` 生成：外层 `Configuration` 载荷（`ConsentText`、`PayloadIdentifier`、随机 UUID、`PayloadOrganization=GT Go`、`PayloadRemovalDisallowed=NO`）内嵌 `com.apple.webClip.managed`（`Label`、180×180 PNG `Icon`、`URL=gtgo://subapp?bundle-id=<bid>&mode=<fullscreen|window>`、`FullScreen=true`、`IgnoreManifestScope=true`、`Precomposed=false`、`IsRemovable=true`），经本机回环 HTTP + `SFSafariViewController` 触发系统安装提示。
- 子应用菜单与图标导出：「复制 Bundle ID」写入 `UIPasteboard` 并提示；「保存应用图标」由 `SubAppIconSaver` 以 `.addOnly` 请求相册权限，经 `PHPhotoLibrary.performChanges` 保存 `PHAssetChangeRequest.creationRequestForAsset(from:)`，未授权/失败给中文提示；SubAppsSheet 与侧载页子应用行菜单均提供。
- 安装 IPA 快捷指令：`InstallIPAIntent`（iOS 16+ AppIntent，`openAppWhenRun`）提供可选 URL（http/https 下载链接）与可选 `IntentFile` 参数；传入文件时落临时 .ipa 调 `SideloadManager.importIPA(autoInstall:false)`，传入链接调 `importIPAFromLink(autoInstall:false)`，随后 `requestInstallChoice` 弹出独立应用/子应用选择，缺输入或非 .ipa 抛出中文 `InstallIPAIntentError`。

### 6.17.2 界面与功能补强

- 应用管理：`InstalledAppsSheet` 顶部改为原生 `Picker(...).pickerStyle(.segmented)`；筛选区合并为单行横向 `ScrollView` 液态玻璃胶囊菜单（渠道、归属、排序、升降序图标按钮，`nativeGlassButtonStyle().controlSize(.small)`）。
- 软件源安装：`SideloadSourceAppDetailView` 按钮改为「安装」，`SideloadManager.downloadSourceApp` 返回条目 ID，下载校验后返回宿主并直接调用 `requestInstallChoice` 弹出独立应用/子应用选择，不再要求先到书库二次操作。
- App Store 归属：`Hotdog.m` 支持 `/private/var/containers`（Photos 6 级回溯 + LocalStorage fid）读取 `Bundle/Application/<UUID>/iTunesMetadata.plist`；`SideloadDeviceEngine.appleIDString` 先邮箱后 DSID 解析多层 downloadInfo/AccountInfo；`SideloadManager.inferOwnerAppleID` 优先邮箱再 DSID；`WQCompat` 账户键增加 KVC 回退。
- 真实画中画：`GTGuestPiPManager` 使用 `AVPictureInPictureVideoCallViewController` + `AVPictureInPictureControllerContentSource`，`minimizeWindowPiP` 隐藏宿主小窗并将 `AppSceneViewController.contentView` 迁入画中画内容视图，`AppSceneViewController.setBackgroundNotificationEnabled:NO` + `shouldIgnoreSceneUpdates=YES` 保持后台运行，PiP 停止后恢复窗口与 scene 更新；`Config/Info.plist` UIBackgroundModes 增加 `audio`；移除窗口 PID/缩放菜单；右侧按钮直接调用画中画。
- 窗口按钮与最大化：右侧三个圆形按钮（从左到右：独占 viewfinder、伪独占 rectangle.inset.filled、画中画 pip.enter/exit 最右）由 `GTGuestCircleActionButton` 绘制圆底并监听 tintAdjustmentMode 与左侧按钮同步置灰；伪独占按钮从 Dock 移除，Dock 仅应用图标 + 应用列表，点击伪独占窗口的 Dock 图标可还原窗口；最大化窗口 frame 铺满 self.view.bounds，header 高度 44+safeArea.top 覆盖状态栏并同色，`viewSafeAreaInsetsDidChange` 重新布局。

### 6.17.2 既有应用续签包名保持

- `SideloadSigningService.resignAndInstall` 新增 `preserveBundleIdentifiers`：既有应用续签/覆盖安装时主 Bundle ID 严格使用 `overwriteTargetBundleID ?? item.bundleIdentifier`，仅查找并复用已注册 App ID（找不到报错而非创建新 ID 或加尾缀）；扩展 Info.plist 包名不改写、不调用 `resolveAppID` 创建扩展 App ID；已注册扩展复用原描述文件，未注册扩展由主描述文件签名（SideSign 扩展 profile 回退 `profiles.first`，等同 SideStore 的 Use Main Profile）。
- 手动续签/覆盖且目标已安装时跳过 `askBundleIDConfirmation`；续签成功后清理旧版逻辑为扩展推导出的 `.GTGoXXXXXX` 冗余 App ID；`renewInstalledAppUnlocked`、`tryRenewUsingDevice` 覆盖分支与 `renewSelf` 均启用包名保持。

### 6.17.1 小窗、快捷方式、反检测与续签补强

- 小窗顶栏：仿 macOS 左侧关闭/最小化/最大化三个圆形按钮，标题居中；右侧蓝色圆形四角方形线条独占按钮与感叹号圆形更多按钮（子应用列表独占模式图标同步为 `viewfinder`）；右下角缩放手柄改为贴角半透明小弧形；Dock 收缩竖条可点击展开、展开态无「全部最小化」按钮，「我的应用」执行全部最小化并进入侧载页；窗口根视图按活动窗口矩形透传触摸，修复背后窗口操作栏不可操作；应用快捷菜单「应用列表」及 `gtgo://applist` 同样先最小化所有小窗。
- 桌面快捷方式：`SubAppHomeShortcut` 生成 LC 风格 WebClip（`FullScreen`/`IgnoreManifestScope`/`PayloadUUID`/`ConsentText` 等），`SubAppShortcutPresenter` 通过本地回环 HTTP 服务（`LocalProfileServer`）在 `SFSafariViewController` 提供 `application/x-apple-aspen-config`，系统弹出允许下载配置描述文件提示；允许后提示「已下载描述文件」，到设置安装即可，避免 iOS 27 data URL 导致 SFSafariViewController 异常。
- 子应用兼容性防护：`SubAppRecord` 新增可选 `spoofSDKVersion`/`hideInjection`/`useHostBundleId`/`noTweakLoaderInject`（默认开启 SDK 伪装与隐藏注入）；`GTGuestRuntime.prepareGuestBundle` 解析 Mach-O `LC_BUILD_VERSION`/`LC_VERSION_MIN_IPHONEOS` 写入 `spoofSDKVersion`，`LCBootstrap` 清理 `__CFBundleIdentifier`/`__CFBundleName`，`GTGuestWindowManager`/`LCBootstrap` 支持隐藏注入与不注入 TweakLoader（`LCPatchRevision` 重置后重写加载命令并重签，运行时 dlopen 加载）；`SubAppViews` 提供「兼容性防护」设置页。
- 本机应用续签：`SideloadStore` 新增 `AppBackups/<bundleID>/App.app`；`resignAndInstall` 签名后保存副本；`renewInstalledAppUnlocked` 通过本地缓存、授权后的已安装包路径、SideStore 共享 App Group / Application Support Apps 缓存解析来源，不再强制要求书库 IPA；覆盖安装沿用旧 Bundle ID 与数据容器。
- 软件源图标：`AppIconStore` 新增 `remoteIcons` 与 `loadRemote`，按软件源描述 `iconURL` 并发下载并磁盘缓存；软件源列表、源应用列表、源应用详情优先显示远程图标并回退 App Store 查询图标/文字占位。

### 子应用（6.12+）

- 安装方式：IPA 导入后选择「独立应用」或「子应用」。独立应用沿用 Apple ID 重签/安装流程；子应用保留 IPA 内原始 `CFBundleIdentifier`，不注册 App ID、不生成描述文件、不占用签名配额。
- 存储与运行：子应用解包至 `Library/Application Support/SubApps/Documents/Applications`，数据容器在 `.../Documents/Data/Application/<UUID>`；GT Go 内置 LiveContainer 运行时（TweakLoader、guest 引导、GTLiveProcess 扩展、同团队证书签名）加载，不依赖外部 LiveContainer App；子应用签名使用证书 DER + 私钥 DER 直接创建 `SecIdentity`（`SecIdentityCreate`），避免自建 PKCS#12 被 Security 框架拒绝。
- 启动：全屏模式重启自身进入 guest；小窗口模式（iOS 16+）通过内置 GTLiveProcess 扩展在独立进程运行，并由 GT Go 悬浮窗口承载（拖动、缩放、最大化、关闭、切换全屏）；iOS 15 仅全屏。
- 深链与快捷指令：`gtgo://subapps` 进入子应用列表；`gtgo://subapp?bundle-id=<Bundle ID>&mode=fullscreen|window` 启动指定子应用；快捷指令「打开子应用列表」「启动子应用」；应用快捷菜单可选「应用列表」，可从任意状态强制直达列表（全屏子应用运行中触发时先弹窗确认是否中断）；可从任意状态直达列表或按 Bundle ID 启动。
- 安全/证书：真机 guest 加载要求签名证书与 GT Go 同团队（GT Go 侧校验团队；可在需要时通过开发者门户复用/签发证书，不创建 App ID）；模拟器使用临时签名验证。
- 书库与重复安装：子应用安装成功后自动从独立应用（IPA 书库）移除并删除对应 IPA 文件，避免误点再次独立安装占用 Apple ID 名额；安装前检测相同 Bundle ID 并让用户选择覆盖安装（更新，沿用原记录与数据容器）或全新安装（生成新 `.GTGoXXXXXX` Bundle ID 与独立数据容器，可与原版本共存）；子应用段不再提供「管理子应用」抽屉入口，操作直接外置在子应用行菜单/长按（以及深链抽屉兼容）：点按按子应用默认启动方式启动（默认窗口模式，可在侧载设置切换默认启动方式为独占模式/窗口模式）；行菜单/长按提供独占模式启动、窗口模式启动、添加到主屏幕（先选择窗口模式或独占模式，自动生成带自定义图标的 WebClip 配置描述文件 `gtgo://subapp` 深链并弹出清晰操作引导，再经系统分享面板保存/安装）、复制深链与删除；重复安装时清理指向旧宿主容器的失效 `tmp` 符号链接后重建数据目录。

## 8. 版本号规范

格式：`主版本.次版本.修订号-beta.构建号`（未指定为正式版时保留 `-beta.构建号` 标记）。

| 变更类型 | 规则 | 示例 |
| --- | --- | --- |
| 大范围重构、重磅独立新功能 | 主版本 +1，次版本与修订号归 0 | `1.x.x` → `2.0.0` |
| 新增小功能 | 次版本 +1，修订号归 0 | `1.0.x` → `1.1.0` |
| 无新增功能，仅界面完善、修复、优化 | 修订号 +1 | `1.0.0` → `1.0.1` |
| 每次构建 | 构建号始终 +1 | `-beta.8` → `-beta.9` |

- 未经明确指定为正式版时，版本号保持 `beta` 标记（`CFBundleShortVersionString` 与 `MARKETING_VERSION` 一致）。
- 构建号（`CURRENT_PROJECT_VERSION` / `CFBundleVersion`）只增不减，不随版本重置。
- 发版时同步写入一致的值与构建号：`GTGo.xcodeproj` 的 `MARKETING_VERSION`、`CURRENT_PROJECT_VERSION`，README 的版本段落，以及 `ATTENDANCE_ANALYSIS.md` 的版本表。
- 分发源统一为仓库根目录 `appcast.json`（AltStore / SideStore 源格式）：`apps[].versions` 保留全部历史版本，`apps[].releaseTracks` 拆分为 `stable`（正式版）与 `nightly`（测试版），正式版置顶且 SideStore 默认只读正式版轨道；应用内 `AppUpdateService` 读取同一文件，按「采用测试版本」设置选择正式版或测试版候选。5.x 默认读取 `main` 分支 appcast，6.x 默认读取 `gtgo-side` 分支 appcast；两分支的 `nightly` 轨道保持 5.x / 6.x 测试版并集并按语义版本号降序，保证启用测试版更新时可发现 6 系列新版本。`tools_hub` 评论区只保留该文件的 raw 链接，由工具站抓取渲染，不再单独维护一份源 JSON。
- IPA 命名统一为 `GTGo-标记-版本号-构建号.ipa`：标记取 `beta`（未指定正式版）或 `release`，版本号为不含标记的主.次.修订（如 `1.3.3`），构建号为 `CURRENT_PROJECT_VERSION`。例：`GTGo-beta-1.3.3-19.ipa`。
- Release 发布包关闭代码覆盖率（`ENABLE_CODE_COVERAGE=NO`）、开启部署后处理并显式 `strip -S -x`，同时剔除仅 DEBUG 使用的 `DemoContainer` 及相关平铺副本；打包使用 `zip -9`。`Vendor/idevice` 静态库按上游默认 `opt-level="z"` / LTO / `panic="abort"` 构建，无额外体积优化空间。
- 每次版本更新只需完成当前最新 iOS（iOS 27 系列，如 iOS 27.2）模拟器界面/功能测试（2026-12-26 起不再要求 iOS 15.5 界面测试），将测试报告与截图上传到专用静态测试网站（https://gtgo-test-reports-x4p3ztbu5ya.qoder.website）；网站需支持版本号切换与历史报告归档，测试记录上传后方可发布更新。

## 9. 提交前检查清单

- [ ] 新增入口是否已合并进现有按钮/菜单？是否引入了重复按钮？
- [ ] 是否出现了超过一行的说明文字或教学式长句？
- [ ] 是否使用了自定义背景、循环动画或大面积材质？
- [ ] 新页面是否使用原生 `List` / 系统控件？
- [ ] 设置页是否只按功能分组、未混入说明文案或教学式长句？
- [ ] 新增或修改的页面是否已在浅色、深色两种外观下逐页检查（背景、文字、图标、缩略图）？
- [ ] 版本号与构建号是否按规范更新？
- 小窗子应用按 LC 风格布局：顶部左侧为独占模式按钮（防误触置于最左）、标题下拉菜单（PID/复制 PID/启用或退出画中画模式/缩放比例 0.6–1.4 滑块）、右侧最小化/最大化/关闭；标题栏可拖动移动窗口，右下角手柄缩放；最大化时窗口占满除顶部操作栏外区域；画中画为紧凑悬浮窗口；右侧贴边 Dock 使用圆润液态玻璃胶囊（连续圆角），默认展开数秒后自动收缩为约 8×50 低透明度竖条，竖条上向内滑动展开、上下拖动调整位置、横向拖动超过半屏贴边到另一侧，展开状态向外侧滑动收缩；Dock 提供应用切换、伪独占模式、全部最小化、显示应用列表；伪独占模式隐藏顶部操作栏并全屏显示当前子应用，不重启子应用，Dock 可随时还原窗口状态。所有滑动交互跟手并有防误触阈值。

- [ ] 是否完成最新 iOS 27 模拟器测试，并把测试报告/截图上传到静态测试网站（支持版本切换）？
