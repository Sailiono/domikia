import ActivityKit
import Foundation
import Observation
import Security
#if canImport(UIKit)
import UIKit
#endif

public enum HapticKind {
    case tick
    case threshold
    case confirm
    case success
    case failure
    case danger
}

@MainActor
public enum HapticEngine {
    #if canImport(UIKit)
    private static let selectionGen = UISelectionFeedbackGenerator()
    private static let lightImpactGen = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpactGen = UIImpactFeedbackGenerator(style: .medium)
    private static let notificationGen = UINotificationFeedbackGenerator()
    #endif

    public static func trigger(_ kind: HapticKind) {
        #if canImport(UIKit)
        switch kind {
        case .tick:
            selectionGen.selectionChanged()
            selectionGen.prepare()
        case .threshold:
            mediumImpactGen.impactOccurred()
            mediumImpactGen.prepare()
        case .confirm:
            lightImpactGen.impactOccurred()
            lightImpactGen.prepare()
        case .success:
            notificationGen.notificationOccurred(.success)
            notificationGen.prepare()
        case .failure:
            notificationGen.notificationOccurred(.error)
            notificationGen.prepare()
        case .danger:
            notificationGen.notificationOccurred(.warning)
            notificationGen.prepare()
        }
        #endif
    }
}

private enum KeychainSecretStore {
    private static let service = "org.domikia.app.tokens"

    static func read(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    @discardableResult
    static func write(_ key: String, value: String) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        if value.isEmpty {
            let delStatus = SecItemDelete(baseQuery as CFDictionary)
            return delStatus == errSecSuccess || delStatus == errSecItemNotFound
        }
        guard let data = value.data(using: .utf8) else { return false }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        var addQuery = baseQuery
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        addQuery[kSecValueData as String] = data
        if updateStatus != errSecItemNotFound {
            SecItemDelete(baseQuery as CFDictionary)
        }
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }
}

