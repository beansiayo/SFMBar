import Foundation

// MARK: - Lightweight Clash API Models

struct MinimalConnectionItem: Decodable {
    let id: String
    let chains: [String]?
    let upload: Int64?
    let download: Int64?
}

struct MinimalConnectionsEnvelope: Decodable {
    let connections: [MinimalConnectionItem]?
}

struct TrafficSample: Decodable, Equatable {
    let up: Int64
    let down: Int64
}

// MARK: - Fast Kernel Log Error Analyzer (Pure, Testable)

struct KernelLogErrorAnalyzer {
    private static let failureMarkers = [
        "connection reset by peer",
        "i/o timeout",
        "unexpected eof",
        "broken pipe",
        "no route to host",
        "tls handshake timeout",
        "connection refused"
    ]

    /// Counts recent proxy outbound transport failures per node tag within `windowSeconds` of `now`.
    /// Lines like: `+0800 2026-12-15 14:50:22 ERROR [...] using outbound/vless[NodeA]: read tcp ...: connection reset by peer`
    static func countRecentNodeErrors(
        logText: String,
        now: Date = Date(),
        windowSeconds: TimeInterval = 45
    ) -> [String: Int] {
        guard !logText.isEmpty else { return [:] }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "Z yyyy-MM-dd HH:mm:ss"

        var counts: [String: Int] = [:]
        let cutoff = now.addingTimeInterval(-windowSeconds)

        for rawLine in logText.split(separator: "\n") {
            let line = String(rawLine)
            guard line.contains(" ERROR "), line.contains("using outbound/") else { continue }
            if line.contains("outbound/block[") || line.contains("outbound/direct[") { continue }

            let lower = line.lowercased()
            guard failureMarkers.contains(where: { lower.contains($0) }) else { continue }

            // Parse leading timestamp "+0800 2026-12-15 14:50:22" (25 chars)
            if line.count >= 25 {
                let tsPrefix = String(line.prefix(25))
                if let ts = df.date(from: tsPrefix), ts < cutoff {
                    continue
                }
            }

            guard let startRange = line.range(of: "using outbound/") else { continue }
            let afterOutbound = line[startRange.upperBound...]
            guard let openBracket = afterOutbound.firstIndex(of: "["),
                  let closeBracket = afterOutbound[afterOutbound.index(after: openBracket)...].firstIndex(of: "]") else {
                continue
            }
            let nodeTag = String(afterOutbound[afterOutbound.index(after: openBracket)..<closeBracket])
            guard !nodeTag.isEmpty, nodeTag != "DIRECT", nodeTag != "REJECT" else { continue }
            counts[nodeTag, default: 0] += 1
        }
        return counts
    }
}

// MARK: - Proxy-Only Traffic Delta Tracker (Pure, Testable)

struct ProxyTrafficTracker {
    private(set) var prevBytes: [String: (up: Int64, down: Int64)]? = nil

    mutating func reset() {
        prevBytes = nil
    }

    mutating func consume(_ connections: [MinimalConnectionItem]) -> (up: Int64, down: Int64) {
        var current: [String: (up: Int64, down: Int64)] = [:]
        current.reserveCapacity(connections.count)
        var deltaUp: Int64 = 0
        var deltaDown: Int64 = 0
        let isFirstSample = (prevBytes == nil)

        for c in connections {
            let chains = c.chains ?? []
            if chains.isEmpty || chains.contains("DIRECT") || chains.contains("REJECT") {
                continue
            }
            let up = c.upload ?? 0
            let down = c.download ?? 0
            current[c.id] = (up, down)
            if !isFirstSample {
                if let prev = prevBytes?[c.id] {
                    if up > prev.up { deltaUp += (up - prev.up) }
                    if down > prev.down { deltaDown += (down - prev.down) }
                } else {
                    deltaUp += up
                    deltaDown += down
                }
            }
        }
        prevBytes = current
        return (deltaUp, deltaDown)
    }
}

// MARK: - Async Loopback Clash API & WebSocket Stream Client

