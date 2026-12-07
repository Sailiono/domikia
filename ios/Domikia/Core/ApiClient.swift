import Foundation

public struct ApiError: Error, LocalizedError, Sendable {
    public let status: Int
    public let code: String
    public let message: String

    public init(status: Int, code: String, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }
}

public protocol StreamListener: AnyObject, Sendable {
    func onFrame(_ frameText: String)
    func onStatusChange(_ connected: Bool)
}

public struct LiveFence: Sendable {
    public let modeEpoch: Int
    public let pairEpoch: Int

    public init(modeEpoch: Int, pairEpoch: Int) {
        self.modeEpoch = modeEpoch
        self.pairEpoch = pairEpoch
    }
}

public final class ApiClient: @unchecked Sendable {
    private let lock = NSLock()
    private var accessToken: String = ""
    private var refreshToken: String = ""
    private var demoBlocked: Bool = false
    private var modeEpoch: Int = 0
    private var pairEpoch: Int = 0
    private var refreshHandler: (@Sendable () async -> Bool)?

    private let redirectBlocker = NoRedirectDelegate()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: redirectBlocker, delegateQueue: nil)
    }()

    public init() {}

    public func setTokens(access: String, refresh: String) {
        lock.withLock {
            accessToken = access
            refreshToken = refresh
        }
    }

    public func syncTransportGate(demoBlocked: Bool, modeEpoch: Int, pairEpoch: Int) {
        lock.withLock {
            self.demoBlocked = demoBlocked
            self.modeEpoch = modeEpoch
            self.pairEpoch = pairEpoch
        }
    }

    public func currentLiveFence() -> LiveFence {
        lock.withLock { LiveFence(modeEpoch: modeEpoch, pairEpoch: pairEpoch) }
    }

    public func setRefreshHandler(_ handler: @escaping @Sendable () async -> Bool) {
        lock.withLock {
            refreshHandler = handler
        }
    }

    private func assertLiveFenceLocked(_ fence: LiveFence?) throws {
        if demoBlocked || accessToken.isEmpty {
            throw ApiError(status: 0, code: "demo_mode_aborted", message: "已切换为演示模式或未配对，已取消本次请求")
        }
        if let fence, (modeEpoch != fence.modeEpoch || pairEpoch != fence.pairEpoch) {
            throw ApiError(status: 0, code: "demo_mode_aborted", message: "会话状态已变更，已取消本次请求")
        }
    }

    private func assertLiveFence(_ fence: LiveFence?) throws {
        try lock.withLock {
            try assertLiveFenceLocked(fence)
        }
    }

    private func currentAccessToken() -> String {
        lock.withLock { accessToken }
    }

    private func currentRefreshHandler() -> (@Sendable () async -> Bool)? {
        lock.withLock { refreshHandler }
    }

    private func requestRaw(
        method: String,
        fullUrl: String,
        body: Data?,
        withAuth: Bool,
        timeoutSec: TimeInterval,
        liveFence: LiveFence? = nil
    ) async throws -> (status: Int, body: Data) {
        if withAuth {
            try assertLiveFence(liveFence)
        }
        guard let url = URL(string: fullUrl) else {
            throw ApiError(status: 0, code: "bad_url", message: "无效网关地址")
        }
        let tok = withAuth ? currentAccessToken() : ""
        let proof = try DomikiaKeychainCrypto.shared.buildDPoPProof(method: method, fullUrl: fullUrl, accessToken: tok)

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(proof, forHTTPHeaderField: "DPoP")
        if let body, !body.isEmpty {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        if withAuth && !tok.isEmpty {
            req.setValue("DPoP \(tok)", forHTTPHeaderField: "Authorization")
        }

        if withAuth {
            let taskBox = LockedTaskBox()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    do {
                        try lock.withLock {
                            try assertLiveFenceLocked(liveFence)
                            let t = session.dataTask(with: req) { data, resp, err in
                                if let err {
                                    cont.resume(throwing: err)
                                    return
                                }
                                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                                cont.resume(returning: (status, data ?? Data()))
                            }
                            if !taskBox.bind(t) {
                                throw CancellationError()
                            }
                            t.resume()
                        }
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            } onCancel: {
                taskBox.cancel()
            }
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (status, data)
    }

    private func parseApiError(status: Int, data: Data) -> ApiError {
        if let rec = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let code = jsonStr(rec, "code", fallback: "http_\(status)")
            let msg = jsonStr(rec, "error", fallback: "请求失败 (\(status))")
            return ApiError(status: status, code: code, message: msg)
        }
        return ApiError(status: status, code: "http_\(status)", message: "请求失败 (\(status))")
    }

    public func authedRequest(
        method: String,
        fullUrl: String,
        body: Data? = nil,
        timeoutSec: TimeInterval = 8.0,
        liveFence: LiveFence? = nil
    ) async throws -> Data {
        let fence = liveFence ?? currentLiveFence()
        var resp = try await requestRaw(method: method, fullUrl: fullUrl, body: body, withAuth: true, timeoutSec: timeoutSec, liveFence: fence)
        if resp.status == 401, let handler = currentRefreshHandler() {
            let authErr = parseApiError(status: resp.status, data: resp.body)
            if authErr.code == "invalid_token" || authErr.code == "unauthorized" {
                try assertLiveFence(fence)
                let ok = await handler()
                try assertLiveFence(fence)
                if ok {
                    resp = try await requestRaw(method: method, fullUrl: fullUrl, body: body, withAuth: true, timeoutSec: timeoutSec, liveFence: fence)
                }
            }
        }
        guard (200 ..< 300).contains(resp.status) else {
            throw parseApiError(status: resp.status, data: resp.body)
        }
        return resp.body
    }

    public func pair(baseUrl: String, code: String, deviceName: String) async throws -> PairOutcome {
        let keys = try DomikiaKeychainCrypto.shared.ensureAndExportDeviceKeys()
        let pairObj: [String: String] = [
            "code": code.trimmingCharacters(in: .whitespacesAndNewlines),
            "name": deviceName.trimmingCharacters(in: .whitespacesAndNewlines),
            "platform": "ios",
            "sessionPub": keys.sessionPubBase64,
            "actionPub": keys.actionPubBase64,
            "actionKeyPolicy": keys.actionKeyPolicy,
        ]
        let payload = try JSONSerialization.data(withJSONObject: pairObj)
        let resp = try await requestRaw(method: "POST", fullUrl: "\(baseUrl)/v1/pair", body: payload, withAuth: false, timeoutSec: 8.0)
        guard (200 ..< 300).contains(resp.status) else {
            throw parseApiError(status: resp.status, data: resp.body)
        }
        let rec = try JSONSerialization.jsonObject(with: resp.body) as? [String: Any]
        let dev = jsonDict(rec?["device"])
        var out = PairOutcome()
        out.deviceId = jsonStr(dev, "deviceId")
        out.accessToken = jsonStr(rec, "accessToken")
        out.refreshToken = jsonStr(rec, "refreshToken")
        out.actionKeyPolicy = jsonStr(dev, "actionKeyPolicy", fallback: keys.actionKeyPolicy)
        out.actionKeyVersion = jsonInt(dev, "actionKeyVersion", fallback: 1)
        guard !out.deviceId.isEmpty, !out.accessToken.isEmpty else {
            throw ApiError(status: 500, code: "bad_pair_response", message: "服务端返回配对信息不完整")
        }
        return out
    }

    public func fetchActionKeyStatus(
        baseUrl: String,
        liveFence: LiveFence? = nil
    ) async throws -> ActionKeyStatus {
        let raw = try await authedRequest(method: "GET", fullUrl: "\(baseUrl)/v1/device/action-key", timeoutSec: 6.0, liveFence: liveFence)
        let rec = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        var out = ActionKeyStatus()
        out.deviceId = jsonStr(rec, "deviceId")
        out.actionKeyVersion = jsonInt(rec, "actionKeyVersion", fallback: 1)
        out.actionKeyPolicy = jsonStr(rec, "actionKeyPolicy", fallback: "legacy")
        out.actionPubHash = jsonStr(rec, "actionPubHash")
        return out
    }

    public func requestActionKeyChallenge(
        baseUrl: String,
        newActionPub: String,
        liveFence: LiveFence? = nil
    ) async throws -> ActionKeyChallengeResult {
        let body = try JSONSerialization.data(withJSONObject: ["newActionPub": newActionPub])
        let raw = try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/device/action-key/challenge", body: body, timeoutSec: 8.0, liveFence: liveFence)
        let rec = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        var out = ActionKeyChallengeResult()
        out.challengeId = jsonStr(rec, "challengeId")
        out.nonce = jsonStr(rec, "nonce")
        out.expiresAt = jsonInt(rec, "expiresAt", fallback: 0)
        out.oldKeyVersion = jsonInt(rec, "oldKeyVersion", fallback: 1)
        out.newPubHash = jsonStr(rec, "newPubHash")
        return out
    }

    public func commitActionKeyRotation(
        baseUrl: String,
        challengeId: String,
        newActionPub: String,
        oldSignature: String,
        newSignature: String,
        liveFence: LiveFence? = nil
    ) async throws -> ActionKeyStatus {
        let body = try JSONSerialization.data(withJSONObject: [
            "challengeId": challengeId,
            "newActionPub": newActionPub,
            "actionKeyPolicy": "biometric_v2",
            "oldSignature": oldSignature,
            "newSignature": newSignature,
        ])
        let raw = try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/device/action-key", body: body, timeoutSec: 10.0, liveFence: liveFence)
        let rec = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        var out = ActionKeyStatus()
        out.deviceId = jsonStr(rec, "deviceId")
        out.actionKeyVersion = jsonInt(rec, "actionKeyVersion", fallback: 2)
        out.actionKeyPolicy = jsonStr(rec, "actionKeyPolicy", fallback: "biometric_v2")
        out.actionPubHash = jsonStr(rec, "actionPubHash")
        return out
    }

    public func refresh(baseUrl: String, currentRefreshToken: String) async throws -> RefreshOutcome {
        let payload = try JSONSerialization.data(withJSONObject: ["refreshToken": currentRefreshToken])
        let resp = try await requestRaw(method: "POST", fullUrl: "\(baseUrl)/v1/session/refresh", body: payload, withAuth: false, timeoutSec: 6.0)
        guard (200 ..< 300).contains(resp.status) else {
            throw parseApiError(status: resp.status, data: resp.body)
        }
        let rec = try JSONSerialization.jsonObject(with: resp.body) as? [String: Any]
        var out = RefreshOutcome()
        out.accessToken = jsonStr(rec, "accessToken")
        out.refreshToken = jsonStr(rec, "refreshToken")
        return out
    }

    public func fetchSnapshotRaw(baseUrl: String, liveFence: LiveFence? = nil) async throws -> Data {
        try await authedRequest(method: "GET", fullUrl: "\(baseUrl)/v1/snapshot", timeoutSec: 8.0, liveFence: liveFence)
    }

    public func fetchMeterRaw(baseUrl: String, alias: String, liveFence: LiveFence? = nil) async throws -> Data {
        try await authedRequest(method: "GET", fullUrl: "\(baseUrl)/v1/meters/\(alias)/series", timeoutSec: 8.0, liveFence: liveFence)
    }

    public func fetchAutomationsRaw(baseUrl: String, liveFence: LiveFence? = nil) async throws -> Data {
        try await authedRequest(method: "GET", fullUrl: "\(baseUrl)/v1/automations", timeoutSec: 8.0, liveFence: liveFence)
    }

    public func createAutomationRaw(baseUrl: String, payload: Data) async throws -> Data {
        try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/automations", body: payload, timeoutSec: 8.0)
    }

    public func updateAutomationRaw(baseUrl: String, ruleId: String, payload: Data) async throws -> Data {
        let encodedId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        return try await authedRequest(method: "PUT", fullUrl: "\(baseUrl)/v1/automations/\(encodedId)", body: payload, timeoutSec: 8.0)
    }

    public func deleteAutomationRaw(baseUrl: String, ruleId: String) async throws -> Data {
        let encodedId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        return try await authedRequest(method: "DELETE", fullUrl: "\(baseUrl)/v1/automations/\(encodedId)", timeoutSec: 8.0)
    }

    public func toggleAutomationRaw(baseUrl: String, ruleId: String, enabled: Bool) async throws -> Data {
        let encodedId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        let body = try JSONSerialization.data(withJSONObject: ["enabled": enabled])
        return try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/automations/\(encodedId)/toggle", body: body, timeoutSec: 8.0)
    }

    public func runAutomationRaw(baseUrl: String, ruleId: String, dryRun: Bool) async throws -> Data {
        let encodedId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        let body = try JSONSerialization.data(withJSONObject: ["dryRun": dryRun])
        return try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/automations/\(encodedId)/run", body: body, timeoutSec: 15.0)
    }

    public func requestChallenge(
        baseUrl: String,
        resourceId: String,
        actionId: String,
        paramsJson: String,
        expectedControlRev: Int,
        plugCycleId: String,
        idemKey: String,
        liveFence: LiveFence? = nil
    ) async throws -> ChallengeResult {
        let bodyStr = "{\"resourceId\":\(jsonEncodedString(resourceId)),\"actionId\":\(jsonEncodedString(actionId)),\"params\":\(paramsJson),\"expectedControlRev\":\(expectedControlRev),\"plugCycleId\":\(jsonEncodedString(plugCycleId)),\"idempotencyKey\":\(jsonEncodedString(idemKey))}"
        let raw = try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/commands/challenge", body: Data(bodyStr.utf8), timeoutSec: 8.0, liveFence: liveFence)
        let rec = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        var out = ChallengeResult()
        out.challengeId = jsonStr(rec, "challengeId")
        out.nonce = jsonStr(rec, "nonce")
        out.expiresAt = jsonInt(rec, "expiresAt", fallback: 0)
        out.expectedControlRev = jsonInt(rec, "expectedControlRev", fallback: 0)
        out.plugCycleId = jsonStr(rec, "plugCycleId")
        out.paramsHash = jsonStr(rec, "paramsHash")
        return out
    }

    public func executeCommand(
        baseUrl: String,
        resourceId: String,
        actionId: String,
        paramsJson: String,
        expectedControlRev: Int,
        plugCycleId: String,
        idemKey: String,
        challengeId: String,
        actionSignature: String,
        liveFence: LiveFence? = nil
    ) async throws -> CommandResult {
        var bodyStr = "{\"resourceId\":\(jsonEncodedString(resourceId)),\"actionId\":\(jsonEncodedString(actionId)),\"params\":\(paramsJson),\"expectedControlRev\":\(expectedControlRev),\"plugCycleId\":\(jsonEncodedString(plugCycleId)),\"idempotencyKey\":\(jsonEncodedString(idemKey))"
        if !challengeId.isEmpty && !actionSignature.isEmpty {
            bodyStr += ",\"challengeId\":\(jsonEncodedString(challengeId)),\"signature\":\(jsonEncodedString(actionSignature))"
        }
        bodyStr += "}"
        let raw = try await authedRequest(method: "POST", fullUrl: "\(baseUrl)/v1/commands", body: Data(bodyStr.utf8), timeoutSec: 15.0, liveFence: liveFence)
        let rec = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        var out = CommandResult()
        out.commandId = jsonStr(rec, "commandId")
        out.resourceId = jsonStr(rec, "resourceId", fallback: resourceId)
        out.actionId = jsonStr(rec, "actionId", fallback: actionId)
        out.securityLevel = jsonStr(rec, "securityLevel", fallback: "L1")
        out.status = jsonStr(rec, "status")
        out.message = jsonStr(rec, "message")
        out.controlRev = jsonInt(rec, "controlRev", fallback: expectedControlRev)
        return out
    }

    public func fetchModelsRaw(baseUrl: String, liveFence: LiveFence? = nil) async throws -> Data {
        try await authedRequest(method: "GET", fullUrl: "\(baseUrl)/v1/models", timeoutSec: 8.0, liveFence: liveFence)
    }

    public func downloadModelAssetRaw(baseUrl: String, modelId: String, platform: String = "ios", liveFence: LiveFence? = nil) async throws -> Data {
        let safeId = modelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelId
        return try await authedRequest(
            method: "GET",
            fullUrl: "\(baseUrl)/v1/models/\(safeId)/asset?platform=\(platform)",
            timeoutSec: 30.0,
            liveFence: liveFence
        )
    }

    public func openStream(wsUrl: String, httpAuthUrl: String, listener: StreamListener) throws -> URLSessionWebSocketTask {
        guard let url = URL(string: wsUrl) else {
            throw ApiError(status: 0, code: "bad_ws_url", message: "无效 WebSocket 地址")
        }
        let tok = currentAccessToken()
        let proof = try DomikiaKeychainCrypto.shared.buildDPoPProof(method: "GET", fullUrl: httpAuthUrl, accessToken: tok)

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("DPoP \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue(proof, forHTTPHeaderField: "DPoP")

        let delegate = WebSocketDelegateBridge(listener: listener)
        let wsSession = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        let task = wsSession.webSocketTask(with: req)
        delegate.bind(session: wsSession, task: task)
        task.resume()
        receiveLoop(task: task, listener: listener)
        return task
    }

    private func receiveLoop(task: URLSessionWebSocketTask, listener: StreamListener) {
        task.receive { [weak self] result in
            switch result {
            case .success(let message):
                if case .string(let text) = message {
                    listener.onFrame(text)
                }
                self?.receiveLoop(task: task, listener: listener)
            case .failure:
                listener.onStatusChange(false)
            }
        }
    }

    public func isSessionRevokedCode(_ code: String) -> Bool {
        code == "device_revoked" || code == "token_reuse_revoked" || code == "refresh_failed"
    }

    private func jsonEncodedString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else {
            return "\"\""
        }
        return String(arr.dropFirst().dropLast())
    }
}

private final class WebSocketDelegateBridge: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private weak var listener: StreamListener?
    private var session: URLSession?

    init(listener: StreamListener) {
        self.listener = listener
    }

    func bind(session: URLSession, task: URLSessionWebSocketTask) {
        self.session = session
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        listener?.onStatusChange(true)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        listener?.onStatusChange(false)
        self.session?.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error != nil {
            listener?.onStatusChange(false)
        }
        self.session?.finishTasksAndInvalidate()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private final class LockedTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled: Bool = false

    func bind(_ newTask: URLSessionDataTask) -> Bool {
        lock.withLock {
            if cancelled {
                return false
            }
            task = newTask
            return true
        }
    }

    func cancel() {
        let toCancel: URLSessionDataTask? = lock.withLock {
            cancelled = true
            let current = task
            task = nil
            return current
        }
        toCancel?.cancel()
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
