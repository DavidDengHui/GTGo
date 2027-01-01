# 考勤模块分析与 API 直连改造记录

> 最后更新：2026-12-15 晚（beta62：全原生 UI + 引擎会话修复 + 双域名）

## 0.5 beta62 关键修复（本日最终结论）

### 0.5.1 引擎会话缺失（beta61 打卡失败真因之一）

- 密码登录发生在 URLSession（`HTTPCookieStorage`），但 **WKWebView 有独立的 Cookie 仓库** — 隐藏引擎中的页面一直是未登录状态，被重定向到登录页
- 后果：页面内 DOM 透传打卡无法完成（页面停在登录页/地址解析卡住），业务 API 全部 4xx/5xx
- 修复：
  1. **引擎表单登录优先**：`loginWithPassword` 先在 WebView 内填表提交（浏览器持有完整会话），失败才回退原生 RSA POST
  2. **Cookie 回灌**：`pushCookiesToEngine()` 把共享 jar 的会话 Cookie 写入 WKWebView store（兼容已登录老用户升级）

### 0.5.2 业务 API 的 URL 形态（geocheck 405 真因）

- 旧代码：`/hcm/api/<action>?app_type=service` + body 带 `api_name` → 服务网关路由，业务 action 一律 405/403/501
- 浏览器真实形态：**裸路径** `/hcm/api/<action>`，body 仅是加密信封，WAF JS 自动追加 `HKPQZIqe`（query + header）
- 修复：`HCMClient.call` 全部改裸路径、去 `api_name`、Content-Type 改 `application/json`

### 0.5.3 引擎通道三要素（缺一不可）

1. **已登录**的 WebView（见 0.5.1）
2. 停在**具体业务页**（打卡页 `common_model_nav`）——裸 SPA 壳上 POST 会 405；JSL 只给已初始化的业务路由签名
3. **同步 XHR**（`open(..., false)`）——注入的异步 XHR 命中率极低；同步 XHR 实测 200

### 0.5.4 微信 UA

- wx 域名是微信 H5 入口，页面请求 UA 为 `MicroMessenger/8.0.81`
- 引擎统一使用该 UA（clearance、页面、API 全程一致）

### 0.5.5 残余问题：边缘 WAF 随机拦截

- 同一接口同一页面，连续请求随机返回 403/404/400/500/501/502/503/504/505（本机网络经大量探测后尤其明显）
- 缓解：RequestGate 短重试(2次) + **整页重载换新 HTTP/2 连接后重试一次**（`reloadPage`）
- 用户真机网络环境不同，命中率预计显著更高

### 0.5.6 打卡降级链（beta62）

```
signInSubmit（原生三连，经引擎同步 XHR）
  ↓ 失败
submitPunch（DOM 透传：引擎已登录，页面自己完成全部签名与提交）
  ↓ 失败
显示错误
```

## 0.6 全原生 UI（beta62）

- **考勤日历**：`AttendData` 月列表 + `AttendDataDetail` 日详情 + `PunchRecord` 日打卡记录，全部原生渲染
- **申请列表**（补签/休假/出差/考勤确认）：`hcm.model.list` 原生列表
- **申请表单**：`hcm.model.meta` 驱动原生表单 + `hcm.model.create` 提交（DOM 表单仅兜底）
- **隐藏 WAF 底图要求**：WebView 仅作为 WAF 签名/会话载体，不再展示任何页面

## 0.7 完整打卡 API（已解密验证）

### 0.1 真实打卡序列（从 Proxyman 抓包解密，2026-12-15）

```
1. POST attend.signin.geocheck.without.regeo
   {latitude, longitude, accuracy, timestamp, hash}
   hash = MD5("\(latitude)\(longitude)\(accuracy)\(timestamp)hcm cloud")  ← 已验证匹配
   → {result: {success, matchtype, timestamp}}

2. POST time.sign.in.field.geo.check   （签到用 time.sign.in.punch.geo.check）
   {position: {lat, lng, accuracy, timestamp, type:0, icon:"icon-location",
               address:<字符串>, latitude, longitude,
               information:{origin_geo:{source:"wechat", coord_type:"gps",
                 location:{lat,lng,accuracy,locate:{lat,lng}}}}, gps:true},
    timestamp}
   → {result: {success, matchtype, timestamp, match_type, hash}}  ← hash 必须回传

3. POST time.sign.in.create
   {model: null, state: "fieldwork_vue"（签到为 "punch_vue"）,
    info: {
      timezone: "Asia/Shanghai", offset_minutes: 480,
      sign_type: "fieldwork"（签到推测为 "punch"）,
      images: "",
      geo_location: <同 position 结构>,
      timestamp,
      check_result: <第 2 步响应的 result 原样>,
      is_match_location: check_result.success,
      match_location: null,
      match_type: check_result.match_type,
      location_address: <地址字符串>,
      description: <外勤事由>,
      hash: <客户端生成的 32 位 hex>
    }}
   → 成功响应: {result: {success: true, id, time_punch_id, address, time, count, ...}}
```

### 0.2 响应加密格式（关键修复）

**新版服务端 dynamic 响应 = 三层结构**：
```
param = 3字符前缀 + swap(b64(b64( AES_CBC(JSON, key=dk, iv="fedcba0987654321") )))
```
解码步骤：
1. 去掉前 3 字符，还原 a/5/! 字符交换（a→5，!→a）
2. base64 解码 → 得到一个 base64 字符串
3. 再次 base64 解码 → AES 密文
4. AES-256-CBC 解密（固定 IV `fedcba0987654321`）→ 直接是 JSON

**旧版格式**（Swift 原有实现）：单层 base64 → AES → base64 包裹的 JSON。
`HCMCrypto.decode` 已同时支持两种格式。

**请求加密**（编码方向，无变化）：
```
param = 3字符前缀 + swap(b64( AES_CBC(b64(JSON), key=dk, iv=固定) ))
```

### 0.3 请求头必需项

- `HKPQZIqe`：瑞数 WAF 每请求 token，URL query 和 request header 各一份
- 仅由浏览器内 WAF JS 生成 → **所有业务 API 必须走 WebView XHR 通道**（client.call/webFetch）
- Cookie：`4IE9a2UzzhgQP`（WAF clearance）、`token`、`wechat_component_..._sso`、`__jsluid_s`

### 0.4 域名确认

| 域名 | 用途 |
|------|------|
| `wxd209e8d8d56cf2bf.hcmcloud.cn` | GT Go 使用（微信 H5 入口，公网可达） |
| `hcm.gzrailway.com.cn` | 生产正式入口（浏览器直接访问可用） |
| `10.160.15.80/hcm/` | 内网版（广铁通 e-mobile 走 VPN） |
| `gtapp.gzrailway.com.cn:7443` | 深信服 aTrust VPN 网关 |

两个公网域名走同一后端与同一套 API 契约。

### 0.5 WebSocket

`wss://<host>/hcm/web_socket/?EIO=4&transport=websocket` 为 socket.io，用于消息推送/在线状态，**与打卡提交无关**。打卡为普通 POST。

## 1. 系统架构

### 1.1 两套入口，同一后端

| 入口 | 域名 | 用途 |
|------|------|------|
| 公网版（微信 H5） | `wxd209e8d8d56cf2bf.hcmcloud.cn` | GT Go 直连此域名 |
| 内网版（广铁通 2.0） | `10.160.15.80/hcm/`（日志）/ `hcm2.guangzh.cr`（抓包） | 泛微 e-mobile 套壳 |

两套入口共享同一 HCM 后端数据，但访问路径和认证方式不同。

### 1.2 广铁通 2.0 架构（泛微 e-mobile 10）

- **Bundle ID**: `com.weaver.emobile10`，版本 10.0.69
- **门户服务器**: `10.160.11.239:8000`（Weaver OA 平台）
- **SSO 服务器**: `10.160.16.193:8000`
- **HCM 服务器**: `10.160.15.80/hcm/`
- **IM 服务器**: `10.160.16.190:6006`
- **安全**: 深信服 Sangfor VPN/审计 SDK
- **地图**: 高德 AMap SDK（含模拟定位检测黑名单）
- **框架**: ecode 混合框架，远程加载 JS bundle 渲染 H5 页面

### 1.3 广铁通打卡导航流程（日志证实）

```
1. 用户点击"考勤打卡"
2. GET /api/secondev/app/identify/setToken?appname=hcm&url=<三层URL编码>
   → 门户服务器颁发 SSO Token
3. GET /hcm/api/auth/login_by_sso?sso=customer_sso&next=<打卡页>&token=<SSO_TOKEN>
   → HCM 设置 Cookie 并重定向
4. 加载打卡页:
   /hcm/v/#/common_model_nav/info?c_model=TimeSignIn&meta_state=punch_vue
   &base_object_str=time.sign.in&model=TimeSignIn&key=time_punch_in&nav_state=vue
5. 页面 JS 渲染 → 用户点击签到/外勤 → JS 发 XHR 提交
```

### 1.4 WebSocket 结论

日志中 `ws://10.160.11.239:8000/api/online/webSocket` 是 Weaver 平台的 **IM/在线状态推送**，与打卡无关。日志显示该连接持续失败但不影响打卡功能。打卡提交走标准 HTTP XHR。

## 2. 关键发现：打卡页 meta_state 差异

| 参数 | GT Go 旧值 | 真实系统值 | 说明 |
|------|-----------|-----------|------|
| meta_state | `fieldwork_vue` | `punch_vue` | punch_vue 是合并页（含签到+外勤 tab） |
| key | `time_field_in` | `time_punch_in` | 对应 punch_vue 的 key |
| caption | `外勤` | `打卡` | 页面标题 |

- `punch_vue`：合并打卡页，包含"打卡"和"外勤"两个 tab
- `fieldwork_vue`：纯外勤页
- 签到用 `punch_vue`，外勤用 `fieldwork_vue`

## 3. API 直连失败根因（Repo Wiki 14-HCM-WAF对抗 确认）

### 3.2 根因

HCM 部署了**瑞数信息 (River Security) Botgate WAF**，三层防护：
1. **$_ts 挑战**：页面加载时 JS 计算 challenge → 生成 clearance cookie
2. **每请求 URL Token (HKPQZIqe)**：前端 JS hook XHR/fetch，为每个请求生成 token 附加到 URL query + header
3. **Clearance Cookies**：必须同步到 URLSession

`callNative()` 走 URLSession，虽然携带了 clearance cookie，但**缺少 HKPQZIqe 每请求 token**（此 token 由 WAF JS 在浏览器内动态生成）。
`client.call()` 走 `webFetch`（WebView 内 XHR），WAF JS 自动 hook 并附加 HKPQZIqe token → 通过。

### 3.3 修复

- `signInSubmit` 从 `callNative` 改为 `client.call()`（WebView XHR 通道）
- 按真实页面序列提交：geoCheck → fieldGeoCheck → create
- `HCMCrypto.decode` 支持新版双层 base64 dynamic 响应
- 打卡页 meta_state 修正：签到 `punch_vue` / 外勤 `fieldwork_vue`

## 4. 抓包分析

### 4.1 Proxyman 抓包结果（2026-12-15，全量解密）

- 导出文件：`/tmp` 附件（2279 条请求，含微信+浏览器+广铁通全操作）
- HCM 域名 `wxd209e8d8d56cf2bf.hcmcloud.cn`：157 条请求，全部成功解密
- 动态密钥 `dk` 从 `get_auth` 响应（hb4 格式）提取，全 session 不变
- 完整打卡三连请求已解密（见第 0 节）

### 4.2 容器数据分析

参考容器路径：`/Users/david/Documents/Work/GT-Files/参考资料/2B659490-2B2E-4B5D-8AE4-BD5695F2A131/`

关键数据：
- **Cookies**: `ETEAMSID=THIRDSSO_...`（SSO 会话），`customer_sso_app5_sso`（SSO token），`token`（JWT）
- **LocalStorage**: ecode 框架配置、HTTP 请求列表（52 个 API 路径）、用户信息
- **用户**: 邓晖，长沙电务段 → 长沙南无线闭塞（分析）工区，工号 201702857
- **租户**: `tclinv4koe`
- **登录方式**: THIRDSSO / openapi
- **应用日志**: `Library/Caches/Logs/` 含完整打卡导航流程

### 4.3 广铁通 Library 数据

路径：`/Users/david/Documents/Work/GT-Files/参考资料/Library/`

- WebKit NetworkCache：113 个缓存 blob（含 JS bundle 和部分 API 响应）
- LocalStorage：3 个 origin（门户、SSO、HCM）
- Cookies：5 个 cookie（内网 IP 域名）

## 5. 代码改动清单

### 5.1 HCMCrypto.swift — decode 修复

- dynamic 响应：双层 base64 + AES(固定 IV) + 直接 JSON
- 保留旧版单层格式兼容
- 请求编码不变

### 5.2 HCMModelService.swift — signInSubmit 重写

- 新签名：`signInSubmit(fieldwork:latitude:longitude:accuracy:address:remark:)`
- 完整三连序列：geoCheck → fieldGeoCheck → create
- 精确 payload：geo_location 嵌套对象、check_result 回传、timezone/offset_minutes
- 新增 `fieldGeoCheck` 和 `geoPayload` 辅助方法
- 签到 sign_type="punch"，外勤 sign_type="fieldwork"
- 保留 5 个 action 的降级链

### 5.3 HCMPunchView — 提交调用更新

- 传入真实 accuracy 和地址
- 网络失败自动回退 DOM 透传

### 5.4 HCMDOMService.swift — punchState URL 修正

- 签到：`meta_state=punch_vue`, `key=time_punch_in`, `caption=打卡`
- 外勤：`meta_state=fieldwork_vue`, `key=time_field_in`, `caption=外勤`

### 5.5 HCMWebEngine.swift — 流量拦截增强

- XHR 拦截：增加请求头捕获
- fetch 拦截：增加 headers 捕获
- WebSocket 拦截：open/send/recv/close/error 全事件
- `capturePunchPage()` / `dumpTraffic(label:)`
- 新增 `submitPasswordLogin`（WebView 表单登录候选通道）

## 6. 测试账号

- 手机号：13107015844
- 密码：见密码管理（不在文档中保存明文）
- 登录方式：密码登录（默认）

## 7. 待验证项

- [ ] signInSubmit 完整三连能否成功提交（需真机）
- [ ] 签到 sign_type="punch" 是否正确（抓包中只有外勤实例）
- [ ] 客户端生成的 hash 是否被服务端接受（32 位随机 hex）
- [ ] wifi check 是否必需（当前实现未调用）
- [ ] 出范围打卡（is_match_location=false）是否正常入库

## 8. 发布记录

