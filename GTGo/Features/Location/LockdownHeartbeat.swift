import Foundation
#if !targetEnvironment(simulator)
import idevice

/// 回答 iOS lockdown 心跳（Marco/Polo），避免 CoreDeviceProxy 隧道在数秒后被系统关闭。
final class LockdownHeartbeat {
    let label: String
    private let client: OpaquePointer
    private let condition = NSCondition()
    private var answered = 0
    private var ended = false
    private var stopped = false

    private static let heartbeatErrorCode: Int32 = 100
    private static let sleepyTimeSubCode: Int32 = 1

    init(client: OpaquePointer, label: String) {
        self.client = client
        self.label = label
        let thread = Thread { [self] in run() }
        thread.name = "gtgo.lockdown.heartbeat"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    var isAnswering: Bool {
        condition.lock()
        defer { condition.unlock() }
        return answered > 0 && !ended && !stopped
    }

    func waitUntilAnswered(timeout: TimeInterval) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        condition.lock()
        defer { condition.unlock() }
        while answered == 0, !ended, !stopped {
            if !condition.wait(until: deadline) { break }
        }
        return answered > 0
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    private var isStopped: Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopped
    }

    private func run() {
        defer {
            heartbeat_client_free(client)
            condition.lock()
            ended = true
            condition.broadcast()
            condition.unlock()
        }
        var wait: UInt64 = 15
        while !isStopped {
            var interval: UInt64 = 0
            if let error = DirectFFI.take(heartbeat_get_marco(client, wait, &interval),
                                          fallback: "heartbeat_get_marco") {
                if isStopped { return }
                if error.code == Self.heartbeatErrorCode {
                    if error.subCode == Self.sleepyTimeSubCode {
                        NSLog("[GT_DIRECT] %@: device going to sleep", label)
                    }
                    continue
                }
                NSLog("[GT_DIRECT] %@ ended: code %d sub %d", label, error.code, error.subCode)
                return
            }
            if isStopped { return }
            if let error = DirectFFI.take(heartbeat_send_polo(client), fallback: "heartbeat_send_polo") {
                NSLog("[GT_DIRECT] %@ polo failed: code %d sub %d", label, error.code, error.subCode)
                return
            }
            wait = interval + 5
            condition.lock()
            answered += 1
            condition.broadcast()
            condition.unlock()
        }
    }
}

/// 同一配对只保留一个心跳连接；位置会话与侧载操作共享，避免新心跳关掉旧隧道。
final class LockdownHeartbeatCenter {
    static let shared = LockdownHeartbeatCenter()

    private let lock = NSLock()
    private var shared: (heartbeat: LockdownHeartbeat, users: Int)?

    func acquire(key: String, start: () -> LockdownHeartbeat?) -> LockdownHeartbeat? {
        lock.lock()
        defer { lock.unlock() }
        if let entry = shared, entry.heartbeat.isAnswering {
            shared = (entry.heartbeat, entry.users + 1)
            return entry.heartbeat
        }
        shared?.heartbeat.stop()
        shared = nil
        guard let heartbeat = start() else { return nil }
        shared = (heartbeat, 1)
        return heartbeat
    }

    func release(_ heartbeat: LockdownHeartbeat?) {
        guard let heartbeat else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = shared, entry.heartbeat === heartbeat else {
            heartbeat.stop()
            return
        }
        if entry.users > 1 {
            shared = (heartbeat, entry.users - 1)
        } else {
            shared = nil
            heartbeat.stop()
        }
    }
}
#endif
