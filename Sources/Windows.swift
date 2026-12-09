import Cocoa
import Foundation
import UniformTypeIdentifiers

// MARK: - Shared Card Helper

final class SettingsCardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}

private func makeStyledCard(wrapping inner: NSView) -> NSView {
    let card = SettingsCardView()
    card.translatesAutoresizingMaskIntoConstraints = false
    inner.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(inner)
    NSLayoutConstraint.activate([
        inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
        inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
        inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14)
    ])
    return card
}

private func makeStyledSectionTitle(_ text: String) -> NSTextField {
    let lbl = NSTextField(labelWithString: text)
    lbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    lbl.textColor = .secondaryLabelColor
    lbl.translatesAutoresizingMaskIntoConstraints = false
    return lbl
}

private func makeStyledRow(title: String, control: NSView) -> NSView {
    let container = NSView()
    container.translatesAutoresizingMaskIntoConstraints = false

    let lbl = NSTextField(labelWithString: title)
    lbl.font = NSFont.systemFont(ofSize: 13)
    lbl.textColor = .labelColor
    lbl.translatesAutoresizingMaskIntoConstraints = false

    control.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(lbl)
    container.addSubview(control)

    NSLayoutConstraint.activate([
        container.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
        lbl.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        lbl.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        control.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        control.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        lbl.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -12)
    ])
    return container
}

private func makeStyledDivider() -> NSView {
    let sep = NSBox()
    sep.boxType = .separator
    sep.translatesAutoresizingMaskIntoConstraints = false
    sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return sep
}

private func makeStyledVerticalList(_ views: [NSView]) -> NSView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    for v in views {
        v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
}

// MARK: - Native Settings Window

final class SettingsWindowController: NSWindowController {
    private let onSettingsChanged: () -> Void
    private let onPreviewDemo: () -> Void
    private let isLoginItemEnabled: () -> Bool
    private let setLoginItemEnabled: (Bool) -> Void
    private let onInstallDaemon: () -> Void
    private let onUninstallDaemon: () -> Void
    private let onOpenConfigManager: () -> Void
    private let isProxyConnected: () -> Bool
    private let onKernelUpgraded: () -> Void
    private let onIPv6ModeChanged: () -> Void

    private var loginSwitch: NSSwitch!
    private var autoStartProxySwitch: NSSwitch!
    private var flushNetworkSwitch: NSSwitch!
    private var ipv6ModePopup: NSPopUpButton!
    private var autoUpdatePopup: NSPopUpButton!
    private var speedStylePopup: NSPopUpButton!
    private var autoOptimizeSwitch: NSSwitch!
    private var autoReloadSwitch: NSSwitch!
    private var iconPopup: NSPopUpButton!
    private var trafficStylePopup: NSPopUpButton!
    private var thresholdPopup: NSPopUpButton!
    private var speedURLPopup: NSPopUpButton!
    private var daemonStatusLabel: NSTextField!
    private var daemonBtn: NSButton!
    private var uninstallDaemonBtn: NSButton!
    private var kernelVersionLabel: NSTextField!
    private var kernelSpinner: NSProgressIndicator!
    private var kernelUpdateBtn: NSButton!
    private var profileCountLabel: NSTextField!

    private var installedKernelVersion: String?
    private var availableKernelVersion: String?
    private var isKernelBusy = false

