import Foundation

public final class EndpointManager: @unchecked Sendable {
    public static let defaultLanUrl = "http://domikia.local:8090"

    private let lock = NSLock()
    private var currentBaseUrl: String = EndpointManager.defaultLanUrl
    private var currentLabel: String = "探测中"
    private var currentLatencyMs: Int = 0

    public init() {}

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

    private func probeSingle(id: String, label: String, rawBaseUrl: String, timeoutSec: TimeInterval) async -> PathProbeResult {
        let baseUrl = rawBaseUrl.hasSuffix("/") ? String(rawBaseUrl.dropLast()) : rawBaseUrl
        guard let url = URL(string: "\(baseUrl)/v1/healthz") else {
            return PathProbeResult(id: id, label: label, baseUrl: baseUrl, ok: false, latencyMs: 0)
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
        req.httpMethod = "GET"

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSec
        cfg.timeoutIntervalForResource = timeoutSec
        let session = URLSession(configuration: cfg)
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

    public func selectBestEndpoint(customBaseUrl: String) async -> [PathProbeResult] {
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
                    let res = await self.probeSingle(id: item.1, label: item.2, rawBaseUrl: item.3, timeoutSec: item.4)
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
        lock.withLock {
            if let chosen {
                currentBaseUrl = chosen.baseUrl
                currentLabel = chosen.label
                currentLatencyMs = chosen.latencyMs
            } else {
                if !trimmed.isEmpty {
                    currentBaseUrl = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
                }
                currentLabel = "离线"
                currentLatencyMs = 0
            }
        }
        return ordered
    }
}
