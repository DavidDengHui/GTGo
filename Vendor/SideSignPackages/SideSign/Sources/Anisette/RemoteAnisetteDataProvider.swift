//
//  RemoteAnisetteDataProvider.swift
//  SideSign
//
//  Created by Magesh K on 07/09/26.
//  Copyright © 2026 SideSign. All rights reserved.
//

import Foundation
import AnisetteKit

public struct RemoteAnisetteDataProvider: AnisetteDataProvider, Sendable {
    public var requiresLocalLibraries: Bool { false }

    public let serverURL: URL

    private final class ProvisioningSessionManager: @unchecked Sendable {
        private let lock = NSLock()
        private var counter: UInt32 = 0
        private var activeSessions: [UInt32: URLSessionWebSocketTask] = [:]

        func store(_ task: URLSessionWebSocketTask) -> UInt32 {
            lock.withLock {
                counter &+= 1
                if counter == 0 { counter = 1 }
                activeSessions[counter] = task
                return counter
            }
        }

        func retrieve(for session: UInt32) -> URLSessionWebSocketTask? {
            lock.withLock {
                activeSessions.removeValue(forKey: session)
            }
        }

        func cancelAll() {
            lock.withLock {
                for task in activeSessions.values {
                    task.cancel(with: .normalClosure, reason: nil)
                }
                activeSessions.removeAll()
            }
        }
    }

    private static let sessionManager = ProvisioningSessionManager()

    public init(serverURL: URL) {
        self.serverURL = serverURL
    }

    public func getAnisetteHeaders(
        libDir: String,
        provisioningDir: String,
        identifier: [UInt8],
        adiPb: [UInt8]
    ) async throws -> AnisetteDataResponse {
        let cleanIdentifier = identifier.map { String(format: "%02x", $0) }.joined()
        let baseURL = serverURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var v3Error: Error?

        // 1. If adiPb is present, attempt v3 /v3/get_headers
        if !adiPb.isEmpty, let v3HeadersURL = URL(string: "\(baseURL)/\(Constants.URLs.v3GetHeaders)") {
            var postReq = URLRequest(url: v3HeadersURL)
            postReq.httpMethod = "POST"
            postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            postReq.cachePolicy = .reloadIgnoringLocalCacheData

            let payload: [String: String] = [
                "identifier": cleanIdentifier,
                "adi_pb": Data(adiPb).base64EncodedString()
            ]
            do {
                postReq.httpBody = try JSONSerialization.data(withJSONObject: payload)
                let (data, response) = try await Self.sendDataRequest(postReq)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                if (200...299).contains(status),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                    if let result = json["result"], result == "GetHeadersError" {
                        let msg = json["message"] ?? "GetHeadersError"
                        throw AnisetteError.badServerResponse(statusCode: -2, payload: msg)
                    }
                    return try AnisetteDataResponse(from: json)
                }
                let body = String(data: data, encoding: .utf8) ?? ""
                v3Error = AnisetteError.badServerResponse(statusCode: status, payload: body)
                debugLog("[AnisetteRemote] v3 get_headers HTTP \(status)，回退 v1")
            } catch let error as AnisetteError {
                // GetHeadersError 属于服务器明确拒绝（adi_pb 无效等），直接上报。
                if case .badServerResponse(let statusCode, _) = error, statusCode == -2 {
                    throw error
                }
                v3Error = error
                debugLog("[AnisetteRemote] v3 get_headers 失败：\(error.localizedDescription)，回退 v1")
            } catch {
                v3Error = error
                debugLog("[AnisetteRemote] v3 get_headers 失败：\(error.localizedDescription)，回退 v1")
            }
        }

