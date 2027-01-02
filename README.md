# GT Go

广铁通 2.0 的 iOS 文件快捷助手：一键分享最新聊天/流程附件，搜索、浏览与收藏应用文件，并支持桌面长按快捷项与快捷指令。

界面遵循 [DESIGN.md](DESIGN.md) 设计规范：极简、原生控件优先、无自定义动态背景，导航为「文件 / 位置 / 侧载 / 人资」可开关、可置顶排序的功能选项卡加常驻设置页（全新安装默认只启用文件与位置；文件页大标题为「文件」，「最新」分组标题为「广铁通2.0」，Tab 名称仍为「文件」）。

- 名称：**GT Go**
- Bundle ID：`com.ddh.GTGo`
- App Group：`group.com.ddh.GTGo`（IPA 以 ad-hoc 签名嵌入 entitlements，侧载工具重签时注册/保留）
- 快捷指令 / URL Scheme：`gtgo://`（latestChat / latestProcess / search / favorites / browse / attendance / location / subapps / subapp）
- 最低系统：iOS 15.0（iPhone / iPad 通用）
- 外观：iOS 26/27 使用系统液态玻璃，旧版本自动回退为材质效果；应用图标提供浅色/深色/着色三种显式包内变体（纯扁平双色文件夹与纯色铁路标志，形状与位置一致，仅颜色区分），深色模式由系统直接读取深色图标；源 PNG 无损压缩
- 分发：未签名 IPA，通过 SideStore / AltStore 等工具签名安装；兼容 TrollStore 环境

## 功能

1. **最新聊天文件**：综合定位最新聊天文件——优先对比 `Documents/Resource` 数字 ID 聊天文件夹与 `WVIMCacheFolder` 聊天文件缓存（`wvim_chatAudioAndOtherFiles`，保留原始文件名），取修改时间最新者。Resource 文件夹多文件时弹出选择面板（长按可预览、分享、收藏、简介），单文件直接分享。
2. **最新流程附件**：定位 `Documents/Resource` 根目录中修改时间最新的文件并直接分享。
3. **最新图片**：在应用数据目录（含各聊天文件夹）中定位修改时间最新的图片，直接应用内预览（官方式交互：未放大时下滑缩回退出、上滑查看简介，双指放大、放大后拖动平移）。
4. **浏览相册**：长按主页"图片媒体"进入。页面标题为"广铁通相册"，网格展示应用数据目录中的全部图片与视频，最新在前，自动去重尺寸变体（保留原图；未下载原图时保留可用变体）、排除头像缓存；类型筛选支持全部 / 图片 / 视频（默认全部，未筛选时按钮显示"类型"，菜单图标按类型区分），视频显示首帧缩略图与播放角标；右上"选择"进入选择态（变为 ✕ 退出），采用原生 UICollectionView 多选与系统勾选样式：横向起拖圈选（起始到当前格之间切换选择状态）、纵向起拖仍滚动列表，轻点勾选，"全选"长按弹出反选 / 取消选择；选择态底部为原生液态玻璃分享操作栏；未选择时轻点预览，长按分享、收藏、简介。
5. **来自聊天的文件 / 来自流程/邮件的附件**：长按主页"聊天文件"/"流程附件"弹出原生菜单进入对应列表（整行原生浮起动画）。聊天列表 = 数字 ID 聊天文件夹 + wvim 聊天缓存（账户筛选生效，不含下载缓存）；流程/邮件列表 = 仅 Resource 根目录原件。两个列表均带搜索框可在列表内按文件名过滤；右上"选择"进入选择态（✕ 退出），采用原生 UICollectionView 列表多选与系统勾选圆点（.multiselect 系统配件）：左侧勾选列拖拽一路圈选、文件名区域拖拽仍滚动列表；"全选"长按弹出反选 / 取消选择；选择态底部为原生液态玻璃分享操作栏；未选择时轻点预览，长按可预览、分享、收藏或查看简介。
6. **应用内搜索**：递归搜索 `Documents/Resource`（含根目录、数字 ID 聊天文件夹、下载缓存）与聊天文件缓存；工具栏提供"所有文件"按钮（浏览全量文件）、按格式类型筛选（图片/视频/音频/文档/表格/压缩包/其他）与按来源筛选（流程/邮件、聊天文件夹、下载缓存、聊天文件）；支持搜索上限（1,000 / 10,000 / 100,000 / 无限制）与结果排序；结果可预览、分享、收藏、查看简介、复制路径、在文件夹中显示；选择态支持分享、批量复制/移动/删除及分享名称/路径。
7. **浏览文件**（参考 WQ Files 首页入口）：文件页「浏览文件」打开标题为「浏览文件」的二级页面，在同一分组中直接展示四个 WQ Files 风格容器入口——「应用数据（Data/Application）」「应用组（Shared/AppGroup）」「扩展数据（Data/PluginKitPlugin）」「内部守护进程（Data/InternalDaemon）」，并异步检测追加可访问的系统目录（设备媒体 Media、系统与用户数据 Library、用户数据 mobile、应用与共享容器 Containers、应用包、系统数据、系统应用组、应用包与系统容器等；访问不到的目录不显示），最后固定放置「整机根目录（/）」；不预先扫描容器或应用列表，点按即打开对应路径文件浏览器（无加载等待），进入任意目录后复用文件浏览器，支持列表/网格、名称/时间/大小/种类排序与独立升降序、当前文件夹/包含子文件夹搜索、前往路径与输入建议、图片视频缩略图与文件类型、下拉刷新、新建文件夹、新建文件、重命名、删除、简介（路径/种类/大小/磁盘占用/时间/所有者/权限/Inode/项目数）；选择态支持批量分享、复制、移动、删除；底部「复制/移动」改为记录所选路径到内部剪贴板，进入目标文件夹后在右上角「…」菜单粘贴/移动（同名文件夹仍走合并确认），长按菜单保留直接「复制到…/移动到…」；目标文件夹选择器每层顶部提供「上一级文件夹」入口，可选择当前目录的上级目录。
8. **我的收藏**：主界面展示带分组底纹的收藏卡片，每排最多 2 个按钮、纵向排列；点击预览或进入目录；长按收藏按钮弹出 iOS 液态玻璃 context menu（分享/简介/取消收藏），按住手指可直接滑动到菜单项选中；仅在卡片空白处长按进入轻微抖动编辑态，右上变「完成」，拖拽时按钮跟随手指移动，松手后更新顺序并持久化；文件夹分享时自动打包为 UTF-8 ZIP。
9. **存储空间**（参考 WQ Files 缓存清理）：统一扫描整机所有应用与扩展容器的 `Library/Caches` 与 `tmp`（`Data/Application` + `PluginKitPlugin`），直接列出容器目录并使用 `gt_measure_directory`（getattrlistbulk）快速统计、仅保留 ≥64KB 的可清理项，避免逐个识别容器元数据导致卡顿；扫描时显示阶段标题、当前应用、完成数/总数、百分比与进度条；按占用从大到小列出可清理缓存，支持多选/全选、重新扫描、查看缓存目录/应用容器、复制容器路径；清理前二次确认，通过 `gt_purge_directory` 快速清空目录内容并保留目录本身，GT Go 自身缓存自动保护；清理后重新扫描并提示释放量、删除项数与受限目录数。页面底部保留「导出清单（CSV）」与「按账户查看」入口。
10. **按账户查看文件**：从存储空间进入，列出 WVIMCacheFolder 下各账户哈希缓存文件夹（占用最大的标为「最大」），轻点进入对应账户目录浏览其聊天图片与文件，长按可将该账户设为「当前账户」。
11. **共享文件**：汇总 GT Go 自身接收与存档的全部目录——共享文件、App Group 分享收件箱、IPA 书库存档、已签应用副本、应用 ZIP 备份（`Documents/GTGoAppBackups`）、软件源缓存、续签描述文件、子应用与数据、文稿目录；统一入口进入文件浏览器，可继续查看、新建、重命名、分享和删除。
12. **快捷操作**：桌面长按 4 个快捷项；App Intents 提供「最新聊天文件 / 最新流程附件 / 最新图片媒体 / 浏览目录 / 应用内搜索 / 我的收藏」，可用于快捷指令与 Siri。
13. **账户筛选**：主页工具栏与图库/附件工具栏可切换「全部账户 / 指定账户」，默认全部。切换后所有图库、最新图片媒体、最新聊天文件、所有附件与应用内搜索仅使用该账户的缓存数据；流程/邮件附件为共享目录，账户模式下不参与筛选。
14. **界面结构**：底部为原生"文件 / 位置 / 侧载 / 人资"可开关、可置顶排序的功能选项卡加常驻设置页。主页「广铁通2.0」分组包含聊天文件 / 流程附件 / 图片媒体，单击取最新；聊天文件与流程附件长按直接进入对应列表，图片媒体长按弹出"浏览相册 / 最新聊天图片"。

## 文件工具增强（5.1.0）

- **最近删除与覆盖备份**：删除会先移到「最近删除」，可恢复或彻底删除；覆盖替换的文件也会先备份。
- **同名文件夹合并**：复制/移动遇到同名文件夹时可选择「合并并替换」或「保留两者」，替换文件先备份，失败回滚。
- **磁盘占用与最大文件**：文件夹菜单查看占用饼图/排行，以及递归最大的 100 个文件。
- **文件简介增强**：增加 SHA-256，支持锁定/解锁文件（锁定后不可修改、重命名或删除）。
- **内置只读查看器**：文本、Plist、SQLite、十六进制查看与搜索，支持打开方式切换。
- **ZIP64**：ZIP 压缩/解压支持大于 4 GB 文件、大归档与超过 65,535 个条目。
- **无线共享（Wi-Fi）**：局域网二维码/密码访问，浏览器浏览、下载文件与上传到当前文件夹（仅可信 Wi-Fi）。

## 6.x 测试分支与侧载

