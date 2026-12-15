import Foundation

// MARK: - Minimal Zero-Dependency Test Harness

private var passedCount = 0
private var failedMessages: [String] = []

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if condition() {
        passedCount += 1
    } else {
        let msg = "FAIL [\(file):\(line)]: \(message)"
        failedMessages.append(msg)
        fputs("\(msg)\n", stderr)
    }
}

private func makeSampleSingBoxConfig() -> [String: Any] {
    return [
        "log": ["level": "info"],
        "dns": [
            "strategy": "prefer_ipv4",
            "independent_cache": true,
            "servers": [
                ["type": "local", "tag": "local"],
                ["type": "udp", "tag": "remote", "server": "1.1.1.1"],
                ["type": "udp", "tag": "cn", "server": "223.5.5.5"],
                ["type": "https", "tag": "remote-doh", "server": "1.1.1.1", "detour": "🚀节点选择"],
                ["type": "fakeip", "tag": "fakeip", "inet4_range": "198.18.0.0/15"]
            ],
            "rules": [
                ["query_type": ["AAAA"], "action": "predefined", "rcode": "NOERROR"],
                ["rule_set": ["geosite-cn"], "server": "cn"],
                ["query_type": ["A"], "domain_suffix": ["example.org"], "server": "fakeip"]
            ],
            "final": "remote-doh"
        ],
        "inbounds": [
            [
                "type": "tun",
                "tag": "tun-in",
                "address": ["172.19.0.1/30"],
                "auto_route": true,
                "route_exclude_address": ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
            ],
            [
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": 7891
            ]
        ],
        "outbounds": [
            ["type": "direct", "tag": "DIRECT"],
            ["type": "selector", "tag": "🚀节点选择", "outbounds": ["NodeA", "NodeB", "DIRECT"]],
            ["type": "selector", "tag": "🤖AI网站", "outbounds": ["NodeA", "NodeB"]],
            ["type": "socks", "tag": "NodeA", "server": "203.0.113.10", "server_port": 1080],
            ["type": "socks", "tag": "NodeB", "server": "203.0.113.11", "server_port": 1080]
        ],
        "route": [
            "auto_detect_interface": true,
            "default_domain_resolver": ["server": "cn"],
            "rules": [
                ["action": "sniff"],
                ["protocol": "dns", "action": "hijack-dns"],
                ["action": "route", "clash_mode": "关闭代理", "outbound": "DIRECT"],
                ["action": "route", "clash_mode": "全局代理", "outbound": "🚀节点选择"]
            ],
            "rule_set": [
                [
                    "type": "remote",
                    "tag": "geosite-cn",
                    "format": "binary",
                    "url": "https://example.com/geosite-cn.srs",
                    "download_detour": "🚀节点选择"
                ]
            ],
            "final": "🚀节点选择"
        ],
        "experimental": [
            "clash_api": [
                "external_controller": "127.0.0.1:9999",
                "secret": "old-secret"
            ],
            "cache_file": [
                "enabled": true,
                "store_rdrc": true
            ]
        ]
    ]
}

// MARK: - Test Cases

private func testSemVerComparison() {
    expect(SingBoxBackend.compareSemVer("1.14.8", "1.14.9") < 0, "1.14.8 < 1.14.9")
    expect(SingBoxBackend.compareSemVer("v1.1.4", "1.1.4") == 0, "v1.1.4 == 1.1.4")
    expect(SingBoxBackend.compareSemVer("1.2.0", "1.10.0") < 0, "1.2.0 < 1.10.0")
    expect(SingBoxBackend.compareSemVer("2.0", "1.99.99") > 0, "2.0 > 1.99.99")
}

private func testSubscriptionUsageParsing() {
    let backend = SingBoxBackend.shared
    let parsed = backend.parseSubscriptionUserInfo("upload=1073741824; download=2147483648; total=10737418240; expire=1800000000")
    expect(parsed != nil, "valid subscription-userinfo parses")
    expect(parsed?.upload == 1_073_741_824, "upload bytes match")
    expect(parsed?.download == 2_147_483_648, "download bytes match")
    expect(parsed?.total == 10_737_418_240, "total bytes match")
    expect(parsed?.remaining == 7_516_192_768, "remaining bytes match")
    expect(abs((parsed?.usedFraction ?? 0) - 0.3) < 0.001, "usedFraction is 0.3")
    expect(backend.parseSubscriptionUserInfo("garbage=abc") == nil, "invalid header returns nil")
}

