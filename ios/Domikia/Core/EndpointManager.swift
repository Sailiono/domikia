import Foundation

public final class EndpointManager: @unchecked Sendable {
    public static let defaultLanUrl = "https://domikia.local:8090"

    private let lock = NSLock()
    private var currentBaseUrl: String = EndpointManager.defaultLanUrl
    private var currentLabel: String = "探测中"
    private var currentLatencyMs: Int = 0
    private let redirectBlocker = NoRedirectDelegate()

    public init() {}

    public static func isLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    public static func isPrivateLanHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
        if isLoopbackHost(host) {
            return true
        }
        let rawParts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard rawParts.count == 4 else {
            return false
        }
        var parts: [Int] = []
        parts.reserveCapacity(4)
        for sub in rawParts {
            guard (1 ... 3).contains(sub.count),
                  sub.allSatisfy({ $0.isASCII && $0.isNumber }),
                  (sub.count == 1 || sub.first != "0"),
                  let val = Int(sub),
                  (0 ... 255).contains(val) else {
                return false
            }
            parts.append(val)
        }
        if parts[0] == 10 { return true }
        if parts[0] == 172 && (16 ... 31).contains(parts[1]) { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 169 && parts[1] == 254 { return true }
        return false
    }

    public static func validateAndNormalizeGatewayUrl(_ raw: String, allowInsecureLanHttp: Bool) -> (url: String?, error: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let comps = URLComponents(string: trimmed),
              let schemeRaw = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(), !host.isEmpty else {
            return (nil, "无效网关地址")
        }
        if comps.user != nil || comps.password != nil || comps.query != nil || comps.fragment != nil {
            return (nil, "网关地址不能包含凭据、查询参数或锚点")
        }
        if !comps.path.isEmpty && comps.path != "/" {
            return (nil, "网关地址不能包含子路径")
        }
        let httpScheme: String
        #if DEBUG
        let effectiveAllowLanHttp = allowInsecureLanHttp
        #else
        let effectiveAllowLanHttp = false
        #endif
        switch schemeRaw {
        case "https":
            httpScheme = "https"
        case "http":
            if !isLoopbackHost(host) && !(effectiveAllowLanHttp && isPrivateLanHost(host)) {
                return (nil, "已禁用非回环明文 HTTP；请使用 HTTPS")
            }
            httpScheme = "http"
        default:
            return (nil, "仅支持 HTTPS 网关地址")
        }
        let hostFmt = host.contains(":") ? "[\(host)]" : host
        if let port = comps.port {
            let isDefault = (httpScheme == "https" && port == 443) || (httpScheme == "http" && port == 80)
            return (isDefault ? "\(httpScheme)://\(hostFmt)" : "\(httpScheme)://\(hostFmt):\(port)", nil)
        }
        return ("\(httpScheme)://\(hostFmt)", nil)
    }

    public static func validateRequestTransport(_ fullUrl: String, allowInsecureLanHttp: Bool) -> (origin: String?, error: String?) {
        let trimmed = fullUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let comps = URLComponents(string: trimmed),
              let schemeRaw = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(), !host.isEmpty else {
            return (nil, "无效网关请求地址")
        }
        if comps.user != nil || comps.password != nil || comps.fragment != nil {
            return (nil, "请求地址不能包含凭据或锚点")
        }
        let normScheme: String
        #if DEBUG
        let effectiveAllowLanHttp = allowInsecureLanHttp
        #else
        let effectiveAllowLanHttp = false
        #endif
        switch schemeRaw {
        case "https", "wss":
            normScheme = "https"
        case "http", "ws":
            if !isLoopbackHost(host) && !(effectiveAllowLanHttp && isPrivateLanHost(host)) {
                return (nil, "已禁用非回环明文 HTTP；请使用 HTTPS")
            }
            normScheme = "http"
        default:
            return (nil, "仅支持 HTTPS / WSS 传输协议")
        }
        let hostFmt = host.contains(":") ? "[\(host)]" : host
        if let port = comps.port {
            let isDefault = (normScheme == "https" && port == 443) || (normScheme == "http" && port == 80)
            return (isDefault ? "\(normScheme)://\(hostFmt)" : "\(normScheme)://\(hostFmt):\(port)", nil)
        }
        return ("\(normScheme)://\(hostFmt)", nil)
    }