- 独立测试分支：`gtgo-side`（由 5.2.0-beta.172 分出）；`main` 继续保留 5.x 开发进度，互不覆盖。
- **6.x 位置回环固定为免 VPN 本机直连**：不再提供回环方式切换；位置模拟与侧载通过 Wi-Fi/热点网卡本机回环直连 lockdownd（62078）→ CoreDeviceProxy → RSD，不经过 RemotePairing 49152，也不依赖 LocalDevVPN。需要经典 lockdown 配对文件（可在设置→设备配对导入，或尝试本机系统信任配对）；纯蜂窝无热点、飞行模式不可用。软件自动更新（SideStore 通道）仍保留 LocalDevVPN 自动判断与调用：回环未就绪时自动拉起并等待，启动失败提供安装入口，本次自动启动的 VPN 在更新返回后自动关闭。
- **自动配对与配对文件**：设置→设备配对「自动配对」优先从 SideStore 自动获取其现有经典配对文件（独立运行时通过 `sidestore://pairing?urlname=gtgo` 回调，LiveContainer 内直接读取内置 SideStore 文件）；SideStore 不可用时启动本机自动配对（iOS 27+ 通过系统「开发者模式」配对，生成 RPPairing 记录）。iOS 27 手机单独配对只能得到 RPPairing，无法生成含经典 lockdown 证书/密钥的完整配对文件；本应用免 VPN 直连仍需要电脑端 iLoader / idevice_pair 生成的经典 pair record（或文件同时包含两种记录），导入后位置与侧载共用。仍保留导入配对文件与尝试本机经典配对。
- **Apple ID 登录**对齐 siboot：使用当前 Mac 客户端标识（修复 `<macOS;` 导致的 GSA HTTP 503）、更新 macOS/Windows ADI 服务器列表（kind 1/2，过滤 Android）、认证每次使用独立短连接；SRP 登录携带 `X-Apple-Client-App-Name`、`X-Apple-App-Info`、`X-Xcode-Version`（2026-12-25 起缺少应用名声明的登录会被 Apple 直接返回 -20970），`-29004` 自动更换 Anisette 身份重试，`-20970` 与密码/验证码/风控错误终止并中文提示；双重认证先通过 `GET /auth` 获取受信任号码与是否有受信任设备，由用户手动选择受信任设备（手机图标）/短信/语音电话后才发送验证码请求；失败后自动清理 2FA 与 Anisette 状态，直接重试即可。登录时保存同一份 Anisette 身份，刷新账户应用与续签前重新生成 OTP，避免开发者服务 1100「session has expired」。
- **侧载**是 6.x 新增的功能选项卡（全新安装默认不启用，可在设置中按需开启/排序；旧版本升级保留原启用状态）。它与位置共用设置页一级的「设备配对」经典配对；入口仅在位置或侧载任一功能启用时显示，点按以上浮抽屉管理配对。主要能力：
  - IPA 书库支持从文件或 http(s) 链接导入，下载/读取后只按包内 Info.plist 的真实 Bundle ID 识别，不依赖文件名；
  - 软件源支持添加/刷新/删除 AltStore / SideStore 格式 JSON 源（兼容 `versions` 与 `releaseTracks`），首次启动默认加入「阿灰de小黑屋」软件源（`https://thub-sajbma2ryjz.qoder.zone/functions/v1/app/altstore.json`，仅加入一次，删除后不再自动恢复），浏览应用并按版本下载；下载后校验包内真实 Bundle ID 与源声明一致才进入 IPA 书库；导入 IPA（文件/链接/分享/软件源下载）后统一弹出「独立应用 / 子应用」安装方式选择，选择独立应用并已登录 Apple ID、完成设备配对后开始安装；
  - **应用管理按钮**：账户应用与本机应用入口收进 IPA 书库下方的「应用管理」分组，分别打开上浮抽屉；「查看账户应用」展示当前 Apple Developer 账户签发的全部 App ID 与描述文件；「查看本机应用」真机通过经典配对调用系统 installation_proxy 读取安装服务返回的真实应用列表、签名身份与安装信息（模拟器保留本地容器扫描用于界面验证），再结合 hotd0g 容器扫描残留数据并缓存上次结果；顶部显示进度条与阶段文字；支持名称/Bundle ID 搜索、渠道筛选（全部/侧载/企业/商店/残留数据）、归属 Apple ID 筛选与排序（使用日期/安装日期/占用大小/应用名称，升序/降序）；归属按渠道显示：侧载显示签名账号（已登录侧载账户按 TeamID 匹配 Apple ID，否则显示 LSApplicationProxy `signerOrganization` / 已安装描述文件 TeamName / TeamID）、企业显示企业名称、商店显示 Apple ID（`LSiTunesMetadata` 或 `iTunesMetadata.plist`，无邮箱时显示购买者 DSID）；点击应用进入其数据文件夹，支持多选卸载（残留数据直接删容器，已安装应用经一次经典配对隧道顺序卸载）；左上角为与右上「完成」同款液态玻璃的原生「选择」菜单（轻点切换选择/取消，长按全选/反选/全不选）；
  - **缓存清理**：本机应用抽屉内提供「缓存清理」界面（原理同 WQ Files），统计每个应用 `Library/Caches` 与 `tmp` 占用，支持搜索与多选清理并显示可释放总量；全选/反选/全不选收在左上角「选择」菜单长按菜单中，不再单独放置按钮框；清理前二次确认，清空缓存与临时文件但不删除应用数据；
  - **应用图标与分类**：本机应用通过 LaunchServices 元数据与 App Store iTunes Lookup（参考 WQ Files）补齐图标；渠道分类依据安装服务返回的 `ProfileValidated`、`SignerIdentity`、`Entitlements`（`get-task-allow`）与 `iTunesMetadata` 精确区分侧载、企业、商店，卸载后残留容器单独标记为残留数据；
  - **本机 GT Go 自续签与证书**：侧载设置新增「本机续签」：使用当前 Apple ID 从官方 appcast 下载 GT Go IPA，重签并覆盖安装本机（仅原始包名 `com.ddh.GTGo` 独立安装版，需同一签名团队与经典配对文件；到期前自动检查）；修复独立版点击本机续签误报「LiveContainer 内由宿主负责续签」：宿主不再常驻设置 `LC_HOME_PATH`，仅真实外部 LiveContainer 或子应用路径内才判定为 LiveContainer；侧载设置显示本地全部证书（证书名、团队、到期时间、序列号、当前账号/已导入标记），证书列表按序列号去重并优先显示账号证书，所有证书（含登录生成的账号证书）都提供导出按钮，手动导入的证书另提供删除按钮，登录/签发后自动清理同序列号重复 P12 文件；支持导出/导入无密码 P12 证书，重新登录时优先复用远端仍存在的证书；Apple ID 登录时在登录页显示当前登录进度，取消/关闭登录页会取消正在进行的登录与双重认证等待并清理状态；
  - **分享/导入识别**：分享扩展收到文件后先展示接收目标选择面板，可选「GT Go」本体（自动拉起 App 打开确认窗口）或已安装子应用（自动启动子应用并将文件写入其 `Documents/Inbox`）；主 App 收到后按内容识别（不依赖后缀）并弹出确认框逐项列出将执行的操作：安装包加入书库后选择安装方式、配对文件导入（导入前自动备份旧配对，可在设备配对页还原）、AltStore JSON 加源、其他文件存入共享文件；确认后才执行，取消会忽略并删除本次分享副本；
  - **简化的侧载主页**：Apple ID 账户信息与登录/切换/退出、证书导入导出移至「设置 → 侧载设置」；侧载主页仅保留独立应用列表、子应用列表、应用管理（查看账户应用/查看本机应用）、软件源，右上角 + 点击从文件安装、长按选择从 URL 安装；
  - **子应用（内置 LiveContainer 运行时）**：安装 IPA 时可选择「子应用」；子应用保留原始 Bundle ID，不注册 App ID、不占用 Apple ID 签名名额，保存在 `Library/Application Support/SubApps`；子应用安装成功后自动从独立应用（IPA 书库）移除并删除对应 IPA 文件，避免误点自动安装占用签名名额；重复安装会清理失效的 `tmp` 符号链接；GT Go 内置 LiveContainer 运行时（TweakLoader 注入、guest 引导、GTLiveProcess 扩展与签名流程），不依赖外部 LiveContainer App。全屏模式重启进入 guest；小窗口模式（iOS 16+）在 GT Go 内悬浮运行，支持拖动、缩放、最大化、关闭与切换全屏（iOS 15 仅全屏）。子应用签名使用证书 DER + 私钥 DER 直接创建 `SecIdentity`（`SecIdentityCreate`），不再依赖可能被 Security 拒绝的自建 PKCS#12 导出；6.32.1 起子应用默认开启防正版检测（伪装 Bundle ID，可自定义具体伪装包名，默认显示当前生效值）与隐藏注入痕迹，伪装 SDK 版本默认关闭；防正版检测与「使用宿主 Bundle ID」互斥；iOS 26+ SDK 且缺少场景清单的子应用始终注入 `GTGuestSceneDelegate` 场景清单；子应用重签使用宿主签名标识并保留原偏好域；LiveProcess 窗口子应用 `TMPDIR` 指向自身数据容器 `tmp/`，且仅存在真实 tweak 时才加载 CydiaSubstrate；小窗圆角开启时标题栏与内容区接缝不再露出背景；支持深链 `gtgo://subapps` 直接进入子应用列表、`gtgo://subapp?bundle-id=<Bundle ID>&mode=fullscreen|window` 启动指定子应用，以及快捷指令「打开子应用列表」「启动子应用」；应用快捷菜单新增「应用列表」快捷项，任意状态强制打开子应用列表，全屏子应用运行时触发前会弹窗确认是否中断；子应用签名需与 GT Go 同团队证书（登录对应 Apple ID 或导入同团队 P12）；真机 Apple 证书签名与子应用兼容性待真机验收；
  - 已卸载但数据容器仍保留的应用会作为「残留数据」筛出，可查看数据文件夹或确认后删除残留数据；系统应用与隐藏应用的数据容器会被排除；
  - 系统分享支持（Share Extension「GT Go」）：参考 LiveContainer 使用私有 LaunchServices（`LSApplicationWorkspace` + `_LSOpenConfiguration` 的 `__PayloadURL`）拉起宿主，扩展面板可选本体或子应用接收，选择后自动跳转到对应确认窗口/子应用；从「文件」等 App 分享 IPA 自动进入 IPA 书库，分享 AltStore 格式 JSON 自动加入为本机软件源（支持 `versions` / `releaseTracks`），其他文件自动保存到文件页「共享文件」并复用文件浏览器继续操作；分享扩展与主 App 从嵌入式描述文件动态读取真实 App Group 标识，兼容 SideStore 等签名工具追加的 `.TEAMID` 后缀（SideStore 扩展选项选择「Keep App Extensions (Use Main Profile)」也可正常共享）；
  - 支持多 Apple ID 登录、切换与退出当前账号；退出后保留本地证书文件，重新登录时优先复用远端仍存在的证书，证书数量达上限时自动撤销本机以前创建的 `GTGo-` 旧证书后重试；
  - 修复中文应用名创建 App ID 时 `appIdName` 非法导致安装失败（App ID 名称统一规范为 ASCII 安全字符）；续签设置仅保留在「设置 → 侧载设置」，侧载主页不再重复展示；提前续签支持 1–7 天；安装成功后首次按证书弹出信任引导（设置 → 通用 → VPN 与设备管理 → 开发者 App），详情页也附信任说明；
  - 安装上传/安装逻辑对齐 SideInstaller 与 siboot：不再上传压缩 IPA，而是把签名后的 `.app` 目录逐文件通过 AFC（`AfcWrOnly`）传到 `/PublicStaging/<AppName>.app` 并逐文件校验大小，再由 `installation_proxy_install_with_callback` 传入 `PackageType: Developer` 安装并显示 MB/百分比进度，最后清理 staging；安装/续签流程内复用同一持久 CoreDeviceProxy 隧道与心跳（不反复重建心跳）；本机回环连接顺序对齐 SideInstaller；**修复上传初期跳一下后卡死的根因：在 `libidevice_ffi.a` 的 CoreDeviceProxy TCP adapter 中把 MSS 上限钳为 `min(MTU, 8192) - 60`（与 SideInstaller 一致），避免隧道 MTU 过大导致后续分段被设备丢弃**；安装中对应书库行按钮显示「安装中」，进度浮层前缀软件名；
  - 安装 IPA 时优先使用原始 Bundle ID（不加尾缀）；只有原始包名已被占用/无法安装时才回退到单节 `.GTGoXXXXXX` 尾缀（GTGo + 6 位大写字母/数字短码）。覆盖已有旧包名时优先沿用当前包名以保留数据；「全新安装」生成避开已安装 Bundle ID 的新 `.GTGoXXXXXX` 包名、空数据容器并行安装。同步改写主应用与扩展 Info.plist 后再签名安装；相同 Team ID 下已创建的 App ID 会被复用；详情页显示实际安装 Bundle ID，已安装项目按钮显示「重新安装」；
  - 侧载主页 UI：移除右上角「续签全部 / 刷新」按钮与顶部内嵌账户应用卡片；IPA 书库下方新增「应用管理」分组（查看账户应用 / 查看本机应用）；设置页仅在位置或侧载任一启用时显示「设备配对」；关闭侧载前会检查仍安装的 GT Go 渠道应用与子应用，有则禁止关闭并提示先卸载；IPA 书库每行右侧提供独立有效期倒计时/「安装」按钮，点按即可单独续签或安装，书库底部提供「全部续签」；
  - 双重认证验证按钮独立为大按钮行，位于「取消登录」上方；
  - Apple ID 登录（SideSign / Apple Developer Portal，远程 Anisette；仅保存会话与证书，不保存密码）；
  - 自动创建/复用开发证书与设备描述文件，支持主应用与 `.appex` 扩展的 Bundle ID/描述文件；
  - IPA 书库：导入 `.ipa`、解析 Bundle ID/版本/扩展、重签名安装、续签、删除；
  - 本机应用：真机经经典配对调用 installation_proxy 精准读取应用列表与安装信息（模拟器保留本地容器扫描用于界面验证），按 ProfileValidated/SignerIdentity/Entitlements/iTunesMetadata 与 LSApplicationProxy（teamID/signerOrganization/DSID）分类，并按渠道显示侧载签名账号、企业名称与商店 Apple ID/购买者 DSID；支持多选卸载与缓存清理；卸载应用经 Wi-Fi/热点本机回环直连 RSD 安装服务执行；
  - 账户应用查询：显示 Apple Developer 账户下的 App ID（主应用与扩展各占一个，包含未安装到本机的应用）及描述文件数量，可区分已安装/书库/未安装；没有关联描述文件的 App ID（例如随主应用安装的历史扩展 ID）即使本地显示已安装也支持长按注销；免费账号最多 10 个 App ID，约一周后过期，同包名会复用已有 App ID 不重复占用；
  - 配对文件导出与深链获取：设备配对页新增「导出配对文件…」（经典 / RPPairing / 完整文件）；`gtgo://exportpairing?type=classic|rp|all&x-success=<回调URL>`（别名 `pairingexport`、`getpairing`、`pairing`，也支持 `pairingfile` 无 data 时带回调/type）通过回调追加 `data=<Base64>`、`type`、`filename` 返回配对数据；未提供回调时弹出系统分享面板导出文件；
  - URL 安装深链：`gtgo://install?url=<IPA 直链>`（别名 `installipa`），可选 `type=independent|subapp`（指定独立应用/子应用时跳过安装方式抽屉）与 `bundleId=<Bundle ID>`（指定包名时跳过包名确认弹窗）；参数名支持 `url`/`link`/`ipa`、`type`/`installType`/`mode` 等别名，均未指定时全部手动确认；下载内容为网页或不是有效 IPA 时弹窗提示；
  - 指定应用续签：深链 `gtgo://renew?bundleId=com.example.app`、App Intent 可选「应用 ID」参数；主屏快捷「一键续签」可在侧载设置中选择具体目标应用（默认全部），快捷续签目标列表与实际「独立应用」一致（包含书库已安装应用与当前账号签名的已安装侧载应用）；每次手动、自动与定时续签都会写入「设置 → 侧载设置 → 诊断 → 续签日志」，可查看应用、动作、触发方式、有效期与错误并清空日志；
  - Anisette 模式：自动选择（服务列表故障转移）、手动选择、自定义服务器、本机（首次使用联网下载 ODA/ADI 组件）。远程模式把 Anisette 请求交给服务器；本机模式在设备内用 Unicorn/ADI 生成请求头，**只使用本机 ADI 组件、不再自动回退远程服务器**；本机 ODA 的 Android ADI 库按要求以 Android 平台声明完成 Apple provisioning 并改走 gsa.apple.com，生成登录头时使用 Mac 平台声明，同时每次请求使用独立短连接，修复本机登录在 PTM/TK 阶段返回 HTTP 401/-29003 与间歇连接失败；
  - 自动续签：应用存活期间每小时整点探测，并且每次回到前台展示时也立即探测一次；设定时间要求满足、当天尚无成功续期日志、Apple ID 网络可达且本机回环通道可用时，后台静默完成续期并仅写入续签日志，不弹通知或提示；当天完成过一次续期（手动或自动）后不再探测，任一条件不满足跳过本次并记录具体跳过原因（同一小时内同原因去重）；仅当侧载功能启用、自动续签开启且定时续签非关闭时才会创建整点定时器与后台任务，关闭侧载功能后完全不运行任何自动续签检查任务；
  - 定时续签：关闭 / 每天 / 每 3 天 / 每周 / 自定义；自定义支持 1–168 小时或 1–30 天间隔，并可设置每日执行时间窗口（跨午夜窗口也支持），整点探测生效，`BGAppRefreshTask` 与 `BGProcessingTask` 作系统唤醒兜底（系统择机调度，不保证准点；子应用/窗口后台保活期间整点 Timer 可继续运行）；
  - 到期提醒：到期前一天推送本地通知，点按通知直接进入续签；可在侧载设置中关闭；
  - 便捷入口：App Intent「续签侧载应用」（可选指定应用 ID）、深链 `gtgo://renew` / `gtgo://sideload`、主屏幕长按快捷操作「一键续签」（未改动的旧默认快捷项会自动迁移为含一键续签的新默认项；快捷目标可在侧载设置中指定）。