private func testPrepareNativeConfig() {
    let backend = SingBoxBackend.shared
    let raw = makeSampleSingBoxConfig()
    guard let data = backend.prepareNativeConfig(raw, applyOptimizations: false),
          let cfg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        expect(false, "prepareNativeConfig returned valid JSON")
        return
    }

    let log = cfg["log"] as? [String: Any]
    expect(log?["level"] as? String == "warn", "log level normalized to warn")

    let exp = cfg["experimental"] as? [String: Any]
    let clash = exp?["clash_api"] as? [String: Any]
    expect(clash?["external_controller"] as? String == "127.0.0.1:9090", "clash_api port normalized to 9090")
    expect((clash?["secret"] as? String ?? "nonempty").isEmpty, "clash_api secret cleared")

    let cf = exp?["cache_file"] as? [String: Any]
    expect(cf?["store_rdrc"] == nil, "deprecated store_rdrc removed")

    let dns = cfg["dns"] as? [String: Any]
    expect(dns?["independent_cache"] == nil, "deprecated independent_cache removed")

    let inbounds = cfg["inbounds"] as? [[String: Any]] ?? []
    let tun = inbounds.first { ($0["type"] as? String) == "tun" }
    let excl = tun?["route_exclude_address"] as? [String] ?? []
    expect(!excl.contains("172.16.0.0/12"), "conflicting 172.16.0.0/12 split out")
    expect(excl.contains("172.16.0.0/15") && excl.contains("172.20.0.0/14"), "split private ranges present")

    var rawWithHTTPClient = raw
    if var route = rawWithHTTPClient["route"] as? [String: Any],
       var rsList = route["rule_set"] as? [[String: Any]], !rsList.isEmpty {
        rsList[0]["http_client"] = "default"
        route["rule_set"] = rsList
        rawWithHTTPClient["route"] = route
    }
    if let data2 = backend.prepareNativeConfig(rawWithHTTPClient, applyOptimizations: false),
       let cfg2 = try? JSONSerialization.jsonObject(with: data2) as? [String: Any],
       let route2 = cfg2["route"] as? [String: Any],
       let rs2 = (route2["rule_set"] as? [[String: Any]])?.first {
        expect(rs2["download_detour"] == nil, "conflicting download_detour stripped when http_client present")
    } else {
        expect(false, "prepareNativeConfig stripped conflicting download_detour")
    }
}