final class ClashAPIClient {
    let baseURL: String
    private let wsBaseURL: String
    private let session: URLSession
    private let streamLock = NSLock()
    private var trafficTask: URLSessionWebSocketTask?
    private var trafficStreamToken: UInt64 = 0

    init(baseURL: String = "http://127.0.0.1:9090") {
        self.baseURL = baseURL
        if baseURL.hasPrefix("https://") {
            self.wsBaseURL = "wss://" + baseURL.dropFirst("https://".count)
        } else if baseURL.hasPrefix("http://") {
            self.wsBaseURL = "ws://" + baseURL.dropFirst("http://".count)
        } else {
            self.wsBaseURL = baseURL
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.timeoutIntervalForRequest = 1.5
        cfg.timeoutIntervalForResource = 6.0
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Non-blocking Async HTTP Requests

    func getData(path: String, timeout: TimeInterval = 0.6) async -> Data? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"
        do {
            let (data, _) = try await session.data(for: req)
            return data
        } catch {
            return nil
        }
    }

    func getJSON(path: String, timeout: TimeInterval = 0.6) async -> [String: Any]? {
        guard let data = await getData(path: path, timeout: timeout) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func getMinimalConnections(timeout: TimeInterval = 0.6) async -> [MinimalConnectionItem]? {
        guard let data = await getData(path: "/connections", timeout: timeout),
              let env = try? JSONDecoder().decode(MinimalConnectionsEnvelope.self, from: data) else {
            return nil
        }
        return env.connections ?? []
    }

    @discardableResult
    func send(method: String, path: String, body: [String: Any]? = nil, timeout: TimeInterval = 2.0) async -> Bool {
        guard let url = URL(string: "\(baseURL)\(path)") else { return false }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        if let body = body {
            guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
            req.httpBody = data
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            _ = try await session.data(for: req)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Legacy Sync Bridge (Used Only on Dedicated Background Queues)

    func getJSONSync(path: String, timeout: TimeInterval = 0.6) -> [String: Any]? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"

        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        session.dataTask(with: req) { data, _, _ in
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result = obj
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.2)
        return result
    }

    // MARK: - Persistent WebSocket /traffic Stream (~27 bytes/sec)

    var isTrafficStreamActive: Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        return trafficTask != nil
    }

    func startTrafficStream(
        onSample: @escaping (TrafficSample) -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        guard let url = URL(string: "\(wsBaseURL)/traffic") else { return }

        streamLock.lock()
        trafficTask?.cancel(with: .goingAway, reason: nil)
        trafficStreamToken &+= 1
        let token = trafficStreamToken
        let task = session.webSocketTask(with: url)
        trafficTask = task
        streamLock.unlock()

        task.resume()
        receiveNextTrafficFrame(task: task, token: token, onSample: onSample, onDisconnect: onDisconnect)
    }

    func stopTrafficStream() {
        streamLock.lock()
        trafficStreamToken &+= 1
        let existing = trafficTask
        trafficTask = nil
        streamLock.unlock()
        existing?.cancel(with: .normalClosure, reason: nil)
    }

    private func receiveNextTrafficFrame(
        task: URLSessionWebSocketTask,
        token: UInt64,
        onSample: @escaping (TrafficSample) -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        task.receive { [weak self] result in
            guard let self = self else { return }

            self.streamLock.lock()
            let isCurrent = (self.trafficStreamToken == token)
            self.streamLock.unlock()
            guard isCurrent else { return }

            switch result {
            case .success(let message):
                let data: Data?
                switch message {
                case .string(let s): data = s.data(using: .utf8)
                case .data(let d): data = d
                @unknown default: data = nil
                }
                if let d = data, let sample = try? JSONDecoder().decode(TrafficSample.self, from: d) {
                    onSample(sample)
                }
                self.receiveNextTrafficFrame(task: task, token: token, onSample: onSample, onDisconnect: onDisconnect)

            case .failure:
                self.streamLock.lock()
                let stillCurrent = (self.trafficStreamToken == token)
                if stillCurrent {
                    self.trafficTask = nil
                }
                self.streamLock.unlock()
                if stillCurrent {
                    onDisconnect()
                }
            }
        }
    }
}