| 版本 | 构建号 | 日期 | 内容 |
|------|--------|------|------|
| 2.7.3-beta.57 | 57 | 2026-12-15 | WebSocket 抓包 + punch_vue URL 修正 |
| 2.7.4-beta.59 | 59 | 2026-12-15 | signInSubmit 改 WebView XHR 通道 |
| 2.7.5-beta.60 | 60 | 2026-12-15 | 完整打卡 API 序列 + 响应解密修复 |
| 2.7.6-beta.61 | 61 | 2026-12-15 | 双域名自动故障切换 |
| 2.7.7-beta.62 | 62 | 2026-12-15 | 全原生 UI + 引擎会话修复（引擎表单登录/Cookie 回灌/裸路径/同步 XHR/微信 UA） |
| 2.7.8-beta.63 | 63 | 2026-12-15 | 日历切换渲染修复（稳定网格 ID/未来日期隐藏计划出勤/详情卡跟随月份）；考勤确认回退上月；申请表单 meta 多级兜底 |
| 2.7.9-beta.64 | 64 | 2026-12-15 | 打卡加固：wx_js_sign 预热、两次整页重载重试、DOM 兜底等待 18 秒重复点击 |
| 2.7.10-beta.65 | 65 | 2026-12-15 | 我的申请改为外勤/补签/休假/外出四标签；首页移除三个独立申请行；考勤确认先 auto_fresh 再列取；消息分页 |
| 2.7.11-beta.66 | 66 | 2026-12-15 | 新增「网页版考勤」：可见 WebView 直接打开原始站点（共享 Cookie 登录态，微信 UA），用于直接操作与页面排查 |
| 2.7.12-beta.67 | 67 | 2026-12-15 | 网页版改为底部独立 Tab（第三个 Tab「网页」），首次切入才加载；gtgo://web 深链 |
| 2.7.13-beta.68 | 68 | 2026-12-15 | 修复网页 Tab 首次进入白屏：加载改为状态驱动（不依赖 onAppear 通知时序），加载指示器、取消误报过滤 |
| 2.7.14-beta.69 | 69 | 2026-12-15 | 网页 Tab：刷新移左上；右上圆形打卡按钮弹出底部抽屉直接打开移动签到页 /hcmservice#/time_punch（共享 Cookie 无需重复登录） |
| 2.8.0-beta.70 | 70 | 2026-12-15 | 完整移植 Blink 定位模拟为最右侧「位置」Tab（地图选点/传送/恢复/摇杆/路线/配对/LocalDevVPN 互调/后台保持）；最低系统升至 iOS 18 |
| 2.8.1-beta.71 | 71 | 2026-12-15 | 位置 Tab 启动白屏修复：配对引导改为 Tab 可见时弹出（预构建阶段弹 sheet 会卡死呈现链）；配对文案改「选择通广铁」 |
| 2.9.0-beta.72 | 72 | 2026-12-15 | 吸收 WQ Files：hotd0g 备用沙箱通道（27.3+ 保障，GPL）、ZIP 解压（ZipReader）、复制到/移动到/创建副本 + 目标文件夹选择器 |
| 3.0-beta.73 | 73 | 2026-12-15 | 新增设置 Tab 集中所有设置；功能 Tab 开关（至少保留一个）；应用快捷菜单自定义（排序/删除，与功能开关联动）；「应用内搜索」改名「广铁通搜索」、「网页」改名「人资」；打卡快捷操作直跳人资页打卡抽屉；位置页悬浮栏贴近灵动岛；删除 UI 中 WQ Files 字样 |
| 3.0-beta.74 | 74 | 2026-12-15 | 删除原生考勤页（日历/打卡/申请/确认/登录全部移除，服务层保留供网页）；人资改名「考勤」Tab（WebView 全屏悬浮按钮，touchid 打卡图标，修复 iOS 27 WKWebView 定位授权挂起）；设置按功能分组（每功能一个入口，启用的才有）；功能排序拖拽 + 重启横幅（软重启重建 TabView）；权限设置浮层（LC 环境跳转不同）；检查更新（appcast.json 多线路 + LC/SideStore/AltStore 安装策略）；关于显示英文名；快捷菜单行结构统一（左 −/+，跨区拖拽）；收藏长按只作用于对应卡片；存储空间新增「下载缓存」分类并显示可清理大小；位置设置移除单独版本行；SceneDelegate 接管快捷菜单热启动；新增位置模拟（经纬度）与广铁通搜索（关键词）快捷指令 |
| 3.0-beta.75 | 75 | 2026-12-15 | 「最新图片媒体」改为整个相册最新（图片 + 视频，视频走系统预览）；快捷菜单与快捷指令新增「最新图片媒体」，快捷指令同时覆盖「最新聊天图片」 |
| 3.0-beta.76 | 76 | 2026-12-15 | 模拟微信 WeixinJSBridge：打卡页真实链路为 wx.config→wx.ready→wx.getLocation({type:"wgs84"})（抓包确认，含 config/preVerifyJSAPI/checkJsApi/geoLocation），WKWebView 注入桥接 + 原生 CoreLocation 回传（wgs84/gcj02 按请求转换），修复移动签到/外勤打卡「位置定位中」卡死；考勤 WebView 延伸至底部导航栏下与玻璃融合；注入夜间深色模式（原生按 colorScheme 切换 gtgo-dark 类智能反色，图片/视频再反还原）；打卡按钮改定位取景图标 location.viewfinder；位置搜索取消改为地图同款液态玻璃圆钮并移除框内清空叉 |
| 3.0-beta.77 | 77 | 2026-12-15 | 地图「回到我的位置」改用准星 scope 图标，与底部 Tab 的定位图标区分 |
| 3.0-beta.78 | 78 | 2026-12-15 | 打卡定位加固：geoLocation 原生 2.5s 超时回固定坐标（广州南站 23.1291,113.2644），navigator.geolocation 包装同样固定兜底；打卡页新增「网页标识」设置（兼容浏览器 UA 推荐 / 微信内置），浏览器模式走系统定位 + input file 图片上传；Info.plist 补相机/相册/麦克风权限说明；模拟器双通道实测 wx 与 nav 均返回坐标 |
| 3.0-beta.79 | 79 | 2026-12-16 | 未登录原生引导：探测 /login 或密码框即弹「登录方式选择」浮层（验证码/账号密码/重置密码三项 + 在网页中登录），入口采用官方格式 /hcm/login?app_type=pre_emp_enter&mode=GETCODE|PWD&next={host}/hcm/；验证码页实测渲染（手机号+图形码+获取验证码）；定位拦截补 getLocation（直连微信桥）与 navigator.watchPosition（立即固定坐标+3s 刷新）；模拟器实测账号密码自动登录成功、打卡页正常打开、选择浮层正常弹出 |
| 3.0-beta.80 | 80 | 2026-12-16 | 考勤 Tab 名称改回「人资」（快捷菜单/设置入口「人资设置」同步）；登录方式浮窗标题改为「登录广铁集团人力资源」 |
| 3.0-beta.81 | 81 | 2026-12-16 | 定位问题定位：真正外勤打卡页是 /hcm/v/ SPA 的 common_model_nav 路由（meta_state=fieldwork_vue，微信内实测 URL），而非 /hcmservice#/time_punch；打卡抽屉改为直接打开微信同款外勤页（fieldworkPath），加载失败回落首页并自动点击「移动签到」；模拟器验证抽屉顶部「打卡/外勤」标签正确出现 |
| 3.1.0-beta.82 | 82 | 2026-12-16 | 版本号回归规范（新增小功能→次版本+1）；打卡悬浮按钮改为唤起微信直达外勤打卡链接（weixin:// 多候选 + 链接复制兜底，长按可选应用内打开）；位置模拟默认地址由北京改为「中国铁路广州局集团有限公司」（23.12435,113.30047，旧默认自动迁移） |
| 3.1.1-beta.83 | 83 | 2026-12-16 | 修复微信跳转 invalid_source（微信不开放外部直达网页，dl/businessWebview 被拒）：改为「复制打卡链接 + 唤起微信 + 提示粘贴」方案，弹窗提供「应用内打卡」一键打开同款外勤页 |
| 3.2.0-beta.84 | 84 | 2026-12-16 | 新增「微信服务号」设置（人资设置）：粘贴公众号文章链接自动解析 __biz（广小铁 gh_adab90dfe477）；配置后打卡按钮经 mp.weixin.qq.com 通用链接直接跳转服务号主页（公众号文章可按账号名跳微信的同一机制），未配置时保留复制链接+唤起微信兜底 |
| 3.2.1-beta.85 | 85 | 2026-12-16 | 打卡页默认 UA 改回「微信内置」（真机截图确认浏览器 UA 下页面自身接口 501，页面本为微信环境设计；微信内置 + WeixinJSBridge 模拟桥 + 固定坐标组合）；微信桥兜底坐标与「位置」页选中模拟坐标联动（GCJ→WGS，默认广州铁路集团，每次 didFinish 推送 __gtgoSetFixedLocation）；WeixinJSBridge.invoke 支持字符串回调名；真机微信跳转路线弃用（长链接在微信内同样不可用） |
| 3.2.2-beta.86 | 86 | 2026-12-16 | 人资设置新增「打卡接口诊断」：XHR/fetch 捕获失败请求（状态+URL+token），2.5s 轮询显示于页面浮层，定位到打卡页 meta 请求（hcm.model.meta / time.sign.in.meta）被网关 404/405/501 拒绝 |
| 3.2.3-beta.87 | 87 | 2026-12-16 | 打卡页接口经隐藏引擎代理：gtAPI 消息 → HCMClient.proxyRaw（原加密 body 透传、412 清障、403/404/500-505 换连接重试、失败回退直连、fetch 适配器同样代理）；引擎在 HCMWebViewPage.task 臂化并广播 hcmProxyArmed；模拟器受本地网络持续 500/504 限制未完成端到端，需真机验证 |
| 3.3.0-beta.88 | 88 | 2026-12-16 | 打卡抽屉新增「接口打卡」（发送图标）：跳过网页表单，直接调用签到接口链（wx_js_sign → geocheck → field.geo.check → time.sign.in.create），坐标取「位置」页选中模拟点（WGS-84），结果弹窗反馈；meta 救援：代理层用页面加密参数经引擎重取 meta 并回明文（页面解密密钥与原生不同步时仍会失败，页面定位受 WAF 环境限制待解）；新增 DEBUG GT_DRY_PUNCH 干跑校验链不生成记录 || 3.3.1-beta.89 | 89 | 2026-12-16 | 定位 400 根因并修复：get_auth 会为每次调用的客户端切换服务端会话密钥（multi-SPA 实例互踢，页面/引擎/抽屉各持一把，最后启动者把其它实例的加密请求全打 400）；修复组：① ensureEngineParked 不再强制重载业务页（消除每次臂化/接口打卡触发的密钥轮换）；② 页面 XHR 代理路径只清除瑞数 token 参数、保留业务参数（原整段 query 丢弃），引擎重签后不再携带页面旧 token 重放；③ 原生提交链（signInSubmit/dryGeoChain）开始前 fetchAuth 对位 dynamicKey，引擎重载/清障后自动重新对位；④ RequestGate 对 400/401/412 快速失败不再无意义重试；⑤ 引擎同步 XHR 加 25s 硬超时，超时自动清场重载防 JS 线程死挂；⑥ refreshClearance 加 30s 冷却防清障风暴；⑦ 页面 get_auth/meta 400 自动清障恢复（诊断捕获常开，展示受开关控制，限 3 次/90s）；⑧ 移除有害的 meta 救援分支（明文回灌会导致页面解密崩溃）；接口打卡：180s 总看门狗保证弹窗必有结果、原生链失败自动改走页面通道（隐藏引擎打开外勤页填原因点击提交）；打卡按钮直接打开打卡抽屉，移除全部跳转微信逻辑与「微信服务号」设置项 |
| 3.3.2-beta.90 | 90 | 2026-12-16 | 会话密钥共存方案：注入脚本嗅探页面 get_auth 响应中的会话密钥（base64 系信封可裸解码）写入共享 localStorage['__gtgoPageDk']，原生通道取用同一把密钥（页面是最近 get_auth 调用方，不再互踢；仅在无页面密钥时兜底自行 get_auth）；引擎 init 即注入嗅探脚本、重载/清障后与页面 didFinish 均自动采用新密钥；隐藏引擎补微信定位桥（WeixinJSBridge.getLocation/geoLocation 即时回坐标 + navigator.geolocation 常驻假实现，坐标取 __geoOverride/位置页选中点），修复页面通道卡「正在获取地理信息」；DOM 提交流程定位覆盖保留至提交完成；接口打卡失败文案透出原生通道具体错误 |
| 3.4.0-beta.91 | 91 | 2026-12-16 | 新增「隧道」测试 Tab（功能开关/拖拽排序自动纳入）：aTrust 为系统级 VPN（Network Extension），激活时系统路由自动把内网流量送入隧道、App 无需集成；Network.framework 扫描全部可用接口（utun 标「隧道」徽标）供选择，接口探测经 requiredInterface 把连接钉死在所选隧道上发起真实 HTTP/1.1(S) 请求（TLS 强制 ALPN http/1.1，返回状态行/耗时/接收字节/关键响应头），网页加载走系统路由（WKWebView 无法绑定接口）验证登录与渲染；默认检测项内置广铁通运行日志暴露的内网服务（应用服务 10.160.11.239:8000 = eteams 网页与 SSO 鉴权入口、人资 HCM 10.160.15.80 = 内网打卡页本体、消息服务 10.160.16.190:6006），进入页面即按所选隧道自动 TCP 连通检测（轻点行填入地址栏），默认地址 http://10.160.15.80/hcm/v/；日志同时揭示官方打卡真链：eteams 会话换 HCM SSO token（/api/secondev/app/identify/setToken → login_by_sso?token=…）后直载内网打卡页，不经公网瑞数 WAF，为后续内网打卡接通提供路径；Info.plist 开启 NSAllowsArbitraryLoads 支持 http 内网地址；沿用 beta.90 的会话密钥共存与引擎微信定位桥修复 |
| 3.5.0-beta.92 | 92 | 2026-12-16 | 隧道 Tab 新增「真实隧道识别」：出口公网 IP 对照法——系统默认路由与每条接口（requiredInterface 钉死）分别请求 IP 回显服务（api.ipify.org / ip.3322.net / ifconfig.me 依次降级），出口与默认一致的 utun 即当前真实承载流量的隧道（物理口一致则判定直连未走隧道，全隧道 VPN 会改写公网出口、分流模式可能仍直连）；隧道状态区新增「系统路径含隧道接口」实时指示（NWPath.usesInterfaceType(.other)） |
| 3.6.0-beta.93 | 93 | 2026-12-16 | 隧道 Tab 增强（真机反馈驱动）：接口列表按名去重并合并 getifaddrs 全量（含当前路径外的隧道接口，灰显「路径外」仅展示地址）；每个接口行直接显示其本机 IP（aTrust 分配给 utun 的内网地址一眼可见）；选中接口后默认检测自动重测（onChange selectedName → runPresets）；「识别实际出口隧道」区上移至接口列表下方 |
| 3.7.0-beta.94 | 94 | 2026-12-16 | 隧道 Tab 新增「aTrust 配置挖掘」：授权扫描广铁通与 aTrust 客户端容器（含真机实证包名 guangtie.com.sangfor.atrust；aTrust 其余文件为 MMK 加密，NSUserDefaults 的 AppInstallConfigKey NSKeyedArchiver 明文可读），按 sangfor/aTrust/VPN 关键字与 URL/IP 规则提取线索（地址类置顶，凭据在钥匙串不可读，token 类不展示）；默认检测新增「aTrust 网关 gtapp.gzrailway.com.cn:7443」；真机实证：aTrust 服务器 https://gtapp.gzrailway.com.cn:7443、隧道终端 IP 10.83.101.247、推送 DNS 58.20.127.238、账号页与容器配置一致；广铁通内网目标 10.160.11.239:8000 / 10.160.15.80 / 10.160.16.190:6006，SDP 资源域名按需装路由（未访问资源时解析为空） |
| 3.8.0-beta.95 | 95 | 2026-12-16 | 人资页新增「内网」入口（network 图标）：读取广铁通容器 Cookies.binarycookies 中的 eteams 会话（ETEAMSID，启发式定位+域校验），注入 WKWebView Cookie 库后打开官方 SSO 链（10.160.11.239:8000/api/secondev/app/identify/setToken → 10.160.15.80/hcm/api/auth/login_by_sso，双层编码与运行日志一致），免密直达内网打卡页（含微信定位桥与位置页坐标、绕开公网瑞数 WAF）；HCMWebViewHost 支持 absoluteURL；真机观察：aTrust 不出现在系统 VPN 列表（仅 LocalDevVPN/Surfshark），疑似应用内 SDK/透明代理模式，utun4 归属与借道可行性由隧道 Tab 实测 IP 判定 |
| 3.9.0-beta.96 | 96 | 2026-12-16 | 隧道 Tab 新增「内网可达巡检」：一键对系统默认路由与每个可钉接口逐一 TCP 试连内网 HCM（10.160.15.80:80，单条 12s 超时），结果表绿/红直读，直接找出真正打通内网的隧道；真机实证补充：utun4=LocalDevVPN（192.0.0.6，此前误选致全红）、utun6=10.7.0.2 候选隧道、aTrust 终端 IP 10.83.101.247 挂在 pdp_ip0（蜂窝）上、系统路径不含隧道接口、aTrust 网关公网可达 ✓；出口 IP 对照实测确认 aTrust 为应用内 SDK 模式（默认/物理口出口一致、无系统隧道承载流量，借道不可行）；追加「本地代理探测」：扫描 127.0.0.1 常见代理端口（含广铁通 WebKit 缓存中出现的 19588 线索）并对开放端口做 SOCKS5 与 HTTP CONNECT 握手，验证能否代理到内网 HCM |
| 3.9.1-beta.97 | 97 | 2026-12-16 | 修复「真实隧道识别」误判：回环 utun（192.0.0.6）因 requiredInterface 回退会显示"与默认一致"，新版判定——默认出口与物理接口（en0/pdp）出口一致即结论"直连未经过隧道"，仅在默认出口不同于物理口且匹配 utun 时才判承载隧道；「内网」页面增加前置可达性检查（TCP 试连 10.160.15.80:80，5s），不通时直接提示"请连办公内网 Wi-Fi 或确认 aTrust 隧道形态"；真机终验：巡检全红 + 本地代理仅 1080 开放但无 SOCKS5/HTTP 握手 + 出口对照无隧道承载——公网侧借道 aTrust SDK 确认不可行，内网能力保留办公 Wi-Fi 场景 |
| 3.10.0-beta.98 | 98 | 2026-12-16 | 彻底移除隧道功能（隧道 Tab、接口巡检/出口识别/代理探测、aTrust 配置挖掘、人资页「内网」按钮与 IntranetSSO/HCMIntranetPage、GT_DEMO tunnel 路由与调试钩子）；人资设置新增「广铁通深链（实验）」：Info.plist LSApplicationQueriesSchemes 增加 emobile10/eteams/weaver，探测 emobile10 Scheme 可用性，支持目标 URL 输入与五种候选深链格式（裸 scheme / url= / openurl= / webview= / wakeUpPcClient 同款 kv 拼接，逐段百分号编码），用于验证能否让广铁通以自身 SDK 网络环境打开内网打卡页（Scheme 依据：广铁通 WebView wakeUpPcClient 代码确认 emobile10:// 且参数为编码后的 key=value 直接拼接） |
| 3.10.0 | 99 | 2026-12-16 | 正式版定版：移除「广铁通深链（实验）」设置区等全部实验界面（调试捕获与 GT_ 环境钩子仅存于 DEBUG 编译，不进 Release 二进制）；人资页右上角改为「打开广铁通」按钮（canOpenURL emobile10:// 探测后直接唤起 App，失败红字提示）；默认 Tab 顺序改为 文件/位置/人资；人资默认不启用（AppTab.defaultEnabled，新装缺省关闭）；默认快捷菜单改为 最新聊天文件/最新流程附件/最新图片媒体/位置模拟 |
| 4.0.0-beta.100 | 100 | 2026-12-16 | 4.0 自建隧道（不借广铁通/移动安全防护进程）：集成 SangforSDK.framework（Vendor/sangfor 私有不入库，Release 仅 iphoneos 链接并随包嵌入+ad-hoc 签名；模拟器走空桩）；GTTunnelBridge 封装 initSDK(SupportVpn|HostApplication|Tcp) / startPasswordAuth / doSecondaryAuth(SMS) / SFTunnel 启停与状态回调 / SDK 日志目录；TunnelManager 状态机（认证中/待短信/已认证/失败/隧道在线离线）；人资设置新增「自建隧道（4.0·实验）」区（服务器/账号/密码/短信码/状态/日志尾部，本地默认凭据由 gitignore 文件注入）；人资页恢复「内网」按钮与 IntranetSSO/HCMIntranetPage（eteams 会话→setToken→login_by_sso 免密进内网打卡页，SDK 默认 hook WKWebView 使流量走隧道）；仓库已转私有 |
| 4.0.0-beta.101 | 101 | 2026-12-16 | 修复真机点「认证并启动隧道」闪退：GTTunnelBridge 全部 SDK 调用加 @try/@catch 护栏（初始化/认证/短信/隧道启停/状态/注销/日志目录），异常统一记录为 lastError 并透出到「认证状态」文案与日志尾部，任何 ObjC 异常不再崩 App；TunnelManager 失败文案携带 lastError；新增 DEBUG GT_OPEN_TUNNEL（设置页自动推入人资设置）、GT_TUNNEL_AUTH（自动发起认证）、GT_SHOW_INTRANET（自动打开内网抽屉）供模拟器全链路界面验证 |
| 4.0.0-beta.102 | 102 | 2026-12-16 | 深链终解：用户分享的快捷指令明文解析确认广铁通官方 App Intents——WVAttendanceIntent（考勤打卡）/ WVLocationIntent / WVScanIntent / WVPersonCardIntent（Metadata.appintents openAppWhenRun=true，Team 5Z429KX8JF）；设备签名 IPA 无法装入模拟器（平台不兼容）故互调按快捷指令定义实证。人资页右上角按钮改为「考勤打卡」（checkmark.seal）：运行可配置名称的快捷指令（@AppStorage punch.shortcutName，默认「广铁通快捷指令」）经 shortcuts://run-shortcut 触发 WVAttendanceIntent 直达其原生考勤打卡页（签到/外勤打卡/出勤情况/异常考勤原生界面，广铁通内网环境）；快捷指令不可用回退 emobile10://；Info.plist 增加 shortcuts 查询域；人资设置新增「考勤打卡快捷方式」名称配置与自定义快捷键指引 |
| 4.0.0-beta.103 | 103 | 2026-12-16 | 深链全量分析：全量反汇编 openURL 转发链（KSTObject 消息转发 shim→按 iOS 版本派发）未发现 attendance URL 路由；决定性证据来自小组件常量簇——`%@://WidgetExtension?` + `/mobile/attend/kqScope` + `/mobile/attend`（广铁通桌面小组件即以此深链进考勤），另见 attendanceIntentArray 属性与 /app/attendorbit、app/timecard 接口族。人资页按钮跳转三模式（@AppStorage punch.mode）：shortcut=运行可配置名称快捷指令（WVAttendanceIntent，已验证可进原生考勤打卡页）/ deeplink=实验 `emobile10://WidgetExtension?/mobile/attend` / app=仅打开广铁通；快捷指令不可用自动回退打开本体；人资设置「考勤打卡快捷方式」区含模式 Picker 与名称输入 |
| 4.0.0-beta.104 | 104 | 2026-12-16 | 深链全量盘点与人资缺省直达：从二进制枚举全部 63 条 /mobile/ Web 路由（考勤 /mobile/attend、/mobile/attend/kqScope、工作台 /mobile/uk/application、我的 /mobile/uk/me、通讯录 /mobile/hrm/addressBook/main、名片扫描 /mobile/hrm/nameCardScan/%@、门户 /mobile/ebdpage/view/%@/page/%@、IM 设置族 /mobile/em/* 等）与小组件形态 `%@://WidgetExtension?<web路径>`；右上角按钮默认改为深链直达考勤打卡（scheme 优先 com.weaver.emobile10，回退 emobile10；canOpen 探测后 open）；人资设置「右上角按钮跳转」：方式（深链/快捷指令/仅打开广铁通，默认深链）+ 目标（考勤打卡/工作台/我的/通讯录/自定义路径）+ 快捷指令名；LSApplicationQueriesSchemes 增补 com.weaver.emobile10 |
| 4.1.0-beta.105 | 105 | 2026-12-16 | 版本号规则校正（用户强调按既有规则）：4.0.0 为隧道大版本后，beta.101 属修复（严格应为 4.0.1，已发布不追溯）；beta.102–104 连续新增「打卡跳转」小功能（快捷指令通道→三模式→深链目标可配且默认直达考勤打卡），按「新增小功能升第二位」合并计入次版本位，当前代码重发为 4.1.0-beta.105（构建号照常+1），功能与 beta.104 一致 |
| 4.2.0-beta.106 | 106 | 2026-12-16 | 大清理与深链体验收敛：删除自建隧道整套（Sangfor SDK 嵌入/桥/vendor 引用/设置区，SDK 实测报 l3vpn 不支持）；删除打卡抽屉、接口打卡、内网 SSO 页及整套 HCM 服务层（Client/Session/Engine/Model/DOM/Crypto/PasswordLogin，约-5000 行）；人资页仅保留 WebView 主页+右上角深链按钮；快捷菜单删除「打卡」（修复长按仍打开坏抽屉），「人资」改名「人资主页」，新增「快捷人资」（后台静默调用深链）；新增 EmobileDeepLinks 全量路由目录（约 60 条 /mobile/*），人资设置「右上角按钮跳转」支持深链目标全量选择/快捷指令/仅打开广铁通（默认深链 /mobile/attend）；WeChatJSBridge 精简为 geo 桥并新增 bottomFix 注入（页面内贴底 fixed 导航上移 86px + body 留白），设置列表 contentMargins 底部留白 64，解决浮动选项卡遮挡 |
| 4.2.1-beta.107 | 107 | 2026-12-16 | 人资页遮挡与启动体验修复：bottomFix 升级 v2（按 OFFSET+导航高度+GAP 计算目标留白，写入视口滚动容器与页面内滚动区 paddingBottom，内容可完整滚出不再被导航遮挡）；悬浮按钮滚动自动隐藏（scrollGuardJS 捕获阶段监听滚动方向上报 gtScroll，下滚淡出、上滚或停手 1.6s 恢复，带 140ms 节流）；人资页 WebView 不再延伸至状态栏（站内推入动画的深色过渡背板不再覆盖状态栏，消除黑闪跳变）；「快捷人资」长按启动即静默直达（QuickLaunch 门控去重，启动瞬间根视图置空并立即唤起广铁通，文件设置页与其配置弹层共用平铺版访问状态区块，删除「访问详情」三级页） |
| 4.2.2-beta.108 | 108 | 2026-12-16 | 短页面避让与回顶修复：悬浮按钮新增「停手 4 秒自动隐藏」，scrollGuardJS 增加 touchstart/touchend 轻点检测（位移<10px 且<350ms 上报 tap），down 立即隐藏、up/tap 唤出并重置计时，didFinish 即启动计时——不可滚动的短页面按钮也能避让内容不再压住顶部信息；WebView.scrollView.scrollsToTop = true，点选中的 Tab/点状态栏与原生列表行为一致回到页面顶部 |
| 4.7.4-beta.122 | 122 | 2026-12-18 | 人资页全页面顶部适配：topFixJS 对每个可见 .plugin-scroll-content/.el-main 分别按路由测量顶部基准（修复 SPA 保留多个页面容器时只适配首页的问题），新增 teleport 面板顶层容器兜底 padding，并下移 fixed/sticky 顶栏避开状态栏；模拟器几何巡检：首页/移动签到/考勤异常/补签申请/考勤日历/休假申请/外出申请/加值班台账/考勤确认/我的资料/工人轮候调剂/休假额度 的顶部内容 top≥62（状态栏安全区），无固定白条遮挡底边 |
| 4.7.3-beta.121 | 121 | 2026-12-18 | 人资页所有页面适配：UITabBarAppearance 透明背景 + TabView .toolbarBackground(.hidden, for: .tabBar) 消除底部固定白条；bottomFixJS 改为通用固定底栏抬升（任意 fixed bottom<8 且高度 12-240、宽度达标的元素抬到标签栏上方），保留 el-footer display:contents 与页面白底；topFixJS 路由感知（location.href 变化重置顶部基准）、按自身直接文本/输入框测量、并下移 fixed/sticky 顶部栏避开状态栏；模拟器验证我的资料滚到底部文字到屏幕底边不被白条遮挡 |
| 4.7.2-beta.120 | 120 | 2026-12-18 | 修复 SideStore URL 安装 bundleID 不匹配：SideStore AppManager.resolveApp 对远程 URL 用 url.deletingPathExtension().lastPathComponent 作为 AnyApp.bundleIdentifier，导致 GTGo-beta-*.ipa 与 com.ddh.GTGo 校验失败；AppUpdateService 新增 sideStoreDownloadURL（优先 appcast.sidestoreUrl，否则把反代 URL 末段替换为 <bundleID>.ipa），SideStore 通道使用该地址，其他通道与下载不变；Release 同时上传 GTGo-beta-4.7.2-120.ipa 与 com.ddh.GTGo.ipa 两个资产，appcast.url 与 sidestoreUrl 指向后者 |
| 4.7.1-beta.119 | 119 | 2026-12-18 | 关于页调整：应用/名称/包名/版本/权限，新增包名（Bundle.main.bundleIdentifier），版本号改为直接显示完整版本（去掉 (构建号) 后缀），版本与权限行统一使用 rowChevron（chevron.right caption semibold tertiary）与功能设置 NavigationLink 箭头一致 |
| 4.7.0-beta.118 | 118 | 2026-12-18 | 设置页改版与更新通道：删除应用分组、权限设置无图标移入关于、版本行带箭头/红点点击开 UpdateSheetView 抽屉（检查更新、更新源、采用测试版本 update.includeBeta 默认关、自动检查 update.autoCheck 默认开，启动 autoCheckOnLaunch 静默检查、出错不提示、有新版本才弹 updatePrompt）；抽屉下方展示版本号与分条更新内容及立即安装/不再提醒（update.mutedVersion）；安装与下载安装包统一用 appcast 竞速胜出反代前缀拼接 IPA 地址（proxiedDownloadURL，回退 gh-proxy.org），不直连 GitHub；选择安装方式弹窗锚定检查更新行；修复 SideStore 更新时 LocalDevVPN 回调后误关 VPN 的竞态（等回前台且回环就绪再写 sideStorePending 并发起安装） |
| 4.6.1-beta.117 | 117 | 2026-12-18 | 冷启动修复：GTSceneDelegate.willConnectTo 处理 connectionOptions.shortcutItem 与 urlContexts（原仅处理 quickAttendance，其余快捷项与冷启动 URL 被忽略），模拟器 GT_DEMO_SHORTCUT 验证 web→人资加载、latestChat→分享选择面板、selfFieldwork→位置动作执行；自助外勤跳转加固：apply 成功时若 App 非活跃（LocalDevVPN 回调切换中）落盘 fakeLocation.fieldworkJumpArmed，RootView 前台 active 时 consumeDeferredFieldworkJumpIfNeeded 补跳广铁通；蜂窝手动模式（cellularManual）成功后先 activityText 提示开回蜂窝并 switchCellularData(off:false) 等待检测到数据开启，恢复后再跳转广铁通，超时则提示保留待跳 |
| 4.6.0-beta.116 | 116 | 2026-12-18 | 快捷指令位置参数：「自助外勤」与「位置模拟」Intent 支持经纬度（可选定）或地点名称（MKLocalSearch 取首个结果），一次只能设置一组（同时设置报错提示）；BlinkModel.resolveLocationTarget 统一解析，resolve/searchFirstPlace 提供搜索，performSelfFieldwork/performLocationSimulation 等待 apply 返回 Bool；PendingAction.selfFieldwork/simulateLocation 携带可选参数；最新文件类 PendingAction 仍需 isResolved，不受影响 |
| 4.5.1-beta.115 | 115 | 2026-12-18 | 人资下拉手感：任意下拉松手后「快捷人资」胶囊钉住 4 秒（pullShowThreshold 4pt、apply 结束即钉住），刷新阈值改为屏幕高度 1/3（refreshPullThreshold = max(200, UIScreen.height/3)，约 291pt），仍需最高点立即松手、回拉取消；自助外勤修复：consumePending 允许 .selfFieldwork/.simulateLocation 在 model.isResolved 为假时立即执行（冷启动不生效修复），改为持久化标记 fakeLocation.fieldworkPendingJump，BlinkModel.apply 成功路径统一 completeFieldworkIfNeeded 跳转 EmobileDeepLinks.openSaved（长耗时也记住跳转）；更新弹窗新增「下载安装包」；AppUpdateService 安装探测到多个侧载工具时弹窗选择（单选用时直接走对应流程，SideStore 仍走回环全自动流程） |
| 4.5.0-beta.114 | 114 | 2026-12-18 | 新增「自助外勤」快捷操作（ShortcutAction/PendingAction selfFieldwork、SelfFieldworkIntent、gtgo://selffieldwork、设置→位置设置预选收藏地址 fakeLocation.fieldworkPlaceId）：用预选地址直接开始位置模拟（BlinkModel.performSelfFieldwork），成功后 EmobileDeepLinks.openSaved 深链跳转广铁通控制台；下拉刷新阈值 110→170pt，JS 上报 pullMax，仅在到达最高点后立即松手（peak-descent≤4pt）才刷新，任何回拉取消；修复人资页回顶（状态栏点击区用真实窗口安全区高度，KVO 回顶阈值 1→0.25、垫层 offset 0.9）；检查更新为 SideStore 增加全自动流程（Apple ID 服务 HEAD 连通检查→回环探测→必要时 LoopbackVPNLink.enable 并轮询就绪→sidestore://install；回到前台自动 disable VPN 并 AppRouter.relaunch；缺条件弹窗指导含重试/下载安装包/安装 LocalDevVPN） |
| 4.4.3-beta.113 | 113 | 2026-12-17 | 人资页体验修复与更新通道重做：下拉手势容差放宽到 6px（页面轻微回弹时仍可触发），>110pt 松手刷新、回拉不刷新；WebView 全屏延伸到状态栏（contentInsetAdjustmentBehavior .never），注入 topFix 按页面首个搜索框/文本元素位置自动下移页头，蓝色 top-background 图片铺满状态栏；页内「首页/我的」底栏保持原样式（白底全宽）悬浮在 App 标签栏上方（el-footer display:contents + bottom-menu fixed bottom=标签栏实测高度），内容区 padding 收缩到 6px，内容可延伸到应用标签栏玻璃后透出；水印清除新增 mask_div 平铺层（pointer-events:none、opacity 0.2、旋转矩阵）识别；检查更新重做：默认源 raw.githubusercontent.com/DavidDengHui/GTGo/main/appcast.json，支持自定义更新源（设置→更新源，留空恢复默认），访问时并发直连+7 条 gh-proxy 反代+gitmirror/jsDelivr 镜像竞速，兼容简易 appcast 与 AltStore 源，按点分版本号比较；安装按环境自动调用 LiveContainer→SideStore→AltStore，均不可用时打开 IPA 下载；仓库已设为公开作为更新源与下载地址 |
| 4.4.2-beta.112 | 112 | 2026-12-17 | 人资页交互改版与文件页精简：删除左上刷新/右上快捷跳转悬浮按钮及整套随滚动显隐逻辑（scrollGuard down/up/tap、barHidden、停手隐藏），改为顶部下拉交互——下拉跟随手指出现「快捷人资」胶囊（松手钉住 4 秒，点击经 EmobileDeepLinks.openSaved 跳转），下拉超过 110pt 显示「松手刷新」并在松手时刷新，回拉到阈值内松手不触发；游客态保留右上「登录」入口；移除「最新聊天图片」全部入口（主页长按、快捷菜单、App Intent/Siri、gtgo://latestchatimage 深链、AppModel.previewLatestChatImage、FileService.latestChatImage）；文件页「最新」三行取消逐行小字、分组页脚统一「长按查看全部」；设置页「权限设置」「检查更新」行整行可点；人资设置网页标识默认微信内置并去掉「兼容浏览器（推荐）」字样 |
| 4.4.1-beta.111 | 111 | 2026-12-17 | 人资页修复与优化：登录选择浮层恢复「重置密码」入口（载入 GETCODE 后自动点击 .password-forgotten，改为 reset 标记随导航传递，不再对所有 GETCODE 页误触发）且点击空白不再关闭（关闭后经新增的悬浮「登录」按钮重新唤起，游客态悬浮栏常驻）；bottomFix v3——抬高像素改为原生实测标签栏遮挡高度（window.__gtgoTabInset，缺失回退 86），内容留白只按「页面自身底部导航高度 + 间隙」计算、只加在真实可滚动的容器上（不再 html/body 双写），底部标签栏恢复液态玻璃透视页面；新增水印清除注入（watermarkRemovalJS：data:image 平铺背景 / canvas / watermark·shuiyin 命名元素，fixed+pointer-events:none+大面积判据，MutationObserver + 2s 巡检防重建） |
| 4.4.0-beta.110 | 110 | 2026-12-17 | 沙箱访问完全迁移 hotd0g：`SandboxEscape` 删除整套 worse_query（App Group 缓存交换、containermanagerd 查询、LaunchServices .csstore 解析、fsgetpath inode 扫描，约 -740 行），容器定位改为 `wq_hotdog_list_dir` 列举容器根 + xattr 容器标识匹配（`containermanager.identifier` → 授权后重读 → `identity` 文本 → 元数据 plist 兜底），植入手柄缓存（192 条 MRU，超出按最旧释放 sandbox extension）；`AccessMode` 收敛为直连/逃逸/不可用，访问设置移除通道路由 Picker；人资右上角跳转默认改广铁通工作台 `/mobile/uk/application` 且空值回退工作台，跳转目标新增自定义路径输入，按钮文案改「快捷跳转」 |
| 4.3.0-beta.109 | 109 | 2026-12-16 | 回顶与下拉刷新：`window.__gtgoScrollTop`（窗口+页面内滚动容器平滑回顶）；状态栏区域透明点击层（GeometryReader 读安全区高度）发 `.hcmWebScrollTop` 由宿主 evaluateJavaScript 回顶；不满屏页面垫 1pt contentInset.bottom + offset 0.8 令系统「点选中 Tab/状态栏」手势可命中 WebView，contentOffset KVO 检测上行跳变（排除 dragging/decelerating/tracking，1s 节流）后转发 JS 回顶；scrollGuardJS 新增下拉手势检测（touchstart 记录控件链均在顶，touchmove dy>90 且 dx<dy 发 refresh），原生 2s 去抖后 reload 并复用 isLoading 浮层；悬浮按钮停手隐藏时长 4s→3s |
| 4.7.5-beta.123 | 123 | 2026-12-18 | 首页应用与弹窗巡检修复：bottomFixJS 修复页内底栏高度在抬升后被重复计为 0 的问题并支持 overflow-y overlay 滚动容器，首页应用/个人信息管理等分组可完整滚到首屏底栏上方；底部弹窗（二次密码校验等）上移到标签栏上方，全屏弹窗底部收缩到标签栏上方，工作流表单滚动容器补底部留白使返回/提交/查看审批人完整可见；topFixJS 对旧版 Angular 绝对定位顶栏 .operates 下移到状态栏下方并同步追加内容区顶部留白，顶部兜底扫描跳过横向移出屏幕的查询抽屉。模拟器巡检：首页应用全部 28 个应用逐一点击进入确认，考勤异常去处理（补签/出差/休假）与待办待阅更多/待阅事项页面正常，工资条二次密码可正常进入，排班更换申请顶栏 top 61、内容留白 122 |
| 4.7.6-beta.124 | 124 | 2026-12-18 | 原生控件与选择逻辑全面整改：文件列表/搜索/附件/聊天选择改用 UICollectionView 原生多选（系统 .multiselect 配件、原生拖选与边缘自动滚动、原生胶囊勾选），相册改为 3 列照片式网格与原生多选，选择态分享栏改用系统 safeAreaBar + glassProminent/glass 按钮，移除自绘选择手势与自绘玻璃胶囊；位置/设置/预览/文件简介/存储/主页收藏等自绘玻璃与动画控件统一改为系统 glassEffect、原生按钮样式与原生 List/ProgressView；人资页全屏内容适配重做：topFix 动态测量（同时比较搜索框与文字、修正顶部背景图贴顶、自动清理 SPA 骨架残留留白、适配旧版 fixed/absolute 全屏壳与全屏表单弹窗、通知浮层下移避状态栏）；bottomFix 支持 fixed/sticky/absolute 底部导航与底部操作条（首页/我的底栏固定到 App 标签栏上方，流程中心按钮、分页栏、回顶按钮等全部上移到可见区），sticky/absolute 只按超出标签栏的重叠差值抬升避免悬空留白，页内滚动留白按「刚好越过页内底栏 + App 标签栏」计算，底部弹窗/表单弹窗底部收缩到标签栏上方，工作流操作栏补底部留白；topFix 纳入顶部小型绝对定位数字徽标（待办/待阅角标）基准，并将 `hc-dialog-notify` 网络提示浮层 `.content` 下移到状态栏下方；人资登录方式改原生 alert，悬浮胶囊与登录按钮改原生玻璃按钮；DEBUG 注入 gtDebug 回传 JS 审计结果；模拟器全量巡检（修改完成后从头复检）：首页 15 项/更多 28 个应用/我的 7 项/考勤与申请表单/工资条二次密码与时间筛选/审批待办/待办待阅/在线反馈/语言与消息设置逐一点击，表单点击打开填写界面但均未执行最终提交，所有页面顶部文字/控件位于状态栏下方（minTop ≥ 61，个别文本行盒亚像素舍入）、无底部固定元素压到 App 标签栏、页内底栏与 App 标签栏之间无多余留白；文件列表/相册/搜索选择 UI 测试 4/4 通过 |
| 4.7.7-beta.125 | 125 | 2026-12-18 | 交互与文案修复：人资 topFixJS 在页面滚动后冻结顶部留白计算，避免下滑时 padding-top 持续累加；设置功能行重排为左侧小拖拽手柄+图标标题+开关+右箭头，启用行点击直接进入对应二级设置，应用快捷菜单并入功能最后一行且不参与排序；功能与快捷菜单拖拽改用自定义手势排序并保留跨区拖拽；收藏卡片保留分组底纹，长按空白进入抖动编辑态并可拖拽排序（FavoritesStore 持久化）；重启确认改原生居中 alert；关于页修正为应用 GT Go / 名称 通广铁；未登录人资登录按钮改用有效 SF Symbol；设置/位置/存储/更新/权限等描述、提醒与页脚文案统一精简为一行内；模拟器验证拖拽排序、行跳转、收藏编辑排序、人资滚动冻结均通过，UI 测试 4/4 通过 |
| 4.7.8-beta.126 | 126 | 2026-12-18 | 交互细节修复：收藏按钮长按恢复原生操作菜单（分享/简介/取消收藏），只有长按卡片空白才进入编辑态；编辑态抖动幅度降低并增加内边距避免裁切，按钮点击/拖拽分层处理；收藏图标调整为 20pt、文字调整 subheadline 保持协调；设置功能与快捷菜单拖拽增加跟随手指的浮动预览并扩大手柄热区；位置设置二级页标题修正为「位置设置」；更新抽屉「立即安装」增加菊花与「正在更新中…」反馈并贯穿 SideStore 检查流程；位置模拟成功面板新增「工作台」按钮跳转广铁通工作台；模拟器交互测试（长按菜单/空白编辑/编辑拖拽/设置拖拽/位置标题）通过，UI 测试 4/4 通过 |
| 4.7.9-beta.127 | 127 | 2026-12-18 | 交互调整：收藏按钮长按改为按钮附近原生 popover 菜单（分享/简介/取消收藏），空白长按仍进入轻度抖动编辑；收藏编辑拖拽增加跟随手指的浮动按钮预览与原位弱化，避免闪现；设置功能页与快捷菜单页全部移除拖拽排序，改为行内置顶按钮逐个移到最前（功能页同时保留开关/点击进入二级设置/右箭头，快捷菜单保留 +/- 与置顶）；同步更新 README/DESIGN/wiki；模拟器测试收藏 popover、空白编辑、设置与快捷菜单置顶排序通过，UI 测试 4/4 通过 |
| 4.7.10-beta.128 | 128 | 2026-12-18 | 收藏区域改用两列纵向网格（每排最多 2 个、等宽不超宽）；长按收藏按钮改用 UIKit `UIContextMenuInteraction` 原生 iOS 27 液态玻璃菜单（分享/简介/取消收藏），按住手指可直接滑动选中；空白处长按进入编辑态不变；编辑态拖拽改为跟随手指的浮动按钮预览、原位弱化，松手按目标位置重排并持久化；同步更新 README/DESIGN/wiki；模拟器验证原生菜单、两列布局、空白编辑与拖拽重排通过，UI 测试 4/4 通过 |
| 4.7.11 | 129 | 2026-12-18 | 正式版发布：设置「功能」中应用快捷菜单行改用与功能行一致的 rowChevron 箭头样式（尺寸/粗细统一），点击继续进入快捷菜单；位置模拟页全部设置入口改为经 AppRouter 直接推入设置 Tab 的位置设置页，移除旧 BlinkSettingsView sheet 与 BlinkModel.showSettings 触发，避免旧面板闪现且不再停留在设置首页；正式收录此前全部改进（原生液态玻璃控件与多选、人资全屏适配与滚动冻结、收藏两列纵向布局与原生 context menu/跟随手指拖拽、设置逐个置顶排序、位置设置标题、更新菊花反馈与工作台入口等）；模拟器验证快捷菜单行跳转与位置模拟设置直达位置设置通过，UI 测试 4/4 通过 |
| 4.7.12 | 130 | 2026-12-18 | 正式版累计更新记录已从 4.7.11（已转为 beta）迁移至本版本：完整保留自 3.10.0 正式版以来的全部新增功能说明，并补充全局更新菊花遮罩与失败原因提示；更新体验修复：新增全局高优先级 UIWindow 更新遮罩（屏幕中央原生玻璃面板 + 大菊花 + 当前阶段文案：检查网络/检查VPN/启动LocalDevVPN/等待VPN/启动SideStore/打开安装器），在设置抽屉与弹窗之上可见并拦截交互；SideStore 更新流程新增 Wi-Fi 检查与断开检测、Apple ID 网络失败提示、LocalDevVPN 启动失败/等待前台约 8 秒超时提示、SideStore/安装器无法打开提示；所有失败路径立即结束遮罩并在前台弹出明确原因与重试/下载安装包/取消；更新抽屉内状态文案同步动态阶段 |
| 4.7.13-beta.131 | 131 | 2026-12-19 | 修复文件首页收藏按钮在深色模式下不清晰：`FavoriteChip` 按 `colorScheme` 在深色模式下将原生玻璃按钮 tint 设为系统 `.primary`，使标题文字与胶囊底色对比清晰；模拟器深色模式截图验证通过，并按 beta 预发布流程发布 |
| 4.8.0-beta.132 | 132 | 2026-12-19 | 深色模式全量适配与体验修复：`Theme`、`BlinkTheme`、`FileKind` 改为浅/深色自适应色阶并补充 `accentFill`/`dangerFill` 保证实心按钮白字对比度，AccentColor 增加暗色变体；设置新增「外观 → 色彩模式」（跟随系统/浅色/深色）经 `AppearanceStore` 持久化并同步 UIWindow/覆盖窗口的 `overrideUserInterfaceStyle` 与 tint；全界面深色截图巡检并修复更新弹窗按钮、收藏按钮、地图搜索占位/玻璃、坐标与路线搜索占位等不清晰处；人资 WebView 注入改为文档启动即注入并强化深色反转、媒体原色与占位文字，同时按软件有效色彩模式覆盖 `overrideUserInterfaceStyle`；应用快捷菜单行改为左侧置顶箭头、右侧加/减号；收藏编辑拖拽改为容器手势统一接管，拖动时通过弹簧动画实时重排其他收藏按钮并持久化，松手不突跳；tools_hub 更新源权限说明与软件权限设置对齐（仅位置与本地网络，App Group 保留） |
| 4.8.1-beta.133 | 133 | 2026-12-19 | 全项目废代码清理：删除未使用的 `Route.settings` 路由分支、`AppRouter.goToSettingsTab`、`HCMWebViewPage.Coordinator.refreshPage`、`TabFeatureFlags.validateAtLeastOneEnabled`、`FileService.latestImage`、`FileAccess.withOpen`/`isReachable`、`CrashReporter.lastReport`/`clear`/`fileURL`、`AppModel.buildVersion`、`FileKind.description`、`Theme.deepBlue`、`BlinkTheme.accentDeep`、`CellularDataSwitch.onboardedKey`、`ShortcutAction.isShareStyle`，并移除始终未启用的 `DiagnosticLog` 文件及 `LocationEngine` 内无调用价值的日志参数；全量类型/函数/属性引用检索无其他未使用页面或入口，模拟器构建与 UI 测试 4/4 通过 |
| 4.8.2-beta.134 | 134 | 2026-12-19 | 打包体积优化：Release 工程与打包脚本关闭代码覆盖率（`ENABLE_CODE_COVERAGE=NO`）并启用部署后处理；打包暂存副本移除仅 DEBUG 使用的 `DemoContainer` 及同步组平铺到 App 根目录的演示文件副本；ad-hoc 签名前执行 `strip -S -x` 裁剪本地/调试符号，去除 `__LLVM_COV` 并使主二进制 13,797,024 → 4,179,456 字节（符号 47,055 → 2,117）；改用 `zip -9` 压缩。IPA 4,718,704 → 3,167,384 字节，减少 1,551,320 字节（约 32.9%，4.72 MB → 3.17 MB）。重建 `Vendor/idevice/libidevice_ffi.a` 验证上游已使用 `opt-level="z"`、LTO、`panic="abort"`，体积无进一步收益，保留原归档。同步更新 README、DESIGN、wiki 构建发布说明与持久化发布记忆；模拟器构建及 UI 测试 4/4 通过 |
| 4.8.3-beta.135 | 135 | 2026-12-19 | 应用图标系统外观适配（参照 WQ Files）：`AppIcon.appiconset` 改为 Any 浅色 / Dark 深色 / Tinted 着色三张 universal 1024 显式变体，由资产目录编译进 `Assets.car` 并在 Info.plist 生成 `CFBundleIcons/CFBundleIconName=AppIcon`，系统随颜色模式直接读取包内图标；深色图标按浅色图标完全相同的形状与位置仅重映射颜色（深灰背景+深蓝文件夹+白银徽标），三张源图均为纯正方形满版、无 Alpha、不预裁圆角；使用 Pillow 优化 + Zopfli 无损压缩（浅 387 KB / 深 354 KB / 着色 143 KB，原浅色 737 KB），同步更新 `DesignAssets/appicon-src` 与根 `icon.png`；新增深/着色图标后 `Assets.car` 2.57 MB，IPA 4,437,638 字节（4.44 MB），保留原有打包体积优化 |
| 4.8.4-beta.136 | 136 | 2026-12-19 | 应用图标背景修正：去除三款图标的外层圆角边框/遮挡感，背景改为纯正方形满版渐变，圆角完全交由系统桌面裁切；浅色/深色/着色仍保持相同元素形状与位置仅颜色不同。重新生成源图并用 Pillow 预处理 + oxipng（Brute 滤镜 + Zopfli）无损压缩（浅 355 KB / 深 281 KB / 着色 98 KB），`Assets.car` 2,202,088 字节，IPA 4,045,187 字节（约 4.05 MB）；同步更新 DESIGN、README、wiki 与 `DesignAssets/appicon-src`、根 `icon.png` |
| 4.8.5-beta.137 | 137 | 2026-12-19 | 应用图标选用方案 1 纯扁平设计：纯色背景、双色文件夹块面（深色后层/浅色前层）与纯色铁路标志（SVG 轮廓实心填充，无光斑/高光），边缘超采样清理；浅/深/着色保持相同元素形状与位置仅颜色不同，纯正方形满版无外层圆角边框。源图用 Zopfli 无损压缩至约 30.4 KB / 32.0 KB / 12.8 KB；`Assets.car` 降至 250,280 字节，IPA 降至 2,126,006 字节（约 2.03 MB）；同步更新 DESIGN、README、wiki、`DesignAssets/appicon-src` 与根 `icon.png` |
| 4.9.0-beta.138 | 138 | 2026-12-19 | 文件功能借鉴 WQ Files 近期更新并全部纳入：搜索支持上限选择（1,000 / 10,000 / 100,000 / 无限制）与截断提示、结果排序（名称/日期/大小/类型，独立升降序）、长按「在文件夹中显示」定位并高亮；搜索与文件夹选择态统一批量分享、复制、移动、删除，并支持分享名称/路径；文件夹搜索支持当前目录或包含子文件夹；新增「前往路径」输入与实时建议，可直接跳转目录或预览文件；列表/网格新增图片与视频缩略图、文件类型副标题；磁盘统计与简介显示实际占用（`totalFileAllocatedSize`），删除/复制/移动/重命名在权限失败时自动重新授权父目录并重试；模拟器构建通过，原有 UI 测试 4/4 通过，新增搜索选项/在文件夹中显示与浏览器选择/路径跳转临时测试通过后已移除；IPA 2,207,566 字节（约 2.11 MB） |
| 4.9.0 | 139 | 2026-12-19 | 正式版定版（基于 4.9.0-beta.138，构建号递增至 139）：累计收录自 3.10.0 正式版以来的全部新增功能（人资全屏适配与交互、hotd0g 访问、原生多选与液态玻璃、收藏升级、设置与快捷项置顶、自助外勤与工作台、更新体验、深色模式与色彩模式设置、文件搜索上限与排序、批量复制/移动/删除、子文件夹搜索与前往路径、缩略图与文件类型、磁盘占用与授权重试）；`appcast.json` 统一为 AltStore/SideStore 源格式，`releaseTracks.stable` 正式版置顶 `4.9.0`，`nightly` 保留测试版历史，应用内更新解析同源；IPA 2,214,357 字节（约 2.11 MB），SHA-256 `adf931253a0d5a974a45f84ca0ed42855bb79f1e4264103baf7659a6f35de10b`；该正式版已取消发布，由 `4.9.1` 取代（GitHub Release 与标签已删除，4.9.0-beta.138 测试版保留） |
| 4.9.1 | 140 | 2026-12-19 | 正式版热修复：`AppUpdateService.compareVersion` 改为语义版本比较，先比较主.次.修订，正式版高于同号 beta，同基础版本再比较构建号；修复 4.9.0 正式版在开启「采用测试版本」时把 4.9.0-beta.138 误判为更新版本的问题，并确保未来测试版仅在其基础版本更高时提示升级；IPA 2,215,004 字节（约 2.11 MB），SHA-256 `748960ab069c4f11c23197fc6a2ba8795ebb3ac01bfa0b093aec47b901eae6e7` |
| 4.9.2-beta.141 | 141 | 2026-12-19 | 修复人资页移动签到/外勤定位不触发系统定位权限、定位按钮不可点击的问题。根因：打卡页初始化先 `await wechat.getNetWorkType()`，假 `WeixinJSBridge` 返回的 `getNetworkType:ok` 被 jweixin 改写为 fail，Promise 永挂，导致 `wx.getLocation` 从未被调用。修复：`getNetworkType` 返回 `network_type:wifi`/`subtype:wifi`；`geoLocation` 兼容对象参数并按请求下发 `gcj02`；放行 WKWebView `navigator.permissions.query({name:'geolocation'})` 并保留真实定位/固定坐标兜底；对 `time.sign.in.punch.wifi.check` 增加「不在 Wi-Fi 考勤点」兜底；对同源 `/hcm/api/` 幂等读接口增加 1.2–6s 间隔透明重试，提交/创建类接口不重试；桥方法补充原生风格 toString 并隐藏内部字段。验证：jweixin 桥回归 `wx.config`/`wx.ready`/`wx.getLocation` 成功；模拟器实测打卡页已调用 `wx.getLocation`，原生 CoreLocation 返回 GCJ-02 坐标并继续位置解析/校验。残余：本机开发网络访问 `attend.signin.geocheck.without.regeo` 被 HCM 边缘 WAF 随机拦截（4xx/5xx/空 200），需真机网络完成真实外勤提交；拍照上传仍依赖微信 `wx.chooseImage`，本次未实现。IPA 2216811 字节（约 2.11 MB），SHA-256 `f8f0d5b5845465d014d68c12d899bbca2205f06f26718340a0afb9f7011820c5` |
| 4.9.3-beta.142 | 142 | 2026-12-20 | 修复真机反馈的移动签到/外勤提交校验报「时间戳 不允许为空！」问题：HCM 页面仅在 geo_location 的 change 回调里用 `_location.timestamp` 写入隐藏必填字段 `timestamp`，当定位/位置校验成功但返回对象缺少 timestamp 时该字段为空，提交被表单校验拦截。新增 `timestampFixJS`（documentEnd 注入）：在打卡/外勤页按 `geo_location.timestamp` → `check_result.timestamp` → `geo_timestamp` → `Date.now()` 顺序兜底，同时写入 `geo_location.timestamp`、`timestamp`、`geo_timestamp`，并在 capture 阶段监听 click/touchstart/input/submit 及 700ms 巡检，确保 HCM `set_hash` 与必填校验前时间戳已就绪；模拟器以埋点数据验证校验通过并生成 hash。IPA 2218301 字节（约 2.12 MB），SHA-256 `2ee40921658053f37937098fa6c3e95aeaf6a25df7106f2229c0e3c0432dc586` |
| 4.9.4-beta.143 | 143 | 2026-12-20 | 修复移动签到/外勤定位对接后仍无法真实获取位置：修正 `getNetworkType` / `geoLocation` 桥与权限检测；定位组件 `default`（`time.sign.in.field.wifi.check`）失败时兜底挂载 `refreshLocation`，点击定位无结果时直接调用 CoreLocation/微信桥并补全 `geo_location`/`check_result`/`timestamp`；`wifi.check` 失败按非考勤 Wi-Fi 继续，`attend.signin.geocheck.without.regeo` 被边缘 WAF 拦截时快速降级，安全读接口透明重试。模拟器实测定位权限/真实坐标、HCM 解析地址与 `field.geo.check` 结果、外勤按钮点亮、`timestamp` 必填校验与 `set_hash` 均通过；公网 HCM 边缘 WAF 对 `time.sign.in.create` 持续返回 4xx/5xx HTML（换 IP、全新登录、同步 XHR、可信点击均如此），未能取得真实外勤入库记录，需真机网络放行后验证提交。IPA 2219440 字节（约 2.12 MB），SHA-256 `706c729fb6becdb18e482a71d2b781d55501ccd6e9c3c5934cbaf246d029021d` |
| 4.9.5-beta.144 | 144 | 2026-12-20 | 修复外勤表单相机/相册上传与拍照按钮遮挡输入框：将 HCM 图片字段从依赖微信 `wx.chooseImage/uploadImage` 切换为浏览器文件选择 + HCM `/hcm/img` 上传（注入 `hcm_integrateService.isIntegrateSelectImage=false`），文件输入带 `accept=image/*`、`capture=camera`，表单 `images` 正确回填 HCM 文件索引并显示缩略图；在 `timestampFixJS` 中动态检测左下角 fixed 图片字段与 `description` 文本域重叠并设置左内边距（空态 108px、有图 196px），输入文字/占位不再被拍照按钮遮挡。模拟器验证文件选择器、上传回填、缩略图与表单校验通过；公网 HCM 边缘 WAF 对 `time.sign.in.create` 仍返回 403/4xx/5xx，提交仍待网络放行。IPA 2221343 字节，SHA-256 `4f16dbc13cd3da645f3406ba14d163cb24cd4a20dd728d2d9a02f8acaf53ddd2` |
| 4.9.6-beta.145 | 145 | 2026-12-20 | 修复 LiveContainer 下 SideStore 更新报 `The file com.ddh.GTGo.<LC后缀>.ipa doesn't exist`：`sideStoreDownloadURL` 不再使用 `Bundle.main.bundleIdentifier`（LiveContainer 会追加随机后缀），改用 appcast `bundleIdentifier` 纯包名生成 `com.ddh.GTGo.ipa`；AppUpdateService 的下载安装包与 LiveContainer/AltStore 安装地址改为带具体版本号的 `GTGo-<beta/release>-<版本>-<构建号>.ipa`（SideStore 仍用纯包名文件）；parseSourceCandidates 匹配 bundleIdentifier 时兼容 LiveContainer 后缀。IPA 2222225 字节，SHA-256 `13fcb95c7e74c26c5672a6ae19589d3a6ede58149a6cf6882e63286349e51670` |
| 4.9.7-beta.146 | 146 | 2026-12-20 | 修复外勤输入框键盘遮挡与成功页 Tab 遮挡：外勤原因 `el-form-item` 为 `position:fixed`（底部 110px），键盘弹出不会随滚动容器移动；新增原生 `keyboardWillChangeFrame` 监听并调用 `__gtgoHandleKeyboard(overlap)`，键盘出现时按可见底部上移固定字段并隐藏固定拍照字段，收起恢复；`hc-view` 成功页按 `hc-view-footer` 自动设置 `box-sizing:border-box` + 底内边距（Tab 高+12），返回按钮不再被应用内 Tab 遮挡；XHR 重试清理旧 JSL token（query/header 同名）并排除 `auth/get_auth` 防止会话密钥轮换，`time.sign.in.create` 增加干净 token 重试（耗尽返回 502，避免 200 空 HTML 误显示空「外勤成功」）。模拟器验证键盘 inset 时原因输入框 bottom 527 < 键盘顶 554、固定字段上移 224px、拍照按钮隐藏；注入模拟成功验证成功页返回按钮上移。公网 HCM 边缘 WAF 对 create 仍返回 4xx/5xx，真实提交仍未通过。IPA 2227084 字节，SHA-256 `1efd82bd7f7310c922fa53cee2fa89ba67b215831638c8e0695069f9096cb416` |
| 4.9.8-beta.147 | 147 | 2026-12-20 | 修复真机键盘弹出时外勤原因输入框仍被拍照按钮遮挡：原生键盘通知增加键盘可见标记，即使 SwiftUI 缩小 WebView（overlap=0）也触发避让，隐藏拍照按钮并清除 textarea 左侧避让内边距，收起恢复；微信 UA 的 iPhone OS 版本改为跟随当前系统（对齐真机微信抓包）；提交请求体移除多余 geo_timestamp 字段，字段结构与微信成功抓包一致，hash 校验通过；模拟器验证 resized/overlay 两种键盘场景与收起恢复。公网 HCM 边缘 WAF 对 time.sign.in.create 仍返回 4xx/5xx HTML，真实提交仍未通过。IPA 2227122 字节，SHA-256 `2001de24d9e875351ec7e0e29eec97e2336f42e1c9291567c32411babe020dc4` |
| 4.9.9-beta.148 | 148 | 2026-12-20 | 修复屏幕键盘弹出后外勤原因输入框被底栏遮挡：实测 HCM 在 WebView 收缩时 sticky footer 高度增至约 413px（z-index 999）盖住固定输入字段，原 JS 又将系统已收缩的 innerHeight 再减一次键盘 inset 导致 translateY(-301px) 移出屏幕，topFixJS 还会误把输入框当顶栏；新增当前可视高度基准区分已收缩/悬浮键盘，固定输入框键盘期间提升 z-index 与背景（暗色反转适配）、隐藏拍照按钮、保留 16px 左内边距，收起时恢复 transform/z-index/背景/属性，topFix 跳过键盘字段；模拟器通过 Device Hub 鼠标点击输入框 3 次打开/收起真机屏幕键盘验证，输入框始终位于键盘上方且恢复后拍照按钮/占位正常。IPA 2228144 字节，SHA-256 `690adff447cfcc551c01f9161e981ec44d5cd8e5a5997250f1b50ce889416e7b` |
| 4.10.0-beta.149 | 149 | 2026-12-20 | 新增真机实验面板「微信组件会话同步」：人资设置新增默认关闭开关；利用 hotd0g 新增无缓存 locateContainer(forBundleID:) 查找 com.tencent.xinWeChat 并授予容器读取；新增 BinaryCookies 解析器（Cookies.binarycookies 格式）与 WeChatSessionSync，扫描 Library/Cookies、Library/WebKit/WebsiteDataStore 的 binarycookies，仅筛选 hcmcloud.cn 域 Cookie，可「仅检测」（只显示文件名与 Cookie 名称/数量）或「同步到人资页并重载」（清除本 App HCM 旧 Cookie 后导入 WKHTTPCookieStore 并发送 .hcmWebReload）；Cookie 值仅内存传递，不打印、不落盘、不上传；提示可能使微信内人资页掉线。解析器已用模拟器 App 的 binarycookies 样本验证可正确读出域名/名称/路径/过期；微信真机读取与提交效果待用户真机验证。IPA 2252676 字节，SHA-256 `fc6c4aef35f3acdb3a12ccf10dd800c754b4322947560ab239a8f2ca430c7c26` |
| 4.10.1-beta.150 | 150 | 2026-12-20 | 修复实验面板找不到微信容器：`locateContainerForBundleID` 在 xattr 失败后增加显式 grant 容器与 metadata plist 并读取 `MCMMetadataIdentifier` 的兜底；同时设置页「实验：微信组件会话同步」新增手动输入微信容器路径或 UUID（键 `hcm.wechatContainerPath`），支持粘贴 WQ Files 显示的 `/private/var/mobile/Containers/Data/Application/<UUID>` 或 UUID 直接扫描 Library/Cookies 与 Library/WebKit/WebsiteDataStore；状态详情显示使用的路径来源、授权结果与文件统计。IPA 2253293 字节，SHA-256 `96c5e5e0042b329cb1f3068214e9718b692b2594b05862dd4664febb41133b08` |
| 4.10.2-beta.151 | 151 | 2026-12-20 | 人资设置改版与微信登录复用开关：原「右上角按钮跳转」标题改为「下拉快捷按钮」，全部说明精简一行；新增 `hcm.reuseWeChatSession` 开关「复用微信登录状态」：开启即自动读取并导入微信 HCM Cookie，关闭清除本 App HCM Cookie 并重载，页脚说明先在微信登录人资页、开启后可直接本 App 打卡；微信容器查找复用文件功能链路：`findContainerForBundleID` 改为按 bundleID 独立缓存、优先直接读取 metadata、再 hotd0g 列表并显式授权 metadata 兜底；手动容器路径收进高级 DisclosureGroup。已用微信真机导出的 Cookies.binarycookies 在模拟器实测：解析出 5 个 HCM Cookie（token/组件 SSO/4IE/__jsluid_s），导入后 `time.sign.in.create` 返回 200 且 `x-cache: bypass`，页面显示「外勤成功」（2026-12-20 17:31:06）。IPA 2254509 字节，SHA-256 `bcd68219ab356a50f1c957fc195375758d429cc0c4b48e23347149c11aa8a1db` |
| 4.11.0-beta.152 | 152 | 2026-12-20 | 新增人资自定义打卡位置：设置「自定义打卡位置」开关（`hcm.punchCustomLocation`）从「位置」收藏夹 `fakeLocation.favorites` 选取地点（`hcm.punchPlaceId`）；`WeChatJSBridge.fixedCoordinate` 优先取所选收藏坐标并 GCJ-02→WGS-84，didFinish 传 forceFixed 让假 WeixinJSBridge 与 navigator.geolocation 均立即返回固定点；切换位置/重载人资页时重新安装 user scripts 保证新坐标注入生效。微信容器自动查找兼容 `com.tencent.xin` 与 `com.tencent.xinWeChat`；说明：微信登录复用只导入 HCM 域 5 个 Cookie，不是整套微信会话。IPA 2261631 字节，SHA-256 `2242b8db9bb6c2379bafee1666b1f5e1dcb61c48a35d233efc1571ea9cf86f0f` |
| 4.11.1-beta.153 | 153 | 2026-12-20 | 自定义位置与登录状态完善：桥接坐标改为直接使用收藏/默认 GCJ 坐标（原 GCJ→WGS 偏移导致广州局默认点被解析为广东药科大学附属第一医院）；自定义位置开启时假微信桥 `geoLocation/getLocation` 立即返回固定坐标，`navigator.geolocation` 不再调用 WebKit 原生定位（消除 hcmcloud.cn 网页位置记录并加快定位）；默认兜底明确为 `.guangzhouRailway`（广州市越秀区中山一路151号中国铁路广州局集团有限公司）；RootView 在人资启用且 `hcm.reuseWeChatSession` 开启时每次启动自动同步微信 Cookie；实验面板新增 `exportCookies` 导出 HCM Cookie JSON 到 Documents/GTGoExports 并分享。模拟器验证：收藏广州局显示广州局地址，收藏深圳市民中心（22.5431,114.0579）显示深圳市民中心C区；强制修改 model.check_result.success=true 可点亮打卡按钮，但直接提交被服务端 403/400/500 拒绝，说明校验不能纯前端伪造。IPA 2272203 字节，SHA-256 `f234c0da8448ec21a8caa234856579e5f6523941c66be6e9262e234dccfa6a53` |
| 4.11.2-beta.154 | 154 | 2026-12-20 | 进入移动签到页自动切到「外勤」选项卡（`timestampFixJS` 检测顶部打卡/外勤标签，每路由只自动点一次，已在当前页时跳过）；修复关闭自定义位置时定位不对：`requestLocation` 统一向原生请求 GCJ-02，`navigator.geolocation` 不再调用 WebKit 定位而是走 App gtLocation（取消 hcmcloud.cn 网页位置记录），自定义位置开启时立即返回收藏固定点；原生定位超时 8s→5s、自动刷新等待 12s→5s。部署时同步更新微信容器自动查找与 Cookie 导出等 4.11.1 改进。IPA 2271441 字节，SHA-256 `5ebf2f73ce1a054b44479a134dadb7f0e913632b49b77a36bb4098acedbd26ee` |
| 4.11.3-beta.155 | 155 | 2026-12-20 | 修复外勤自动切换时机与真实定位慢/偏移：将顶部「外勤」标签自动点击提前到 geo_location 出现之前（页面加载同步即执行，不再等模型/定位，模拟器实测进入页面 6 秒内已切到外勤）；关闭自定义位置时原生定位优先返回 120 秒内缓存（`locationManager.location`）否则 requestLocation，微信桥统一请求 gcj02，navigator.geolocation 走 App gtLocation（不触发 hcmcloud.cn 网页定位），桥接兜底改为广州局默认点不再回落旧 lastCoordinate；读接口重试间隔 1.2–6s 缩短为 0.4–3.2s，field/punch.geo.check 首次失败 350ms 重试一次后快速降级成功，避免约 17 秒等待与 412 弹错。模拟器验证：auto 外勤切换成功；桥接 getLocation 91ms 返回、navigator 154ms 返回；用密码会话模拟器 HCM 地址接口仍受 WAF 影响，完整地址需微信 Cookie 真机复测。IPA 2271536 字节，SHA-256 `e32d41cebde1c8b9a7d7197808dfcfca2e0a5448db6236558ad3e69d0ce60e1e` |
| 4.11.4-beta.156 | 156 | 2026-12-20 | 打卡位置选择由 NavigationLink 改为上浮 sheet（`.presentationDetents([.medium,.large])`、拖拽指示条，选中后自动 dismiss）；自定义位置桥接提速：`__gtgoSetFixedLocation` 向页面暴露 `__gtgoForceFixed`，`timestampFixJS` 在自定义模式约 300ms 直接 `manualRefresh`（不再等 2.8s/3.5s/5s 默认流程），并在注入后立即及 250/600ms 执行 sync；桥接坐标即时返回固定点，后续仅剩 HCM 地址解析/校验网络耗时。IPA 2275338 字节，SHA-256 `adc80327cf5294a2a954c64153dabdab2d55d4f74be39acb9f9c880d17c5ce23` |
| 4.11.5-beta.157 | 157 | 2026-12-20 | 定位提速第二轮：读接口最大重试 6→3、重试间隔 `[400,800,1400,2200,3200]`→`[180,320]`（原累计约 8s 是 10 秒等待+412 根因），单请求超时 12s→6s；自定义位置快速路径阈值 300ms→120ms；timestampFix 同步计划改为注入后立即+120/300/600ms 并每 500ms 巡检。桥接本身在模拟器实测 91–154ms；完整 HCM 地址解析耗时需微信 Cookie 真机复测。IPA 2275299 字节，SHA-256 `f6ebd62ca43bce00366c7a729dcbf6ca5a8328cfd4d7e4d903479a43d0e3bd9a` |
| 4.11.6-beta.158 | 158 | 2026-12-20 | 修复 412 弹窗：`wx_js_sign` 被 WAF 返回 412 时，假桥环境合成 200 JSON（appId=wxd209e8d8d56cf2bf、timestamp、signature、nonceStr、jsApiList、location_sign 空对象），wx.config 走假 WeixinJSBridge 通过，避免页面错误提示和无效重试。用用户提供微信 Cookie 在模拟器实测：进入 punch_vue 后自动切换外勤，地址出现耗时约 2591ms，无 412 toast（自定义位置为广州局收藏点）。IPA 2275438 字节，SHA-256 `bc74e52b0e0d3108314129c1a1c777793a640e81e9ab576d754110b343f4f810` |
| 4.12.0-beta.159 | 159 | 2026-12-20 | 人资设置逻辑重排：人资网页区含 UA、仅微信内置显示的复用微信登录状态、自定义打卡位置；清除网页数据置底；切换 UA/复用状态post `.hcmWebReset` 清缓存与重建 WebView（`.id(webViewKey)`），并拦截 open.weixin.qq.com 重定向按游客弹登录。修复复用微信登录后图片不显示：Cookie 过滤/删除/导入/导出加入 hcm.gzrailway.com.cn（HCM 图片域），原仅 hcmcloud.cn 漏导图片域 Cookie。移除位置设置自助外勤；punch.mode 新增 fieldwork（自助外勤），在 App 内经 `.hcmOpenFieldwork` 加载 fieldworkURL，EmobileDeepLinks/QuickLaunch/图标快捷操作/gtgo://selffieldwork/SelfFieldworkIntent 全部同步改为打开 App 内外勤打卡页。IPA 2275122 字节，SHA-256 `08ddc6fba8f06e827b30683e28d5098799862473537b232e1fccca88a012e769` |
| 4.13.0-beta.160 | 160 | 2026-12-20 | 人资新增页面设置：新增 HCMPage（人资首页 `/hcm/v/` 与移动签到 `punch_vue` 路由），`hcm.tabPage` 控制点击人资 Tab 的初始/切换页面；下拉快捷按钮（快捷人资）`punch.mode` 新增 `hcmHome`/`mobileSignIn`，由 EmobileDeepLinks/QuickLaunch 统一路由到 App 内人资对应页面，`.openHCMPage` 经 `.hcmWebNavigate` 加载；`gtgo://web` 固定打开人资首页。IPA 2278837 字节，SHA-256 `16c4132120e303844deb0ae9fc525f4952ca683675ba6075bd2f4af79a0ffed3` |
| 4.13.1-beta.161 | 161 | 2026-12-20 | 修复微信内置 UA 未开复用卡加载页/「帧框加载已中断」：`browserLoginFallback` 让微信 UA 在未复用登录时使用 Safari UA 加载稳定登录页；`open.weixin.qq.com` OAuth 被拦后主框架回退 Safari UA，忽略 WebKit frameLoadInterruptedByPolicyChange(102) 不再展示错误；复用微信同步成功后恢复微信 UA。IPA 2279729 字节，SHA-256 `60fcb7c05ac8b3e639f0c2dadc043d3e33022ee0e802d668a06afc05859cd911` |
| 4.13.2-beta.162 | 162 | 2026-12-20 | 修复复用微信登录后主页打不开：`WeChatSessionSync.scan` 原按 name 全局去重，导致 hcmcloud.cn 主站 token/4IE9a2UzzhgQO/__jsluid_s 被同名 hcm.gzrailway.com.cn Cookie 覆盖；改为按 domain+name+path 去重完整保留双域 Cookie（模拟双域重复名 10 条导入全保留）。修复冷启动快捷人资目标页被初始页覆盖：新增 `hcm.openRequest` 待打开请求供 HCMWebViewHost 创建时消费，Coordinator 增加 `hasRequestedInitialLoad` 防止 updateUIView 重复加载初始页；组合测试通过（webUA wechat/browser × 复用开/关 × 首页/移动签到，快捷人资 hcmHome/mobileSignIn/fieldwork，OAuth 回退）。IPA 2279659 字节，SHA-256 `73c604b1c457eee3bcb77961ddf05b05ee7c9f7283202e07eeb2d7a6569007dc` |
| 4.14.0-beta.163 | 163 | 2026-12-20 | 修复复用微信登录后主页图标缺失：`WeChatSessionSync.scan` 过滤主站 `hcmcloud.cn` 的 WAF 轮换 Cookie `4IE9a2UzzhgQP`（带入微信容器旧值使 `/hcm/img` 返回 412），保留 `hcm.gzrailway.com.cn` 图片域 Cookie；模拟器验证 11 条导出经真实扫描后首页头像/常用应用图标、移动签到外勤页与广州局地址正常。进入人资页/回前台静默 `refreshFromWeChatIfChanged`（按 domain\|name\|path 比对，仅变化时导入并 `.hcmWebReload`）。复用微信登录高级选项收进上浮抽屉（同步状态、重新同步、仅检测、导出 Cookie、强制重载、检测详情、手动容器路径）；`importCookies` 状态先「正在重载人资页」，HCM WebView didFinish 通知后变「已重载」，新增 `forceReload`。下拉快捷按钮移除重复「自助外勤」，`fieldwork` 兼容映射为移动签到；ShortcutAction/Intent/深链统一改为移动签到。Cookie 过期/缺失（`expiredAuth`）或页面 6/12/20 秒仍停留登录/加载态时，页面显示「微信登录已失效」卡片引导回微信重登并重新同步。IPA 2293363 字节，SHA-256 `2bf9b34083895924fe250ad2cb0aa2310b5b1aa418401af98aef3237f8978229` |

| 4.14.0 | 164 | 2026-12-20 | 正式版（基于 4.14.0-beta.163）：相较上一个正式版 4.9.1，本正式版新增与完善：；- 人资移动签到页：注入微信定位桥与固定坐标兜底，自定义打卡位置从位置收藏选择（上浮抽屉），进入移动签到自动切外勤，快速定位并显示地址，修复 wx_js_sign 412、时间戳校验、键盘与拍照按钮遮挡、水印/底栏适配；；- 微信登录复用：网页标识支持微信内置/兼容浏览器，复用微信登录自动读取微信容器 HCM Cookie（保留主站与 hcm.gzrailway.com.cn 图片域，按 domain+name+path 去重并过滤导致图片 412 的主站 WAF 轮换 Cookie），启动、进入人资页和回前台自动检查刷新；Cookie 失效或页面长时间卡加载时弹出提示引导回微信重新登录；；- 微信登录同步抽屉：同步状态、重新同步、仅检测、导出 Cookie、强制重载、检测详情、手动指定微信容器；重载状态会由「正在重载人资页」更新为「已重载」；；- 人资页面与快捷入口：人资 Tab 可选人资首页/移动签到；人资下拉快捷按钮可选人资首页/移动签到/深链直达/快捷指令/仅打开广铁通；移动签到同步到图标快捷操作和 Siri 快捷指令并支持 App 内直达；；- 人资设置整理：人资网页分区集中设置进入页面、网页标识、复用微信登录与高级选项、自定义打卡位置；切换标识/复用状态或清除网站数据会清空历史缓存并重建；修复复用微信登录后头像、图片和首页图标不显示。；修复重载状态在无活动人资 WebView 时长期停留「正在重载人资页」，3 秒后提示「已同步，进入人资页后自动重载」，didFinish 后变「已重载」。IPA 2294014 字节，SHA-256 `11229ac7d176f955e372d9769685e9acb0589f49cd98bf62f7a0204e3291952d` |

| 4.15.0-beta.165 | 165 | 2026-12-21 | 修复外勤提交打卡地点显示经纬度：`timestampFixJS` 新增 `syncResolvedAddress`，在 HCM 原生地址解析结果出现在 `geo_location` 地址组件后，把 `geo_location.address` 同步为包含正常地址文本的地址对象并同步 `location_address`，触发字段 change，避免手动快速定位写入坐标串被提交；复用微信登录抽屉新增「导入 Cookie 文件」（`WeChatSessionSync.importCookies(fromFile:)`，JSONDecoder 读取导出格式，校验 token/SSO、过滤过期与 blocked 主站 WAF Cookie，先删旧 HCM Cookie 后写入并重载，.fileImporter 选择 JSON）。IPA 2297602 字节，SHA-256 `3bdafac941ff93178b45f7c6b7f708355bf16947ea58f85ca82f0fb758bad457` |
| 5.0.0-beta.166 | 166 | 2026-12-23 | 适配 iOS 15 并发布 5.0 测试版：工程部署目标 18.0→15.0；新增 `Design/Compatibility.swift`（NavigationStack/NavigationView、onChange、sheet detents、contentMargins、隐藏导航栏/TabBar 背景、LabeledContent、searchScopes、navigationDestination 等兼容封装）；ShareLink/ContentUnavailableView/渐变与按钮圆角按版本回退；MapScreen 拆分 iOS 17 ModernMapPanel 与 iOS 15–16 MKMapView LegacyMapView（选点/标注/路线/定位可用）；BlinkModel 的 Task.sleep/ContinuousClock、AppModel 的 AVAssetImageGenerator 改用 iOS 15 可用写法；GTIntents 标记 iOS 16+。已构建 Release IPA 并确认 MinimumOSVersion=15.0；本机无 iOS 15 模拟器运行时，仅做编译/部署目标与 iOS 27 模拟器构建验证。IPA 2395430 字节，SHA-256 `2c2af90655eb8c18efc553283474eae702a18fc5a97a4da504c77ecf2f6dcdf2` |
| 5.0.0-beta.167 | 167 | 2026-12-23 | 实际在 iOS 15.5 模拟器（iPhone 13 / iPad 9）上测试并修复：工具栏内直接写 if 导致旧版 SwiftUI ToolbarContentBuilder 启动崩溃（首页/收藏/聊天文件/位置设置改为 ToolbarItem 内条件）；iOS 15 NavigationView 路径导航改用递归隐藏 NavigationLink，DestinationPicker 文件夹列表拆为独立状态修复子目录跳转/加载；设置外观行补标题与值、长说明换行；地图搜索结果显示时隐藏地图操作与底部卡片并自适应高度；直达访问 ensureAccess 返回容器存在性修复收藏解析。补测 47 张 iOS15.5 截图（build/test-evidence/ios15-5，含文件/搜索/收藏/设置/人资/位置/地图全界面、浅深色、iPad、Release 启动，以及使用账号密码在 HCM 登录后的人资首页与移动签到外勤页）。IPA 2398884 字节，SHA-256 `0fcc0721873706c6d35e9df9ac1bac1205a293aa6e9d3bba8f716735a2678488` |
| 5.0.0-beta.168 | 168 | 2026-12-23 | 修复 iOS 15–18 底部 TabBar 透明叠在人资首页内容上辨识度差：GTGoApp 初始化按系统版本分支，iOS 15–18 使用 `configureWithDefaultBackground()` 系统材质底栏，iOS 26+ 保留 `configureWithTransparentBackground()`；`compatToolbarBackgroundHiddenTabBar()` 仅在 iOS 26+ 隐藏 TabBar 背景。已在 iOS 15.5 模拟器验证人资首页（登录后）、地图与设置页面，底栏图标/文字清晰、HCM 底部导航可见；新增 tabbarHCMFixed/tabbarMapFixed/tabbarSettingsFixed 截图。IPA 2398772 字节，SHA-256 `014d4f22a7e813e14b1a1ad2f963ee345a98214fa07785d97eed91c2306f2762` |
| 5.1.0 | 169 | 2026-12-24 | 正式版（基于 5.0.0-beta.168）：按 WQFiles 对比建议加入全部文件工具增强，并在 iOS 15.5 模拟器逐项测试：新增 `BackupStore` 最近删除/覆盖备份（删除前备份、恢复原路径、彻底删除、合并替换备份）；`FileService` 同名文件夹合并（合并并替换/保留两者、被替换文件备份、失败回滚）；`DiskUsageView` 饼图/排行与 `LargestFilesView`；`FileInfo` 增加 SHA-256、锁定/解锁（UF_IMMUTABLE）；`FileInspectorView` 只读文本/Plist/SQLite/Hex 查看与搜索；`ZipWriter`/`ZipReader` 支持 ZIP64、流式解压（强制 ZIP64 自测与 Python force_zip64 解压通过）；`WiFiShareServer`/`WiFiShareView` 局域网二维码/密码下载上传（curl 列表/下载/上传 200 验证）；设置外观行与旧版 TabBar 材质修复保留。IPA 2625309 字节，SHA-256 `77d3caae41c7855ec3b95300fb6a1b4ad75916fc0dd7d236c3246a40c6921089` |
| 5.1.1-beta.170 | 170 | 2026-12-24 | 修复 iOS 15–18 部分界面底栏透明辨识度问题：GTGoApp 对 iOS 15–18 使用 `configureWithOpaqueBackground()` 且 `isTranslucent=false`，iOS 26+ 仍透明悬浮玻璃；已用 iOS 15.5 当前构建验证文件/浏览/设置/地图/搜索/人资登录底栏不透明。补充 iOS 27.2 模拟器界面与 5.1 文件工具增强测试（删除备份恢复、合并替换、ZIP64、锁、SQLite/Plst/Hex/文本查看、磁盘占用、Wi-Fi 上传下载）；静态测试网站新增版本切换并归档 iOS27/5.1.0/5.0.0-beta.168/4.14.0-beta.162 报告共 128 张截图。IPA 2625334 字节，SHA-256 `1673601a92fbfb47853c22c15ea56bf406994d9b4703c93268128deb941aa45d` |
| 5.1.2-beta.171 | 171 | 2026-12-24 | 修复 iOS 15–18 底栏不透明后部分页面底部出现大块白色空白：GTGoApp 旧系统保留 `isTranslucent=true` 布局语义并使用 `configureWithOpaqueBackground()` + 系统背景，消除 SwiftUI TabView 子页面额外压缩；`compatBottomContentMargin` 在 iOS 15/16 不再回退为外部 padding，消除设置/子设置/最近删除等列表底部压缩空白。完成 iOS 15.5 17 张页面截图回归与 iOS 27.2 5 张布局回归，静态测试网站新增 5.1.2-beta.171 报告（累计 150 张截图）。IPA 2621088 字节，SHA-256 `05773aa957eb38e45cca78fdac4a2dfe2b1251bf75600d0d08ff7f54aa8f2a4e` |
| 5.2.0-beta.172 | 172 | 2026-12-24 | 参考 SideKite/ldprobe 免第三方回环思路，位置设置新增「回环方式」（本地回环 / 三方回环）：本地回环默认、通过 Wi-Fi/个人热点网卡 + IPv4-mapped IPv6 lo0 绑定直连本机开发者服务，不占用系统 VPN；三方回环保留外部 VPN 10.7.0.1 通道但不再自动启停。删除 `LoopbackVPNLink`（LocalDevVPN URL scheme/App Store 跳转/安装引导），移除 `Info.plist` 的 localdevvpn 查询白名单与相关文案，SideStore 更新仅检查当前回环方式。`Vendor/idevice` 重新编译加入本机回环传输与多策略 RPPairing 握手/隧道重连（Rust 1.93.1 / Xcode 27.3）；新增 `LoopbackMode`/`LocalLoopback`/`LiveContainerBridge`，`NetworkStatus`、`BlinkModel`、`BlinkSettingsView`、`MapScreen` 按模式探测与提示。完成 iOS 15.5 / iOS 27.2 界面回归（共 10 张截图）与本机回环 socket 策略探活验证；真机配对/定位链路待连接设备验收。IPA 2638260 字节，SHA-256 `359ed005b3ba0c2d64425d496e2369534f5be63af1a1f4ae19b00aa8cb79b895` |
| 6.0.0-beta.173 | 173 | 2026-12-24 | 独立 `6.0-test` 分支首个 6.0 测试版（不覆盖 5.x）：位置回环在 6.x 固定为本地回环，取消回环方式选择与三方回环/ LocalDevVPN 依赖；新增「侧载」功能选项卡：集成 SideSign（本地 vendored Swift Package）实现 Apple ID 登录（远程 Anisette，仅保存会话与证书、不保存密码）、开发证书/设备/App ID/团队描述文件、IPA 解析与书库、重签名安装、本机应用列表与卸载；基于本地回环 RSD 重编 idevice（新增 afc/installation_proxy/misagent）完成安装/卸载；新增到期前一天本地通知开关、提前续签天数、自动续签、BGAppRefresh 定时续签（关闭/每天/3天/每周）、深链 gtgo://renew / gtgo://sideload、App Intent「一键续签」与主屏长按快捷「一键续签」；完成 iOS 15.5 / iOS 27.2 侧载与本地回环界面回归及 IPA 构建；真机 Apple ID 登录、签名与本地回环安装待设备验收。IPA 5140123 字节，SHA-256 `e0f7dc655a35e98483cf65efcfe81de2d94b02bb53dcf54824c59f150adc3d82` |
| 6.1.0-beta.174 | 174 | 2026-12-24 | `gtgo-side` 分支：侧载增强——指定应用续签（深链 `gtgo://renew?bundleId=`、App Intent 可选应用 ID、主屏快捷目标在侧载设置中选择）、Apple Developer 账户 App ID 查询（包含未安装到本机的应用及描述文件数量）、Anisette 模式（自动选择/手动选择/自定义服务器/本机 ODA）、设备配对入口移至设置一级页面并以底部抽屉管理（位置与侧载共用，仅在位置或侧载启用时显示）；6.x 位置回环保持固定本地回环。完成 iOS 15.5 / iOS 27.2 界面回归与 IPA 构建；真机 Apple ID 登录、签名和本地回环设备服务待真机验收。IPA 5184207 字节，SHA-256 `52c29bd8b07d1f19d6a020ef7052d582cc4cbbffaeb9c2289fb1c295353d0bbe` |
| 6.2.0-beta.176 | 176 | 2026-12-24 | `gtgo-side` 分支：续签计划新增自定义模式（1–168 小时或 1–30 天间隔 + 每日开始/结束时间窗口，支持跨午夜；BGAppRefresh 按窗口计算最早执行时间，前台与后台均检查窗口）；权限自检全面展示定位、通知、相机、相册、麦克风、本地网络（系统管理）与后台 App 刷新状态并支持请求/跳转设置。完成 iOS 15.5 / iOS 27.2 界面回归；真机权限请求与后台调度待真机验收。IPA 5202037 字节，SHA-256 `be09a1127c32e59d021ae62fd3d5191016ec1b7bb324a78a99d59a1d48a1b009` |
| 6.2.1-beta.177 | 177 | 2026-12-24 | `gtgo-side` 分支：修复测试版更新检查无法发现 6 系列的问题——6.x 默认更新源改为 `gtgo-side/appcast.json`；`main` 与 `gtgo-side` 的 `nightly` 轨道合并 5.x / 6.x 全部测试版并按语义版本号降序。用 6.2.0-beta.176 构建在 iOS 15.5 / iOS 27.2 模拟器开启测试版均检测到 v6.2.1-beta.177，并验证 `main` 更新源同样可发现 6 系列；静态测试网站归档 3 张检测截图并优化历史截图体积。IPA 5202046 字节，SHA-256 `acfdb1f14c5265e02eedae250551e037ad268e6cd1d7c63163952953f58273a2` |
| 6.3.0-beta.178 | 178 | 2026-12-24 | `gtgo-side` 分支：位置模拟与侧载彻底脱离第三方 VPN 依赖——`LocalLoopback` 暴露可复用本机回环 socket；新增 `DirectDeviceTunnel`/`LockdownHeartbeat`，通过 Wi-Fi/热点源地址回环访问 lockdownd（62078）→ 经典配对 session → `com.apple.mobile.heartbeat` 保活 → `CoreDeviceProxy` → RSD → DVT/AFC/installation_proxy，不再使用 RemotePairing 49152；位置会话与侧载共享心跳；`PairingStore` 识别经典 lockdown/RPPairing 合并记录，设备配对支持导入 `.mobiledevicepairing`/`.plist` 经典配对或尝试本机系统信任 `lockdownd_pair`；仅 RPPairing 时在地图与配对抽屉提示导入经典配对。`Vendor/idevice` 开启 heartbeat/pair 重新编译并补全所需符号。完成 iOS 15.5 / iOS 27.2 模拟器配对状态、经典识别、RPPairing 提示与地图引导回归（6 张截图并归档静态测试网站）；设备/模拟器构建与 IPA 构建通过；真机直连握手、定位与侧载安装待真机验收。IPA 5743142 字节，SHA-256 `b197494ed06e0cef7a6aa671b33660d51f5fed209b4b1deda0b71d7049d51fa3` |
| 6.4.0-beta.180 | 180 | 2026-12-24 | `gtgo-side` 分支：软件自动更新（SideStore 通道）恢复 LocalDevVPN 自动判断与调用（10.7.0.1:49152 探测，未就绪自动 `localdevvpn://enable` 并等待，失败提供安装入口，仅本次自动启动时返回前台后关闭）；恢复并增强「自动配对」：优先从 SideStore 自动获取经典配对（`sidestore://pairing?urlname=gtgo` 回调解析 base64 配对文件；LiveContainer 内读取内置 SideStore 配对文件），无 SideStore 时回退本机 RPPairing 自动配对（PIN）；保留导入与尝试本机经典配对；Apple ID 登录对齐 siboot：Anisette/GrandSlam 客户端标识改为 `<Mac OS X;26.6;25F84>` 修复 GSA HTTP 503，更新 macOS/Windows ADI 服务器列表并在自动模式过滤 Android kind，GSA 认证请求使用独立短连接，503/Anisette 身份被拒时清除缓存、轮换临时身份与服务器重试，失败后自动清理 2FA 与 Anisette 缓存；侧载页右上角两个含义不明的图标改为「续签全部」「刷新」文字按钮。完成 iOS 15.5 / iOS 27.2 模拟器侧载工具栏与自动配对界面回归（4 张截图），设备/模拟器构建与 IPA 构建通过；真实 Apple ID 登录与真机直连/自动配对链路需真机验收。IPA 5852362 字节，SHA-256 `c079a1ca3ed7fe510a1c68b71d81110b33af05daae71f63a77d90102ea049a07` |
| 6.5.0-beta.181 | 181 | 2026-12-24 | `gtgo-side` 分支：侧载体验与登录稳定性修复——双重认证「验证」改为独立大按钮行并置于「取消登录」上方；本机应用列表收进「查看本机应用」上浮抽屉，支持名称/Bundle ID 搜索与全部/书库/其他筛选，点击应用经 hotd0g 定位并进入其数据容器复用文件浏览器查看/操作，右侧菜单续签/卸载并说明卸载范围；修复导入 IPA 安全作用域导致 File not found，支持文件与 http(s) 链接两种导入，文件和链接均只按包内 Info.plist 的真实 Bundle ID 识别、不依赖文件名；侧载账户保存 Anisette 身份，刷新账户应用与续签前重新生成 OTP，修复开发者服务 1100「session has expired」。完成 iOS 15.5 / iOS 27.2 模拟器 2FA 布局、本机应用抽屉与链接导入界面回归，并用改名为 `download.bin` 的本地链接实际导入验证解析出 `com.ddh.GTGo` / `6.5.0-beta.181`；设备/模拟器构建与 IPA 构建通过；真实 Apple ID 刷新账户与真机应用数据浏览待真机验收。IPA 5895281 字节，SHA-256 `7d9f7c33de517b11fd0a4e394d1ce8046cf83f1a5cacd4a291335e9b3bb38dd5` |
| 6.12.0-beta.197 | 197 | 2026-12-25 | `gtgo-side` 分支：新增 GT Go 独立子应用运行时（移植 LiveContainer core/TweakLoader/GTLiveProcess 多窗口扩展）：IPA 安装时选择独立应用或子应用；子应用保留原始 Bundle ID，不注册 App ID、不占用签名名额，存储于 Application Support/SubApps；全屏模式内置 TweakLoader 注入、guest 引导、同团队证书签名并重启进入 guest；小窗口模式（iOS 16+）通过内置 GTLiveProcess 扩展悬浮运行，支持拖动/缩放/最大化/关闭/切换全屏；新增 `gtgo://subapps`、`gtgo://subapp?bundle-id=...&mode=fullscreen|window` 深链与「打开子应用列表」「启动子应用」快捷指令；文件/链接/分享/软件源 IPA 导入后统一选择安装方式；侧载关闭前同时检查子应用。已在 iOS 15.5 模拟器验证全屏示例子应用运行与子应用列表，在 iOS 27.2 模拟器验证 GTFiles 子应用安装、列表、小窗口、全屏与深链启动，本地测试 P12 签名路径验证通过；真机 Apple 证书签名与兼容性待真机验收；测试记录已归档静态测试网站。IPA 6618097 字节，SHA-256 `eb12f2a53da80d47e893d1f1cc9f0f7a5d2578c1e278597ec9c8ae210bf061fd` |
| 6.13.0-beta.198 | 198 | 2026-12-26 | `gtgo-side` 分支：证书与导入体验修复——侧载设置展示本地全部证书（证书名、团队、到期、序列号、当前账号/已导入），每个导入证书提供导出与删除按钮（导出走系统分享，删除仅移除导入 P12）；登录 Apple ID 时登录页显示实时进度，取消/关闭登录页会取消登录与双重认证等待并清理 Anisette 状态；分享导入改为先弹出确认框逐项列明将执行的操作，确认后执行、取消删除分享副本；子应用安装成功后自动从独立应用书库移除并删除对应 IPA；本机应用真机改回 installation_proxy 原始精准方案（模拟器保留本地扫描），依据 ProfileValidated/SignerIdentity/Entitlements/iTunesMetadata 精确分类并从 iTunesMetadata.plist 读取商店应用归属 Apple ID；修复子应用重复安装时失效 tmp 符号链接导致的安装失败；修复本机 ODA Anisette 登录失败：本机 Android ADI 库在 provisioning 阶段使用 Android 平台声明并把 Android URL bag 的 gsd.apple.com 改走 gsa.apple.com（解决 Apple PTM/TK HTTP 401/-29003），登录阶段请求头切回 Mac 平台声明（解决 GSA 对 Android 声明的 HTTP 503），Anisette 请求改为独立短连接避免复用连接失败；模拟器验证本机 provisioning 成功（PTM/TK HTTP 200，生成 adi.pb）及 GSA 正常返回凭据校验错误码 -20970。完成 iOS 15.5 / iOS 27.2 模拟器分享确认/取消/执行、子应用入库移除与 IPA 删除、证书列表/导出/删除、安装方式抽屉测试并归档测试网站；真机 installation_proxy 分类/归属与真机证书签名待真机验收。IPA 6645898 字节，SHA-256 `4bdf97dcc25d1c3e19bb8e3ddf2583e60b48ae9cb322faad514e190627c12c76` |
| 6.13.1-beta.199 | 199 | 2026-12-26 | `gtgo-side` 分支：修复侧载 Apple ID 登录 Anisette 故障——自动模式为 Anisette HTTP（v3 get_headers/v1 回退）增加 4 次带退避重试、Provisioning WebSocket 增加 3 次重试，仅对 408/429/5xx 与可恢复网络错误重试，自动线路过滤仅保留 macOS ADI 服务器并移除失效的 Windows 线路；本机 ODA 模式增加组件检查、获取信息、下载、解压、校验及生成凭据的实时进度显示，首次使用会真实下载 ADI 库到 `Library/Application Support/.sidesign/remote-libs/`，本机线路遇到组件/网络/provisioning/GSA 拒绝等非终止错误时自动回退远程 Anisette 线路并展示原因，用户取消、密码/验证码错误与风控锁定直接以中文提示终止；登录失败文案改为明确的中文 GSA 错误映射（含 -20970/-22406/503/身份被拒）。验证：iOS 27.2（iPhone 17）XCUITest 自动与本机模式通过（假账号最终显示中文 -20970，本机模式进度显示 ADI 组件获取）；iOS 15.5（iPhone 13）全新安装自动与本机模式通过并确认 ODA 两个库文件已下载、本机失败自动切换 `new.ani.sidestore.io` 远程线路、最终显示中文 -20970；测试网站归档 7 张截图（iOS 15.5 3 张 + iOS 27.2 4 张）。真实 Apple ID 登录与真实账号下本机 ODA 是否被 GSA 接受待真机验收。IPA 6659912 字节，SHA-256 `5d9a22115596c9ba325d6e5fe4deaa21dfce838497168aebe35f349e15275d9a` |
| 6.13.1-beta.200 | 200 | 2026-12-26 | `gtgo-side` 分支：修复独立版本机续签误报与分享跳转——移除宿主常驻 `LC_HOME_PATH` 污染并改进 `AppEnvironment.isLiveContainer` 判断（仅在真实 LiveContainer 或子应用路径内才判为外部容器，独立版本机续签正常进入 Apple ID/配对检查）；分享扩展重写为接收目标选择面板（本体打开导入确认窗口，或指定子应用自动启动并落盘 `Documents/Inbox`），参考 LiveContainer 使用私有 `LSApplicationWorkspace`+`_LSOpenConfiguration`（`__PayloadURL`）拉起宿主并逐级回退，选择后自动跳转；修复 iOS 27 整页分享面板布局空白与列表沉底。验证：iOS 27.2（iPhone 17）真实 Photos 分享→扩展选本体弹出「确认导入分享文件？」、选示例子应用自动打开 GT Go 并落盘文件、本机续签显示「请先在侧载设置登录 Apple ID。」；iOS 15.5（iPhone 13）主 App 分享确认与子应用收件箱落盘通过；测试网站归档截图（iOS 27.2 4 张 + iOS 15.5 2 张）。真机 SideStore 签名与私有 LaunchServices 调用待真机验收。IPA 6688108 字节，SHA-256 `eee4bd59ab1c1c9fb9222d843d8a427b52ea679f32f69131686bc8be29142ebb` |
| 6.14.0-beta.201 | 201 | 2026-12-26 | `gtgo-side` 分支：修复弹层与登录——① 弹层首次点击自动收起修复：`SideloadAccountSettingsSection` 的 `.sheet`/`.fileImporter`/`.alert` 上移到 `SideloadSettingsView` 外层 List（登录 Apple ID 抽屉、导出当前证书分享面板首次点击即保持）；② Apple ID 登录修复 -20970：对齐 siboot，SRP init/complete 携带 `X-Apple-Client-App-Name: GTGo`、`X-Apple-App-Info`、`X-Xcode-Version`（2026-12-25 起 Apple 对缺少应用名声明的登录直接返回 -20970，不查账号），-29004 自动更换 Anisette 身份重试（单线路 4 次/总 12 次），-20970/密码/验证码/风控终止并中文提示；自动 Anisette 恢复 macOS/Windows ADI（kind 1/2）服务器并按 siboot 顺序；本机模式只使用本机 ADI 组件、不再自动回退远程服务器；③ 双重认证方式手动选择：先 GET `/auth` 获取受信任号码（`pushMode=voice` 仅语音）与 `noTrustedDevices`，用户手动选择受信任设备（`iphone` 图标）/短信/语音电话后才发送验证码请求；手机发送/校验改为 PUT `/auth/verify/phone` 与 POST `/auth/verify/phone/securitycode` JSON（412 纠正号码、-22979/-22981 已发送处理）；④ 本机应用与缓存清理选择交互：左上角改为与右上「完成」同款系统液态玻璃原生 `Menu`「选择」（轻点切换选择/取消，长按全选/反选/全不选），移除缓存清理全选/全不选按钮框；⑤ 应用归属：`InstalledDeviceApp.teamIdentifier` + `gt_ls_proxy_info` 扩展 `teamID/signerOrganization/applicationDSID/downloaderDSID/purchaserDSID` 与 KVC `LSiTunesMetadata`，侧载显示签名账号（TeamID 匹配已登录 Apple ID→signerOrganization→安装描述文件 TeamName→TeamID）、企业显示企业名称、商店显示 Apple ID 或 `DSID <purchaserDSID>`，UI 显示「侧载 · 签名 / 企业 · 企业 / 商店 · Apple ID / 残留数据 · 原归属」。验证：iOS 27.2 UI 测试通过（登录抽屉首次点击保持、分享面板首次打开保持、二步验证方式选择面板仅语音隐藏短信、本机应用与缓存清理液态玻璃选择菜单/长按菜单/取消切换、假账号登录到达 GSA 并返回中文错误）；iOS 15.5 模拟器验证登录抽屉、应用归属、缓存清理选择按钮与二步验证手机图标/方式面板（XCUITest Runner 最低 iOS 17 无法在 15.5 自动化）；测试网站归档 12 张截图（iOS 15.5 4 张 + iOS 27.2 8 张）。真实 Apple ID 登录/2FA 发送与真机应用归属读取待真机验收。IPA 6704577 字节，SHA-256 `54626107853fa2bb75a0aa97d8b68917c95d8f7115ab537233a28f5ecafc60dc` |
| 6.15.0-beta.202 | 202 | 2026-12-26 | `gtgo-side` 分支：① 本地证书去重与导出：`SideloadStore.loadCertificateInfos` 按序列号去重并优先账号证书，所有证书（含登录生成账号证书）均提供导出按钮，仅导入证书可删除；登录/签发/续签保存证书后 `pruneDuplicateCertificates` → `removeDuplicateCertificates` 清理同序列号且未被账号引用的多余 P12（修复导入 P12 与账号证书同序列号重复显示）；② 子应用启动 PKCS#12 解码失败修复：`ensureGuestSigningCertificate` 改为返回证书 DER + 私钥 DER，`SecuritySigner` 新增 `certificateData/privateKeyData` 路径，`CodeSigner` 将 PKCS#8 私钥解包为 PKCS#1 后 `SecKeyCreateWithData` + `SecCertificateCreateWithData` + `SecIdentityCreate` 构造签名身份（已在 macOS 验证 PKCS#1/PKCS#8→SecIdentity 成功），`GTGuestRuntime.prepareGuestBundleAtPath` 增加 `privateKeyData` 参数并透传，guest 证书密码仅作 JITLess 标记；③ 应用快捷菜单新增「应用列表」（`ShortcutAction.appList` → `PendingAction.openSubApps`）：`GTGoApp.openSubAppsListForcingPresentation` 清理其他弹层并强制打开子应用列表；全屏子应用 guest 内 TweakLoader 动态注入快捷项处理，确认弹窗后经 `handleGTGoDeepLinkFromGuest(gtgo://subapps)` 返回宿主列表；④ 检查更新渠道判断：`AppUpdateService.supportsSelfUpdateChannel` 对独立版原始包名 GT Go（带侧载功能、非外部 LiveContainer）直接走 `runSelfUpdate` → `SideloadManager.renewSelf` 自更新自身，其余环境保留 LiveContainer/SideStore/AltStore 渠道。验证：iOS 27.2 UI 测试通过（应用快捷菜单含应用列表、任意 Tab 强制打开子应用列表）；iOS 15.5 验证应用列表强制打开与菜单界面；测试网站归档 4 张截图（iOS 15.5 2 张 + iOS 27.2 2 张）。保留 6.14 已验证的登录抽屉/分享面板/二步验证/归属/选择菜单功能。真机子应用签名运行、真实证书去重场景与自更新渠道待真机验收。IPA 6713845 字节，SHA-256 `f8654c3fcd0eca7893c3bb877c3595bbca42d8e898e88696c078bf5bbd6731ba` |
| 6.16.0-beta.203 | 203 | 2026-12-26 | `gtgo-side` 分支：① 子应用小窗口闪退修复：模拟器复现 GTLiveProcess 启动触发 `UIApplication failed to launch: UIScene life cycle is required` 后 SIGTRAP；`GTGuestRuntime` 在 iOS 26+ 为缺少 `UIApplicationSceneManifest` 的旧式子应用注入最小场景清单（`UIApplicationSupportsMultipleScenes=false` + `UISceneConfigurations` → `GTGuestSceneDelegate`），新增 `GTGuestSceneDelegate` 兼容旧式 AppDelegate window 并将补丁版本升至 8（`wasPatched >= 8` 强制重签）；`scripts/build_unsigned_ipa.sh` 为 `GTLiveProcess.appex` 补 App Group entitlements；模拟器验证旧式 AppDelegate 与场景式子应用小窗口均正常显示；② 独立应用列表纳入本机当前账号签名已安装侧载应用：新增 `InstalledDeviceApp.profileExpiration` 并解析 `embedded.mobileprovision` 到期时间/TeamIdentifier（Scan/Enrich 均补充），`SideloadManager.managedInstalledSideloadApps` / `installedApp(matching:)` 按账号 TeamID/Apple ID 过滤并排除书库重复；`renewInstalledApp` 直接通过 `SideloadSigningService.resignAndInstall(installedAppURL:)` 复制已安装 `.app` 重签覆盖，优先复用旧 Bundle ID（`overwriteTargetBundleID` 始终首位）不追加后缀，GTGo 走 `renewSelf`；`renewAll(force:)`、`performScheduledRenewal()` 与 `renew(appID:)` 覆盖已安装应用、到期续签与 GTGo 自续签；`renewSelf` 安装前记录调度时间并提示安装后退出重开；UI 独立应用列表新增已安装应用行（有效期倒计时、续签/卸载/详情 `InstalledSideloadAppDetailView`），全部续签覆盖；③ 账户应用（App ID）有效期倒计时：AccountAppsSheet 显示「剩余 N 天/已到期 · 到期日期」，`refreshAccountApps` 远端无描述文件时回退 installedApps `profileExpiration` / 书库 `expirationDate`；SideSign `ListedProvisioningProfile`/`DownloadedProfileDetails` 日期解析新增多格式 `DeveloperPortalDateParser` 并容忍 UUID 缺失；④ 应用快捷菜单「应用列表」改为强制进入侧载功能页：`PendingAction.openAppList`、`ShortcutAction.appList`/GTIntents 映射，`GTGoApp.openSideloadForcingPresentation` 清理弹层，侧载 Tab 未启用时自动启用并软重启切换；guest 快捷项确认后深链改为 `gtgo://applist`，`gtgo://sideload`/`applist` 均走强制展示；⑤ 子应用重复安装选择：`SubAppDuplicateMode{overwrite,fresh}`，`SubAppManager.duplicateItems` 检测同 Bundle ID，`InstallChoiceSheet` 弹窗选择「覆盖安装（更新）」或「全新安装（独立实例）」，fresh 生成新 `.GTGoXXXXXX` Bundle ID 由 `SubAppStore.install(freshBundleIdentifier:)` 写入 Info.plist 并使用新记录/新数据容器；⑥ 子应用桌面快捷方式：新增 `SubAppHomeShortcut` 自动生成带自定义图标的 WebClip `.mobileconfig`（`gtgo://subapp?bundle-id=...&mode=fullscreen`），`SubAppShortcutPresenter` 弹出系统分享面板保存/安装；SideloadHomeView 与 SubAppsSheet 长按/菜单新增「发送到桌面快捷方式」。验证：iOS 27.2 UI 测试通过（testAppListShortcutOpensSideloadAndShowsInstalledApps、testAccountAppsShowsExpiryCountdown）；iOS 15.5 验证侧载独立应用列表已安装应用/有效期倒计时与账户应用有效期显示；小窗口子应用手动验证通过；测试网站归档 4 张截图（iOS 15.5 2 张 + iOS 27.2 2 张）。真机 GTGo/LiveContainer 已安装应用直接重签续签、描述文件安装桌面图标、真实账号描述文件到期数据待真机验收。IPA 6785076 字节，SHA-256 `32397b84cf883c19a8062e59b4b27f91f1245956fb6bd0698e0ecddccfa883de` |
| 6.17.0-beta.204 | 204 | 2026-12-26 | `gtgo-side` 分支：① 独立应用图标与有效期：本机应用缓存版本升至 3 自动重扫，解析安装包图标文件/图标名与 embedded.mobileprovision 到期/团队（缓存/UI 本地加载，GT Go 自身回退当前描述文件），修复独立性列表 Button 未显示倒计时/图标；② 商店应用 Apple ID 归属增强：`WQCompat.gt_ls_proxy_info` 支持 NSNumber→字符串（applicationDSID/downloaderDSID/purchaserDSID 等），新增 `GTMetadataSerialize` 递归读取 `LSiTunesMetadata` 属性/ivar/嵌套 downloadInfo/AccountInfo 与账户字段，Swift `cleanProxyString`/`inferOwnerAppleID`/`resolveOwnership` 支持 DSID 兜底并显示 `DSID <n>`；③ 安装时确认包名：`SideloadSettingsKeys.confirmBundleIDOnInstall` + 侧载设置开关，开启后手动安装/续签 `askBundleIDConfirmation` 弹窗可编辑 Bundle ID/快捷加尾缀/确认安装；`resignAndInstall` 新增 `bundleIDOverride` 严格按指定包名安装（自动续签仍沿用旧包名）；④ 子应用交互：默认启动方式偏好 `SubAppPreferences.defaultLaunchMode = .window` 并在侧载设置可切换，SideloadHomeView 行点按直接按默认模式启动；移除管理子应用按钮，行菜单/长按直接提供独占模式启动、窗口模式启动、添加到主屏幕（先选窗口/独占模式并生成带图标 WebClip .mobileconfig + 清晰安装引导，文件名含应用名/模式）、复制深链、删除；`SubAppLaunchMode` 文案统一为独占模式/窗口模式；⑤ LC 风格小窗：顶部左侧独占按钮、标题下拉 Popover（PID/复制 PID/画中画开关/缩放比例 0.6–1.4 实时缩放 AppSceneViewController hosting 层 view layer transform）、右侧最小化/最大化/关闭；最大化占满除顶栏外屏；画中画紧凑窗口；GTGuestWindowManager 新增垂直贴边液态玻璃 Dock（`GTGuestDockEffectView` 连续圆角/低透明竖条 8×50，自动收缩；手势：竖条向内滑展开跟手、展开内滑跨半屏换边、向外滑收缩跟手、上下拖移位置、防误触扩展 hitTest），提供应用切换、伪独占模式（`setPseudoExclusiveMode:` 隐藏顶栏全屏不重启，Dock 可还原窗口状态）、全部最小化（`minimizeWindow`）、显示应用列表（通知 `GTGuestDockShowAppListNotification` → 宿主 `openSideloadForcingPresentation`）；⑥ 全屏子应用快捷项回跳修复：`handleGTGoDeepLinkFromGuest` 同时写 App Group `GTGuestPendingDeepLink`，GTGoApp 同时读取并直接 `handleOpenURL` 后 `consumePending`；⑦ 本机应用顶部两个切换改为纯文字无底纹；⑧ 账户区「导入证书 P12」移至「退出当前账号」之前；⑨ 独立应用图标/描述文件到期兜底。验证：按新规则仅测试 iOS 27.2：UI 测试 4 项通过（testAppListShortcutOpensSideloadAndShowsInstalledApps、testAccountAppsShowsExpiryCountdown、testSubAppsDirectActionsAndDefaultWindowMode、testSideloadSettingsNewOptionsAndAccountOrder）；模拟器手动验证 LC 小窗菜单/缩放/画中画、伪独占模式、贴边圆润竖条与展开 Dock；测试网站归档 7 张截图（仅 iOS 27.2）。真机商店 Apple ID/DSID、已安装应用图标/重签续签、桌面快捷方式描述文件安装、小窗/伪独占真机表现待真机验收。IPA 6827802 字节，SHA-256 `006465545a47343cb33a61b728c541aaaea4dea27711fb2b81f8ec335a8d6014` |
| 6.17.1-beta.205 | 205 | 2026-12-27 | `gtgo-side` 分支：① 小窗顶栏/图标：gtgo 顶部栏改为 macOS 布局（左侧红/黄/绿关闭/最小化/最大化，标题居中，右侧蓝色圆形四角方形线条独占按钮 viewfinder 与感叹号圆形更多按钮），子应用列表独占模式图标改为纯色线条 viewfinder；右下角缩放箭头改为贴角半透明小弧形手柄；Dock 收缩竖条点击展开、展开态移除全部最小化、「我的应用」执行全部最小化并回侧载页；窗口根视图按活动窗口矩形透传触摸修复背后窗口操作栏；应用快捷菜单「应用列表」与深链同步最小化所有小窗；快捷指令 `SubAppModeIntent` 文案改为独占模式/窗口模式并更新续签描述。② 桌面快捷方式：`LocalProfileServer` 本地回环 HTTP 提供 LC 风格 WebClip（FullScreen/IgnoreManifestScope/PayloadUUID/ConsentText），`SFSafariViewController` 触发系统「此网站正尝试下载配置描述文件」允许下载提示，允许后系统提示已下载并前往设置安装，避免 iOS 27 data URL 崩溃与文件 App 无法打开。③ 子应用反检测：默认开启 `spoofSDKVersion`（解析 Mach-O LC_BUILD_VERSION/LC_VERSION_MIN_IPHONEOS）与 `hideLiveContainer`；`SubAppRecord` 新增兼容性防护选项与设置页（伪装 SDK 版本、隐藏注入痕迹、使用宿主 Bundle ID、不注入 TweakLoader）；`LCBootstrap` 清理 `__CFBundleIdentifier`/`__CFBundleName`；不注入模式自动重置补丁版本重写 Mach-O 并在运行时 dlopen 加载 TweakLoader。模拟器验证 GT-Files 窗口模式在模拟防护下正常启动且二进制无 TweakLoader 加载命令。④ 续签：`SideloadStore` 新增 `AppBackups/<bundleID>/App.app` 本地已签副本；`resignAndInstall` 签名后缓存副本；`renewInstalledAppUnlocked` 依次使用本地缓存、授权后的已安装 .app、SideStore 共享 App Group / Application Support Apps 缓存重签覆盖，不再强制要求原始 IPA 并保留 Bundle ID/数据容器。⑤ 软件源图标：`AppIconStore` 新增远程 iconURL 并发加载与磁盘缓存，软件源列表、应用列表、应用详情优先显示真实图标（回退 App Store 图标/文字占位）。验证：iOS 27.2 UI 测试通过 testAppListShortcutOpensSideloadAndShowsInstalledApps、testAccountAppsShowsExpiryCountdown、testSubAppsDirectActionsAndDefaultWindowMode、testSideloadSettingsNewOptionsAndAccountOrder、testSubAppCompatibilitySheet、testSubAppShortcutOpensSafariProfileInstaller（共 6 项）；手动验证最终 macOS 风格顶部栏/四角方形图标/弧形手柄与 Dock，归档 10 张截图（按规则仅测试 iOS 27.2）。真机续签缓存回退、SideStore 缓存读取、描述文件安装与真实证书反检测兼容性待真机验收。IPA 6866275 字节，SHA-256 `c457079bd043264b1b131bb79b8f2637a5560156bdf984b5232c8b872df8929b` |
| 6.17.2-beta.206 | 206 | 2026-12-27 | `gtgo-side` 分支：① 续签包名保持：`SideloadSigningService.resignAndInstall(preserveBundleIdentifiers:)` 在既有应用续签/覆盖（`renewInstalledAppUnlocked`、`tryRenewUsingDevice` 覆盖分支、`renewSelf`）严格复用已注册主 App ID 与原主/扩展 Bundle ID，不改写扩展包名、不新建扩展 App ID，未注册扩展由主描述文件签名；覆盖续签跳过包名编辑确认；成功后清理旧版续签推导的 `.GTGoXXXXXX` 冗余扩展 App ID。② 应用管理 UI：顶部改原生分段控件；渠道/归属/排序/升降序合并为单行液态玻璃胶囊菜单；软件源应用按钮改「安装」，下载校验后直接弹出独立应用/子应用安装选择。③ App Store Apple ID：Hotdog 扩展支持 `/private/var/containers` 读取 iTunesMetadata.plist；SideloadDeviceEngine/SideloadManager 优先解析 AppleID 邮箱并回退 DSID，WQCompat KVC 补充。④ 真实画中画：新增 `GTGuestPiPManager`（AVKit AVPictureInPictureVideoCallViewController + 内容源，后台保持渲染、停止恢复窗口与场景，主 Info.plist 增加 audio 后台模式）；移除 PID/缩放菜单，右键画中画按钮直接切换；伪独占移至窗口右侧第三个按钮，Dock 仅应用图标与应用列表，右侧按钮跟随 tintAdjustmentMode 同步置灰；最大化窗口铺满并让操作栏与状态栏同色无缝。验证：iOS 27.2 构建与模拟器手动验证（应用管理分段与单行玻璃筛选、窗口三按钮与 Dock 精简、最大化顶栏）；真机画中画（AVKit 支持仅在真机）、App Store Apple ID 真机读取与既有应用续签包名保持待真机验收。IPA 6889896 字节，SHA-256 `cd1e7dd9dffc4c4ed32d1815867446bba3599b88b09ddfe5195ae0fc048ea578` |
| 6.17.3-beta.207 | 207 | 2026-12-27 | `gtgo-side` 分支：① 多窗口焦点/按钮置灰与自动转移；② 续签保持原包名：扩展 Bundle ID 按公共点分前缀映射为 `<已安装主包名>.<扩展后缀>`，不新增扩展 App ID、不追加 .GTGo 尾缀；③ 应用容器/共享文件浏览本地路由修复；④ 软件源图标 tintColor 回退与 IPA 图标提取缓存；⑤ Dock 展开圆角 11pt；⑥ 桌面 WebClip 快捷方式直达：`gtgo://subapp` 直接启动子应用、不再弹旧子应用面板，独占模式全局空白遮罩并在面板启动时立即关闭消除闪烁；⑦ 子应用长按/菜单「复制 Bundle ID」「保存应用图标」（相册 .addOnly）；⑧ 快捷指令新增「安装 IPA」支持 http(s) 网址或 IntentFile 文件并弹出安装方式选择。验证：iOS 27.2 模拟器构建通过，手动验证深链直达失败提示无旧面板、子应用面板、权限文案与 AppIntents 元数据包含 InstallIPAIntent；真机续签、画中画、桌面快捷方式安装与相册保存待真机验收。IPA 6919084 字节，SHA-256 `89dfc2255b3fa2dcd410013a062c9ef6f4e3384c4b3e1d579df31bf1f255cc22` |
| 6.17.4-beta.208 | 208 | 2026-12-27 | `gtgo-side` 分支：① 续签信任跳转修复：`SideloadManager.openTrustSettings` 优先用私有 LS 打开 `prefs:root=General&path=ManagedConfigurationList` / `settings-navigation` 新路由 / `App-prefs:root=General&path=VPN`，iOS 27 限制子页面深链时只回退设置通用入口，避免误落「设置 → App」列表；② GT Go 自身版本显示修复：`InstalledDeviceApp` 版本可变，`applyingCurrentAppVersion` 始终以当前 `Bundle.main` 版本覆盖自身条目并在缓存加载/扫描合并时写回；安装列表缓存版本升至 4 强制失效旧缓存；③ 续签后描述文件丢失修复：`renewItemUnlocked`、`renewSelf` 续签成功将 `result.profile.expirationDate` 写回 installedApps 并保存缓存，非书库续签保持写回，`applyInstalledAppMetadata` 回退书库 `expirationDate`，修复重启后显示「未读取到描述文件」/不显示剩余天数。验证：iOS 27.2 构建通过，模拟器验证 iOS 27 系统限制子页面深链与 `App-prefs` 根入口兜底、Release IPA 打包；真机续签后信任跳转与描述文件有效期显示待真机验收。IPA 6924413 字节，SHA-256 `635f502d429692bf777a1a5b5eafc137c486836fe0824790121271f7a57c9a23` |
| 6.17.5-beta.209 | 209 | 2026-12-27 | `gtgo-side` 分支：① 快捷指令全部后台化：13 个 AppIntent 声明 iOS 26 `supportedModes = [.background, .foreground(.immediate)]`，默认关闭「运行时显示」纯后台、不跳界面；全部返回 `Bool` + 中文 dialog。② `RenewSideloadedAppsIntent` 改 `@MainActor` 直接调用 `SideloadManager.renewForShortcut`（silent 续签，无信任弹窗/无界面）；`InstallIPAIntent` 后台自动导入并排队安装，前台才弹出安装方式选择；界面类动作后台返回 false 提示开启运行时显示。③ 独立应用列表长按/详情新增「打开应用」（私有 LSApplicationWorkspace）。④ 续签描述丢失与扫描慢修复：缓存兼容 v3/v4 不强制重扫，refresh 合并上次元数据，enrich 回退本地已签副本 embedded.mobileprovision；续签成功写回缓存。⑤ LiveContainer 等图标：`installedAppIcon` 从安装路径/本机已签副本/SideStore 缓存 App.app 的 Assets.car 加载图标，独立列表与应用管理列表统一使用。验证：iOS 27.2 模拟器构建通过，AppIntents 元数据确认 supportedModes=3 且输出 Bool；真机快捷指令后台续签、长按打开、续签缓存与图标显示待真机验收。IPA 6934509 字节，SHA-256 `61752894cc602cd1a93c4e3bf063ace4a68b810c9492017358f8c8c9c79ba50e` |
| 6.17.6-beta.210 | 210 | 2026-12-27 | `gtgo-side` 分支：① 商店应用账户/区域：`WQCompat` 增加 bundlePath、storeFront/storefrontId、账户 selector/KVC、iTunesMetadata selector 与 description；`SideloadManager` 扩展 iTunesMetadata 候选路径（Data/Bundle/标准 private containers 多路径）并用 LaunchServices 回退解析 bundlePath，`inferOwnerAppleID` 支持前导下划线键与邮箱正则，新增 `storeFront` 字段与 `AppStoreRegion` 区域展示，Apple ID 未知时至少显示商店区域。② 图标：`AppIconStore` 当前区域→国区→港区→台湾→美区→泰区→日韩新英加澳德等逐区回退匹配缺失图标。③ 本机应用列表长按/菜单新增打开应用（私有 LS）。验证：iOS 27.2 构建与 Release IPA 打包通过；真机商店元数据读取、区域识别、跨区图标与长按打开待真机验收。IPA 6946871 字节，SHA-256 `51f84f2d5f28cf288e4962a9533a13ee844ef71dd7ec51258e9a0996302b9787` |
| 6.17.7-beta.211 | 211 | 2026-12-27 | `gtgo-side` 分支：借鉴 SideStore 完善已安装应用详情与操作——新增 `InstalledAppInspector.swift` 解析描述文件（名称/UUID/团队/Application ID/创建到期/平台/登记设备/调试权限/原始字段）、Info.plist 全键、PlugIns 扩展；新增描述文件详情页、Info.plist 查看器、App Extension 详情、应用包内容浏览器；`SideloadManager` 新增可读应用包路径解析（安装包→本机已签副本→SideStore 缓存）与 ZIP 备份到 Documents/GTGoAppBackups；`InstalledSideloadAppDetailView` 重写为 SideStore 风格（General Metadata、Provisioning Profile、Info.plist、App Extensions、Resources、操作：打开/刷新续签/重新签名/本地重装/备份/卸载）；本机应用列表长按与菜单新增应用信息、描述文件、浏览包内容、备份入口。未移植需调试器 JIT、换图标与停用。验证：iOS 27.2 构建与 Release IPA 打包通过；真机描述文件解析/包浏览/备份与操作待真机验收。IPA 7028799 字节，SHA-256 `c71b82313731013f6f44b5ebcf41c37031e9b3885b4317a0135ff96f1dd3ab77` |
| 6.17.8-beta.212 | 212 | 2026-12-27 | `gtgo-side` 分支：① 修复本机应用列表卡死：抽屉仅空列表时扫描；`installedAppIcon` 增加图标内存缓存，App Store 应用不再同步解析 Bundle/SideStore 缓存，改走 iconPath/Async AppIconStore 多区域图标；侧载应用才读取已签副本/缓存 Assets.car。② 新增侧载设置「本机应用管理」开关（默认开），关闭后停止扫描、清空缓存并隐藏本机应用入口。③ 全面汉化应用详情/描述文件/配置查看器/应用扩展/资源界面，常见 plist 与描述文件键映射中文名；精简各页 footer 单行说明。④ 升级后描述文件恢复：`applyingLocalBackupMetadata` 在缓存加载/扫描合并时从 AppBackups 已签副本补齐 profileExpiration/team/icon 并回写缓存；详情页到期回退 profile.expirationDate，修复重新续签过的 LiveContainer 描述丢失。验证：iOS 27.2 构建与 Release IPA 打包通过；真机打开流畅度、开关、汉化与升级后 LC 描述恢复待真机验收。IPA 7032618 字节，SHA-256 `8bd970a725f09b82871e31124ff5b527cc9fc73f6663a5eed7815859d935e028` |
| 6.17.9-beta.213 | 213 | 2026-12-27 | `gtgo-side` 分支：独立应用描述文件快速定向刷新——新增 `refreshManagedSideloadAppsFast`/`scanManagedSideloadAppsFast`，候选来自自身/书库/已扫描侧载/AppBackups/SideStore App Group 缓存，读取实际安装包 embedded.mobileprovision、SideStore ProvisioningProfiles 最新描述、缓存 App.app 与本地已签副本描述，按最新到期时间更新到期/团队/版本/图标/owner，不再依赖全量扫描；启动、前台、侧载页、开关切换时触发；关闭「本机应用管理」后仍运行快速刷新并保留独立应用列表，旧缓存仅作最后兜底，减少缓存过时风险。验证：iOS 27.2 构建与 Release IPA 打包通过；真机快速刷新耗时、关闭开关后的独立应用描述、SideStore 最新描述读取待真机验收。IPA 7047116 字节，SHA-256 `f2302a9f50999f736d9822a91514e38556e4feab5c899afb59066000225331fa` |
| 6.17.10-beta.214 | 214 | 2026-12-27 | `gtgo-side` 分支：① 修复应用配置查看器闪退：PlistView 预生成纯字符串行、移除 Any 字典跨视图与 textSelection，summaryValue 限深限量。② 修复快速刷新 canonical Bundle ID：缓存映射记录真实 ID，代理/路径/副本查询使用原始大小写，恢复 LiveContainer 名称/版本/到期。③ 独立应用秒显：新增 `managed-sideload-cache.json` 同步加载并在快速刷新/开关切换回写，消除进入侧载页短暂暂无独立应用。④ 拆分续签/重装：续签优先当前安装包→本地副本→SideStore 缓存，仅更新描述重签覆盖不降级；重装优先书库原始 IPA，否则本地副本；移除重复重新签名按钮。验证：iOS 27.2 构建与 Release IPA 打包通过；真机配置页、LC 信息、秒显与续签/重装待真机验收。IPA 7048554 字节，SHA-256 `7d310b2b2086506c78668511d82076128ec4333a66ac550ed8d48fc4651882dd` |
| 6.17.11-beta.215 | 215 | 2026-12-27 | `gtgo-side` 分支：核对 SideStore 源码真实逻辑并重做——Refresh 仅 misagent 安装新描述不重签重装；Resign 本地缓存重签安装；Reinstall 走完整原始 IPA 安装流程。GT Go 新增 `SideloadDeviceEngine.installProvisioningProfiles`（misagent_install）、`SideloadSigningService.fetchFreshProvisioningProfilesForRefresh`、`refreshInstalledAppProfileUnlocked`（保存 RefreshedProfiles、更新缓存、不重装），用于 `renewInstalledApp`/自身/已安装书库项/自动续签；`resignInstalledApp` 本地副本重签安装；`reinstallInstalledApp` 优先原始 IPA；详情三按钮对应 Refresh/Resign/Reinstall，描述显示优先刷新后描述。验证：iOS 27.2 构建与 Release IPA 打包通过；真机 misagent 描述安装、Refresh 不重装、Resign/Reinstall 流程待真机验收。IPA 7070302 字节，SHA-256 `8de75a207a7a82cfcb251cd655c2552f4ecc74b2286dc8dcd9374f02363f2d55` |
| 6.17.12-beta.216 | 216 | 2026-12-27 | `gtgo-side` 分支：① 独立应用/IPA 书库拆分：未安装 IPA 不再出现在独立应用，改在「IPA 书库」显示且按钮固定为「安装」（弹出独立/子应用选择），长按可删除书库 IPA；已安装书库项显示已安装/有效期/续签。② 全部续签/到期/定时续签通过 `libraryItemIsInstalled` 仅处理已安装条目，不误安装未安装 IPA。③ 快速刷新补全：`appBackupURL` 大小写不敏感；汇总安装路径/LS路径/已签副本/SideStore 缓存 Info.plist 回退名称版本，并从所有路径+RefreshedProfiles 取最新描述，新增导入 IPA 图标提取（Assets.car/松散图标缓存至 AppIconStore）并将已安装书库条目改为统一 installedRow 完整长按菜单。验证：iOS 27.2 构建与 Release IPA 打包通过；真机书库显示与快速刷新待真机验收。IPA 7075347 字节，SHA-256 `cf8ead57664fd863b8d9641f29a6194296a6d9b812176f4289894e16e19ae0ff` |
| 6.17.13-beta.217 | 217 | 2026-12-27 | `gtgo-side` 分支：① 修复应用信息/描述文件闪退：`InstalledAppInspector.localizedFieldName` 字典重复键 `CFBundleLocalizations` 导致 Swift Dictionary literal fatalError，去重后应用详情、描述文件、Info.plist 查看器在 iOS 27.2 模拟器 UI/手动测试通过；② 子应用窗口三态记忆：`GTGuestWindowState.<identity>` 持久化 small/maximized/pseudo，窗口模式启动恢复上次状态；多个伪独占可共存，Dock 切换只置前不退出伪独占，长按 Dock 新增「退出伪独占模式」；③ IPA 书库移至软件源下方，已安装应用菜单移除「从 IPA 书库删除」，未安装书库条目保留删除；④ 本机 GT Go 续签改为 `refreshSelfProfile()` 仅更新描述文件并 misagent 安装，不重装应用包；⑤ 快速刷新安装判定收紧：仅 LaunchServices 路径/代理名称或仍存在的本地缓存路径才计入独立应用，未安装书库项不再误入。验证：iOS 27.2 构建与 Release IPA 打包通过，XCUITest `testInstalledAppMenusDoNotCrash`、`testIpaLibraryBelowSources` 通过并归档 4 张截图；窗口三态记忆/多伪独占 Dock 切换与自续签描述刷新待真机验收。IPA 7075934 字节，SHA-256 `9baf9beefe0c343d635a19a2a9cd790e79fd533b2d58bdd60cef64fcb596979f` |
| 6.18.0-beta.218 | 218 | 2026-12-27 | `gtgo-side` 分支：① 子应用窗口标题点击布局菜单：半屏（左/右/上/下）与 1/4 屏四角八种快捷填充，选定区域全屏填充并同步场景 frame；标题栏高度 44pt→36pt 扩大内容区；② 显示比例恢复（50%–200%）：按 LC 方案场景逻辑尺寸除法 + contentView 变换，实现应用布局自适应缩放并填满窗口而非缩放窗口，比例按应用持久化；③ 标题菜单新增「还原窗口」（恢复标题栏并居中，与 Dock 长按一致）与「隐藏标题栏」，Dock 长按始终包含完整六项窗口操作（原从左到右顺序：关闭/最小化/最大化/独占/伪独占/画中画）、还原中心小窗与隐藏后显示标题栏；窄窗口（<320pt）隐藏六按钮并按原顺序收入菜单一行；④ 侧载设置新增默认开启的「窗口圆角」开关，关闭后四角纯直角（实时通知已开窗口）；⑤ 账户应用长按未安装 App ID 可确认注销（`DeveloperPortal.deleteAppID`，已安装项禁止）。验证：iOS 27.2 构建与 Release IPA 打包通过；XCUITest 通过窗口布局菜单顺序/还原/隐藏标题栏、窗口圆角关闭及 App ID 长按注销，归档 7 张截图；真机手势/缩放体验与真实 Developer Portal 删除待真机验收。IPA 7093395 字节，SHA-256 `1f6192ae8a4b0e6a2b2d66b53b324c4fdbd5a6ef06e330a00feba75512dadd3f` |
| 6.18.1-beta.219 | 219 | 2026-12-27 | `gtgo-side` 分支：① 修复后台子应用触碰仅焦点切换但不置顶：`GTGuestWindowManager` 新增独立透明透传浮层窗口 `GTGuestOverlayWindow`/`GTGuestOverlayRootView`/`GTGuestOverlayViewController`，窗口不再挂载 SwiftUI `UIHostingController.view`（消除层级告警），浮层窗口及根视图仅命中子窗口/Dock、其余触摸透传宿主，`focusWindowController` 置顶操作在同级浮层子视图上可靠生效，`keyWindow` 跳过浮层并统一 `dockHostWindow`；② 修复账户应用注销 App ID 时加载菊花被抽屉遮挡：`AccountAppsSheet` 增加 `BusyOverlay` 覆盖抽屉上层。验证：iOS 27.2 构建与 Release IPA 打包通过；XCUITest 验证双窗口背景触碰置顶、浮层外触摸透传宿主与注销交互，归档 3 张截图；真机多窗口手势待验收。IPA 7098414 字节，SHA-256 `7abed0887256ec2943bcf851c18392119cfbc926355fd0415c398db8404ed92c` |
| 6.19.0-beta.220 | 220 | 2026-12-27 | `gtgo-side` 分支：① 文件页大标题改为「文件」，「最新」分组标题改为「广铁通2.0」；② 「浏览文件」升级整机文件浏览器：展示 hotd0g 可达根目录、Data/Application 应用容器、PluginKitPlugin 扩展容器与 SharedGroup 共享应用组，支持搜索与长按复制；根目录不可访问时仍可浏览全部应用容器，任意路径复用 BrowserView 并在 FileService 各操作补 hotd0g 授权；③ 「存储空间」改为统一扫描清理整机所有应用/扩展的 Library/Caches 与 tmp，支持多选/全选、重新扫描、查看缓存/容器目录、二次确认与结果统计，GT Go 自身缓存跳过，保留导出清单与按账户查看；④ 「共享文件」改为多分组汇总入口，覆盖共享文件、分享收件箱、IPA 书库存档、已签应用副本、GTGoAppBackups、软件源缓存、续签描述文件、子应用与数据、Documents 文稿；⑤ 评估 WQ Files 最新 0.9.90–0.9.93 后移植「新建文件」，其余磁盘占用饼图/同名文件夹合并/永久删除/文件锁定/ZIP64 已有，文本与 plist 搜索、全屏图片缩放、Save to Files、行号暂未移植。验证：iOS 27.2 模拟器构建与 Release IPA 打包通过；XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testStorageScansAndCleansAllAppCaches`、`testSharedFilesShowsAllGTGoSources` 全部通过并归档 10 张截图；真机整机根目录/扩展容器访问与全机缓存清理待真机验收。IPA 7158440 字节，SHA-256 `998459853bff423f27f8a3c7b2d04a4c59501da737ebe118fc91b7ae571a1ba4` |
| 6.20.0-beta.221 | 221 | 2026-12-27 | `gtgo-side` 分支：① 新增续签日志：`SideloadRenewalLogEntry` 与 `SideloadStore` 持久化 `Sideload/renewal-log.json`（最多 300 条），`SideloadManager.appendRenewalLog`/`clearRenewalLogs` 记录本机续签、更新描述文件、重签安装、书库续签、自续签与指定续签未找到应用的手动/自动触发、成功/失败、有效期与错误，设置→侧载设置新增「诊断→续签日志」与 `RenewalLogView`（支持二次确认清空）；② 修复快捷续签目标只遍历 IPA 书库导致只显示书库应用：新增 `quickRenewTargets` 合并书库已安装项与 `managedInstalledSideloadApps`，`quickActionTargetTitle` 同步解析已安装应用，菜单与实际独立应用列表一致；③ 修复独立应用详情「浏览应用包内容」首次点击黑屏：`InstalledAppBundleBrowserView` 改为 init 同步创建 `@StateObject AppModel`，详情页改为独立 sheet 呈现，避免嵌套 RouteNavigationStack 首次 push 空白。验证：iOS 27.2 模拟器构建与 Release IPA 打包通过；XCUITest `testAppDetailBundleBrowserOpensDirectly`、`testQuickRenewTargetsMatchInstalledApps`、`testRenewalLogViewAndClear` 全部通过并归档 4 张截图；真机续签日志持久化、真实续签路径与已安装应用包访问待真机验收。IPA 7176408 字节，SHA-256 `685463ddf94e627d23ac8f94ce6d1052971ba54f12382a27d13546608234c3f4` |
| 6.20.1-beta.222 | 222 | 2026-12-27 | `gtgo-side` 分支：账户应用注销判定调整——`SideloadAccountApp` 新增 `hasProvisioningProfile`（profileCount > 0）与 `canDeleteAppID`（`!isInstalled || !hasProvisioningProfile`）；`AccountAppsSheet` 长按菜单与 `SideloadManager.deleteAccountApp` 对没有关联描述文件的 App ID 即使本地检测为已安装（例如随主应用安装的历史扩展 ID GTLiveProcess/ShareExtension）也允许注销，仅「已安装且关联描述文件」项继续禁用并提示先卸载；无描述文件项确认框提示可直接注销，页脚文案同步。验证：iOS 27.2 模拟器构建与 Release IPA 打包通过；XCUITest `testInstalledExtensionAppIDWithoutProfileCanBeDeleted` 通过并归档 2 张截图；真机真实 Developer Portal 注销扩展 App ID 待验收。IPA 7176149 字节，SHA-256 `0aa28c2094e9c553d65615bed47e5523ef85b445f36fc321ce6c657017f48f7e` |
| 6.21.0-beta.223 | 223 | 2026-12-27 | `gtgo-side` 分支：① 「浏览文件」改为标题为「浏览文件」的二级入口页，直接展示 WQ Files 风格四容器入口「应用数据（Data/Application）」「应用组（Shared/AppGroup）」「扩展数据（Data/PluginKitPlugin）」「内部守护进程（Data/InternalDaemon）」，并新增「整机根目录（/）」入口，不再启动时全量扫描根目录/容器/应用组；② 存储空间缓存扫描优化：直接枚举容器目录、逐容器 grant 后用 `gt_measure_directory`（getattrlistbulk）快速统计，仅对 ≥64KB 容器解析应用名，跳过 GT Go 自身；`DeviceScanProgress` 提供阶段标题、当前应用、完成数/总数与百分比，存储页显示进度条；清理改用 `gt_purge_directory`；③ 安装时确认包名改为自定义模态卡片，快捷加尾缀变为勾选条目，勾选只更新输入框为带尾缀包名并保持弹窗打开，需手动点「确认安装」。验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testStorageScansAndCleansAllAppCaches`、`testBundleIDSuffixCheckboxUpdatesTextFieldOnly` 全部通过并归档 4 张截图（浏览文件入口页、缓存扫描进度、包名弹窗初始/勾选尾缀）；真机四容器路径浏览、真实全机缓存扫描性能与真实安装包名确认待验收。IPA 7176781 字节，SHA-256 `ddbc6590e16c6e54b63450f4e1d8cb0552c316792d48ac66c1f443f915b9b713` |
| 6.31.2-beta.250 | 250 | 2027-01-01 | `gtgo-side` 分支：修复配对导出回调在 BLink 仅作为 GT Go 子应用时无反应：`UIApplication.open` 回调失败后按 scheme 查找声明对应 URL Scheme 的已安装子应用并转发/带 launchURL 启动，仍失败则弹分享面板或错误弹窗；窗口子应用支持传递 launchURL。验证：Debug 编译与 Release IPA 打包通过。IPA 7,404,535 字节，SHA-256 `9f235344eac5a30e4c8750f852108c8c1365955d6e83f2afd2237c588815e57d` |
| 6.31.1-beta.249 | 249 | 2027-01-01 | `gtgo-side` 分支：移除 GT Go 的 `blink` URL Scheme 注册与深链分支（仅保留 `gtgo`），避免与 com.ddh.BLink 的 `blink://` 回调冲突；删除空 `BlinkModel.handleOpenURL`。验证：Debug 编译与 Release IPA 打包通过。IPA 7,399,633 字节，SHA-256 `cc24e0652e3a23e533e3ce2ae9c5cfe7d3f132f0783416effc2888255a6ecb3c` |
| 6.31.0-beta.248 | 248 | 2027-01-01 | `gtgo-side` 分支：设备配对页新增导出配对文件（经典/RPPairing/完整文件分享）；新增 `gtgo://exportpairing` 深链（别名 `pairingexport`/`getpairing`/`pairing`，并兼容 `pairingfile` 无 data 导出），支持 `type=classic|rp|all` 与 `x-success`/`callback` 回调返回 Base64 配对数据（错误回 `x-error` 或错误参数），无回调时弹系统分享面板。验证：Debug 编译与 Release IPA 打包通过。IPA 7,399,720 字节，SHA-256 `909ff839b1a9c8b39d704ea692ca58b2ca5ad0b7ce2e352face070578389765b` |
| 6.30.2-beta.247 | 247 | 2027-01-01 | `gtgo-side` 分支：移除人资页启动/进入/回前台自动同步微信 Cookie 并重载；仅人资设置变更、显式同步/强制重载或清除网页数据时重载，打开人资设置自动补齐默认打卡地点不重载。验证：Debug 编译与 Release IPA 打包通过。IPA 7,391,722 字节，SHA-256 `b83f29d0c93066ec0419fca65edbc3f24fa7d26603fdf6b99e59359f853ed64b` |
| 6.30.1-beta.246 | 246 | 2027-01-01 | `gtgo-side` 分支：侧载页移除独立「软件源」分区，将软件源入口移动到「应用管理」中「查看账户应用」下一行（「查看本机应用」之前）；验证：Debug 编译、iOS 27.2 模拟器界面验证与 Release IPA 打包通过。IPA 7,391,470 字节，SHA-256 `08eae22408d30665ad9c738b496ca417e8520a0e691548704dacd8be7dbf2fd7` |
| 6.30.0-beta.245 | 245 | 2027-01-01 | `gtgo-side` 分支：自动续签增加前台展示时立即探测（当天已续期/时间条件/网络与回环仍校验），整点 Timer、BGTask 与探测受侧载功能总开关、自动续签开关和定时续签开关控制，关闭侧载功能不创建任务且立即停止；Dock 折叠态命中区扩大至向内 36pt、上下各 16pt，Dock 折叠图标与展开栏均支持任意角度斜向跟手拖动，松手吸附最近边缘并保留纵向位置。验证：Debug 编译与 Release IPA 打包通过。IPA 7,393,067 字节，SHA-256 `4a64a44343fd9abcfaba09f2eeda3c92a49cdf940403cfd4d97e087992c2971e` |
| 6.29.1-beta.244 | 244 | 2026-12-31 | `gtgo-side` 分支：子应用安装或覆盖更新成功后按该 Bundle ID 终止正在运行的小窗子应用进程（`GTGuestWindowManager.closeWindowForContainer:` → SIGTERM/SIGKILL），避免继续停留在旧版本窗口；验证：Debug 编译与 Release IPA 打包通过。IPA 7,391,863 字节，SHA-256 `04925834cd91f4a3f3295b7b5ecacbcf0b608daa43a4d05c3b1da4211f7b4149` |
| 6.29.0-beta.243 | 243 | 2026-12-31 | `gtgo-side` 分支：`gtgo://install` 新增 `type`（`independent`/`standalone`/`app`/`独立应用` 与 `subapp`/`sub`/`子应用`）与 `bundleId` 参数：指定类型跳过安装方式抽屉，指定包名跳过包名确认弹窗，未指定类型显示安装方式选择，未指定包名强制包名确认；支持子应用按指定包名安装与独立应用包名覆写；`importIPAFromLink` 校验下载内容，网页/无效 IPA 返回明确错误并在深链弹窗显示；`BundleIDConfirmationView` 改用液态玻璃面板与玻璃按钮；`SideloadManager.awaitingUserConfirmation` 在确认弹窗期间隐藏全局忙碌遮罩，修复书库安装包名弹窗被进度遮罩挡住无法操作。验证：Debug 编译、iOS 27.2 模拟器弹窗界面验证与 Release IPA 打包通过；真机深链安装待验收。IPA 7,391,281 字节，SHA-256 `d6b27af1345cac2663e6e0a2c22b4e4156dc386005a3713f8556412e86de0499` |
| 6.28.1-beta.242 | 242 | 2026-12-31 | `gtgo-side` 分支：修复软件源应用详情「安装」按钮左侧图标在深色模式下与按钮底色混淆不可辨认：改为显式白色 `arrow.down.circle` + 文字、`Theme.accentFill` 填充，下载中进度指示白色。验证：Debug 编译与 Release IPA 打包通过。IPA 7,385,584 字节，SHA-256 `ed28e004dad6314f8f4dba1aade1ec107e14b7c1ed8a962a08a642348398459a` |
| 6.28.0-beta.241 | 241 | 2026-12-31 | `gtgo-side` 分支：新增 `gtgo://install?url=<IPA 直链>`（别名 `installipa`，支持 `url`/`link`/`ipa` 参数）安装深链：切到侧载页并复用 `SideloadManager.importIPAFromLink` 下载、解析、入库与自动安装调度，参数为空仅打开侧载页。Dock 应用图标重复点击可在显示与最小化窗口间切换（保留其他窗口）。验证：Debug 编译、iOS 27.2 模拟器启动与 Release IPA 打包通过；真机待验收。IPA 7,383,613 字节，SHA-256 `0455c606ff4138f2115b1d458a2a3bea6ffb949d4e619d0d615626aeb9f5e8d4` |
| 6.27.1-beta.240 | 240 | 2026-12-31 | `gtgo-side` 分支：关闭子应用改为向窗口中心缩小淡出；Dock 无子应用时按贴边方向以边缘为锚点缩小淡出并处理动画取消。自动续签改为应用存活期间每小时整点探测：设定时间要求满足、当天无成功续期日志、Apple ID 网络可达、本机回环通道可用时后台静默续期，隐藏忙碌遮罩/状态提示且不弹本地通知，仅写入续签日志；当天完成过一次续期（手动或自动）后不再探测，任一条件不满足跳过本次；`BGAppRefreshTask` 兜底调度对齐整点并复用同一探测。验证：Debug 编译、模拟器启动与 Release IPA 打包通过；真机自动续期与动画待验收。IPA 7,382,143 字节，SHA-256 `502915c12e192edf31ecb3ca560041bb279dc2dabbbff6e18226f7075fce4b5d` |
| 6.27.0-beta.239 | 239 | 2026-12-28 | `gtgo-side` 分支：新增 `gtgo://appsettings`（宿主精准打开系统权限页）与 `gtgo://settings`（应用内设置页，`panel=permissions` 直接弹权限抽屉）；子应用窗口增加 Dock 锚点缩放动画（切换、展开、最小化、关闭）；设置页设备配对与色彩模式并入功能分组快捷菜单下方。验证：Debug 编译通过；真机深链与动画待验收。IPA 7,379,493 字节，SHA-256 `51b3dcec1e0d0d34ec420c0a0166b9e761c3ccb92796c7c7515d6f7b93b88041` |
| 6.26.9-beta.238 | 238 | 2026-12-28 | `gtgo-side` 分支：真机应用扫描统计容器体积修复残留数据占用未知；本机应用缓存清理改用 DeviceStorageService.scanCaches，与存储空间统一覆盖应用/扩展/残留容器并跳过 GT Go。验证：Debug 编译通过；真机残留大小与缓存一致性待验收。IPA 7,372,596 字节，SHA-256 `64934a40d16b11184821bfe8d0ba917a9a3fe7a75754770ef0382e6bd309ed9d` |
| 6.26.8-beta.237 | 237 | 2026-12-28 | `gtgo-side` 分支：残留数据扫描改为直接枚举 Data/Application 容器目录并复用 resolveMetadata/metadataCandidates；应用列表缓存版本升至 6，修复 6.26.7 缓存清空后残留数据消失。验证：Debug 编译通过；真机残留数据与名称待验收。IPA 7,371,200 字节，SHA-256 `68ac2767103469f91db902aca3a693b8b08fc4cff513318544d41265b05b0c39` |
| 6.26.7-beta.236 | 236 | 2026-12-28 | `gtgo-side` 分支：修复 AppContainerIndex 名称负缓存与错误提前返回，残留扫描完整遍历 iTunesMetadata 候选路径，本机应用缓存版本升至 5 并在过期时自动重扫，修复残留数据名称显示 Bundle ID。验证：Debug 编译通过；真机残留名称显示待验收。IPA 7,372,742 字节，SHA-256 `a29c21b812adcf3cee585dca03edeac4f561a5288697ec5de8038c1cf2708a67` |
| 6.26.6-beta.235 | 235 | 2026-12-28 | `gtgo-side` 分支：内嵌用本机 shortcuts sign 生成的单个 HotspotToggle.shortcut（切换个人热点），位置设置新增「自动热点」添加快捷指令与开关；BlinkModel 在传送时检测无回环通道自动开启热点，点击恢复位置后关闭热点。验证：Debug 编译与资源打包通过；真机导入/切换/自动触发待验收。IPA 7,372,640 字节，SHA-256 `e0e78b871f0bd94a1755119b9c2ad25076593f9a703c60919003e0d9d70c2323` |
| 6.26.5-beta.234 | 234 | 2026-12-28 | `gtgo-side` 分支：软件更新 `UpdateInstallingOverlay` 展示期间抑制 `GlobalBusyOverlay` 其他来源遮罩，修复更新页面「准备续签…」双层加载窗重叠。验证：Debug 编译通过；真机更新遮罩待验收。IPA 7,355,367 字节，SHA-256 `90e90d2d8a922aabafc285b2c0e2e9b5272df4d44473fc3e3077211bb80aa366` |
| 6.26.4-beta.233 | 233 | 2026-12-28 | `gtgo-side` 分支：残留数据扫描复用 AppContainerIndex.resolveMetadata 与完整 iTunesMetadata 候选路径解析应用名称/版本/归属，修复本机应用残留名称全部显示 Bundle ID。验证：Debug 编译通过；真机残留名称显示待验收。IPA 7,355,167 字节，SHA-256 `cc27083c3c3ad27bed9529071ec70ebe69864638a8b7415ca3bc9698b17f6eba` |
| 6.26.3-beta.232 | 232 | 2026-12-28 | `gtgo-side` 分支：`AppIconStore` 启动同步预热磁盘图标缓存；`SideloadManager` 侧载主页预加载本地独立应用图标并持久化写入 AppIconStore，自定义/还原时清理旧缓存，减少每次进入列表的图标加载等待。验证：Debug 编译通过；真机二次进入缓存命中待验收。IPA 7,352,732 字节，SHA-256 `d4fcfe55e7c8d618c2b36ddfc509391a2e30c88d2ebf9a8b65a5a04d8b0eed7f` |
| 6.26.2-beta.231 | 231 | 2026-12-28 | `gtgo-side` 分支：直接模式 `FileAccess.grantAccess` 跳过 hotd0g，外部模型以真实目录读取探测直接可读性；共享文件/外部应用包浏览器挂载与主文件区一致的图片交互预览、Quick Look、资料/分享/弹窗与忙碌遮罩。验证：Debug 编译与回归测试通过；真机共享文件读取速度与预览待验收。IPA 7,350,489 字节，SHA-256 `d4ddba468215a412214d00983f7ce20ab8b8b3017f8ef36e60887f11e3c518ae` |
| 6.26.1-beta.230 | 230 | 2026-12-28 | `gtgo-side` 分支：侧载主页子应用菜单补齐修改名称/图标/包名入口并加忙碌遮罩与结果提示；应用组名称解析补充 Apple 分组映射、bundle 路径/名称直接解析与可读回退；扩展数据容器关联父应用 Bundle ID 以显示父应用图标。验证：Debug 编译与回归测试通过；真机应用组名称、扩展图标与子应用菜单待验收。IPA 7,344,488 字节，SHA-256 `98f73e28fa97d4013d73915fc3c65b950be597e68c7e0c1afa2987ae769e47c4` |
| 6.26.0-beta.229 | 229 | 2026-12-28 | `gtgo-side` 分支：独立应用支持修改名称与图标，修改前自动完整备份原应用包到 Documents/GTGoAppBackups/OriginalApps，同 Bundle ID 重签覆盖安装并保留数据；自定义状态持久保存并在续签/重签/重装时自动保持；支持还原默认名称与图标（使用备份原始键恢复）。新增 IconPhotoPickerPresenter 复用相册选图；自定义图标优先显示。验证：Debug 编译与回归测试通过；真机独立应用自定义、备份还原与续签保持待验收。IPA 7,328,764 字节，SHA-256 `11d4db5512d237b9ece3a0b558b90cf24dad6c414c543e1eacb0aeafadf186d8` |
| 6.25.0-beta.228 | 228 | 2026-12-28 | `gtgo-side` 分支：首页「广铁通搜索」改名「附件搜索」移入广铁通 2.0 分组；浏览文件移除「目录」标题与底部访问方式文案，顶部新增全盘搜索框（回车或搜索按钮确认，新增 `DeviceSearchView` 后台全盘搜索）；WQ 容器图标加入占位检测，App Store 第三方图标由 `AppIconStore` 异步缓存补全，应用组关联应用名称/图标、守护进程显示可读名称与分类图标；本机应用残留读取 iTunesMetadata 名称并在列表用 App Store 缓存补全名称图标，企业应用修复图标授权；共享文件「其他」加入 GTGoAppIcons、Application Support、Library/Caches、tmp 入口；浏览文件根目录后新增「自定义路径」入口；独立应用支持修改包名（新包名重签安装、迁移旧容器数据、卸载旧应用），子应用支持免重装改包名并保留数据容器；独立应用签名描述直接显示账号邮箱；子应用支持免重装修改名称与自定义图标（相册选图写入 160px PNG），子应用窗口失焦右侧操作按钮统一纯灰度。验证：Debug 编译与文件首页、共享文件、包名后缀 UI 回归通过；真机图标/名称、全盘搜索、包名修改待验收。IPA 7,281,512 字节，SHA-256 `5a793469f398d909451570164f2a041975a839009d791f4ff7e759583513f4f8` |
| 6.24.0-beta.227 | 227 | 2026-12-28 | `gtgo-side` 分支：移植最新 WQ Files 核心代码 `WQContainerLabels`（GPL-3.0-or-later）——container manager `container_query` 全量容器标识映射、容器 xattr identifier/identity、LSApplicationWorkspace 容器映射、LaunchServices 与 metadata 兜底；标准名称使用 `wq_display_name` + `LSApplicationProxy.localizedName`，修复 Bundle ID 占位名覆盖；应用容器列表异步加载 WQ Files 风格应用图标（UIKit 图标 API / iconDataForVariant / 应用包 PNG）；容器目录按需解析并跳过重复统计。另：子应用窗口 Dock 长按菜单按「切换到该应用/还原中心小窗/隐藏或显示标题栏/进入或退出画中画模式/进入或退出全屏模式/进入独占模式/最大化窗口/最小化窗口/关闭应用」排序并为操作项配标题栏图标；窗口切独占模式新增确认弹窗；标题改为胶囊玻璃按钮 + 右侧可旋转三角；BusyOverlay 改为全局顶层 UIWindow（与更新遮罩同为 alert+2）。验证：iOS 27.2 模拟器 XCUITest 浏览文件与本机应用列表回归通过；真机名称完整性、列表速度、窗口菜单/独占确认与遮罩层级待验收。IPA 7212080 字节，SHA-256 `e295de6b5aa8f4e5a5114e71baea2fc4a7b165f68a08a3570a0a9b658eb022c4` |
| 6.23.0-beta.226 | 226 | 2026-12-28 | `gtgo-side` 分支：① 浏览文件容器列表通过共享 `AppContainerIndex` 将应用数据/应用包等 UUID 目录映射为标准应用名与 Bundle ID，应用组显示分组 ID；复用已扫描应用名称与体积，跳过容器逐项目录统计；② 移除软件启动/侧载 Tab 自动全量扫描，打开本机应用入口或下拉刷新时才扫描并显示进度；图标异步加载并缓存，消除列表滑动时行内同步读盘/解码；精简每应用元数据/备份/递归大小读取，残留数据与文件容器索引共用扫描；③ 修复 DeviceFilesRootView 部分 SF Symbols 缺失导致的白板图标。验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testInstalledAppsSelectionControls` 通过并归档截图；真机容器命名、滚动性能与扫描耗时待验收。IPA 7199200 字节，SHA-256 `f4a38499342daa588f1df0aaf93f502499a364b5abe91b11bf3a33cc548bb097` |
| 6.22.1-beta.225 | 225 | 2026-12-27 | `gtgo-side` 分支：软件更新页自更新去重——移除卡片内重复进度行，按钮显示「安装中…」，详细阶段仅由全局遮罩展示；精简本机续签提示（准备续签/获取安装包/解析安装包/安装中、上传与安装进度、成功/失败消息）；全应用统一缩短设置页脚、侧滑/续签/配对/位置/存储/子应用/浏览器/人资/快捷指令/错误提示。验证：iOS 27.2 模拟器 XCUITest `testSideloadSettingsNewOptionsAndAccountOrder`、`testFileHomeTitlesAndDeviceFilesBrowser`、`testRenewalLogViewAndClear`、`testInstalledAppsSelectionControls` 通过并归档截图。IPA 7186926 字节，SHA-256 `dc733bce34e61913ea68a838aeb3d5d981644b4f9aac4909fb20bd0e524626c3` |
| 6.22.0-beta.224 | 224 | 2026-12-27 | `gtgo-side` 分支：① 「浏览文件」二级页将四个 WQ Files 容器入口、异步检测可访问的特殊系统目录（设备媒体/系统与用户数据/用户数据/应用与共享容器/应用包/系统数据/系统应用组/应用包与系统容器）合并到同一分组，整机根目录固定最后；不可访问目录不显示，页脚不再显示原始 hotd0g 错误日志；② 应用组目录列表增加 `wq_list`/`wq_hotdog_list_dir`/`wq_ls_group_folders`/`wq_ls_container_paths` 回退与 `FileEntry(limitedDirectoryURL:)`，修复应用组打不开；③ 本机应用排序菜单安装日期置第一；商店应用缺失 Apple ID/商店区域时不再显示「未知」，详情页仅在存在时显示；④ 性能优化：`AppIconStore` 磁盘缓存读取、网络查询与解码全部移出主线程并按批次发布，`InstalledAppsSheet` 仅对 App Store 应用请求图标，缓解长列表滚动卡顿。验证：iOS 27.2 模拟器 XCUITest `testFileHomeTitlesAndDeviceFilesBrowser`、`testInstalledAppsSortMenuStartsWithInstallDate`、`testInstalledAppsSelectionControls` 通过并归档新截图；真机应用组访问、特殊根目录检测与真实滚动性能待验收。IPA 7189326 字节，SHA-256 `f3d341c5254017aa13a92d5ce71edf6324fc5ae72227ad981220c60c4583ee93` |
