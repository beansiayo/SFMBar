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
        tabSegment = NSSegmentedControl(labels: ["实时连接", "内核日志"], trackingMode: .selectOne, target: self, action: #selector(tabChanged(_:)))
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

        contentView.addSubview(topBar)
        contentView.addSubview(connContainer)
        contentView.addSubview(logContainer)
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
            logContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }

    private func updateActiveTab() {
        let isConn = (tabSegment.selectedSegment == 0)
        connContainer.isHidden = !isConn
        logContainer.isHidden = isConn
        triggerRefreshNow()
    }

    private func triggerRefreshNow() {
        if tabSegment.selectedSegment == 0 {
            refreshConnections()
        } else {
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