    init(
        onSettingsChanged: @escaping () -> Void,
        onPreviewDemo: @escaping () -> Void,
        isLoginItemEnabled: @escaping () -> Bool,
        setLoginItemEnabled: @escaping (Bool) -> Void,
        onInstallDaemon: @escaping () -> Void,
        onUninstallDaemon: @escaping () -> Void,
        onOpenConfigManager: @escaping () -> Void,
        isProxyConnected: @escaping () -> Bool,
        onKernelUpgraded: @escaping () -> Void,
        onIPv6ModeChanged: @escaping () -> Void = {}
    ) {
        self.onSettingsChanged = onSettingsChanged
        self.onPreviewDemo = onPreviewDemo
        self.isLoginItemEnabled = isLoginItemEnabled
        self.setLoginItemEnabled = setLoginItemEnabled
        self.onInstallDaemon = onInstallDaemon
        self.onUninstallDaemon = onUninstallDaemon
        self.onOpenConfigManager = onOpenConfigManager
        self.isProxyConnected = isProxyConnected
        self.onKernelUpgraded = onKernelUpgraded
        self.onIPv6ModeChanged = onIPv6ModeChanged

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 404, height: 472),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SFMBar 设置"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildUI()
        syncFromState()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshDynamicStatus() {
        syncFromState()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        // --- Section 1: Appearance & Traffic ---
        iconPopup = NSPopUpButton()
        iconPopup.target = self
        iconPopup.action = #selector(iconChanged(_:))
        for t in IconTheme.allCases { iconPopup.addItem(withTitle: t.displayName) }
        iconPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        trafficStylePopup = NSPopUpButton()
        trafficStylePopup.target = self
        trafficStylePopup.action = #selector(trafficStyleChanged(_:))
        for st in TrafficDisplayStyle.allCases { trafficStylePopup.addItem(withTitle: st.displayName) }
        trafficStylePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        thresholdPopup = NSPopUpButton()
        thresholdPopup.target = self
        thresholdPopup.action = #selector(thresholdChanged(_:))
        thresholdPopup.addItems(withTitles: ["1 KB/s", "5 KB/s", "20 KB/s"])
        thresholdPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        speedStylePopup = NSPopUpButton()
        speedStylePopup.target = self
        speedStylePopup.action = #selector(speedStyleChanged(_:))
        for st in SpeedDisplayStyle.allCases { speedStylePopup.addItem(withTitle: st.displayName) }
        speedStylePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        let demoBtn = NSButton(title: "预览 3 秒", target: self, action: #selector(previewClicked(_:)))
        demoBtn.bezelStyle = .rounded

        let appearStack = makeStyledVerticalList([
            makeStyledRow(title: "图标样式", control: iconPopup),
            makeStyledDivider(),
            makeStyledRow(title: "流量指示", control: trafficStylePopup),
            makeStyledDivider(),
            makeStyledRow(title: "触发阈值", control: thresholdPopup),
            makeStyledDivider(),
            makeStyledRow(title: "网速样式", control: speedStylePopup),
            makeStyledDivider(),
            makeStyledRow(title: "效果预览", control: demoBtn)
        ])
        let appearCard = makeStyledCard(wrapping: appearStack)

        // --- Section 2: General ---
        loginSwitch = NSSwitch()
        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(loginSwitchChanged(_:))

        autoStartProxySwitch = NSSwitch()
        autoStartProxySwitch.controlSize = .small
        autoStartProxySwitch.target = self
        autoStartProxySwitch.action = #selector(autoStartProxyChanged(_:))

        flushNetworkSwitch = NSSwitch()
        flushNetworkSwitch.controlSize = .small
        flushNetworkSwitch.target = self
        flushNetworkSwitch.action = #selector(flushNetworkChanged(_:))

        ipv6ModePopup = NSPopUpButton()
        ipv6ModePopup.target = self
        ipv6ModePopup.action = #selector(ipv6ModeChanged(_:))
        for m in IPv6Mode.allCases { ipv6ModePopup.addItem(withTitle: m.displayName) }
        ipv6ModePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        autoUpdatePopup = NSPopUpButton()
        autoUpdatePopup.target = self
        autoUpdatePopup.action = #selector(autoUpdateIntervalChanged(_:))
        autoUpdatePopup.addItems(withTitles: ["关闭", "每 12 小时", "每 24 小时"])
        autoUpdatePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        autoOptimizeSwitch = NSSwitch()
        autoOptimizeSwitch.controlSize = .small
        autoOptimizeSwitch.target = self
        autoOptimizeSwitch.action = #selector(autoOptimizeChanged(_:))

        autoReloadSwitch = NSSwitch()
        autoReloadSwitch.controlSize = .small
        autoReloadSwitch.target = self
        autoReloadSwitch.action = #selector(autoReloadChanged(_:))

        speedURLPopup = NSPopUpButton()
        speedURLPopup.target = self
        speedURLPopup.action = #selector(speedURLChanged(_:))
        speedURLPopup.addItems(withTitles: ["Cloudflare", "Google"])
        speedURLPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true

        let genStack = makeStyledVerticalList([
            makeStyledRow(title: "开机自动启动", control: loginSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "启动时自动开启代理", control: autoStartProxySwitch),
            makeStyledDivider(),
            makeStyledRow(title: "网络切换时清理旧连接", control: flushNetworkSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "IPv6 策略", control: ipv6ModePopup),
            makeStyledDivider(),
            makeStyledRow(title: "自动更新订阅", control: autoUpdatePopup),
            makeStyledDivider(),
            makeStyledRow(title: "更新时自动优化配置", control: autoOptimizeSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "更新后自动重载代理", control: autoReloadSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "测速地址", control: speedURLPopup)
        ])
        let genCard = makeStyledCard(wrapping: genStack)

        // --- Section 3: Native Kernel & Configs ---
        daemonStatusLabel = NSTextField(labelWithString: "")
        daemonStatusLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        daemonBtn = NSButton(title: "安装服务", target: self, action: #selector(installDaemonClicked(_:)))
        daemonBtn.bezelStyle = .rounded
        uninstallDaemonBtn = NSButton(title: "卸载", target: self, action: #selector(uninstallDaemonClicked(_:)))
        uninstallDaemonBtn.bezelStyle = .rounded
        let rightDaemon = NSStackView(views: [daemonStatusLabel, daemonBtn, uninstallDaemonBtn])
        rightDaemon.orientation = .horizontal
        rightDaemon.alignment = .centerY
        rightDaemon.spacing = 8

        kernelVersionLabel = NSTextField(labelWithString: "")
        kernelVersionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .regular)
        kernelVersionLabel.textColor = .secondaryLabelColor

        kernelSpinner = NSProgressIndicator()
        kernelSpinner.style = .spinning
        kernelSpinner.controlSize = .small
        kernelSpinner.isDisplayedWhenStopped = false
        kernelSpinner.translatesAutoresizingMaskIntoConstraints = false
        kernelSpinner.widthAnchor.constraint(equalToConstant: 14).isActive = true
        kernelSpinner.heightAnchor.constraint(equalToConstant: 14).isActive = true

        kernelUpdateBtn = NSButton(title: "检查更新", target: self, action: #selector(kernelUpdateClicked(_:)))
        kernelUpdateBtn.bezelStyle = .rounded

        let rightVersion = NSStackView(views: [kernelVersionLabel, kernelSpinner, kernelUpdateBtn])
        rightVersion.orientation = .horizontal
        rightVersion.alignment = .centerY
        rightVersion.spacing = 8

        profileCountLabel = NSTextField(labelWithString: "")
        profileCountLabel.font = NSFont.systemFont(ofSize: 12.5)
        profileCountLabel.textColor = .secondaryLabelColor
        let manageBtn = NSButton(title: "管理配置…", target: self, action: #selector(manageConfigsClicked(_:)))
        manageBtn.bezelStyle = .rounded
        let rightCfg = NSStackView(views: [profileCountLabel, manageBtn])
        rightCfg.orientation = .horizontal
        rightCfg.alignment = .centerY
        rightCfg.spacing = 10

        let kernelStack = makeStyledVerticalList([
            makeStyledRow(title: "原生内核服务", control: rightDaemon),
            makeStyledDivider(),
            makeStyledRow(title: "内核版本", control: rightVersion),
            makeStyledDivider(),
            makeStyledRow(title: "代理配置", control: rightCfg)
        ])
        let kernelCard = makeStyledCard(wrapping: kernelStack)

        let sec1Title = makeStyledSectionTitle("外观与流量")
        let sec2Title = makeStyledSectionTitle("通用")
        let sec3Title = makeStyledSectionTitle("内核与配置")

        let root = NSStackView(views: [sec1Title, appearCard, sec2Title, genCard, sec3Title, kernelCard])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.setCustomSpacing(6, after: sec1Title)
        root.setCustomSpacing(14, after: appearCard)
        root.setCustomSpacing(6, after: sec2Title)
        root.setCustomSpacing(14, after: genCard)
        root.setCustomSpacing(6, after: sec3Title)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            appearCard.widthAnchor.constraint(equalTo: root.widthAnchor),
            genCard.widthAnchor.constraint(equalTo: root.widthAnchor),
            kernelCard.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])

        contentView.layoutSubtreeIfNeeded()
        let fittingHeight = root.fittingSize.height + 36
        if let win = window {
            win.setContentSize(NSSize(width: 404, height: max(440, ceil(fittingHeight))))
            win.center()
        }
    }

    private func syncFromState() {
        let s = AppSettings.shared
        if let idx = IconTheme.allCases.firstIndex(of: s.iconTheme) { iconPopup.selectItem(at: idx) }
        if let idx = TrafficDisplayStyle.allCases.firstIndex(of: s.trafficStyle) { trafficStylePopup.selectItem(at: idx) }
        switch s.trafficThresholdKB {
        case 5: thresholdPopup.selectItem(at: 1)
        case 20: thresholdPopup.selectItem(at: 2)
        default: thresholdPopup.selectItem(at: 0)
        }
        thresholdPopup.isEnabled = (s.trafficStyle != .off || s.speedStyle == .autoTwoRows)
        if let idx = SpeedDisplayStyle.allCases.firstIndex(of: s.speedStyle) { speedStylePopup.selectItem(at: idx) }

        loginSwitch.state = isLoginItemEnabled() ? .on : .off
        autoStartProxySwitch.state = s.autoStartProxyOnLaunch ? .on : .off
        flushNetworkSwitch.state = s.flushOnNetworkChange ? .on : .off
        if let idx = IPv6Mode.allCases.firstIndex(of: s.ipv6Mode) { ipv6ModePopup.selectItem(at: idx) }
        switch s.autoUpdateIntervalHours {
        case 12: autoUpdatePopup.selectItem(at: 1)
        case 24: autoUpdatePopup.selectItem(at: 2)
        default: autoUpdatePopup.selectItem(at: 0)
        }
        autoOptimizeSwitch.state = s.autoOptimizeConfig ? .on : .off
        autoReloadSwitch.state = s.autoReloadAfterUpdate ? .on : .off
        speedURLPopup.selectItem(at: s.speedTestURL.contains("gstatic") ? 1 : 0)

        let installed = SingBoxBackend.shared.isDaemonInstalled
        daemonStatusLabel.stringValue = installed ? "已就绪" : "未安装"
        daemonStatusLabel.textColor = installed ? .systemGreen : .systemOrange
        daemonBtn.title = installed ? "重装" : "一键安装"
        uninstallDaemonBtn.isHidden = !installed

        if !isKernelBusy {
            let ver = SingBoxBackend.shared.currentKernelVersion()
            installedKernelVersion = ver
            if let latest = availableKernelVersion, let cur = ver, SingBoxBackend.compareSemVer(cur, latest) < 0 {
                kernelVersionLabel.stringValue = "v\(cur) → v\(latest)"
                kernelVersionLabel.textColor = .systemOrange
                kernelUpdateBtn.title = "更新内核"
            } else if let cur = ver {
                kernelVersionLabel.stringValue = "v\(cur)"
                kernelVersionLabel.textColor = .secondaryLabelColor
                kernelUpdateBtn.title = "检查更新"
            } else {
                kernelVersionLabel.stringValue = "未安装"
                kernelVersionLabel.textColor = .systemOrange
                kernelUpdateBtn.title = "检查更新"
            }
        }

        let count = SingBoxBackend.shared.loadProfiles().count
        profileCountLabel.stringValue = "\(count) 个配置"
    }

    @objc private func iconChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < IconTheme.allCases.count {
            AppSettings.shared.iconTheme = IconTheme.allCases[idx]
            onSettingsChanged()
        }
    }

    @objc private func trafficStyleChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < TrafficDisplayStyle.allCases.count {
            AppSettings.shared.trafficStyle = TrafficDisplayStyle.allCases[idx]
            thresholdPopup.isEnabled = (AppSettings.shared.trafficStyle != .off || AppSettings.shared.speedStyle == .autoTwoRows)
            onSettingsChanged()
        }
    }