        // 2. Fallback to legacy v1 root GET
        var request = URLRequest(url: serverURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await Self.sendDataRequest(request)
            guard let httpResp = response as? HTTPURLResponse, httpResp.isSuccess else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                let payload = String(data: data, encoding: .utf8) ?? ""
                throw AnisetteError.badServerResponse(statusCode: status, payload: payload)
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: String] else {
                throw AnisetteError.invalidAnisetteData
            }
            return try AnisetteDataResponse(from: json)
        } catch {
            if let v3Error = v3Error {
                debugLog("[AnisetteRemote] v1 同样失败（v3：\(v3Error.localizedDescription)）：\(error.localizedDescription)")
            }
            throw error
        }
    }

    public func startProvision(
        libDir: String,
        provisioningDir: String,
        identifier: [UInt8],
        spim: [UInt8]
    ) async throws -> (cpim: Data, session: UInt32) {
        let baseURL = serverURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let httpURL = URL(string: "\(baseURL)/\(Constants.URLs.v3ProvisioningSession)"),
              var webSocketComponents = URLComponents(url: httpURL, resolvingAgainstBaseURL: true) else {
            throw AnisetteError.invalidURL
        }
        webSocketComponents.scheme = (webSocketComponents.scheme == "http") ? "ws" : "wss"
        guard let webSocketURL = webSocketComponents.url else {
            throw AnisetteError.invalidURL
        }

        let cleanIdentifier = identifier.map { String(format: "%02x", $0) }.joined()
        let maxAttempts = 3
        var lastError: Error?

        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            let webSocketTask = URLSession.shared.webSocketTask(with: webSocketURL)
            webSocketTask.resume()

            do {
                while true {
                    let json = try await receiveWebSocketJSON(from: webSocketTask)
                    guard let result = json["result"] as? String else {
                        throw AnisetteError.badServerResponse(statusCode: -1, payload: "Missing result in WebSocket response")
                    }

                    switch result {
                    case "GiveIdentifier":
                        try await sendWebSocketJSON(["identifier": cleanIdentifier], to: webSocketTask)

                    case "GiveStartProvisioningData":
                        let spimBase64 = Data(spim).base64EncodedString()
                        try await sendWebSocketJSON(["spim": spimBase64], to: webSocketTask)

                    case "GiveEndProvisioningData":
                        guard let cpimBase64 = json["cpim"] as? String,
                              let cpimData = Data(base64Encoded: cpimBase64) else {
                            throw AnisetteError.badServerResponse(statusCode: -1, payload: "Missing or invalid cpim in GiveEndProvisioningData")
                        }
                        let sessionKey = Self.sessionManager.store(webSocketTask)
                        return (cpimData, sessionKey)

                    default:
                        let msg = json["message"] as? String ?? result
                        throw AnisetteError.badServerResponse(statusCode: -1, payload: "Unexpected remote provisioning step: \(msg)")
                    }
                }
            } catch {
                webSocketTask.cancel(with: .normalClosure, reason: nil)
                lastError = error
                guard attempt < maxAttempts, Self.isRetryableTransportError(error) else {
                    throw error
                }
                let delayMs: UInt64 = attempt == 1 ? 600 : 1500
                debugLog("[AnisetteRemote] provisioning WebSocket 中断（\(error.localizedDescription)），\(delayMs)ms 后重试（\(attempt + 1)/\(maxAttempts)）")
                try await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
        }
        throw lastError ?? AnisetteError.invalidAnisetteData
    }

    public func endProvision(
        libDir: String,
        provisioningDir: String,
        identifier: [UInt8],
        session: UInt32,
        ptm: [UInt8],
        tk: [UInt8]
    ) async throws -> Data {
        guard let webSocketTask = Self.sessionManager.retrieve(for: session) else {
            throw AnisetteError.badServerResponse(statusCode: -1, payload: "Active WebSocket session not found for id \(session)")
        }
        defer {
            webSocketTask.cancel(with: .normalClosure, reason: nil)
        }

        let ptmBase64 = Data(ptm).base64EncodedString()
        let tkBase64 = Data(tk).base64EncodedString()
        try await sendWebSocketJSON(["ptm": ptmBase64, "tk": tkBase64], to: webSocketTask)

        while true {
            let json = try await receiveWebSocketJSON(from: webSocketTask)
            guard let result = json["result"] as? String else {
                throw AnisetteError.badServerResponse(statusCode: -1, payload: "Missing result in WebSocket response")
            }

            switch result {
            case "ProvisioningSuccess":
                guard let adiPbStr = json["adi_pb"] as? String,
                      let adiPbData = Data(base64Encoded: adiPbStr), !adiPbData.isEmpty else {
                    throw AnisetteError.badServerResponse(statusCode: -1, payload: "Missing/invalid adi_pb in ProvisioningSuccess")
                }
                return adiPbData

            default:
                let msg = json["message"] as? String ?? result
                throw AnisetteError.badServerResponse(statusCode: -1, payload: "Remote provisioning end error: \(msg)")
            }
        }
    }

    private static let retryDelaysMilliseconds: [UInt64] = [500, 1200, 2500]

    private static func sendDataRequest(_ request: URLRequest, maxAttempts: Int = 4) async throws -> (Data, URLResponse) {
        var lastError: Error?
        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            var req = request
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = Constants.Anisette.remoteRequestTimeout
            config.timeoutIntervalForResource = 60
            config.httpShouldSetCookies = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }

            do {
                let (data, response) = try await session.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                if attempt < maxAttempts, status == 408 || status == 429 || (500...599).contains(status) {
                    lastError = AnisetteError.badServerResponse(statusCode: status, payload: String(data: data, encoding: .utf8) ?? "")
                    let delay = retryDelaysMilliseconds[min(attempt - 1, retryDelaysMilliseconds.count - 1)]
                    debugLog("[AnisetteRemote] HTTP \(status)，\(delay)ms 后重试（\(attempt + 1)/\(maxAttempts)）")
                    try await Task.sleep(nanoseconds: delay * 1_000_000)
                    continue
                }
                return (data, response)
            } catch {
                lastError = error
                guard attempt < maxAttempts, isRetryableTransportError(error) else {
                    throw error
                }
                let delay = retryDelaysMilliseconds[min(attempt - 1, retryDelaysMilliseconds.count - 1)]
                debugLog("[AnisetteRemote] 请求异常（\(error.localizedDescription)），\(delay)ms 后重试（\(attempt + 1)/\(maxAttempts)）")
                try await Task.sleep(nanoseconds: delay * 1_000_000)
            }
        }
        throw lastError ?? AnisetteError.invalidAnisetteData
    }

    private static func isRetryableTransportError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed,
                 .notConnectedToInternet, .resourceUnavailable, .internationalRoamingOff,
                 .dataNotAllowed, .secureConnectionFailed, .cannotFindHost:
                return true
            default:
                return false
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return isRetryableTransportError(URLError(URLError.Code(rawValue: nsError.code)))
        }
        return false
    }

    private func sendWebSocketJSON(_ dict: [String: String], to webSocketTask: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: dict)
        guard let str = String(data: data, encoding: .utf8) else {
            throw AnisetteError.invalidAnisetteData
        }
        try await webSocketTask.send(.string(str))
    }

    private func receiveWebSocketJSON(from webSocketTask: URLSessionWebSocketTask) async throws -> [String: Any] {
        let msg = try await webSocketTask.receive()
        let str: String
        switch msg {
        case .string(let s):
            str = s
        case .data(let d):
            str = String(data: d, encoding: .utf8) ?? ""
        @unknown default:
            str = ""
        }
        guard let jsonData = str.data(using: .utf8),
              let json = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw AnisetteError.invalidAnisetteData
        }
        return json
    }
}