private enum ProtectedCacheStore {
    private static var cacheDirectory: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport.appendingPathComponent("domikia_cache", isDirectory: true)
    }

    private static func ensureDirectory() -> URL? {
        guard var dir = cacheDirectory else { return nil }
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir
    }

    static func read(_ filename: String) -> Data? {
        guard let dir = cacheDirectory else { return nil }
        let fileURL = dir.appendingPathComponent(filename)
        return try? Data(contentsOf: fileURL)
    }

    static func write(_ filename: String, data: Data) {
        guard let dir = ensureDirectory() else { return }
        let fileURL = dir.appendingPathComponent(filename)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func clearAll() {
        guard let dir = cacheDirectory else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}

private final class GenStreamListener: StreamListener, @unchecked Sendable {
    private weak var store: DomikiaStore?
    private let gen: Int

    init(store: DomikiaStore, gen: Int) {
        self.store = store
        self.gen = gen
    }

    func onFrame(_ frameText: String) {
        Task { @MainActor [weak store] in
            store?.handleStreamFrame(gen: self.gen, frameText: frameText)
        }
    }

    func onStatusChange(_ connected: Bool) {
        Task { @MainActor [weak store] in
            store?.handleStreamStatus(gen: self.gen, connected: connected)
        }
    }
}

@Observable
@MainActor
public final class DomikiaStore {
    private let defaults = UserDefaults.standard
    private let endpoints = EndpointManager()
    private let api = ApiClient()

    private var _deviceId: String = ""
    private var _deviceName: String = ""
    private var _actionKeyPolicy: String = "legacy"
    public private(set) var actionKeyVersion: Int = 1
    private var accessToken: String = ""
    private var refreshToken: String = ""
    private var _customBaseUrl: String = ""
    private var _pairedOrigin: String = ""
    public private(set) var allowInsecureLanHttp: Bool = false

    private var rawSnapshotObj: [String: Any]?
    private var _snapshot = SnapshotData()
    private var _chargerRows: [MeterMonthRow] = []
    private var _homeRows: [MeterMonthRow] = []
    private var _automations: [AutomationRule] = []
    private var _automationRuns: [AutomationRun] = []
    private var _probeResults: [PathProbeResult] = []

    private var wsTask: URLSessionWebSocketTask?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var completeClearTask: Task<Void, Never>?
    private var wsReconnectFailures: Int = 0
    private var wsGen: Int = 0
    private var pairGen: Int = 0
    private var modeGen: Int = 0
    private var wsWantConnected: Bool = false
    private var wsTaskRunning: Bool = false
    private var refreshTask: Task<Bool, Never>?
    private var bootstrapTask: Task<Void, Never>?

    public private(set) var wsConnected: Bool = false
    public private(set) var loading: Bool = false
    public private(set) var busyAction: Bool = false
    public private(set) var statusBanner: String = ""
    public private(set) var lastError: String = ""
    public private(set) var toastSeq: Int = 0

    public private(set) var demoMode: Bool = false
    private var demoSnapshot: SnapshotData = buildDemoSnapshot()
    private var demoChargerRows: [MeterMonthRow] = buildDemoChargerRows()
    private var demoHomeRows: [MeterMonthRow] = buildDemoHomeRows()
    private var demoAutomations: [AutomationRule] = buildDemoAutomations()
    private var demoAutomationRuns: [AutomationRun] = []
    private var demoProbes: [PathProbeResult] = buildDemoProbes()

    public private(set) var pendingActionKey: String = ""
    public private(set) var pendingActionLabel: String = ""
    public private(set) var completedActionLabel: String = ""

    public private(set) var pathLabel: String = "探测中"
    public private(set) var pathLatencyMs: Int = 0

    public private(set) var activeModelFileUrl: URL?
    public private(set) var activeModelCamera: ModelCameraConfig?
    public private(set) var activeModelParts: [String: String] = [:]

    public weak var appleFeatures: AppleFeatures?

    public init() {
        demoAutomationRuns = buildDemoAutomationRuns(demoAutomations)
        loadPersistedState()
        api.setRefreshHandler { [weak self] in
            guard let self else { return false }
            return await self.refreshSessionSingleFlight()
        }
    }

    private func loadPersistedState() {
        _deviceId = defaults.string(forKey: "domikia.deviceId") ?? ""
        _deviceName = defaults.string(forKey: "domikia.deviceName") ?? ""
        _actionKeyPolicy = defaults.string(forKey: "domikia.actionKeyPolicy") ?? "legacy"
        actionKeyVersion = max(1, defaults.integer(forKey: "domikia.actionKeyVersion"))
        _customBaseUrl = defaults.string(forKey: "domikia.customBaseUrl") ?? ""
        _pairedOrigin = defaults.string(forKey: "domikia.pairedOrigin") ?? ""
        #if DEBUG
        allowInsecureLanHttp = defaults.bool(forKey: "domikia.allowInsecureLanHttp")
        #else
        allowInsecureLanHttp = false
        #endif
        demoMode = defaults.bool(forKey: "domikia.demoMode")

        accessToken = KeychainSecretStore.read("accessToken")
        refreshToken = KeychainSecretStore.read("refreshToken")
        api.setTokens(access: accessToken, refresh: refreshToken)
        syncApiGate()

        if !demoMode {
            loadLiveCachesIfNeeded()
        }
    }

    private func loadLiveCachesIfNeeded() {
        guard rawSnapshotObj == nil else { return }
        func loadOrMigrateCache(defaultsKey: String, fileName: String) -> Data? {
            if let legacyStr = defaults.string(forKey: defaultsKey),
               let legacyData = legacyStr.data(using: .utf8) {
                ProtectedCacheStore.write(fileName, data: legacyData)
                defaults.removeObject(forKey: defaultsKey)
                return legacyData
            }
            return ProtectedCacheStore.read(fileName)
        }

        if let snapData = loadOrMigrateCache(defaultsKey: "domikia.cachedSnapshotJson", fileName: "snapshot.json"),
           let obj = try? JSONSerialization.jsonObject(with: snapData) as? [String: Any] {
            rawSnapshotObj = obj
            _snapshot = parseSnapshotDict(obj)
        }
        if let chgData = loadOrMigrateCache(defaultsKey: "domikia.cachedChargerRowsJson", fileName: "charger_rows.json") {
            _chargerRows = parseMeterRows(from: chgData)
        }
        if let homeData = loadOrMigrateCache(defaultsKey: "domikia.cachedHomeRowsJson", fileName: "home_rows.json") {
            _homeRows = parseMeterRows(from: homeData)
        }
        if let autoData = loadOrMigrateCache(defaultsKey: "domikia.cachedAutomationsJson", fileName: "automations.json") {
            let parsed = parseAutomations(from: autoData)
            _automations = parsed.rules
            _automationRuns = parsed.runs
        }
    }

    // MARK: - Computed Views

    public var isPaired: Bool {
        !_deviceId.isEmpty && !refreshToken.isEmpty
    }

    public var deviceId: String {
        demoMode ? "demo-ios-phone" : _deviceId
    }

    public var deviceName: String {
        demoMode ? "iOS 设备 · 演示" : _deviceName
    }

    public var actionKeyPolicy: String {
        demoMode ? "biometric_v2" : _actionKeyPolicy
    }

    public var effectiveActionKeyVersion: Int {
        demoMode ? 2 : actionKeyVersion
    }

    public var customBaseUrl: String {
        demoMode ? "https://demo.domikia.local" : _customBaseUrl
    }

    public var snapshot: SnapshotData {
        demoMode ? demoSnapshot : _snapshot
    }

    public var chargerRows: [MeterMonthRow] {
        demoMode ? demoChargerRows : _chargerRows
    }

    public var homeRows: [MeterMonthRow] {
        demoMode ? demoHomeRows : _homeRows
    }

    public var automations: [AutomationRule] {
        demoMode ? demoAutomations : _automations
    }

    public var automationRuns: [AutomationRun] {
        demoMode ? demoAutomationRuns : _automationRuns
    }

    public var probeResults: [PathProbeResult] {
        demoMode ? demoProbes : _probeResults
    }

    public var effectivePathLabel: String {
        demoMode ? "演示模式" : pathLabel
    }

    public var effectivePathLatencyMs: Int {
        demoMode ? 12 : pathLatencyMs
    }

    // MARK: - Demo & Preferences

    private func syncApiGate() {
        api.syncTransportGate(
            demoBlocked: demoMode,
            modeEpoch: modeGen,
            pairEpoch: pairGen,
            pairedOrigin: _pairedOrigin,
            allowInsecureLanHttp: allowInsecureLanHttp
        )
    }

    private func canShowLiveError(entryModeGen: Int, entryPairGen: Int) -> Bool {
        !demoMode && modeGen == entryModeGen && pairGen == entryPairGen
    }

    public func setDemoMode(_ enabled: Bool) {
        guard demoMode != enabled else { return }
        modeGen += 1
        demoMode = enabled
        syncApiGate()
        defaults.set(enabled, forKey: "domikia.demoMode")
        completeClearTask?.cancel()
        completeClearTask = nil
        if enabled {
            closeStream()
            VehicleStagePreviewCache.invalidateAndClear()
            busyAction = false
            pendingActionKey = ""
            pendingActionLabel = ""
            completedActionLabel = ""
            demoSnapshot = buildDemoSnapshot()
            statusBanner = "已开启演示模式（已拦截真实控制）"
            appleFeatures?.endAllActivitiesForIsolation()
        } else {
            appleFeatures?.endAllActivitiesForIsolation()
            loadLiveCachesIfNeeded()
            statusBanner = "已恢复实时车辆数据"
        }
        lastError = ""
        toastSeq += 1
        HapticEngine.trigger(.confirm)
        if !enabled {
            Task { await bootstrap() }
        }
    }

    @discardableResult
    public func toggleDemoMode() -> Bool {
        setDemoMode(!demoMode)
        return demoMode
    }

    public func setCustomBaseUrl(_ url: String) {
        guard !demoMode else { return }
        _customBaseUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(_customBaseUrl, forKey: "domikia.customBaseUrl")
    }

    public func setAllowInsecureLanHttp(_ enabled: Bool) {
        #if DEBUG
        guard !demoMode, allowInsecureLanHttp != enabled else { return }
        allowInsecureLanHttp = enabled
        defaults.set(enabled, forKey: "domikia.allowInsecureLanHttp")
        syncApiGate()
        #else
        _ = enabled
        #endif
    }

    public func clearToast() {
        statusBanner = ""
        lastError = ""
    }

    // MARK: - Lifecycle

    public func handleForeground() {
        if demoMode || !isPaired {
            appleFeatures?.endAllActivitiesForIsolation()
        }
        guard !demoMode, isPaired else { return }
        Task { await reprobeAndReconnect() }
    }

    public func handleBackground() {
        closeStream()
    }

    public func bootstrap() async {
        if demoMode || !isPaired {
            appleFeatures?.endAllActivitiesForIsolation()
        }
        guard !demoMode else { return }
        wsWantConnected = true
        if let existing = bootstrapTask {
            await existing.value
            if !demoMode && isPaired && wsWantConnected && !wsConnected && reconnectTask == nil {
                await connectStream()
            }
            return
        }
        let task = Task { await doBootstrap() }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
    }

    private func doBootstrap() async {
        guard !demoMode else { return }
        await probeNetwork()
        if !demoMode && isPaired && wsWantConnected {
            await syncAll(includeMeters: true)
            if !demoMode && wsWantConnected {
                await connectStream()
            }
        }
    }

    public func probeNetwork() async {
        guard !demoMode else { return }
        let entryModeGen = modeGen
        let results = await endpoints.selectBestEndpoint(customBaseUrl: _customBaseUrl, allowInsecureLanHttp: allowInsecureLanHttp)
        guard !demoMode, modeGen == entryModeGen else { return }
        _probeResults = results
        pathLabel = endpoints.getLabel()
        pathLatencyMs = endpoints.getLatencyMs()
    }

    public func reprobeAndReconnect() async {
        guard !demoMode else { return }
        wsWantConnected = true
        guard !wsTaskRunning else { return }
        wsTaskRunning = true
        defer { wsTaskRunning = false }

        let prevBase = endpoints.getBaseUrl()
        await probeNetwork()
        guard isPaired && wsWantConnected else { return }
        if endpoints.getLabel() == "离线" {
            scheduleReconnect()
            return
        }
        if !wsConnected || endpoints.getBaseUrl() != prevBase {
            wsReconnectFailures = 0
            await syncAll(includeMeters: false, userInitiated: true)
            guard wsWantConnected else { return }
            await connectStream()
        }
    }

    // MARK: - Pairing & Session

    public func pairDevice(code: String, deviceName: String) async throws {
        guard !demoMode else {
            throw ApiError(status: 0, code: "demo_mode_aborted", message: "演示模式下已禁止真实设备配对")
        }
        let entryModeGen = modeGen
        let entryPairGen = pairGen
        let targetUrl = _customBaseUrl.isEmpty ? EndpointManager.defaultLanUrl : _customBaseUrl
        let urlValidation = EndpointManager.validateAndNormalizeGatewayUrl(targetUrl, allowInsecureLanHttp: allowInsecureLanHttp)
        guard urlValidation.url != nil else {
            throw ApiError(status: 0, code: "insecure_transport", message: urlValidation.error ?? "不安全的网关地址")
        }

        wsWantConnected = true
        loading = true
        lastError = ""
        defer { loading = false }

        do {
            await probeNetwork()
            guard !demoMode && modeGen == entryModeGen && pairGen == entryPairGen else {
                throw ApiError(status: 0, code: "demo_mode_aborted", message: "已切换至演示模式或状态已变更，已取消配对")
            }
            guard endpoints.getLabel() != "离线" else {
                throw ApiError(status: 0, code: "offline", message: "暂未探测到 Domikia 服务端，请确认网络或填写隧道地址")
            }
            let baseUrl = endpoints.getBaseUrl()
            guard let resolvedOrigin = EndpointManager.origin(of: baseUrl), !resolvedOrigin.isEmpty else {
                throw ApiError(status: 0, code: "insecure_transport", message: "无法解析有效网关来源")
            }
            let fence = LiveFence(modeEpoch: entryModeGen, pairEpoch: entryPairGen)
            let outcome = try await api.pair(baseUrl: baseUrl, code: code, deviceName: deviceName, liveFence: fence)
            guard !demoMode && modeGen == entryModeGen && pairGen == entryPairGen else {
                throw ApiError(status: 0, code: "demo_mode_aborted", message: "已切换至演示模式或状态已变更，已取消配对")
            }
            guard KeychainSecretStore.write("accessToken", value: outcome.accessToken),
                  KeychainSecretStore.write("refreshToken", value: outcome.refreshToken) else {
                KeychainSecretStore.write("accessToken", value: "")
                KeychainSecretStore.write("refreshToken", value: "")
                throw ApiError(status: 0, code: "keychain_write_failed", message: "系统钥匙串写入失败，无法保存配对凭据")
            }

            pairGen += 1
            _deviceId = outcome.deviceId
            _deviceName = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            _actionKeyPolicy = outcome.actionKeyPolicy
            actionKeyVersion = outcome.actionKeyVersion
            if outcome.actionKeyPolicy == "biometric_v2" {
                DomikiaKeychainCrypto.shared.deleteLegacyActionKey()
            }
            accessToken = outcome.accessToken
            refreshToken = outcome.refreshToken
            _pairedOrigin = resolvedOrigin
            api.setTokens(access: accessToken, refresh: refreshToken)
            syncApiGate()

            defaults.set(_deviceId, forKey: "domikia.deviceId")
            defaults.set(_deviceName, forKey: "domikia.deviceName")
            defaults.set(_actionKeyPolicy, forKey: "domikia.actionKeyPolicy")
            defaults.set(actionKeyVersion, forKey: "domikia.actionKeyVersion")
            defaults.set(_pairedOrigin, forKey: "domikia.pairedOrigin")

            HapticEngine.trigger(.success)
            await syncAll(includeMeters: true)
            if wsWantConnected && !demoMode && modeGen == entryModeGen {
                await connectStream()
            }
            if !demoMode && modeGen == entryModeGen {
                statusBanner = "硬件密钥配对成功"
                toastSeq += 1
            }
        } catch {
            let msg = formatErr(error, fallback: "配对失败")
            if !demoMode && modeGen == entryModeGen {
                lastError = msg
                toastSeq += 1
            }
            throw ApiError(status: 0, code: "pair_failed", message: msg)
        }
    }

    public func unpairLocal() {
        pairGen += 1
        modeGen += 1
        closeStream()
        wsReconnectFailures = 0
        _deviceId = ""
        _actionKeyPolicy = "legacy"
        actionKeyVersion = 1
        accessToken = ""
        refreshToken = ""
        _pairedOrigin = ""
        allowInsecureLanHttp = false
        rawSnapshotObj = nil
        _snapshot = SnapshotData()
        _chargerRows = []
        _homeRows = []
        _automations = []
        _automationRuns = []
        completeClearTask?.cancel()
        completeClearTask = nil
        busyAction = false
        pendingActionKey = ""
        pendingActionLabel = ""
        completedActionLabel = ""
        api.setTokens(access: "", refresh: "")
        syncApiGate()

        for key in [
            "domikia.deviceId", "domikia.actionKeyPolicy", "domikia.actionKeyVersion", "domikia.pairedOrigin",
            "domikia.allowInsecureLanHttp",
            "domikia.cachedSnapshotJson", "domikia.cachedChargerRowsJson",
            "domikia.cachedHomeRowsJson", "domikia.cachedAutomationsJson"
        ] {
            defaults.removeObject(forKey: key)
        }
        ProtectedCacheStore.clearAll()
        KeychainSecretStore.write("accessToken", value: "")
        KeychainSecretStore.write("refreshToken", value: "")
        DomikiaKeychainCrypto.shared.deleteDeviceKeys()
        activeModelFileUrl = nil
        VehicleStagePreviewCache.invalidateAndClear()
        if let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: cacheBase.appendingPathComponent("domikia_models", isDirectory: true))
        }
        appleFeatures?.endAllActivitiesForIsolation()
    }

    private func refreshSessionSingleFlight() async -> Bool {
        if let existing = refreshTask {
            return await existing.value
        }
        let task = Task { await doRefresh() }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func doRefresh() async -> Bool {
        guard !demoMode else { return false }
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        let rt = refreshToken
        guard !rt.isEmpty else { return false }
        do {
            let next = try await api.refresh(baseUrl: endpoints.getBaseUrl(), currentRefreshToken: rt, liveFence: fence)
            guard pGen == pairGen, !next.accessToken.isEmpty, !next.refreshToken.isEmpty else {
                return false
            }
            accessToken = next.accessToken
            refreshToken = next.refreshToken
            api.setTokens(access: accessToken, refresh: refreshToken)
            let savedRefresh = KeychainSecretStore.write("refreshToken", value: refreshToken)
            let savedAccess = KeychainSecretStore.write("accessToken", value: accessToken)
            if !savedRefresh || !savedAccess {
                if canShowLiveError(entryModeGen: mGen, entryPairGen: pGen) {
                    lastError = "令牌持久化失败，重启后可能需重新配对"
                    toastSeq += 1
                }
                return false
            }
            return canShowLiveError(entryModeGen: mGen, entryPairGen: pGen)
        } catch let apiErr as ApiError {
            if pGen == pairGen && api.isSessionRevokedCode(apiErr.code) {
                let showUI = canShowLiveError(entryModeGen: mGen, entryPairGen: pGen)
                unpairLocal()
                if showUI {
                    lastError = "设备会话已被撤销，请重新配对"
                    toastSeq += 1
                }
            }
            return false
        } catch {
            return false
        }
    }

    // MARK: - Sync & WebSocket Stream

    public func syncAll(includeMeters: Bool = false, userInitiated: Bool = false) async {
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        guard isPaired, !demoMode else { return }
        if !userInitiated && endpoints.getLabel() == "离线" && rawSnapshotObj != nil {
            return
        }
        loading = true
        defer { loading = false }

        do {
            let base = endpoints.getBaseUrl()
            let snapData = try await api.fetchSnapshotRaw(baseUrl: base, liveFence: fence)
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
            if let obj = try? JSONSerialization.jsonObject(with: snapData) as? [String: Any] {
                rawSnapshotObj = obj
                _snapshot = parseSnapshotDict(obj)
                ProtectedCacheStore.write("snapshot.json", data: snapData)
                appleFeatures?.syncChargingLiveActivity(snapshot: _snapshot)
            }

            if includeMeters || _chargerRows.isEmpty {
                let chgData = try await api.fetchMeterRaw(baseUrl: base, alias: "charger", liveFence: fence)
                guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
                _chargerRows = parseMeterRows(from: chgData)
                ProtectedCacheStore.write("charger_rows.json", data: chgData)

                let homeData = try await api.fetchMeterRaw(baseUrl: base, alias: "home", liveFence: fence)
                guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
                _homeRows = parseMeterRows(from: homeData)
                ProtectedCacheStore.write("home_rows.json", data: homeData)
            }

            Task {
                guard !self.demoMode, pGen == self.pairGen, mGen == self.modeGen else { return }
                guard let autoData = try? await self.api.fetchAutomationsRaw(baseUrl: base, liveFence: fence),
                      pGen == self.pairGen, mGen == self.modeGen, !self.demoMode else { return }
                let parsed = parseAutomations(from: autoData)
                self._automations = parsed.rules
                self._automationRuns = parsed.runs
                ProtectedCacheStore.write("automations.json", data: autoData)
            }

            Task {
                guard !self.demoMode, pGen == self.pairGen, mGen == self.modeGen else { return }
                guard let st = try? await self.api.fetchActionKeyStatus(baseUrl: base, liveFence: fence),
                      pGen == self.pairGen, mGen == self.modeGen, !self.demoMode, !st.actionKeyPolicy.isEmpty else { return }
                self._actionKeyPolicy = st.actionKeyPolicy
                self.actionKeyVersion = st.actionKeyVersion
                self.defaults.set(self._actionKeyPolicy, forKey: "domikia.actionKeyPolicy")
                self.defaults.set(self.actionKeyVersion, forKey: "domikia.actionKeyVersion")
            }

            Task {
                guard !self.demoMode, pGen == self.pairGen, mGen == self.modeGen else { return }
                await self.syncActiveModelPack(baseUrl: base, pGen: pGen, mGen: mGen, fence: fence)
            }

            lastError = ""
        } catch let apiErr as ApiError {
            guard pGen == pairGen else { return }
            if api.isSessionRevokedCode(apiErr.code) {
                let showUI = canShowLiveError(entryModeGen: mGen, entryPairGen: pGen)
                unpairLocal()
                if showUI {
                    lastError = "设备未授权或已被撤销，请重新配对"
                    toastSeq += 1
                }
            } else if canShowLiveError(entryModeGen: mGen, entryPairGen: pGen) && (userInitiated || rawSnapshotObj == nil) {
                lastError = formatErr(apiErr, fallback: "同步失败")
                toastSeq += 1
            }
        } catch {
            guard canShowLiveError(entryModeGen: mGen, entryPairGen: pGen) else { return }
            if userInitiated || rawSnapshotObj == nil {
                lastError = formatErr(error, fallback: "同步失败")
                toastSeq += 1
            }
        }
    }

    private func syncActiveModelPack(baseUrl: String, pGen: Int, mGen: Int, fence: LiveFence) async {
        guard !demoMode, pGen == pairGen, mGen == modeGen else { return }
        guard let raw = try? await api.fetchModelsRaw(baseUrl: baseUrl, liveFence: fence),
              !demoMode, pGen == pairGen, mGen == modeGen else { return }
        let packs = parseModelPacks(from: raw)
        guard let pack = packs.first(where: { $0.availablePlatforms.contains("ios") && ($0.category.isEmpty || $0.category == "mobility") }) else {
            return
        }
        guard let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let safeToken = { (s: String) -> Bool in
            !s.isEmpty && !s.contains("..") && s.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil
        }
        guard safeToken(pack.id), safeToken(pack.version) else { return }
        let expectedSha = (pack.assetSha256["usdz"] ?? "").lowercased()
        guard expectedSha.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { return }
        let modelDir = cacheBase.appendingPathComponent("domikia_models", isDirectory: true).standardizedFileURL
        try? FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let localURL = modelDir.appendingPathComponent("\(pack.id)-\(pack.version).usdz").standardizedFileURL
        guard localURL.path.hasPrefix(modelDir.path + "/") else { return }
        var hasValidLocal = false
        if FileManager.default.fileExists(atPath: localURL.path),
           let cachedBytes = try? Data(contentsOf: localURL),
           sha256Hex(cachedBytes) == expectedSha {
            hasValidLocal = true
        } else {
            try? FileManager.default.removeItem(at: localURL)
        }
        if !hasValidLocal {
            guard let bytes = try? await api.downloadModelAssetRaw(baseUrl: baseUrl, modelId: pack.id, platform: "ios", liveFence: fence),
                  !demoMode, pGen == pairGen, mGen == modeGen, !bytes.isEmpty, bytes.count <= 64 * 1024 * 1024,
                  sha256Hex(bytes) == expectedSha else { return }
            let tmpURL = modelDir.appendingPathComponent(".\(pack.id)-\(pack.version).tmp")
            defer { try? FileManager.default.removeItem(at: tmpURL) }
            try? bytes.write(to: tmpURL, options: .atomic)
            try? FileManager.default.moveItem(at: tmpURL, to: localURL)
        }
        guard !demoMode, pGen == pairGen, mGen == modeGen else { return }
        activeModelFileUrl = localURL
        activeModelCamera = pack.camera
        activeModelParts = pack.parts
    }

    private func buildStreamQuery() -> String {
        guard let mods = rawSnapshotObj?["modules"] as? [String: Any] else { return "" }
        let keys = ["vehicle.primary", "charger.primary", "energy.summary", "room.entertainment", "room.living_room"]
        var parts: [String] = []
        for k in keys {
            if let m = jsonDict(mods[k]) {
                let rev = jsonInt(m, "rev", fallback: 0)
                if rev > 0 {
                    parts.append("\(k):\(rev)")
                }
            }
        }
        guard !parts.isEmpty else { return "" }
        let joined = parts.joined(separator: ",")
        let encoded = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? joined
        return "?cursors=\(encoded)"
    }

    private func disposeSocket() {
        wsGen += 1
        pingTask?.cancel()
        pingTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        if let old = wsTask {
            wsTask = nil
            old.cancel(with: .goingAway, reason: nil)
        }
        wsConnected = false
    }

    public func connectStream() async {
        guard !demoMode, isPaired, wsWantConnected else { return }
        if endpoints.getLabel() == "离线" {
            scheduleReconnect()
            return
        }
        disposeSocket()
        let gen = wsGen
        let base = endpoints.getBaseUrl()
        let wsUrl = endpoints.buildWsUrl(baseUrl: base, query: buildStreamQuery())
        let httpAuthUrl = "\(base)/v1/stream"

        do {
            let fence = LiveFence(modeEpoch: modeGen, pairEpoch: pairGen)
            let task = try api.openStream(wsUrl: wsUrl, httpAuthUrl: httpAuthUrl, listener: GenStreamListener(store: self, gen: gen), liveFence: fence)
            guard gen == wsGen, wsWantConnected else {
                task.cancel(with: .goingAway, reason: nil)
                return
            }
            wsTask = task
            pingTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(25))
                    guard !Task.isCancelled, let self, gen == self.wsGen, self.wsConnected else { break }
                    try? await self.wsTask?.send(.string("{\"type\":\"ping\"}"))
                }
            }
        } catch {
            if gen == wsGen && wsWantConnected {
                scheduleReconnect()
            }
        }
    }

    public func closeStream() {
        wsWantConnected = false
        disposeSocket()
    }

    private func scheduleReconnect() {
        guard !demoMode, isPaired, wsWantConnected, reconnectTask == nil else { return }
        let delays = [5, 15, 30, 60]
        let delaySec = delays[min(wsReconnectFailures, delays.count - 1)]
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySec))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.reconnectStreamWithProbe()
        }
    }

    private func reconnectStreamWithProbe() async {
        defer {
            if isPaired && wsWantConnected && !wsConnected && reconnectTask == nil {
                scheduleReconnect()
            }
        }
        guard !wsTaskRunning else { return }
        wsTaskRunning = true
        defer { wsTaskRunning = false }

        guard isPaired, wsWantConnected, !wsConnected else { return }
        wsReconnectFailures += 1
        let prevBase = endpoints.getBaseUrl()
        await probeNetwork()
        guard isPaired, wsWantConnected else { return }
        if endpoints.getLabel() == "离线" {
            scheduleReconnect()
            return
        }
        if endpoints.getBaseUrl() != prevBase || wsReconnectFailures >= 2 {
            await syncAll(includeMeters: false)
            guard isPaired, wsWantConnected else { return }
        }
        await connectStream()
    }

    fileprivate func handleStreamStatus(gen: Int, connected: Bool) {
        guard gen == wsGen else { return }
        wsConnected = connected
        if connected {
            wsReconnectFailures = 0
        } else if wsWantConnected && !demoMode {
            scheduleReconnect()
        }
    }

    fileprivate func handleStreamFrame(gen: Int, frameText: String) {
        guard gen == wsGen,
              let data = frameText.data(using: .utf8),
              let rec = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let ftype = jsonStr(rec, "type")
        if ftype == "pong" { return }
        if ftype == "resync_required" {
            Task { await syncAll(includeMeters: false) }
            return
        }
        if ftype == "command_update" {
            let cmd = jsonDict(rec["command"])
            let msg = jsonStr(cmd, "message")
            if !msg.isEmpty {
                statusBanner = msg
                lastError = ""
                toastSeq += 1
            }
            return
        }
        if ftype == "patch" {
            applyPatchFrame(rec)
        }
    }

    private func applyPatchFrame(_ frame: [String: Any]) {
        guard var root = rawSnapshotObj,
              var mods = root["modules"] as? [String: Any] else {
            Task { await syncAll(includeMeters: false) }
            return
        }
        let modId = jsonStr(frame, "module")
        let allowedModules: Set<String> = ["vehicle.primary", "charger.primary", "energy.summary", "room.entertainment", "room.living_room"]
        guard allowedModules.contains(modId),
              var modObj = mods[modId] as? [String: Any],
              var dataObj = modObj["data"] as? [String: Any] else {
            Task { await syncAll(includeMeters: false) }
            return
        }

        if let removed = frame["removed"] as? [Any], !removed.isEmpty {
            Task { await syncAll(includeMeters: false) }
            return
        }

        modObj["rev"] = jsonInt(frame, "rev", fallback: jsonInt(modObj, "rev"))
        let ctrlFallback = jsonInt(frame, "ctrlRev", fallback: jsonInt(modObj, "controlRev"))
        modObj["controlRev"] = jsonInt(frame, "controlRev", fallback: ctrlFallback)

        if let changed = frame["changed"] as? [String: Any] {
            for (k, v) in changed {
                if k == "stale" {
                    modObj["stale"] = v
                } else {
                    dataObj[k] = v
                }
            }
        }
        modObj["data"] = dataObj
        mods[modId] = modObj
        root["modules"] = mods
        rawSnapshotObj = root
        _snapshot = parseSnapshotDict(root)

        if let serialized = try? JSONSerialization.data(withJSONObject: root) {
            ProtectedCacheStore.write("snapshot.json", data: serialized)
        }
        appleFeatures?.syncChargingLiveActivity(snapshot: _snapshot)
    }

    // MARK: - Commands & Action Key Rotation

    public func expectedControlRev(for resourceId: String) -> Int {
        switch resourceId {
        case "vehicle.primary": return snapshot.vehicle.controlRev
        case "charger.primary": return snapshot.charger.controlRev
        case "room.entertainment": return snapshot.entertainment.controlRev
        case "room.living_room": return snapshot.livingRoom.controlRev
        default: return 0
        }
    }

    public func isL3Action(resourceId: String, actionId: String) -> Bool {
        (resourceId == "charger.primary" && actionId == "guest_allow")
            || (resourceId == "vehicle.primary" && actionId == "sentry_off")
    }

    private func authTitleForAction(resourceId: String, actionId: String) -> String {
        if resourceId == "vehicle.primary" && actionId == "sentry_off" {
            return "确认关闭哨兵守护"
        }
        if resourceId == "charger.primary" && actionId == "guest_allow" {
            return "确认放行访客充电"
        }
        return "Face ID 高危操作确认"
    }

    private func scheduleCompleteClear() {
        completeClearTask?.cancel()
        completeClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2400))
            guard !Task.isCancelled, let self else { return }
            self.completedActionLabel = ""
        }
    }

    @discardableResult
    public func upgradeActionKeyToBiometric(authTitle: String = "激活 Face ID 高危控车密钥") async throws -> Bool {
        guard isPaired, !demoMode else { return false }
        let entryModeGen = modeGen
        let entryPairGen = pairGen
        let fence = LiveFence(modeEpoch: entryModeGen, pairEpoch: entryPairGen)
        func ensureActive() throws {
            guard !demoMode, entryModeGen == modeGen, entryPairGen == pairGen, isPaired else {
                throw ApiError(status: 0, code: "demo_mode_aborted", message: "已切换为演示模式或未配对，已取消密钥升级")
            }
        }
        let base = endpoints.getBaseUrl()
        let remote = try await api.fetchActionKeyStatus(baseUrl: base, liveFence: fence)
        try ensureActive()
        if remote.actionKeyPolicy == "biometric_v2" {
            if let existingBioHash = DomikiaKeychainCrypto.shared.existingBioActionPubHashHex(),
               existingBioHash == remote.actionPubHash {
                DomikiaKeychainCrypto.shared.deleteLegacyActionKey()
                _actionKeyPolicy = remote.actionKeyPolicy
                actionKeyVersion = remote.actionKeyVersion
                defaults.set(_actionKeyPolicy, forKey: "domikia.actionKeyPolicy")
                defaults.set(actionKeyVersion, forKey: "domikia.actionKeyVersion")
                return true
            }
            throw ApiError(status: 0, code: "biometric_key_invalidated", message: "Face ID 高危密钥已失效或变更，请前往设置取消配对后重新配对")
        }
        guard remote.actionKeyPolicy == "legacy" else {
            throw ApiError(status: 0, code: "unsupported_key_policy", message: "当前密钥策略不支持升级，请重新配对")
        }

        let bioPub = try DomikiaKeychainCrypto.shared.exportBioActionPublicKeyBase64()
        let bioHash = try DomikiaKeychainCrypto.shared.getBioActionPubHashHex()

        let ch = try await api.requestActionKeyChallenge(baseUrl: base, newActionPub: bioPub, liveFence: fence)
        try ensureActive()
        let nowSec = Int(Date().timeIntervalSince1970)
        guard !ch.challengeId.isEmpty,
              !ch.nonce.isEmpty,
              ch.newPubHash == bioHash,
              ch.oldKeyVersion == remote.actionKeyVersion,
              ch.expiresAt > nowSec,
              !hasControlNewline(ch.challengeId, _deviceId, ch.newPubHash, ch.nonce) else {
            throw ApiError(status: 0, code: "challenge_mismatch", message: "换键挑战校验失败，已拒绝签名")
        }
        let sigs = try await DomikiaKeychainCrypto.shared.signActionKeyRotation(
            challengeId: ch.challengeId,
            deviceId: _deviceId,
            newPubHash: ch.newPubHash,
            oldKeyVersion: ch.oldKeyVersion,
            nonce: ch.nonce,
            expiresAt: ch.expiresAt,
            enrolledPubHash: remote.actionPubHash,
            allowLegacyOldKey: true,
            authTitle: authTitle
        )
        try ensureActive()
        let updated = try await api.commitActionKeyRotation(
            baseUrl: base,
            challengeId: ch.challengeId,
            newActionPub: bioPub,
            oldSignature: sigs.oldSignature,
            newSignature: sigs.newSignature,
            liveFence: fence
        )
        DomikiaKeychainCrypto.shared.deleteLegacyActionKey()
        try ensureActive()
        _actionKeyPolicy = updated.actionKeyPolicy
        actionKeyVersion = updated.actionKeyVersion
        defaults.set(_actionKeyPolicy, forKey: "domikia.actionKeyPolicy")
        defaults.set(actionKeyVersion, forKey: "domikia.actionKeyVersion")
        statusBanner = "已升级至 Face ID 硬件高危密钥"
        toastSeq += 1
        return true
    }

    public func triggerActionKeyUpgradeManual() async {
        guard !demoMode else { return }
        let mGen = modeGen
        let pGen = pairGen
        busyAction = true
        lastError = ""
        defer { busyAction = false }
        do {
            _ = try await upgradeActionKeyToBiometric(authTitle: "升级 Face ID 高危密钥")
        } catch {
            if canShowLiveError(entryModeGen: mGen, entryPairGen: pGen) {
                lastError = formatErr(error, fallback: "硬件密钥升级失败")
                toastSeq += 1
            }
        }
    }

    @discardableResult
    public func sendCommand(
        resourceId: String,
        actionId: String,
        paramsJson: String = "{}",
        isL3HighRisk: Bool = false,
        pinnedControlRev: Int? = nil,
        pinnedPlugCycleId: String? = nil
    ) async -> CommandResult? {
        completeClearTask?.cancel()
        let requireL3 = isL3HighRisk || isL3Action(resourceId: resourceId, actionId: actionId)
        pendingActionKey = "\(resourceId):\(actionId)"
        pendingActionLabel = describePendingAction(resourceId: resourceId, actionId: actionId)
        completedActionLabel = ""
        busyAction = true
        lastError = ""
        defer { busyAction = false }

        if demoMode {
            let demoEntryGen = modeGen
            try? await Task.sleep(for: .milliseconds(680))
            guard demoMode, modeGen == demoEntryGen else {
                pendingActionKey = ""
                pendingActionLabel = ""
                return nil
            }
            let msg = applyDemoCommand(&demoSnapshot, resourceId: resourceId, actionId: actionId, paramsJson: paramsJson)
            demoSnapshot.epoch = "demo_\(Int(Date().timeIntervalSince1970 * 1000))"
            demoSnapshot.generatedAt = Int(Date().timeIntervalSince1970)
            HapticEngine.trigger(.confirm)
            pendingActionKey = ""
            pendingActionLabel = ""
            completedActionLabel = msg
            scheduleCompleteClear()
            var out = CommandResult()
            out.commandId = "demo_\(Int(Date().timeIntervalSince1970 * 1000))"
            out.resourceId = resourceId
            out.actionId = actionId
            out.status = "ok"
            out.message = msg
            return out
        }

        let entryModeGen = modeGen
        let entryPairGen = pairGen
        let fence = LiveFence(modeEpoch: entryModeGen, pairEpoch: entryPairGen)
        func ensureLiveAllowed() throws {
            guard !demoMode, entryModeGen == modeGen, entryPairGen == pairGen, isPaired else {
                throw ApiError(status: 0, code: "demo_mode_aborted", message: "已切换为演示模式或未配对，已取消本次控制")
            }
        }

        let base = endpoints.getBaseUrl()
        let idemKey = "ios_\(randomBase64Url(byteCount: 12))"
        let expectedRev = expectedControlRev(for: resourceId)
        let plugCycleId = resourceId == "charger.primary" ? _snapshot.charger.plugCycleId : ""
        if (pinnedControlRev != nil && pinnedControlRev != expectedRev) ||
           (pinnedPlugCycleId != nil && pinnedPlugCycleId != plugCycleId) {
            HapticEngine.trigger(.failure)
            pendingActionKey = ""
            pendingActionLabel = ""
            completedActionLabel = ""
            lastError = "设备或插枪状态在确认期间已变化，请重新确认"
            toastSeq += 1
            return nil
        }

        func runOnce() async throws -> CommandResult {
            try ensureLiveAllowed()
            var challengeId = ""
            var actionSig = ""
            if requireL3 {
                if _actionKeyPolicy != "biometric_v2" {
                    _ = try await upgradeActionKeyToBiometric(authTitle: "激活 Face ID 高危密钥")
                    try ensureLiveAllowed()
                }
                let ch = try await api.requestChallenge(
                    baseUrl: base,
                    resourceId: resourceId,
                    actionId: actionId,
                    paramsJson: paramsJson,
                    expectedControlRev: expectedRev,
                    plugCycleId: plugCycleId,
                    idemKey: idemKey,
                    liveFence: fence
                )
                try ensureLiveAllowed()
                let localHash = canonicalParamsSha256Hex(from: paramsJson)
                let nowSec = Int(Date().timeIntervalSince1970)
                guard !ch.challengeId.isEmpty,
                      !ch.nonce.isEmpty,
                      ch.paramsHash == localHash,
                      ch.expectedControlRev == expectedRev,
                      ch.plugCycleId == plugCycleId,
                      ch.expiresAt > nowSec,
                      !hasControlNewline(ch.challengeId, _deviceId, resourceId, actionId, ch.paramsHash, ch.plugCycleId, idemKey, ch.nonce) else {
                    throw ApiError(status: 0, code: "challenge_mismatch", message: "服务端高危挑战与本地操作不一致，已拒绝签名")
                }
                challengeId = ch.challengeId
                actionSig = try await DomikiaKeychainCrypto.shared.signL3Challenge(
                    challengeId: ch.challengeId,
                    deviceId: _deviceId,
                    resourceId: resourceId,
                    actionId: actionId,
                    paramsHash: ch.paramsHash,
                    expectedControlRev: ch.expectedControlRev,
                    plugCycleId: ch.plugCycleId,
                    idemKey: idemKey,
                    nonce: ch.nonce,
                    authTitle: authTitleForAction(resourceId: resourceId, actionId: actionId)
                )
            }
            try ensureLiveAllowed()
            return try await api.executeCommand(
                baseUrl: base,
                resourceId: resourceId,
                actionId: actionId,
                paramsJson: paramsJson,
                expectedControlRev: expectedRev,
                plugCycleId: plugCycleId,
                idemKey: idemKey,
                challengeId: challengeId,
                actionSignature: actionSig,
                requireSignature: requireL3,
                liveFence: fence
            )
        }

        do {
            let res: CommandResult
            do {
                res = try await runOnce()
            } catch let inner as ApiError where inner.code == "action_key_upgrade_required" && requireL3 {
                try ensureLiveAllowed()
                _ = try await upgradeActionKeyToBiometric(authTitle: "升级 Face ID 密钥后重试")
                try ensureLiveAllowed()
                res = try await runOnce()
            }
            guard !demoMode, entryModeGen == modeGen, entryPairGen == pairGen else {
                pendingActionKey = ""
                pendingActionLabel = ""
                completedActionLabel = ""
                return nil
            }
            let hapticKind: HapticKind = (res.status == "confirmed" || res.status == "ok")
                ? .success
                : ((res.status == "rejected" || res.status == "uncertain") ? .failure : .tick)
            HapticEngine.trigger(hapticKind)
            pendingActionKey = ""
            pendingActionLabel = ""
            completedActionLabel = res.message.isEmpty ? "指令已执行" : res.message
            scheduleCompleteClear()
            lastError = ""
            Task { await syncAll(includeMeters: false) }
            return res
        } catch {
            HapticEngine.trigger(.failure)
            pendingActionKey = ""
            pendingActionLabel = ""
            completedActionLabel = ""
            if !demoMode && entryModeGen == modeGen && entryPairGen == pairGen {
                lastError = formatErr(error, fallback: "执行失败")
                toastSeq += 1
            }
            return nil
        }
    }

    // MARK: - Automations

    public func syncAutomations(showToastOnErr: Bool = false) async {
        guard !demoMode, isPaired else { return }
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        do {
            let raw = try await api.fetchAutomationsRaw(baseUrl: endpoints.getBaseUrl(), liveFence: fence)
            guard pGen == pairGen, mGen == modeGen, !demoMode, isPaired else { return }
            let parsed = parseAutomations(from: raw)
            _automations = parsed.rules
            _automationRuns = parsed.runs
            ProtectedCacheStore.write("automations.json", data: raw)
        } catch {
            if showToastOnErr && pGen == pairGen && mGen == modeGen && !demoMode {
                lastError = formatErr(error, fallback: "读取自动化规则失败")
                toastSeq += 1
            }
        }
    }

    @discardableResult
    public func saveAutomationRule(_ rule: AutomationRule, isCreate: Bool) async -> Bool {
        var mutableRule = rule
        if demoMode {
            var next = demoAutomations
            if isCreate || mutableRule.id.isEmpty {
                mutableRule.id = "demo_\(Int(Date().timeIntervalSince1970 * 1000))"
                next.insert(mutableRule, at: 0)
            } else if let idx = next.firstIndex(where: { $0.id == mutableRule.id }) {
                next[idx] = mutableRule
            } else {
                next.insert(mutableRule, at: 0)
            }
            demoAutomations = next
            statusBanner = isCreate ? "演示模式：已创建规则「\(mutableRule.name)」" : "演示模式：已更新规则「\(mutableRule.name)」"
            toastSeq += 1
            HapticEngine.trigger(.confirm)
            return true
        }
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        do {
            let payload = serializeAutomationRule(mutableRule)
            let base = endpoints.getBaseUrl()
            if isCreate || mutableRule.id.isEmpty {
                _ = try await api.createAutomationRaw(baseUrl: base, payload: payload, liveFence: fence)
            } else {
                _ = try await api.updateAutomationRaw(baseUrl: base, ruleId: mutableRule.id, payload: payload, liveFence: fence)
            }
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return false }
            await syncAutomations()
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return false }
            statusBanner = isCreate ? "已创建规则「\(mutableRule.name)」" : "已保存规则「\(mutableRule.name)」"
            toastSeq += 1
            HapticEngine.trigger(.confirm)
            return true
        } catch {
            if pGen == pairGen && mGen == modeGen && !demoMode {
                lastError = formatErr(error, fallback: "保存规则失败")
                toastSeq += 1
            }
            return false
        }
    }

    public func toggleAutomationRule(ruleId: String, enabled: Bool) async {
        if demoMode {
            if let idx = demoAutomations.firstIndex(where: { $0.id == ruleId }) {
                demoAutomations[idx].enabled = enabled
            }
            HapticEngine.trigger(.tick)
            return
        }
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        do {
            _ = try await api.toggleAutomationRaw(baseUrl: endpoints.getBaseUrl(), ruleId: ruleId, enabled: enabled, liveFence: fence)
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
            await syncAutomations()
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
            HapticEngine.trigger(.tick)
        } catch {
            if pGen == pairGen && mGen == modeGen && !demoMode {
                lastError = formatErr(error, fallback: "切换规则状态失败")
                toastSeq += 1
            }
        }
    }

    @discardableResult
    public func deleteAutomationRule(ruleId: String) async -> Bool {
        if demoMode {
            demoAutomations.removeAll { $0.id == ruleId }
            statusBanner = "演示模式：已删除规则"
            toastSeq += 1
            HapticEngine.trigger(.confirm)
            return true
        }
        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        do {
            _ = try await api.deleteAutomationRaw(baseUrl: endpoints.getBaseUrl(), ruleId: ruleId, liveFence: fence)
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return false }
            await syncAutomations()
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return false }
            statusBanner = "已删除自动化规则"
            toastSeq += 1
            HapticEngine.trigger(.confirm)
            return true
        } catch {
            if pGen == pairGen && mGen == modeGen && !demoMode {
                lastError = formatErr(error, fallback: "删除规则失败")
                toastSeq += 1
            }
            return false
        }
    }

    public func runAutomationRule(_ rule: AutomationRule, dryRun: Bool) async {
        if demoMode {
            let summary = executeDemoAutomation(&demoSnapshot, rule: rule, dryRun: dryRun)
            let nowSec = Int(Date().timeIntervalSince1970)
            if !dryRun {
                demoSnapshot.epoch = "demo_\(Int(Date().timeIntervalSince1970 * 1000))"
                demoSnapshot.generatedAt = nowSec
            }
            var run = AutomationRun()
            run.id = Int(Date().timeIntervalSince1970 * 1000)
            run.ruleId = rule.id
            run.ruleName = rule.name
            run.triggerSource = dryRun ? "dry_run" : "manual"
            run.status = dryRun ? "dry_ok" : "ok"
            run.summary = summary
            run.executedAt = nowSec
            demoAutomationRuns = [run] + Array(demoAutomationRuns.prefix(29))
            if let idx = demoAutomations.firstIndex(where: { $0.id == rule.id }) {
                demoAutomations[idx].lastStatus = run.status
                demoAutomations[idx].lastMessage = summary
                if !dryRun {
                    demoAutomations[idx].lastTriggeredAt = nowSec
                }
            }
            statusBanner = dryRun ? "演练完成：\(summary)" : "已执行「\(rule.name)」"
            toastSeq += 1
            HapticEngine.trigger(.success)
            return
        }

        let pGen = pairGen
        let mGen = modeGen
        let fence = LiveFence(modeEpoch: mGen, pairEpoch: pGen)
        busyAction = true
        defer { busyAction = false }
        do {
            let raw = try await api.runAutomationRaw(baseUrl: endpoints.getBaseUrl(), ruleId: rule.id, dryRun: dryRun, liveFence: fence)
            guard pGen == pairGen, mGen == modeGen, !demoMode else { return }
            let rec = (try? JSONSerialization.jsonObject(with: raw) as? [String: Any]) ?? [:]
            statusBanner = jsonStr(rec, "summary", fallback: dryRun ? "演练完成" : "规则已执行")
            toastSeq += 1
            HapticEngine.trigger(.success)
            await syncAutomations()
            if !dryRun && pGen == pairGen && mGen == modeGen && !demoMode {
                Task { await syncAll(includeMeters: false) }
            }
        } catch {
            if pGen == pairGen && mGen == modeGen && !demoMode {
                lastError = formatErr(error, fallback: dryRun ? "演练失败" : "执行规则失败")
                toastSeq += 1
                HapticEngine.trigger(.failure)
            }
        }
    }

    // MARK: - Error Formatting

    private func formatErr(_ error: Error, fallback: String) -> String {
        if let apiErr = error as? ApiError {
            return apiErr.message
        }
        if let cryptoErr = error as? DomikiaCryptoError, let desc = cryptoErr.errorDescription {
            return desc
        }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            switch nsErr.code {
            case NSURLErrorTimedOut:
                return "暂时连不上家庭网关（当前展示缓存）"
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "家庭网关暂不可达（当前展示缓存）"
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "网络连接异常，请确认当前网络后再试"
            default:
                break
            }
        }
        let msg = error.localizedDescription
        return msg.isEmpty ? fallback : msg
    }
}
