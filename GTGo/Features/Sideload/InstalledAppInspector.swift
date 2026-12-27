import SwiftUI
import UIKit

struct InstalledAppProfileDetails {
    let name: String
    let uuid: String?
    let teamName: String?
    let teamID: String?
    let applicationIdentifier: String?
    let creationDate: Date?
    let expirationDate: Date?
    let platforms: [String]
    let provisionsAllDevices: Bool
    let provisionedDevices: [String]
    let getTaskAllow: Bool
    let rawPlist: [String: Any]
}

struct InstalledAppExtensionInfo: Identifiable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let version: String
    let build: String
    let executable: String?
    let infoPlist: [String: Any]?
}

struct InstalledAppInspection {
    let infoPlist: [String: Any]?
    let profile: InstalledAppProfileDetails?
    let extensions: [InstalledAppExtensionInfo]
}

enum InstalledAppInspector {
    static func inspect(bundleAt bundleURL: URL) -> InstalledAppInspection {
        InstalledAppInspection(infoPlist: infoPlist(inBundleAt: bundleURL),
                               profile: profile(inBundleAt: bundleURL),
                               extensions: extensions(inBundleAt: bundleURL))
    }

    static func infoPlist(inBundleAt bundleURL: URL) -> [String: Any]? {
        let url = bundleURL.appendingPathComponent("Info.plist")
        guard let data = readData(at: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return plist
    }

    static func profile(inBundleAt bundleURL: URL) -> InstalledAppProfileDetails? {
        let url = bundleURL.appendingPathComponent("embedded.mobileprovision")
        guard let data = readData(at: url), let plist = embeddedPlist(from: data) else { return nil }
        let entitlements = plist["Entitlements"] as? [String: Any]
        let teams = plist["TeamIdentifier"] as? [String]
        let name = (plist["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let uuid = (plist["UUID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let teamID = teams?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let teamName = (plist["TeamName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appID = (entitlements?["application-identifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return InstalledAppProfileDetails(
            name: (name?.isEmpty == false) ? name! : "iOS Team Provisioning Profile",
            uuid: (uuid?.isEmpty == false) ? uuid : nil,
            teamName: (teamName?.isEmpty == false) ? teamName : nil,
            teamID: (teamID?.isEmpty == false) ? teamID : nil,
            applicationIdentifier: (appID?.isEmpty == false) ? appID : nil,
            creationDate: plist["CreationDate"] as? Date,
            expirationDate: plist["ExpirationDate"] as? Date,
            platforms: plist["Platform"] as? [String] ?? [],
            provisionsAllDevices: plist["ProvisionsAllDevices"] as? Bool ?? false,
            provisionedDevices: plist["ProvisionedDevices"] as? [String] ?? [],
            getTaskAllow: entitlements?["get-task-allow"] as? Bool ?? false,
            rawPlist: plist
        )
    }

    static func extensions(inBundleAt bundleURL: URL) -> [InstalledAppExtensionInfo] {
        let sandbox = SandboxEscape.shared()
        let plugins = bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        _ = sandbox.grantAccess(plugins.path)
        guard let children = try? FileManager.default.contentsOfDirectory(at: plugins,
                                                                         includingPropertiesForKeys: nil,
                                                                         options: [.skipsHiddenFiles]) else {
            return []
        }
        var result: [InstalledAppExtensionInfo] = []
        for child in children where child.pathExtension.lowercased() == "appex" {
            _ = sandbox.grantAccess(child.path)
            guard let plist = infoPlist(inBundleAt: child) else { continue }
            let bundleID = (plist["CFBundleIdentifier"] as? String) ?? child.deletingPathExtension().lastPathComponent
            let name = (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String)
                ?? child.deletingPathExtension().lastPathComponent
            let version = (plist["CFBundleShortVersionString"] as? String) ?? ""
            let build = (plist["CFBundleVersion"] as? String) ?? ""
            let executable = plist["CFBundleExecutable"] as? String
            result.append(InstalledAppExtensionInfo(id: bundleID,
                                                    name: name,
                                                    bundleIdentifier: bundleID,
                                                    version: version,
                                                    build: build,
                                                    executable: executable,
                                                    infoPlist: plist))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func summaryValue(_ value: Any?, maxLength: Int = 240) -> String {
        guard let value else { return "—" }
        let text: String
        if let string = value as? String {
            text = string
        } else if let bool = value as? Bool {
            text = bool ? "true" : "false"
        } else if let number = value as? NSNumber {
            text = number.stringValue
        } else if let date = value as? Date {
            text = formattedDate(date)
        } else if let array = value as? [Any] {
            let items = array.map { summaryValue($0, maxLength: 80) }
            text = "[\(items.joined(separator: ", "))]"
        } else if let dict = value as? [String: Any] {
            let keys = dict.keys.sorted()
            let pairs = keys.prefix(6).map { "\($0): \(summaryValue(dict[$0], maxLength: 60))" }
            text = "{\(pairs.joined(separator: ", "))\(keys.count > 6 ? ", …" : "")}"
        } else {
            text = String(describing: value)
        }
        if text.count <= maxLength { return text }
        return String(text.prefix(maxLength)) + "…"
    }

    static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func readData(at url: URL) -> Data? {
        if let data = try? Data(contentsOf: url) { return data }
        let sandbox = SandboxEscape.shared()
        _ = sandbox.grantAccess(url.path)
        _ = sandbox.grantAccess(url.deletingLastPathComponent().path)
        return try? Data(contentsOf: url)
    }

    private static func embeddedPlist(from data: Data) -> [String: Any]? {
        guard let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8), options: .backwards,
                                      in: xmlStart.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
        return (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any]
    }
}

struct InstalledAppProfileDetailView: View {
    let appName: String
    let details: InstalledAppProfileDetails

    var body: some View {
        List {
            Section {
                CompatLabeledContent("名称", value: details.name)
                if let uuid = details.uuid {
                    CompatLabeledContent("UUID", value: uuid)
                }
                if let teamName = details.teamName {
                    CompatLabeledContent("团队名称", value: teamName)
                }
                if let teamID = details.teamID {
                    CompatLabeledContent("团队 ID", value: teamID)
                }
                if let appID = details.applicationIdentifier {
                    CompatLabeledContent("Application ID", value: appID)
                }
                if let created = details.creationDate {
                    CompatLabeledContent("创建时间", value: InstalledAppInspector.formattedDate(created))
                }
                if let expiry = details.expirationDate {
                    CompatLabeledContent("到期时间", value: InstalledAppInspector.formattedDate(expiry))
                }
            } header: {
                Text("Provisioning Profile（已重签）")
            }

            Section {
                CompatLabeledContent("平台", value: details.platforms.isEmpty ? "—" : details.platforms.joined(separator: ", "))
                CompatLabeledContent("允许所有设备", value: details.provisionsAllDevices ? "是" : "否")
                CompatLabeledContent("已登记设备数", value: "\(details.provisionedDevices.count)")
                CompatLabeledContent("允许调试（get-task-allow）", value: details.getTaskAllow ? "是" : "否")
            }

            Section {
                NavigationLink("查看描述文件完整字段") {
                    InstalledAppPlistView(title: "描述文件", plist: details.rawPlist)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("描述文件")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InstalledAppProfileSheet: View {
    let manager: SideloadManager
    let app: InstalledDeviceApp
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatNavigationStack {
            Group {
                if let bundleURL = manager.installedAppBundleURL(for: app),
                   let details = InstalledAppInspector.profile(inBundleAt: bundleURL) {
                    InstalledAppProfileDetailView(appName: app.name, details: details)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.badge.questionmark")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("未读取到该应用的描述文件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(28)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .compatSheetDetentsMediumLarge()
        .compatSheetDragIndicator()
    }
}

struct InstalledAppPlistView: View {
    let title: String
    let plist: [String: Any]

    var body: some View {
        List {
            Section {
                Text("\(plist.count) 个键")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(plist.keys.sorted(), id: \.self) { key in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(key)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                        Text(InstalledAppInspector.summaryValue(plist[key], maxLength: 800))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 1)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InstalledAppExtensionDetailView: View {
    let ext: InstalledAppExtensionInfo

    var body: some View {
        List {
            Section {
                CompatLabeledContent("名称", value: ext.name)
                CompatLabeledContent("Bundle ID", value: ext.bundleIdentifier)
                CompatLabeledContent("版本", value: ext.version.isEmpty ? "—" : (ext.build.isEmpty ? ext.version : "\(ext.version) (\(ext.build))"))
                if let executable = ext.executable, !executable.isEmpty {
                    CompatLabeledContent("可执行文件", value: executable)
                }
            }
            if let plist = ext.infoPlist {
                Section {
                    NavigationLink("查看扩展 Info.plist（\(plist.count) 个键）") {
                        InstalledAppPlistView(title: "\(ext.name) Info.plist", plist: plist)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("App Extension")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct InstalledAppBundleBrowserView: View {
    let bundleURL: URL
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var model: AppModel?
    @State private var path: [Route] = []

    var body: some View {
        Group {
            if let model, let root = model.baseURL {
                CompatRouteNavigationStack(path: $path) {
                    BrowserView(url: root, onOpenRoute: { path.append($0) })
                        .environmentObject(model)
                        .environmentObject(AppRouter.shared)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                } destination: { route in
                    ExternalBrowserRouteDestination(route: route, model: model, path: $path)
                }
            } else {
                ProgressView("正在读取应用包…")
            }
        }
        .task(id: bundleURL.path) {
            if model == nil {
                model = AppModel(externalContainerURL: bundleURL, title: title)
            }
        }
    }
}

struct InstalledAppBundleSheet: View {
    let manager: SideloadManager
    let app: InstalledDeviceApp
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let bundleURL = manager.installedAppBundleURL(for: app) {
                InstalledAppBundleBrowserView(bundleURL: bundleURL, title: app.name)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("未找到可访问的应用包")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(28)
            }
        }
    }
}
