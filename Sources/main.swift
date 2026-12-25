import Carbon.HIToolbox
import Cocoa
import Foundation
import Network
import UserNotifications

// MARK: - Native Carbon Global Hotkeys (Zero Accessibility Permissions Required)

final class GlobalHotKeyManager {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var handlers: [UInt32: () -> Void] = [:]
    private let signature: OSType = 0x53464D42 // "SFMB"

    func registerAll(
        toggleShortcut: HotkeyShortcut?,
        diagnosticsShortcut: HotkeyShortcut?,
        onToggleProxy: @escaping () -> Void,
        onOpenDiagnostics: @escaping () -> Void
    ) {
        unregisterAll()
        guard toggleShortcut != nil || diagnosticsShortcut != nil else { return }

        if toggleShortcut != nil { handlers[1] = onToggleProxy }
        if diagnosticsShortcut != nil { handlers[2] = onOpenDiagnostics }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData = userData, let eventRef = eventRef else { return noErr }
                let mgr = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr, hotKeyID.signature == mgr.signature, let action = mgr.handlers[hotKeyID.id] {
                    DispatchQueue.main.async { action() }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        if let sc = toggleShortcut {
            registerOne(id: 1, keyCode: sc.keyCode, modifiers: sc.carbonModifiers)
        }
        if let sc = diagnosticsShortcut {
            registerOne(id: 2, keyCode: sc.keyCode, modifiers: sc.carbonModifiers)
        }
    }

    private func registerOne(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: signature, id: id)
        if RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
           let ref = ref {
            hotKeyRefs.append(ref)
        }
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let h = eventHandlerRef {
            RemoveEventHandler(h)
            eventHandlerRef = nil
        }
        handlers.removeAll()
    }

    deinit {
        unregisterAll()
    }
}