private func testIPv6PolicyModes() {
    let backend = SingBoxBackend.shared
    let raw = makeSampleSingBoxConfig()

    // 1. followConfig -> unchanged
    let followed = backend.applyIPv6PolicyObject(raw, mode: .followConfig)
    let followedInb = (followed["inbounds"] as? [[String: Any]])?.first
    expect((followedInb?["address"] as? [String]) == ["172.19.0.1/30"], "followConfig preserves TUN address")

    // 2. preferIPv6 -> adds IPv6 TUN, fe80::/10 exclude, fakeip inet6_range, removes AAAA block, upgrades fakeip rule
    let v6 = backend.applyIPv6PolicyObject(raw, mode: .preferIPv6)
    let v6Tun = (v6["inbounds"] as? [[String: Any]])?.first
    let v6Addrs = v6Tun?["address"] as? [String] ?? []
    let v6Excl = v6Tun?["route_exclude_address"] as? [String] ?? []
    expect(v6Addrs.contains(where: { $0.contains(":") }), "preferIPv6 adds IPv6 TUN CIDR")
    expect(v6Excl.contains("fe80::/10"), "preferIPv6 excludes fe80::/10")
    expect(!v6Excl.contains("fc00::/7"), "preferIPv6 does not exclude fc00::/7 (would break FakeIP v6)")

    let v6Dns = v6["dns"] as? [String: Any]
    expect(v6Dns?["strategy"] as? String == "prefer_ipv6", "dns.strategy set to prefer_ipv6")
    let v6Fakeip = (v6Dns?["servers"] as? [[String: Any]])?.first { ($0["type"] as? String) == "fakeip" }
    expect(v6Fakeip?["inet6_range"] as? String == "fc00::/18", "fakeip inet6_range injected")
    let v6Rules = v6Dns?["rules"] as? [[String: Any]] ?? []
    let hasBlockAAAA = v6Rules.contains { ($0["query_type"] as? [String]) == ["AAAA"] && ($0["action"] as? String) == "predefined" }
    expect(!hasBlockAAAA, "AAAA block rule removed when IPv6 enabled")
    let fakeRule = v6Rules.first { ($0["server"] as? String) == "fakeip" }
    expect((fakeRule?["query_type"] as? [String]) == ["A", "AAAA"], "fakeip rule upgraded to A+AAAA")

    // 3. disabled (ipv4_only) starting from v6 -> cleanly reverts everything
    let v4 = backend.applyIPv6PolicyObject(v6, mode: .disabled)
    let v4Tun = (v4["inbounds"] as? [[String: Any]])?.first
    let v4Addrs = v4Tun?["address"] as? [String] ?? []
    expect(!v4Addrs.contains(where: { $0.contains(":") }), "ipv4_only strips IPv6 TUN CIDR")
    let v4Dns = v4["dns"] as? [String: Any]
    expect(v4Dns?["strategy"] as? String == "ipv4_only", "dns.strategy set to ipv4_only")
    let v4Fakeip = (v4Dns?["servers"] as? [[String: Any]])?.first { ($0["type"] as? String) == "fakeip" }
    expect(v4Fakeip?["inet6_range"] == nil, "ipv4_only strips fakeip inet6_range")
    let v4Rules = v4Dns?["rules"] as? [[String: Any]] ?? []
    expect((v4Rules.first?["query_type"] as? [String]) == ["AAAA"], "ipv4_only inserts AAAA NOERROR rule at top")
}

private func testLocalDNSReplacementSkipsOverseas() {
    let backend = SingBoxBackend.shared
    let raw = makeSampleSingBoxConfig()
    guard let prepared = backend.prepareNativeConfig(raw, applyOptimizations: false),
          let effectiveData = backend.buildEffectiveActiveConfigData(from: prepared, ipv6Override: .followConfig, landingOverride: LandingProxyConfig()),
          let eff = try? JSONSerialization.jsonObject(with: effectiveData) as? [String: Any],
          let dns = eff["dns"] as? [String: Any],
          let servers = dns["servers"] as? [[String: Any]] else {
        expect(false, "buildEffectiveActiveConfigData returned valid config")
        return
    }
    let localSrv = servers.first { ($0["tag"] as? String) == "local" }
    expect(localSrv?["type"] as? String == "udp", "local DNS converted to direct UDP to avoid macOS mDNSResponder loop")
    expect(localSrv?["server"] as? String == "223.5.5.5", "local DNS prefers domestic cn UDP (223.5.5.5) over 1.1.1.1")
}

