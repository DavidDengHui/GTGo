import Foundation
import Network
import UIKit
import UniformTypeIdentifiers

/// 局域网 HTTP 文件共享：根目录浏览、文件下载、PUT 上传。
/// 仅在视图显示期间监听，关闭页面即停止；连接未加密，仅用于可信 Wi-Fi。
final class WiFiShareServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var baseURLString: String?
    @Published private(set) var password = ""
    @Published private(set) var statusText = "尚未启动"
    @Published var allowUploads = true

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.ddh.GTGo.wifiShare")
    private var rootURL: URL?
    private var access: FileAccess?

    func start(folder: URL, access: FileAccess?) {
        guard !isRunning else { return }
        guard let ip = Self.localWiFiIPv4() else {
            statusText = "请先连接 Wi-Fi"
            return
        }
        guard let access else {
            statusText = "文件访问尚未就绪"
            return
        }
        self.rootURL = folder
        self.access = access
        self.allowUploads = allowUploads
        self.password = String(format: "%06d", Int.random(in: 0...999999))
        statusText = "正在启动…"
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let port = listener.port?.rawValue ?? 0
                    DispatchQueue.main.async {
                        self.isRunning = true
                        self.baseURLString = "http://\(ip):\(port)/"
                        self.statusText = "运行中"
                        #if DEBUG
                        NSLog("[GT_WIFI] %@?key=%@", self.baseURLString ?? "", self.password)
                        #endif
                    }
                case .failed(let error):
                    DispatchQueue.main.async {
                        self.statusText = "启动失败：\(error.localizedDescription)"
                        self.stop()
                    }
                case .cancelled:
                    DispatchQueue.main.async {
                        self.isRunning = false
                        self.baseURLString = nil
                        self.statusText = "已停止"
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        } catch {
            statusText = "启动失败：\(error.localizedDescription)"
            self.listener = nil
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isRunning = false
            self.statusText = "已停止"
        }
    }

    private static func localWiFiIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name == "en0" || name == "en1" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: hostname)
                if !value.hasPrefix("169.254.") { address = value; break }
            }
        }
        if address == nil {
            #if targetEnvironment(simulator)
            address = "127.0.0.1"
            #endif
        }
        return address
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHeaders(connection, buffer: Data())
    }

    private func receiveHeaders(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let headerRange = buf.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buf.subdata(in: buf.startIndex..<headerRange.lowerBound)
                let bodyStart = headerRange.upperBound
                let bodyPart = buf.subdata(in: bodyStart..<buf.endIndex)
                self.route(headerData: headerData, initialBody: bodyPart, connection: connection)
                return
            }
            if isComplete || error != nil || buf.count > 1024 * 1024 {
                connection.cancel()
                return
            }
            self.receiveHeaders(connection, buffer: buf)
        }
    }

    private func route(headerData: Data, initialBody: Data, connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendText("400 Bad Request", status: "400 Bad Request", connection: connection)
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendText("400 Bad Request", status: "400 Bad Request", connection: connection)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendText("400 Bad Request", status: "400 Bad Request", connection: connection)
            return
        }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        guard let components = URLComponents(string: "http://localhost" + target) else {
            sendText("400 Bad Request", status: "400 Bad Request", connection: connection)
            return
        }
        let queryItems = components.queryItems ?? []
        func query(_ name: String) -> String? {
            queryItems.first { $0.name == name }?.value
        }
        guard query("key") == password else {
            sendText("密码错误", status: "403 Forbidden", connection: connection)
            return
        }
        let path = components.path
        let relativeDir = query("dir") ?? ""
        switch (method, path) {
        case ("GET", "/"):
            sendHTML(renderListing(relativeDir: relativeDir), connection: connection)
        case ("GET", "/download"):
            guard let relativePath = query("path"), let fileURL = resolve(relative: relativePath), isFile(fileURL) else {
                sendText("文件不存在", status: "404 Not Found", connection: connection)
                return
            }
            sendFile(fileURL, connection: connection)
        case ("PUT", "/upload"):
            guard allowUploads else {
                sendText("已禁用上传", status: "403 Forbidden", connection: connection)
                return
            }
            guard let name = query("name"), !name.isEmpty,
                  let dir = resolve(relative: relativeDir), isDirectory(dir) else {
                sendText("上传参数无效", status: "400 Bad Request", connection: connection)
                return
            }
            let contentLength = Int(headers["content-length"] ?? "0") ?? 0
            receiveUpload(connection: connection,
                          directory: dir,
                          fileName: name,
                          contentLength: contentLength,
                          initialBody: initialBody)
        default:
            sendText("Not Found", status: "404 Not Found", connection: connection)
        }
    }

    private func receiveUpload(connection: NWConnection, directory: URL, fileName: String,
                               contentLength: Int, initialBody: Data) {
        guard let access else {
            sendText("访问不可用", status: "500 Internal Server Error", connection: connection)
            return
        }
        access.open()
        access.grantAccess(to: directory)
        let safeName = fileName.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let target = uniqueFileURL(name: safeName, in: directory)
        let temp = directory.appendingPathComponent(".gtgo_upload_\(UUID().uuidString)")
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let handle = try? FileHandle(forWritingTo: temp)
        var received = 0
        if !initialBody.isEmpty {
            try? handle?.write(contentsOf: initialBody)
            received += initialBody.count
        }
        func finish(_ success: Bool) {
            try? handle?.close()
            if success {
                DispatchQueue.main.async {
                    access.grantAccess(to: directory)
                    try? FileManager.default.removeItem(at: target)
                    try? FileManager.default.moveItem(at: temp, to: target)
                    self.sendText("上传成功：\(target.lastPathComponent)", status: "200 OK", connection: connection)
                }
            } else {
                try? FileManager.default.removeItem(at: temp)
                self.sendText("上传失败", status: "500 Internal Server Error", connection: connection)
            }
        }
        func receiveMore() {
            if received >= contentLength {
                finish(true)
                return
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
                guard let self else { try? handle?.close(); connection.cancel(); return }
                if let data, !data.isEmpty {
                    try? handle?.write(contentsOf: data)
                    received += data.count
                }
                if error != nil {
                    finish(false)
                } else if received >= contentLength {
                    finish(true)
                } else if isComplete {
                    finish(received == contentLength)
                } else {
                    receiveMore()
                }
            }
        }
        if contentLength > 0 { receiveMore() } else { finish(true) }
    }

    private func resolve(relative: String) -> URL? {
        guard let rootURL else { return nil }
        let cleaned = relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidate = cleaned.isEmpty ? rootURL : rootURL.appendingPathComponent(cleaned)
        let rootPath = rootURL.standardizedFileURL.path
        let targetPath = candidate.standardizedFileURL.path
        guard targetPath == rootPath || targetPath.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }

    private func isFile(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func uniqueFileURL(name: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            index += 1
        }
        return directory.appendingPathComponent(candidate)
    }

    private func renderListing(relativeDir: String) -> String {
        guard let rootURL, let access else { return "<h1>不可用</h1>" }
        let directory = resolve(relative: relativeDir) ?? rootURL
        guard isDirectory(directory) else { return "<h1>目录不存在</h1>" }
        access.open()
        access.grantAccess(to: directory)
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        let sorted = items.sorted { lhs, rhs in
            let ldir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let rdir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if ldir != rdir { return ldir && !rdir }
            return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
        let encodedKey = password.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? password
        let relEncoded = relativeDir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let currentPath = relativeDir.isEmpty ? "/" : "/" + relativeDir
        var html = """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>GT Go 无线共享 · \(escapeHTML(currentPath))</title>
        <style>body{font-family:-apple-system,sans-serif;margin:0;background:#f5f5f7;color:#1d1d1f}header{background:#fff;padding:14px 16px;border-bottom:1px solid #ddd;position:sticky;top:0}h1{font-size:17px;margin:0 0 6px}main{padding:12px}a{color:#1362de;text-decoration:none}.item{display:flex;align-items:center;gap:10px;background:#fff;padding:12px;border-radius:10px;margin-bottom:8px}.meta{color:#777;font-size:12px}.upload{background:#fff;padding:14px;border-radius:10px;margin:12px 0}button{background:#1362de;color:#fff;border:0;border-radius:8px;padding:9px 14px}progress{width:100%}</style></head><body>
        <header><h1>GT Go 无线共享</h1><div class="meta">当前目录：\(escapeHTML(currentPath))</div></header><main>
        """
        if !relativeDir.isEmpty {
            let parent = (relativeDir as NSString).deletingLastPathComponent
            html += "<div class=\"item\"><a href=\"/?key=\(encodedKey)&dir=\(parent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")\">⬆ 上一级</a></div>"
        }
        if sorted.isEmpty {
            html += "<div class=\"item\"><span class=\"meta\">空文件夹</span></div>"
        }
        for item in sorted {
            let name = item.lastPathComponent
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let rel = relativeDir.isEmpty ? name : relativeDir + "/" + name
            let encodedRel = rel.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let escapedName = escapeHTML(name)
            if isDir {
                html += "<div class=\"item\"><a href=\"/?key=\(encodedKey)&dir=\(encodedRel)\">📁 \(escapedName)</a></div>"
            } else {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                html += "<div class=\"item\"><a href=\"/download?key=\(encodedKey)&path=\(encodedRel)\">📄 \(escapedName)</a><span class=\"meta\">\(Format.bytes(Int64(size)))</span></div>"
            }
        }
        if allowUploads {
            html += """
            <div class="upload"><h3 style="margin:0 0 10px">上传到当前目录</h3>
            <input type="file" id="files" multiple><br><br>
            <button id="send" type="button">开始上传</button>
            <div id="status" class="meta" style="margin-top:8px"></div><progress id="bar" max="100" value="0" style="display:none"></progress></div>
            <script>document.getElementById('send').onclick=async function(){const files=document.getElementById('files').files;const status=document.getElementById('status');const bar=document.getElementById('bar');if(!files.length){status.textContent='请选择文件';return;}bar.style.display='block';for(const file of files){status.textContent='正在上传 '+file.name+'…';const url='/upload?key=\(encodedKey)&dir=\(relEncoded)&name='+encodeURIComponent(file.name);const res=await fetch(url,{method:'PUT',body:file});status.textContent=await res.text();if(!res.ok)return;bar.value=Math.round((file.size?1:0)*100);}location.reload();};</script>
            """
        }
        html += "</main></body></html>"
        return html
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func sendHTML(_ html: String, connection: NWConnection) {
        let body = Data(html.utf8)
        var response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        response += html
        sendRaw(Data(response.utf8), connection: connection)
    }

    private func sendText(_ text: String, status: String, connection: NWConnection) {
        let body = Data(text.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        sendRaw(data, connection: connection)
    }

    private func sendRaw(_ data: Data, connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendFile(_ url: URL, connection: NWConnection) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: url) else {
            sendText("无法读取文件", status: "404 Not Found", connection: connection)
            return
        }
        let ext = url.pathExtension
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        let name = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.lastPathComponent
        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(size)\r\nContent-Disposition: attachment; filename*=UTF-8''\(name)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] _ in
            self?.streamFile(handle: handle, connection: connection)
        })
    }

    private func streamFile(handle: FileHandle, connection: NWConnection) {
        guard let chunk = try? handle.read(upToCount: 128 * 1024), !chunk.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] _ in
            self?.streamFile(handle: handle, connection: connection)
        })
    }
}
