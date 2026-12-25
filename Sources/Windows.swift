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

// MARK: - Interactive Global Shortcut Recorder

final class ShortcutRecorderView: NSView {
    var shortcut: HotkeyShortcut? {
        didSet { updateAppearance() }
    }
    var isEnabled: Bool = true {
        didSet {
            if !isEnabled { stopRecording() }
            updateAppearance()
        }
    }
    var onShortcutChanged: ((HotkeyShortcut?) -> Void)?
    var onRecordingStateChanged: ((Bool) -> Void)?

    private var isRecording = false
    private var keyMonitor: Any?
    private let recordBtn = NSButton(title: "", target: nil, action: nil)
    private let clearBtn = NSButton(title: "×", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        recordBtn.bezelStyle = .rounded
        recordBtn.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        recordBtn.target = self
        recordBtn.action = #selector(recordBtnClicked(_:))
        recordBtn.translatesAutoresizingMaskIntoConstraints = false

        clearBtn.bezelStyle = .inline
        clearBtn.isBordered = false
        clearBtn.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        clearBtn.contentTintColor = .secondaryLabelColor
        clearBtn.target = self
        clearBtn.action = #selector(clearBtnClicked(_:))
        clearBtn.translatesAutoresizingMaskIntoConstraints = false

        addSubview(recordBtn)
        addSubview(clearBtn)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            recordBtn.leadingAnchor.constraint(equalTo: leadingAnchor),
            recordBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            recordBtn.widthAnchor.constraint(equalToConstant: 132),
            clearBtn.leadingAnchor.constraint(equalTo: recordBtn.trailingAnchor, constant: 4),
            clearBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            clearBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearBtn.widthAnchor.constraint(equalToConstant: 18)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopRecording()
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        onRecordingStateChanged?(false)
        updateAppearance()
    }

    private func startRecording() {
        guard isEnabled, !isRecording else { return }
        isRecording = true
        onRecordingStateChanged?(true)
        updateAppearance()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.isRecording else { return event }
            let code = UInt32(event.keyCode)
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // Esc cancels recording
            if code == 53 && flags.isEmpty {
                self.stopRecording()
                return nil
            }
            // Delete / Forward-Delete without modifiers clears shortcut
            if (code == 51 || code == 117) && flags.isEmpty {
                self.shortcut = nil
                self.stopRecording()
                self.onShortcutChanged?(nil)
                return nil
            }

            let carbonMods = HotkeyShortcut.carbonModifiers(from: flags)
            let hasPrimaryMod = (carbonMods & (HotkeyShortcut.cmdMask | HotkeyShortcut.optionMask | HotkeyShortcut.controlMask)) != 0
            guard hasPrimaryMod || HotkeyShortcut.isFunctionKey(code) else {
                NSSound.beep()
                return nil
            }

            let recorded = HotkeyShortcut(keyCode: code, carbonModifiers: carbonMods)
            self.shortcut = recorded
            self.stopRecording()
            self.onShortcutChanged?(recorded)
            return nil
        }
    }

    private func updateAppearance() {
        recordBtn.isEnabled = isEnabled
        clearBtn.isEnabled = isEnabled
        if isRecording {
            recordBtn.title = "请按下组合键…"
            recordBtn.contentTintColor = .controlAccentColor
            clearBtn.isHidden = true
        } else if let s = shortcut {
            recordBtn.title = s.displayString
            recordBtn.contentTintColor = isEnabled ? .labelColor : .tertiaryLabelColor
            clearBtn.isHidden = !isEnabled
        } else {
            recordBtn.title = "点击录制"
            recordBtn.contentTintColor = .secondaryLabelColor
            clearBtn.isHidden = true
        }
    }

    @objc private func recordBtnClicked(_ sender: NSButton) {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    @objc private func clearBtnClicked(_ sender: NSButton) {
        stopRecording()
        shortcut = nil
        onShortcutChanged?(nil)
    }
}