    @objc private func thresholdChanged(_ sender: NSPopUpButton) {
        let vals = [1, 5, 20]
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < vals.count {
            AppSettings.shared.trafficThresholdKB = vals[idx]
            onSettingsChanged()
        }
    }

    @objc private func speedStyleChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < SpeedDisplayStyle.allCases.count {
            AppSettings.shared.speedStyle = SpeedDisplayStyle.allCases[idx]
            thresholdPopup.isEnabled = (AppSettings.shared.trafficStyle != .off || AppSettings.shared.speedStyle == .autoTwoRows)
            onSettingsChanged()
        }
    }

    @objc private func loginSwitchChanged(_ sender: NSSwitch) {
        let enable = (sender.state == .on)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.setLoginItemEnabled(enable)
        }
    }

    @objc private func autoStartProxyChanged(_ sender: NSSwitch) {
        AppSettings.shared.autoStartProxyOnLaunch = (sender.state == .on)
    }

    @objc private func flushNetworkChanged(_ sender: NSSwitch) {
        AppSettings.shared.flushOnNetworkChange = (sender.state == .on)
    }

    @objc private func ipv6ModeChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < IPv6Mode.allCases.count {
            let next = IPv6Mode.allCases[idx]
            guard AppSettings.shared.ipv6Mode != next else { return }
            AppSettings.shared.ipv6Mode = next
            onIPv6ModeChanged()
        }
    }

    @objc private func autoUpdateIntervalChanged(_ sender: NSPopUpButton) {
        let hours = [0, 12, 24]
        let idx = sender.indexOfSelectedItem
        if idx >= 0 && idx < hours.count {
            AppSettings.shared.autoUpdateIntervalHours = hours[idx]
        }
    }

    @objc private func autoOptimizeChanged(_ sender: NSSwitch) {
        AppSettings.shared.autoOptimizeConfig = (sender.state == .on)
    }

    @objc private func autoReloadChanged(_ sender: NSSwitch) {
        AppSettings.shared.autoReloadAfterUpdate = (sender.state == .on)
    }

    @objc private func speedURLChanged(_ sender: NSPopUpButton) {
        AppSettings.shared.speedTestURL = (sender.indexOfSelectedItem == 1)
            ? "https://www.gstatic.com/generate_204"
            : "http://cp.cloudflare.com/generate_204"
    }

    @objc private func previewClicked(_ sender: NSButton) { onPreviewDemo() }
    @objc private func installDaemonClicked(_ sender: NSButton) { onInstallDaemon() }
    @objc private func uninstallDaemonClicked(_ sender: NSButton) { onUninstallDaemon() }
    @objc private func manageConfigsClicked(_ sender: NSButton) { onOpenConfigManager() }

    @objc private func kernelUpdateClicked(_ sender: NSButton) {
        guard !isKernelBusy else { return }

        // If a newer version was already detected, run upgrade directly
        if let latest = availableKernelVersion,
           let cur = installedKernelVersion,
           SingBoxBackend.compareSemVer(cur, latest) < 0 {
            isKernelBusy = true
            kernelUpdateBtn.isEnabled = false
            kernelSpinner.startAnimation(nil)
            kernelVersionLabel.stringValue = "正在更新内核…"
            kernelVersionLabel.textColor = .secondaryLabelColor

            SingBoxBackend.shared.upgradeKernel(preferProxy: isProxyConnected()) { [weak self] ok, msg, newVer in
                guard let self = self else { return }
                self.isKernelBusy = false
                self.kernelSpinner.stopAnimation(nil)
                self.kernelUpdateBtn.isEnabled = true
                if ok {
                    self.installedKernelVersion = newVer
                    self.availableKernelVersion = newVer
                    self.kernelVersionLabel.stringValue = newVer.map { "v\($0) · 已是最新" } ?? msg
                    self.kernelVersionLabel.textColor = .systemGreen
                    self.kernelUpdateBtn.title = "检查更新"
                    self.onKernelUpgraded()
                } else {
                    self.kernelVersionLabel.stringValue = msg
                    self.kernelVersionLabel.textColor = .systemRed
                }
            }
            return
        }

        // Otherwise check latest Homebrew stable version
        isKernelBusy = true
        kernelUpdateBtn.isEnabled = false
        kernelSpinner.startAnimation(nil)
        kernelVersionLabel.stringValue = "正在检查…"
        kernelVersionLabel.textColor = .secondaryLabelColor

        SingBoxBackend.shared.checkKernelUpdate(preferProxy: isProxyConnected()) { [weak self] cur, latest, hasUpdate, err in
            guard let self = self else { return }
            self.isKernelBusy = false
            self.kernelSpinner.stopAnimation(nil)
            self.kernelUpdateBtn.isEnabled = true
            self.installedKernelVersion = cur

            if let err = err {
                self.kernelVersionLabel.stringValue = err
                self.kernelVersionLabel.textColor = .systemRed
                return
            }
            self.availableKernelVersion = latest
            if hasUpdate, let latest = latest {
                let curStr = cur.map { "v\($0)" } ?? "未安装"
                self.kernelVersionLabel.stringValue = "\(curStr) → v\(latest)"
                self.kernelVersionLabel.textColor = .systemOrange
                self.kernelUpdateBtn.title = "更新内核"
            } else if let cur = cur {
                self.kernelVersionLabel.stringValue = "v\(cur) · 已是最新"
                self.kernelVersionLabel.textColor = .systemGreen
                self.kernelUpdateBtn.title = "检查更新"
            }
        }
    }
}

