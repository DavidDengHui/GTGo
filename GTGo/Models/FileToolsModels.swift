import Foundation

struct DiskUsageSlice: Identifiable, Sendable {
    let name: String
    let url: URL
    let bytes: Int64
    let isDirectory: Bool

    var id: String { url.path }
}

enum InspectorKind: String, CaseIterable, Identifiable, Sendable {
    case text
    case plist
    case sqlite
    case hex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "文本"
        case .plist: return "Plist"
        case .sqlite: return "SQLite"
        case .hex: return "十六进制"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.plaintext"
        case .plist: return "list.bullet.rectangle"
        case .sqlite: return "cylinder.split.1x2"
        case .hex: return "number"
        }
    }

    static func detect(_ entry: FileEntry) -> InspectorKind {
        let ext = entry.pathExtension.lowercased()
        if ["plist", "strings", "entitlements", "mobileprovision"].contains(ext) { return .plist }
        if ["sqlite", "sqlite3", "db", "db3"].contains(ext) || entry.name.lowercased().hasSuffix(".sqlite") { return .sqlite }
        if ["txt", "md", "json", "xml", "yaml", "yml", "ini", "conf", "cfg", "log", "csv", "tsv",
            "swift", "m", "mm", "h", "c", "cpp", "js", "ts", "html", "htm", "css", "plist.txt"].contains(ext) {
            return .text
        }
        return .hex
    }
}