- 设置→权限提供全面权限自检：定位、通知、相机、相册、麦克风、本地网络（系统管理）与后台 App 刷新状态，并支持请求授权或跳转系统设置。
- 使用前需在设置→设备配对导入经典配对文件（也可尝试本机系统信任配对）并保持 Wi-Fi 或个人热点；位置与侧载共用该配对。IPA 的权限会按 Apple 描述文件重写；部分需要付费能力/App Group 的应用可能受免费账号限制。
- 当前 6.0 测试版聚焦长期续签、卸载、重签名安装与自动续签闭环；JIT、插件注入、应用降级解密不在本版范围。

## 测试与报告归档

- 每次版本更新（含测试版与正式版）发布前，只需完成当前最新 iOS（iOS 27 系列，如 iOS 27.2）模拟器的界面与功能回归测试，保留截图与测试报告。
- 测试记录统一上传到专用静态网站：https://gtgo-test-reports-x4p3ztbu5ya.qoder.website ，网站支持按版本号切换，新的报告按版本归档，历史报告继续保留可查。
- 覆盖内容至少包括：本次新增/修复功能、iOS 15 与最新 iOS 界面检查、核心文件操作、设置/人资/位置相关功能验证；未完成测试记录上传前不得发布更新。

## 文件访问方式

GT Go 使用 **hotd0g** 沙箱逃逸技术（无需越狱）直接读取广铁通 2.0 的数据容器（`com.weaver.emobile10`）。

- **直达访问**：TrollStore / 越狱环境下自动定位广铁通 2.0 的完整数据容器，无需额外授权。
- **沙箱逃逸**：通过 hotd0g（Siri Shortcuts XPC 服务解析伪造的 FileProvider 书签）自动获取广铁通 2.0 容器的读写权限。需要选择「我的 iPhone」中任意文件夹作为载体。首次使用需在设置中完成载体选择。
- 分享与预览前会将文件复制到应用缓存，避免跨作用域读取失败；文件夹分享自动压缩。

> 签名要求：SideStore / AltStore 签名的 IPA 需保留 App Group (`group.com.ddh.GTGo`) 授权。删除、重命名等修改会直接作用于广铁通 2.0 的原始文件，请谨慎操作。所有数据仅在本机处理，不上传服务器。

## 从 GT Files 改名迁移

2.0.0 起项目整体改名：GT Go、Bundle ID `com.ddh.GTGo`、App Group `group.com.ddh.GTGo`、仓库 `DavidDengHui/GTGo`、快捷指令链接 `gtgo://`。
旧包（`com.ddh.GTFiles`）与新包是不同应用 identity：需卸载旧 App 后安装新包；旧 App Group 内的收藏等本机数据不会自动迁移。旧快捷指令请改用 `gtgo://` 或重新添加 App Intents 快捷项。

## 构建未签名 IPA

需要 Xcode 27（iOS 27 SDK）或兼容的更高版本：

```bash
./scripts/build_unsigned_ipa.sh
```

产物位于 `build/GTGo-<标记>-<版本号>-<构建号>.ipa`（标记为 beta / release），版本号读取自工程构建设置。构建使用 `Release` / `iphoneos` 并显式关闭代码签名与代码覆盖率（`ENABLE_CODE_COVERAGE=NO`），打包前移除 DEBUG 演示容器及其平铺副本、执行 `strip -S -x` 裁剪本地与调试符号，再用 `zip -9` 压缩，打包后校验 zip 完整性并输出 SHA-256。

## 更新源

