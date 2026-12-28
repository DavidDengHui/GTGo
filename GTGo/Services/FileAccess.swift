import Foundation

/// Wraps a sandbox-escaped path to the Guangtie 2.0 data container.
/// Access is obtained via hotd0g.
final class FileAccess: @unchecked Sendable {
    let containerURL: URL
    let resourceURL: URL
    let documentsURL: URL
    let mode: GuangtieAccessMode

    init(containerURL: URL, mode: GuangtieAccessMode) {
        self.containerURL = containerURL
        self.mode = mode
        documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)
        resourceURL = documentsURL.appendingPathComponent("Resource", isDirectory: true)
    }

    /// Ensure the container is accessible for subsequent FileManager operations.
    @discardableResult
    func ensureAccess() -> Bool {
        if mode == .direct {
            return FileManager.default.fileExists(atPath: containerURL.path)
        }
        return SandboxEscape.shared().grantAccess(containerURL.path)
    }

    @discardableResult
    func grantAccess(to url: URL) -> Bool {
        if mode == .direct {
            return FileManager.default.fileExists(atPath: url.path)
        }
        return SandboxEscape.shared().grantAccess(url.path)
    }

    // API compatibility with the old lock-based open/close pattern.
    // These are no-ops now since hotd0g handles are cached once consumed.
    func open() { _ = ensureAccess() }
    func close() {}

    /// Whether the container opens at all (Documents exists).
    var isContainerAccessible: Bool {
        ensureAccess()
        return FileManager.default.fileExists(atPath: documentsURL.path)
    }
}

enum GuangtieAccessMode {
    case direct    // Already accessible (TrollStore / jailbreak)
    case escaped   // Granted via sandbox escape
}

enum GuangtieAccess {
    static let containerIdentifier = "com.weaver.emobile10"

    static func findDirectContainer() -> URL? {
        let parent = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application", isDirectory: true)
        guard let candidates = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return nil
        }
        for candidate in candidates {
            let metadata = candidate.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: metadata),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let identifier = plist["MCMMetadataIdentifier"] as? String,
                  identifier == containerIdentifier else {
                continue
            }
            let documents = candidate.appendingPathComponent("Documents", isDirectory: true)
            if (try? FileManager.default.contentsOfDirectory(atPath: documents.path)) != nil {
                return candidate
            }
        }
        return nil
    }

    static func isIPNamedFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{1,3}(\.\d{1,3}){3}_"#, options: .regularExpression) != nil
    }

    static func isNumericChatFolder(_ name: String) -> Bool {
        name.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil
    }
}