// MARK: - Native Settings Window

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let onSettingsChanged: () -> Void
    private let onPreviewDemo: () -> Void
    private let isLoginItemEnabled: () -> Bool
    private let setLoginItemEnabled: (Bool) -> Void
    private let onInstallDaemon: () -> Void
    private let onUninstallDaemon: () -> Void
    private let isProxyConnected: () -> Bool
    private let onKernelUpgraded: () -> Void
    private let onIPv6ModeChanged: () -> Void
    private let onHotkeysChanged: () -> Void
    private let onHotkeyRecordingChanged: (Bool) -> Void

    private var tabSegment: NSSegmentedControl!
    private var rootStack: NSStackView!
    private var appearPane: NSStackView!
    private var generalPane: NSStackView!
    private var hotkeysPane: NSStackView!
    private var kernelPane: NSStackView!

    private var loginSwitch: NSSwitch!
    private var autoStartProxySwitch: NSSwitch!
    private var flushNetworkSwitch: NSSwitch!
    private var autoFailoverSwitch: NSSwitch!
    private var hotkeysSwitch: NSSwitch!
    private var toggleHotkeyRecorder: ShortcutRecorderView!
    private var diagHotkeyRecorder: ShortcutRecorderView!
    private var hotkeyHintLabel: NSTextField!
    private var resetHotkeysBtn: NSButton!
    private var ipv6ModePopup: NSPopUpButton!
    private var autoUpdatePopup: NSPopUpButton!
    private var speedStylePopup: NSPopUpButton!
    private var autoOptimizeSwitch: NSSwitch!
    private var autoReloadSwitch: NSSwitch!
    private var iconPopup: NSPopUpButton!
    private var trafficStylePopup: NSPopUpButton!
    private var thresholdPopup: NSPopUpButton!
    private var speedURLPopup: NSPopUpButton!
    private var dnsResetBtn: NSButton!
    private var daemonStatusLabel: NSTextField!
    private var daemonBtn: NSButton!
    private var uninstallDaemonBtn: NSButton!
    private var kernelVersionLabel: NSTextField!
    private var kernelSpinner: NSProgressIndicator!
    private var kernelUpdateBtn: NSButton!
    private var appVersionLabel: NSTextField!
    private var appSpinner: NSProgressIndicator!
    private var appUpdateBtn: NSButton!

    private var installedKernelVersion: String?
    private var availableKernelVersion: String?
    private var isKernelBusy = false
    private var cachedLoginItemEnabled: Bool?
    private var availableAppReleaseURL: URL?
    private var isAppUpdateBusy = false

    init(
        onSettingsChanged: @escaping () -> Void,
        onPreviewDemo: @escaping () -> Void,
        isLoginItemEnabled: @escaping () -> Bool,
        setLoginItemEnabled: @escaping (Bool) -> Void,
        onInstallDaemon: @escaping () -> Void,
        onUninstallDaemon: @escaping () -> Void,
        isProxyConnected: @escaping () -> Bool,
        onKernelUpgraded: @escaping () -> Void,
        onIPv6ModeChanged: @escaping () -> Void = {},
        onHotkeysChanged: @escaping () -> Void = {},
        onHotkeyRecordingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.onSettingsChanged = onSettingsChanged
        self.onPreviewDemo = onPreviewDemo
        self.isLoginItemEnabled = isLoginItemEnabled
        self.setLoginItemEnabled = setLoginItemEnabled
        self.onInstallDaemon = onInstallDaemon
        self.onUninstallDaemon = onUninstallDaemon
        self.isProxyConnected = isProxyConnected
        self.onKernelUpgraded = onKernelUpgraded
        self.onIPv6ModeChanged = onIPv6ModeChanged
        self.onHotkeysChanged = onHotkeysChanged
        self.onHotkeyRecordingChanged = onHotkeyRecordingChanged

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 428, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SFMBar 设置"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        buildUI()
        syncFromState()
        updateActiveTab(animate: false)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshDynamicStatus() {
        syncFromState()
    }

    func selectTab(_ index: Int) {
        guard index >= 0, index < tabSegment.segmentCount else { return }
        tabSegment.selectedSegment = index
        updateActiveTab(animate: false)
    }

    func windowWillClose(_ notification: Notification) {
        stopAllShortcutRecording()
    }

    private func stopAllShortcutRecording() {
        toggleHotkeyRecorder?.stopRecording()
        diagHotkeyRecorder?.stopRecording()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        tabSegment = NSSegmentedControl(labels: ["外观", "通用", "快捷键", "内核"], trackingMode: .selectOne, target: self, action: #selector(settingsTabChanged(_:)))
        tabSegment.selectedSegment = 0
        tabSegment.segmentDistribution = .fillEqually
        tabSegment.translatesAutoresizingMaskIntoConstraints = false

        // --- Tab 0: Appearance & Traffic ---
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

        let appearCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "图标样式", control: iconPopup),
            makeStyledDivider(),
            makeStyledRow(title: "流量指示", control: trafficStylePopup),
            makeStyledDivider(),
            makeStyledRow(title: "触发阈值", control: thresholdPopup),
            makeStyledDivider(),
            makeStyledRow(title: "网速样式", control: speedStylePopup),
            makeStyledDivider(),
            makeStyledRow(title: "效果预览", control: demoBtn)
        ]))
        let appearTitle = makeStyledSectionTitle("菜单栏外观与流量")
        appearPane = NSStackView(views: [appearTitle, appearCard])
        appearPane.orientation = .vertical
        appearPane.alignment = .leading
        appearPane.spacing = 6
        appearPane.translatesAutoresizingMaskIntoConstraints = false
        appearCard.widthAnchor.constraint(equalTo: appearPane.widthAnchor).isActive = true

        // --- Tab 1: General & Network ---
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

        autoFailoverSwitch = NSSwitch()
        autoFailoverSwitch.controlSize = .small
        autoFailoverSwitch.target = self
        autoFailoverSwitch.action = #selector(autoFailoverChanged(_:))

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

        let launchSubCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "开机自动启动", control: loginSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "启动时自动开启代理", control: autoStartProxySwitch),
            makeStyledDivider(),
            makeStyledRow(title: "自动更新订阅", control: autoUpdatePopup),
            makeStyledDivider(),
            makeStyledRow(title: "更新时自动优化配置", control: autoOptimizeSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "更新后自动重载代理", control: autoReloadSwitch)
        ]))
        dnsResetBtn = NSButton(title: "重置 DNS", target: self, action: #selector(resetDNSClicked(_:)))
        dnsResetBtn.bezelStyle = .rounded
        dnsResetBtn.controlSize = .small
        dnsResetBtn.toolTip = "清除并重新应用 SFMBar 的补充 DNS 配置，同时刷新系统 DNS 缓存"

        let netCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "网络切换时清理旧连接", control: flushNetworkSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "节点故障自动切换", control: autoFailoverSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "IPv6 策略", control: ipv6ModePopup),
            makeStyledDivider(),
            makeStyledRow(title: "测速地址", control: speedURLPopup),
            makeStyledDivider(),
            makeStyledRow(title: "DNS 配置", control: dnsResetBtn)
        ]))
        let genSec1 = makeStyledSectionTitle("启动与订阅")
        let genSec2 = makeStyledSectionTitle("网络与测速")
        generalPane = NSStackView(views: [genSec1, launchSubCard, genSec2, netCard])
        generalPane.orientation = .vertical
        generalPane.alignment = .leading
        generalPane.spacing = 6
        generalPane.setCustomSpacing(12, after: launchSubCard)
        generalPane.translatesAutoresizingMaskIntoConstraints = false
        launchSubCard.widthAnchor.constraint(equalTo: generalPane.widthAnchor).isActive = true
        netCard.widthAnchor.constraint(equalTo: generalPane.widthAnchor).isActive = true

        // --- Tab 2: Customizable Global Hotkeys ---
        hotkeysSwitch = NSSwitch()
        hotkeysSwitch.controlSize = .small
        hotkeysSwitch.target = self
        hotkeysSwitch.action = #selector(hotkeysSwitchChanged(_:))

        toggleHotkeyRecorder = ShortcutRecorderView()
        toggleHotkeyRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording { self?.diagHotkeyRecorder.stopRecording() }
            self?.onHotkeyRecordingChanged(recording)
        }
        toggleHotkeyRecorder.onShortcutChanged = { [weak self] next in
            guard let self = self else { return }
            if let next = next, next == AppSettings.shared.openDiagnosticsShortcut {
                AppSettings.shared.openDiagnosticsShortcut = nil
                self.diagHotkeyRecorder.shortcut = nil
                self.hotkeyHintLabel.stringValue = "与另一项重复，已自动清空原冲突快捷键"
            } else {
                self.hotkeyHintLabel.stringValue = "点击按钮后直接按下组合键，按 Esc 取消"
            }
            AppSettings.shared.toggleProxyShortcut = next
            self.onHotkeysChanged()
        }

        diagHotkeyRecorder = ShortcutRecorderView()
        diagHotkeyRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording { self?.toggleHotkeyRecorder.stopRecording() }
            self?.onHotkeyRecordingChanged(recording)
        }
        diagHotkeyRecorder.onShortcutChanged = { [weak self] next in
            guard let self = self else { return }
            if let next = next, next == AppSettings.shared.toggleProxyShortcut {
                AppSettings.shared.toggleProxyShortcut = nil
                self.toggleHotkeyRecorder.shortcut = nil
                self.hotkeyHintLabel.stringValue = "与另一项重复，已自动清空原冲突快捷键"
            } else {
                self.hotkeyHintLabel.stringValue = "点击按钮后直接按下组合键，按 Esc 取消"
            }
            AppSettings.shared.openDiagnosticsShortcut = next
            self.onHotkeysChanged()
        }

        hotkeyHintLabel = NSTextField(labelWithString: "点击按钮后直接按下组合键，按 Esc 取消")
        hotkeyHintLabel.font = NSFont.systemFont(ofSize: 11.5)
        hotkeyHintLabel.textColor = .secondaryLabelColor
        hotkeyHintLabel.lineBreakMode = .byTruncatingTail
        hotkeyHintLabel.translatesAutoresizingMaskIntoConstraints = false

        resetHotkeysBtn = NSButton(title: "恢复默认", target: self, action: #selector(resetHotkeysClicked(_:)))
        resetHotkeysBtn.bezelStyle = .rounded
        resetHotkeysBtn.controlSize = .small
        resetHotkeysBtn.translatesAutoresizingMaskIntoConstraints = false

        let hotkeyFooter = NSView()
        hotkeyFooter.translatesAutoresizingMaskIntoConstraints = false
        hotkeyFooter.addSubview(hotkeyHintLabel)
        hotkeyFooter.addSubview(resetHotkeysBtn)
        NSLayoutConstraint.activate([
            hotkeyFooter.heightAnchor.constraint(equalToConstant: 24),
            hotkeyHintLabel.leadingAnchor.constraint(equalTo: hotkeyFooter.leadingAnchor),
            hotkeyHintLabel.centerYAnchor.constraint(equalTo: hotkeyFooter.centerYAnchor),
            hotkeyHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: resetHotkeysBtn.leadingAnchor, constant: -8),
            resetHotkeysBtn.trailingAnchor.constraint(equalTo: hotkeyFooter.trailingAnchor),
            resetHotkeysBtn.centerYAnchor.constraint(equalTo: hotkeyFooter.centerYAnchor)
        ])

        let hotkeyCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "启用全局快捷键", control: hotkeysSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "开关代理", control: toggleHotkeyRecorder),
            makeStyledDivider(),
            makeStyledRow(title: "打开连接与诊断", control: diagHotkeyRecorder),
            makeStyledDivider(),
            hotkeyFooter
        ]))
        let hotkeySecTitle = makeStyledSectionTitle("全局快捷键 · 无需辅助功能权限")
        hotkeysPane = NSStackView(views: [hotkeySecTitle, hotkeyCard])
        hotkeysPane.orientation = .vertical
        hotkeysPane.alignment = .leading
        hotkeysPane.spacing = 6
        hotkeysPane.translatesAutoresizingMaskIntoConstraints = false
        hotkeyCard.widthAnchor.constraint(equalTo: hotkeysPane.widthAnchor).isActive = true

        // --- Tab 3: Native Kernel & About ---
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

        appVersionLabel = NSTextField(labelWithString: "")
        appVersionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .regular)
        appVersionLabel.textColor = .secondaryLabelColor

        appSpinner = NSProgressIndicator()
        appSpinner.style = .spinning
        appSpinner.controlSize = .small
        appSpinner.isDisplayedWhenStopped = false
        appSpinner.translatesAutoresizingMaskIntoConstraints = false
        appSpinner.widthAnchor.constraint(equalToConstant: 14).isActive = true
        appSpinner.heightAnchor.constraint(equalToConstant: 14).isActive = true

        appUpdateBtn = NSButton(title: "检查更新", target: self, action: #selector(appUpdateClicked(_:)))
        appUpdateBtn.bezelStyle = .rounded

        let rightAppVersion = NSStackView(views: [appVersionLabel, appSpinner, appUpdateBtn])
        rightAppVersion.orientation = .horizontal
        rightAppVersion.alignment = .centerY
        rightAppVersion.spacing = 8

        let kernelCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "原生内核服务", control: rightDaemon),
            makeStyledDivider(),
            makeStyledRow(title: "内核版本", control: rightVersion),
            makeStyledDivider(),
            makeStyledRow(title: "应用版本", control: rightAppVersion)
        ]))
        let kernelSecTitle = makeStyledSectionTitle("内核与版本")
        kernelPane = NSStackView(views: [kernelSecTitle, kernelCard])
        kernelPane.orientation = .vertical
        kernelPane.alignment = .leading
        kernelPane.spacing = 6
        kernelPane.translatesAutoresizingMaskIntoConstraints = false
        kernelCard.widthAnchor.constraint(equalTo: kernelPane.widthAnchor).isActive = true

        rootStack = NSStackView(views: [tabSegment, appearPane, generalPane, hotkeysPane, kernelPane])
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 14
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            tabSegment.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            appearPane.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            generalPane.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            hotkeysPane.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            kernelPane.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        ])
    }

    private func updateActiveTab(animate: Bool) {
        stopAllShortcutRecording()
        let seg = tabSegment.selectedSegment
        appearPane.isHidden = (seg != 0)
        generalPane.isHidden = (seg != 1)
        hotkeysPane.isHidden = (seg != 2)
        kernelPane.isHidden = (seg != 3)
        resizeToFit(animate: animate)
    }

    private func resizeToFit(animate: Bool) {
        guard let win = window, let contentView = win.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let targetContentHeight = max(230, ceil(rootStack.fittingSize.height + 34))
        let targetFrameSize = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 428, height: targetContentHeight)).size
        var frame = win.frame
        let dy = targetFrameSize.height - frame.size.height
        frame.origin.y -= dy
        frame.size = targetFrameSize
        win.setFrame(frame, display: true, animate: animate)
    }

    @objc private func settingsTabChanged(_ sender: NSSegmentedControl) {
        updateActiveTab(animate: true)
    }

    @objc private func resetHotkeysClicked(_ sender: NSButton) {
        stopAllShortcutRecording()
        AppSettings.shared.globalHotkeysEnabled = true
        AppSettings.shared.toggleProxyShortcut = .defaultToggleProxy
        AppSettings.shared.openDiagnosticsShortcut = .defaultOpenDiagnostics
        hotkeyHintLabel.stringValue = "已恢复默认快捷键 ⌥⌘P / ⌥⌘D"
        syncFromState()
        onHotkeysChanged()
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

        if let cached = cachedLoginItemEnabled {
            loginSwitch.state = cached ? .on : .off
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let enabled = self.isLoginItemEnabled()
            DispatchQueue.main.async {
                self.cachedLoginItemEnabled = enabled
                self.loginSwitch.state = enabled ? .on : .off
            }
        }
        autoStartProxySwitch.state = s.autoStartProxyOnLaunch ? .on : .off
        flushNetworkSwitch.state = s.flushOnNetworkChange ? .on : .off
        autoFailoverSwitch.state = s.autoFailover ? .on : .off
        hotkeysSwitch.state = s.globalHotkeysEnabled ? .on : .off
        toggleHotkeyRecorder.shortcut = s.toggleProxyShortcut
        diagHotkeyRecorder.shortcut = s.openDiagnosticsShortcut
        toggleHotkeyRecorder.isEnabled = s.globalHotkeysEnabled
        diagHotkeyRecorder.isEnabled = s.globalHotkeysEnabled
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
            if let cur = installedKernelVersion {
                applyKernelVersionUI(cur)
            } else {
                kernelVersionLabel.stringValue = "检测中…"
                kernelVersionLabel.textColor = .secondaryLabelColor
                kernelUpdateBtn.title = "检查更新"
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ver = SingBoxBackend.shared.currentKernelVersion()
                DispatchQueue.main.async {
                    guard let self = self, !self.isKernelBusy else { return }
                    self.installedKernelVersion = ver
                    self.applyKernelVersionUI(ver)
                }
            }
        }

        if !isAppUpdateBusy && availableAppReleaseURL == nil {
            appVersionLabel.stringValue = "v\(SingBoxBackend.shared.currentAppVersion())"
            appVersionLabel.textColor = .secondaryLabelColor
            appUpdateBtn.title = "检查更新"
        }
    }

    private func applyKernelVersionUI(_ ver: String?) {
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
        cachedLoginItemEnabled = enable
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

    @objc private func autoFailoverChanged(_ sender: NSSwitch) {
        AppSettings.shared.autoFailover = (sender.state == .on)
    }

    @objc private func hotkeysSwitchChanged(_ sender: NSSwitch) {
        let enabled = (sender.state == .on)
        AppSettings.shared.globalHotkeysEnabled = enabled
        toggleHotkeyRecorder.isEnabled = enabled
        diagHotkeyRecorder.isEnabled = enabled
        onHotkeysChanged()
    }

    @objc private func appUpdateClicked(_ sender: NSButton) {
        guard !isAppUpdateBusy else { return }
        if let url = availableAppReleaseURL {
            NSWorkspace.shared.open(url)
            return
        }
        isAppUpdateBusy = true
        appUpdateBtn.isEnabled = false
        appSpinner.startAnimation(nil)
        appVersionLabel.stringValue = "正在检查…"
        appVersionLabel.textColor = .secondaryLabelColor

        SingBoxBackend.shared.checkAppUpdate(preferProxy: isProxyConnected()) { [weak self] cur, latest, hasUpdate, releaseURL, err in
            guard let self = self else { return }
            self.isAppUpdateBusy = false
            self.appSpinner.stopAnimation(nil)
            self.appUpdateBtn.isEnabled = true

            if let err = err {
                self.appVersionLabel.stringValue = err
                self.appVersionLabel.textColor = .systemRed
                self.availableAppReleaseURL = URL(string: "https://github.com/beansiayo/SFMBar/releases/latest")
                self.appUpdateBtn.title = "前往 Releases"
                return
            }
            if hasUpdate, let latest = latest {
                self.availableAppReleaseURL = releaseURL
                self.appVersionLabel.stringValue = "v\(cur) → v\(latest)"
                self.appVersionLabel.textColor = .systemOrange
                self.appUpdateBtn.title = "前往下载"
            } else {
                self.availableAppReleaseURL = nil
                self.appVersionLabel.stringValue = "v\(cur) · 已是最新"
                self.appVersionLabel.textColor = .systemGreen
                self.appUpdateBtn.title = "检查更新"
            }
        }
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

    @objc private func resetDNSClicked(_ sender: NSButton) {
        guard dnsResetBtn.isEnabled else { return }
        dnsResetBtn.isEnabled = false
        dnsResetBtn.title = "重置中…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = SingBoxBackend.shared.ctl("reset-dns")
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.dnsResetBtn.isEnabled = true
                if res.ok {
                    self.dnsResetBtn.title = "已重置"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        guard let self = self, self.dnsResetBtn.title == "已重置" else { return }
                        self.dnsResetBtn.title = "重置 DNS"
                    }
                } else {
                    self.dnsResetBtn.title = "重置 DNS"
                    let alert = NSAlert()
                    alert.messageText = "重置 DNS 失败"
                    alert.informativeText = res.output.isEmpty ? "未知错误" : res.output
                    alert.alertStyle = .warning
                    alert.runModal()
                }
            }
        }
    }

    @objc private func previewClicked(_ sender: NSButton) { onPreviewDemo() }
    @objc private func installDaemonClicked(_ sender: NSButton) { onInstallDaemon() }
    @objc private func uninstallDaemonClicked(_ sender: NSButton) { onUninstallDaemon() }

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
    private var landingPane: NSStackView!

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
    private var directAppsField: NSTextField!
    private var proxyAppsField: NSTextField!
    private var rulesSpinner: NSProgressIndicator!
    private var rulesStatusLabel: NSTextField!
    private var saveRulesBtn: NSButton!
    private var isSavingRules = false

    // AI landing chain tab controls
    private var landingEnableSwitch: NSSwitch!
    private var landingProtoPopup: NSPopUpButton!
    private var landingServerField: NSTextField!
    private var landingPortField: NSTextField!
    private var landingUserRow: NSView!
    private var landingUserField: NSTextField!
    private var landingMethodRow: NSView!
    private var landingMethodField: NSTextField!
    private var landingPassRow: NSView!
    private var landingPassField: NSSecureTextField!
    private var landingUUIDRow: NSView!
    private var landingUUIDField: NSTextField!
    private var landingTLSRow: NSView!
    private var landingTLSSwitch: NSSwitch!
    private var landingSNIRow: NSView!
    private var landingSNIField: NSTextField!
    private var landingChainHintLabel: NSTextField!
    private var landingSpinner: NSProgressIndicator!
    private var landingStatusLabel: NSTextField!
    private var saveLandingBtn: NSButton!
    private var isSavingLanding = false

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
        reloadLandingFields()
        updateTopTab()
        updateAddFormMode()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshList() {
        reloadList()
        reloadRulesFields()
        reloadLandingFields()
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        topSegment = NSSegmentedControl(labels: ["配置列表", "自定义分流", "AI 链式落地"], trackingMode: .selectOne, target: self, action: #selector(topTabChanged(_:)))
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
        directScroll.heightAnchor.constraint(equalToConstant: 86).isActive = true

        directTextView = NSTextView()
        directTextView.isRichText = false
        directTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        directTextView.isAutomaticQuoteSubstitutionEnabled = false
        directTextView.isAutomaticDashSubstitutionEnabled = false
        directTextView.autoresizingMask = [.width]
        directScroll.documentView = directTextView

        let rSec2 = makeStyledSectionTitle("强制代理域名 · AI 域名自动走 AI 分组")
        let proxyScroll = NSScrollView()
        proxyScroll.hasVerticalScroller = true
        proxyScroll.borderType = .bezelBorder
        proxyScroll.translatesAutoresizingMaskIntoConstraints = false
        proxyScroll.heightAnchor.constraint(equalToConstant: 86).isActive = true

        proxyTextView = NSTextView()
        proxyTextView.isRichText = false
        proxyTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        proxyTextView.isAutomaticQuoteSubstitutionEnabled = false
        proxyTextView.isAutomaticDashSubstitutionEnabled = false
        proxyTextView.autoresizingMask = [.width]
        proxyScroll.documentView = proxyTextView

        let rSec3 = makeStyledSectionTitle("按应用与 CLI 进程分流 · AI 应用自动走 AI 分组")
        func makeFluidAppRow(title: String, field: NSTextField, button: NSButton) -> NSView {
            let row = NSView()
            row.translatesAutoresizingMaskIntoConstraints = false
            let lbl = NSTextField(labelWithString: title)
            lbl.font = NSFont.systemFont(ofSize: 13)
            lbl.textColor = .labelColor
            lbl.translatesAutoresizingMaskIntoConstraints = false
            field.translatesAutoresizingMaskIntoConstraints = false
            button.translatesAutoresizingMaskIntoConstraints = false
            lbl.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addSubview(lbl)
            row.addSubview(field)
            row.addSubview(button)
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
                lbl.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                lbl.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                field.leadingAnchor.constraint(equalTo: lbl.trailingAnchor, constant: 10),
                field.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                field.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -6),
                button.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                button.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])
            return row
        }

        directAppsField = NSTextField(string: "")
        directAppsField.placeholderString = "例如 WeChat, TencentMeeting, Feishu"
        directAppsField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        directAppsField.usesSingleLineMode = true
        directAppsField.cell?.isScrollable = true
        let pickDirectAppBtn = NSButton(title: "选择…", target: self, action: #selector(pickDirectAppClicked(_:)))
        pickDirectAppBtn.bezelStyle = .rounded
        pickDirectAppBtn.controlSize = .small
        let directAppRow = makeFluidAppRow(title: "强制直连应用", field: directAppsField, button: pickDirectAppBtn)

        proxyAppsField = NSTextField(string: "")
        proxyAppsField.placeholderString = "例如 Claude, Antigravity, claude, codex, agy"
        proxyAppsField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        proxyAppsField.usesSingleLineMode = true
        proxyAppsField.cell?.isScrollable = true
        let pickProxyAppBtn = NSButton(title: "选择…", target: self, action: #selector(pickProxyAppClicked(_:)))
        pickProxyAppBtn.bezelStyle = .rounded
        pickProxyAppBtn.controlSize = .small
        let proxyAppRow = makeFluidAppRow(title: "强制代理应用", field: proxyAppsField, button: pickProxyAppBtn)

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

        let presetBtn = NSButton(title: "AI 研发预设", target: self, action: #selector(applyAIDevPresetClicked(_:)))
        presetBtn.bezelStyle = .rounded
        presetBtn.translatesAutoresizingMaskIntoConstraints = false

        saveRulesBtn = NSButton(title: "保存并生效", target: self, action: #selector(saveRulesClicked(_:)))
        saveRulesBtn.bezelStyle = .rounded
        saveRulesBtn.translatesAutoresizingMaskIntoConstraints = false

        let rulesFooter = NSView()
        rulesFooter.translatesAutoresizingMaskIntoConstraints = false
        for v in [rulesSpinner!, rulesStatusLabel!, presetBtn, saveRulesBtn!] { rulesFooter.addSubview(v) }
        NSLayoutConstraint.activate([
            rulesFooter.heightAnchor.constraint(equalToConstant: 28),
            rulesSpinner.leadingAnchor.constraint(equalTo: rulesFooter.leadingAnchor),
            rulesSpinner.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor),
            rulesSpinner.widthAnchor.constraint(equalToConstant: 14),
            rulesSpinner.heightAnchor.constraint(equalToConstant: 14),
            rulesStatusLabel.leadingAnchor.constraint(equalTo: rulesSpinner.trailingAnchor, constant: 6),
            rulesStatusLabel.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor),
            rulesStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: presetBtn.leadingAnchor, constant: -8),
            presetBtn.trailingAnchor.constraint(equalTo: saveRulesBtn.leadingAnchor, constant: -8),
            presetBtn.centerYAnchor.constraint(equalTo: rulesFooter.centerYAnchor),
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
            rSec3,
            directAppRow,
            proxyAppRow,
            makeStyledDivider(),
            rulesFooter
        ]))

        rulesPane = NSStackView(views: [rulesCard])
        rulesPane.orientation = .vertical
        rulesPane.alignment = .leading
        rulesPane.spacing = 10
        rulesPane.translatesAutoresizingMaskIntoConstraints = false
        rulesCard.widthAnchor.constraint(equalTo: rulesPane.widthAnchor).isActive = true

        // --- Pane 2: AI Landing Chain ---
        landingEnableSwitch = NSSwitch()
        landingEnableSwitch.controlSize = .small
        landingEnableSwitch.target = self
        landingEnableSwitch.action = #selector(landingFormChanged(_:))

        landingProtoPopup = NSPopUpButton()
        landingProtoPopup.target = self
        landingProtoPopup.action = #selector(landingFormChanged(_:))
        for p in LandingProtocol.allCases { landingProtoPopup.addItem(withTitle: p.displayName) }
        landingProtoPopup.widthAnchor.constraint(equalToConstant: 180).isActive = true

        func makeLandingField(_ placeholder: String, width: CGFloat = 290) -> NSTextField {
            let tf = NSTextField(string: "")
            tf.placeholderString = placeholder
            tf.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            tf.usesSingleLineMode = true
            tf.cell?.isScrollable = true
            tf.widthAnchor.constraint(equalToConstant: width).isActive = true
            return tf
        }

        landingServerField = makeLandingField("例如 203.0.113.10 或 vps.example.com")
        landingPortField = makeLandingField("1080", width: 120)
        landingUserField = makeLandingField("可选")
        landingMethodField = makeLandingField("aes-256-gcm")

        landingPassField = NSSecureTextField(string: "")
        landingPassField.placeholderString = "输入密码"
        landingPassField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        landingPassField.usesSingleLineMode = true
        landingPassField.cell?.isScrollable = true
        landingPassField.widthAnchor.constraint(equalToConstant: 290).isActive = true

        landingUUIDField = makeLandingField("xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx")

        landingTLSSwitch = NSSwitch()
        landingTLSSwitch.controlSize = .small
        landingTLSSwitch.target = self
        landingTLSSwitch.action = #selector(landingFormChanged(_:))

        landingSNIField = makeLandingField("留空默认使用服务器地址")

        landingUserRow = makeStyledRow(title: "用户名", control: landingUserField)
        landingMethodRow = makeStyledRow(title: "加密方式", control: landingMethodField)
        landingPassRow = makeStyledRow(title: "密码", control: landingPassField)
        landingUUIDRow = makeStyledRow(title: "UUID", control: landingUUIDField)
        landingTLSRow = makeStyledRow(title: "启用 TLS", control: landingTLSSwitch)
        landingSNIRow = makeStyledRow(title: "SNI 域名", control: landingSNIField)

        landingChainHintLabel = NSTextField(labelWithString: "转发链路：本机 → 当前代理中转 → 干净落地 IP → AI 平台")
        landingChainHintLabel.font = NSFont.systemFont(ofSize: 11.5)
        landingChainHintLabel.textColor = .secondaryLabelColor
        landingChainHintLabel.lineBreakMode = .byTruncatingTail

        landingSpinner = NSProgressIndicator()
        landingSpinner.style = .spinning
        landingSpinner.controlSize = .small
        landingSpinner.isDisplayedWhenStopped = false
        landingSpinner.translatesAutoresizingMaskIntoConstraints = false

        landingStatusLabel = NSTextField(labelWithString: "仅作用于 AI 网站分组，不影响日常网页与下载")
        landingStatusLabel.font = NSFont.systemFont(ofSize: 12)
        landingStatusLabel.textColor = .secondaryLabelColor
        landingStatusLabel.lineBreakMode = .byTruncatingTail
        landingStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        saveLandingBtn = NSButton(title: "保存并生效", target: self, action: #selector(saveLandingClicked(_:)))
        saveLandingBtn.bezelStyle = .rounded
        saveLandingBtn.translatesAutoresizingMaskIntoConstraints = false

        let landingFooter = NSView()
        landingFooter.translatesAutoresizingMaskIntoConstraints = false
        for v in [landingSpinner!, landingStatusLabel!, saveLandingBtn!] { landingFooter.addSubview(v) }
        NSLayoutConstraint.activate([
            landingFooter.heightAnchor.constraint(equalToConstant: 28),
            landingSpinner.leadingAnchor.constraint(equalTo: landingFooter.leadingAnchor),
            landingSpinner.centerYAnchor.constraint(equalTo: landingFooter.centerYAnchor),
            landingSpinner.widthAnchor.constraint(equalToConstant: 14),
            landingSpinner.heightAnchor.constraint(equalToConstant: 14),
            landingStatusLabel.leadingAnchor.constraint(equalTo: landingSpinner.trailingAnchor, constant: 6),
            landingStatusLabel.centerYAnchor.constraint(equalTo: landingFooter.centerYAnchor),
            landingStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: saveLandingBtn.leadingAnchor, constant: -8),
            saveLandingBtn.trailingAnchor.constraint(equalTo: landingFooter.trailingAnchor),
            saveLandingBtn.centerYAnchor.constraint(equalTo: landingFooter.centerYAnchor)
        ])

        let landingCard = makeStyledCard(wrapping: makeStyledVerticalList([
            makeStyledRow(title: "启用 AI 链式落地", control: landingEnableSwitch),
            makeStyledDivider(),
            makeStyledRow(title: "落地协议", control: landingProtoPopup),
            makeStyledRow(title: "服务器地址", control: landingServerField),
            makeStyledRow(title: "端口", control: landingPortField),
            landingUserRow,
            landingMethodRow,
            landingPassRow,
            landingUUIDRow,
            landingTLSRow,
            landingSNIRow,
            makeStyledDivider(),
            landingChainHintLabel,
            landingFooter
        ]))

        landingPane = NSStackView(views: [landingCard])
        landingPane.orientation = .vertical
        landingPane.alignment = .leading
        landingPane.spacing = 10
        landingPane.translatesAutoresizingMaskIntoConstraints = false
        landingCard.widthAnchor.constraint(equalTo: landingPane.widthAnchor).isActive = true

        let root = NSStackView(views: [topSegment, profilesPane, rulesPane, landingPane])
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
            rulesPane.widthAnchor.constraint(equalTo: root.widthAnchor),
            landingPane.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
    }

    private func updateTopTab() {
        let seg = topSegment.selectedSegment
        profilesPane.isHidden = (seg != 0)
        rulesPane.isHidden = (seg != 1)
        landingPane.isHidden = (seg != 2)
        resizeWindowToFit()
    }

    @objc private func topTabChanged(_ sender: NSSegmentedControl) {
        updateTopTab()
    }

    private func reloadRulesFields() {
        directTextView.string = AppSettings.shared.customDirectDomains.joined(separator: "\n")
        proxyTextView.string = AppSettings.shared.customProxyDomains.joined(separator: "\n")
        directAppsField.stringValue = AppSettings.shared.customDirectApps.joined(separator: ", ")
        proxyAppsField.stringValue = AppSettings.shared.customProxyApps.joined(separator: ", ")
    }

    private func parseProcessNames(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let seps = CharacterSet.newlines.union(CharacterSet(charactersIn: ",;"))
        for token in raw.components(separatedBy: seps) {
            let p = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty && !seen.contains(p) {
                seen.insert(p)
                out.append(p)
            }
        }
        return out
    }

    private var pendingAppPickerTargetIsProxy = false

    private func showAppAndCLIPickerMenu(from button: NSButton, isProxy: Bool) {
        pendingAppPickerTargetIsProxy = isProxy
        let menu = NSMenu()

        let pickApp = NSMenuItem(title: "选择桌面应用 (.app)…", action: #selector(pickAppBundleAction(_:)), keyEquivalent: "")
        pickApp.target = self
        menu.addItem(pickApp)

        let pickCLI = NSMenuItem(title: "选择 CLI 可执行文件…", action: #selector(pickCLIBinaryAction(_:)), keyEquivalent: "")
        pickCLI.target = self
        menu.addItem(pickCLI)

        menu.addItem(.separator())

        // Common presets submenu
        let commonTitle = isProxy ? "常用 AI 应用与 CLI" : "常用国内直连应用"
        let commonItem = NSMenuItem(title: commonTitle, action: nil, keyEquivalent: "")
        let commonSub = NSMenu()
        let groups: [[String]] = isProxy
            ? [["Claude", "ChatGPT", "Cursor", "Antigravity", "Codex"], ["claude", "codex", "agy", "gemini", "gh", "uv"]]
            : [["WeChat", "TencentMeeting", "Feishu", "DingTalk", "QQ", "Thunder", "BaiduNetdisk"]]
        for (gIdx, grp) in groups.enumerated() {
            if gIdx > 0 { commonSub.addItem(.separator()) }
            for name in grp {
                let it = NSMenuItem(title: name, action: #selector(insertPickedProcessAction(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = name
                commonSub.addItem(it)
            }
        }
        commonItem.submenu = commonSub
        menu.addItem(commonItem)

        // Running apps & CLI processes submenu
        let runningItem = NSMenuItem(title: "从当前运行进程选择", action: nil, keyEquivalent: "")
        let runningSub = NSMenu()
        let runningProcs = listNotableRunningProcesses()
        if runningProcs.isEmpty {
            let empty = NSMenuItem(title: "暂无可选进程", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            runningSub.addItem(empty)
        } else {
            for name in runningProcs {
                let it = NSMenuItem(title: name, action: #selector(insertPickedProcessAction(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = name
                runningSub.addItem(it)
            }
        }
        runningItem.submenu = runningSub
        menu.addItem(runningItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    private func listNotableRunningProcesses() -> [String] {
        var names = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let url = app.bundleURL else { continue }
            if let exec = Bundle(url: url)?.infoDictionary?["CFBundleExecutable"] as? String, !exec.isEmpty {
                names.insert(exec)
            } else {
                names.insert(url.deletingPathExtension().lastPathComponent)
            }
        }
        // Also detect active common CLI binaries running under current user
        let knownCLIs: Set<String> = ["claude", "codex", "agy", "gemini", "gh", "git", "uv", "pip", "brew", "curl", "python3", "node", "go", "cargo", "npm", "pnpm", "bun"]
        let psOut = SingBoxBackend.shared.runProcess("/bin/ps", args: ["-u", NSUserName(), "-o", "comm="]).stdout
        for line in psOut.split(separator: "\n") {
            let base = URL(fileURLWithPath: String(line).trimmingCharacters(in: .whitespacesAndNewlines)).lastPathComponent
            if knownCLIs.contains(base) {
                names.insert(base)
            }
        }
        names.remove("SFMBar")
        names.remove("Finder")
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func appendPickedProcessName(_ name: String) {
        let field = pendingAppPickerTargetIsProxy ? proxyAppsField! : directAppsField!
        let merged = parseProcessNames(field.stringValue + ", " + name)
        field.stringValue = merged.joined(separator: ", ")
    }

    @objc private func insertPickedProcessAction(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, !name.isEmpty else { return }
        appendPickedProcessName(name)
    }

    @objc private func pickAppBundleAction(_ sender: Any) {
        let panel = NSOpenPanel()
        panel.title = "选择桌面应用 (.app)"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let bundle = Bundle(url: url),
           let exec = bundle.infoDictionary?["CFBundleExecutable"] as? String,
           !exec.isEmpty {
            appendPickedProcessName(exec)
        } else {
            appendPickedProcessName(url.deletingPathExtension().lastPathComponent)
        }
    }

    @objc private func pickCLIBinaryAction(_ sender: Any) {
        let panel = NSOpenPanel()
        panel.title = "选择 CLI 可执行文件"
        let defaultDir = FileManager.default.fileExists(atPath: "/opt/homebrew/bin")
            ? "/opt/homebrew/bin"
            : "/usr/local/bin"
        panel.directoryURL = URL(fileURLWithPath: defaultDir)
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.lastPathComponent
        if !name.isEmpty {
            appendPickedProcessName(name)
        }
    }

    @objc private func pickDirectAppClicked(_ sender: NSButton) {
        showAppAndCLIPickerMenu(from: sender, isProxy: false)
    }

    @objc private func pickProxyAppClicked(_ sender: NSButton) {
        showAppAndCLIPickerMenu(from: sender, isProxy: true)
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

    @objc private func applyAIDevPresetClicked(_ sender: NSButton) {
        let presetDirect = ["deepseek.com", "moonshot.cn", "bigmodel.cn", "volcengine.com", "feishu.cn"]
        let presetProxy = ["github.com", "huggingface.co"]
        let presetDirectApps = ["WeChat", "TencentMeeting", "Feishu", "DingTalk"]
        let presetProxyApps = ["Claude", "ChatGPT", "Cursor", "Antigravity", "Codex", "claude", "codex", "agy", "gemini"]
        let mergedDirect = parseDomains(directTextView.string + "\n" + presetDirect.joined(separator: "\n"))
        let mergedProxy = parseDomains(proxyTextView.string + "\n" + presetProxy.joined(separator: "\n"))
        let mergedDirectApps = parseProcessNames(directAppsField.stringValue + ", " + presetDirectApps.joined(separator: ", "))
        let mergedProxyApps = parseProcessNames(proxyAppsField.stringValue + ", " + presetProxyApps.joined(separator: ", "))
        directTextView.string = mergedDirect.joined(separator: "\n")
        proxyTextView.string = mergedProxy.joined(separator: "\n")
        directAppsField.stringValue = mergedDirectApps.joined(separator: ", ")
        proxyAppsField.stringValue = mergedProxyApps.joined(separator: ", ")
        rulesStatusLabel.stringValue = "已填入 AI 研发预设 · AI 应用自动走 AI 分组，点击保存生效"
        rulesStatusLabel.textColor = .secondaryLabelColor
    }

    private func reloadLandingFields() {
        let c = AppSettings.shared.landingProxy
        landingEnableSwitch.state = c.enabled ? .on : .off
        if let idx = LandingProtocol.allCases.firstIndex(of: c.proto) {
            landingProtoPopup.selectItem(at: idx)
        }
        landingServerField.stringValue = c.server
        landingPortField.stringValue = c.port > 0 ? "\(c.port)" : ""
        landingUserField.stringValue = c.username
        landingMethodField.stringValue = c.method.isEmpty ? "aes-256-gcm" : c.method
        landingPassField.stringValue = c.password
        landingUUIDField.stringValue = c.uuid
        landingTLSSwitch.state = c.tlsEnabled ? .on : .off
        landingSNIField.stringValue = c.sni
        updateLandingFieldVisibility()
    }

    private func updateLandingFieldVisibility() {
        let idx = max(0, landingProtoPopup.indexOfSelectedItem)
        let proto = idx < LandingProtocol.allCases.count ? LandingProtocol.allCases[idx] : .socks5
        let isSocksOrHTTP = (proto == .socks5 || proto == .http)
        let isSS = (proto == .shadowsocks)
        let isVLESS = (proto == .vless)
        let supportsTLS = (proto == .http || proto == .vless)

        landingUserRow.isHidden = !isSocksOrHTTP
        landingMethodRow.isHidden = !isSS
        landingPassRow.isHidden = !(isSocksOrHTTP || isSS)
        landingUUIDRow.isHidden = !isVLESS
        landingTLSRow.isHidden = !supportsTLS
        landingSNIRow.isHidden = !(supportsTLS && landingTLSSwitch.state == .on)
        resizeWindowToFit()
    }

    @objc private func landingFormChanged(_ sender: Any) {
        updateLandingFieldVisibility()
    }

    @objc private func saveLandingClicked(_ sender: NSButton) {
        guard !isSavingLanding else { return }
        let idx = max(0, landingProtoPopup.indexOfSelectedItem)
        let proto = idx < LandingProtocol.allCases.count ? LandingProtocol.allCases[idx] : .socks5
        let cfg = LandingProxyConfig(
            enabled: landingEnableSwitch.state == .on,
            proto: proto,
            server: landingServerField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(landingPortField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
            username: landingUserField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            password: landingPassField.stringValue,
            method: landingMethodField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            uuid: landingUUIDField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            tlsEnabled: landingTLSSwitch.state == .on,
            sni: landingSNIField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        isSavingLanding = true
        saveLandingBtn.isEnabled = false
        landingSpinner.startAnimation(nil)
        landingStatusLabel.stringValue = "正在校验并应用链式配置…"
        landingStatusLabel.textColor = .secondaryLabelColor

        SingBoxBackend.shared.saveAndValidateLandingProxy(cfg) { [weak self] ok, msg in
            guard let self = self else { return }
            self.isSavingLanding = false
            self.landingSpinner.stopAnimation(nil)
            self.saveLandingBtn.isEnabled = true
            self.landingStatusLabel.stringValue = msg
            self.landingStatusLabel.textColor = ok ? .systemGreen : .systemRed
            if ok {
                self.onProfilesChanged(true)
            }
        }
    }

    @objc private func saveRulesClicked(_ sender: NSButton) {
        guard !isSavingRules else { return }
        let direct = parseDomains(directTextView.string)
        let proxy = parseDomains(proxyTextView.string)
        let directApps = parseProcessNames(directAppsField.stringValue)
        let proxyApps = parseProcessNames(proxyAppsField.stringValue)
        isSavingRules = true
        saveRulesBtn.isEnabled = false
        rulesSpinner.startAnimation(nil)
        rulesStatusLabel.stringValue = "正在校验并应用规则…"
        rulesStatusLabel.textColor = .secondaryLabelColor

        SingBoxBackend.shared.saveAndApplyCustomRules(
            directDomains: direct,
            proxyDomains: proxy,
            directApps: directApps,
            proxyApps: proxyApps
        ) { [weak self] ok, msg in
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