// MARK: - Main AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private enum TrafficActivity: Equatable {
        case disconnected
        case idle
        case upload
        case download
        case both
    }

    private struct IconCacheKey: Hashable {
        let theme: IconTheme
        let style: TrafficDisplayStyle
        let activity: TrafficActivity
        let blinkPhase: Bool
    }

    private let apiClient = ClashAPIClient(baseURL: "http://127.0.0.1:9090")
    private let usageRefreshInterval: TimeInterval = 6 * 3600
    private let backend = SingBoxBackend.shared

    private var statusItem: NSStatusItem!
    private var state = SFMState()
    private var cachedDelays: [String: Int] = [:]
    private var cachedIcons: [IconCacheKey: NSImage] = [:]
    private var refreshingUsageURLs: Set<String> = []
    private var isToggling = false
    private var pendingToggleTarget: Bool?
    private var stateGeneration = 0
    private var isScreenAsleep = false
    private var userExpectedConnected = false
    private var isRefreshingStatus = false
    private var hasNotifiedKernelExit = false
    private var timer: Timer?
    private var autoUpdateTimer: Timer?
    private var failoverTimer: Timer?
    private var errorWatchTimer: Timer?
    private var dnsWatchTimer: Timer?
    private var isRefreshingDNS = false
    private var blinkTimer: Timer?
    private var blinkPhase = false
    private var isAutoUpdatingSubs = false
    private var isRunningFailover = false
    private var lastObservedLogSize: UInt64 = 0
    private var lastFastFailoverByGroup: [String: Date] = [:]
    private var trafficReconnectWorkItem: DispatchWorkItem?
    private var pathMonitor: NWPathMonitor?
    private let pathMonitorQueue = DispatchQueue(label: "io.sfmbar.netmonitor", qos: .utility)
    private var lastNetworkSignature: String?
    private var networkFlushWorkItem: DispatchWorkItem?
    private var currentActivity: TrafficActivity = .disconnected
    private var lastAppliedKey: IconCacheKey?
    private var lastSpeedSignature: String = ""
    private var lastToolTip: String = ""
    private var cachedActiveProfileName: String = ""
    private var cachedUsageURL: String = ""
    private var lastUpRate: Int64 = 0
    private var lastDownRate: Int64 = 0
    private var proxyTrafficTracker = ProxyTrafficTracker()
    private var isSamplingConnections = false
    private var isDemoRunning = false
    private var settingsController: SettingsWindowController?
    private var configManagerController: ConfigManagerWindowController?
    private var diagnosticsController: DiagnosticsWindowController?
    private let hotKeyManager = GlobalHotKeyManager()
    private lazy var spinnerFrames: [NSImage] = makeSpinnerFrames()

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupEditMenu()
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = self
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "左键开关代理 · 右键菜单"
        }

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(handleSystemSleep(_:)), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleSystemSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleSystemWake(_:)), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleSystemWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)

        backend.seedBundledRuleSetsIfNeeded()
        refreshActiveProfileCache()
        syncGlobalHotKeys()
        startNetworkMonitor()
        startPollingTimers()

        // Initial status check + optional auto-start proxy on launch
        let launchGeneration = stateGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var initState = self.fetchStateSync(includeProxies: true)
            if !initState.isConnected && AppSettings.shared.autoStartProxyOnLaunch && self.backend.isDaemonInstalled {
                if self.backend.syncActiveConfigFromSelected() {
                    _ = self.backend.ctl("start")
                    self.waitForAPIReady(expectConnected: true, timeout: 5.0)
                    initState = self.fetchStateSync(includeProxies: true)
                }
            }
            DispatchQueue.main.async {
                guard !self.isToggling, launchGeneration == self.stateGeneration else { return }
                self.state = initState
                self.userExpectedConnected = initState.isConnected
                self.hasNotifiedKernelExit = false
                if !self.isDemoRunning {
                    self.updateConnectionIcon(connected: initState.isConnected)
                }
                self.updateToolTipIfNeeded(up: self.lastUpRate, down: self.lastDownRate)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.refreshStaleUsagesIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            self?.runScheduledSubUpdateIfNeeded()
            self?.runFailoverCheckIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.0) { [weak self] in
            guard let self = self else { return }
            self.backend.refreshLocalRuleSetsInBackgroundIfNeeded(preferProxy: self.state.isConnected)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        apiClient.stopTrafficStream()
        hotKeyManager.unregisterAll()
    }

    private func syncGlobalHotKeys() {
        let s = AppSettings.shared
        if s.globalHotkeysEnabled {
            hotKeyManager.registerAll(
                toggleShortcut: s.toggleProxyShortcut,
                diagnosticsShortcut: s.openDiagnosticsShortcut,
                onToggleProxy: { [weak self] in self?.toggleProxy() },
                onOpenDiagnostics: { [weak self] in self?.openDiagnosticsWindow(tab: 0) }
            )
        } else {
            hotKeyManager.unregisterAll()
        }
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            // Ignore loopback & utun interfaces created by sing-box itself; watch physical/VPN interface changes
            let ifaces = path.availableInterfaces
                .filter { !$0.name.hasPrefix("lo") }
                .map { "\($0.name):\($0.type)" }
                .sorted()
                .joined(separator: ",")
            let sig = "\(path.status)|\(ifaces)|\(path.isExpensive)"

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard let prev = self.lastNetworkSignature else {
                    self.lastNetworkSignature = sig
                    return
                }
                guard prev != sig else { return }
                self.lastNetworkSignature = sig
                self.ensureSystemDNSIfNeeded()

                guard AppSettings.shared.flushOnNetworkChange,
                      self.state.isConnected,
                      !self.isToggling,
                      !self.isScreenAsleep else { return }

                self.networkFlushWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.state.isConnected, !self.isToggling else { return }
                    Task { [weak self] in
                        guard let self = self else { return }
                        _ = await self.apiClient.send(method: "DELETE", path: "/connections")
                        await MainActor.run {
                            self.proxyTrafficTracker.reset()
                        }
                    }
                }
                self.networkFlushWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
            }
        }
        monitor.start(queue: pathMonitorQueue)
        pathMonitor = monitor
    }

    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    private func startPollingTimers() {
        stopPollingTimers()
        guard !isScreenAsleep else { return }

        let stateT = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            self?.refreshLightweightStatusAsync()
        }
        stateT.tolerance = 1.5
        timer = stateT

        let autoUpdT = Timer.scheduledTimer(withTimeInterval: 1800.0, repeats: true) { [weak self] _ in
            self?.runScheduledSubUpdateIfNeeded()
        }
        autoUpdT.tolerance = 120.0
        autoUpdateTimer = autoUpdT

        let failoverT = Timer.scheduledTimer(withTimeInterval: 180.0, repeats: true) { [weak self] _ in
            self?.runFailoverCheckIfNeeded()
        }
        failoverT.tolerance = 30.0
        failoverTimer = failoverT

        let errWatchT = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            self?.checkLogErrorsForFastFailover()
        }
        errWatchT.tolerance = 3.0
        errorWatchTimer = errWatchT

        let dnsWatchT = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            self?.ensureSystemDNSIfNeeded()
        }
        dnsWatchT.tolerance = 5.0
        dnsWatchTimer = dnsWatchT

        syncTrafficStreamState()
    }

    /// Re-applies SFMBar's supplemental system DNS if macOS dropped it after a
    /// VPN/interface transition or wake. The ctl command is a cheap no-op when DNS is intact.
    private func ensureSystemDNSIfNeeded() {
        guard state.isConnected, !isToggling, !isScreenAsleep, !isRefreshingDNS,
              backend.isDaemonInstalled else { return }
        isRefreshingDNS = true
        let backend = self.backend
        DispatchQueue.global(qos: .utility).async { [weak self] in
            _ = backend.ctl("refresh-dns")
            DispatchQueue.main.async { self?.isRefreshingDNS = false }
        }
    }

    private func stopPollingTimers() {
        timer?.invalidate()
        timer = nil
        autoUpdateTimer?.invalidate()
        autoUpdateTimer = nil
        failoverTimer?.invalidate()
        failoverTimer = nil
        errorWatchTimer?.invalidate()
        errorWatchTimer = nil
        dnsWatchTimer?.invalidate()
        dnsWatchTimer = nil
        trafficReconnectWorkItem?.cancel()
        trafficReconnectWorkItem = nil
        apiClient.stopTrafficStream()
        stopBlinkTimer()
    }

    @objc private func handleSystemSleep(_ notification: Notification) {
        isScreenAsleep = true
        stopPollingTimers()
    }

    @objc private func handleSystemWake(_ notification: Notification) {
        guard isScreenAsleep else { return }
        isScreenAsleep = false
        proxyTrafficTracker.reset()
        refreshStateAsync()
        startPollingTimers()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.ensureSystemDNSIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.runScheduledSubUpdateIfNeeded()
        }
    }

    private func runScheduledSubUpdateIfNeeded() {
        let hours = AppSettings.shared.autoUpdateIntervalHours
        guard hours > 0, !isAutoUpdatingSubs, !isScreenAsleep else { return }

        let interval = TimeInterval(hours * 3600)
        let now = Date()
        let stale = backend.loadProfiles().filter { prof in
            guard prof.isRemote else { return false }
            guard let dt = backend.parseUTCTimestamp(prof.lastUpdated) else { return true }
            return now.timeIntervalSince(dt) >= interval
        }
        guard !stale.isEmpty else { return }

        isAutoUpdatingSubs = true
        updateAllRemoteProfiles(stale, onEachUpdated: { _, _, _ in }) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.isAutoUpdatingSubs = false
                self?.refreshActiveProfileCache()
            }
        }
    }

    /// O(1) stat()-gated log error monitor: only reads last 16 KB when sing-box.log actually grows.
    /// Triggers fast failover within ~15s when the active manual node suffers repeated transport resets/timeouts.
    private func checkLogErrorsForFastFailover() {
        guard AppSettings.shared.autoFailover,
              state.isConnected,
              !isToggling,
              !isScreenAsleep,
              !isRunningFailover else { return }

        let currentSize = backend.logFileSizeBytes()
        if currentSize == 0 || currentSize == lastObservedLogSize {
            if currentSize < lastObservedLogSize { lastObservedLogSize = currentSize }
            return
        }
        lastObservedLogSize = currentSize

        let selectorsSnapshot = state.selectors
        let proxiesSnapshot = state.proxiesRaw
        guard !selectorsSnapshot.isEmpty else { return }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self,
                  let tail = self.backend.readKernelLogTail(maxBytes: 16_384, maxLines: 120),
                  !tail.isEmpty else { return }

            let errorCounts = KernelLogErrorAnalyzer.countRecentNodeErrors(logText: tail, windowSeconds: 45)
            guard !errorCounts.isEmpty else { return }

            let now = Date()
            var hotGroups: Set<String> = []
            let noisyNodes = Set(errorCounts.filter { $0.value >= 3 }.keys)

            for grp in selectorsSnapshot {
                let isPrimary = grp.name.contains("节点选择")
                let isAI = grp.name.uppercased().contains("AI")
                guard isPrimary || isAI else { continue }
                let active = grp.now
                guard !active.isEmpty,
                      active != "DIRECT",
                      active != "REJECT",
                      active != SingBoxBackend.aiLandingTag else { continue }
                let curType = (proxiesSnapshot[active]?["type"] as? String) ?? ""
                if curType == "URLTest" || curType == "Selector" || curType == "Direct" { continue }

                if (errorCounts[active] ?? 0) >= 5 {
                    if let last = self.lastFastFailoverByGroup[grp.name], now.timeIntervalSince(last) < 90 {
                        continue
                    }
                    hotGroups.insert(grp.name)
                }
            }

            if !hotGroups.isEmpty {
                DispatchQueue.main.async {
                    for g in hotGroups { self.lastFastFailoverByGroup[g] = now }
                    self.runFailoverCheckIfNeeded(
                        restrictToGroups: hotGroups,
                        fastOnErrorBurst: true,
                        avoidNodes: noisyNodes
                    )
                }
            }
        }
    }

    /// Lightweight sticky failover: NEVER switches while the current node is healthy;
    /// switches on 2 consecutive probe failures (or rapidly when sing-box.log shows a transport error burst).
    private func runFailoverCheckIfNeeded(
        restrictToGroups: Set<String>? = nil,
        fastOnErrorBurst: Bool = false,
        avoidNodes: Set<String> = []
    ) {
        guard AppSettings.shared.autoFailover,
              state.isConnected,
              !isToggling,
              !isScreenAsleep,
              !isRunningFailover else { return }

        isRunningFailover = true
        Task { [weak self] in
            guard let self = self else { return }
            defer {
                Task { @MainActor in self.isRunningFailover = false }
            }

            let snap = await self.fetchStateAsync(includeProxies: true)
            guard snap.isConnected, !snap.selectors.isEmpty else { return }

            var targets: [ProxyGroupInfo] = []
            if let primary = snap.selectors.first(where: { $0.name.contains("节点选择") }) ?? snap.selectors.first {
                targets.append(primary)
            }
            if let aiGrp = snap.selectors.first(where: { $0.name.uppercased().contains("AI") }),
               !targets.contains(where: { $0.name == aiGrp.name }) {
                targets.append(aiGrp)
            }
            if let filter = restrictToGroups {
                targets = targets.filter { filter.contains($0.name) }
            }

            let probeParam = AppSettings.shared.speedTestURL
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204"
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/")

            for grp in targets {
                let current = grp.now
                guard !current.isEmpty,
                      current != "DIRECT",
                      current != "REJECT",
                      current != SingBoxBackend.aiLandingTag else { continue }
                let curType = (snap.proxiesRaw[current]?["type"] as? String) ?? ""
                if curType == "URLTest" || curType == "Selector" || curType == "Direct" { continue }

                let encNode = current.addingPercentEncoding(withAllowedCharacters: allowed) ?? current
                let probePath = "/proxies/\(encNode)/delay?url=\(probeParam)&timeout=3500"

                if !fastOnErrorBurst {
                    if let res1 = await self.apiClient.getJSON(path: probePath, timeout: 4.5),
                       let d1 = res1["delay"] as? Int, d1 > 0 {
                        continue
                    }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let res2 = await self.apiClient.getJSON(path: probePath, timeout: 4.5),
                       let d2 = res2["delay"] as? Int, d2 > 0 {
                        continue
                    }
                }

                let encGrp = grp.name.addingPercentEncoding(withAllowedCharacters: allowed) ?? grp.name
                guard let groupRes = await self.apiClient.getJSON(path: "/group/\(encGrp)/delay?url=\(probeParam)&timeout=3500", timeout: 5.0) else {
                    continue
                }
                let isAIGroup = grp.name.uppercased().contains("AI")
                var bestName: String?
                var bestDelay = Int.max
                for candidate in grp.all {
                    if candidate == current || candidate == "DIRECT" || candidate == "REJECT" { continue }
                    if avoidNodes.contains(candidate) { continue }
                    let cType = (snap.proxiesRaw[candidate]?["type"] as? String) ?? ""
                    if cType == "Selector" || cType == "URLTest" || cType == "Direct" || cType == "Block" { continue }
                    if isAIGroup {
                        let up = candidate.uppercased()
                        if up.contains("香港") || up.contains("HK") || candidate.contains("🇭🇰") { continue }
                    }
                    if let d = groupRes[candidate] as? Int, d > 0, d < bestDelay {
                        bestDelay = d
                        bestName = candidate
                    }
                }
                guard let replacement = bestName else { continue }
                _ = await self.apiClient.send(method: "PUT", path: "/proxies/\(encGrp)", body: ["name": replacement])
                await MainActor.run {
                    self.refreshStateAsync()
                }
                let reasonTitle = fastOnErrorBurst ? "SFMBar · 节点频繁断连已自动切换" : "SFMBar · 节点故障已自动切换"
                self.postSystemNotification(
                    title: reasonTitle,
                    body: "\(self.cleanTitle(grp.name))已切至 \(replacement) · \(bestDelay)ms"
                )
            }
        }
    }

    private func refreshActiveProfileCache() {
        let profiles = backend.loadProfiles()
        var name = ""
        var usageURL = ""
        if let sel = profiles.first(where: { $0.isSelected }) {
            name = sel.name
            if sel.isRemote {
                usageURL = sel.urlOrEmpty
            } else if let firstRemote = profiles.first(where: { $0.isRemote }) {
                usageURL = firstRemote.urlOrEmpty
            }
        } else if let firstRemote = profiles.first(where: { $0.isRemote }) {
            usageURL = firstRemote.urlOrEmpty
        }
        cachedActiveProfileName = name
        cachedUsageURL = usageURL
        updateToolTipIfNeeded(up: lastUpRate, down: lastDownRate)
    }

    // MARK: - Status Item Click & Windows

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showContextMenu()
        } else {
            toggleProxy()
        }
    }

    private func showContextMenu() {
        // Non-blocking: open immediately using cached state (0ms UI lag);
        // only fall back to a brief bounded fetch if connected with empty selectors.
        if state.isConnected && state.selectors.isEmpty {
            state = fetchStateSync(includeProxies: true)
        }
        if !isDemoRunning && !isToggling {
            updateConnectionIcon(connected: state.isConnected)
        }
        refreshActiveProfileCache()
        refreshStaleUsagesIfNeeded()

        let menu = buildMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil

        refreshStateAsync()
    }

    private func openSettingsWindow() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                onSettingsChanged: { [weak self] in
                    guard let self = self else { return }
                    self.lastAppliedKey = nil
                    self.lastSpeedSignature = ""
                    if AppSettings.shared.trafficStyle == .off {
                        self.stopBlinkTimer()
                        if self.state.isConnected {
                            self.currentActivity = .idle
                        }
                    }
                    self.renderCurrentActivity(force: true)
                    self.syncTrafficStreamState()
                },
                onPreviewDemo: { [weak self] in
                    self?.runPreviewDemo()
                },
                isLoginItemEnabled: { [weak self] in
                    self?.checkLoginItemEnabled() ?? false
                },
                setLoginItemEnabled: { [weak self] enabled in
                    self?.updateLoginItem(enabled: enabled)
                },
                onInstallDaemon: { [weak self] in
                    self?.triggerDaemonInstall()
                },
                onUninstallDaemon: { [weak self] in
                    self?.triggerDaemonUninstall()
                },
                isProxyConnected: { [weak self] in
                    self?.state.isConnected ?? false
                },
                onKernelUpgraded: { [weak self] in
                    guard let self = self, self.state.isConnected else { return }
                    DispatchQueue.global(qos: .userInitiated).async {
                        self.reloadActiveKernel()
                    }
                },
                onIPv6ModeChanged: { [weak self] in
                    guard let self = self else { return }
                    DispatchQueue.global(qos: .userInitiated).async {
                        if self.state.isConnected && self.backend.isDaemonInstalled {
                            self.reloadActiveKernel()
                        } else {
                            _ = self.backend.syncActiveConfigFromSelected()
                        }
                    }
                },
                onHotkeysChanged: { [weak self] in
                    self?.syncGlobalHotKeys()
                },
                onHotkeyRecordingChanged: { [weak self] isRecording in
                    if isRecording {
                        self?.hotKeyManager.unregisterAll()
                    } else {
                        self?.syncGlobalHotKeys()
                    }
                }
            )
        } else {
            settingsController?.refreshDynamicStatus()
        }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openConfigManagerWindow() {
        if configManagerController == nil {
            configManagerController = ConfigManagerWindowController(
                isProxyConnected: { [weak self] in self?.state.isConnected ?? false },
                onProfilesChanged: { [weak self] reloadActive in
                    guard let self = self else { return }
                    self.refreshActiveProfileCache()
                    self.settingsController?.refreshDynamicStatus()
                    if reloadActive && self.state.isConnected {
                        DispatchQueue.global(qos: .userInitiated).async {
                            self.reloadActiveKernel()
                        }
                    }
                }
            )
        } else {
            configManagerController?.refreshList()
        }
        configManagerController?.showWindow(nil)
        configManagerController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func triggerDaemonInstall() {
        _ = backend.syncActiveConfigFromSelected()
        backend.installDaemonInteractively { [weak self] ok, msg in
            guard let self = self else { return }
            self.settingsController?.refreshDynamicStatus()
            if ok {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    self.refreshStateAsync()
                }
            } else {
                let alert = NSAlert()
                alert.messageText = "内核服务安装未完成"
                alert.informativeText = msg
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    private func triggerDaemonUninstall() {
        let confirm = NSAlert()
        confirm.messageText = "卸载原生内核服务？"
        confirm.informativeText = "将停止代理并移除系统守护服务，配置文件会保留。"
        confirm.addButton(withTitle: "卸载")
        confirm.addButton(withTitle: "取消")
        confirm.alertStyle = .warning
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        backend.uninstallDaemonInteractively { [weak self] ok, msg in
            guard let self = self else { return }
            self.settingsController?.refreshDynamicStatus()
            if ok {
                self.refreshStateAsync()
            } else {
                let alert = NSAlert()
                alert.messageText = "卸载未完成"
                alert.informativeText = msg
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    private func openDiagnosticsWindow(tab: Int = 0) {
        if diagnosticsController == nil {
            diagnosticsController = DiagnosticsWindowController(
                fetchConnections: { [weak self] done in
                    guard let self = self else { done([]); return }
                    DispatchQueue.global(qos: .userInitiated).async {
                        done(self.fetchLiveConnectionRowsSync())
                    }
                },
                closeConnection: { [weak self] connID, done in
                    guard let self = self else { done(); return }
                    Task { [weak self] in
                        guard let self = self else { done(); return }
                        let encoded = connID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? connID
                        _ = await self.apiClient.send(method: "DELETE", path: "/connections/\(encoded)")
                        done()
                    }
                },
                closeAllConnections: { [weak self] done in
                    guard let self = self else { done(); return }
                    Task { [weak self] in
                        guard let self = self else { done(); return }
                        _ = await self.apiClient.send(method: "DELETE", path: "/connections")
                        done()
                    }
                }
            )
        }
        diagnosticsController?.showAndRefresh(tab: tab)
    }

    private func fetchLiveConnectionRowsSync() -> [LiveConnectionRow] {
        guard let root = fetchJSONSync(path: "/connections", timeout: 0.8),
              let conns = root["connections"] as? [[String: Any]] else {
            return []
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var rows: [LiveConnectionRow] = []
        for c in conns {
            guard let id = c["id"] as? String else { continue }
            let meta = c["metadata"] as? [String: Any] ?? [:]
            let host = (meta["host"] as? String ?? "").isEmpty
                ? (meta["destinationIP"] as? String ?? "")
                : (meta["host"] as? String ?? "")
            let port = meta["destinationPort"] as? String ?? ""
            let target = port.isEmpty ? host : "\(host):\(port)"
            let network = meta["network"] as? String ?? "tcp"

            let chains = c["chains"] as? [String] ?? []
            let outbound = chains.first ?? "DIRECT"
            let isProxy = !chains.isEmpty && !chains.contains("DIRECT") && !chains.contains("REJECT")

            let rawRule = c["rule"] as? String ?? ""
            let payload = c["rulePayload"] as? String ?? ""
            let ruleText = Self.formatRuleSummary(rule: rawRule, payload: payload)

            let up = (c["upload"] as? NSNumber)?.int64Value ?? 0
            let down = (c["download"] as? NSNumber)?.int64Value ?? 0
            let startStr = c["start"] as? String ?? ""
            let startEpoch = iso.date(from: startStr)?.timeIntervalSince1970 ?? 0

            rows.append(LiveConnectionRow(
                id: id,
                target: target,
                hostOnly: host,
                network: network,
                rule: ruleText,
                outbound: outbound,
                isProxy: isProxy,
                upload: up,
                download: down,
                startEpoch: startEpoch
            ))
        }
        rows.sort { a, b in
            if a.startEpoch != b.startEpoch { return a.startEpoch > b.startEpoch }
            return a.totalBytes > b.totalBytes
        }
        return rows
    }

    private static func formatRuleSummary(rule: String, payload: String) -> String {
        if !payload.isEmpty { return "\(rule): \(payload)" }
        if rule.isEmpty { return "final" }
        // Trim verbose sing-box rule string e.g. "rule_set=geosite-cn => route(DIRECT)" -> "geosite-cn"
        var s = rule
        if let arrow = s.range(of: " =>") {
            s = String(s[..<arrow.lowerBound])
        }
        s = s.replacingOccurrences(of: "rule_set=", with: "")
        s = s.replacingOccurrences(of: "domain_suffix=", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runPreviewDemo() {
        guard !isDemoRunning else { return }
        isDemoRunning = true
        lastUpRate = 128 * 1024
        lastDownRate = 0
        setActivity(.upload)
        renderCurrentActivity(force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self = self else { return }
            self.lastUpRate = 0
            self.lastDownRate = 2_400 * 1024
            self.setActivity(.download)
            self.renderCurrentActivity(force: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self else { return }
            self.lastUpRate = 86 * 1024
            self.lastDownRate = 640 * 1024
            self.setActivity(.both)
            self.renderCurrentActivity(force: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { [weak self] in
            guard let self = self else { return }
            self.isDemoRunning = false
            self.lastUpRate = 0
            self.lastDownRate = 0
            self.setActivity(self.state.isConnected ? .idle : .disconnected)
            self.renderCurrentActivity(force: true)
        }
    }

    private func checkLoginItemEnabled() -> Bool {
        let out = backend.runProcess("/usr/bin/osascript", args: [
            "-e", "tell application \"System Events\" to get the name of every login item"
        ]).stdout
        return out.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.contains("SFMBar")
    }

    private func updateLoginItem(enabled: Bool) {
        if enabled {
            let appPath = Bundle.main.bundlePath
            backend.runProcess("/usr/bin/osascript", args: [
                "-e", "tell application \"System Events\" to make login item at end with properties {path:\"\(appPath)\", hidden:true}"
            ])
        } else {
            backend.runProcess("/usr/bin/osascript", args: [
                "-e", "tell application \"System Events\" to delete login item \"SFMBar\""
            ])
        }
    }

    // MARK: - Native sing-box Start / Stop / Reload

    private func waitForAPIReady(expectConnected: Bool, timeout: TimeInterval = 5.0) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let alive = (fetchJSONSync(path: "/configs", timeout: 0.3) != nil)
            if alive == expectConnected { return }
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    private func toggleProxy() {
        if isToggling {
            // A quick off→on tap while the previous toggle is still finishing
            // should not be silently dropped.
            pendingToggleTarget = !userExpectedConnected
            return
        }

        if !backend.isDaemonInstalled {
            triggerDaemonInstall()
            return
        }

        isToggling = true
        stateGeneration &+= 1
        let currentlyConnected = state.isConnected
        let targetConnected = !currentlyConnected
        userExpectedConnected = targetConnected
        updateConnectionIcon(connected: targetConnected)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var startOutput = ""
            if targetConnected {
                _ = self.backend.syncActiveConfigFromSelected()
                let startRes = self.backend.ctl("start")
                startOutput = startRes.output
                if startRes.ok {
                    self.waitForAPIReady(expectConnected: true)
                }
            } else {
                _ = self.backend.ctl("stop")
                self.waitForAPIReady(expectConnected: false)
            }
            let newState = self.fetchStateSync(includeProxies: true)
            if targetConnected && !newState.isConnected {
                _ = self.backend.ctl("stop")
                let reason = startOutput.isEmpty
                    ? (self.readLastKernelLogLine() ?? "请打开「连接与日志 → 内核日志」查看原因")
                    : startOutput
                self.postSystemNotification(title: "SFMBar · 代理启动失败", body: reason)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.state = newState
                self.userExpectedConnected = newState.isConnected
                self.hasNotifiedKernelExit = false
                self.isToggling = false
                self.stateGeneration &+= 1

                let pending = self.pendingToggleTarget
                self.pendingToggleTarget = nil
                if let pending = pending, pending != newState.isConnected {
                    // Run the follow-up toggle right away; it owns the icon update,
                    // so the icon never flashes through the intermediate state.
                    self.toggleProxy()
                } else {
                    self.updateConnectionIcon(connected: newState.isConnected)
                }
                self.updateToolTipIfNeeded(up: self.lastUpRate, down: self.lastDownRate)
                if targetConnected && newState.isConnected {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                        self?.runFailoverCheckIfNeeded()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 20.0) { [weak self] in
                        guard let self = self else { return }
                        self.backend.refreshLocalRuleSetsInBackgroundIfNeeded(preferProxy: true)
                    }
                }
            }
        }
    }

    private func readLastKernelLogLine() -> String? {
        guard let raw = backend.readKernelLogTail(maxBytes: 16_384, maxLines: 40),
              let last = raw.split(separator: "\n")
                .map({ String($0).trimmingCharacters(in: .whitespacesAndNewlines) })
                .last(where: { !$0.isEmpty }) else {
            return nil
        }
        // Strip ANSI color escapes so notifications show readable kernel logs.
        let clean = last.replacingOccurrences(
            of: "\u{001B}\\[[0-9;]*[A-Za-z]",
            with: "",
            options: .regularExpression
        )
        return String(clean.prefix(160))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    private func postSystemNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        let deliver = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(
                identifier: "io.sfmbar.notify.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request, withCompletionHandler: nil)
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                deliver()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { deliver() }
                }
            default:
                break
            }
        }
    }

    private func notifyUnexpectedKernelExit() {
        let logTail = readLastKernelLogLine() ?? "请打开「连接与日志」查看内核日志"
        postSystemNotification(title: "SFMBar · 代理内核意外退出", body: logTail)
        // Never call `ctl stop` here: the kernel may only be slow under heavy load,
        // and stopping it would kill a healthy process. `refresh-dns` is a no-op
        // while running and clears stale DNS state only if the kernel is really gone.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            _ = self?.backend.ctl("refresh-dns")
        }
    }

    private func copyTerminalProxyCommand() {
        let port = backend.activeMixedProxyPort()
        let cmd = "export http_proxy=http://127.0.0.1:\(port) https_proxy=http://127.0.0.1:\(port) all_proxy=socks5://127.0.0.1:\(port)"
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cmd, forType: .string)
        postSystemNotification(title: "SFMBar", body: "已复制终端代理命令 · 端口 \(port)")
    }

    private func reloadActiveKernel() {
        guard backend.isDaemonInstalled else { return }
        isToggling = true
        _ = backend.syncActiveConfigFromSelected()
        _ = backend.ctl("restart")
        waitForAPIReady(expectConnected: true, timeout: 6.0)
        let newState = fetchStateSync(includeProxies: true)
        DispatchQueue.main.async {
            self.cachedDelays.removeAll()
            self.state = newState
            self.userExpectedConnected = newState.isConnected
            self.hasNotifiedKernelExit = false
            self.isToggling = false
            self.updateConnectionIcon(connected: newState.isConnected)
            self.updateToolTipIfNeeded(up: self.lastUpRate, down: self.lastDownRate)
        }
    }

    private func refreshLightweightStatusAsync() {
        if isToggling || isScreenAsleep || isRefreshingStatus { return }
        isRefreshingStatus = true
        let generation = stateGeneration
        let wasExpectedConnected = state.isConnected && userExpectedConnected && backend.isDaemonInstalled
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let light = self.fetchStateSync(includeProxies: false, configTimeout: 1.0)
            if light.isConnected {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.isRefreshingStatus = false
                    guard !self.isToggling, generation == self.stateGeneration else { return }
                    self.hasNotifiedKernelExit = false
                    let wasConnected = self.state.isConnected
                    self.state.ncStatus = light.ncStatus
                    if !light.mode.isEmpty { self.state.mode = light.mode }
                    if !light.modeList.isEmpty { self.state.modeList = light.modeList }
                    self.userExpectedConnected = true
                    if !self.isDemoRunning {
                        self.updateConnectionIcon(connected: true)
                    }
                    if !wasConnected {
                        self.refreshStateAsync()
                    }
                }
                return
            }

            if !wasExpectedConnected {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.isRefreshingStatus = false
                    guard !self.isToggling, generation == self.stateGeneration else { return }
                    self.state.ncStatus = "Disconnected"
                    self.state.selectors = []
                    self.state.proxiesRaw = [:]
                    if !self.isDemoRunning {
                        self.updateConnectionIcon(connected: false)
                    }
                }
                return
            }

            // One missed probe is not enough: under heavy CPU/IO load sing-box's
            // loopback API can take longer than the lightweight timeout. Retry
            // with generous timeouts before treating the kernel as gone.
            var recovered = false
            for attempt in 0..<3 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.8) }
                if self.apiClient.getJSONSync(path: "/configs", timeout: 2.0) != nil {
                    recovered = true
                    break
                }
            }
            if recovered {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.isRefreshingStatus = false
                    guard !self.isToggling, generation == self.stateGeneration else { return }
                    self.hasNotifiedKernelExit = false
                    self.state.ncStatus = "Connected"
                    self.userExpectedConnected = true
                    if !self.isDemoRunning {
                        self.updateConnectionIcon(connected: true)
                    }
                }
                return
            }

            // API is still unreachable; verify the actual kernel process state
            // before notifying so a merely busy kernel is never killed or alerted.
            let status = self.backend.ctl("status")
            let confirmedDead = status.ok && status.output == "Disconnected"
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.isRefreshingStatus = false
                guard !self.isToggling, generation == self.stateGeneration else { return }
                guard confirmedDead else {
                    // Process is still alive (or status unknown): keep current
                    // state and let the next poll retry without interrupting.
                    return
                }
                self.state.ncStatus = "Disconnected"
                self.state.selectors = []
                self.state.proxiesRaw = [:]
                self.userExpectedConnected = false
                if !self.isDemoRunning {
                    self.updateConnectionIcon(connected: false)
                }
                if !self.hasNotifiedKernelExit {
                    self.hasNotifiedKernelExit = true
                    self.notifyUnexpectedKernelExit()
                }
            }
        }
    }

    private func refreshStateAsync() {
        if isToggling { return }
        let generation = stateGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let newState = self.fetchStateSync(includeProxies: true)
            DispatchQueue.main.async {
                if !self.isToggling, generation == self.stateGeneration {
                    self.state = newState
                    if !self.isDemoRunning {
                        self.updateConnectionIcon(connected: newState.isConnected)
                    }
                    self.updateToolTipIfNeeded(up: self.lastUpRate, down: self.lastDownRate)
                }
            }
        }
    }

    private func fetchStateAsync(includeProxies: Bool = true) async -> SFMState {
        var s = SFMState()
        guard let cfg = await apiClient.getJSON(path: "/configs", timeout: 0.35) else {
            s.ncStatus = "Disconnected"
            return s
        }
        s.ncStatus = "Connected"
        s.mode = cfg["mode"] as? String ?? ""
        s.modeList = cfg["mode-list"] as? [String] ?? []
        guard includeProxies else { return s }

        if let pRoot = await apiClient.getJSON(path: "/proxies", timeout: 0.5),
           let proxies = pRoot["proxies"] as? [String: [String: Any]] {
            populateProxies(proxies, into: &s)
        }
        return s
    }

    private func fetchStateSync(includeProxies: Bool = true, configTimeout: TimeInterval = 0.35) -> SFMState {
        var s = SFMState()
        guard let cfg = fetchJSONSync(path: "/configs", timeout: configTimeout) else {
            s.ncStatus = "Disconnected"
            return s
        }
        s.ncStatus = "Connected"
        s.mode = cfg["mode"] as? String ?? ""
        s.modeList = cfg["mode-list"] as? [String] ?? []
        guard includeProxies else { return s }

        if let pRoot = fetchJSONSync(path: "/proxies", timeout: 0.5),
           let proxies = pRoot["proxies"] as? [String: [String: Any]] {
            populateProxies(proxies, into: &s)
        }
        return s
    }

    private func populateProxies(_ proxies: [String: [String: Any]], into s: inout SFMState) {
        s.proxiesRaw = proxies
        var delays = cachedDelays
        var list: [ProxyGroupInfo] = []
        for (name, info) in proxies {
            if let hist = info["history"] as? [[String: Any]],
               let last = hist.last,
               let d = last["delay"] as? Int, d > 0 {
                delays[name] = d
            }
            let typ = info["type"] as? String ?? ""
            let all = info["all"] as? [String] ?? []
            if typ == "Selector" && !all.isEmpty {
                let now = info["now"] as? String ?? ""
                list.append(ProxyGroupInfo(name: name, now: now, all: all))
            }
        }
        list.sort { a, b in
            let rank: (String) -> Int = { n in
                if n.contains("节点选择") { return 0 }
                if n.contains("AI") { return 1 }
                return 2
            }
            let ra = rank(a.name), rb = rank(b.name)
            if ra != rb { return ra < rb }
            return a.name < b.name
        }
        s.selectors = list
        s.delays = delays
    }

    // MARK: - Subscription Usage Refresh & Profile Actions

    private func fetchSubscriptionUsage(for urlString: String, completion: @escaping (SubscriptionUsageInfo?) -> Void) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            completion(nil)
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { completion(nil); return }
            let preferProxy = self.state.isConnected
            let proxyModes = preferProxy ? [true, false] : [false, true]
            for useProxy in proxyModes {
                for method in ["HEAD", "GET"] {
                    let res = self.backend.performSubscriptionRequestSync(url: url, method: method, useProxy: useProxy)
                    if let http = res.response,
                       let header = http.value(forHTTPHeaderField: "subscription-userinfo"),
                       let parsed = self.backend.parseSubscriptionUserInfo(header) {
                        AppSettings.shared.saveUsage(parsed, for: trimmed)
                        completion(parsed)
                        return
                    }
                    if res.response == nil { break }
                }
            }
            completion(nil)
        }
    }

    private func refreshStaleUsagesIfNeeded() {
        let urls = backend.loadProfiles().filter { $0.isRemote }.map { $0.remoteURL }
        let now = Date()
        for url in urls {
            guard !url.isEmpty, !refreshingUsageURLs.contains(url) else { continue }
            if let cached = AppSettings.shared.cachedUsage(for: url),
               now.timeIntervalSince(cached.fetchedAt) < usageRefreshInterval {
                continue
            }
            refreshingUsageURLs.insert(url)
            fetchSubscriptionUsage(for: url) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshingUsageURLs.remove(url)
                    self?.updateToolTipIfNeeded(up: self?.lastUpRate ?? 0, down: self?.lastDownRate ?? 0)
                }
            }
        }
    }

    private func switchProfileAsync(to entry: ProfileEntry, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { completion(false, "切换失败"); return }
            guard self.backend.selectProfile(id: entry.id) else {
                completion(false, "切换失败")
                return
            }
            if self.state.isConnected && self.backend.isDaemonInstalled {
                self.reloadActiveKernel()
            }
            DispatchQueue.main.async {
                self.refreshActiveProfileCache()
                self.configManagerController?.refreshList()
            }
            completion(true, "已切换")
        }
    }

    private func updateAllRemoteProfiles(
        _ profiles: [ProfileEntry],
        onEachUpdated: @escaping (String, String, SubscriptionUsageInfo?) -> Void,
        completion: @escaping (Int, Int) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { completion(0, profiles.count); return }
            let preferProxy = self.state.isConnected
            var okCount = 0
            var activeUpdated = false

            for prof in profiles {
                let res = self.backend.updateRemoteProfileSync(prof, preferProxy: preferProxy)
                if res.ok {
                    okCount += 1
                    if res.isCurrentlySelected { activeUpdated = true }
                    DispatchQueue.main.async {
                        onEachUpdated(prof.id, res.shortTime ?? "", res.usage)
                    }
                } else if let usage = res.usage {
                    DispatchQueue.main.async {
                        onEachUpdated(prof.id, "", usage)
                    }
                }
            }

            if activeUpdated && AppSettings.shared.autoReloadAfterUpdate && self.state.isConnected {
                self.reloadActiveKernel()
            }
            DispatchQueue.main.async {
                self.configManagerController?.refreshList()
            }
            completion(okCount, profiles.count)
        }
    }

    // MARK: - Proxy Traffic Monitor & Icon Rendering

    private func formatRate(_ bytesPerSec: Int64) -> String {
        if bytesPerSec >= 10 * 1024 * 1024 {
            return String(format: "%.0f MB/s", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 * 1024 {
            return String(format: "%.1f MB/s", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0f KB/s", Double(bytesPerSec) / 1024.0)
        } else {
            return "\(bytesPerSec) B/s"
        }
    }

    private func formatRateTight(_ bytesPerSec: Int64) -> String {
        if bytesPerSec >= 10 * 1024 * 1024 {
            return String(format: "%.0fM/s", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 * 1024 {
            return String(format: "%.1fM/s", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0fK/s", Double(bytesPerSec) / 1024.0)
        } else {
            return "\(bytesPerSec)B/s"
        }
    }

    private func formatRateCompact(_ bytesPerSec: Int64) -> String {
        if bytesPerSec >= 10 * 1024 * 1024 {
            return String(format: "%.0fM", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 * 1024 {
            return String(format: "%.1fM", Double(bytesPerSec) / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0fK", Double(bytesPerSec) / 1024.0)
        } else {
            return "\(bytesPerSec)B"
        }
    }

    /// Hybrid zero-idle-churn traffic monitor:
    /// Subscribes to ws://127.0.0.1:9090/traffic (~27 bytes/sec).
    /// When total traffic is 0 (or below threshold with speed text off), skips /connections completely.
    /// Only when traffic is active does it fetch minimal Codable /connections to isolate proxy-only rates.
    private func syncTrafficStreamState() {
        let style = AppSettings.shared.trafficStyle
        let showSpeed = AppSettings.shared.showMenuBarSpeed
        let wantStream = !isScreenAsleep && !isDemoRunning && !isToggling && state.isConnected && (style != .off || showSpeed)

        if !wantStream {
            trafficReconnectWorkItem?.cancel()
            trafficReconnectWorkItem = nil
            apiClient.stopTrafficStream()
            proxyTrafficTracker.reset()
            if !isDemoRunning && !isToggling {
                if !state.isConnected {
                    lastUpRate = 0
                    lastDownRate = 0
                    stopBlinkTimer()
                    setActivity(.disconnected)
                    updateToolTipIfNeeded(up: 0, down: 0)
                } else if style == .off && !showSpeed {
                    lastUpRate = 0
                    lastDownRate = 0
                    stopBlinkTimer()
                    setActivity(.idle)
                }
            }
            return
        }

        guard !apiClient.isTrafficStreamActive else { return }
        apiClient.startTrafficStream(
            onSample: { [weak self] sample in
                DispatchQueue.main.async { [weak self] in
                    self?.handleTrafficStreamSample(sample)
                }
            },
            onDisconnect: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.proxyTrafficTracker.reset()
                    self.trafficReconnectWorkItem?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        self?.syncTrafficStreamState()
                    }
                    self.trafficReconnectWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
                }
            }
        )
    }

    private func handleTrafficStreamSample(_ sample: TrafficSample) {
        guard !isDemoRunning, !isScreenAsleep, !isToggling, state.isConnected else { return }
        let style = AppSettings.shared.trafficStyle
        let showSpeed = AppSettings.shared.showMenuBarSpeed
        guard style != .off || showSpeed else {
            syncTrafficStreamState()
            return
        }

        let threshold = Int64(AppSettings.shared.trafficThresholdKB) * 1024
        if (sample.up == 0 && sample.down == 0) || (!showSpeed && sample.up < threshold && sample.down < threshold) {
            applyProxyTrafficDelta(up: 0, down: 0, style: style, showSpeed: showSpeed)
            return
        }

        guard !isSamplingConnections else { return }
        isSamplingConnections = true
        Task { [weak self] in
            guard let self = self else { return }
            let items = await self.apiClient.getMinimalConnections(timeout: 0.6)
            await MainActor.run {
                self.isSamplingConnections = false
                guard self.state.isConnected, !self.isToggling, !self.isDemoRunning,
                      let items = items else { return }
                let delta = self.proxyTrafficTracker.consume(items)
                self.applyProxyTrafficDelta(
                    up: delta.up,
                    down: delta.down,
                    style: AppSettings.shared.trafficStyle,
                    showSpeed: AppSettings.shared.showMenuBarSpeed
                )
            }
        }
    }

    private func applyProxyTrafficDelta(up deltaUp: Int64, down deltaDown: Int64, style: TrafficDisplayStyle, showSpeed: Bool) {
        let threshold = Int64(AppSettings.shared.trafficThresholdKB) * 1024
        let hasUp = deltaUp >= threshold
        let hasDown = deltaDown >= threshold
        let nextActivity: TrafficActivity
        if hasUp && hasDown {
            nextActivity = (style == .dominant) ? ((deltaUp > deltaDown) ? .upload : .download) : .both
        } else if hasUp {
            nextActivity = .upload
        } else if hasDown {
            nextActivity = .download
        } else {
            nextActivity = .idle
        }

        let speedChanged = (lastUpRate != deltaUp || lastDownRate != deltaDown)
        lastUpRate = deltaUp
        lastDownRate = deltaDown
        setActivity(nextActivity)
        if showSpeed && speedChanged {
            renderCurrentActivity(force: false)
        }
        updateToolTipIfNeeded(up: deltaUp, down: deltaDown)
    }

    private func updateToolTipIfNeeded(up: Int64, down: Int64) {
        let tip: String
        if !state.isConnected {
            tip = backend.isDaemonInstalled
                ? "sing-box · 已关闭\n左键开启 · 右键菜单"
                : "sing-box · 未安装内核服务\n点击安装并开启"
        } else {
            var lines: [String] = []
            var headerParts = ["sing-box"]
            if !cachedActiveProfileName.isEmpty {
                headerParts.append(cachedActiveProfileName)
            }
            if let primary = state.selectors.first {
                let leaf = resolveLeaf(primary.now)
                if !leaf.isEmpty { headerParts.append(leaf) }
            }
            lines.append(headerParts.joined(separator: " · "))

            if up >= 1024 || down >= 1024 {
                lines.append("代理流量 ↑ \(formatRate(up))  ↓ \(formatRate(down))")
            }
            if !cachedUsageURL.isEmpty, let usage = AppSettings.shared.cachedUsage(for: cachedUsageURL) {
                lines.append(usage.summaryText)
            }
            lines.append("左键关闭 · 右键菜单")
            tip = lines.joined(separator: "\n")
        }
        if tip != lastToolTip {
            lastToolTip = tip
            statusItem.button?.toolTip = tip
        }
    }

    private func updateConnectionIcon(connected: Bool) {
        if !connected {
            proxyTrafficTracker.reset()
            stopBlinkTimer()
            setActivity(.disconnected)
            updateToolTipIfNeeded(up: 0, down: 0)
        } else if currentActivity == .disconnected {
            setActivity(.idle)
            updateToolTipIfNeeded(up: lastUpRate, down: lastDownRate)
        }
        syncTrafficStreamState()
    }

    private func setActivity(_ activity: TrafficActivity) {
        currentActivity = activity
        let style = AppSettings.shared.trafficStyle
        if style == .alternate && activity == .both {
            startBlinkTimer()
        } else {
            stopBlinkTimer()
        }
        renderCurrentActivity(force: false)
    }

    private func startBlinkTimer() {
        guard blinkTimer == nil else { return }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.blinkPhase.toggle()
            self.renderCurrentActivity(force: false)
        }
    }

    private func stopBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        blinkPhase = false
    }

    private func renderCurrentActivity(force: Bool) {
        let theme = AppSettings.shared.iconTheme
        let style = AppSettings.shared.trafficStyle
        let speedStyle = AppSettings.shared.speedStyle
        let effectiveActivity: TrafficActivity = (style == .off && currentActivity != .disconnected) ? .idle : currentActivity
        let effectivePhase = (style == .alternate && effectiveActivity == .both) ? blinkPhase : false

        let threshold = Int64(AppSettings.shared.trafficThresholdKB) * 1024
        let shouldShowSpeed: Bool
        if effectiveActivity == .disconnected || speedStyle == .off {
            shouldShowSpeed = false
        } else if speedStyle == .autoTwoRows {
            shouldShowSpeed = isDemoRunning || lastUpRate >= threshold || lastDownRate >= threshold
        } else {
            shouldShowSpeed = true
        }

        let key = IconCacheKey(theme: theme, style: style, activity: effectiveActivity, blinkPhase: effectivePhase)
        let speedSig: String
        if shouldShowSpeed {
            let uTxt: String
            let dTxt: String
            switch speedStyle {
            case .twoRowsCompact, .singleRow:
                uTxt = formatRateCompact(lastUpRate)
                dTxt = formatRateCompact(lastDownRate)
            case .twoRowsNumeric:
                uTxt = formatRateTight(lastUpRate)
                dTxt = formatRateTight(lastDownRate)
            default:
                uTxt = formatRate(lastUpRate)
                dTxt = formatRate(lastDownRate)
            }
            speedSig = "\(speedStyle.rawValue)|\(uTxt)|\(dTxt)"
        } else {
            speedSig = ""
        }

        if !force && key == lastAppliedKey && speedSig == lastSpeedSignature { return }
        lastAppliedKey = key
        lastSpeedSignature = speedSig

        guard let button = statusItem.button else { return }
        let baseImg = cachedIcons[key] ?? {
            let built = buildMenuBarIcon(key: key)
            if let built = built { cachedIcons[key] = built }
            return built
        }()

        if let baseImg = baseImg {
            if shouldShowSpeed {
                button.image = composeIconWithSpeed(
                    baseIcon: baseImg,
                    style: speedStyle,
                    up: lastUpRate,
                    down: lastDownRate
                )
            } else {
                button.image = baseImg
            }
        }
        button.appearsDisabled = (effectiveActivity == .disconnected)
        button.alphaValue = 1.0
    }

    private func drawBaseIcon(_ baseIcon: NSImage, in iconRect: NSRect, inkColor: NSColor) {
        if baseIcon.isTemplate, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.beginTransparencyLayer(in: iconRect, auxiliaryInfo: nil)
            baseIcon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            inkColor.setFill()
            iconRect.fill(using: .sourceAtop)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else {
            baseIcon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }

    private func composeIconWithSpeed(
        baseIcon: NSImage,
        style: SpeedDisplayStyle,
        up: Int64,
        down: Int64
    ) -> NSImage {
        let iconW = ceil(baseIcon.size.width)
        let xStart = iconW + 3.0

        switch style {
        case .twoRows, .autoTwoRows, .twoRowsCompact:
            let compact = (style == .twoRowsCompact)
            let upText = compact ? formatRateCompact(up) : formatRate(up)
            let downText = compact ? formatRateCompact(down) : formatRate(down)
            let arrowFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)
            let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .regular)
            let arrowW: CGFloat = 8.0
            let arrowGap: CGFloat = 2.0
            let textW: CGFloat = compact ? 27.0 : 41.5
            let totalSize = NSSize(width: xStart + arrowW + arrowGap + textW, height: 22.0)

            let out = NSImage(size: totalSize, flipped: false) { drawRect in
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let textColor = isDark ? NSColor.white : NSColor.black
                let iconRect = NSRect(x: 0, y: (drawRect.height - baseIcon.size.height) / 2.0, width: baseIcon.size.width, height: baseIcon.size.height)
                self.drawBaseIcon(baseIcon, in: iconRect, inkColor: textColor)

                let leftPara = NSMutableParagraphStyle()
                leftPara.alignment = .left
                leftPara.lineBreakMode = .byClipping
                let textX = xStart + arrowW + arrowGap

                ("↑" as NSString).draw(in: NSRect(x: xStart, y: 11.1, width: arrowW, height: 10.5), withAttributes: [.font: arrowFont, .foregroundColor: NSColor.systemRed])
                (upText as NSString).draw(in: NSRect(x: textX, y: 10.8, width: textW, height: 10.5), withAttributes: [.font: rateFont, .foregroundColor: textColor, .paragraphStyle: leftPara])
                ("↓" as NSString).draw(in: NSRect(x: xStart, y: 1.1, width: arrowW, height: 10.5), withAttributes: [.font: arrowFont, .foregroundColor: NSColor.systemBlue])
                (downText as NSString).draw(in: NSRect(x: textX, y: 0.8, width: textW, height: 10.5), withAttributes: [.font: rateFont, .foregroundColor: textColor, .paragraphStyle: leftPara])
                return true
            }
            out.isTemplate = false
            return out

        case .twoRowsNumeric:
            let upText = formatRateTight(up)
            let downText = formatRateTight(down)
            let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .regular)
            let textW: CGFloat = 33.0
            let numGap: CGFloat = (AppSettings.shared.trafficStyle == .dots) ? 3.5 : 4.0
            let textX = iconW + numGap
            let totalSize = NSSize(width: textX + textW, height: 22.0)
            let isMonoTemplate = baseIcon.isTemplate

            let out = NSImage(size: totalSize, flipped: false) { drawRect in
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let textColor = isMonoTemplate ? NSColor.black : (isDark ? NSColor.white : NSColor.black)
                let iconRect = NSRect(x: 0, y: (drawRect.height - baseIcon.size.height) / 2.0, width: baseIcon.size.width, height: baseIcon.size.height)
                if isMonoTemplate {
                    baseIcon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                } else {
                    self.drawBaseIcon(baseIcon, in: iconRect, inkColor: textColor)
                }

                let leftPara = NSMutableParagraphStyle()
                leftPara.alignment = .left
                leftPara.lineBreakMode = .byClipping

                (upText as NSString).draw(in: NSRect(x: textX, y: 10.8, width: textW, height: 10.5), withAttributes: [.font: rateFont, .foregroundColor: textColor, .paragraphStyle: leftPara])
                (downText as NSString).draw(in: NSRect(x: textX, y: 0.8, width: textW, height: 10.5), withAttributes: [.font: rateFont, .foregroundColor: textColor, .paragraphStyle: leftPara])
                return true
            }
            out.isTemplate = isMonoTemplate
            return out

        case .singleRow:
            let upText = formatRateCompact(up)
            let dnText = formatRateCompact(down)
            let arrowFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)
            let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
            let slotW: CGFloat = 36.0
            let totalSize = NSSize(width: xStart + slotW * 2.0 + 3.0, height: 22.0)

            let out = NSImage(size: totalSize, flipped: false) { drawRect in
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let textColor = isDark ? NSColor.white : NSColor.black
                let iconRect = NSRect(x: 0, y: (drawRect.height - baseIcon.size.height) / 2.0, width: baseIcon.size.width, height: baseIcon.size.height)
                self.drawBaseIcon(baseIcon, in: iconRect, inkColor: textColor)

                let upAttr = NSMutableAttributedString()
                upAttr.append(NSAttributedString(string: "↑", attributes: [.font: arrowFont, .foregroundColor: NSColor.systemRed]))
                upAttr.append(NSAttributedString(string: upText, attributes: [.font: rateFont, .foregroundColor: textColor]))
                let dnAttr = NSMutableAttributedString()
                dnAttr.append(NSAttributedString(string: "↓", attributes: [.font: arrowFont, .foregroundColor: NSColor.systemBlue]))
                dnAttr.append(NSAttributedString(string: dnText, attributes: [.font: rateFont, .foregroundColor: textColor]))

                let y = (drawRect.height - upAttr.size().height) / 2.0 - 0.5
                upAttr.draw(at: NSPoint(x: xStart, y: y))
                dnAttr.draw(at: NSPoint(x: xStart + slotW + 2.0, y: y))
                return true
            }
            out.isTemplate = false
            return out

        case .downloadOnly:
            let dnText = formatRate(down)
            let arrowFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)
            let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
            let totalSize = NSSize(width: xStart + 54.0, height: 22.0)

            let out = NSImage(size: totalSize, flipped: false) { drawRect in
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let textColor = isDark ? NSColor.white : NSColor.black
                let iconRect = NSRect(x: 0, y: (drawRect.height - baseIcon.size.height) / 2.0, width: baseIcon.size.width, height: baseIcon.size.height)
                self.drawBaseIcon(baseIcon, in: iconRect, inkColor: textColor)

                let colored = NSMutableAttributedString()
                colored.append(NSAttributedString(string: "↓", attributes: [.font: arrowFont, .foregroundColor: NSColor.systemBlue]))
                colored.append(NSAttributedString(string: " " + dnText, attributes: [.font: rateFont, .foregroundColor: textColor]))
                colored.draw(at: NSPoint(x: xStart, y: (drawRect.height - colored.size().height) / 2.0 - 0.5))
                return true
            }
            out.isTemplate = false
            return out

        case .off:
            return baseIcon
        }
    }

    private func buildMenuBarIcon(key: IconCacheKey) -> NSImage? {
        let baseCfg = NSImage.SymbolConfiguration(pointSize: 16.5, weight: .regular)
        let symbolName = (key.activity == .disconnected) ? key.theme.offSymbol : key.theme.onSymbol
        let refCfg = baseCfg.applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let refSym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SFMBar")?
            .withSymbolConfiguration(refCfg) else { return nil }
        let symSize = refSym.size

        if key.style == .dots && key.activity != .disconnected {
            let gapAfterIcon: CGFloat = 3.5
            let dotD: CGFloat = 3.6
            let totalSize = NSSize(width: ceil(symSize.width) + gapAfterIcon + dotD, height: max(20.0, ceil(symSize.height)))
            let showUp = (key.activity == .upload || key.activity == .both)
            let showDown = (key.activity == .download || key.activity == .both)
            let isMonoTemplate = (!showUp && !showDown)

            let out = NSImage(size: totalSize, flipped: false) { drawRect in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let inkColor = isMonoTemplate ? NSColor.black : (isDark ? NSColor.white : NSColor.black)

                let tintedCfg = baseCfg.applying(NSImage.SymbolConfiguration(paletteColors: [inkColor]))
                if let tintedSym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SFMBar")?
                    .withSymbolConfiguration(tintedCfg) {
                    let symRect = NSRect(x: 0, y: (drawRect.height - symSize.height) / 2.0, width: symSize.width, height: symSize.height)
                    tintedSym.draw(in: symRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                }

                let dotX = ceil(symSize.width) + gapAfterIcon
                ctx.saveGState()
                ctx.setAllowsAntialiasing(true)
                ctx.setShouldAntialias(true)
                ctx.setFillColor(showUp ? NSColor.systemRed.cgColor : inkColor.cgColor)
                ctx.fillEllipse(in: CGRect(x: dotX, y: drawRect.midY + 2.4, width: dotD, height: dotD))
                ctx.setFillColor(showDown ? NSColor.systemBlue.cgColor : inkColor.cgColor)
                ctx.fillEllipse(in: CGRect(x: dotX, y: drawRect.midY - 2.4 - dotD, width: dotD, height: dotD))
                ctx.restoreGState()
                return true
            }
            out.isTemplate = isMonoTemplate
            return out
        }

        if key.activity == .disconnected || key.activity == .idle {
            let out = NSImage(size: symSize, flipped: false) { drawRect in
                let blackCfg = baseCfg.applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
                if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SFMBar")?
                    .withSymbolConfiguration(blackCfg) {
                    sym.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                }
                return true
            }
            out.isTemplate = true
            return out
        }

        let out = NSImage(size: symSize, flipped: false) { drawRect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let red = NSColor.systemRed.cgColor
            let blue = NSColor.systemBlue.cgColor

            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.interpolationQuality = .high
            ctx.beginTransparencyLayer(in: drawRect, auxiliaryInfo: nil)

            refSym.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            ctx.setBlendMode(.sourceAtop)

            switch key.activity {
            case .upload:
                ctx.setFillColor(red)
                ctx.fill(drawRect)
            case .download:
                ctx.setFillColor(blue)
                ctx.fill(drawRect)
            case .both:
                if key.style == .alternate {
                    ctx.setFillColor(key.blinkPhase ? red : blue)
                    ctx.fill(drawRect)
                } else if key.style == .split {
                    if key.theme == .paperplane {
                        ctx.setFillColor(blue)
                        ctx.fill(drawRect)
                        let upperWing = CGMutablePath()
                        upperWing.move(to: CGPoint(x: drawRect.minX, y: drawRect.minY))
                        upperWing.addLine(to: CGPoint(x: drawRect.maxX, y: drawRect.maxY))
                        upperWing.addLine(to: CGPoint(x: drawRect.minX, y: drawRect.maxY))
                        upperWing.closeSubpath()
                        ctx.setFillColor(red)
                        ctx.addPath(upperWing)
                        ctx.fillPath()
                    } else if let cs = red.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
                              let grad = CGGradient(
                                  colorsSpace: cs,
                                  colors: [red, red, blue, blue] as CFArray,
                                  locations: [0.0, 0.42, 0.58, 1.0]
                              ) {
                        ctx.drawLinearGradient(
                            grad,
                            start: CGPoint(x: drawRect.midX, y: drawRect.maxY),
                            end: CGPoint(x: drawRect.midX, y: drawRect.minY),
                            options: []
                        )
                    }
                } else {
                    ctx.setFillColor(blue)
                    ctx.fill(drawRect)
                }
            default:
                break
            }

            ctx.endTransparencyLayer()
            ctx.restoreGState()
            return true
        }
        out.isTemplate = false
        return out
    }

    // MARK: - Menu Builders

    private func resolveLeaf(_ name: String, depth: Int = 0) -> String {
        if depth > 4 { return name }
        guard let info = state.proxiesRaw[name],
              let now = info["now"] as? String,
              !now.isEmpty, now != name else { return name }
        return resolveLeaf(now, depth: depth + 1)
    }

    private func resolveDelay(_ name: String, depth: Int = 0) -> Int? {
        if let d = state.delays[name], d > 0 { return d }
        if depth > 3 { return nil }
        if let info = state.proxiesRaw[name],
           let now = info["now"] as? String,
           !now.isEmpty, now != name {
            return resolveDelay(now, depth: depth + 1)
        }
        return nil
    }

    private func cleanTitle(_ s: String) -> String {
        let stripped = s.unicodeScalars.drop { scalar in
            let v = scalar.value
            return (v >= 0x1F300 && v <= 0x1FAFF) || (v >= 0x2600 && v <= 0x27BF) || v == 0xFE0F || v == 0x200D || v == 0x20
        }
        let res = String(String.UnicodeScalarView(stripped)).trimmingCharacters(in: .whitespaces)
        return res.isEmpty ? s : res
    }

    private func displayModeLabel(_ m: String) -> String {
        if m == "关闭代理" { return "直连模式" }
        return m
    }

    private func truncateToWidth(_ text: String, font: NSFont, maxWidth: CGFloat) -> String {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        if (text as NSString).size(withAttributes: attrs).width <= maxWidth { return text }
        var chars = Array(text)
        while chars.count > 1 {
            chars.removeLast()
            let candidate = String(chars) + "…"
            if (candidate as NSString).size(withAttributes: attrs).width <= maxWidth { return candidate }
        }
        return "…"
    }

    private func makeSpinnerFrames() -> [NSImage] {
        let count = 8
        let side: CGFloat = 11.0
        var frames: [NSImage] = []
        for step in 0..<count {
            let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                let cx = rect.midX, cy = rect.midY
                let innerR: CGFloat = 2.4, outerR: CGFloat = 4.8
                ctx.setLineCap(.round)
                ctx.setLineWidth(1.3)
                for spoke in 0..<count {
                    let dist = (step - spoke + count) % count
                    let alpha = max(0.18, 1.0 - CGFloat(dist) * 0.115)
                    let angle = CGFloat.pi / 2.0 - (CGFloat(spoke) * 2.0 * CGFloat.pi / CGFloat(count))
                    ctx.setStrokeColor(NSColor.black.withAlphaComponent(alpha).cgColor)
                    ctx.move(to: CGPoint(x: cx + cos(angle) * innerR, y: cy + sin(angle) * innerR))
                    ctx.addLine(to: CGPoint(x: cx + cos(angle) * outerR, y: cy + sin(angle) * outerR))
                    ctx.strokePath()
                }
                return true
            }
            img.isTemplate = true
            frames.append(img)
        }
        return frames
    }

    private func makeNodeAttributedTitle(
        name: String,
        delay: Int?,
        isActiveLeaf: Bool,
        tabLocation: CGFloat,
        maxNameWidth: CGFloat,
        loadingFrame: Int? = nil
    ) -> NSAttributedString {
        let nameFont = isActiveLeaf
            ? NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            : NSFont.menuFont(ofSize: 0)
        let delayFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)

        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: tabLocation)]
        para.lineBreakMode = .byClipping

        let displayName = truncateToWidth(name, font: nameFont, maxWidth: maxNameWidth)
        let result = NSMutableAttributedString(string: displayName, attributes: [.font: nameFont, .paragraphStyle: para])

        if let frame = loadingFrame, !spinnerFrames.isEmpty {
            result.append(NSAttributedString(string: "\t", attributes: [.font: delayFont, .paragraphStyle: para]))
            let att = NSTextAttachment()
            att.image = spinnerFrames[frame % spinnerFrames.count]
            att.bounds = CGRect(x: 0, y: -1.5, width: 11, height: 11)
            let attStr = NSMutableAttributedString(attachment: att)
            attStr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: attStr.length))
            result.append(attStr)
            return result
        }

        let delayText: String
        let delayColor: NSColor
        if let d = delay, d > 0 {
            delayText = "\t\(d)ms"
            delayColor = (d < 200) ? .systemGreen : ((d < 450) ? .systemOrange : .systemRed)
        } else {
            delayText = "\t—"
            delayColor = .tertiaryLabelColor
        }
        result.append(NSAttributedString(string: delayText, attributes: [.font: delayFont, .foregroundColor: delayColor, .paragraphStyle: para]))
        return result
    }

    private func shortHeaderNodeLabel(_ raw: String, ultraShort: Bool = false) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed == "DIRECT" { return "直连" }
        if trimmed == "REJECT" { return "拦截" }
        if trimmed == SingBoxBackend.aiLandingTag { return "链式落地" }

        let seps = CharacterSet(charactersIn: "|｜")
        var s = trimmed.components(separatedBy: seps).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmed
        if s.isEmpty { s = trimmed }

        // Strip trailing billing multiplier like "-0.1倍", " 0.5x", "[2x]"
        if let multRe = try? NSRegularExpression(pattern: #"(?i)[\s\-_\[\(【]*\d+(?:\.\d+)?\s*(?:倍|x)[\]\)】]*$"#) {
            let range = NSRange(s.startIndex..., in: s)
            let stripped = multRe.stringByReplacingMatches(in: s, range: range, withTemplate: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_")))
            if !stripped.isEmpty { s = stripped }
        }

        if ultraShort {
            // Compress flag + region + city/tag + number (e.g. "🇺🇸美国圣何塞06" -> "🇺🇸美国06")
            if let re = try? NSRegularExpression(pattern: #"^([\p{Regional_Indicator}]{2})\s*(新加坡|[\p{Han}]{2})[^\d]*(\d+)?$"#) {
                let range = NSRange(s.startIndex..., in: s)
                if let m = re.firstMatch(in: s, range: range),
                   let rFlag = Range(m.range(at: 1), in: s),
                   let rRegion = Range(m.range(at: 2), in: s) {
                    let num = Range(m.range(at: 3), in: s).map { String(s[$0]) } ?? ""
                    return "\(s[rFlag])\(s[rRegion])\(num)"
                }
            }
        }
        return s
    }

    /// Ultra-compact right-side badge for group rows: "🇺🇸 06" / "跟随" / "直连" — keeps original menu width & style.
    private func groupBadgeText(now: String) -> String {
        guard !now.isEmpty else { return "" }
        if now == "DIRECT" { return "直连" }
        if now == "REJECT" { return "拦截" }
        if now == SingBoxBackend.aiLandingTag { return "落地" }
        if (state.proxiesRaw[now]?["type"] as? String) == "Selector" { return "跟随" }
        let leaf = resolveLeaf(now)
        let label = shortHeaderNodeLabel(leaf.isEmpty ? now : leaf, ultraShort: true)
        if let re = try? NSRegularExpression(pattern: #"^([\p{Regional_Indicator}]{2})\D*?(\d+)?$"#),
           let m = re.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
           let rFlag = Range(m.range(at: 1), in: label) {
            if let rNum = Range(m.range(at: 2), in: label) {
                return "\(label[rFlag]) \(label[rNum])"
            }
            return String(label[rFlag])
        }
        return truncateToWidth(label, font: NSFont.systemFont(ofSize: 12), maxWidth: 56)
    }

    private func applyGroupBadge(to item: NSMenuItem, groupName: String, now: String, tabLocation: CGFloat) {
        let title = cleanTitle(groupName)
        item.title = title
        let badge = groupBadgeText(now: now)
        guard !badge.isEmpty, tabLocation > 0 else {
            item.attributedTitle = nil
            return
        }
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: tabLocation)]
        let attr = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .paragraphStyle: para
        ])
        attr.append(NSAttributedString(string: "\t" + badge, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: para
        ]))
        item.attributedTitle = attr
    }

    private func groupBadgeTabLocation(otherTitles: [String], groups: [ProxyGroupInfo]) -> CGFloat {
        let menuFont = NSFont.menuFont(ofSize: 0)
        let badgeFont = NSFont.systemFont(ofSize: 12)
        let w: (String, NSFont) -> CGFloat = { s, f in ceil((s as NSString).size(withAttributes: [.font: f]).width) }
        var loc = otherTitles.map { w($0, menuFont) }.max() ?? 0
        for g in groups {
            let badge = groupBadgeText(now: g.now)
            guard !badge.isEmpty else { continue }
            loc = max(loc, w(cleanTitle(g.name), menuFont) + 16 + w(badge, badgeFont))
        }
        return loc
    }

    private func makeGroupMenuItem(_ grp: ProxyGroupInfo, badgeTabLocation: CGFloat = 0) -> NSMenuItem {
        let item = NSMenuItem(title: cleanTitle(grp.name), action: nil, keyEquivalent: "")
        applyGroupBadge(to: item, groupName: grp.name, now: grp.now, tabLocation: badgeTabLocation)
        let isGlobalMode = state.mode.contains("全局") || state.mode.lowercased().contains("global")
        if isGlobalMode,
           let globalInfo = state.proxiesRaw["GLOBAL"],
           let globalNow = globalInfo["now"] as? String,
           globalNow == grp.name {
            item.state = .on
        }
        let sub = NSMenu()
        sub.autoenablesItems = false
        let hoverCoord = MenuHoverCoordinator.attach(to: sub)

        let submenuWidth: CGFloat = 310
        let tabLocation: CGFloat = 266
        let maxNameWidth: CGFloat = 212
        sub.minimumWidth = submenuWidth

        var nodeItems: [(String, NSMenuItem)] = []

        let testItem = NSMenuItem()
        let testView = InlineActionRowView(title: "测速", busyTitle: "测速中…", width: submenuWidth, hoverCoordinator: hoverCoord) { [weak self, weak sub] done in
            guard let self = self else { done(nil, nil); return }
            let groupName = grp.name

            var frameIdx = 0
            let renderLoadingFrame: () -> Void = { [weak self, weak sub] in
                guard let self = self, let sub = sub else { return }
                for (nodeName, mItem) in nodeItems {
                    let isActive = (mItem.state == .on || mItem.state == .mixed)
                    mItem.attributedTitle = self.makeNodeAttributedTitle(
                        name: nodeName,
                        delay: nil,
                        isActiveLeaf: isActive,
                        tabLocation: tabLocation,
                        maxNameWidth: maxNameWidth,
                        loadingFrame: frameIdx
                    )
                    sub.itemChanged(mItem)
                }
                frameIdx = (frameIdx + 1) % 8
            }
            renderLoadingFrame()

            let spinTimer = Timer(timeInterval: 0.125, repeats: true) { [weak sub] t in
                if sub == nil { t.invalidate(); return }
                renderLoadingFrame()
            }
            RunLoop.main.add(spinTimer, forMode: .common)

            DispatchQueue.global(qos: .userInitiated).async {
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "/")
                let encoded = groupName.addingPercentEncoding(withAllowedCharacters: allowed) ?? groupName
                let probe = AppSettings.shared.speedTestURL
                    .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204"
                let path = "/group/\(encoded)/delay?url=\(probe)&timeout=3000"
                let res = self.fetchJSONSync(path: path, timeout: 4.5)
                let fresh = self.fetchStateSync(includeProxies: true)

                DispatchQueue.main.async {
                    spinTimer.invalidate()
                    if let res = res {
                        for (k, v) in res {
                            if let d = v as? Int, d > 0 { self.cachedDelays[k] = d }
                        }
                    }
                    var merged = fresh
                    for (k, v) in self.cachedDelays { merged.delays[k] = v }
                    self.state = merged

                    let updatedNow = merged.selectors.first(where: { $0.name == groupName })?.now ?? grp.now
                    let activeLeaf = self.resolveLeaf(updatedNow)
                    for (nodeName, mItem) in nodeItems {
                        let d = self.resolveDelay(nodeName)
                        let isDirectSelected = (nodeName == updatedNow)
                        let isIndirectLeaf = (!isDirectSelected && nodeName == activeLeaf)
                        mItem.state = isDirectSelected ? .on : (isIndirectLeaf ? .mixed : .off)
                        mItem.attributedTitle = self.makeNodeAttributedTitle(
                            name: nodeName,
                            delay: d,
                            isActiveLeaf: isDirectSelected || isIndirectLeaf,
                            tabLocation: tabLocation,
                            maxNameWidth: maxNameWidth
                        )
                        sub?.itemChanged(mItem)
                    }
                    done(nil, nil)
                }
            }
        }
        testItem.view = testView
        sub.addItem(testItem)

        let fastestItem = NSMenuItem()
        let fastestView = InlineActionRowView(title: "选最快节点", busyTitle: "测速择优中…", width: submenuWidth, hoverCoordinator: hoverCoord) { [weak self, weak sub, weak item] done in
            guard let self = self else { done(nil, nil); return }
            let groupName = grp.name

            let pickAndSelect: () -> Void = { [weak self, weak sub, weak item] in
                guard let self = self else { done(nil, nil); return }
                var bestNode: String?
                var bestDelay = Int.max
                for nodeName in grp.all {
                    if nodeName == "DIRECT" || nodeName == "REJECT" { continue }
                    if let d = self.resolveDelay(nodeName), d > 0, d < bestDelay {
                        bestDelay = d
                        bestNode = nodeName
                    }
                }
                guard let target = bestNode else {
                    done("暂无可用节点", nil)
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    var allowed = CharacterSet.urlPathAllowed
                    allowed.remove(charactersIn: "/")
                    let encoded = groupName.addingPercentEncoding(withAllowedCharacters: allowed) ?? groupName
                    self.sendAPIRequest(method: "PUT", path: "/proxies/\(encoded)", body: ["name": target])
                    let fresh = self.fetchStateSync(includeProxies: true)
                    DispatchQueue.main.async {
                        var merged = fresh
                        for (k, v) in self.cachedDelays { merged.delays[k] = v }
                        self.state = merged
                        let updatedNow = merged.selectors.first(where: { $0.name == groupName })?.now ?? target
                        let activeLeaf = self.resolveLeaf(updatedNow)
                        for (nodeName, mItem) in nodeItems {
                            let d = self.resolveDelay(nodeName)
                            let isDirectSelected = (nodeName == updatedNow)
                            let isIndirectLeaf = (!isDirectSelected && nodeName == activeLeaf)
                            mItem.state = isDirectSelected ? .on : (isIndirectLeaf ? .mixed : .off)
                            mItem.attributedTitle = self.makeNodeAttributedTitle(
                                name: nodeName,
                                delay: d,
                                isActiveLeaf: isDirectSelected || isIndirectLeaf,
                                tabLocation: tabLocation,
                                maxNameWidth: maxNameWidth
                            )
                            sub?.itemChanged(mItem)
                        }
                        if let parentItem = item {
                            self.applyGroupBadge(to: parentItem, groupName: groupName, now: updatedNow, tabLocation: badgeTabLocation)
                            parentItem.menu?.itemChanged(parentItem)
                        }
                        self.updateToolTipIfNeeded(up: self.lastUpRate, down: self.lastDownRate)
                        done("已切至最快 \(bestDelay)ms", nil)
                    }
                }
            }

            let hasAnyDelay = grp.all.contains { n in
                n != "DIRECT" && n != "REJECT" && (self.resolveDelay(n) ?? 0) > 0
            }
            if hasAnyDelay {
                pickAndSelect()
            } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    var allowed = CharacterSet.urlPathAllowed
                    allowed.remove(charactersIn: "/")
                    let encoded = groupName.addingPercentEncoding(withAllowedCharacters: allowed) ?? groupName
                    let probe = AppSettings.shared.speedTestURL
                        .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204"
                    let path = "/group/\(encoded)/delay?url=\(probe)&timeout=3000"
                    let res = self.fetchJSONSync(path: path, timeout: 4.5)
                    DispatchQueue.main.async {
                        if let res = res {
                            for (k, v) in res {
                                if let d = v as? Int, d > 0 { self.cachedDelays[k] = d }
                            }
                        }
                        pickAndSelect()
                    }
                }
            }
        }
        fastestItem.view = fastestView
        sub.addItem(fastestItem)
        sub.addItem(.separator())

        let activeLeaf = resolveLeaf(grp.now)
        for node in grp.all {
            let nItem = NSMenuItem(title: node, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            nItem.target = self
            let isDirectSelected = (node == grp.now)
            let isIndirectLeaf = (!isDirectSelected && node == activeLeaf)
            nItem.state = isDirectSelected ? .on : (isIndirectLeaf ? .mixed : .off)
            nItem.attributedTitle = makeNodeAttributedTitle(
                name: node,
                delay: resolveDelay(node),
                isActiveLeaf: isDirectSelected || isIndirectLeaf,
                tabLocation: tabLocation,
                maxNameWidth: maxNameWidth
            )
            nItem.representedObject = MenuActionPayload(kind: "select", arg1: grp.name, arg2: node)
            sub.addItem(nItem)
            nodeItems.append((node, nItem))
        }
        item.submenu = sub
        return item
    }

    private func makeProfilesMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "配置管理", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        let hoverCoord = MenuHoverCoordinator.attach(to: sub)
        let subWidth: CGFloat = 276
        sub.minimumWidth = subWidth

        let profiles = backend.loadProfiles()
        let remoteProfiles = profiles.filter { $0.isRemote }
        var setCheckHandlers: [String: (Bool) -> Void] = [:]
        var remoteCards: [String: ProfileCardRowView] = [:]
        var activeID = profiles.first(where: { $0.isSelected })?.id ?? ""

        if !remoteProfiles.isEmpty {
            let allItem = NSMenuItem()
            allItem.view = InlineActionRowView(
                title: "更新订阅",
                busyTitle: "更新订阅中…",
                width: subWidth,
                hoverCoordinator: hoverCoord
            ) { [weak self] done in
                guard let self = self else { done(nil, nil); return }
                self.updateAllRemoteProfiles(
                    remoteProfiles,
                    onEachUpdated: { pid, newTime, usage in
                        if !newTime.isEmpty { remoteCards[pid]?.setRightSubtitle(newTime) }
                        if let usage = usage { remoteCards[pid]?.setUsage(usage) }
                    },
                    completion: { okCount, total in
                        if okCount == total { done("已更新订阅", nil) }
                        else if okCount > 0 { done("已更新 \(okCount)/\(total)", nil) }
                        else { done("更新失败", nil) }
                    }
                )
            }
            sub.addItem(allItem)
        }

        let manageItem = NSMenuItem()
        manageItem.view = MenuLinkRowView(
            title: "管理配置…",
            width: subWidth,
            hoverCoordinator: hoverCoord
        ) { [weak self] in
            self?.openConfigManagerWindow()
        }
        sub.addItem(manageItem)

        if !profiles.isEmpty {
            sub.addItem(.separator())
            for (idx, prof) in profiles.enumerated() {
                if idx > 0 { sub.addItem(.separator()) }
                let pItem = NSMenuItem()
                if prof.isRemote {
                    let shortTime = backend.formatLocalShortTime(prof.lastUpdated)
                    let cached = AppSettings.shared.cachedUsage(for: prof.remoteURL)
                    let cardView = ProfileCardRowView(
                        title: prof.name,
                        busyTitle: "切换中…",
                        rightSubtitle: shortTime,
                        checked: prof.isSelected,
                        usage: cached,
                        width: subWidth,
                        hoverCoordinator: hoverCoord,
                        onSelectProfile: { [weak self] done in
                            guard let self = self else { done(nil, nil); return }
                            if activeID == prof.id {
                                done("当前配置", nil)
                                return
                            }
                            self.switchProfileAsync(to: prof) { ok, msg in
                                if ok {
                                    DispatchQueue.main.async {
                                        activeID = prof.id
                                        for (id, setter) in setCheckHandlers { setter(id == prof.id) }
                                    }
                                }
                                done(msg, nil)
                            }
                        },
                        onRefreshUsage: { [weak self] done in
                            guard let self = self else { done(nil, nil); return }
                            self.fetchSubscriptionUsage(for: prof.remoteURL) { info in
                                done(info, info == nil ? "查询失败，请重试" : nil)
                            }
                        }
                    )
                    remoteCards[prof.id] = cardView
                    setCheckHandlers[prof.id] = { [weak cardView] checked in cardView?.setChecked(checked) }
                    pItem.view = cardView
                } else {
                    let rowView = InlineActionRowView(
                        title: prof.name,
                        busyTitle: "切换中…",
                        rightSubtitle: prof.typeBadge,
                        checked: prof.isSelected,
                        width: subWidth,
                        hoverCoordinator: hoverCoord
                    ) { [weak self] done in
                        guard let self = self else { done(nil, nil); return }
                        if activeID == prof.id {
                            done("当前配置", nil)
                            return
                        }
                        self.switchProfileAsync(to: prof) { ok, msg in
                            if ok {
                                DispatchQueue.main.async {
                                    activeID = prof.id
                                    for (id, setter) in setCheckHandlers { setter(id == prof.id) }
                                }
                            }
                            done(msg, nil)
                        }
                    }
                    setCheckHandlers[prof.id] = { [weak rowView] checked in rowView?.setChecked(checked) }
                    pItem.view = rowView
                }
                sub.addItem(pItem)
            }
        }

        item.submenu = sub
        return item
    }

    private func makeDiagnosticsMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "连接与日志", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false

        let connItem = NSMenuItem(title: "实时连接…", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        connItem.target = self
        connItem.representedObject = MenuActionPayload(kind: "openDiagnostics")
        sub.addItem(connItem)

        let logItem = NSMenuItem(title: "内核日志…", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        logItem.target = self
        logItem.representedObject = MenuActionPayload(kind: "openLogs")
        sub.addItem(logItem)

        let probeItem = NSMenuItem(title: "链路诊断…", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        probeItem.target = self
        probeItem.representedObject = MenuActionPayload(kind: "openProbe")
        sub.addItem(probeItem)

        sub.addItem(.separator())

        let copyProxyItem = NSMenuItem(title: "复制终端代理命令", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        copyProxyItem.target = self
        copyProxyItem.representedObject = MenuActionPayload(kind: "copyProxyCmd")
        sub.addItem(copyProxyItem)

        item.submenu = sub
        return item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if !backend.isDaemonInstalled {
            let installItem = NSMenuItem(title: "安装并开启原生内核…", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            installItem.target = self
            installItem.representedObject = MenuActionPayload(kind: "installDaemon")
            menu.addItem(installItem)
        } else {
            let toggleItem = NSMenuItem(
                title: state.isConnected ? "关闭代理" : "开启代理",
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            toggleItem.target = self
            toggleItem.representedObject = MenuActionPayload(kind: "toggle")
            menu.addItem(toggleItem)
        }

        if state.isConnected && !state.modeList.isEmpty {
            menu.addItem(.separator())
            for m in state.modeList {
                let item = NSMenuItem(title: displayModeLabel(m), action: #selector(handleMenuAction(_:)), keyEquivalent: "")
                item.target = self
                item.state = (m == state.mode) ? .on : .off
                item.representedObject = MenuActionPayload(kind: "mode", arg1: m)
                menu.addItem(item)
            }
        }

        if state.isConnected && !state.selectors.isEmpty {
            menu.addItem(.separator())
            let primary = Array(state.selectors.prefix(2))
            let secondary = Array(state.selectors.dropFirst(2))
            let otherTitles = ["关闭代理", "开启代理", "更多分组", "配置管理", "连接与日志", "设置…", "退出"]
                + state.modeList.map { displayModeLabel($0) }
            let primaryTab = groupBadgeTabLocation(otherTitles: otherTitles, groups: primary)
            for grp in primary { menu.addItem(makeGroupMenuItem(grp, badgeTabLocation: primaryTab)) }
            if !secondary.isEmpty {
                let moreItem = NSMenuItem(title: "更多分组", action: nil, keyEquivalent: "")
                let moreSub = NSMenu()
                let secondaryTab = groupBadgeTabLocation(otherTitles: [], groups: secondary)
                for grp in secondary { moreSub.addItem(makeGroupMenuItem(grp, badgeTabLocation: secondaryTab)) }
                moreItem.submenu = moreSub
                menu.addItem(moreItem)
            }
        }

        menu.addItem(.separator())
        menu.addItem(makeProfilesMenuItem())
        menu.addItem(makeDiagnosticsMenuItem())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        settingsItem.target = self
        settingsItem.representedObject = MenuActionPayload(kind: "openSettings")
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        quitItem.target = self
        quitItem.representedObject = MenuActionPayload(kind: "quit")
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? MenuActionPayload else { return }
        switch payload.kind {
        case "toggle":
            toggleProxy()
        case "installDaemon":
            triggerDaemonInstall()
        case "mode":
            let mode = payload.arg1
            Task { [weak self] in
                guard let self = self else { return }
                _ = await self.apiClient.send(method: "PATCH", path: "/configs", body: ["mode": mode])
                await MainActor.run { self.refreshStateAsync() }
            }
        case "select":
            let group = payload.arg1
            let node = payload.arg2
            Task { [weak self] in
                guard let self = self else { return }
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "/")
                let encoded = group.addingPercentEncoding(withAllowedCharacters: allowed) ?? group
                _ = await self.apiClient.send(method: "PUT", path: "/proxies/\(encoded)", body: ["name": node])
                await MainActor.run { self.refreshStateAsync() }
            }
        case "openConfigManager":
            openConfigManagerWindow()
        case "openDiagnostics":
            openDiagnosticsWindow(tab: 0)
        case "openLogs":
            openDiagnosticsWindow(tab: 1)
        case "openProbe":
            openDiagnosticsWindow(tab: 2)
        case "copyProxyCmd":
            copyTerminalProxyCommand()
        case "openSettings":
            openSettingsWindow()
        case "quit":
            NSApp.terminate(nil)
        default:
            break
        }
    }

    // MARK: - Loopback Clash API Bridges

    private func fetchJSONSync(path: String, timeout: TimeInterval = 0.6) -> [String: Any]? {
        apiClient.getJSONSync(path: path, timeout: timeout)
    }

    private func sendAPIRequest(method: String, path: String, body: [String: Any]) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            _ = await self.apiClient.send(method: method, path: path, body: body)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.5)
    }
}

private extension ProfileEntry {
    var urlOrEmpty: String { remoteURL }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