根目录 `appcast.json` 是唯一的 AltStore / SideStore 源文件：`apps[].versions` 收录全部历史版本，`apps[].releaseTracks` 将正式版（`stable`）与测试版（`nightly`）分开，SideStore 默认显示最新正式版，开启测试版更新后可查看测试版；旧版 `GT Files`（`com.ddh.GTFiles`）以独立应用条目收录 `1.0.0` 正式版。`tools_hub` 工具站评论区只引用该文件的 raw 地址；应用内更新检查 5.x 默认读取 `main` 分支 appcast、6.x 默认读取 `gtgo-side` 分支 appcast，两分支 `nightly` 轨道合并全部 5.x / 6.x 测试版并按版本号排序，确保测试版更新可发现 6 系列。

自身更新下载链接按渠道区分：`downloadURL` 指向带版本号文件名资产（如 `GTGo-beta-6.7.3-186.ipa`），供 LiveContainer / AltStore / 直接下载使用；`sidestoreUrl` 指向 `com.ddh.GTGo.ipa`（纯 Bundle ID 文件名），仅 SideStore 远程安装使用（SideStore 会按 URL 文件名校验 Bundle ID）。每个 Release 同时上传带版本号 IPA 与 `com.ddh.GTGo.ipa`（内容相同）。

## 技术参考

