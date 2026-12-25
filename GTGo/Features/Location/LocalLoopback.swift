import Darwin
import Foundation

/// iOS 26.4+ 免第三方回环的本机开发者服务连接方式。
///
/// 参考 zhosix/ldprobe 公开的传输思路：使用双栈 IPv6 socket、
/// `IPV6_BOUND_IF=lo0`，目标地址写成网卡 IPv4 的 IPv4-mapped IPv6 地址，
/// 源地址绑定本机 Wi-Fi 或个人热点网桥的 IPv4。沙箱看到的是对外网卡的连接，
/// 内核则把它送回本机服务；同时源地址能通过系统的本机来源检查。
///
/// 需要一个处于 UP/RUNNING 的非回环、非点对点 IPv4 接口：
/// Wi-Fi（en0）或开启个人热点后出现的 bridge100（无需已连接客户端）。
/// 纯蜂窝（pdp_ip*）、飞行模式或完全离线时不可用。
enum LocalLoopback {
    struct Interface: Equatable, Sendable {
        let name: String
        let ip: String

        var role: String {
            if name == "en0" { return "Wi-Fi" }
            if name.hasPrefix("bridge") { return "个人热点" }
            return name
        }
    }

    enum ProbeResult: Equatable, Sendable {
        case connected
        case noInterface
        case failed(String)
    }

    private struct Candidate {
        let name: String
        let address: in_addr
    }

