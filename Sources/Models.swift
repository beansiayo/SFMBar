import Cocoa
import Foundation

// MARK: - Appearance & Settings Models

enum IconTheme: String, CaseIterable {
    case network = "network"
    case globe = "globe"
    case paperplane = "paperplane"
    case bolt = "bolt"

    var displayName: String {
        switch self {
        case .network: return "地球网格"
        case .globe: return "实心地球"
        case .paperplane: return "纸飞机"
        case .bolt: return "闪电"
        }
    }

    var onSymbol: String {
        switch self {
        case .network: return "network"
        case .globe: return "globe.fill"
        case .paperplane: return "paperplane.fill"
        case .bolt: return "bolt.fill"
        }
    }

    var offSymbol: String {
        switch self {
        case .network: return "network.slash"
        case .globe: return "globe"
        case .paperplane: return "paperplane"
        case .bolt: return "bolt.slash"
        }
    }
}

enum TrafficDisplayStyle: String, CaseIterable {
    case dots = "dots"
    case alternate = "alternate"
    case dominant = "dominant"
    case split = "split"
    case off = "off"

    var displayName: String {
        switch self {
        case .dots: return "微指示点"
        case .alternate: return "红蓝交替"
        case .dominant: return "主导纯色"
        case .split: return "上下双色"
        case .off: return "关闭"
        }
    }
}

enum SpeedDisplayStyle: String, CaseIterable {
    case off = "off"
    case twoRows = "twoRows"
    case twoRowsCompact = "twoRowsCompact"
    case twoRowsNumeric = "twoRowsNumeric"
    case singleRow = "singleRow"
    case downloadOnly = "downloadOnly"
    case autoTwoRows = "autoTwoRows"

    var displayName: String {
        switch self {
        case .off: return "关闭"
        case .twoRows: return "双行标准"
        case .twoRowsCompact: return "双行极简"
        case .twoRowsNumeric: return "双行纯数值"
        case .singleRow: return "单行合并"
        case .downloadOnly: return "仅下载"
        case .autoTwoRows: return "动态双行"
        }
    }
}

enum IPv6Mode: String, CaseIterable {
    case followConfig = "follow"
    case disabled = "ipv4_only"
    case preferIPv4 = "prefer_ipv4"
    case preferIPv6 = "prefer_ipv6"

    var displayName: String {
        switch self {
        case .followConfig: return "跟随配置"
        case .disabled: return "仅 IPv4"
        case .preferIPv4: return "IPv4 优先"
        case .preferIPv6: return "IPv6 优先"
        }
    }
}

final class AppSettings {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    var iconTheme: IconTheme {
        get { IconTheme(rawValue: defaults.string(forKey: "iconTheme") ?? "") ?? .network }
        set { defaults.set(newValue.rawValue, forKey: "iconTheme") }
    }

    var trafficStyle: TrafficDisplayStyle {
        get { TrafficDisplayStyle(rawValue: defaults.string(forKey: "trafficStyle") ?? "") ?? .dots }
        set { defaults.set(newValue.rawValue, forKey: "trafficStyle") }
    }

    var speedStyle: SpeedDisplayStyle {
        get {
            if let raw = defaults.string(forKey: "speedStyle"),
               let parsed = SpeedDisplayStyle(rawValue: raw) {
                return parsed
            }
            return defaults.bool(forKey: "showMenuBarSpeed") ? .twoRows : .off
        }
        set {
            defaults.set(newValue.rawValue, forKey: "speedStyle")
            defaults.set(newValue != .off, forKey: "showMenuBarSpeed")
        }
    }

    var showMenuBarSpeed: Bool {
        speedStyle != .off
    }

    var trafficThresholdKB: Int {
        get {
            let v = defaults.integer(forKey: "trafficThresholdKB")
            return v > 0 ? v : 1
        }
        set { defaults.set(newValue, forKey: "trafficThresholdKB") }
    }

    var autoOptimizeConfig: Bool {
        get { defaults.object(forKey: "autoOptimizeConfig") == nil ? true : defaults.bool(forKey: "autoOptimizeConfig") }
        set { defaults.set(newValue, forKey: "autoOptimizeConfig") }
    }

    var autoReloadAfterUpdate: Bool {
        get { defaults.object(forKey: "autoReloadAfterUpdate") == nil ? true : defaults.bool(forKey: "autoReloadAfterUpdate") }
        set { defaults.set(newValue, forKey: "autoReloadAfterUpdate") }
    }

    var autoStartProxyOnLaunch: Bool {
        get { defaults.object(forKey: "autoStartProxyOnLaunch") == nil ? true : defaults.bool(forKey: "autoStartProxyOnLaunch") }
        set { defaults.set(newValue, forKey: "autoStartProxyOnLaunch") }
    }

    /// 0 = disabled, 12 = every 12 hours, 24 = every 24 hours
    var autoUpdateIntervalHours: Int {
        get {
            if defaults.object(forKey: "autoUpdateIntervalHours") == nil { return 12 }
            return defaults.integer(forKey: "autoUpdateIntervalHours")
        }
        set { defaults.set(newValue, forKey: "autoUpdateIntervalHours") }
    }

