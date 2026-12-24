import Foundation

/// LiveContainer 内 guest App 的 URL scheme 不会系统级注册，
/// 返回 guest 需要经宿主机的 livecontainer-launch 中转。
enum LiveContainerBridge {
    static var isLiveContainer: Bool {
        ProcessInfo.processInfo.environment["LC_HOME_PATH"] != nil
    }

    static var callbackSchemeValue: String {
        guard isLiveContainer, let host = hostScheme else { return "gtgo://cellular" }
        let payload = Data("gtgo://cellular".utf8).base64EncodedString()
        // LC 使用 guest .app 目录名匹配 bundle-name，而不是 CFBundleIdentifier。
        let bundleName = Bundle.main.bundleURL.lastPathComponent
        return "\(host)://livecontainer-launch?bundle-name=\(bundleName)&open-url=\(payload)&lc-pad="
    }

    private static var hostScheme: String? {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "lcAppUrlScheme") else { return nil }
        return symbol.assumingMemoryBound(to: NSString?.self).pointee as String?
    }
}