    static func interfaces() -> [Interface] {
        candidates().map { candidate in
            var address = candidate.address
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            _ = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<in_addr>.size) {
                    inet_ntop(AF_INET, $0, &text, socklen_t(text.count))
                }
            }
            return Interface(name: candidate.name, ip: String(cString: text))
        }
    }

    static var hasUsableInterface: Bool {
        !candidates().isEmpty
    }

    struct SocketError: LocalizedError, Sendable {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// 打开一条到本机 `port` 的已连接 TCP socket，返回 fd 与实际使用的网卡。
    /// 调用方负责关闭 fd；随后的 idevice_from_fd 会 dup 该 fd。
    static func openSocket(port: UInt16, timeout: TimeInterval = 2.5) throws -> (fd: Int32, interface: Interface) {
        let candidates = candidates()
        guard !candidates.isEmpty else {
            throw SocketError(reason: "no Wi-Fi or Personal Hotspot IPv4 interface")
        }
        let (fd, candidate) = try openSocket(port: port, candidates: candidates, timeout: timeout)
        return (fd, Interface(name: candidate.name, ip: ipText(candidate.address)))
    }

    /// 使用指定网卡打开到本机 `port` 的 TCP socket。
    static func openSocket(port: UInt16, interfaceName: String, timeout: TimeInterval = 2.5) throws -> Int32 {
        guard let candidate = candidates().first(where: { $0.name == interfaceName }) else {
            throw SocketError(reason: "interface \(interfaceName) unavailable")
        }
        var lastReason = "no connection"
        for attempt in attempts(for: candidate) {
            do {
                return try connectDescriptor(from: attempt.source, to: attempt.destination,
                                             port: port, timeout: timeout)
            } catch let failure as SocketError {
                lastReason = failure.reason
            }
        }
        throw SocketError(reason: lastReason)
    }

    /// 尝试连接本机 `port`，成功建立 TCP 连接后立即关闭（仅用于探活）。
    static func probe(port: UInt16, timeout: TimeInterval = 0.8) -> ProbeResult {
        let candidates = candidates()
        guard !candidates.isEmpty else { return .noInterface }
        do {
            let (fd, _) = try openSocket(port: port, candidates: candidates, timeout: timeout)
            close(fd)
            return .connected
        } catch let failure as SocketError {
            return .failed(failure.reason)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func openSocket(port: UInt16, candidates: [Candidate],
                                   timeout: TimeInterval) throws -> (fd: Int32, candidate: Candidate) {
        var lastReason = "no connection"
        for candidate in candidates {
            for attempt in attempts(for: candidate) {
                do {
                    let fd = try connectDescriptor(from: attempt.source, to: attempt.destination,
                                                   port: port, timeout: timeout)
                    return (fd, candidate)
                } catch let failure as SocketError {
                    lastReason = failure.reason
                } catch {
                    lastReason = error.localizedDescription
                }
            }
        }
        throw SocketError(reason: lastReason)
    }

    private static func attempts(for candidate: Candidate) -> [(destination: in_addr, source: in_addr?)] {
        var unspecified = in_addr()
        unspecified.s_addr = 0
        return [
            (candidate.address, nil),
            (candidate.address, candidate.address),
            (unspecified, nil),
            (unspecified, candidate.address),
        ]
    }

    private static func ipText(_ address: in_addr) -> String {
        var address = address
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<in_addr>.size) {
                inet_ntop(AF_INET, $0, &text, socklen_t(text.count))
            }
        }
        return String(cString: text)
    }

    private static func candidates() -> [Candidate] {
        var found: [Candidate] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return found }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = cursor {
            let entry = pointer.pointee
            cursor = entry.ifa_next
            guard let address = entry.ifa_addr else { continue }
            guard Int32(address.pointee.sa_family) == AF_INET else { continue }
            let flags = entry.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_RUNNING) != 0 else { continue }
            guard flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard !name.hasPrefix("utun"), !name.hasPrefix("ipsec"), !name.hasPrefix("pdp") else { continue }
            guard Int(address.pointee.sa_len) >= MemoryLayout<sockaddr_in>.size else { continue }

            var sin = sockaddr_in()
            withUnsafeMutableBytes(of: &sin) { destination in
                destination.baseAddress?.copyMemory(from: address, byteCount: MemoryLayout<sockaddr_in>.size)
            }
            let host = UInt32(bigEndian: sin.sin_addr.s_addr)
            guard host >> 24 != 127, host != 0 else { continue }
            found.append(Candidate(name: name, address: sin.sin_addr))
        }
        return found.sorted { rank($0.name) < rank($1.name) }
    }

    private static func rank(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name.hasPrefix("bridge") { return 1 }
        return 2
    }

    private static func connectDescriptor(from source: in_addr?, to destination: in_addr,
                                          port: UInt16, timeout: TimeInterval) throws -> Int32 {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError(reason: errorText(errno)) }
        var connected = false
        defer { if !connected { close(fd) } }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                       socklen_t(MemoryLayout<Int32>.size))

        var v6only: Int32 = 0
        guard setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6only,
                         socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw SocketError(reason: errorText(errno))
        }

        var index = if_nametoindex("lo0")
        guard index != 0 else { throw SocketError(reason: errorText(errno)) }
        guard setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &index,
                         socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
            throw SocketError(reason: errorText(errno))
        }

        if let source {
            var local = sockaddrIn6(mapped(source), port: 0)
            let bound = withUnsafePointer(to: &local) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
            guard bound == 0 else { throw SocketError(reason: errorText(errno)) }
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var remote = sockaddrIn6(mapped(destination), port: port)
        var result: Int32
        repeat {
            result = withUnsafePointer(to: &remote) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } while result != 0 && errno == EINTR

        if result != 0 {
            guard errno == EINPROGRESS else { throw SocketError(reason: errorText(errno)) }
            var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let polled = poll(&descriptor, 1, Int32(max(1, timeout * 1000)))
            guard polled > 0 else {
                throw SocketError(reason: polled == 0 ? "timed out" : errorText(errno))
            }
            var socketError: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else {
                throw SocketError(reason: errorText(errno))
            }
            guard socketError == 0 else { throw SocketError(reason: errorText(socketError)) }
        }

        _ = fcntl(fd, F_SETFL, flags)
        var nodelay: Int32 = 1
        _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &nodelay,
                       socklen_t(MemoryLayout<Int32>.size))
        connected = true
        return fd
    }

    private static func mapped(_ address: in_addr) -> in6_addr {
        var mapped = in6_addr()
        withUnsafeMutableBytes(of: &mapped) { bytes in
            bytes[10] = 0xff
            bytes[11] = 0xff
            var copy = address
            withUnsafeBytes(of: &copy) { raw in
                bytes.baseAddress!.advanced(by: 12).copyMemory(from: raw.baseAddress!,
                                                              byteCount: MemoryLayout<in_addr>.size)
            }
        }
        return mapped
    }

    private static func sockaddrIn6(_ address: in6_addr, port: UInt16) -> sockaddr_in6 {
        var value = sockaddr_in6()
        value.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        value.sin6_family = sa_family_t(AF_INET6)
        value.sin6_port = port.bigEndian
        value.sin6_addr = address
        return value
    }

    private static func errorText(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
