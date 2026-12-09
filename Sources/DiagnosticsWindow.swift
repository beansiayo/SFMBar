import Cocoa
import Foundation

// MARK: - Connection Row Model

struct LiveConnectionRow {
    let id: String
    let target: String
    let hostOnly: String
    let network: String
    let rule: String
    let outbound: String
    let isProxy: Bool
    let upload: Int64
    let download: Int64
    let startEpoch: TimeInterval

    var totalBytes: Int64 { upload + download }

    var trafficText: String {
        "↑\(Self.shortBytes(upload)) ↓\(Self.shortBytes(download))"
    }

    static func shortBytes(_ b: Int64) -> String {
        if b >= 1024 * 1024 * 1024 {
            return String(format: "%.1fG", Double(b) / 1073741824.0)
        } else if b >= 1024 * 1024 {
            return String(format: "%.1fM", Double(b) / 1048576.0)
        } else if b >= 1024 {
            return String(format: "%.0fK", Double(b) / 1024.0)
        } else {
            return "\(b)B"
        }
    }
}

// MARK: - Connections & Kernel Logs Diagnostics Window

final class DiagnosticsWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let fetchConnections: (@escaping ([LiveConnectionRow]) -> Void) -> Void
    private let closeConnection: (String, @escaping () -> Void) -> Void
    private let closeAllConnections: (@escaping () -> Void) -> Void

    private var tabSegment: NSSegmentedControl!
    private var summaryLabel: NSTextField!

    // Connections pane
    private var connContainer: NSView!
    private var searchField: NSSearchField!
    private var proxyOnlyCheck: NSButton!
    private var tableView: NSTableView!

    // Logs pane
    private var logContainer: NSView!
    private var logTextView: NSTextView!

    // Domain diagnostics pane
    private var probeContainer: NSView!
    private var probeDomainField: NSTextField!
    private var probeRunBtn: NSButton!
    private var probeExitBtn: NSButton!
    private var probeSpinner: NSProgressIndicator!
    private var probeResultView: NSTextView!
    private var isProbing = false

    private var allRows: [LiveConnectionRow] = []
    private var filteredRows: [LiveConnectionRow] = []
    private var refreshTimer: Timer?
    private var isFetching = false

    init(
        fetchConnections: @escaping (@escaping ([LiveConnectionRow]) -> Void) -> Void,
        closeConnection: @escaping (String, @escaping () -> Void) -> Void,
        closeAllConnections: @escaping (@escaping () -> Void) -> Void
    ) {
        self.fetchConnections = fetchConnections
        self.closeConnection = closeConnection
        self.closeAllConnections = closeAllConnections

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "连接与日志"
        window.minSize = NSSize(width: 580, height: 340)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        buildUI()
        updateActiveTab()
    }

    required init?(coder: NSCoder) { fatalError() }

    func showAndRefresh(tab: Int? = nil) {
        if let tab = tab, tab >= 0, tab < tabSegment.segmentCount {
            tabSegment.selectedSegment = tab
            updateActiveTab()
        } else {
            triggerRefreshNow()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startRefreshTimer()
    }

    func windowWillClose(_ notification: Notification) {
        stopRefreshTimer()
    }

    private func startRefreshTimer() {
        stopRefreshTimer()
        let t = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.triggerRefreshNow()
        }
        t.tolerance = 0.25
        refreshTimer = t
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        // Top bar
        tabSegment = NSSegmentedControl(labels: ["实时连接", "内核日志", "链路诊断"], trackingMode: .selectOne, target: self, action: #selector(tabChanged(_:)))
        tabSegment.selectedSegment = 0
        tabSegment.translatesAutoresizingMaskIntoConstraints = false

        summaryLabel = NSTextField(labelWithString: "")
        summaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.alignment = .right
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(tabSegment)
        topBar.addSubview(summaryLabel)
        NSLayoutConstraint.activate([
            topBar.heightAnchor.constraint(equalToConstant: 28),
            tabSegment.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            tabSegment.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            summaryLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            summaryLabel.leadingAnchor.constraint(greaterThanOrEqualTo: tabSegment.trailingAnchor, constant: 12)
        ])

        // --- Connections Pane ---
        connContainer = NSView()
        connContainer.translatesAutoresizingMaskIntoConstraints = false

        searchField = NSSearchField()
        searchField.placeholderString = "搜索域名、IP、规则或出口"
        searchField.font = NSFont.systemFont(ofSize: 12)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        proxyOnlyCheck = NSButton(checkboxWithTitle: "仅看代理", target: self, action: #selector(filterChanged(_:)))
        proxyOnlyCheck.font = NSFont.systemFont(ofSize: 12)
        proxyOnlyCheck.translatesAutoresizingMaskIntoConstraints = false

        let closeAllBtn = NSButton(title: "断开全部", target: self, action: #selector(closeAllClicked(_:)))
        closeAllBtn.bezelStyle = .rounded
        closeAllBtn.controlSize = .small
        closeAllBtn.translatesAutoresizingMaskIntoConstraints = false

        let filterBar = NSView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        for v in [searchField!, proxyOnlyCheck!, closeAllBtn] { filterBar.addSubview(v) }
        NSLayoutConstraint.activate([
            filterBar.heightAnchor.constraint(equalToConstant: 26),
            searchField.leadingAnchor.constraint(equalTo: filterBar.leadingAnchor),
            searchField.centerYAnchor.constraint(equalTo: filterBar.centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 240),
            proxyOnlyCheck.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 12),
            proxyOnlyCheck.centerYAnchor.constraint(equalTo: filterBar.centerYAnchor),
            closeAllBtn.trailingAnchor.constraint(equalTo: filterBar.trailingAnchor),
            closeAllBtn.centerYAnchor.constraint(equalTo: filterBar.centerYAnchor)
        ])

        tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 22
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        let cols: [(String, String, CGFloat, CGFloat)] = [
            ("target", "目标", 225, 140),
            ("network", "协议", 46, 40),
            ("rule", "命中规则", 155, 90),
            ("outbound", "出口", 140, 80),
            ("traffic", "流量", 112, 96)
        ]
        for (id, title, width, minW) in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minW
            if id == "traffic" {
                col.headerCell.alignment = .right
            }
            tableView.addTableColumn(col)
        }

        let rowMenu = NSMenu()
        rowMenu.addItem(withTitle: "复制目标地址", action: #selector(copyRowTarget(_:)), keyEquivalent: "").target = self
        rowMenu.addItem(withTitle: "断开此连接", action: #selector(closeRowConnection(_:)), keyEquivalent: "").target = self
        tableView.menu = rowMenu

        let tableScroll = NSScrollView()
        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        connContainer.addSubview(filterBar)
        connContainer.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            filterBar.topAnchor.constraint(equalTo: connContainer.topAnchor),
            filterBar.leadingAnchor.constraint(equalTo: connContainer.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: connContainer.trailingAnchor),
            tableScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 8),
            tableScroll.leadingAnchor.constraint(equalTo: connContainer.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: connContainer.trailingAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: connContainer.bottomAnchor)
        ])

        // --- Logs Pane ---
        logContainer = NSView()
        logContainer.translatesAutoresizingMaskIntoConstraints = false

        let refreshLogBtn = NSButton(title: "刷新", target: self, action: #selector(refreshLogClicked(_:)))
        refreshLogBtn.bezelStyle = .rounded
        refreshLogBtn.controlSize = .small

        let clearLogBtn = NSButton(title: "清空显示", target: self, action: #selector(clearLogClicked(_:)))
        clearLogBtn.bezelStyle = .rounded
        clearLogBtn.controlSize = .small

        let revealLogBtn = NSButton(title: "在 Finder 中显示", target: self, action: #selector(revealLogClicked(_:)))
        revealLogBtn.bezelStyle = .rounded
        revealLogBtn.controlSize = .small

        let logTools = NSStackView(views: [refreshLogBtn, clearLogBtn, revealLogBtn])
        logTools.orientation = .horizontal
        logTools.alignment = .centerY
        logTools.spacing = 8
        logTools.translatesAutoresizingMaskIntoConstraints = false

        let logScroll = NSScrollView()
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .bezelBorder
        logScroll.translatesAutoresizingMaskIntoConstraints = false

        logTextView = NSTextView()
        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.isRichText = false
        logTextView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        logTextView.textColor = .labelColor
        logTextView.backgroundColor = .textBackgroundColor
        logTextView.autoresizingMask = [.width]
        logScroll.documentView = logTextView

        logContainer.addSubview(logTools)
        logContainer.addSubview(logScroll)
        NSLayoutConstraint.activate([
            logTools.topAnchor.constraint(equalTo: logContainer.topAnchor),
            logTools.leadingAnchor.constraint(equalTo: logContainer.leadingAnchor),
            logScroll.topAnchor.constraint(equalTo: logTools.bottomAnchor, constant: 8),
            logScroll.leadingAnchor.constraint(equalTo: logContainer.leadingAnchor),
            logScroll.trailingAnchor.constraint(equalTo: logContainer.trailingAnchor),
            logScroll.bottomAnchor.constraint(equalTo: logContainer.bottomAnchor)
        ])

        // --- Domain Diagnostics Pane ---
        probeContainer = NSView()
        probeContainer.translatesAutoresizingMaskIntoConstraints = false

        probeDomainField = NSTextField()
        probeDomainField.placeholderString = "输入域名，例如 api.anthropic.com"
        probeDomainField.stringValue = "api.anthropic.com"
        probeDomainField.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        probeDomainField.target = self
        probeDomainField.action = #selector(runProbeClicked(_:))
        probeDomainField.translatesAutoresizingMaskIntoConstraints = false

        probeSpinner = NSProgressIndicator()
        probeSpinner.style = .spinning
        probeSpinner.controlSize = .small
        probeSpinner.isDisplayedWhenStopped = false
        probeSpinner.translatesAutoresizingMaskIntoConstraints = false

        probeRunBtn = NSButton(title: "开始诊断", target: self, action: #selector(runProbeClicked(_:)))
        probeRunBtn.bezelStyle = .rounded
        probeRunBtn.keyEquivalent = "\r"
        probeRunBtn.translatesAutoresizingMaskIntoConstraints = false

        probeExitBtn = NSButton(title: "出口体检", target: self, action: #selector(runExitAuditClicked(_:)))
        probeExitBtn.bezelStyle = .rounded
        probeExitBtn.translatesAutoresizingMaskIntoConstraints = false

        let probeBar = NSView()
        probeBar.translatesAutoresizingMaskIntoConstraints = false
        for v in [probeDomainField!, probeSpinner!, probeRunBtn!, probeExitBtn!] { probeBar.addSubview(v) }
        NSLayoutConstraint.activate([
            probeBar.heightAnchor.constraint(equalToConstant: 26),
            probeDomainField.leadingAnchor.constraint(equalTo: probeBar.leadingAnchor),
            probeDomainField.centerYAnchor.constraint(equalTo: probeBar.centerYAnchor),
            probeSpinner.leadingAnchor.constraint(equalTo: probeDomainField.trailingAnchor, constant: 8),
            probeSpinner.centerYAnchor.constraint(equalTo: probeBar.centerYAnchor),
            probeSpinner.widthAnchor.constraint(equalToConstant: 14),
            probeSpinner.heightAnchor.constraint(equalToConstant: 14),
            probeRunBtn.leadingAnchor.constraint(equalTo: probeSpinner.trailingAnchor, constant: 8),
            probeRunBtn.centerYAnchor.constraint(equalTo: probeBar.centerYAnchor),
            probeExitBtn.leadingAnchor.constraint(equalTo: probeRunBtn.trailingAnchor, constant: 6),
            probeExitBtn.trailingAnchor.constraint(equalTo: probeBar.trailingAnchor),
            probeExitBtn.centerYAnchor.constraint(equalTo: probeBar.centerYAnchor)
        ])

        let presets = ["api.anthropic.com", "api.openai.com", "github.com", "x.com", "www.google.com"]
        var presetButtons: [NSView] = []
        for host in presets {
            let b = NSButton(title: host, target: self, action: #selector(presetDomainClicked(_:)))
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            presetButtons.append(b)
        }
        let presetStack = NSStackView(views: presetButtons)
        presetStack.orientation = .horizontal
        presetStack.alignment = .centerY
        presetStack.spacing = 6
        presetStack.translatesAutoresizingMaskIntoConstraints = false

        let probeScroll = NSScrollView()
        probeScroll.hasVerticalScroller = true
        probeScroll.borderType = .bezelBorder
        probeScroll.translatesAutoresizingMaskIntoConstraints = false

        probeResultView = NSTextView()
        probeResultView.isEditable = false
        probeResultView.isSelectable = true
        probeResultView.isRichText = true
        probeResultView.backgroundColor = .textBackgroundColor
        probeResultView.textContainerInset = NSSize(width: 10, height: 10)
        probeResultView.autoresizingMask = [.width]
        probeScroll.documentView = probeResultView
        setInitialProbeHint()

        probeContainer.addSubview(probeBar)
        probeContainer.addSubview(presetStack)
        probeContainer.addSubview(probeScroll)
        NSLayoutConstraint.activate([
            probeBar.topAnchor.constraint(equalTo: probeContainer.topAnchor),
            probeBar.leadingAnchor.constraint(equalTo: probeContainer.leadingAnchor),
            probeBar.trailingAnchor.constraint(equalTo: probeContainer.trailingAnchor),

            presetStack.topAnchor.constraint(equalTo: probeBar.bottomAnchor, constant: 8),
            presetStack.leadingAnchor.constraint(equalTo: probeContainer.leadingAnchor),

            probeScroll.topAnchor.constraint(equalTo: presetStack.bottomAnchor, constant: 10),
            probeScroll.leadingAnchor.constraint(equalTo: probeContainer.leadingAnchor),
            probeScroll.trailingAnchor.constraint(equalTo: probeContainer.trailingAnchor),
            probeScroll.bottomAnchor.constraint(equalTo: probeContainer.bottomAnchor)
        ])

        contentView.addSubview(topBar)
        contentView.addSubview(connContainer)
        contentView.addSubview(logContainer)
        contentView.addSubview(probeContainer)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            connContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            connContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            connContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            connContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),

            logContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            logContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            logContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            logContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),

            probeContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            probeContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            probeContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            probeContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func updateActiveTab() {
        let seg = tabSegment.selectedSegment
        connContainer.isHidden = (seg != 0)
        logContainer.isHidden = (seg != 1)
        probeContainer.isHidden = (seg != 2)
        if seg == 2 {
            summaryLabel.stringValue = "按需检测 · 平时零后台占用"
        } else {
            triggerRefreshNow()
        }
    }

    private func triggerRefreshNow() {
        let seg = tabSegment.selectedSegment
        if seg == 0 {
            refreshConnections()
        } else if seg == 1 {
            refreshLogs()
        }
    }

    private func refreshConnections() {
        guard !isFetching else { return }
        isFetching = true
        fetchConnections { [weak self] rows in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isFetching = false
                self.allRows = rows
                self.applyFilterAndReload()
            }
        }
    }

    private func applyFilterAndReload() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let proxyOnly = (proxyOnlyCheck.state == .on)

        filteredRows = allRows.filter { row in
            if proxyOnly && !row.isProxy { return false }
            if query.isEmpty { return true }
            return row.target.lowercased().contains(query)
                || row.rule.lowercased().contains(query)
                || row.outbound.lowercased().contains(query)
                || row.network.lowercased().contains(query)
        }

        let proxyCount = allRows.filter { $0.isProxy }.count
        summaryLabel.stringValue = "共 \(allRows.count) 条 · 代理 \(proxyCount) 条"
        tableView.reloadData()
    }

    private func refreshLogs() {
        let path = SingBoxBackend.shared.logFilePath
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let text: String
            if let raw = try? String(contentsOfFile: path, encoding: .utf8) {
                let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
                let tail = lines.suffix(300).joined(separator: "\n")
                text = tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "当前暂无告警或错误日志"
                    : tail
            } else {
                text = "暂无内核日志文件"
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.summaryLabel.stringValue = "sing-box.log"
                if self.logTextView.string != text {
                    self.logTextView.string = text
                    self.logTextView.scrollToEndOfDocument(nil)
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        updateActiveTab()
    }

    @objc private func filterChanged(_ sender: Any) {
        applyFilterAndReload()
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilterAndReload()
    }

    @objc private func closeAllClicked(_ sender: NSButton) {
        closeAllConnections { [weak self] in
            DispatchQueue.main.async { self?.refreshConnections() }
        }
    }

    @objc private func copyRowTarget(_ sender: Any) {
        let rowIdx = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard rowIdx >= 0 && rowIdx < filteredRows.count else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(filteredRows[rowIdx].hostOnly, forType: .string)
    }

    @objc private func closeRowConnection(_ sender: Any) {
        let rowIdx = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard rowIdx >= 0 && rowIdx < filteredRows.count else { return }
        let id = filteredRows[rowIdx].id
        closeConnection(id) { [weak self] in
            DispatchQueue.main.async { self?.refreshConnections() }
        }
    }

    @objc private func refreshLogClicked(_ sender: NSButton) {
        refreshLogs()
    }

    @objc private func clearLogClicked(_ sender: NSButton) {
        logTextView.string = "当前暂无告警或错误日志"
    }

    @objc private func revealLogClicked(_ sender: NSButton) {
        let url = URL(fileURLWithPath: SingBoxBackend.shared.logFilePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - On-Demand Domain Diagnostics

    private func setInitialProbeHint() {
        let str = NSMutableAttributedString(
            string: "输入任意域名点「开始诊断」，或点「出口体检」查看当前出口 IP 与 AI 平台放行状态：\n\n  1. macOS 系统 DNS 解析与 FakeIP 命中状态\n  2. 当前代理模式、出口节点与 AI 链式落地状态\n  3. 出口节点实时延迟与 TUN / 本地端口 HTTPS 握手耗时\n  4. 出口体检：真实出口 IP、国家地区、ASN 归属与 Claude / OpenAI / Gemini 放行检测",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        probeResultView.textStorage?.setAttributedString(str)
    }

    @objc private func presetDomainClicked(_ sender: NSButton) {
        probeDomainField.stringValue = sender.title
        runProbeClicked(sender)
    }

    @objc private func runExitAuditClicked(_ sender: Any) {
        guard !isProbing else { return }
        isProbing = true
        probeRunBtn.isEnabled = false
        probeExitBtn.isEnabled = false
        probeSpinner.startAnimation(nil)
        summaryLabel.stringValue = "正在进行出口体检…"

        let running = NSAttributedString(
            string: "正在检测当前出口 IP、归属地及 AI 平台放行状态…\n",
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        )
        probeResultView.textStorage?.setAttributedString(running)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = Self.executeExitAudit()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isProbing = false
                self.probeRunBtn.isEnabled = true
                self.probeExitBtn.isEnabled = true
                self.probeSpinner.stopAnimation(nil)
                self.summaryLabel.stringValue = "出口体检完成"
                self.probeResultView.textStorage?.setAttributedString(report)
            }
        }
    }

    @objc private func runProbeClicked(_ sender: Any) {
        guard !isProbing else { return }
        let raw = probeDomainField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = Self.normalizeHostInput(raw)
        guard !host.isEmpty else { return }
        probeDomainField.stringValue = host

        isProbing = true
        probeRunBtn.isEnabled = false
        probeExitBtn.isEnabled = false
        probeSpinner.startAnimation(nil)
        summaryLabel.stringValue = "正在诊断 \(host)…"

        let running = NSAttributedString(
            string: "正在执行链路诊断：\(host)…\n",
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        )
        probeResultView.textStorage?.setAttributedString(running)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = Self.executeDomainDiagnostics(host: host)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isProbing = false
                self.probeRunBtn.isEnabled = true
                self.probeExitBtn.isEnabled = true
                self.probeSpinner.stopAnimation(nil)
                self.summaryLabel.stringValue = "诊断完成 · \(host)"
                self.probeResultView.textStorage?.setAttributedString(report)
            }
        }
    }

    private static func normalizeHostInput(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: s), let h = url.host, !h.isEmpty {
            s = h
        } else if let url = URL(string: "https://" + s), let h = url.host, !h.isEmpty {
            s = h
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    private static func resolveSystemHostIPs(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let p = cur {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(p.pointee.ai_addr, p.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buf)
                if !out.contains(ip) { out.append(ip) }
            }
            cur = p.pointee.ai_next
        }
        return out
    }

    private struct CurlProbeResult {
        let httpCode: Int
        let connectMs: Int
        let tlsMs: Int
        let totalMs: Int
        let remoteIP: String
        let errorMsg: String
        var isSuccess: Bool { httpCode > 0 && errorMsg.isEmpty }
    }

    private static func runCurlProbe(host: String, proxyPort: Int?) -> CurlProbeResult {
        var args = [
            "-sS", "-I", "-o", "/dev/null",
            "--max-time", "6",
            "-w", "%{http_code}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{remote_ip}|%{errormsg}"
        ]
        if let port = proxyPort {
            args.append(contentsOf: ["-x", "http://127.0.0.1:\(port)"])
        }
        args.append("https://\(host)")
        let res = SingBoxBackend.shared.runProcess("/usr/bin/curl", args: args)
        let parts = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let code = parts.count > 0 ? (Int(parts[0]) ?? 0) : 0
        let conn = parts.count > 1 ? Int((Double(parts[1]) ?? 0) * 1000) : 0
        let tls = parts.count > 2 ? Int((Double(parts[2]) ?? 0) * 1000) : 0
        let ttfb = parts.count > 3 ? Int((Double(parts[3]) ?? 0) * 1000) : 0
        let ip = parts.count > 4 ? parts[4] : ""
        var err = parts.count > 5 ? parts[5].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if err.isEmpty && code == 0 {
            err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return CurlProbeResult(httpCode: code, connectMs: conn, tlsMs: tls, totalMs: ttfb, remoteIP: ip, errorMsg: err)
    }

    private static func fetchLocalJSON(_ path: String, timeout: TimeInterval = 2.0) -> [String: Any]? {
        guard let url = URL(string: "http://127.0.0.1:9090\(path)") else { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 1.0
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let sem = DispatchSemaphore(value: 0)
        var out: [String: Any]?
        session.dataTask(with: url) { data, _, _ in
            if let d = data, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                out = obj
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return out
    }

    private static func executeDomainDiagnostics(host: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let bodyFont = NSFont.monospacedSystemFont(ofSize: 11.8, weight: .regular)

        func addHeader(_ text: String) {
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            out.append(NSAttributedString(string: "\(text)\n", attributes: [.font: titleFont, .foregroundColor: NSColor.labelColor]))
        }
        func addLine(_ text: String, color: NSColor = .secondaryLabelColor) {
            out.append(NSAttributedString(string: "  \(text)\n", attributes: [.font: bodyFont, .foregroundColor: color]))
        }

        // 1. System DNS
        addHeader("1. 系统 DNS 解析")
        let ips = resolveSystemHostIPs(host)
        let isFakeIP = ips.contains { $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") || $0.hasPrefix("fc00:") }
        if ips.isEmpty {
            addLine("解析失败：系统未返回任何 IP 地址", color: .systemRed)
        } else {
            let tag = isFakeIP ? "命中 FakeIP，由 sing-box 接管" : "返回真实 IP"
            addLine("解析结果：\(ips.joined(separator: ", ")) · \(tag)", color: isFakeIP ? .systemGreen : .labelColor)
        }
        let dnsOut = SingBoxBackend.shared.runProcess("/usr/sbin/scutil", args: ["--dns"]).stdout
        if let firstNS = dnsOut.split(separator: "\n").first(where: { $0.contains("nameserver[0]") }) {
            let ns = firstNS.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let isTunDNS = ns.hasPrefix("172.19.") || ns.hasPrefix("172.18.") || ns == "127.0.0.1"
            addLine("主解析器：\(ns) · \(isTunDNS ? "TUN DNS 接管正常" : "物理网卡默认 DNS")", color: isTunDNS ? .systemGreen : .systemOrange)
        }

        // 2. Kernel & Active Nodes
        addHeader("2. 代理内核与当前出口")
        let cfg = fetchLocalJSON("/configs", timeout: 1.0)
        let proxiesRoot = fetchLocalJSON("/proxies", timeout: 1.5)?["proxies"] as? [String: [String: Any]] ?? [:]
        let kernelAlive = (cfg != nil)
        var primaryNode = ""
        var aiNode = ""
        if kernelAlive {
            let mode = cfg?["mode"] as? String ?? "未知"
            addLine("内核状态：运行中 · 模式「\(mode)」", color: .systemGreen)
            for (k, v) in proxiesRoot where (v["type"] as? String) == "Selector" {
                let now = v["now"] as? String ?? ""
                if k.contains("节点选择") { primaryNode = now }
                if k.uppercased().contains("AI") { aiNode = now }
            }
            if !primaryNode.isEmpty {
                addLine("主代理出口：\(primaryNode)", color: .labelColor)
            }
            if !aiNode.isEmpty {
                let landing = AppSettings.shared.landingProxy
                let chainSuffix = (aiNode == SingBoxBackend.aiLandingTag && landing.enabled)
                    ? " · 链式经 \(primaryNode) → \(landing.server):\(landing.port)"
                    : ""
                addLine("AI 专用出口：\(aiNode)\(chainSuffix)", color: .controlAccentColor)
            }
        } else {
            addLine("内核状态：未启动，当前走系统直连", color: .systemOrange)
        }

        // 3. Node Delay Probe
        if kernelAlive {
            addHeader("3. 出口节点延迟探测")
            let isAIHost = ["anthropic", "claude", "openai", "chatgpt", "gemini", "googleapis", "cursor", "copilot"].contains { host.lowercased().contains($0) }
            let targetNode = (isAIHost && !aiNode.isEmpty) ? aiNode : primaryNode
            if !targetNode.isEmpty && targetNode != "DIRECT" && targetNode != "REJECT" {
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "/")
                let enc = targetNode.addingPercentEncoding(withAllowedCharacters: allowed) ?? targetNode
                let probe = AppSettings.shared.speedTestURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204"
                if let dObj = fetchLocalJSON("/proxies/\(enc)/delay?url=\(probe)&timeout=3500", timeout: 4.5),
                   let delay = dObj["delay"] as? Int, delay > 0 {
                    let c: NSColor = delay < 200 ? .systemGreen : (delay < 450 ? .systemOrange : .systemRed)
                    addLine("\(targetNode)：\(delay) ms", color: c)
                } else {
                    addLine("\(targetNode)：探测超时或节点无响应", color: .systemRed)
                }
            } else {
                addLine("当前出口为直连或未选择节点，跳过节点延迟探测")
            }
        }

        // 4. End-to-End HTTPS
        addHeader("4. HTTPS 端到端连通性")
        let tunRes = runCurlProbe(host: host, proxyPort: nil)
        if tunRes.isSuccess {
            addLine("TUN 透明链路：HTTP \(tunRes.httpCode) · TLS \(tunRes.tlsMs)ms · 首字节 \(tunRes.totalMs)ms · IP \(tunRes.remoteIP)", color: .systemGreen)
        } else {
            addLine("TUN 透明链路：失败 · \(tunRes.errorMsg) · IP \(tunRes.remoteIP)", color: .systemRed)
        }

        var mixedRes: CurlProbeResult?
        if kernelAlive {
            let port = SingBoxBackend.shared.activeMixedProxyPort()
            let m = runCurlProbe(host: host, proxyPort: port)
            mixedRes = m
            if m.isSuccess {
                addLine("本地端口 \(port)：HTTP \(m.httpCode) · TLS \(m.tlsMs)ms · 首字节 \(m.totalMs)ms", color: .systemGreen)
            } else {
                addLine("本地端口 \(port)：失败 · \(m.errorMsg)", color: .systemRed)
            }
        }

        // 5. Verdict
        addHeader("5. 诊断结论")
        if tunRes.isSuccess {
            addLine("链路健康，\(host) 可正常访问（首字节 \(tunRes.totalMs) ms）", color: .systemGreen)
        } else if let m = mixedRes, m.isSuccess {
            addLine("代理节点本身正常，但 TUN 透明链路异常（大概率是系统 DNS 未命中 FakeIP），建议在「设置 → 原生内核服务」点击「重装」恢复 DNS 接管。", color: .systemOrange)
        } else if kernelAlive {
            addLine("TUN 与本地代理均连接失败，通常是当前出口节点抖动、重置或被目标站风控，建议右键「节点选择 → 选最快节点」切换出口。", color: .systemRed)
        } else {
            addLine("代理内核未开启且直连失败，点击菜单栏图标开启代理后重试。", color: .systemOrange)
        }

        return out
    }

    private static func curlFetchBody(_ url: String, proxyPort: Int?) -> (code: Int, ms: Int, body: String, err: String) {
        var args = ["-sS", "--max-time", "6", "-w", "\n__SFMBAR_META__%{http_code}|%{time_starttransfer}"]
        if let p = proxyPort {
            args.append(contentsOf: ["-x", "http://127.0.0.1:\(p)"])
        }
        args.append(url)
        let res = SingBoxBackend.shared.runProcess("/usr/bin/curl", args: args)
        let marker = "\n__SFMBAR_META__"
        if let range = res.stdout.range(of: marker, options: .backwards) {
            let body = String(res.stdout[..<range.lowerBound])
            let meta = String(res.stdout[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = meta.split(separator: "|").map(String.init)
            let code = parts.count > 0 ? (Int(parts[0]) ?? 0) : 0
            let ms = parts.count > 1 ? Int((Double(parts[1]) ?? 0) * 1000) : 0
            return (code, ms, body, res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (0, 0, res.stdout, res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func executeExitAudit() -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let bodyFont = NSFont.monospacedSystemFont(ofSize: 11.8, weight: .regular)

        func addHeader(_ text: String) {
            if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
            out.append(NSAttributedString(string: "\(text)\n", attributes: [.font: titleFont, .foregroundColor: NSColor.labelColor]))
        }
        func addLine(_ text: String, color: NSColor = .secondaryLabelColor) {
            out.append(NSAttributedString(string: "  \(text)\n", attributes: [.font: bodyFont, .foregroundColor: color]))
        }

        // 1. Active proxy info
        addHeader("1. 当前代理出口")
        let cfg = fetchLocalJSON("/configs", timeout: 1.0)
        let kernelAlive = (cfg != nil)
        let proxiesRoot = fetchLocalJSON("/proxies", timeout: 1.5)?["proxies"] as? [String: [String: Any]] ?? [:]
        var primaryNode = ""
        var aiNode = ""
        if kernelAlive {
            let mode = cfg?["mode"] as? String ?? "未知"
            addLine("运行状态：已开启 · 模式「\(mode)」", color: .systemGreen)
            for (k, v) in proxiesRoot where (v["type"] as? String) == "Selector" {
                let now = v["now"] as? String ?? ""
                if k.contains("节点选择") { primaryNode = now }
                if k.uppercased().contains("AI") { aiNode = now }
            }
            if !primaryNode.isEmpty { addLine("主代理节点：\(primaryNode)", color: .labelColor) }
            if !aiNode.isEmpty {
                let landing = AppSettings.shared.landingProxy
                let suffix = (aiNode == SingBoxBackend.aiLandingTag && landing.enabled)
                    ? " · 链式落地 \(landing.server):\(landing.port)"
                    : ""
                addLine("AI 分组节点：\(aiNode)\(suffix)", color: .controlAccentColor)
            }
        } else {
            addLine("运行状态：代理未开启，以下检测基于当前本机网络", color: .systemOrange)
        }

        // 2. Real Exit IP & Geo / ASN
        addHeader("2. 真实出口 IP 与归属")
        let proxyPort = kernelAlive ? SingBoxBackend.shared.activeMixedProxyPort() : nil
        var ipFound = false
        for endpoint in ["https://ipwho.is/", "https://ipinfo.io/json"] {
            let r = curlFetchBody(endpoint, proxyPort: proxyPort)
            if r.code == 200,
               let data = r.body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ip = obj["ip"] as? String, !ip.isEmpty {
                ipFound = true
                let country = (obj["country"] as? String) ?? ""
                let code = (obj["country_code"] as? String) ?? ""
                let city = (obj["city"] as? String) ?? ""
                let conn = obj["connection"] as? [String: Any]
                let org = (conn?["isp"] as? String) ?? (conn?["org"] as? String) ?? (obj["org"] as? String) ?? ""
                let asn = (conn?["asn"] as? Int).map { "AS\($0)" } ?? ""

                addLine("出口 IP：\(ip) · 耗时 \(r.ms)ms", color: .labelColor)
                let locParts = [country, city, code].filter { !$0.isEmpty }
                if !locParts.isEmpty {
                    let isHK = (code.uppercased() == "HK" || country.contains("Hong Kong"))
                    let locWarn = isHK ? " · 香港地区通常不支持 Claude / OpenAI / Gemini" : ""
                    addLine("归属地区：\(locParts.joined(separator: " / "))\(locWarn)", color: isHK ? .systemOrange : .systemGreen)
                }
                if !org.isEmpty || !asn.isEmpty {
                    let ispText = [asn, org].filter { !$0.isEmpty }.joined(separator: " ")
                    let lower = ispText.lowercased()
                    let isDatacenter = ["amazon", "aws", "google", "cloud", "digitalocean", "vultr", "linode", "hetzner", "ovh", "alibaba", "tencent", "oracle", "azure"].contains { lower.contains($0) }
                    let attrTag = isDatacenter ? "机房 IP" : "非主流云商 IP"
                    addLine("网络归属：\(ispText) · \(attrTag)", color: .secondaryLabelColor)
                }
                break
            }
        }
        if !ipFound {
            addLine("未能获取出口 IP，请检查网络连通性", color: .systemRed)
        }

        // 3. AI Platform & Dev API Reachability (via TUN so AI group routing actually applies!)
        addHeader("3. AI 平台与开发接口放行检测")
        let probes: [(String, String, (Int, String) -> (String, NSColor))] = [
            ("Claude API", "https://api.anthropic.com/v1/messages", { code, body in
                let lower = body.lowercased()
                if code == 401 || code == 400 || code == 405 {
                    return ("放行正常 · HTTP \(code)", .systemGreen)
                } else if code == 403 && (lower.contains("cloudflare") || lower.contains("country") || lower.contains("region") || lower.contains("not available")) {
                    return ("地区或 IP 受限 · HTTP 403", .systemRed)
                } else if code > 0 {
                    return ("可达 · HTTP \(code)", .systemOrange)
                }
                return ("连接失败或超时", .systemRed)
            }),
            ("OpenAI API", "https://api.openai.com/v1/models", { code, body in
                let lower = body.lowercased()
                if code == 401 || code == 200 {
                    return ("放行正常 · HTTP \(code)", .systemGreen)
                } else if code == 403 || lower.contains("unsupported_country") {
                    return ("地区或 IP 受限 · HTTP \(code)", .systemRed)
                } else if code > 0 {
                    return ("可达 · HTTP \(code)", .systemOrange)
                }
                return ("连接失败或超时", .systemRed)
            }),
            ("Gemini API", "https://generativelanguage.googleapis.com/v1beta/models", { code, body in
                let lower = body.lowercased()
                if lower.contains("location is not supported") {
                    return ("地区不支持 · HTTP \(code)", .systemRed)
                } else if code == 403 || code == 400 || code == 200 {
                    return ("放行正常 · HTTP \(code)", .systemGreen)
                } else if code > 0 {
                    return ("可达 · HTTP \(code)", .systemOrange)
                }
                return ("连接失败或超时", .systemRed)
            }),
            ("GitHub API", "https://api.github.com/zen", { code, _ in
                if code == 200 || code == 403 {
                    return ("放行正常 · HTTP \(code)", .systemGreen)
                } else if code > 0 {
                    return ("可达 · HTTP \(code)", .systemOrange)
                }
                return ("连接失败或超时", .systemRed)
            })
        ]

        let group = DispatchGroup()
        var results = Array<(String, String, NSColor, Int)>(repeating: ("", "", .secondaryLabelColor, 0), count: probes.count)
        let lock = NSLock()

        for (idx, item) in probes.enumerated() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let r = curlFetchBody(item.1, proxyPort: nil)
                let (verdict, color) = item.2(r.code, r.body)
                lock.lock()
                results[idx] = (item.0, verdict, color, r.ms)
                lock.unlock()
                group.leave()
            }
        }
        group.wait()

        for (name, verdict, color, ms) in results {
            let latency = ms > 0 ? " · \(ms)ms" : ""
            addLine("\(name.padding(toLength: 11, withPad: " ", startingAt: 0)) \(verdict)\(latency)", color: color)
        }

        return out
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < filteredRows.count, let colId = tableColumn?.identifier.rawValue else { return nil }
        let item = filteredRows[row]
        let cellId = NSUserInterfaceItemIdentifier("cell_\(colId)")

        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: cellId, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = cellId
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }

        guard let tf = cell.textField else { return cell }
        tf.font = (colId == "traffic")
            ? NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12)
        tf.alignment = (colId == "traffic") ? .right : .left

        switch colId {
        case "target":
            tf.stringValue = item.target
            tf.textColor = .labelColor
        case "network":
            tf.stringValue = item.network.uppercased()
            tf.textColor = .secondaryLabelColor
        case "rule":
            tf.stringValue = item.rule
            tf.textColor = .secondaryLabelColor
        case "outbound":
            tf.stringValue = item.outbound
            if item.outbound == "DIRECT" {
                tf.textColor = .systemGreen
            } else if item.outbound == "REJECT" || item.outbound.contains("拦截") {
                tf.textColor = .systemRed
            } else {
                tf.textColor = .controlAccentColor
            }
        case "traffic":
            tf.stringValue = item.trafficText
            tf.textColor = .secondaryLabelColor
        default:
            break
        }
        return cell
    }
}