- hotd0g 沙箱逃逸：[lostfnm/hotd0g](https://github.com/lostfnm/hotd0g)
- WQ Files 文件管理器：[kolbicz/WQFiles](https://github.com/kolbicz/WQFiles)
- 本机回环传输思路：[zhosix/ldprobe](https://github.com/zhosix/ldprobe)（SideKite 2.3.0 免第三方回环方案）
- 6.0 侧载签名/Apple Developer API：[SideStore/SideSign](https://github.com/SideStore/SideSign)（本地 vendored 于 `Vendor/SideSignPackages`）

## 版本

当前：6.35.0-beta.261（Build 261，独立 6.x 测试分支 `gtgo-side`）。版本规则：大范围重构或重磅新功能升第一位，新增小功能升第二位，纯界面完善与修复升第三位；构建号每次累加；未指定正式版时保留 beta 标记。详见 [DESIGN.md](DESIGN.md)。

6.35.0 自动续签跳过原因日志：自动续签探测每次被条件跳过时也写入「续签日志」，记录具体原因（正在执行其他任务、今日已成功续期、未到定时间隔/不在自定义时间窗口、未导入经典配对、未登录 Apple ID、没有到期或达到定时周期的应用、Apple 服务网络不可达、本机回环接口/连接不可用、后台任务被系统中断），按「小时 + 原因」去重避免刷屏；跳过条目在续签日志中以灰色「跳过」状态显示，不影响「当天已有成功续期」判定。验证：Debug 编译与 Release IPA 打包通过；自动跳过日志界面与真机自动续签待验收。

6.34.0 后台驻留、内存上限与自动续签兜底：GT Go 主应用与 GTLiveProcess 扩展在 `Config/GTGo.entitlements` 增加 `com.apple.developer.kernel.increased-memory-limit` 与 `com.apple.developer.kernel.extended-virtual-addressing`，宿主与扩展补齐与 LiveContainer 一致的 `UIBackgroundModes`；独立应用重签自动为 App ID 开启并让重签器保留这两项内存权限，同时在 Info.plist 补 `audio` 后台模式；新增 `GTBackgroundKeepAlive`：窗口模式宿主在存在打开窗口时、GTLiveProcess 扩展进程与全屏子应用在后台播放静音循环音频，锁屏后继续保持进程存活；窗口模式持久化打开窗口列表、顺序、最小化与焦点状态，锁屏期间窗口进程被系统回收后回到前台自动重开窗口与 Dock，宿主重启后也可恢复；自动续签整点 Timer 在子应用/窗口后台驻留期间可继续运行，并新增 `BGProcessingTask`（`processing` 后台模式 + `com.ddh.GTGo.sideload.renew.processing`）作为系统唤醒兜底（自动续签仍按经典配对、时间窗口/间隔、当天成功续期去重、网络与本机回环可达等条件执行，跳过不写日志）。已安装的 GT Go 与独立应用需重新侧载签名/重签一次使新内存权限进入描述文件与签名 entitlements。验证：Debug 编译、Release IPA 打包、iOS 27.2 模拟器启动与后台静音音频保活（后台存活/前台停止）通过；真机锁屏后台驻留、内存权限描述文件分配、独立应用后台播放与自动续签待验收。

6.33.0 独立应用 App Group 权限支持：独立应用重签前自动读取主应用与扩展声明的 `com.apple.security.application-groups`（二进制 entitlements 与原 `embedded.mobileprovision`），按 SideStore 规则为个人团队追加 Team ID（SideStore/LiveContainer 使用 `group.com.SideStore.SideStore.<TeamID>` / `group.com.rileytestut.AltStore.<TeamID>` 规范形式），自动创建/复用并分配 App Group 到主应用与扩展 App ID，再下载包含该权限的描述文件；重签器保留描述文件中的 App Group 权限，修复 LiveContainer+SideStore 组合包作为独立应用启动时报“App Group Container Inaccessible / Refusing to create or use a private sandbox fallback database”的问题。更新 GT Go 后需对已安装的 LC+SS 重新安装/重签一次使新描述文件生效。验证：Debug 编译与 Release IPA 打包通过；真机 App Group 描述文件分配与 LC+SS 启动待验收。

6.32.1-beta.258 修复独立应用安装确认卡住：将 Bundle ID 确认与扩展签名方式选择合并到同一确认弹窗（可同时编辑包名并选择「共用主包名（推荐）」或「分别注册扩展包名」），避免包名弹窗退场后第二个弹窗无法展示导致忙碌遮罩消失、进度卡住；安装确认弹窗增加当前模态退场等待与失败兜底，不会因弹窗竞争而永久挂起。注意：桌面 WebClip 快捷方式会由 iOS 创建独立的 Web App 容器（后台空白窗口），描述文件无法省略该容器或直接无容器启动自定义 URL Scheme，只能继续使用 WebClip 或改用真实安装的应用/快捷指令。验证：Debug 编译与 iOS 27.2 模拟器合并弹窗验证；真机安装确认流程待验收。

6.32.1-beta.257 扩展签名方式选择与独立应用列表去重：安装带应用扩展的独立应用时新增选择弹窗——「共用主包名（推荐）」仅注册主 App ID，不注册扩展 App ID，扩展包名映射到主包名下并复用主描述文件签名，避免一次安装把免费账号 10 个 App ID 名额占满；「分别注册扩展包名」保留原有逐扩展创建/复用 App ID 的行为。独立应用列表按已安装 Bundle ID 去重，修复 IPA 书库重复条目导致同一已安装应用显示两行的问题；安装方式面板同步提示扩展数量。验证：Debug 编译与 iOS 27.2 模拟器扩展选择弹窗验证；真机共用主描述文件签名与安装待验收。

6.32.1-beta.256 独立应用安装即时展示与最新状态持久化：独立应用安装/重签成功后不再只更新书库，而是立即把实际安装结果（新包名、版本、路径、容器、团队、归属与最新描述文件）写入独立应用列表并同步持久化完整缓存与轻量侧载缓存，重启后不会丢失新应用或回退到旧描述文件；同时保存最新重签描述文件缓存、优先使用最新描述文件而不再被旧缓存覆盖。启动时缓存仅用于秒显并标记为待校正，侧载页自动快速刷新、本机应用管理打开即自动重扫，及时移除已卸载的旧侧载条目；卸载、批量卸载、残留清理、改名与自定义重签均同步双缓存。验证：Debug/Release 编译与模拟器启动通过；真机新安装与重启最新状态待验收。

6.32.1-beta.255 子应用兼容性防护完善：移除兼容性防护菜单/标题末尾省略号；面板内「防正版检测（伪装 Bundle ID）」与「使用宿主 Bundle ID」互斥（开启一个时另一个禁用，旧记录同样生效），并补全各开关关联说明；「隐藏注入痕迹」可与「不注入 TweakLoader」同时开启。防正版检测开启时新增「自定义伪装 Bundle ID」输入框，默认显示当前生效的伪装包名（原包名 + 😡😡😡😡😡 或已自定义值），校验非空、≤155 字符、包含点号、不含空格/控制字符/斜杠且不能以 `com.apple.` 开头，合法修改自动保存并在下次启动重签生效。窗口模式桌面快捷方式与深链启动不再触发全屏空白遮罩，宿主界面保持可见直到小窗出现；独占模式仍保留系统启动过渡。验证：Release IPA 打包通过；iOS 27.2 模拟器验证兼容性面板、自定义 ID 窗口启动番茄小说隐私页及窗口模式无额外白板。

6.32.1 应用改名 GT Go 与体验修复：应用对外名称统一为 GT Go（主应用、分享扩展、本地化、关于页、配对/通知/续签文案、软件源、文档与知识库同步，保留业务对象「广铁通 2.0」）；分享扩展接收面板本体入口改用内置 GT Go 应用图标，修复只显示「通」字占位图标；人资页下拉头提升为页面顶层 overlay 并主线程派发下拉事件，恢复下拉快捷按钮与「松手刷新」胶囊显示（震动与刷新逻辑不变）；子应用 Keychain 补齐主应用与 GTLiveProcess 的 128 个 keychain-access-groups、guest 按自身签名权限后缀匹配分组，并撤回 6.32.0 与最新 LC 不一致的 TMPDIR/扩展钩子/环境变量清理，TweakLoader 改为 LC 的 root/global 布局。验证：Debug 编译与 Release IPA 打包通过；iOS 27.2 模拟器确认系统权限弹窗显示 GT Go、分享扩展产物包含 ShareHostIcon、人资页下层页面与 `gtPull` 消息链路正常；GT Go 应用图标分享面板、人资真机下拉胶囊与番茄小说真机环境待验收。

6.32.0 子应用环境兼容与文件操作完善：对比最新 LiveContainer，修复子应用窗口环境异常（默认关闭隐藏注入/伪装 SDK、不给 `UIDesignRequiresCompatibility` 应用注入场景清单并迁移清理旧注入、LiveProcess `TMPDIR` 指向子应用容器、避免仅因 TweakLoader 符号链接加载 CydiaSubstrate）；目标文件夹选择器新增「上一级文件夹」；文件选择态复制/移动改为内部剪贴板，目标文件夹右上角「…」粘贴/移动；修复小窗圆角标题栏与内容区顶部圆角空隙。验证：Debug 编译、iOS 27.2 模拟器界面验证与 Release IPA 打包通过；番茄小说等真机子应用环境待验收。

6.31.2 配对导出回调兼容 BLink 子应用：`gtgo://exportpairing` 回调打开失败时不再静默，若已安装声明该 Scheme 的 GT Go 子应用（如 blink -> com.ddh.BLink）则将回调 URL 转发给运行中的小窗或带 launchURL 启动该子应用；仍失败则导出成功时弹分享面板、失败时弹窗提示。窗口子应用启动支持 launchURL 传递，新增 GTGuestWindowManager openURL:forContainer: 转发。验证：Debug 编译与 Release IPA 打包通过。

6.31.1 移除 blink 深链兼容：从 Info.plist 的 CFBundleURLSchemes 移除 `blink`，仅保留 `gtgo`；删除 `handleOpenURL` 中的 `blink://` 分支与空的 `BlinkModel.handleOpenURL`，避免与 com.ddh.BLink 的 `blink://` 冲突；内部位置功能仍走 `gtgo://location` 等入口。验证：Debug 编译与 Release IPA 打包通过。

6.31.0 配对文件导出与获取深链：设备配对页新增导出配对文件分享（经典、RPPairing 或完整文件）；新增 `gtgo://exportpairing`（别名 `pairingexport`/`getpairing`/`pairing`，并兼容 `pairingfile` 无 data 时导出），支持 `type=classic|rp|all` 与 `x-success`/`callback` 回调返回 Base64 配对数据，错误可用 `x-error` 或回调错误参数；未提供回调时直接打开系统分享面板。验证：Debug 编译与 Release IPA 打包通过。

6.30.2 人资页仅设置变更时重载：移除启动、进入人资页和回前台时自动同步微信 Cookie 并重载 WebView 的逻辑，页面不再无感刷新；仅调整人资设置（网页标识、复用微信登录、进入页面、自定义打卡位置/地点、清除网页数据）或手动执行同步/强制重载时才重载，打开人资设置自动补齐默认打卡地点也不触发重载。验证：Debug 编译与 Release IPA 打包通过。

6.30.1 软件源入口并入应用管理：移除侧载页独立「软件源」分区，将「软件源」入口行移动到「应用管理」中「查看账户应用」的下一行（位于「查看本机应用」之前），保留源数量/添加提示与文档说明。验证：Debug 编译、iOS 27.2 模拟器界面验证与 Release IPA 打包通过。

6.30.0 前台自动续签探测、功能开关控制与 Dock 任意角度拖动：自动续签在前台每次展示时检查一次，并继续整点探测；整点 Timer、BGTask 与探测受侧载功能总开关、自动续签开关和定时续签开关共同控制，关闭后不创建任务且立即停止；侧载功能关闭时不执行前台续签检查。Dock 折叠态命中区扩大至边缘向内 36pt、上下各 16pt，修复点按/滑动难以选中；折叠图标和展开 Dock 均支持任意角度斜向跟手拖动，松手吸附最近边缘并保留纵向位置。验证：Debug 编译与 Release IPA 打包通过。

6.29.1 子应用安装后结束运行进程：子应用安装或覆盖更新成功后，按安装记录的 Bundle ID 查找正在运行的小窗并关闭窗口、终止对应子应用进程，避免继续停留在旧版本窗口；子应用安装全部入口（IPA 书库、链接深链、文件导入）统一生效。验证：Debug 编译与 Release IPA 打包通过。

6.29.0 深链安装选项、液态玻璃包名弹窗与遮罩修复：`gtgo://install` 新增 `type`（`independent`/`subapp`，可认中英文别名）与 `bundleId`（含 `bundle`/`bid`/`appId` 等别名）参数：指定安装类型直接按类型安装并跳过安装方式抽屉，指定包名则跳过包名确认弹窗，类型与包名均未指定时全部手动确认；子应用支持按指定包名安装。下载内容校验为有效 IPA，网页/无效包返回明确错误并弹窗显示。包名确认弹窗改用 `NativeGlassPanelBackground` 与 `nativeGlassButtonStyle` 液态玻璃标准控件；确认与覆盖选择期间隐藏全局忙碌遮罩（`awaitingUserConfirmation`），修复书库安装包名弹窗被进度遮罩挡住无法操作。验证：Debug 编译、模拟器包名弹窗界面验证与 Release IPA 打包通过。

6.28.1 软件源安装按钮图标对比度修复：软件源应用详情的「安装」按钮改用显式白色图标与文字（`Theme.accentFill` 填充），修复深色模式下左侧下载图标与按钮底色混淆不可辨认；下载中进度指示同步设为白色。验证：Debug 编译与 Release IPA 打包通过。

6.28.0 URL 安装深链与 Dock 图标切换：新增 `gtgo://install?url=<IPA 直链>`（别名 `installipa`，支持 `url`/`link`/`ipa` 参数）：打开侧载页并复用 `SideloadManager.importIPAFromLink` 下载、解析、入库与自动安装；参数为空只打开侧载页。Dock 应用图标重复点击可在显示与最小化窗口状态间切换（保留其他窗口）。验证：Debug 编译、模拟器启动与 Release IPA 打包通过；真机待验收。

6.27.1 关闭/Dock 动画与整点自动续签：关闭子应用改为向窗口中心缩小消失；Dock 无子应用时向所在边缘缩小淡出，不再突然消失。自动续签改为应用存活期间每小时整点探测：设定时间要求满足、当天无成功续期日志、Apple ID 网络可达、本机回环通道可用时后台静默续期，仅写日志不弹通知或提示；当天完成过一次续期（手动或自动）后不再探测，任一条件不满足跳过本次。验证：Debug 编译通过；真机自动续期与动画待验收。

6.27.0 深链与子应用窗口动画：新增 `gtgo://appsettings`（及 `app-settings` 别名，忽略 query/大小写）由宿主调用 `PermissionSettingsRouter.open()` 精准打开 iOS 设置内 GT Go 权限页；新增 `gtgo://settings` 打开应用内设置页，并支持 `?panel=permissions`（或 permissions/panel 等参数）直接弹出应用权限抽屉。子应用窗口新增 Dock 图标锚点过渡动画：Dock 切换时当前窗口缩到 Dock 图标、目标窗口从 Dock 放大到原窗口；最小化缩到 Dock，恢复从 Dock 放大，关闭窗口缩回 Dock 后退出。验证：Debug 编译通过；设置页「设备配对」与「色彩模式」并入「功能」分组，位于「应用快捷菜单」下方，不再单独分块。验证：Debug 编译通过。

6.26.9 残留大小与缓存清理统一：真机应用扫描合并后调用 `measureInstalledAppSizes` 统计应用与残留数据容器体积，修复残留数据「占用未知」；本机应用「缓存清理」改用与存储空间相同的 `DeviceStorageService.scanCaches`，统一覆盖已安装应用、应用扩展与残留容器并跳过 GT Go，缓存项支持扩展标记。验证：Debug 编译通过。

6.26.8 残留数据重新出现：修复残留扫描只读容器管理器索引导致缓存清空后无残留项的问题，`scanLeftoverDataApps` 现在直接枚举 `/private/var/mobile/Containers/Data/Application`（`wq_list` + `wq_hotdog_list_dir`）并对每个目录调用共享 `resolveMetadata` 与完整 `iTunesMetadata` 候选解析名称/版本/归属；`installedAppsCacheVersion` 升至 6 强制重扫旧缓存。验证：Debug 编译通过。

6.26.7 残留应用名称真正修复：修复 `AppContainerIndex` 名称失败负缓存与 `resolvedBundles` 错误提前返回导致 `displayName` 固定为 Bundle ID；本机应用扫描遍历完整 `iTunesMetadata` 候选路径；`installedAppsCacheVersion` 升至 5 丢弃旧版残留名称缓存，并在缓存缺失/过期时打开本机应用自动重扫一次。验证：Debug 编译通过。

6.26.6 无 Wi-Fi 自动热点：用本机 `shortcuts sign --mode anyone` 制作并内嵌单个 Apple 签名快捷指令 `HotspotToggle.shortcut`（`is.workflow.actions.personalhotspot.set`，`operation=toggle`，一个指令切换开/关）；位置设置新增「自动热点」区（添加热点快捷指令、无 Wi-Fi 自动开热点开关）；传送位置时若无回环通道（无 Wi-Fi/热点网桥接口），自动运行快捷指令开启热点并等待接口就绪；点击「恢复位置」后关闭热点（失败终止仅关闭由本 App 开启的热点）。验证：Debug 编译与资源打包通过；真机快捷指令导入、热点切换与自动触发待验收。

6.26.5 更新加载窗去重：软件更新使用独立 `UpdateInstallingOverlay` 时，`GlobalBusyOverlay` 自动隐藏其他来源的全局忙碌遮罩（如后台侧载页仍观察 `SideloadManager.isBusy` 产生的遮罩），避免「准备续签…」两层玻璃卡片重叠；更新遮罩结束后延迟恢复其他遮罩。验证：Debug 编译通过。

6.26.4 残留应用名称修复：本机应用扫描的残留数据改为复用 `AppContainerIndex.resolveMetadata` 与文件-应用数据一致的容器名称解析，并遍历完整 `iTunesMetadata` 候选路径（根目录、Library、iTunesMetadata）读取 `itemName`/显示名、版本与归属；名称仍未解析时回退 `wq_container_display_name`。验证：Debug 编译通过。

6.26.3 应用图标缓存预热与预加载：`AppIconStore` 初始化时同步预热 `GTGoAppIcons` 磁盘缓存，列表首帧直接显示已缓存图标；`SideloadManager` 在侧载主页预加载独立应用本地图标，并将解析出的本地图标写回 `AppIconStore` 内存与磁盘缓存，下次启动直接复用；自定义/还原图标时清理对应旧缓存。验证：Debug 编译通过。

6.26.2 共享文件直接读取与预览修复：`FileAccess.grantAccess` 在 `.direct` 模式跳过 hotd0g；`AppModel(externalContainerURL:title:)` 以真实目录读取探测判定本 App/App Group 目录直接模式，不再走沙箱逃逸；新增 `externalBrowserPresentation(model:)` 为共享文件与外部应用包浏览器挂载与主文件区一致的 `quickLookPreview`、`fullScreenCover` 交互图片预览、资料/分享/弹窗与忙碌遮罩，修复共享文件图片点击无预览。验证：Debug 编译与回归测试通过。

6.26.1 子应用入口与容器名称图标修复：侧载主页子应用长按/更多菜单补齐「修改名称」「修改图标」「修改包名」入口（与子应用抽屉一致），并显示子应用忙碌遮罩与操作结果提示；应用组名称解析补充已知 Apple 分组映射、直接 bundle 路径/名称解析与可读回退名；扩展数据（PluginKitPlugin）容器自动关联父应用 Bundle ID，使用父应用图标与名称展示，修复扩展图标错配为文件夹或无关符号。验证：Debug 编译与回归测试通过。

6.26.0 独立应用名称与图标自定义：独立应用详情新增「修改名称」「修改图标」，修改前自动把原应用包完整备份到 `Documents/GTGoAppBackups/OriginalApps`，修改名称会同步更新 Info.plist 与本地化 InfoPlist.strings，随后按原 Bundle ID 重签覆盖安装并保留数据容器；自定义状态持久保存，后续续签/重签/重装自动继续应用自定义名称与图标；支持「还原默认名称与图标」，使用备份中的原始名称与图标键恢复并重签安装。验证：Debug 编译与回归测试通过。

6.25.0 文件体验补全：文件首页将「广铁通搜索」改名「附件搜索」并移入「广铁通2.0」分组；「浏览文件」移除「目录」分组标题与底部访问方式文案，顶部增加全盘搜索框，仅回车或点按「搜索」后执行全盘搜索（不实时触发）。应用容器图标：WQ 图标加入占位图检测，App Store 第三方图标改由 `AppIconStore` 异步缓存补全，应用组自动关联应用名称与图标，内部守护进程显示可读名称与分类图标；本机应用残留数据恢复读取 `iTunesMetadata.plist` 名称/版本/归属并在列表用 App Store 缓存补全名称图标，企业应用修复图标读取授权。共享文件「其他 GTGo 文件」新增应用图标缓存、Application Support、Library/Caches 与 tmp 入口。浏览文件在「整机根目录」后新增「自定义路径」入口（输入绝对路径直达）；独立应用支持「修改包名」（按新包名重签安装、迁移旧数据容器、卸载旧应用，无法免重装改包名），子应用支持免重装修改包名（改写 Info.plist/LC 元数据并保留原数据容器）；子应用还支持免重装修改显示名称与自定义图标（相册选图保存 160px PNG 并更新 Info.plist 与记录）；子应用窗口失焦时右侧操作按钮统一为纯灰度，与左侧按钮一致。独立应用列表的签名描述直接显示签名账号邮箱。验证：Debug 编译与文件首页、共享文件、包名后缀 UI 回归通过。

6.24.0 WQ Files 核心移植与窗口体验：直接移植最新 WQ Files（GPL-3.0-or-later）的容器标签与应用名称/图标解析核心到 `WQContainerLabels` —— 通过 container manager `container_query` 一次枚举全部容器标识、容器 xattr `containermanager.identifier` / `containermanager.identity`、`LSApplicationWorkspace` 容器映射、LaunchServices 数据库与元数据兜底解析每个容器的 Bundle ID，再用 `wq_display_name` 与 `LSApplicationProxy.localizedName` 获取标准名称；修复缓存 Bundle ID 覆盖真实名称导致的部分应用名缺失；应用容器目录逐行异步加载 WQ Files 风格应用图标（UIKit 图标 API、`iconDataForVariant:`、应用包 PNG 回退）。容器映射与名称在打开目录时一次解析并共享给文件浏览与本机应用扫描。子应用窗口：Dock 长按菜单按「切换到该应用、还原中心小窗、隐藏/显示标题栏、进入/退出画中画模式、进入/退出全屏模式、进入独占模式、最大化窗口、最小化窗口、关闭应用」排序并给操作项配上对应图标；从窗口模式切独占模式新增确认弹窗说明会结束其他子应用进程；标题改为带右侧三角形的胶囊玻璃按钮，点按展开菜单时旋转 90°。所有忙碌加载遮罩改为独立高层级 UIWindow，保证在抽屉/弹窗之上显示。验证：iOS 27.2 模拟器 XCUITest 浏览文件与本机应用列表回归通过；真机完整名称、滚动性能、窗口菜单/独占确认待验收。

6.23.0 应用容器命名与性能：浏览文件的应用数据、应用组、扩展数据、内部守护进程与应用包容器列表通过共享 `AppContainerIndex` 解析为标准应用名、Bundle ID 与分组 ID（对齐 WQ Files），并复用已扫描应用名称/体积缓存，不再显示 UUID 代码；容器目录统计跳过逐项递归扫描，打开入口后才加载并显示进度条。本机应用列表移除启动自动扫描（改为打开抽屉或下拉刷新时加载），图标改为后台异步加载与缓存，扫描不再逐应用读取元数据/备份/递归统计，残留数据与文件容器索引共用一次扫描。修复浏览文件部分入口 SF Symbols 缺失导致的白板图标。验证：iOS 27.2 模拟器 XCUITest 浏览文件与本机应用列表回归通过；真机容器命名与长列表滚动性能待验收。

6.22.1 文案精简与更新提示去重：软件更新页在自更新期间不再同时在遮罩、卡片内进度与安装按钮三处重复同一状态，仅保留全局忙碌遮罩和按钮「安装中…」；精简本机续签全部阶段提示（准备续签/获取安装包/解析安装包/安装中、上传与安装进度、成功与失败提示），并统一精简全应用界面说明、设置页脚、快捷指令描述、配对/位置/存储/子应用/浏览器/人资等提示文案。验证：iOS 27.2 模拟器 XCUITest 侧载设置、浏览文件、续签日志与本机应用选择四项回归通过并归档截图。

6.22.0 增强与修复：「浏览文件」二级页将四个 WQ Files 容器入口、检测可用的系统目录（设备媒体 Media、系统与用户数据 Library、用户数据 mobile、应用与共享容器 Containers、应用包、系统数据、系统应用组、应用包与系统容器等）与「整机根目录（/）」合并在同一分组，整机根目录固定最后；不可访问/无权限的特殊目录不显示，底部不再显示原始 hotd0g 错误日志；应用组目录列表增加 LaunchServices 应用组路径与 `wq_list`/`wq_hotdog_list_dir` 回退，修复应用组打不开的问题；本机应用排序菜单将默认「安装日期」置为第一项；商店应用的未知 Apple ID/商店区域字段不再显示「未知」而是直接省略；App Store 图标缓存读取、网络查询与解码改为后台批量处理，图标结果按批次发布，修复本机应用列表上下滑动卡顿。验证：iOS 27.2 模拟器 XCUITest 覆盖「浏览文件」合并入口与排序菜单顺序、本机应用列表选择回归，全部通过并归档截图；真机应用组目录访问、特殊根目录可用性与长列表滚动性能待验收。

6.21.0 功能增强：文件页「浏览文件」改为标题为「浏览文件」的二级入口页，直接显示 WQ Files 风格的「应用数据 / 应用组 / 扩展数据 / 内部守护进程」四个容器入口，并新增「整机根目录（/）」入口，不再预先扫描整机根目录和应用列表；存储空间缓存扫描改为快速目录扫描（直接列举容器、`gt_measure_directory` 快速统计并仅保留 ≥64KB 项、按需读取应用名），新增阶段标题、当前应用、完成数/总数、百分比与进度条，清理改用 `gt_purge_directory`；安装时确认包名弹窗改为自定义勾选条目「快捷加尾缀」，勾选后只把带尾缀包名填入输入框，不再自动开始安装，需手动点「确认安装」。验证：iOS 27.2 模拟器 XCUITest 覆盖「浏览文件」入口页、缓存扫描进度、快捷尾缀勾选弹窗，全部通过并归档 4 张截图；真机四容器路径浏览与全机缓存性能待验收。

6.20.1 修复与增强：账户应用中「没有关联描述文件」的 App ID 即使本地显示已安装（如随主应用安装的历史扩展 ID）也支持长按「注销 App ID」，确认框会提示该 App ID 无关联描述文件可直接注销；只有「已安装且关联有效描述文件」的 App ID 才继续禁止注销并提示先卸载。验证：iOS 27.2 模拟器 XCUITest `testInstalledExtensionAppIDWithoutProfileCanBeDeleted` 通过并归档 2 张截图；真机真实 Developer Portal 注销扩展 App ID 待验收。

6.20.0 功能增强与修复：侧载设置新增「诊断 → 续签日志」，手动、自动与定时续签逐条记录应用名、Bundle ID、动作、触发方式、成功/失败、有效期与错误，最多保留 300 条并支持二次确认清空；修复快捷续签目标仅列出 IPA 书库条目，改为与实际「独立应用」一致的已安装书库应用 + 当前账号签名的已安装侧载应用（含 GT Go 自身与 LiveContainer）；修复独立应用详情「浏览应用包内容」首次点击黑屏——改为独立弹层并同步创建 `AppModel`，首次点击即可显示应用包内容。验证：iOS 27.2 模拟器 XCUITest 覆盖续签日志查看/清空、快捷续签目标列表与应用详情直接打开应用包内容，三项全部通过并归档 4 张截图；真机续签日志持久化与各真实续签路径待真机验收。

6.19.0 功能增强：文件页大标题改为「文件」，「最新」分组标题改为「广铁通2.0」；「浏览文件」升级为整机根目录与应用容器浏览器（hotd0g 可达根、应用/扩展容器、共享应用组，支持搜索与长按复制；根目录不可访问时仍可浏览全部应用容器），进入任意目录后复用文件浏览器并补齐路径授权；「存储空间」重写为统一扫描并清理整机所有应用与扩展的 `Library/Caches` 与 `tmp`（多选/全选、重新扫描、查看目录、二次确认、结果统计，GT Go 自身缓存保护，保留导出清单与按账户查看）；「共享文件」改为多分组汇总 GT Go 全部接收、存档与备份目录（共享文件、分享收件箱、IPA 书库、已签应用副本、GTGoAppBackups、软件源缓存、续签描述文件、子应用与数据、文稿目录）；参考 WQ Files 最新版移植「新建文件」，并评估其近期更新（磁盘占用、合并文件夹、永久删除、文件锁定、ZIP64 已在 GT Go 实现；文本/plist 搜索、全屏图片缩放、Save to Files、行号暂未移植）。验证：iOS 27.2 模拟器 UI 测试覆盖整机浏览、全机缓存扫描清理、共享文件汇总与新建文件，归档 10 张截图；真机访问与清理待验收。

6.18.1 修复：多窗口层级与置顶——子应用窗口改为挂载到独立透明透传浮层 `UIWindow`（`GTGuestOverlayWindow` / `GTGuestOverlayRootView`），不再直接添加到 SwiftUI `UIHostingController.view`，避免 SwiftUI 打乱层级并消除运行时层级告警；浮层窗口与根视图的 `hitTest` 仅命中子应用窗口/Dock，其余触摸透传宿主；后台窗口被触碰获得焦点时可靠 `bringSubviewToFront` 置顶并前置显示。修复账户应用注销 App ID 时加载遮罩被抽屉遮挡——`AccountAppsSheet` 增加 `BusyOverlay`，注销等待期间菊花与「正在注销 App ID…」显示在抽屉上层。

6.18.0 功能增强：子应用窗口标题栏可点击打开布局菜单，支持半屏（左/右/上/下）与 1/4 屏（左上/右上/左下/右下）八种快捷填充，窗口在选定区域全屏填充并同步场景尺寸；标题菜单新增显示比例 50%–200% 拖动条，按 LC 方案调整场景逻辑尺寸并配合内容视图变换，实现应用布局自适应缩放而非改变窗口大小（每应用记忆）；菜单新增「还原窗口」（恢复标题栏并居中窗口化，与 Dock 长按一致）与「隐藏标题栏」，Dock 长按提供显示标题栏、还原中心小窗及完整六项窗口操作（始终包含关闭/最小化/最大化/独占/伪独占/画中画）。窗口宽度不足（<320pt）时隐藏标题栏六个按钮并将其按原从左到右顺序放入标题菜单一行，避免拥挤；标题栏高度由 44pt 压缩至 36pt 以扩大内容区。侧载设置新增默认开启的「窗口圆角」开关，关闭后窗口四角为纯直角；账户应用支持长按未安装 App ID 注销删除（调用 Developer Portal `deleteAppID`，已安装项禁止删除）。同时修复应用信息/描述文件闪退、快速刷新未安装书库项误入独立应用、IPA 书库位置与菜单整理、本机 GT Go 续签仅刷新描述文件等 6.17.13 修复。

6.17.13 修复与增强：修复点击独立应用「应用信息」「描述文件」闪退——`InstalledAppInspector.localizedFieldName` 字典存在重复键导致 Swift 运行时陷阱，已去重并通过模拟器界面测试。子应用窗口状态记忆——每个子应用仅保存小窗/最大化/伪独占三种状态，下次窗口模式启动恢复上次状态；多个应用可同时保持伪独占，Dock 切换只置前不再退出伪独占，长按 Dock 增加「退出伪独占模式」。IPA 书库位置与菜单整理——「IPA 书库」移至「软件源」下方独立区域，已安装应用长按菜单移除「从 IPA 书库删除」，删除仅保留在未安装书库条目。快速刷新安装判定收紧——仅 LaunchServices 路径/代理身份/仍存在的本地缓存路径才视为已安装，未安装书库项不再被误加入独立应用。本机 GT Go 续签改为仅调用 `refreshSelfProfile()` 更新描述文件，不重装或覆盖应用包。

6.17.12 修复与增强：独立应用与 IPA 书库拆分——已安装的独立应用留在「独立应用」并显示已安装状态/有效期与续签按钮；未安装 IPA 单独进入「IPA 书库」，按钮固定为「安装」并弹出独立应用/子应用选择，长按菜单支持从书库删除；「全部续签」以及到期/定时续签只筛选已安装的书库条目，不再误续签或安装未安装 IPA。修复快速刷新信息缺失：候选 Bundle ID 统一保留真实大小写，同时从安装路径、LaunchServices 路径、本地已签副本（目录大小写不敏感）、SideStore 缓存 App.app 的 Info.plist 回退名称/版本，并从这些路径与 RefreshedProfiles 读取最新描述到期时间，恢复 LiveContainer 等应用名称/版本/到期显示。新导入 IPA 时自动从 Asset.car/宽松图标提取并缓存应用图标（支持 Assets.car）；已安装书库应用统一使用独立应用的安装行与完整长按菜单（含重新签名/重新安装/删除书库 IPA）。

6.17.11 修复与增强：按 SideStore 源码真实流程重做续签/重签/重装——SideStore Refresh 仅拉取新描述文件并通过 misagent 安装，不重签重装应用；Resign 使用本地缓存应用重新签名并发送安装；Reinstall 走完整安装流程（下载/使用原始 IPA 后重签安装）。GT Go 对应：`renewInstalledApp`/已安装书库项/自身/自动续签改为 `refreshInstalledAppProfileUnlocked`，调用 `SideloadSigningService.fetchFreshProvisioningProfilesForRefresh` + `SideloadDeviceEngine.installProvisioningProfiles`（misagent_install），保存 `Sideload/RefreshedProfiles` 并更新 UI/缓存；`resignInstalledApp` 使用当前安装包/本地已签副本重签安装；`reinstallInstalledApp` 优先书库原始 IPA 否则本地副本；详情页提供「刷新/续签（更新描述）」「重新签名（本地副本）」「重新安装（原始 IPA / 本地副本）」。修复快速刷新 canonical Bundle ID、配置页闪退、独立应用秒显缓存等一并包含。

6.17.10 修复与增强：修复点击「查看应用配置」闪退——`InstalledAppPlistView` 改为初始化时预生成纯字符串行，移除 Any 字典跨视图传递与文本选择绑定，并为 `summaryValue` 增加递归深度/数量上限。修复快速刷新导致 LiveContainer 显示小写占位名、版本「—」与到期缺失——`scanManagedSideloadAppsFast` 保留候选/书库/缓存中的 canonical Bundle ID（不再使用小写 ID 查询 LS 代理和拼副本路径），SideStore 缓存映射同时记录真实 Bundle ID。独立应用秒显——新增 `managed-sideload-cache.json` 持久化轻量侧载列表，启动与关闭全量管理时同步加载，随后快速刷新更新并回写，不再出现进入页面短暂「暂无独立应用」。拆分续签与重装逻辑：续签始终优先当前安装包/本地已签副本重签更新描述（`renewSourceURL` 先安装包后备份再 SideStore 缓存），不因书库旧 IPA 降级；重新安装优先使用书库原始 IPA， 缺失才回退本地副本；详情移除重复「重新签名」按钮。

6.17.9 修复与增强：独立应用描述文件与有效期改为轻量定向刷新——新增 `refreshManagedSideloadAppsFast()`，只汇总 GT Go 自身、IPA 书库、已签副本（AppBackups）、已扫描侧载应用和 SideStore App Group 缓存中的少量 Bundle ID，优先读取实际安装包 embedded.mobileprovision、SideStore `ProvisioningProfiles/*.mobileprovision`（最新续签描述）、缓存 App.app 描述与本地已签副本描述，取最新到期时间/团队并同步更新名称、版本和图标，不触发全量扫描；启动、回到前台、打开侧载页及切换开关时自动运行。关闭「本机应用管理」后仍保留此快速刷新，独立应用仍可及时显示最新描述且内存更轻。缓存仅作最后兜底，避免旧缓存覆盖更新后的描述。

6.17.8 修复与增强：全面汉化应用详情、描述文件、配置查看器、应用扩展与资源界面（General Metadata→通用信息、Provisioning Profile→描述文件、Info.plist→应用配置、App Extensions→应用扩展、Resources→资源、状态 Active→有效，常见 Info.plist/描述文件键显示中文名并保留原始键）；修复点击「查看本机应用」卡死——抽屉打开仅在列表为空时扫描，App Store 应用图标不再同步遍历本机包/副本，改为轻量 iconPath/内存缓存与异步图标匹配（仅侧载应用读取已签副本/SideStore 缓存）；侧载设置新增「本机应用管理」开关（默认开启，关闭后停止扫描并隐藏本机应用入口）；精简界面说明为单行；修复升级 GTGo 后之前续签的 LiveContainer 描述文件失效——启动加载缓存时从本地已签副本 `AppBackups` 自动补齐 profileExpiration/teamIdentifier/icon，详情页同时回退已解析描述文件到期时间。

6.17.7 修复与增强：借鉴 SideStore 重做已安装应用详情与长按操作——详情展示应用头部、状态、版本、签名账号/团队名称/团队 ID、有效期/刷新时间/安装时间、可执行文件、Application ID、商店区域，新增可展开的 Provisioning Profile 详情（名称/UUID/团队/Application ID/创建与到期时间/平台/登记设备数/调试权限/完整字段）、Info.plist 全键值查看器、App Extensions 列表与扩展 Info.plist、应用包内容浏览器、数据文件夹入口；操作区新增打开应用、刷新/续签、重新签名、本地副本重新安装、备份已签应用包（ZIP 至 Documents/GTGoAppBackups）、卸载。本机应用列表长按/省略号菜单与独立应用列表长按菜单同步加入应用信息、描述文件、浏览应用包内容、备份应用包等入口。受限于 iOS 沙箱未移植 JIT 调试附加、桌面图标替换与停用操作。

6.17.6 修复与增强：商店应用账户与区域识别增强——`WQCompat`/`gt_ls_proxy_info` 增加 `bundleURL`、`storeFront`/`storefrontId`、Apple ID/DSID 代理 selector 与 KVC 回退，`GTMetadataSerialize` 补充账户字段并保留 description 供邮箱提取；`SideloadManager` 读取 iTunesMetadata 时增加 Data 容器、Bundle 父目录、标准 `/private/var/.../Bundle/Application/<UUID>` 多路径回退并先用 LaunchServices 解析缺失的 bundlePath，账户解析支持 `_` 前缀键与邮箱正则，新增 `storeFront` 商店区域字段并在 Apple ID 未知时至少显示区域（如中国区 143465）。独立应用图标修复——`AppIconStore` 按当前区域→国区→港区→台湾→美区→泰区→日/韩/新/英/加/澳/德等商店依次匹配缺失图标；本机应用长按菜单与操作菜单新增「打开应用」。

6.17.5 修复与增强：全部快捷指令支持 iOS 26+ `supportedModes` 后台/前台模式，默认关闭「运行时显示」纯后台运行；`RenewSideloadedAppsIntent` 直接调用 `SideloadManager.renewForShortcut` 全程 silent 续签，不弹窗不跳界面；`InstallIPAIntent` 后台静默导入并自动安装（未登录 Apple ID/未配对时返回失败提示，开启运行时显示则弹出安装方式选择）；所有快捷指令返回布尔状态与中文对话消息，可用于「如果」判断成功。独立应用列表长按/详情新增「打开应用」（私有 LaunchServices）。续签有效期与图标修复：接受 v3/v4 安装缓存避免升级后长扫描，重扫保留上次到期时间并回退本地已签副本 embedded.mobileprovision，书库/自续签/已安装续签均写回缓存；已安装应用图标支持从已签副本与 SideStore 缓存 App.app 的 Assets.car 读取，修复 LiveContainer 等无 App Store 图标的应用显示字母占位。

6.17.4 修复与增强：修复续签成功后信任跳转误落「设置 → App」列表的问题——iOS 26/27 优先尝试 `prefs:`/`settings-navigation:` 与 `App-prefs:root=General&path=VPN` 直达 VPN 与设备管理，受限时只打开「设置 → 通用」入口并保留完整路径提示（不再误跳 App 列表）。修复独立应用列表中 GT Go 自身版本滞后（安装 207 仍显示 206）——`applyingCurrentAppVersion` 始终用当前进程 `Bundle.main` 版本覆盖自身条目，安装缓存版本升至 4 自动丢弃旧缓存；修复续签后重启出现「未读取到描述文件」——书库续签、自续签与非书库续签均把新描述文件到期时间写回 installedApps 缓存，元数据补全时回退书库 expirationDate，重启后继续显示正确剩余天数与续签状态。

6.17.3 修复与增强：多窗口操作焦点切换——仅焦点窗口的左右操作按钮高亮，背后窗口操作按钮置灰；点击/操作背后窗口任意按钮或内容时自动将其置顶并获得焦点，原焦点窗口退后置灰，最小化/关闭后自动转移焦点。续签保持原包名修复——缓存副本的扩展 Bundle ID 若与已安装主包名前缀不一致（如 iload/SideStore 安装的 LiveContainer），按公共点分前缀映射为 `<已安装主包名>.<扩展后缀>` 并通过主描述文件签名，不新建扩展 App ID、不追加 .GTGo 尾缀。应用容器内容浏览修复：`AppDataBrowserView`/`SharedFilesBrowserView` 使用独立 `CompatRouteNavigationStack` 与本地路由目标，文件夹进入与文件预览恢复响应。软件源图标补充：描述缺少 `iconURL` 时按 `tintColor` 回退占位，下载校验后从 IPA 提取主图标并缓存供源列表/应用详情继续显示；Dock 展开态圆角改为与应用图标一致的 11pt 弧度（不再使用半圆胶囊），收起竖条保持小圆角。桌面 WebClip 快捷方式直达修复：`gtgo://subapp?bundle-id=...&mode=...` 直接调用 `SubAppManager.launch`，不再切换侧载 Tab 或弹出旧子应用面板；独占模式启动前用全局空白遮罩覆盖宿主界面，子应用面板点击启动立即关闭并直达 guest，消除闪烁跳页。子应用长按/菜单新增「复制 Bundle ID」与「保存应用图标」（保存到系统相册）；快捷指令新增「安装 IPA」，可填 http(s) IPA 网址或传入 .ipa 文件，导入书库后弹出独立应用/子应用安装方式选择。

6.17.2 修复与增强：本机已安装应用续签严格保持原有主 Bundle ID 与全部扩展 Bundle ID 不变，不再生成 `.GTGoXXXXXX` 尾缀、不再新增扩展 App ID；续签只复用当前账号已注册的主 App ID 与主描述文件，扩展已单独注册时复用原扩展描述文件、未单独注册时使用主描述文件签名（与 SideStore 使用主描述文件一致）；覆盖续签跳过包名编辑确认，续签成功后自动清理旧版逻辑为应用扩展生成的 `.GTGoXXXXXX` 冗余 App ID。应用管理顶部「应用 / 缓存清理」改为系统分段控件，渠道/归属/排序/顺序筛选合并为单行液态玻璃菜单胶囊；软件源应用按钮改为直接「安装」，下载校验后直接弹出独立应用/子应用选择，无需先加入书库再点安装。App Store 应用归属识别增强：hotd0g 新增 `/private/var/containers` 访问并从 iTunesMetadata.plist 解析 Apple ID 邮箱/DSID，同时解析 installation_proxy 顶层/嵌套账户字段与 LSApplicationProxy KVC 账户键。子应用小窗实现真实画中画：基于 AVKit `AVPictureInPictureVideoCallViewController` 内容源，启用后切换到桌面仍以系统画中画窗口运行，可从系统画中画还原；主 App 增加 `audio` 后台模式；移除 PID 复制与缩放菜单，右侧按钮改为画中画图标直接切换。伪独占按钮从 Dock 移到窗口右侧圆形按钮（右侧依次为独占、伪独占、画中画且画中画在最右），Dock 只保留应用图标与应用列表；右侧圆形按钮跟随系统 tintAdjustmentMode 与左侧按钮同步置灰；小窗最大化时窗口铺满全屏、操作栏延伸覆盖状态栏且同色无分界线。

6.17.1 修复与增强：小窗顶部操作栏改为 macOS 布局（左侧红/黄/绿关闭、最小化、最大化，标题居中，右侧蓝色圆形四角方形线条独占按钮与感叹号圆形更多按钮；子应用列表独占模式图标同步为纯色线条 viewfinder），右下角缩放箭头改为贴角半透明小弧形；Dock 收缩态支持点击展开，展开态移除「全部最小化」按钮，「我的应用」点击执行全部最小化并回到侧载页，修复背后窗口顶部操作栏无法点击（按活动窗口矩形透传触摸）；长按桌面图标「应用列表」快捷操作与深链进入侧载页时同时最小化所有小窗应用。桌面快捷方式改为 App 内本地回环 HTTP 服务 + 内置 Safari 触发系统「此网站正尝试下载配置描述文件」允许提示，允许后系统提示已下载、前往设置安装即可，无需保存到文件（修复 iOS 27 SFSafariViewController 不支持 data URL）；子应用默认开启 SDK 版本伪装（按 Mach-O 链接 SDK 还原 dyld 版本）与隐藏注入痕迹，新增按应用「兼容性防护」界面（伪装 SDK 版本、隐藏注入痕迹、使用宿主 Bundle ID、不注入 TweakLoader，运行时 dlopen 加载并移除 Mach-O 注入加载命令），清理宿主/扩展 `__CFBundleIdentifier`/`__CFBundleName` 环境标识；本机已安装应用续签新增本地已签应用副本缓存（安装/续签后缓存 `.app`），续签直接使用缓存、可授权读取的已安装 `.app` 或 SideStore Apps 缓存重签覆盖，不再要求原始 IPA，保留 Bundle ID 与数据容器；软件源列表、软件源应用列表与详情页优先加载描述中的 `iconURL` 远程图标（带磁盘缓存），无图标才回退文字占位。

6.17.0 修复与增强：修复独立应用图标与有效期倒计时（本机应用缓存版本升级自动重扫、解析安装包图标与 embedded.mobileprovision 到期/团队、GT Go 自身回退当前描述文件到期时间）；增强商店应用 Apple ID/DSID 归属提取；侧载设置新增「安装时确认包名」开关（安装/续签弹窗可编辑 Bundle ID，支持快捷加尾缀或直接使用原包名），账户区「导入证书 P12」移至「退出当前账号」之前；子应用默认以窗口模式启动并可在侧载设置切换默认方式，移除「管理子应用」窗口入口、操作直接外置到子应用行菜单/长按，重复安装可选覆盖/全新，桌面快捷方式可选窗口模式/独占模式并给出清晰安装引导，全屏/小窗口文案统一为独占模式/窗口模式；小窗对齐 LC 布局：标题下拉菜单（PID/复制 PID/画中画/缩放比例）、最大化占满除顶栏、贴边圆润液态玻璃可收缩 Dock（滑动展开/收缩、上下移动、跨半屏换边、全部最小化、显示应用列表、伪独占模式隐藏顶栏不打断应用并可随时还原）；修复全屏子应用内应用列表快捷项回跳侧载页；本机应用列表顶部切换按钮移除底纹块。

6.16.0 修复与增强：修复子应用小窗口启动闪退（iOS 26+ 为缺少场景清单的子应用自动注入最小 UIScene 配置与兼容 SceneDelegate，GTLiveProcess 扩展补 App Group 权限）；独立应用列表纳入本机由当前账号签名的已安装侧载应用（GTGo 自身、LiveContainer 等），显示有效期倒计时并支持续签（直接读取已安装 `.app` 重签覆盖，沿用旧 Bundle ID/数据容器，不再追加后缀）、卸载与详情，续签全部/定时续签也覆盖已安装应用与 GTGo 自续签；账户应用（App ID）列表显示描述文件有效期倒计时并增强远端描述文件解析；应用快捷菜单「应用列表」直接强制进入侧载功能页；子应用重复安装提供覆盖安装（更新）/全新安装（新 Bundle ID 与独立容器）选择；子应用长按/菜单新增「发送到桌面快捷方式」，自动生成带图标的 WebClip 配置描述文件。

6.15.0 修复与增强：本机证书列表按序列号去重（同证书的导入 P12 与账号证书只显示一条），账号证书同样提供导出按钮，登录/签发后自动清理同序列号重复文件；修复子应用启动时 PKCS#12 解码失败——子应用签名改用证书 DER + 私钥 DER 通过 `SecIdentityCreate` 直接创建签名身份，不再依赖自建 PKCS#12 导出；应用快捷菜单新增「应用列表」快捷项（任意状态强制打开子应用列表抽屉，全屏子应用运行时触发会弹窗确认是否中断当前应用）；检查更新新增渠道判断，独立版 GT Go（带侧载功能、原始包名、非外部 LiveContainer）直接使用 GT Go 自更新（自续签）下载并安装自身，不再优先拉起 SideStore/LiveContainer/AltStore。

6.14.0 修复 Apple ID 登录与界面细节：SRP 登录请求携带 `X-Apple-Client-App-Name` 等头（2026-12-25 起 Apple 对缺少该头的登录直接返回 -20970），对 -29004 自动更换 Anisette 身份重试；本机 Anisette 只使用本机 ADI 组件，不再自动回退远程服务器；双重认证先通过 `GET /auth` 获取受信任号码，让用户手动选择受信任设备/短信/语音后才发送验证码请求；修复登录 Apple ID 抽屉与证书导出分享面板首次点击后自动收起（弹层从 List 内 Section 上移到外层容器）；本机应用与缓存清理左上角改为系统液态玻璃「选择」菜单（轻点切换选择/取消，长按全选/反选/全不选）；本机应用归属按渠道显示侧载签名账号、企业名称与商店 Apple ID/购买 DSID。

6.13.1 修复侧载 Apple ID 登录：自动 Anisette 线路增加请求级/Provisioning WebSocket 级/整流程重试与退避，剔除失效的 Windows 线路并只选 macOS ADI 服务器；本机 ODA 增加组件检查/获取/下载/解压/校验实时进度，同时将常见 GSA 错误码转为中文提示。

6.12 子应用运行时源码位于 `GuestRuntime/`，构建脚本自动将 TweakLoader.dylib 与 GTLiveProcess.appex 编入 App；许可证与移植说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