    var flushOnNetworkChange: Bool {
        get { defaults.object(forKey: "flushOnNetworkChange") == nil ? true : defaults.bool(forKey: "flushOnNetworkChange") }
        set { defaults.set(newValue, forKey: "flushOnNetworkChange") }
    }

    var ipv6Mode: IPv6Mode {
        get { IPv6Mode(rawValue: defaults.string(forKey: "ipv6Mode") ?? "") ?? .followConfig }
        set { defaults.set(newValue.rawValue, forKey: "ipv6Mode") }
    }

    var speedTestURL: String {
        get { defaults.string(forKey: "speedTestURL") ?? "http://cp.cloudflare.com/generate_204" }
        set { defaults.set(newValue, forKey: "speedTestURL") }
    }

    var customDirectDomains: [String] {
        get { defaults.stringArray(forKey: "customDirectDomains") ?? [] }
        set { defaults.set(newValue, forKey: "customDirectDomains") }
    }

    var customProxyDomains: [String] {
        get { defaults.stringArray(forKey: "customProxyDomains") ?? [] }
        set { defaults.set(newValue, forKey: "customProxyDomains") }
    }

    var lastAppliedDirectDomains: [String] {
        get { defaults.stringArray(forKey: "lastAppliedDirectDomains") ?? [] }
        set { defaults.set(newValue, forKey: "lastAppliedDirectDomains") }
    }

    var lastAppliedProxyDomains: [String] {
        get { defaults.stringArray(forKey: "lastAppliedProxyDomains") ?? [] }
        set { defaults.set(newValue, forKey: "lastAppliedProxyDomains") }
    }

    func cachedUsage(for url: String) -> SubscriptionUsageInfo? {
        guard !url.isEmpty,
              let data = defaults.data(forKey: "cachedSubscriptionUsage"),
              let map = try? JSONDecoder().decode([String: SubscriptionUsageInfo].self, from: data) else {
            return nil
        }
        return map[url]
    }

    func saveUsage(_ info: SubscriptionUsageInfo, for url: String) {
        guard !url.isEmpty else { return }
        var map: [String: SubscriptionUsageInfo] = [:]
        if let data = defaults.data(forKey: "cachedSubscriptionUsage"),
           let existing = try? JSONDecoder().decode([String: SubscriptionUsageInfo].self, from: data) {
            map = existing
        }
        map[url] = info
        if let encoded = try? JSONEncoder().encode(map) {
            defaults.set(encoded, forKey: "cachedSubscriptionUsage")
        }
    }
}

struct SubscriptionUsageInfo: Codable {
    let upload: Int64
    let download: Int64
    let total: Int64
    let expire: Int64
    let fetchedAt: Date

    var used: Int64 { max(0, upload) + max(0, download) }
    var remaining: Int64 { total > 0 ? max(0, total - used) : 0 }
    var usedFraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(used) / Double(total)))
    }
    var remainingFraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(remaining) / Double(total)))
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let tb = 1099511627776.0
        let gb = 1073741824.0
        let mb = 1048576.0
        let b = Double(max(0, bytes))
        if b >= tb {
            let v = b / tb
            return abs(v - round(v)) < 0.05 ? String(format: "%.0f TB", v) : String(format: "%.2f TB", v)
        } else if b >= gb {
            let v = b / gb
            return abs(v - round(v)) < 0.05 ? String(format: "%.0f GB", v) : String(format: "%.1f GB", v)
        } else {
            return String(format: "%.0f MB", b / mb)
        }
    }

    var expireDateText: String? {
        guard expire > 0 else { return nil }
        let dt = Date(timeIntervalSince1970: TimeInterval(expire))
        let fmt = DateFormatter()
        fmt.timeZone = TimeZone.current
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: dt)
    }

    var summaryText: String {
        var parts: [String] = []
        if total > 0 {
            parts.append("剩余 \(Self.formatBytes(remaining)) / \(Self.formatBytes(total))")
        } else {
            parts.append("已用 \(Self.formatBytes(used))")
        }
        if let exp = expireDateText {
            parts.append(exp)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Profile & Runtime Models

struct ProfileEntry: Codable {
    let id: String
    var name: String
    var kind: String        // "remote" or "local"
    var fileName: String
    var remoteURL: String
    var lastUpdated: String // UTC "yyyy-MM-dd HH:mm:ss.SSS"
    var isSelected: Bool

    var isRemote: Bool { kind == "remote" && !remoteURL.isEmpty }
    var typeBadge: String { isRemote ? "远程" : "本地" }
}

struct ProxyGroupInfo {
    let name: String
    let now: String
    let all: [String]
}

struct SFMState {
    var ncStatus: String = "Disconnected"
    var mode: String = ""
    var modeList: [String] = []
    var selectors: [ProxyGroupInfo] = []
    var proxiesRaw: [String: [String: Any]] = [:]
    var delays: [String: Int] = [:]

    var isConnected: Bool { ncStatus == "Connected" }
}

final class MenuActionPayload: NSObject {
    let kind: String
    let arg1: String
    let arg2: String
    init(kind: String, arg1: String = "", arg2: String = "") {
        self.kind = kind
        self.arg1 = arg1
        self.arg2 = arg2
    }
}