private func testCustomRulesIdempotencyAndAIRouting() {
    let backend = SingBoxBackend.shared
    let raw = makeSampleSingBoxConfig()

    let once = backend.applyCustomRulesObject(
        raw,
        directDomains: ["internal.example.cn"],
        proxyDomains: ["custom-proxy.example.com", "claude.ai"],
        prevDirect: [],
        prevProxy: [],
        directApps: ["WeChat"],
        proxyApps: ["codex", "Cursor"],
        prevDirectApps: [],
        prevProxyApps: []
    )
    let twice = backend.applyCustomRulesObject(
        once,
        directDomains: ["internal.example.cn"],
        proxyDomains: ["custom-proxy.example.com", "claude.ai"],
        prevDirect: ["internal.example.cn"],
        prevProxy: ["custom-proxy.example.com", "claude.ai"],
        directApps: ["WeChat"],
        proxyApps: ["codex", "Cursor"],
        prevDirectApps: ["WeChat"],
        prevProxyApps: ["codex", "Cursor"]
    )

    let rules1 = ((once["route"] as? [String: Any])?["rules"] as? [[String: Any]]) ?? []
    let rules2 = ((twice["route"] as? [String: Any])?["rules"] as? [[String: Any]]) ?? []
    expect(rules1.count == rules2.count, "applyCustomRulesObject is idempotent (no duplicate rules on re-apply)")

    let aiRuleExists = rules2.contains { ($0["outbound"] as? String) == "🤖AI网站" && (($0["domain_suffix"] as? [String])?.contains("claude.ai") == true) }
    expect(aiRuleExists, "AI domain claude.ai routed to 🤖AI网站 group")

    let generalProxyExists = rules2.contains { ($0["outbound"] as? String) == "🚀节点选择" && (($0["domain_suffix"] as? [String])?.contains("custom-proxy.example.com") == true) }
    expect(generalProxyExists, "non-AI domain routed to 🚀节点选择")

    // Clearing rules removes previously injected rules cleanly
    let cleared = backend.applyCustomRulesObject(
        twice,
        directDomains: [],
        proxyDomains: [],
        prevDirect: ["internal.example.cn"],
        prevProxy: ["custom-proxy.example.com", "claude.ai"],
        directApps: [],
        proxyApps: [],
        prevDirectApps: ["WeChat"],
        prevProxyApps: ["codex", "Cursor"]
    )
    let baseRulesCount = ((raw["route"] as? [String: Any])?["rules"] as? [[String: Any]])?.count ?? 0
    let clearedCount = ((cleared["route"] as? [String: Any])?["rules"] as? [[String: Any]])?.count ?? 0
    expect(clearedCount == baseRulesCount, "clearing custom rules restores original route rule count (\(clearedCount) == \(baseRulesCount))")
}

private func testTailLogReaderUTF8AndBounds() {
    let tmp = NSTemporaryDirectory() + "sfmbar-test-log-\(UUID().uuidString).log"
    defer { try? FileManager.default.removeItem(atPath: tmp) }

    var lines: [String] = []
    for i in 1...4000 {
        lines.append("+0800 2026-12-15 14:00:00 WARN [\(i)] 测试中文日志边界处理 🇸🇬新加坡节点 line-\(i)")
    }
    let content = lines.joined(separator: "\n")
    try? content.write(toFile: tmp, atomically: true, encoding: .utf8)

    guard let tail = SingBoxBackend.readLogTail(atPath: tmp, maxBytes: 8_192, maxLines: 50) else {
        expect(false, "readLogTail returned content")
        return
    }
    let tailLines = tail.split(separator: "\n")
    expect(tailLines.count == 50, "readLogTail capped at 50 lines (got \(tailLines.count))")
    expect(tailLines.last?.contains("line-4000") == true, "readLogTail includes final line-4000")
    expect(tailLines.first?.contains("line-3951") == true, "readLogTail starts cleanly at line-3951")
}

private func testProxyTrafficTracker() {
    var tracker = ProxyTrafficTracker()
    let sample1 = [
        MinimalConnectionItem(id: "c1", chains: ["NodeA", "🚀节点选择"], upload: 1000, download: 5000),
        MinimalConnectionItem(id: "c2", chains: ["DIRECT"], upload: 99_999, download: 888_888),
        MinimalConnectionItem(id: "c3", chains: ["REJECT"], upload: 500, download: 500)
    ]
    let d1 = tracker.consume(sample1)
    expect(d1.up == 0 && d1.down == 0, "first baseline sample yields 0 delta")

    let sample2 = [
        MinimalConnectionItem(id: "c1", chains: ["NodeA", "🚀节点选择"], upload: 2500, download: 9000),
        MinimalConnectionItem(id: "c2", chains: ["DIRECT"], upload: 500_000, download: 9_000_000),
        MinimalConnectionItem(id: "c4", chains: ["NodeB", "🤖AI网站"], upload: 400, download: 1200)
    ]
    let d2 = tracker.consume(sample2)
    expect(d2.up == 1900, "proxy-only upload delta is 1500 + 400 = 1900 (got \(d2.up))")
    expect(d2.down == 5200, "proxy-only download delta is 4000 + 1200 = 5200 (got \(d2.down))")

    tracker.reset()
    let d3 = tracker.consume(sample2)
    expect(d3.up == 0 && d3.down == 0, "after reset, first sample re-baselines to 0")
}

