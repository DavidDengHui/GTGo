import Foundation
import UIKit

/// 广铁通 2.0 深链全量目录与打开工具。
/// 形态来自其小组件实现：`<scheme>://WidgetExtension?<web路径>`；
/// scheme 优先 com.weaver.emobile10，回退 emobile10。
enum EmobileDeepLinks {
    struct Item: Identifiable {
        let name: String
        let path: String
        var id: String { path }
    }

    static let items: [Item] = [
        .init(name: "考勤打卡", path: "/mobile/attend"),
        .init(name: "考勤范围", path: "/mobile/attend/kqScope"),
        .init(name: "工作台", path: "/mobile/uk/application"),
        .init(name: "我的", path: "/mobile/uk/me"),
        .init(name: "通讯录", path: "/mobile/hrm/addressBook/main"),
        .init(name: "个人资料", path: "/mobile/hrm/profile/"),
        .init(name: "组织成员", path: "/mobile/hrm/orgMember/"),
        .init(name: "员工组成员", path: "/mobile/hrm/employeeGroupMember/"),
        .init(name: "加好友申请", path: "/mobile/hrm/addFriendRequest/"),
        .init(name: "加外部好友申请", path: "/mobile/hrm/addExternalFriendRequest/"),
        .init(name: "名片扫描", path: "/mobile/hrm/nameCardScan"),
        .init(name: "名片扫描结果", path: "/mobile/hrm/nameCardScan/"),
        .init(name: "创建团队", path: "/mobile/uk/createteam"),
        .init(name: "应用授权详情", path: "/mobile/uk/appAuthDetail"),
        .init(name: "门户视图", path: "/mobile/ebdpage/view/"),
        .init(name: "文档协同消息", path: "/mobile/doc/coordinatemsg/"),
        .init(name: "待办（inc）", path: "/mobile/inc"),
        .init(name: "我的待办消息", path: "/mobile/my/wait/msg/"),
        .init(name: "我的关注消息", path: "/mobile/my/follow/msg/"),
        .init(name: "稍后处理", path: "/mobile/em/handleLater"),
        .init(name: "稍后处理设置", path: "/mobile/em/handleLaterSetting"),
        .init(name: "创建 DING", path: "/mobile/em/createDing"),
        .init(name: "DING 列表", path: "/mobile/em/dingList"),
        .init(name: "DING 详情", path: "/mobile/em/dingDetail"),
        .init(name: "群发消息", path: "/mobile/em/bulkMessage"),
        .init(name: "群发草稿", path: "/mobile/em/bulkMessageDraft"),
        .init(name: "群发接收信息", path: "/mobile/em/bulkMessageReceiverInfo"),
        .init(name: "群公告", path: "/mobile/em/groupNotice"),
        .init(name: "群公告编辑", path: "/mobile/em/groupNoticeEdit"),
        .init(name: "群机器人", path: "/mobile/em/groupRobots"),
        .init(name: "群类型", path: "/mobile/em/groupType"),
        .init(name: "群标签", path: "/mobile/em/grouptag"),
        .init(name: "选择群标签", path: "/mobile/em/selectGroupTag"),
        .init(name: "群身份", path: "/mobile/em/groupIdentity"),
        .init(name: "选择人员", path: "/mobile/em/selectPerson"),
        .init(name: "选择关注", path: "/mobile/em/selectFollow"),
        .init(name: "聊天限制列表", path: "/mobile/em/chatLimitList"),
        .init(name: "聊天限制规则", path: "/mobile/em/chatLimitRule"),
        .init(name: "焚毁消息规则", path: "/mobile/em/burnMsgRule"),
        .init(name: "常用语", path: "/mobile/em/commonphrase"),
        .init(name: "动态规则", path: "/mobile/em/dynamicRule"),
        .init(name: "特别关注语", path: "/mobile/em/attentionText"),
        .init(name: "机器人名片", path: "/mobile/em/robotCard"),
        .init(name: "机器人事件", path: "/mobile/em/robotEvents"),
        .init(name: "实例组件", path: "/mobile/em/instComponent"),
        .init(name: "关系", path: "/mobile/em/relation"),
        .init(name: "接龙创建", path: "/mobile/em/solitaireCreate"),
        .init(name: "接龙编辑", path: "/mobile/em/solitaireEdit"),
        .init(name: "访问元素", path: "/mobile/em/visitElement"),
        .init(name: "水印设置", path: "/mobile/em/watermark"),
        .init(name: "插件检查", path: "/mobile/em/CheckPlugin"),
        .init(name: "数据安全设置", path: "/mobile/datasecurity/securitySetting"),
        .init(name: "视频会议详情", path: "/mobile/meeting/myVideoMeeting/index/detail/"),
        .init(name: "会议强提醒", path: "/mobile/meeting/strongRemind"),
        .init(name: "聊天投诉", path: "/mobile/profile/complaint/chat"),
        .init(name: "投诉", path: "/mobile/profile/complaint/normal"),
        .init(name: "外部账号绑定", path: "/mobile/profile/external/bindAccount"),
        .init(name: "实名认证成功", path: "/mobile/profile/realNameSuccess"),
        .init(name: "签名管理", path: "/mobile/signaturemanage"),
        .init(name: "地区管理", path: "/mobile/i18n/muserregionmanage"),
    ]

    static func item(for path: String) -> Item? {
        items.first { $0.path == path }
    }

    /// 打开指定 Web 路径（后台静默唤起广铁通）。
    @discardableResult
    static func open(path: String) -> Bool {
        for scheme in ["com.weaver.emobile10", "emobile10"] {
            guard let url = URL(string: scheme + "://WidgetExtension?" + path) else { continue }
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return true
            }
        }
        return false
    }

    static func openApp() -> Bool {
        guard let url = URL(string: "emobile10://"), UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url)
        return true
    }

    static func openShortcut(name: String) -> Bool {
        var comps = URLComponents()
        comps.scheme = "shortcuts"
        comps.host = "run-shortcut"
        comps.queryItems = [URLQueryItem(name: "name", value: name)]
        guard let url = comps.url, UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url)
        return true
    }

    /// 按设置（punch.mode / punch.path / punch.shortcutName）执行跳转；
    /// 供人资页右上角按钮与「快捷人资」快捷操作共用。
    @discardableResult
    static func openSaved() -> Bool {
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: "punch.mode") ?? "deeplink"
        switch mode {
        case "deeplink":
            let saved = defaults.string(forKey: "punch.path")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = (saved?.isEmpty ?? true) ? "/mobile/uk/application" : saved!
            if open(path: path.hasPrefix("/") ? path : "/" + path) { return true }
        case "shortcut":
            let name = defaults.string(forKey: "punch.shortcutName") ?? "广铁通快捷指令"
            if openShortcut(name: name) { return true }
        case "fieldwork":
            Task { @MainActor in AppRouter.shared.enqueue(.openFieldwork) }
            return true
        default:
            if let page = HCMPage.fromQuickMode(mode) {
                Task { @MainActor in AppRouter.shared.enqueue(.openHCMPage(page)) }
                return true
            }
        }
        return openApp()
    }
}
