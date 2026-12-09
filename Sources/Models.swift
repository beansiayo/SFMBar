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

enum LandingProtocol: String, Codable, CaseIterable {
    case socks5 = "socks"
    case http = "http"
    case shadowsocks = "shadowsocks"
    case vless = "vless"

    var displayName: String {
        switch self {
        case .socks5: return "SOCKS5"
        case .http: return "HTTP"
        case .shadowsocks: return "Shadowsocks"
        case .vless: return "VLESS"
        }
    }
}

struct HotkeyShortcut: Codable, Equatable {
    static let cmdMask: UInt32 = 0x0100      // Carbon cmdKey
    static let shiftMask: UInt32 = 0x0200    // Carbon shiftKey
    static let optionMask: UInt32 = 0x0800   // Carbon optionKey
    static let controlMask: UInt32 = 0x1000  // Carbon controlKey

    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultToggleProxy = HotkeyShortcut(keyCode: 35, carbonModifiers: optionMask | cmdMask)      // ⌥⌘P
    static let defaultOpenDiagnostics = HotkeyShortcut(keyCode: 2, carbonModifiers: optionMask | cmdMask)   // ⌥⌘D

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= controlMask }
        if flags.contains(.option) { m |= optionMask }
        if flags.contains(.shift) { m |= shiftMask }
        if flags.contains(.command) { m |= cmdMask }
        return m
    }

    var displayString: String {
        var s = ""
        if (carbonModifiers & Self.controlMask) != 0 { s += "⌃" }
        if (carbonModifiers & Self.optionMask) != 0 { s += "⌥" }
        if (carbonModifiers & Self.shiftMask) != 0 { s += "⇧" }
        if (carbonModifiers & Self.cmdMask) != 0 { s += "⌘" }
        s += Self.keyLabel(for: keyCode)
        return s
    }

    static func isFunctionKey(_ code: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        return fKeys.contains(code)
    }

    static func keyLabel(for code: UInt32) -> String {
        switch code {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return "Key\(code)"
        }
    }
}

struct LandingProxyConfig: Codable, Equatable {
    var enabled: Bool = false
    var proto: LandingProtocol = .socks5
    var server: String = ""
    var port: Int = 1080
    var username: String = ""
    var password: String = ""
    var method: String = "aes-256-gcm"
    var uuid: String = ""
    var tlsEnabled: Bool = true
    var sni: String = ""

    var isValidEndpoint: Bool {
        let host = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, port > 0, port <= 65535 else { return false }
        switch proto {
        case .socks5, .http:
            return true
        case .shadowsocks:
            return !method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .vless:
            return !uuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

    var autoFailover: Bool {
        get { defaults.object(forKey: "autoFailover") == nil ? true : defaults.bool(forKey: "autoFailover") }
        set { defaults.set(newValue, forKey: "autoFailover") }
    }

    var globalHotkeysEnabled: Bool {
        get { defaults.object(forKey: "globalHotkeysEnabled") == nil ? true : defaults.bool(forKey: "globalHotkeysEnabled") }
        set { defaults.set(newValue, forKey: "globalHotkeysEnabled") }
    }

    var toggleProxyShortcut: HotkeyShortcut? {
        get {
            guard defaults.object(forKey: "toggleProxyShortcut") != nil else {
                return .defaultToggleProxy
            }
            guard let data = defaults.data(forKey: "toggleProxyShortcut"), !data.isEmpty else {
                return nil
            }
            return try? JSONDecoder().decode(HotkeyShortcut.self, from: data)
        }
        set {
            if let v = newValue, let data = try? JSONEncoder().encode(v) {
                defaults.set(data, forKey: "toggleProxyShortcut")
            } else {
                defaults.set(Data(), forKey: "toggleProxyShortcut")
            }
        }
    }

    var openDiagnosticsShortcut: HotkeyShortcut? {
        get {
            guard defaults.object(forKey: "openDiagnosticsShortcut") != nil else {
                return .defaultOpenDiagnostics
            }
            guard let data = defaults.data(forKey: "openDiagnosticsShortcut"), !data.isEmpty else {
                return nil
            }
            return try? JSONDecoder().decode(HotkeyShortcut.self, from: data)
        }
        set {
            if let v = newValue, let data = try? JSONEncoder().encode(v) {
                defaults.set(data, forKey: "openDiagnosticsShortcut")
            } else {
                defaults.set(Data(), forKey: "openDiagnosticsShortcut")
            }
        }
    }

    var landingProxy: LandingProxyConfig {
        get {
            guard let data = defaults.data(forKey: "landingProxyConfig"),
                  let cfg = try? JSONDecoder().decode(LandingProxyConfig.self, from: data) else {
                return LandingProxyConfig()
            }
            return cfg
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: "landingProxyConfig")
            }
        }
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

    var customDirectApps: [String] {
        get { defaults.stringArray(forKey: "customDirectApps") ?? [] }
        set { defaults.set(newValue, forKey: "customDirectApps") }
    }

    var customProxyApps: [String] {
        get { defaults.stringArray(forKey: "customProxyApps") ?? [] }
        set { defaults.set(newValue, forKey: "customProxyApps") }
    }

    var lastAppliedDirectApps: [String] {
        get { defaults.stringArray(forKey: "lastAppliedDirectApps") ?? [] }
        set { defaults.set(newValue, forKey: "lastAppliedDirectApps") }
    }

    var lastAppliedProxyApps: [String] {
        get { defaults.stringArray(forKey: "lastAppliedProxyApps") ?? [] }
        set { defaults.set(newValue, forKey: "lastAppliedProxyApps") }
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