    public static func origin(of rawUrl: String) -> String? {
        guard let comps = URLComponents(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        let normScheme = scheme == "wss" ? "https" : (scheme == "ws" ? "http" : scheme)
        let hostFmt = host.contains(":") ? "[\(host)]" : host
        if let port = comps.port {
            let isDefault = (normScheme == "https" && port == 443) || (normScheme == "http" && port == 80)
            return isDefault ? "\(normScheme)://\(hostFmt)" : "\(normScheme)://\(hostFmt):\(port)"
        }
        return "\(normScheme)://\(hostFmt)"
    }

    public func getBaseUrl() -> String {
        lock.withLock { currentBaseUrl }
    }

    public func getLabel() -> String {
        lock.withLock { currentLabel }
    }

    public func getLatencyMs() -> Int {
        lock.withLock { currentLatencyMs }
    }

    public func buildWsUrl(baseUrl: String, query: String) -> String {
        let clean = baseUrl.hasSuffix("/") ? String(baseUrl.dropLast()) : baseUrl
        if clean.hasPrefix("https://") {
            return "wss://\(clean.dropFirst(8))/v1/stream\(query)"
        }
        if clean.hasPrefix("http://") {
            return "ws://\(clean.dropFirst(7))/v1/stream\(query)"
        }
        return "wss://\(clean)/v1/stream\(query)"
    }

    private func probeSingle(id: String, label: String, rawBaseUrl: String, timeoutSec: TimeInterval, allowInsecureLanHttp: Bool) async -> PathProbeResult {
        let validation = Self.validateAndNormalizeGatewayUrl(rawBaseUrl, allowInsecureLanHttp: allowInsecureLanHttp)
        guard let baseUrl = validation.url, let url = URL(string: "\(baseUrl)/v1/healthz") else {
            let cleanFallback = rawBaseUrl.hasSuffix("/") ? String(rawBaseUrl.dropLast()) : rawBaseUrl
            return PathProbeResult(id: id, label: label, baseUrl: cleanFallback, ok: false, latencyMs: 0)
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
        req.httpMethod = "GET"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSec
        cfg.timeoutIntervalForResource = timeoutSec
        let session = URLSession(configuration: cfg, delegate: redirectBlocker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let start = Date()
        do {
            let (_, resp) = try await session.data(for: req)
            let elapsed = max(1, Int((Date().timeIntervalSince(start) * 1000).rounded()))
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            return PathProbeResult(id: id, label: label, baseUrl: baseUrl, ok: ok, latencyMs: elapsed)
        } catch {
            let elapsed = max(1, Int((Date().timeIntervalSince(start) * 1000).rounded()))
            return PathProbeResult(id: id, label: label, baseUrl: baseUrl, ok: false, latencyMs: elapsed)
        }
    }

    public func selectBestEndpoint(customBaseUrl: String, allowInsecureLanHttp: Bool = false) async -> [PathProbeResult] {
        var targets: [(Int, String, String, String, TimeInterval)] = []
        let trimmed = customBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            targets.append((0, "custom", "自定义网关", trimmed, 3.0))
        } else {
            // Only probe LAN default when no explicit gateway URL has been configured.
            targets.append((1, "lan", "局域网默认", EndpointManager.defaultLanUrl, 1.8))
        }

        let ordered = await withTaskGroup(of: (Int, PathProbeResult).self) { group in
            for item in targets {
                group.addTask {
                    let res = await self.probeSingle(id: item.1, label: item.2, rawBaseUrl: item.3, timeoutSec: item.4, allowInsecureLanHttp: allowInsecureLanHttp)
                    return (item.0, res)
                }
            }
            var pairs: [(Int, PathProbeResult)] = []
            for await pair in group {
                pairs.append(pair)
            }
            return pairs.sorted { $0.0 < $1.0 }.map(\.1)
        }

        let chosen = ordered.first(where: \.ok)
        let validatedCustom = !trimmed.isEmpty
            ? Self.validateAndNormalizeGatewayUrl(trimmed, allowInsecureLanHttp: allowInsecureLanHttp).url
            : nil
        lock.withLock {
            if let chosen {
                currentBaseUrl = chosen.baseUrl
                currentLabel = chosen.label
                currentLatencyMs = chosen.latencyMs
            } else {
                if let validatedCustom {
                    currentBaseUrl = validatedCustom
                }
                currentLabel = "离线"
                currentLatencyMs = 0
            }
        }
        return ordered
    }
}
