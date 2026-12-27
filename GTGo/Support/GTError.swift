import Foundation

enum GTError: LocalizedError {
    case noAccess
    case resourceMissing
    case chatFolderMissing
    case emptyChatFolder(String)
    case noProcessFile
    case noImage
    case fileMissing(String)
    case renameConflict(String)
    case invalidName
    case bookmarkFailed
    case copyIntoSelf

    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "尚未授权访问广铁通文件。"
        case .resourceMissing:
            return "未找到 Resource，请重选目录。"
        case .chatFolderMissing:
            return "未找到聊天文件夹。"
        case .emptyChatFolder(let name):
            return "“\(name)”无可分享文件。"
        case .noProcessFile:
            return "未找到流程附件。"
        case .noImage:
            return "应用数据中没有找到图片。"
        case .fileMissing(let name):
            return "“\(name)”已不存在。"
        case .renameConflict(let name):
            return "“\(name)”已存在。"
        case .invalidName:
            return "名称无效。"
        case .bookmarkFailed:
            return "授权保存失败，请重试。"
        case .copyIntoSelf:
            return "不能复制或移动到其内部。"
        }
    }
}
