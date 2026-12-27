import Foundation
import SideSign

enum SideloadStore {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func rootDirectory() throws -> URL {
        try LocalStore.directory("Sideload")
    }

    static func ipaDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("IPAs", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    static func certificateDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("Certificates", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    private static func accountsURL() throws -> URL {
        try rootDirectory().appendingPathComponent("accounts.json")
    }

    private static func libraryURL() throws -> URL {
        try rootDirectory().appendingPathComponent("library.json")
    }

    private static func sourcesURL() throws -> URL {
        try rootDirectory().appendingPathComponent("sources.json")
    }

    private static func installedAppsCacheURL() throws -> URL {
        try rootDirectory().appendingPathComponent("installed-apps-cache.json")
    }

    private static func renewalLogURL() throws -> URL {
        try rootDirectory().appendingPathComponent("renewal-log.json")
    }

    private static func sourceFilesDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("SourceFiles", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    static func loadAccounts() -> [SideloadAccount] {
        guard let url = try? accountsURL(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SideloadAccount].self, from: data)) ?? []
    }

    static func saveAccounts(_ accounts: [SideloadAccount]) throws {
        let data = try encoder.encode(accounts)
        try LocalStore.write(data, to: accountsURL())
    }

    static func loadLibrary() -> [SideloadedIPA] {
        guard let url = try? libraryURL(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SideloadedIPA].self, from: data)) ?? []
    }

    static func saveLibrary(_ library: [SideloadedIPA]) throws {
        let data = try encoder.encode(library)
        try LocalStore.write(data, to: libraryURL())
    }

    static func loadRenewalLogs() -> [SideloadRenewalLogEntry] {
        guard let url = try? renewalLogURL(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SideloadRenewalLogEntry].self, from: data)) ?? []
    }

    static func saveRenewalLogs(_ entries: [SideloadRenewalLogEntry]) {
        guard let url = try? renewalLogURL(), let data = try? encoder.encode(entries) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    static func loadSources() -> [SideloadSource] {
        guard let url = try? sourcesURL(), let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([SideloadSource].self, from: data)) ?? []
    }

    static func saveSources(_ sources: [SideloadSource]) throws {
        let data = try encoder.encode(sources)
        try LocalStore.write(data, to: sourcesURL())
    }

    private static let installedAppsCacheVersion = 4

    private static func refreshedProfilesDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("RefreshedProfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    private static func profileComponent(for bundleID: String) -> String {
        let cleaned = bundleID.replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    static func saveRefreshedProfile(_ data: Data, for bundleID: String) {
        guard let dir = try? refreshedProfilesDirectory() else { return }
        let url = dir.appendingPathComponent("\(profileComponent(for: bundleID)).mobileprovision")
        try? data.write(to: url, options: .atomic)
    }

    static func refreshedProfileURL(for bundleID: String) -> URL? {
        guard let dir = try? refreshedProfilesDirectory() else { return nil }
        let url = dir.appendingPathComponent("\(profileComponent(for: bundleID)).mobileprovision")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func loadManagedSideloadAppsCache() -> [InstalledDeviceApp]? {
        guard let url = try? rootDirectory().appendingPathComponent("managed-sideload-cache.json"),
              let data = try? Data(contentsOf: url),
              let apps = try? decoder.decode([InstalledDeviceApp].self, from: data) else { return nil }
        return apps
    }

    static func saveManagedSideloadAppsCache(_ apps: [InstalledDeviceApp]) {
        guard let url = try? rootDirectory().appendingPathComponent("managed-sideload-cache.json"),
              let data = try? encoder.encode(apps) else { return }
        try? LocalStore.write(data, to: url)
    }

    static func loadInstalledAppsCache() -> (apps: [InstalledDeviceApp], generatedAt: Date)? {
        guard let url = try? installedAppsCacheURL(),
              let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(InstalledAppsCacheFile.self, from: data),
              let version = snapshot.version, version == 3 || version == installedAppsCacheVersion else { return nil }
        return (snapshot.apps, snapshot.generatedAt)
    }

    static func saveInstalledAppsCache(_ apps: [InstalledDeviceApp], generatedAt: Date = Date()) throws {
        let data = try encoder.encode(InstalledAppsCacheFile(apps: apps,
                                                             generatedAt: generatedAt,
                                                             version: installedAppsCacheVersion))
        try LocalStore.write(data, to: installedAppsCacheURL())
    }

    static func saveSourceFile(_ data: Data) throws -> String {
        let fileName = "\(UUID().uuidString).json"
        let url = try sourceFilesDirectory().appendingPathComponent(fileName)
        try LocalStore.write(data, to: url)
        return fileName
    }

    static func loadSourceFile(_ fileName: String) -> Data? {
        guard !fileName.isEmpty,
              let dir = try? sourceFilesDirectory() else { return nil }
        let url = dir.appendingPathComponent((fileName as NSString).lastPathComponent)
        return try? Data(contentsOf: url)
    }

    static func deleteSourceFile(_ fileName: String?) {
        guard let fileName, !fileName.isEmpty,
              let dir = try? sourceFilesDirectory() else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent((fileName as NSString).lastPathComponent))
    }

    static func ipaURL(for item: SideloadedIPA) throws -> URL {
        try ipaDirectory().appendingPathComponent(item.fileName)
    }

    static func importIPA(from source: URL, info: SideloadIPAInfo) throws -> SideloadedIPA {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let fileName = "\(id.uuidString).ipa"
        let destination = try ipaDirectory().appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                               ofItemAtPath: destination.path)
        return SideloadedIPA(
            id: id,
            name: info.name,
            bundleIdentifier: info.bundleIdentifier,
            version: info.version,
            fileName: fileName,
            extensionBundleIdentifiers: info.extensionBundleIdentifiers,
            importedAt: Date(),
            accountID: nil,
            expirationDate: nil,
            lastRenewedAt: nil,
            lastError: nil,
            certificateSerial: nil,
            profileName: nil
        )
    }

    static func deleteIPAFile(_ item: SideloadedIPA) {
        if let url = try? ipaURL(for: item) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - 已签应用副本缓存（续签无需原始 IPA）

    static func appBackupsDirectory() throws -> URL {
        let url = try rootDirectory().appendingPathComponent("AppBackups", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete,
                                                             .posixPermissions: 0o700])
        return url
    }

    private static func backupComponent(for bundleID: String) -> String {
        let cleaned = bundleID.replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    /// 返回本地缓存的已签 .app 副本；存在且 Info.plist 可读时可用于直接续签。
    /// 列出本地已签副本对应的 Bundle ID，供快速定向刷新侧载应用元数据。
    static func appBackupBundleIDs() -> [String] {
        guard let dir = try? appBackupsDirectory(),
              let children = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return children.compactMap { child in
            let app = child.appendingPathComponent("App.app/Info.plist")
            return FileManager.default.fileExists(atPath: app.path) ? child.lastPathComponent : nil
        }
    }

    static func appBackupURL(for bundleID: String) -> URL? {
        guard let dir = try? appBackupsDirectory() else { return nil }
        let direct = dir.appendingPathComponent(backupComponent(for: bundleID), isDirectory: true)
            .appendingPathComponent("App.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: direct.appendingPathComponent("Info.plist").path) {
            return direct
        }
        // 大小写不一致的旧副本目录按不区分大小写匹配。
        guard let children = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                         includingPropertiesForKeys: nil) else { return nil }
        let target = backupComponent(for: bundleID).lowercased()
        for child in children where child.lastPathComponent.lowercased() == target {
            let app = child.appendingPathComponent("App.app", isDirectory: true)
            if FileManager.default.fileExists(atPath: app.appendingPathComponent("Info.plist").path) {
                return app
            }
        }
        return nil
    }

    /// 安装/续签完成后保存一份已签应用包，供后续直接重签续签（与 SideStore Apps 缓存一致）。
    @discardableResult
    static func saveAppBackup(from appURL: URL, bundleID: String) -> URL? {
        let fm = FileManager.default
        do {
            let dir = try appBackupsDirectory().appendingPathComponent(backupComponent(for: bundleID), isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete,
                                                .posixPermissions: 0o700])
            let destination = dir.appendingPathComponent("App.app", isDirectory: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: appURL, to: destination)
            try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
            return destination
        } catch {
            return nil
        }
    }

    static func saveCertificate(_ data: Data, accountID: UUID) throws -> String {
        let fileName = "\(accountID.uuidString).p12"
        let url = try certificateDirectory().appendingPathComponent(fileName)
        try LocalStore.write(data, to: url)
        return fileName
    }

    /// 导入外部 P12 证书，保存在本机证书目录；重新登录时按远程证书序列号复用。
    static func importCertificate(_ data: Data) throws -> String {
        let fileName = "imported-\(UUID().uuidString).p12"
        let url = try certificateDirectory().appendingPathComponent(fileName)
        try LocalStore.write(data, to: url)
        return fileName
    }

    static func loadCertificate(_ fileName: String) -> Data? {
        guard let dir = try? certificateDirectory() else { return nil }
        return try? Data(contentsOf: dir.appendingPathComponent(fileName))
    }

    static func deleteCertificate(fileName: String) throws {
        let dir = try certificateDirectory().standardizedFileURL
        let url = dir.appendingPathComponent(fileName).standardizedFileURL
        guard url.deletingLastPathComponent() == dir else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.removeItem(at: url)
    }

    /// 读取本机保存的证书（账号证书与导入的 P12）供设置页展示。
    static func loadCertificateInfos() -> [SideloadCertificateInfo] {
        guard let dir = try? certificateDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let infos = files.compactMap { url -> SideloadCertificateInfo? in
            guard url.pathExtension.lowercased() == "p12",
                  let data = try? Data(contentsOf: url),
                  let keyStore = try? KeyStore(p12Data: data) else { return nil }
            let cert = keyStore.certificate
            return SideloadCertificateInfo(
                id: url.lastPathComponent,
                fileName: url.lastPathComponent,
                commonName: cert.commonName?.isEmpty == false ? cert.commonName! : "未命名证书",
                teamIdentifier: cert.organizationalUnit ?? "-",
                serialNumber: cert.serialNumberHex,
                expiryDate: cert.notAfter,
                isImported: url.lastPathComponent.hasPrefix("imported-")
            )
        }
        // 同一证书（相同序列号）可能在账号证书与导入 P12 中各存一份，按序列号去重并优先保留账号证书。
        let preferred = infos.sorted { lhs, rhs in
            if lhs.isImported != rhs.isImported { return !lhs.isImported }
            return (lhs.expiryDate ?? .distantPast) > (rhs.expiryDate ?? .distantPast)
        }
        var result: [SideloadCertificateInfo] = []
        var indexBySerial: [String: Int] = [:]
        for info in preferred {
            let key = info.serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if key.isEmpty || key == "-" {
                result.append(info)
                continue
            }
            if let index = indexBySerial[key] {
                if result[index].isImported && !info.isImported {
                    result[index] = info
                }
                continue
            }
            indexBySerial[key] = result.count
            result.append(info)
        }
        return result.sorted { lhs, rhs in
            if lhs.isImported != rhs.isImported { return !lhs.isImported }
            return (lhs.expiryDate ?? .distantPast) > (rhs.expiryDate ?? .distantPast)
        }
    }

    /// 删除与 keptSerial 相同序列号的多余证书文件（保留 keepFileName 与 accounts 引用中的文件）。
    static func removeDuplicateCertificates(keepingSerial serial: String,
                                            keepFileName: String,
                                            protectedFileNames: Set<String>) {
        guard !serial.isEmpty, let dir = try? certificateDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files where url.pathExtension.lowercased() == "p12" {
            let name = url.lastPathComponent
            if name == keepFileName || protectedFileNames.contains(name) { continue }
            guard let data = try? Data(contentsOf: url),
                  let keyStore = try? KeyStore(p12Data: data),
                  keyStore.certificate.serialNumberHex.caseInsensitiveCompare(serial) == .orderedSame else {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 扫描已保存的证书私钥，用于退出后重新登录时优先复用现有远程证书。
    static func localCertificateCandidates() -> [KeyStore] {
        guard let dir = try? certificateDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.compactMap { url -> KeyStore? in
            guard url.pathExtension.lowercased() == "p12",
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? KeyStore(p12Data: data)
        }
    }

    static func deleteCertificate(_ fileName: String) {
        guard let dir = try? certificateDirectory() else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(fileName))
    }
}


private struct InstalledAppsCacheFile: Codable {
    let apps: [InstalledDeviceApp]
    let generatedAt: Date
    let version: Int?
}
