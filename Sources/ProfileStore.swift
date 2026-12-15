import Cocoa
import Foundation

// MARK: - Standalone Native sing-box Service & Profile Store

final class SingBoxBackend {
    static let shared = SingBoxBackend()

    let appDir: String
    let configsDir: String
    let ruleSetsDir: String
    let profilesFile: String
    let activeConfigPath: String
    let cacheDBPath: String
    let logFilePath: String
    let ctlPath = "/usr/local/libexec/sfmbar-ctl"
    let proxyHost = "127.0.0.1"
    let proxyPort = 7891

    var installScriptPath: String {
        if let bundled = Bundle.main.path(forResource: "install_daemon", ofType: "sh"),
           FileManager.default.fileExists(atPath: bundled) {
            return bundled
        }
        return FileManager.default.currentDirectoryPath + "/Scripts/install_daemon.sh"
    }

    var uninstallScriptPath: String {
        if let bundled = Bundle.main.path(forResource: "uninstall_daemon", ofType: "sh"),
           FileManager.default.fileExists(atPath: bundled) {
            return bundled
        }
        return FileManager.default.currentDirectoryPath + "/Scripts/uninstall_daemon.sh"
    }

    private let lock = NSLock()

    private init() {
        let envDir = ProcessInfo.processInfo.environment["SFMBAR_DATA_DIR"]
        let base = (envDir != nil && !envDir!.isEmpty)
            ? envDir!
            : (NSHomeDirectory() + "/Library/Application Support/SFMBar")
        self.appDir = base
        self.configsDir = base + "/configs"
        self.ruleSetsDir = base + "/rule-sets"
        self.profilesFile = base + "/profiles.json"
        self.activeConfigPath = base + "/active.json"
        self.cacheDBPath = base + "/cache.db"
        self.logFilePath = base + "/sing-box.log"
        try? FileManager.default.createDirectory(atPath: configsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: ruleSetsDir, withIntermediateDirectories: true)
    }

    /// Parses `SING_BOX="/path/to/sing-box"` from `/usr/local/libexec/sfmbar-run` or `sfmbar-ctl`.
    static func extractSingBoxPath(fromWrapperText text: String) -> String? {
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("SING_BOX=") else { continue }
            var val = String(line.dropFirst("SING_BOX=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                val = String(val.dropFirst().dropLast())
            }
            if !val.isEmpty { return val }
        }
        return nil
    }

    var singBoxBinaryPath: String? {
        let fm = FileManager.default
        // 1. Inspect the exact binary configured in the installed LaunchDaemon plist (unwrapping sfmbar-run if used)
        let plistPath = "/Library/LaunchDaemons/io.sfmbar.singbox.plist"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let args = plist["ProgramArguments"] as? [String],
           let first = args.first {
            if URL(fileURLWithPath: first).lastPathComponent == "sfmbar-run" {
                if let script = try? String(contentsOfFile: first, encoding: .utf8),
                   let unwrapped = Self.extractSingBoxPath(fromWrapperText: script),
                   fm.isExecutableFile(atPath: unwrapped) {
                    return unwrapped
                }
            } else if fm.isExecutableFile(atPath: first) {
                return first
            }
        }
        // 2. Check sfmbar-ctl for the configured SING_BOX path
        if let ctlText = try? String(contentsOfFile: ctlPath, encoding: .utf8),
           let fromCtl = Self.extractSingBoxPath(fromWrapperText: ctlText),
           fm.isExecutableFile(atPath: fromCtl) {
            return fromCtl
        }
        // 3. Fallback to managed standalone binary, Homebrew, or bundled binary
        var candidates = [
            "/usr/local/libexec/sfmbar-sing-box",
            "/opt/homebrew/bin/sing-box",
            "/usr/local/bin/sing-box"
        ]
        if let bundled = Bundle.main.path(forResource: "sing-box", ofType: nil) {
            candidates.append(bundled)
        }
        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    var brewBinaryPath: String? {
        for candidate in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    func currentKernelVersion() -> String? {
        guard let bin = singBoxBinaryPath else { return nil }
        let res = runProcess(bin, args: ["version"])
        guard res.status == 0 else { return nil }
        let firstLine = res.stdout.split(separator: "\n").first.map(String.init) ?? ""
        // Format: "sing-box version 1.14.8"
        if let range = firstLine.range(of: "version ") {
            let ver = firstLine[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !ver.isEmpty { return ver }
        }
        return nil
    }

    static func compareSemVer(_ a: String, _ b: String) -> Int {
        let parse: (String) -> [Int] = { s in
            let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: "-").first.map(String.init) ?? s
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let pa = parse(a), pb = parse(b)
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va < vb ? -1 : 1 }
        }
        return 0
    }

    func checkKernelUpdate(
        preferProxy: Bool,
        completion: @escaping (_ current: String?, _ latest: String?, _ hasUpdate: Bool, _ error: String?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let current = self.currentKernelVersion()
            guard let url = URL(string: "https://formulae.brew.sh/api/formula/sing-box.json") else {
                DispatchQueue.main.async { completion(current, nil, false, "地址无效") }
                return
            }

            let modes = preferProxy ? [true, false] : [false, true]
            var latest: String?
            for useProxy in modes {
                let res = self.performSubscriptionRequestSync(url: url, method: "GET", useProxy: useProxy)
                if let http = res.response, http.statusCode == 200,
                   let data = res.data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let versions = obj["versions"] as? [String: Any],
                   let stable = versions["stable"] as? String, !stable.isEmpty {
                    latest = stable
                    break
                }
            }

            guard let latestVer = latest else {
                DispatchQueue.main.async { completion(current, nil, false, "检查失败") }
                return
            }
            let hasUpdate: Bool
            if let cur = current {
                hasUpdate = Self.compareSemVer(cur, latestVer) < 0
            } else {
                hasUpdate = true
            }
            DispatchQueue.main.async {
                completion(current, latestVer, hasUpdate, nil)
            }
        }
    }

    func upgradeKernel(
        preferProxy: Bool,
        completion: @escaping (_ ok: Bool, _ message: String, _ newVersion: String?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let activeBin = self.singBoxBinaryPath ?? ""
            let isHomebrewBin = activeBin.hasPrefix("/opt/homebrew/") || activeBin.hasPrefix("/usr/local/bin/")

            if isHomebrewBin, let brew = self.brewBinaryPath {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: brew)
                p.arguments = ["upgrade", "sing-box"]
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                if preferProxy {
                    let port = self.activeMixedProxyPort()
                    let proxyURL = "http://\(self.proxyHost):\(port)"
                    env["http_proxy"] = proxyURL
                    env["https_proxy"] = proxyURL
                    env["all_proxy"] = "socks5://\(self.proxyHost):\(port)"
                }
                p.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                p.standardOutput = outPipe
                p.standardError = errPipe

                do {
                    try p.run()
                    p.waitUntilExit()
                    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let newVer = self.currentKernelVersion()
                    if p.terminationStatus == 0 {
                        DispatchQueue.main.async { completion(true, "已更新至 v\(newVer ?? "")", newVer) }
                    } else {
                        let line = errStr.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "更新失败"
                        DispatchQueue.main.async { completion(false, line, newVer) }
                    }
                } catch {
                    DispatchQueue.main.async { completion(false, error.localizedDescription, self.currentKernelVersion()) }
                }
                return
            }

            // Standalone managed binary (/usr/local/libexec/sfmbar-sing-box): direct official GitHub Release upgrade
            guard let verURL = URL(string: "https://formulae.brew.sh/api/formula/sing-box.json") else {
                DispatchQueue.main.async { completion(false, "地址无效", self.currentKernelVersion()) }
                return
            }
            let modes = preferProxy ? [true, false] : [false, true]
            var latestVer: String?
            for useProxy in modes {
                let res = self.performSubscriptionRequestSync(url: verURL, method: "GET", useProxy: useProxy)
                if let http = res.response, http.statusCode == 200,
                   let data = res.data,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let versions = obj["versions"] as? [String: Any],
                   let stable = versions["stable"] as? String, !stable.isEmpty {
                    latestVer = stable
                    break
                }
            }
            guard let ver = latestVer else {
                DispatchQueue.main.async { completion(false, "获取最新版本失败", self.currentKernelVersion()) }
                return
            }

            #if arch(arm64)
            let arch = "arm64"
            #else
            let arch = "amd64"
            #endif
            let dlStr = "https://github.com/SagerNet/sing-box/releases/download/v\(ver)/sing-box-\(ver)-darwin-\(arch).tar.gz"
            let tmpDir = NSTemporaryDirectory() + "sfmbar-sb-upg-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: tmpDir) }
            let tarPath = tmpDir + "/sb.tar.gz"

            var downloaded = false
            for useProxy in modes {
                var curlArgs = ["-fsSL", "--max-time", "45"]
                if useProxy {
                    curlArgs.append(contentsOf: ["-x", "http://\(self.proxyHost):\(self.activeMixedProxyPort())"])
                }
                curlArgs.append(contentsOf: [dlStr, "-o", tarPath])
                if self.runProcess("/usr/bin/curl", args: curlArgs).status == 0 {
                    downloaded = true
                    break
                }
            }
            guard downloaded else {
                DispatchQueue.main.async { completion(false, "下载 sing-box v\(ver) 失败", self.currentKernelVersion()) }
                return
            }

            let tarRes = self.runProcess("/usr/bin/tar", args: ["-xzf", tarPath, "-C", tmpDir])
            guard tarRes.status == 0 else {
                DispatchQueue.main.async { completion(false, "解压内核包失败", self.currentKernelVersion()) }
                return
            }
            let extracted = tmpDir + "/sing-box-\(ver)-darwin-\(arch)/sing-box"
            guard FileManager.default.fileExists(atPath: extracted),
                  self.runProcess(extracted, args: ["version"]).status == 0 else {
                DispatchQueue.main.async { completion(false, "内核文件校验失败", self.currentKernelVersion()) }
                return
            }

            let escSrc = extracted.replacingOccurrences(of: "\"", with: "\\\"")
            let shellCmd = "cp -f \\\"\(escSrc)\\\" /usr/local/libexec/sfmbar-sing-box && chown root:wheel /usr/local/libexec/sfmbar-sing-box && chmod 755 /usr/local/libexec/sfmbar-sing-box && /usr/bin/xattr -dr com.apple.quarantine /usr/local/libexec/sfmbar-sing-box 2>/dev/null || true"
            let appleScript = "do shell script \"\(shellCmd)\" with administrator privileges"
            let instRes = self.runProcess("/usr/bin/osascript", args: ["-e", appleScript])
            let newVer = self.currentKernelVersion()
            DispatchQueue.main.async {
                if instRes.status == 0 {
                    completion(true, "已更新至 v\(newVer ?? ver)", newVer)
                } else {
                    completion(false, "授权取消或替换失败", newVer)
                }
            }
        }
    }