// MARK: - Config Manager & Add Profile Window

final class ConfigManagerWindowController: NSWindowController {
    private let isProxyConnected: () -> Bool
    private let onProfilesChanged: (_ reloadActiveTUN: Bool) -> Void

    private var topSegment: NSSegmentedControl!
    private var profilesPane: NSStackView!
    private var rulesPane: NSStackView!

    private var listStack: NSStackView!
    private var modeSegment: NSSegmentedControl!
    private var nameField: NSTextField!
    private var urlRow: NSView!
    private var urlField: NSTextField!
    private var fileRow: NSView!
    private var filePathLabel: NSTextField!
    private var jsonScroll: NSScrollView!
    private var jsonTextView: NSTextView!
    private var activateCheck: NSButton!
    private var submitBtn: NSButton!
    private var statusLabel: NSTextField!
    private var spinner: NSProgressIndicator!

    // Custom rules tab controls
    private var directTextView: NSTextView!
    private var proxyTextView: NSTextView!
    private var rulesSpinner: NSProgressIndicator!
    private var rulesStatusLabel: NSTextField!
    private var saveRulesBtn: NSButton!
    private var isSavingRules = false

    private var selectedLocalFileURL: URL?
    private var isSubmitting = false

    init(
        isProxyConnected: @escaping () -> Bool,
        onProfilesChanged: @escaping (_ reloadActiveTUN: Bool) -> Void
    ) {
        self.isProxyConnected = isProxyConnected
        self.onProfilesChanged = onProfilesChanged

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 492, height: 540),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "配置管理"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildUI()
        reloadList()
        reloadRulesFields()
        updateTopTab()
        updateAddFormMode()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshList() {
        reloadList()
        reloadRulesFields()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        topSegment = NSSegmentedControl(labels: ["配置列表", "自定义分流"], trackingMode: .selectOne, target: self, action: #selector(topTabChanged(_:)))
        topSegment.selectedSegment = 0
        topSegment.translatesAutoresizingMaskIntoConstraints = false

        // --- Pane 0: Profiles ---
        let sec1 = makeStyledSectionTitle("已有配置")
        listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let listCard = makeStyledCard(wrapping: listStack)

        let sec2 = makeStyledSectionTitle("添加配置")

        modeSegment = NSSegmentedControl(labels: ["远程订阅", "本地文件", "粘贴 JSON"], trackingMode: .selectOne, target: self, action: #selector(modeChanged(_:)))
        modeSegment.selectedSegment = 0
        modeSegment.translatesAutoresizingMaskIntoConstraints = false

        nameField = NSTextField(string: "")
        nameField.placeholderString = "例如 机场名称 或 自定义配置"
        nameField.font = NSFont.systemFont(ofSize: 12.5)
        nameField.usesSingleLineMode = true
        nameField.cell?.isScrollable = true
        nameField.widthAnchor.constraint(equalToConstant: 310).isActive = true

        urlField = NSTextField(string: "")
        urlField.placeholderString = "https://..."
        urlField.font = NSFont.systemFont(ofSize: 12.5)
        urlField.usesSingleLineMode = true
        urlField.cell?.isScrollable = true
        urlField.widthAnchor.constraint(equalToConstant: 310).isActive = true
        urlRow = makeStyledRow(title: "订阅链接", control: urlField)

        filePathLabel = NSTextField(labelWithString: "未选择文件")
        filePathLabel.font = NSFont.systemFont(ofSize: 12)
        filePathLabel.textColor = .secondaryLabelColor
        filePathLabel.lineBreakMode = .byTruncatingMiddle
        filePathLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210).isActive = true
        let pickBtn = NSButton(title: "选择文件…", target: self, action: #selector(pickLocalFileClicked(_:)))
        pickBtn.bezelStyle = .rounded
        let fileCtrl = NSStackView(views: [filePathLabel, pickBtn])
        fileCtrl.orientation = .horizontal
        fileCtrl.alignment = .centerY
        fileCtrl.spacing = 8
        fileRow = makeStyledRow(title: "本地文件", control: fileCtrl)

        jsonScroll = NSScrollView()
        jsonScroll.hasVerticalScroller = true
        jsonScroll.borderType = .bezelBorder
        jsonScroll.translatesAutoresizingMaskIntoConstraints = false
        jsonScroll.heightAnchor.constraint(equalToConstant: 120).isActive = true

        jsonTextView = NSTextView()
        jsonTextView.isRichText = false
        jsonTextView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        jsonTextView.isAutomaticQuoteSubstitutionEnabled = false
        jsonTextView.isAutomaticDashSubstitutionEnabled = false
        jsonTextView.isHorizontallyResizable = false
        jsonTextView.autoresizingMask = [.width]
        jsonScroll.documentView = jsonTextView

        activateCheck = NSButton(checkboxWithTitle: "添加后立即切换使用", target: nil, action: nil)
        activateCheck.state = .on
        activateCheck.font = NSFont.systemFont(ofSize: 12.5)

        spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        submitBtn = NSButton(title: "下载并添加", target: self, action: #selector(submitClicked(_:)))
        submitBtn.bezelStyle = .rounded
        submitBtn.keyEquivalent = "\r"

        let folderBtn = NSButton(title: "打开目录", target: self, action: #selector(openConfigsDirClicked(_:)))
        folderBtn.bezelStyle = .rounded

        let footerRow = NSView()
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        for v in [activateCheck!, spinner!, statusLabel!, folderBtn, submitBtn!] {
            v.translatesAutoresizingMaskIntoConstraints = false
            footerRow.addSubview(v)
        }
        NSLayoutConstraint.activate([
            footerRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            activateCheck.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor),
            activateCheck.topAnchor.constraint(equalTo: footerRow.topAnchor, constant: 2),
            spinner.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor),
            spinner.bottomAnchor.constraint(equalTo: footerRow.bottomAnchor, constant: -4),
            spinner.widthAnchor.constraint(equalToConstant: 14),
            spinner.heightAnchor.constraint(equalToConstant: 14),
            statusLabel.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
            statusLabel.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: folderBtn.leadingAnchor, constant: -8),
            submitBtn.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor),
            submitBtn.bottomAnchor.constraint(equalTo: footerRow.bottomAnchor),
            folderBtn.trailingAnchor.constraint(equalTo: submitBtn.leadingAnchor, constant: -8),
            folderBtn.centerYAnchor.constraint(equalTo: submitBtn.centerYAnchor)
        ])

        let formStack = makeStyledVerticalList([
            modeSegment,
            makeStyledDivider(),
            makeStyledRow(title: "配置名称", control: nameField),
            urlRow,
            fileRow,
            jsonScroll,
            makeStyledDivider(),
            footerRow
        ])
        let addCard = makeStyledCard(wrapping: formStack)

        profilesPane = NSStackView(views: [sec1, listCard, sec2, addCard])
        profilesPane.orientation = .vertical
        profilesPane.alignment = .leading
        profilesPane.spacing = 10
        profilesPane.setCustomSpacing(6, after: sec1)
        profilesPane.setCustomSpacing(14, after: listCard)
        profilesPane.setCustomSpacing(6, after: sec2)
        profilesPane.translatesAutoresizingMaskIntoConstraints = false
        listCard.widthAnchor.constraint(equalTo: profilesPane.widthAnchor).isActive = true
        addCard.widthAnchor.constraint(equalTo: profilesPane.widthAnchor).isActive = true

        // --- Pane 1: Custom Routing Rules ---
        let rSec1 = makeStyledSectionTitle("强制直连域名 · 每行一个域名后缀")
        let directScroll = NSScrollView()
        directScroll.hasVerticalScroller = true
        directScroll.borderType = .bezelBorder
        directScroll.translatesAutoresizingMaskIntoConstraints = false
        directScroll.heightAnchor.constraint(equalToConstant: 112).isActive = true

        directTextView = NSTextView()
        directTextView.isRichText = false
        directTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        directTextView.isAutomaticQuoteSubstitutionEnabled = false
        directTextView.isAutomaticDashSubstitutionEnabled = false
        directTextView.autoresizingMask = [.width]
        directScroll.documentView = directTextView

        let rSec2 = makeStyledSectionTitle("强制代理域名 · 每行一个域名后缀")
        let proxyScroll = NSScrollView()
        proxyScroll.hasVerticalScroller = true
        proxyScroll.borderType = .bezelBorder
        proxyScroll.translatesAutoresizingMaskIntoConstraints = false
        proxyScroll.heightAnchor.constraint(equalToConstant: 112).isActive = true

        proxyTextView = NSTextView()
        proxyTextView.isRichText = false
        proxyTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        proxyTextView.isAutomaticQuoteSubstitutionEnabled = false
        proxyTextView.isAutomaticDashSubstitutionEnabled = false
        proxyTextView.autoresizingMask = [.width]
        proxyScroll.documentView = proxyTextView

        rulesSpinner = NSProgressIndicator()
        rulesSpinner.style = .spinning
        rulesSpinner.controlSize = .small
        rulesSpinner.isDisplayedWhenStopped = false
        rulesSpinner.translatesAutoresizingMaskIntoConstraints = false

        rulesStatusLabel = NSTextField(labelWithString: "保存后自动注入全部配置并生效")
        rulesStatusLabel.font = NSFont.systemFont(ofSize: 12)
        rulesStatusLabel.textColor = .secondaryLabelColor
        rulesStatusLabel.lineBreakMode = .byTruncatingTail
        rulesStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        saveRulesBtn = NSButton(title: "保存并生效", target: self, action: #selector(saveRulesClicked(_:)))
        saveRulesBtn.bezelStyle = .rounded
        saveRulesBtn.translatesAutoresizingMaskIntoConstraints = false

        let rulesFooter = NSView()
        rulesFooter.translatesAutoresizingMaskIntoConstraints = false
        for v in [rulesSpinner!, rulesStatusLabel!, saveRulesBtn!] { rulesFooter.addSubview(v) }
        NSLayoutConstraint.activate([
            rulesFooter.heightAnchor.constraint(equalToConstant: 28),
            rulesSpinner.leadingAnchor.constraint(equalTo: rulesFooter.leadingAnchor),
            rulesSpinner.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor),
            rulesSpinner.widthAnchor.constraint(equalToConstant: 14),
            rulesSpinner.heightAnchor.constraint(equalToConstant: 14),
            rulesStatusLabel.leadingAnchor.constraint(equalTo: rulesSpinner.trailingAnchor, constant: 6),
            rulesStatusLabel.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor),
            rulesStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: saveRulesBtn.leadingAnchor, constant: -8),
            saveRulesBtn.trailingAnchor.constraint(equalTo: rulesFooter.trailingAnchor),
            saveRulesBtn.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor)
        ])

        let rulesCard = makeStyledCard(wrapping: makeStyledVerticalList([
            rSec1,
            directScroll,
            makeStyledDivider(),
            rSec2,
            proxyScroll,
            makeStyledDivider(),
            rulesFooter
        ]))

        rulesPane = NSStackView(views: [rulesCard])
        rulesPane.orientation = .vertical
        rulesPane.alignment = .leading
        rulesPane.spacing = 10
        rulesPane.translatesAutoresizingMaskIntoConstraints = false
        rulesCard.widthAnchor.constraint(equalTo: rulesPane.widthAnchor).isActive = true

        let root = NSStackView(views: [topSegment, profilesPane, rulesPane])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            profilesPane.widthAnchor.constraint(equalTo: root.widthAnchor),
            rulesPane.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
    }

    private func updateTopTab() {
        let isProfiles = (topSegment.selectedSegment == 0)
        profilesPane.isHidden = !isProfiles
        rulesPane.isHidden = isProfiles
        resizeWindowToFit()
    }

    @objc private func topTabChanged(_ sender: NSSegmentedControl) {
        updateTopTab()
    }

    private func reloadRulesFields() {
        directTextView.string = AppSettings.shared.customDirectDomains.joined(separator: "\n")
        proxyTextView.string = AppSettings.shared.customProxyDomains.joined(separator: "\n")
    }

    private func parseDomains(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let seps = CharacterSet.newlines.union(CharacterSet(charactersIn: ",; "))
        for token in raw.components(separatedBy: seps) {
            var d = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if d.hasPrefix(".") { d = String(d.dropFirst()) }
            if d.hasPrefix("http://") { d = String(d.dropFirst(7)) }
            if d.hasPrefix("https://") { d = String(d.dropFirst(8)) }
            if let slash = d.firstIndex(of: "/") { d = String(d[..<slash]) }
            if !d.isEmpty && !seen.contains(d) {
                seen.insert(d)
                out.append(d)
            }
        }
        return out
    }

    @objc private func saveRulesClicked(_ sender: NSButton) {
        guard !isSavingRules else { return }
        let direct = parseDomains(directTextView.string)
        let proxy = parseDomains(proxyTextView.string)
        isSavingRules = true
        saveRulesBtn.isEnabled = false
        rulesSpinner.startAnimation(nil)
        rulesStatusLabel.stringValue = "正在校验并应用规则…"
        rulesStatusLabel.textColor = .secondaryLabelColor

        SingBoxBackend.shared.saveAndApplyCustomRules(directDomains: direct, proxyDomains: proxy) { [weak self] ok, msg in
            guard let self = self else { return }
            self.isSavingRules = false
            self.rulesSpinner.stopAnimation(nil)
            self.saveRulesBtn.isEnabled = true
            self.rulesStatusLabel.stringValue = msg
            self.rulesStatusLabel.textColor = ok ? .systemGreen : .systemRed
            if ok {
                self.reloadRulesFields()
                self.onProfilesChanged(true)
            }
        }
    }

    private func resizeWindowToFit() {
        guard let contentView = window?.contentView, let root = contentView.subviews.first else { return }
        contentView.layoutSubtreeIfNeeded()
        let h = max(360, ceil(root.fittingSize.height + 34))
        if let win = window {
            var frame = win.frame
            let oldTop = frame.maxY
            let targetFrame = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 492, height: h))
            frame.size = targetFrame.size
            frame.origin.y = oldTop - frame.size.height
            win.setFrame(frame, display: true, animate: false)
        }
    }

    private func reloadList() {
        for v in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let profiles = SingBoxBackend.shared.loadProfiles()
        if profiles.isEmpty {
            let empty = NSTextField(labelWithString: "暂无配置，请在下方添加远程订阅或本地文件")
            empty.font = NSFont.systemFont(ofSize: 12.5)
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
        } else {
            for (idx, prof) in profiles.enumerated() {
                if idx > 0 {
                    let div = makeStyledDivider()
                    listStack.addArrangedSubview(div)
                    div.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
                let row = makeProfileListRow(prof)
                listStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            }
        }
        resizeWindowToFit()
    }

    private func makeProfileListRow(_ prof: ProfileEntry) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let nameLbl = NSTextField(labelWithString: (prof.isSelected ? "✓ " : "") + prof.name)
        nameLbl.font = NSFont.systemFont(ofSize: 13, weight: prof.isSelected ? .semibold : .regular)
        nameLbl.textColor = .labelColor
        nameLbl.lineBreakMode = .byTruncatingTail
        nameLbl.translatesAutoresizingMaskIntoConstraints = false

        let metaText: String
        if prof.isRemote {
            let t = SingBoxBackend.shared.formatLocalShortTime(prof.lastUpdated)
            metaText = t.isEmpty ? "远程" : "远程 · \(t)"
        } else {
            metaText = "本地"
        }
        let metaLbl = NSTextField(labelWithString: metaText)
        metaLbl.font = NSFont.systemFont(ofSize: 11.5)
        metaLbl.textColor = .secondaryLabelColor
        metaLbl.translatesAutoresizingMaskIntoConstraints = false

        let leftCol = NSStackView(views: [nameLbl, metaLbl])
        leftCol.orientation = .vertical
        leftCol.alignment = .leading
        leftCol.spacing = 2
        leftCol.translatesAutoresizingMaskIntoConstraints = false

        let switchBtn = NSButton(title: prof.isSelected ? "使用中" : "切换", target: self, action: #selector(rowSwitchClicked(_:)))
        switchBtn.bezelStyle = .rounded
        switchBtn.controlSize = .small
        switchBtn.isEnabled = !prof.isSelected
        switchBtn.identifier = NSUserInterfaceItemIdentifier(prof.id)

        let renameBtn = NSButton(title: "改名", target: self, action: #selector(rowRenameClicked(_:)))
        renameBtn.bezelStyle = .rounded
        renameBtn.controlSize = .small
        renameBtn.identifier = NSUserInterfaceItemIdentifier(prof.id)

        let editBtn = NSButton(title: "JSON", target: self, action: #selector(rowEditClicked(_:)))
        editBtn.bezelStyle = .rounded
        editBtn.controlSize = .small
        editBtn.identifier = NSUserInterfaceItemIdentifier(prof.id)

        let delBtn = NSButton(title: "删除", target: self, action: #selector(rowDeleteClicked(_:)))
        delBtn.bezelStyle = .rounded
        delBtn.controlSize = .small
        delBtn.identifier = NSUserInterfaceItemIdentifier(prof.id)

        let btns = NSStackView(views: [switchBtn, renameBtn, editBtn, delBtn])
        btns.orientation = .horizontal
        btns.alignment = .centerY
        btns.spacing = 6
        btns.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(leftCol)
        row.addSubview(btns)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            leftCol.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            leftCol.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            leftCol.trailingAnchor.constraint(lessThanOrEqualTo: btns.leadingAnchor, constant: -10),
            btns.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            btns.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    private func updateAddFormMode() {
        let seg = modeSegment.selectedSegment
        urlRow.isHidden = (seg != 0)
        fileRow.isHidden = (seg != 1)
        jsonScroll.isHidden = (seg != 2)
        switch seg {
        case 0: submitBtn.title = "下载并添加"
        case 1: submitBtn.title = "导入并添加"
        default: submitBtn.title = "校验并添加"
        }
        resizeWindowToFit()
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        statusLabel.stringValue = ""
        updateAddFormMode()
    }

    @objc private func pickLocalFileClicked(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.json]
        if panel.runModal() == .OK, let url = panel.url {
            selectedLocalFileURL = url
            filePathLabel.stringValue = url.lastPathComponent
            filePathLabel.textColor = .labelColor
            if nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                nameField.stringValue = url.deletingPathExtension().lastPathComponent
            }
        }
    }

    @objc private func openConfigsDirClicked(_ sender: NSButton) {
        NSWorkspace.shared.open(URL(fileURLWithPath: SingBoxBackend.shared.configsDir))
    }

    @objc private func rowSwitchClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if SingBoxBackend.shared.selectProfile(id: id) {
            reloadList()
            onProfilesChanged(true)
        }
    }

    @objc private func rowRenameClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let entry = SingBoxBackend.shared.loadProfiles().first(where: { $0.id == id }) else { return }

        let alert = NSAlert()
        alert.messageText = "编辑配置信息"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: entry.isRemote ? 64 : 28))
        let nameInput = NSTextField(frame: NSRect(x: 0, y: entry.isRemote ? 36 : 2, width: 320, height: 24))
        nameInput.stringValue = entry.name
        nameInput.placeholderString = "配置名称"
        container.addSubview(nameInput)

        var urlInput: NSTextField?
        if entry.isRemote {
            let u = NSTextField(frame: NSRect(x: 0, y: 2, width: 320, height: 24))
            u.stringValue = entry.remoteURL
            u.placeholderString = "订阅链接 https://..."
            container.addSubview(u)
            urlInput = u
        }
        alert.accessoryView = container
        alert.window.initialFirstResponder = nameInput

        if alert.runModal() == .alertFirstButtonReturn {
            let ok = SingBoxBackend.shared.updateProfileMetadata(
                id: entry.id,
                newName: nameInput.stringValue,
                newURL: urlInput?.stringValue
            )
            if ok {
                reloadList()
                onProfilesChanged(false)
            }
        }
    }

    @objc private func rowEditClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let entry = SingBoxBackend.shared.loadProfiles().first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: SingBoxBackend.shared.configPath(for: entry)))
    }

    @objc private func rowDeleteClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let entry = SingBoxBackend.shared.loadProfiles().first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "删除配置「\(entry.name)」？"
        alert.informativeText = "将移除对应的本地 JSON 文件，此操作不可撤销。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            let res = SingBoxBackend.shared.deleteProfile(id: id)
            if res.ok {
                reloadList()
                onProfilesChanged(res.deletedSelected)
            }
        }
    }

    @objc private func submitClicked(_ sender: NSButton) {
        guard !isSubmitting else { return }
        let seg = modeSegment.selectedSegment
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let activateNow = (activateCheck.state == .on)

        let finish: (Bool, String) -> Void = { [weak self] ok, msg in
            guard let self = self else { return }
            self.isSubmitting = false
            self.spinner.stopAnimation(nil)
            self.submitBtn.isEnabled = true
            self.statusLabel.stringValue = msg
            self.statusLabel.textColor = ok ? .systemGreen : .systemRed
            if ok {
                self.nameField.stringValue = ""
                self.urlField.stringValue = ""
                self.jsonTextView.string = ""
                self.selectedLocalFileURL = nil
                self.filePathLabel.stringValue = "未选择文件"
                self.filePathLabel.textColor = .secondaryLabelColor
                self.reloadList()
                self.onProfilesChanged(activateNow)
            }
        }

        if seg == 0 {
            let urlStr = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !urlStr.isEmpty else {
                statusLabel.stringValue = "请填写配置名称和订阅链接"
                statusLabel.textColor = .systemOrange
                return
            }
            isSubmitting = true
            submitBtn.isEnabled = false
            spinner.startAnimation(nil)
            statusLabel.stringValue = "正在下载并校验…"
            statusLabel.textColor = .secondaryLabelColor
            SingBoxBackend.shared.addRemoteProfile(
                name: name,
                urlString: urlStr,
                activateNow: activateNow,
                preferProxy: isProxyConnected()
            ) { ok, msg, _ in
                finish(ok, msg)
            }
        } else if seg == 1 {
            guard let fileURL = selectedLocalFileURL, let data = try? Data(contentsOf: fileURL) else {
                statusLabel.stringValue = "请先选择一个 JSON 文件"
                statusLabel.textColor = .systemOrange
                return
            }
            let finalName = name.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : name
            isSubmitting = true
            submitBtn.isEnabled = false
            spinner.startAnimation(nil)
            statusLabel.stringValue = "正在校验配置…"
            statusLabel.textColor = .secondaryLabelColor
            SingBoxBackend.shared.addLocalProfile(name: finalName, jsonData: data, activateNow: activateNow) { ok, msg, _ in
                finish(ok, msg)
            }
        } else {
            let raw = jsonTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let data = raw.data(using: .utf8), !raw.isEmpty else {
                statusLabel.stringValue = "请填写配置名称并粘贴 JSON 内容"
                statusLabel.textColor = .systemOrange
                return
            }
            isSubmitting = true
            submitBtn.isEnabled = false
            spinner.startAnimation(nil)
            statusLabel.stringValue = "正在校验配置…"
            statusLabel.textColor = .secondaryLabelColor
            SingBoxBackend.shared.addLocalProfile(name: name, jsonData: data, activateNow: activateNow) { ok, msg, _ in
                finish(ok, msg)
            }
        }
    }
}