private func testKernelLogErrorAnalyzer() {
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "Z yyyy-MM-dd HH:mm:ss"

    let now = Date()
    let recent = df.string(from: now.addingTimeInterval(-10))
    let stale = df.string(from: now.addingTimeInterval(-300))

    let log = """
    \(recent) ERROR [1 2s] connection: open connection to api.anthropic.com:443 using outbound/vless[🇸🇬AWS新加坡01]: read tcp: connection reset by peer
    \(recent) ERROR [2 3s] connection: open connection to www.google.com:443 using outbound/vless[🇸🇬AWS新加坡01]: dial tcp: i/o timeout
    \(recent) ERROR [3 1s] connection: open connection to x.com:443 using outbound/vless[🇸🇬AWS新加坡01]: read tcp: connection reset by peer
    \(recent) ERROR [4 0ms] connection: open connection to ads.example.com:443 using outbound/block[REJECT]: operation not permitted
    \(recent) ERROR [5 0ms] connection: open connection to cn.example.com:443 using outbound/direct[DIRECT]: connection reset by peer
    \(stale) ERROR [6 2s] connection: open connection to old.example.com:443 using outbound/vless[🇸🇬AWS新加坡01]: connection reset by peer
    """

    let counts = KernelLogErrorAnalyzer.countRecentNodeErrors(logText: log, now: now, windowSeconds: 45)
    expect(counts["🇸🇬AWS新加坡01"] == 3, "counts 3 recent proxy errors for 🇸🇬AWS新加坡01 (got \(counts["🇸🇬AWS新加坡01"] ?? 0))")
    expect(counts["REJECT"] == nil, "ignores REJECT block errors")
    expect(counts["DIRECT"] == nil, "ignores DIRECT errors")
}

private func testWrapperSingBoxPathExtraction() {
    let wrapper = """
    #!/usr/bin/env bash
    set -euo pipefail
    SING_BOX="/usr/local/libexec/sfmbar-sing-box"
    DATA_DIR="/Users/test/Library/Application Support/SFMBar"
    """
    expect(
        SingBoxBackend.extractSingBoxPath(fromWrapperText: wrapper) == "/usr/local/libexec/sfmbar-sing-box",
        "extracts SING_BOX path from sfmbar-run wrapper"
    )
    expect(
        SingBoxBackend.extractSingBoxPath(fromWrapperText: "SING_BOX='/opt/homebrew/bin/sing-box'\n") == "/opt/homebrew/bin/sing-box",
        "extracts single-quoted SING_BOX path"
    )
    expect(
        SingBoxBackend.extractSingBoxPath(fromWrapperText: "echo hello\n") == nil,
        "returns nil when SING_BOX missing"
    )
}

@main
struct SFMBarTestRunner {
    static func main() {
        // Isolate test profile store in temp dir
        let tmpDir = NSTemporaryDirectory() + "sfmbar-test-data-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: tmpDir + "/configs", withIntermediateDirectories: true)
        setenv("SFMBAR_DATA_DIR", tmpDir, 1)
        defer { try? FileManager.default.removeItem(atPath: tmpDir) }

        testSemVerComparison()
        testSubscriptionUsageParsing()
        testPrepareNativeConfig()
        testIPv6PolicyModes()
        testLocalDNSReplacementSkipsOverseas()
        testCustomRulesIdempotencyAndAIRouting()
        testTailLogReaderUTF8AndBounds()
        testProxyTrafficTracker()
        testKernelLogErrorAnalyzer()
        testWrapperSingBoxPathExtraction()

        if failedMessages.isEmpty {
            print("ALL TESTS PASSED (\(passedCount) assertions)")
            exit(0)
        } else {
            fputs("TESTS FAILED: \(failedMessages.count) failures, \(passedCount) passed\n", stderr)
            exit(1)
        }
    }
}