    var isDaemonInstalled: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: ctlPath) &&
               (fm.fileExists(atPath: "/Library/LaunchDaemons/io.sfmbar.singbox.plist") ||
                fm.fileExists(atPath: "/etc/sudoers.d/sfmbar-singbox"))
    }

    // MARK: - Shell Helpers

    @discardableResult
    func runProcess(_ path: String, args: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (p.terminationStatus, outStr, errStr)
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    func ctl(_ action: String) -> (ok: Bool, output: String) {
        guard isDaemonInstalled else {
            return (false, "未安装原生内核服务")
        }
        let res = runProcess("/usr/bin/sudo", args: ["-n", ctlPath, action])
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        return (res.status == 0, combined)
    }

    func getDaemonStatus() -> String {
        guard isDaemonInstalled else { return "Disconnected" }
        let res = runProcess("/usr/bin/sudo", args: ["-n", ctlPath, "status"])
        let out = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return out == "Connected" ? "Connected" : "Disconnected"
    }

    func installDaemonInteractively(completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let script = self.installScriptPath
            guard FileManager.default.fileExists(atPath: script) else {
                DispatchQueue.main.async { completion(false, "找不到内置安装脚本") }
                return
            }
            self.syncActiveConfigFromSelected()

            let escaped = script.replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"/bin/bash \\\"\(escaped)\\\"\" with administrator privileges"
            let res = self.runProcess("/usr/bin/osascript", args: ["-e", appleScript])
            DispatchQueue.main.async {
                if res.status == 0 {
                    completion(true, "原生内核服务已安装并启动")
                } else {
                    let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    completion(false, msg.isEmpty ? "授权取消或安装失败" : msg)
                }
            }
        }
    }

    func uninstallDaemonInteractively(completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let script = self.uninstallScriptPath
            guard FileManager.default.fileExists(atPath: script) else {
                DispatchQueue.main.async { completion(false, "找不到内置卸载脚本") }
                return
            }
            let escaped = script.replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"/bin/bash \\\"\(escaped)\\\"\" with administrator privileges"
            let res = self.runProcess("/usr/bin/osascript", args: ["-e", appleScript])
            DispatchQueue.main.async {
                if res.status == 0 {
                    completion(true, "已卸载原生内核服务")
                } else {
                    let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    completion(false, msg.isEmpty ? "授权取消或卸载失败" : msg)
                }
            }
        }
    }

    func parseUTCTimestamp(_ utcStr: String) -> Date? {
        guard !utcStr.isEmpty else { return nil }
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.timeZone = TimeZone(secondsFromGMT: 0)
        for pat in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"] {
            inFmt.dateFormat = pat
            if let dt = inFmt.date(from: utcStr) { return dt }
        }
        return nil
    }

    // MARK: - Profile Storage

    func loadProfiles() -> [ProfileEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: profilesFile)),
              let list = try? JSONDecoder().decode([ProfileEntry].self, from: data) else {
            return []
        }
        return list
    }

    func saveProfiles(_ list: [ProfileEntry]) {
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let data = try? encoder.encode(list) {
            try? data.write(to: URL(fileURLWithPath: profilesFile), options: .atomic)
        }
    }

    func configPath(for entry: ProfileEntry) -> String {
        configsDir + "/" + entry.fileName
    }

    /// Reads at most the last `maxBytes` of a log file using O(1) seek, safe on multi-MB logs and multi-byte UTF-8.
    static func readLogTail(atPath path: String, maxBytes: Int = 65_536, maxLines: Int = 300) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }

        let fileSize: UInt64
        do {
            fileSize = try fh.seekToEnd()
        } catch {
            return nil
        }
        if fileSize == 0 { return "" }

        let cap = UInt64(max(1024, maxBytes))
        let startOffset: UInt64 = fileSize > cap ? (fileSize - cap) : 0
        do {
            try fh.seek(toOffset: startOffset)
        } catch {
            return nil
        }

        let data: Data
        do {
            data = try fh.readToEnd() ?? Data()
        } catch {
            return nil
        }

        var text = String(decoding: data, as: UTF8.self)
        // Drop potentially truncated leading partial line when we seeked past offset 0
        if startOffset > 0, let firstNewline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNewline)...])
        }
        if maxLines > 0 {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > maxLines {
                return lines.suffix(maxLines).joined(separator: "\n")
            }
        }
        return text
    }

    func readKernelLogTail(maxBytes: Int = 65_536, maxLines: Int = 300) -> String? {
        Self.readLogTail(atPath: logFilePath, maxBytes: maxBytes, maxLines: maxLines)
    }

    func logFileSizeBytes() -> UInt64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFilePath),
              let num = attrs[.size] as? NSNumber else {
            return 0
        }
        return num.uint64Value
    }

    @discardableResult
    func syncActiveConfigFromSelected() -> Bool {
        let profiles = loadProfiles()
        guard let selected = profiles.first(where: { $0.isSelected }) ?? profiles.first else {
            return false
        }
        let src = configPath(for: selected)
        guard FileManager.default.fileExists(atPath: src) else { return false }
        do {
            let rawData = try Data(contentsOf: URL(fileURLWithPath: src))
            let finalData = buildEffectiveActiveConfigData(from: rawData) ?? rawData
            try finalData.write(to: URL(fileURLWithPath: activeConfigPath), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func buildEffectiveActiveConfigData(
        from rawData: Data,
        ipv6Override: IPv6Mode? = nil,
        landingOverride: LandingProxyConfig? = nil
    ) -> Data? {
        guard var obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return nil
        }
        let mode = ipv6Override ?? AppSettings.shared.ipv6Mode
        let landing = landingOverride ?? AppSettings.shared.landingProxy
        var modified = false

        if mode != .followConfig {
            obj = applyIPv6PolicyObject(obj, mode: mode)
            modified = true
        }
        if landing.enabled && landing.isValidEndpoint {
            obj = applyLandingProxyObject(obj, landing: landing)
            modified = true
        }
        let s = AppSettings.shared
        if !s.customDirectDomains.isEmpty || !s.customProxyDomains.isEmpty ||
           !s.customDirectApps.isEmpty || !s.customProxyApps.isEmpty ||
           !s.lastAppliedDirectDomains.isEmpty || !s.lastAppliedProxyDomains.isEmpty ||
           !s.lastAppliedDirectApps.isEmpty || !s.lastAppliedProxyApps.isEmpty {
            obj = applyCustomRulesObject(
                obj,
                directDomains: s.customDirectDomains,
                proxyDomains: s.customProxyDomains,
                prevDirect: s.lastAppliedDirectDomains,
                prevProxy: s.lastAppliedProxyDomains,
                directApps: s.customDirectApps,
                proxyApps: s.customProxyApps,
                prevDirectApps: s.lastAppliedDirectApps,
                prevProxyApps: s.lastAppliedProxyApps
            )
            modified = true
        }
        if let patchedRS = resolveBundledLocalRuleSets(obj) {
            obj = patchedRS
            modified = true
        }
        if let patched = replaceLocalDNSForMacOSTUN(obj) {
            obj = patched
            modified = true
        }
        guard modified else { return rawData }
        guard let encoded = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]),
              validateConfigData(encoded).ok else {
            return nil
        }
        return encoded
    }

    static let standardRuleSetURLs: [String: [String]] = [
        "geosite-private": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-private.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs"
        ],
        "geosite-cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs"
        ],
        "geoip-cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geoip@rule-set/geoip-cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs"
        ],
        "geosite-geolocation-!cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-geolocation-!cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs"
        ],
        "geosite-category-ai-!cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-category-ai-!cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ai-!cn.srs"
        ],
        "geosite-category-ads-all": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-category-ads-all.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs"
        ],
        "geosite-apple@cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-apple@cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-apple@cn.srs"
        ],
        "geosite-microsoft@cn": [
            "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-microsoft@cn.srs",
            "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-microsoft@cn.srs"
        ]
    ]

    /// Copies pre-bundled .srs rule-sets from SFMBar.app/Contents/Resources/rule-sets/ into user data dir if missing.
    func seedBundledRuleSetsIfNeeded() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: ruleSetsDir, withIntermediateDirectories: true)
        guard let resURL = Bundle.main.resourceURL else { return }
        let bundledDir = resURL.appendingPathComponent("rule-sets", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(atPath: bundledDir.path) else { return }
        for f in files where f.hasSuffix(".srs") {
            let dst = ruleSetsDir + "/" + f
            if !fm.fileExists(atPath: dst) {
                let src = bundledDir.appendingPathComponent(f).path
                try? fm.copyItem(atPath: src, toPath: dst)
            }
        }
    }

    /// Rewrites remote rule-sets in runtime active.json to local .srs files whenever available,
    /// eliminating startup FATAL failures caused by GitHub 503 or unreachable default nodes on new Macs.
    func resolveBundledLocalRuleSets(_ rawCfg: [String: Any]) -> [String: Any]? {
        seedBundledRuleSetsIfNeeded()
        guard var route = rawCfg["route"] as? [String: Any],
              var ruleSets = route["rule_set"] as? [[String: Any]] else {
            return nil
        }

        let fm = FileManager.default
        var changed = false
        for i in 0..<ruleSets.count {
            guard (ruleSets[i]["type"] as? String) == "remote",
                  let tag = ruleSets[i]["tag"] as? String, !tag.isEmpty else { continue }
            var localCandidate = ruleSetsDir + "/\(tag).srs"
            if !fm.fileExists(atPath: localCandidate),
               let urlStr = ruleSets[i]["url"] as? String,
               let fileName = URL(string: urlStr)?.lastPathComponent,
               fileName.hasSuffix(".srs") {
                localCandidate = ruleSetsDir + "/" + fileName
            }
            if let attrs = try? fm.attributesOfItem(atPath: localCandidate),
               let size = attrs[.size] as? NSNumber, size.intValue > 64 {
                ruleSets[i] = [
                    "type": "local",
                    "tag": tag,
                    "format": "binary",
                    "path": localCandidate
                ]
                changed = true
            }
        }
        guard changed else { return nil }
        route["rule_set"] = ruleSets
        var cfg = rawCfg
        cfg["route"] = route
        return cfg
    }

    /// Quietly refreshes stale (>72h) local .srs rule-sets in background without ever blocking startup.
    func refreshLocalRuleSetsInBackgroundIfNeeded(preferProxy: Bool) {
        DispatchQueue.global(qos: .background).async {
            self.seedBundledRuleSetsIfNeeded()
            let fm = FileManager.default
            let now = Date()
            let staleInterval: TimeInterval = 72 * 3600

            for (tag, urls) in Self.standardRuleSetURLs {
                let dst = self.ruleSetsDir + "/\(tag).srs"
                if let attrs = try? fm.attributesOfItem(atPath: dst),
                   let mod = attrs[.modificationDate] as? Date,
                   let size = attrs[.size] as? NSNumber,
                   size.intValue > 64,
                   now.timeIntervalSince(mod) < staleInterval {
                    continue
                }
                let modes = preferProxy ? [false, true] : [false]
                var updated = false
                for urlStr in urls {
                    guard let url = URL(string: urlStr) else { continue }
                    for useProxy in modes {
                        let res = self.performSubscriptionRequestSync(url: url, method: "GET", useProxy: useProxy)
                        if let http = res.response, http.statusCode == 200,
                           let data = res.data, data.count > 64 {
                            try? data.write(to: URL(fileURLWithPath: dst), options: .atomic)
                            updated = true
                            break
                        }
                    }
                    if updated { break }
                }
            }
        }
    }

    static let aiLandingTag = "SFMBar-AI-Landing"

    func applyLandingProxyObject(_ rawCfg: [String: Any], landing: LandingProxyConfig) -> [String: Any] {
        guard landing.enabled && landing.isValidEndpoint,
              var outbounds = rawCfg["outbounds"] as? [[String: Any]] else {
            return rawCfg
        }

        // Remove previous injected landing outbound if present
        outbounds.removeAll { ($0["tag"] as? String) == Self.aiLandingTag }

        // Find primary transit selector to act as detour (Local -> Transit Node -> Clean Landing -> AI)
        var transitTag: String?
        if let exact = outbounds.first(where: {
            ($0["type"] as? String) == "selector" && (($0["tag"] as? String)?.contains("节点选择") == true)
        }) {
            transitTag = exact["tag"] as? String
        } else if let firstSel = outbounds.first(where: { ($0["type"] as? String) == "selector" }) {
            transitTag = firstSel["tag"] as? String
        }

        let host = landing.server.trimmingCharacters(in: .whitespacesAndNewlines)
        var landingOB: [String: Any] = [
            "type": landing.proto.rawValue,
            "tag": Self.aiLandingTag,
            "server": host,
            "server_port": landing.port
        ]
        if let detour = transitTag, !detour.isEmpty {
            landingOB["detour"] = detour
        }

        switch landing.proto {
        case .socks5:
            landingOB["version"] = "5"
            let u = landing.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = landing.password
            if !u.isEmpty { landingOB["username"] = u }
            if !p.isEmpty { landingOB["password"] = p }
        case .http:
            let u = landing.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = landing.password
            if !u.isEmpty { landingOB["username"] = u }
            if !p.isEmpty { landingOB["password"] = p }
            if landing.tlsEnabled {
                let sni = landing.sni.trimmingCharacters(in: .whitespacesAndNewlines)
                landingOB["tls"] = [
                    "enabled": true,
                    "server_name": sni.isEmpty ? host : sni
                ]
            }
        case .shadowsocks:
            landingOB["method"] = landing.method.trimmingCharacters(in: .whitespacesAndNewlines)
            landingOB["password"] = landing.password
        case .vless:
            landingOB["uuid"] = landing.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
            if landing.tlsEnabled {
                let sni = landing.sni.trimmingCharacters(in: .whitespacesAndNewlines)
                landingOB["tls"] = [
                    "enabled": true,
                    "server_name": sni.isEmpty ? host : sni
                ]
            }
        }

        outbounds.append(landingOB)

        // Bind landing outbound as default in AI selector groups; also expose in primary selector
        var boundToAIGroup = false
        for i in 0..<outbounds.count {
            guard (outbounds[i]["type"] as? String) == "selector",
                  let tag = outbounds[i]["tag"] as? String,
                  var list = outbounds[i]["outbounds"] as? [String] else { continue }
            list.removeAll { $0 == Self.aiLandingTag }
            let upper = tag.uppercased()
            if upper.contains("AI") || upper.contains("OPENAI") || upper.contains("CLAUDE") || upper.contains("GPT") || upper.contains("GEMINI") {
                list.insert(Self.aiLandingTag, at: 0)
                outbounds[i]["outbounds"] = list
                outbounds[i]["default"] = Self.aiLandingTag
                boundToAIGroup = true
            }
        }
        if !boundToAIGroup, let tTag = transitTag {
            for i in 0..<outbounds.count {
                if (outbounds[i]["tag"] as? String) == tTag,
                   var list = outbounds[i]["outbounds"] as? [String] {
                    list.removeAll { $0 == Self.aiLandingTag }
                    list.append(Self.aiLandingTag)
                    outbounds[i]["outbounds"] = list
                    break
                }
            }
        }

        var cfg = rawCfg
        cfg["outbounds"] = outbounds
        return cfg
    }

    func saveAndValidateLandingProxy(
        _ config: LandingProxyConfig,
        completion: @escaping (Bool, String) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            if config.enabled && !config.isValidEndpoint {
                DispatchQueue.main.async { completion(false, "请完整填写落地服务器地址、端口及认证信息") }
                return
            }

            let profiles = self.loadProfiles()
            if config.enabled,
               let selected = profiles.first(where: { $0.isSelected }) ?? profiles.first,
               let rawData = try? Data(contentsOf: URL(fileURLWithPath: self.configPath(for: selected))) {
                guard let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
                    DispatchQueue.main.async { completion(false, "读取当前配置失败") }
                    return
                }
                let patched = self.applyLandingProxyObject(obj, landing: config)
                guard let encoded = try? JSONSerialization.data(withJSONObject: patched, options: [.prettyPrinted]) else {
                    DispatchQueue.main.async { completion(false, "生成链式配置失败") }
                    return
                }
                let chk = self.validateConfigData(encoded)
                guard chk.ok else {
                    DispatchQueue.main.async { completion(false, chk.errorMessage ?? "sing-box 配置校验未通过") }
                    return
                }
            }

            AppSettings.shared.landingProxy = config
            _ = self.syncActiveConfigFromSelected()
            DispatchQueue.main.async {
                completion(true, config.enabled ? "已保存并校验通过，AI 流量将经链式落地转发" : "已关闭 AI 链式落地")
            }
        }
    }

    /// Prevents DNS feedback loops on macOS when system mDNSResponder is pointed at TUN DNS (172.19.0.2):
    /// replaces sing-box's cgo `local` DNS server (which calls mDNSResponder) with a direct UDP upstream IP.
    private func replaceLocalDNSForMacOSTUN(_ rawCfg: [String: Any]) -> [String: Any]? {
        guard var dns = rawCfg["dns"] as? [String: Any],
              var servers = dns["servers"] as? [[String: Any]] else {
            return nil
        }
        let hasLocal = servers.contains { ($0["type"] as? String) == "local" }
        guard hasLocal else { return nil }

        // Prefer a domestic/direct plain UDP DNS already configured in the profile (e.g. cn / 223.5.5.5),
        // skipping overseas resolvers like 1.1.1.1 / 8.8.8.8 that may be blocked or slow for direct node resolution.
        let overseasPublicDNS: Set<String> = ["1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9"]
        var fallbackIP = "223.5.5.5"
        if let cnUDP = servers.first(where: { s in
            let tag = (s["tag"] as? String ?? "").lowercased()
            let addr = s["server"] as? String ?? ""
            return (s["type"] as? String) == "udp"
                && (s["detour"] as? String ?? "").isEmpty
                && !addr.isEmpty && addr != "127.0.0.1"
                && !overseasPublicDNS.contains(addr)
                && (tag.contains("cn") || tag.contains("direct") || tag.contains("domestic"))
        }), let addr = cnUDP["server"] as? String {
            fallbackIP = addr
        } else if let anyDirectUDP = servers.first(where: { s in
            let addr = s["server"] as? String ?? ""
            return (s["type"] as? String) == "udp"
                && (s["detour"] as? String ?? "").isEmpty
                && !addr.isEmpty && addr != "127.0.0.1"
                && !overseasPublicDNS.contains(addr)
        }), let addr = anyDirectUDP["server"] as? String {
            fallbackIP = addr
        }

        for i in 0..<servers.count {
            if (servers[i]["type"] as? String) == "local" {
                var replacement: [String: Any] = [
                    "type": "udp",
                    "server": fallbackIP
                ]
                if let tag = servers[i]["tag"] as? String {
                    replacement["tag"] = tag
                }
                servers[i] = replacement
            }
        }
        dns["servers"] = servers
        var cfg = rawCfg
        cfg["dns"] = dns
        return cfg
    }

    func applyIPv6PolicyObject(_ rawCfg: [String: Any], mode: IPv6Mode) -> [String: Any] {
        guard mode != .followConfig else { return rawCfg }
        var cfg = rawCfg
        let enableIPv6 = (mode == .preferIPv4 || mode == .preferIPv6)

        // 1. TUN inbound IPv6 address & link-local exclusion
        if var inbounds = cfg["inbounds"] as? [[String: Any]] {
            for i in 0..<inbounds.count {
                guard (inbounds[i]["type"] as? String) == "tun" else { continue }
                var addrs = (inbounds[i]["address"] as? [String]) ?? []
                if enableIPv6 {
                    if !addrs.contains(where: { $0.contains(":") }) {
                        addrs.append("fdfe:dcba:9876::1/126")
                    }
                    inbounds[i]["address"] = addrs
                    if var excl = inbounds[i]["route_exclude_address"] as? [String],
                       !excl.contains("fe80::/10") {
                        excl.append("fe80::/10")
                        inbounds[i]["route_exclude_address"] = excl
                    }
                } else {
                    addrs.removeAll { $0.contains(":") }
                    if addrs.isEmpty { addrs = ["172.19.0.1/30"] }
                    inbounds[i]["address"] = addrs
                    if var excl = inbounds[i]["route_exclude_address"] as? [String] {
                        excl.removeAll { $0.contains(":") }
                        inbounds[i]["route_exclude_address"] = excl
                    }
                }
            }
            cfg["inbounds"] = inbounds
        }

        // 2. DNS strategy, FakeIP inet6_range, and AAAA rule handling
        if var dns = cfg["dns"] as? [String: Any] {
            dns["strategy"] = mode.rawValue

            var fakeipTags: Set<String> = []
            if var servers = dns["servers"] as? [[String: Any]] {
                for i in 0..<servers.count {
                    if (servers[i]["type"] as? String) == "fakeip" {
                        if let tag = servers[i]["tag"] as? String {
                            fakeipTags.insert(tag)
                        }
                        if enableIPv6 {
                            if (servers[i]["inet6_range"] as? String ?? "").isEmpty {
                                servers[i]["inet6_range"] = "fc00::/18"
                            }
                        } else {
                            servers[i].removeValue(forKey: "inet6_range")
                        }
                    }
                }
                dns["servers"] = servers
            }

            if var rules = dns["rules"] as? [[String: Any]] {
                let isAAAABlockRule: ([String: Any]) -> Bool = { r in
                    let qt = r["query_type"] as? [String] ?? []
                    let act = r["action"] as? String ?? ""
                    return qt == ["AAAA"] && (act == "predefined" || act == "reject") && r["domain_suffix"] == nil && r["rule_set"] == nil
                }

                if enableIPv6 {
                    rules.removeAll(where: isAAAABlockRule)
                    for i in 0..<rules.count {
                        if let srv = rules[i]["server"] as? String,
                           fakeipTags.contains(srv),
                           let qt = rules[i]["query_type"] as? [String],
                           qt == ["A"] {
                            rules[i]["query_type"] = ["A", "AAAA"]
                        }
                    }
                } else {
                    for i in 0..<rules.count {
                        if let srv = rules[i]["server"] as? String,
                           fakeipTags.contains(srv),
                           let qt = rules[i]["query_type"] as? [String],
                           qt.contains("AAAA") {
                            let filtered = qt.filter { $0 != "AAAA" }
                            rules[i]["query_type"] = filtered.isEmpty ? ["A"] : filtered
                        }
                    }
                    if !rules.contains(where: isAAAABlockRule) {
                        rules.insert(["query_type": ["AAAA"], "action": "predefined", "rcode": "NOERROR"], at: 0)
                    }
                }
                dns["rules"] = rules
            }
            cfg["dns"] = dns
        }

        return cfg
    }

    // MARK: - Config Normalization & Validation

    func prepareNativeConfig(_ rawObj: [String: Any], applyOptimizations: Bool) -> Data? {
        var cfg = rawObj

        // Keep warn log level to prevent high-CPU info logging churn
        var logObj = (cfg["log"] as? [String: Any]) ?? [:]
        logObj["level"] = "warn"
        cfg["log"] = logObj

        // Normalize TUN & ensure 172.19.0.1/30 never collides with 172.16.0.0/12
        if var inbounds = cfg["inbounds"] as? [[String: Any]] {
            for i in 0..<inbounds.count {
                if (inbounds[i]["type"] as? String) == "tun" {
                    if applyOptimizations {
                        if let mtu = inbounds[i]["mtu"] as? Int, mtu > 1500 {
                            inbounds[i]["mtu"] = 1500
                        }
                        inbounds[i]["route_exclude_address"] = [
                            "10.0.0.0/8",
                            "172.16.0.0/15",
                            "172.18.0.0/16",
                            "172.20.0.0/14",
                            "172.24.0.0/13",
                            "192.168.0.0/16",
                            "169.254.0.0/16"
                        ]
                    } else if var excl = inbounds[i]["route_exclude_address"] as? [String],
                              excl.contains("172.16.0.0/12") {
                        excl.removeAll { $0 == "172.16.0.0/12" }
                        excl.append(contentsOf: ["172.16.0.0/15", "172.18.0.0/16", "172.20.0.0/14", "172.24.0.0/13"])
                        inbounds[i]["route_exclude_address"] = excl
                    }
                }
            }
            cfg["inbounds"] = inbounds
        }

        // Ensure Clash API (loopback 9090, no secret) and cache_file path inside SFMBar working dir
        var exp = (cfg["experimental"] as? [String: Any]) ?? [:]
        var clash = (exp["clash_api"] as? [String: Any]) ?? [:]
        clash["external_controller"] = "127.0.0.1:9090"
        clash["secret"] = ""
        exp["clash_api"] = clash

        var cf = (exp["cache_file"] as? [String: Any]) ?? [:]
        cf["enabled"] = true
        cf["path"] = cacheDBPath
        cf["store_fakeip"] = true
        cf.removeValue(forKey: "store_rdrc")
        exp["cache_file"] = cf
        cfg["experimental"] = exp

        // Clean deprecated DNS field on 1.14+
        if var dns = cfg["dns"] as? [String: Any] {
            if applyOptimizations && dns["strategy"] == nil {
                dns["strategy"] = "prefer_ipv4"
            }
            dns.removeValue(forKey: "independent_cache")
            cfg["dns"] = dns
        }

        // Prevent sing-box 1.14 http_client vs deprecated download_detour conflict on rule_sets
        if var route = cfg["route"] as? [String: Any] {
            if var ruleSets = route["rule_set"] as? [[String: Any]] {
                for i in 0..<ruleSets.count {
                    if ruleSets[i]["http_client"] != nil || route["default_http_client"] != nil {
                        ruleSets[i].removeValue(forKey: "download_detour")
                    }
                }
                route["rule_set"] = ruleSets
            }
            if applyOptimizations,
               let dns = cfg["dns"] as? [String: Any],
               let servers = dns["servers"] as? [[String: Any]],
               servers.contains(where: { ($0["tag"] as? String) == "cn" }) {
                if let ddr = route["default_domain_resolver"] as? [String: Any],
                   (ddr["server"] as? String) == "remote" {
                    route["default_domain_resolver"] = ["server": "cn"]
                } else if (route["default_domain_resolver"] as? String) == "remote" {
                    route["default_domain_resolver"] = ["server": "cn"]
                }
            }
            cfg["route"] = route
        }

        if applyOptimizations, var outbounds = cfg["outbounds"] as? [[String: Any]] {
            for i in 0..<outbounds.count {
                if (outbounds[i]["type"] as? String) == "urltest" {
                    outbounds[i]["url"] = AppSettings.shared.speedTestURL
                    outbounds[i]["interval"] = "10m"
                    outbounds[i]["tolerance"] = 80
                    outbounds[i]["idle_timeout"] = "30m"
                }
            }
            cfg["outbounds"] = outbounds
        }

        // Inject user's custom direct & proxy domain + process overrides idempotently
        cfg = applyCustomRulesObject(
            cfg,
            directDomains: AppSettings.shared.customDirectDomains,
            proxyDomains: AppSettings.shared.customProxyDomains,
            prevDirect: AppSettings.shared.lastAppliedDirectDomains,
            prevProxy: AppSettings.shared.lastAppliedProxyDomains,
            directApps: AppSettings.shared.customDirectApps,
            proxyApps: AppSettings.shared.customProxyApps,
            prevDirectApps: AppSettings.shared.lastAppliedDirectApps,
            prevProxyApps: AppSettings.shared.lastAppliedProxyApps
        )

        return try? JSONSerialization.data(withJSONObject: cfg, options: [.prettyPrinted])
    }

    func activeMixedProxyPort() -> Int {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: activeConfigPath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inbounds = obj["inbounds"] as? [[String: Any]] else {
            return proxyPort
        }
        for ib in inbounds {
            let typ = ib["type"] as? String ?? ""
            if typ == "mixed" || typ == "http", let p = ib["listen_port"] as? Int, p > 0 {
                return p
            }
        }
        return proxyPort
    }

    static func isAIRoutingDomain(_ domain: String) -> Bool {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aiSuffixes = [
            "anthropic.com", "claude.ai", "claude.com", "clau.de",
            "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
            "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com",
            "deepmind.google", "deepmind.com", "notebooklm.google.com", "labs.google",
            "perplexity.ai", "grok.com", "x.ai", "poe.com", "cursor.sh", "cursor.com",
            "copilot.github.com", "githubcopilot.com", "windsurf.com", "codeium.com",
            "midjourney.com", "elevenlabs.io", "openrouter.ai", "groq.com", "together.ai"
        ]
        return aiSuffixes.contains { d == $0 || d.hasSuffix("." + $0) }
    }

    static func isAIRoutingApp(_ processName: String) -> Bool {
        var clean = processName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if clean.hasSuffix(".app") {
            clean = String(clean.dropLast(4))
        }
        let exactSet: Set<String> = [
            "claude", "chatgpt", "antigravity", "codex", "cursor", "windsurf",
            "agy", "gemini", "opencode", "aider", "cherry studio", "cherrystudio",
            "chatbox", "poe", "perplexity", "grok"
        ]
        if exactSet.contains(clean) { return true }
        return clean.contains("claude") || clean.contains("chatgpt") || clean.contains("openai")
            || clean.contains("antigravity") || clean.contains("codex") || clean.contains("gemini")
    }

    func applyCustomRulesObject(
        _ rawCfg: [String: Any],
        directDomains: [String],
        proxyDomains: [String],
        prevDirect: [String],
        prevProxy: [String],
        directApps: [String] = [],
        proxyApps: [String] = [],
        prevDirectApps: [String] = [],
        prevProxyApps: [String] = []
    ) -> [String: Any] {
        var cfg = rawCfg
        let oldDirectSet = Set(prevDirect)
        let oldProxySet = Set(prevProxy)
        let newDirectSet = Set(directDomains)
        let newProxySet = Set(proxyDomains)
        let oldDirectAppSet = Set(prevDirectApps)
        let newDirectAppSet = Set(directApps)

        var primaryProxyTag = "🚀节点选择"
        var aiProxyTag: String? = nil
        if let outbounds = cfg["outbounds"] as? [[String: Any]] {
            if let exact = outbounds.first(where: { ($0["tag"] as? String)?.contains("节点选择") == true }),
               let t = exact["tag"] as? String {
                primaryProxyTag = t
            } else if let firstSel = outbounds.first(where: { ($0["type"] as? String) == "selector" }),
                      let t = firstSel["tag"] as? String {
                primaryProxyTag = t
            }
            if let aiSel = outbounds.first(where: { ob in
                guard (ob["type"] as? String) == "selector",
                      let tag = ob["tag"] as? String else { return false }
                let upper = tag.uppercased()
                return upper.contains("AI") || upper.contains("OPENAI") || upper.contains("CLAUDE") || upper.contains("GPT") || upper.contains("GEMINI")
            }), let t = aiSel["tag"] as? String, t != primaryProxyTag {
                aiProxyTag = t
            }
        }

        let splitByAI: ([String], (String) -> Bool) -> (ai: [String], general: [String]) = { items, predicate in
            guard aiProxyTag != nil else { return ([], items) }
            var ai: [String] = []
            var general: [String] = []
            for item in items {
                if predicate(item) { ai.append(item) } else { general.append(item) }
            }
            return (ai, general)
        }

        let oldSplitDomains = splitByAI(prevProxy, Self.isAIRoutingDomain)
        let newSplitDomains = splitByAI(proxyDomains, Self.isAIRoutingDomain)
        let oldSplitApps = splitByAI(prevProxyApps, Self.isAIRoutingApp)
        let newSplitApps = splitByAI(proxyApps, Self.isAIRoutingApp)

        let buildAppPathRegexes: ([String]) -> [String] = { names in
            names.compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                let clean = trimmed.hasSuffix(".app") ? String(trimmed.dropLast(4)) : trimmed
                let escaped = NSRegularExpression.escapedPattern(for: clean)
                return "(?i)/\(escaped)\\.app/"
            }
        }
        let oldDirectAppRegexSet = Set(buildAppPathRegexes(prevDirectApps))
        let newDirectAppRegexSet = Set(buildAppPathRegexes(directApps))

        var proxyOutboundTags: Set<String> = [primaryProxyTag]
        if let ai = aiProxyTag { proxyOutboundTags.insert(ai) }

        let nonEmptySets: ([[String]]) -> [Set<String>] = { lists in
            lists.compactMap { list in
                let s = Set(list)
                return s.isEmpty ? nil : s
            }
        }
        let proxyDomainRemovalSets = nonEmptySets([
            prevProxy, proxyDomains,
            oldSplitDomains.ai, oldSplitDomains.general,
            newSplitDomains.ai, newSplitDomains.general
        ])
        let proxyAppRemovalSets = nonEmptySets([
            prevProxyApps, proxyApps,
            oldSplitApps.ai, oldSplitApps.general,
            newSplitApps.ai, newSplitApps.general
        ])
        let proxyAppRegexRemovalSets = nonEmptySets([
            buildAppPathRegexes(prevProxyApps),
            buildAppPathRegexes(proxyApps),
            buildAppPathRegexes(oldSplitApps.ai),
            buildAppPathRegexes(oldSplitApps.general),
            buildAppPathRegexes(newSplitApps.ai),
            buildAppPathRegexes(newSplitApps.general)
        ])

        if var route = cfg["route"] as? [String: Any],
           var rules = route["rules"] as? [[String: Any]] {
            rules.removeAll { r in
                guard (r["action"] as? String) == "route",
                      let ob = r["outbound"] as? String,
                      r.count == 3 else { return false }
                if let ds = r["domain_suffix"] as? [String] {
                    let s = Set(ds)
                    if ob == "DIRECT" && ((!oldDirectSet.isEmpty && s == oldDirectSet) || (!newDirectSet.isEmpty && s == newDirectSet)) {
                        return true
                    }
                    if proxyOutboundTags.contains(ob) && proxyDomainRemovalSets.contains(s) {
                        return true
                    }
                }
                if let ps = r["process_name"] as? [String] {
                    let s = Set(ps)
                    if ob == "DIRECT" && ((!oldDirectAppSet.isEmpty && s == oldDirectAppSet) || (!newDirectAppSet.isEmpty && s == newDirectAppSet)) {
                        return true
                    }
                    if proxyOutboundTags.contains(ob) && proxyAppRemovalSets.contains(s) {
                        return true
                    }
                }
                if let pr = r["process_path_regex"] as? [String] {
                    let s = Set(pr)
                    if ob == "DIRECT" && ((!oldDirectAppRegexSet.isEmpty && s == oldDirectAppRegexSet) || (!newDirectAppRegexSet.isEmpty && s == newDirectAppRegexSet)) {
                        return true
                    }
                    if proxyOutboundTags.contains(ob) && proxyAppRegexRemovalSets.contains(s) {
                        return true
                    }
                }
                return false
            }

            // Always insert AFTER sniff, hijack-dns, clash_mode, and private/localhost direct rules
            // so forced-proxy apps/CLIs never break localhost, MCP servers, or LAN connections.
            var insertIdx = 0
            for (idx, r) in rules.enumerated() {
                let act = r["action"] as? String ?? ""
                let isPrivateIP = (r["ip_is_private"] as? Bool) == true
                let isPrivateRuleSet = (r["rule_set"] as? [String]) == ["geosite-private"]
                if act == "sniff" || act == "hijack-dns" || r["clash_mode"] != nil || isPrivateIP || isPrivateRuleSet {
                    insertIdx = max(insertIdx, idx + 1)
                }
            }

            var toInsert: [[String: Any]] = []
            if !directApps.isEmpty {
                toInsert.append(["action": "route", "process_name": directApps, "outbound": "DIRECT"])
                let regexes = buildAppPathRegexes(directApps)
                if !regexes.isEmpty {
                    toInsert.append(["action": "route", "process_path_regex": regexes, "outbound": "DIRECT"])
                }
            }
            if let aiTag = aiProxyTag, !newSplitApps.ai.isEmpty {
                toInsert.append(["action": "route", "process_name": newSplitApps.ai, "outbound": aiTag])
                let regexes = buildAppPathRegexes(newSplitApps.ai)
                if !regexes.isEmpty {
                    toInsert.append(["action": "route", "process_path_regex": regexes, "outbound": aiTag])
                }
            }
            if !newSplitApps.general.isEmpty {
                toInsert.append(["action": "route", "process_name": newSplitApps.general, "outbound": primaryProxyTag])
                let regexes = buildAppPathRegexes(newSplitApps.general)
                if !regexes.isEmpty {
                    toInsert.append(["action": "route", "process_path_regex": regexes, "outbound": primaryProxyTag])
                }
            }
            if !directDomains.isEmpty {
                toInsert.append(["action": "route", "domain_suffix": directDomains, "outbound": "DIRECT"])
            }
            if let aiTag = aiProxyTag, !newSplitDomains.ai.isEmpty {
                toInsert.append(["action": "route", "domain_suffix": newSplitDomains.ai, "outbound": aiTag])
            }
            if !newSplitDomains.general.isEmpty {
                toInsert.append(["action": "route", "domain_suffix": newSplitDomains.general, "outbound": primaryProxyTag])
            }
            if !toInsert.isEmpty {
                rules.insert(contentsOf: toInsert, at: min(insertIdx, rules.count))
            }
            route["rules"] = rules
            cfg["route"] = route
        }

        if var dns = cfg["dns"] as? [String: Any],
           let servers = dns["servers"] as? [[String: Any]],
           var dnsRules = dns["rules"] as? [[String: Any]] {
            let serverTags = Set(servers.compactMap { $0["tag"] as? String })
            let directServer = serverTags.contains("cn") ? "cn" : (serverTags.contains("local") ? "local" : nil)
            let proxyServer = serverTags.contains("fakeip") ? "fakeip" : (serverTags.contains("remote-doh") ? "remote-doh" : nil)

            dnsRules.removeAll { r in
                guard let ds = r["domain_suffix"] as? [String] else { return false }
                let s = Set(ds)
                if let srv = r["server"] as? String {
                    if srv == directServer && r.count == 2 && ((!oldDirectSet.isEmpty && s == oldDirectSet) || (!newDirectSet.isEmpty && s == newDirectSet)) {
                        return true
                    }
                    if srv == proxyServer && ((!oldProxySet.isEmpty && s == oldProxySet) || (!newProxySet.isEmpty && s == newProxySet)) {
                        if r.count == 2 || (r.count == 3 && r["query_type"] != nil) { return true }
                    }
                }
                return false
            }

            var dnsInsertIdx = 0
            for (idx, r) in dnsRules.enumerated() {
                if (r["action"] as? String) == "predefined" {
                    dnsInsertIdx = idx + 1
                } else {
                    break
                }
            }

            var dnsToInsert: [[String: Any]] = []
            if !directDomains.isEmpty, let dsrv = directServer {
                dnsToInsert.append(["domain_suffix": directDomains, "server": dsrv])
            }
            if !proxyDomains.isEmpty, let psrv = proxyServer {
                if psrv == "fakeip" {
                    dnsToInsert.append(["query_type": ["A"], "domain_suffix": proxyDomains, "server": psrv])
                } else {
                    dnsToInsert.append(["domain_suffix": proxyDomains, "server": psrv])
                }
            }
            if !dnsToInsert.isEmpty {
                dnsRules.insert(contentsOf: dnsToInsert, at: min(dnsInsertIdx, dnsRules.count))
            }
            dns["rules"] = dnsRules
            cfg["dns"] = dns
        }

        return cfg
    }

    func saveAndApplyCustomRules(
        directDomains: [String],
        proxyDomains: [String],
        directApps: [String] = [],
        proxyApps: [String] = [],
        completion: @escaping (Bool, String) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let prevDirect = AppSettings.shared.lastAppliedDirectDomains
            let prevProxy = AppSettings.shared.lastAppliedProxyDomains
            let prevDirectApps = AppSettings.shared.lastAppliedDirectApps
            let prevProxyApps = AppSettings.shared.lastAppliedProxyApps
            let profiles = self.loadProfiles()

            var updatedDatas: [(String, Data)] = []
            for prof in profiles {
                let path = self.configPath(for: prof)
                guard let raw = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { continue }
                let patched = self.applyCustomRulesObject(
                    obj,
                    directDomains: directDomains,
                    proxyDomains: proxyDomains,
                    prevDirect: prevDirect,
                    prevProxy: prevProxy,
                    directApps: directApps,
                    proxyApps: proxyApps,
                    prevDirectApps: prevDirectApps,
                    prevProxyApps: prevProxyApps
                )
                guard let outData = try? JSONSerialization.data(withJSONObject: patched, options: [.prettyPrinted]) else {
                    DispatchQueue.main.async { completion(false, "序列化配置失败") }
                    return
                }
                let chk = self.validateConfigData(outData)
                guard chk.ok else {
                    DispatchQueue.main.async { completion(false, chk.errorMessage ?? "规则校验失败") }
                    return
                }
                updatedDatas.append((path, outData))
            }

            for (path, data) in updatedDatas {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
            AppSettings.shared.customDirectDomains = directDomains
            AppSettings.shared.customProxyDomains = proxyDomains
            AppSettings.shared.lastAppliedDirectDomains = directDomains
            AppSettings.shared.lastAppliedProxyDomains = proxyDomains
            AppSettings.shared.customDirectApps = directApps
            AppSettings.shared.customProxyApps = proxyApps
            AppSettings.shared.lastAppliedDirectApps = directApps
            AppSettings.shared.lastAppliedProxyApps = proxyApps
            _ = self.syncActiveConfigFromSelected()

            DispatchQueue.main.async {
                completion(true, "已保存并应用到全部配置")
            }
        }
    }

    func currentAppVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    private static func extractReleaseTag(from text: String) -> String? {
        guard let range = text.range(of: "/releases/tag/") else { return nil }
        let rest = text[range.upperBound...]
        let raw = rest.prefix { $0 != "\"" && $0 != "<" && !$0.isWhitespace }
        let tag = raw.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard !tag.isEmpty, tag.first?.isNumber == true else { return nil }
        return tag
    }

    func checkAppUpdate(
        preferProxy: Bool,
        completion: @escaping (_ current: String, _ latest: String?, _ hasUpdate: Bool, _ releaseURL: URL?, _ error: String?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let current = self.currentAppVersion()
            let modes = preferProxy ? [true, false] : [false, true]
            var latestTag: String?
            var htmlURL: URL?
            var lastStatus = 0

            // 1) GitHub REST API (fast, but unauthenticated requests are
            // rate-limited per exit IP; shared VPN exits often return 403).
            if let apiURL = URL(string: "https://api.github.com/repos/beansiayo/SFMBar/releases/latest") {
                for useProxy in modes {
                    let res = self.performSubscriptionRequestSync(url: apiURL, method: "GET", useProxy: useProxy)
                    if let http = res.response {
                        lastStatus = http.statusCode
                        if http.statusCode == 200,
                           let data = res.data,
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let tag = obj["tag_name"] as? String, !tag.isEmpty {
                            latestTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                            if let urlStr = obj["html_url"] as? String {
                                htmlURL = URL(string: urlStr)
                            }
                            break
                        }
                    }
                }
            }

            // 2) Releases Atom feed — not subject to the REST API rate limit.
            if latestTag == nil,
               let atomURL = URL(string: "https://github.com/beansiayo/SFMBar/releases.atom") {
                for useProxy in modes {
                    let res = self.performSubscriptionRequestSync(url: atomURL, method: "GET", useProxy: useProxy)
                    if let http = res.response {
                        lastStatus = http.statusCode
                        if http.statusCode == 200,
                           let data = res.data,
                           let text = String(data: data, encoding: .utf8),
                           let tag = Self.extractReleaseTag(from: text) {
                            latestTag = tag
                            htmlURL = URL(string: "https://github.com/beansiayo/SFMBar/releases/tag/\(tag)")
                            break
                        }
                    }
                }
            }

            // 3) Last resort: follow the releases/latest redirect to read the tag.
            if latestTag == nil,
               let latestURL = URL(string: "https://github.com/beansiayo/SFMBar/releases/latest") {
                for useProxy in modes {
                    let res = self.performSubscriptionRequestSync(url: latestURL, method: "GET", useProxy: useProxy)
                    if let http = res.response, http.statusCode == 200, let finalURL = http.url {
                        lastStatus = http.statusCode
                        let parts = finalURL.pathComponents
                        if let idx = parts.firstIndex(of: "tag"), parts.indices.contains(idx + 1) {
                            let tag = parts[idx + 1].trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                            if !tag.isEmpty, tag.first?.isNumber == true {
                                latestTag = tag
                                htmlURL = finalURL
                                break
                            }
                        }
                    }
                }
            }

            guard let latest = latestTag else {
                let message = lastStatus == 403 ? "GitHub 限流，稍后重试" : "检查失败"
                DispatchQueue.main.async { completion(current, nil, false, nil, message) }
                return
            }
            let hasUpdate = Self.compareSemVer(current, latest) < 0
            DispatchQueue.main.async {
                completion(current, latest, hasUpdate, htmlURL ?? URL(string: "https://github.com/beansiayo/SFMBar/releases/latest"), nil)
            }
        }
    }

    func updateProfileMetadata(id: String, newName: String, newURL: String?) -> Bool {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }
        var list = loadProfiles()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return false }
        list[idx].name = trimmedName
        if let url = newURL {
            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            list[idx].remoteURL = trimmedURL
            list[idx].kind = trimmedURL.isEmpty ? "local" : "remote"
        }
        saveProfiles(list)
        return true
    }

    func validateConfigData(_ data: Data) -> (ok: Bool, errorMessage: String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outbounds = obj["outbounds"] as? [Any], !outbounds.isEmpty,
              let inbounds = obj["inbounds"] as? [Any], !inbounds.isEmpty else {
            return (false, "配置格式无效，缺少 inbounds 或 outbounds")
        }

        guard let bin = singBoxBinaryPath else {
            return (true, nil)
        }
        let tmpPath = NSTemporaryDirectory() + "sfmbar-check-\(UUID().uuidString).json"
        defer { try? FileManager.default.removeItem(atPath: tmpPath) }
        do {
            try data.write(to: URL(fileURLWithPath: tmpPath), options: .atomic)
        } catch {
            return (false, "临时校验文件写入失败")
        }
        let res = runProcess(bin, args: ["check", "-c", tmpPath])
        if res.status == 0 {
            return (true, nil)
        }
        let errLine = res.stderr
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty }) ?? "sing-box 配置校验未通过"
        return (false, errLine)
    }

    // MARK: - Subscription HTTP & Usage Parsing

    func makeSubscriptionSession(useProxy: Bool) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 12.0
        cfg.timeoutIntervalForResource = 16.0
        if useProxy {
            let port = activeMixedProxyPort()
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: proxyHost,
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: proxyHost,
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
        return URLSession(configuration: cfg)
    }

    func parseSubscriptionUserInfo(_ header: String) -> SubscriptionUsageInfo? {
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Int64 = 0
        var foundAny = false

        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let valStr = kv[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let dbl = Double(valStr) else { continue }
            let intVal = Int64(dbl)
            switch key {
            case "upload": upload = intVal; foundAny = true
            case "download": download = intVal; foundAny = true
            case "total": total = intVal; foundAny = true
            case "expire": expire = intVal
            default: break
            }
        }
        guard foundAny else { return nil }
        return SubscriptionUsageInfo(upload: upload, download: download, total: total, expire: expire, fetchedAt: Date())
    }

    func performSubscriptionRequestSync(
        url: URL,
        method: String,
        useProxy: Bool
    ) -> (data: Data?, response: HTTPURLResponse?, error: Error?) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12.0)
        req.httpMethod = method
        req.setValue("SFM/1.14.8 (sing-box 1.14.8)", forHTTPHeaderField: "User-Agent")

        let session = makeSubscriptionSession(useProxy: useProxy)
        defer { session.finishTasksAndInvalidate() }

        let sem = DispatchSemaphore(value: 0)
        var outData: Data?
        var outResp: HTTPURLResponse?
        var outErr: Error?
        session.dataTask(with: req) { data, resp, err in
            outData = data
            outResp = resp as? HTTPURLResponse
            outErr = err
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 14.0)
        return (outData, outResp, outErr)
    }

    func downloadSubscriptionSync(urlString: String, preferProxy: Bool) -> (data: Data?, usage: SubscriptionUsageInfo?, error: String?) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (nil, nil, "订阅链接格式无效")
        }

        let proxyModes = preferProxy ? [true, false] : [false, true]
        var lastCode = 0
        var parsedUsage: SubscriptionUsageInfo?

        for useProxy in proxyModes {
            let res = performSubscriptionRequestSync(url: url, method: "GET", useProxy: useProxy)
            if let http = res.response {
                lastCode = http.statusCode
                if let header = http.value(forHTTPHeaderField: "subscription-userinfo"),
                   let usage = parseSubscriptionUserInfo(header) {
                    parsedUsage = usage
                    AppSettings.shared.saveUsage(usage, for: trimmed)
                }
                if http.statusCode == 200, let data = res.data, !data.isEmpty {
                    return (data, parsedUsage, nil)
                }
            }
        }
        return (nil, parsedUsage, lastCode > 0 ? "下载失败 HTTP \(lastCode)" : "订阅下载失败，请检查网络")
    }

    func nowUTCTimestamp() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return fmt.string(from: Date())
    }

    func formatLocalShortTime(_ utcStr: String) -> String {
        guard !utcStr.isEmpty else { return "" }
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.timeZone = TimeZone(secondsFromGMT: 0)
        for pat in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"] {
            inFmt.dateFormat = pat
            if let dt = inFmt.date(from: utcStr) {
                let outFmt = DateFormatter()
                outFmt.timeZone = TimeZone.current
                outFmt.dateFormat = Calendar.current.isDateInToday(dt) ? "HH:mm" : "MM-dd HH:mm"
                return outFmt.string(from: dt)
            }
        }
        return ""
    }

    // MARK: - Profile CRUD

    func addRemoteProfile(
        name: String,
        urlString: String,
        activateNow: Bool,
        preferProxy: Bool,
        completion: @escaping (Bool, String, ProfileEntry?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                DispatchQueue.main.async { completion(false, "请填写配置名称", nil) }
                return
            }

            let dl = self.downloadSubscriptionSync(urlString: trimmedURL, preferProxy: preferProxy)
            guard let rawData = dl.data else {
                DispatchQueue.main.async { completion(false, dl.error ?? "下载失败", nil) }
                return
            }
            guard let rawObj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
                  let prepared = self.prepareNativeConfig(rawObj, applyOptimizations: AppSettings.shared.autoOptimizeConfig) else {
                DispatchQueue.main.async { completion(false, "订阅内容不是有效的 sing-box JSON", nil) }
                return
            }
            let chk = self.validateConfigData(prepared)
            guard chk.ok else {
                DispatchQueue.main.async { completion(false, chk.errorMessage ?? "配置校验失败", nil) }
                return
            }

            let id = "profile-" + String(UUID().uuidString.prefix(8)).lowercased()
            let fileName = "\(id).json"
            let dst = self.configsDir + "/" + fileName
            do {
                try prepared.write(to: URL(fileURLWithPath: dst), options: .atomic)
            } catch {
                DispatchQueue.main.async { completion(false, "写入配置文件失败", nil) }
                return
            }

            var list = self.loadProfiles()
            let shouldSelect = activateNow || list.isEmpty
            if shouldSelect {
                for i in 0..<list.count { list[i].isSelected = false }
            }
            let entry = ProfileEntry(
                id: id,
                name: trimmedName,
                kind: "remote",
                fileName: fileName,
                remoteURL: trimmedURL,
                lastUpdated: self.nowUTCTimestamp(),
                isSelected: shouldSelect
            )
            list.append(entry)
            self.saveProfiles(list)
            if shouldSelect {
                self.syncActiveConfigFromSelected()
            }
            DispatchQueue.main.async { completion(true, "已添加", entry) }
        }
    }

    func addLocalProfile(
        name: String,
        jsonData: Data,
        activateNow: Bool,
        completion: @escaping (Bool, String, ProfileEntry?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                DispatchQueue.main.async { completion(false, "请填写配置名称", nil) }
                return
            }
            guard let rawObj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                  let prepared = self.prepareNativeConfig(rawObj, applyOptimizations: false) else {
                DispatchQueue.main.async { completion(false, "不是有效的 JSON 配置文件", nil) }
                return
            }
            let chk = self.validateConfigData(prepared)
            guard chk.ok else {
                DispatchQueue.main.async { completion(false, chk.errorMessage ?? "配置校验失败", nil) }
                return
            }

            let id = "profile-" + String(UUID().uuidString.prefix(8)).lowercased()
            let fileName = "\(id).json"
            let dst = self.configsDir + "/" + fileName
            do {
                try prepared.write(to: URL(fileURLWithPath: dst), options: .atomic)
            } catch {
                DispatchQueue.main.async { completion(false, "写入配置文件失败", nil) }
                return
            }

            var list = self.loadProfiles()
            let shouldSelect = activateNow || list.isEmpty
            if shouldSelect {
                for i in 0..<list.count { list[i].isSelected = false }
            }
            let entry = ProfileEntry(
                id: id,
                name: trimmedName,
                kind: "local",
                fileName: fileName,
                remoteURL: "",
                lastUpdated: self.nowUTCTimestamp(),
                isSelected: shouldSelect
            )
            list.append(entry)
            self.saveProfiles(list)
            if shouldSelect {
                self.syncActiveConfigFromSelected()
            }
            DispatchQueue.main.async { completion(true, "已添加", entry) }
        }
    }

    func selectProfile(id: String) -> Bool {
        var list = loadProfiles()
        guard list.contains(where: { $0.id == id }) else { return false }
        for i in 0..<list.count {
            list[i].isSelected = (list[i].id == id)
        }
        saveProfiles(list)
        return syncActiveConfigFromSelected()
    }

    func deleteProfile(id: String) -> (deletedSelected: Bool, ok: Bool) {
        var list = loadProfiles()
        guard let idx = list.firstIndex(where: { $0.id == id }) else {
            return (false, false)
        }
        let removed = list.remove(at: idx)
        try? FileManager.default.removeItem(atPath: configPath(for: removed))
        let wasSelected = removed.isSelected
        if wasSelected && !list.isEmpty {
            list[0].isSelected = true
        }
        saveProfiles(list)
        if wasSelected {
            syncActiveConfigFromSelected()
        }
        return (wasSelected, true)
    }

    func updateRemoteProfileSync(_ entry: ProfileEntry, preferProxy: Bool) -> (ok: Bool, msg: String, shortTime: String?, usage: SubscriptionUsageInfo?, isCurrentlySelected: Bool) {
        let dl = downloadSubscriptionSync(urlString: entry.remoteURL, preferProxy: preferProxy)
        guard let rawData = dl.data else {
            return (false, dl.error ?? "下载失败", nil, dl.usage, false)
        }
        guard let rawObj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let prepared = prepareNativeConfig(rawObj, applyOptimizations: AppSettings.shared.autoOptimizeConfig) else {
            return (false, "配置格式无效", nil, dl.usage, false)
        }
        let chk = validateConfigData(prepared)
        guard chk.ok else {
            return (false, "校验失败", nil, dl.usage, false)
        }

        let dst = configPath(for: entry)
        do {
            try prepared.write(to: URL(fileURLWithPath: dst), options: .atomic)
        } catch {
            return (false, "写入失败", nil, dl.usage, false)
        }

        let utcNow = nowUTCTimestamp()
        var list = loadProfiles()
        var selectedNow = false
        if let idx = list.firstIndex(where: { $0.id == entry.id }) {
            list[idx].lastUpdated = utcNow
            selectedNow = list[idx].isSelected
            saveProfiles(list)
        }
        if selectedNow {
            syncActiveConfigFromSelected()
        }
        return (true, "已更新", formatLocalShortTime(utcNow), dl.usage, selectedNow)
    }
}
