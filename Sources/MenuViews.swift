import Cocoa
import Foundation

// MARK: - Custom Inline Menu Row & Shared Hover Coordinator

protocol HoverableMenuRow: AnyObject {
    func setHoverState(_ hovered: Bool)
}

private var menuHoverCoordinatorAssocKey: UInt8 = 0

final class MenuHoverCoordinator: NSObject, NSMenuDelegate {
    weak var activeRow: HoverableMenuRow?

    static func attach(to menu: NSMenu) -> MenuHoverCoordinator {
        let coord = MenuHoverCoordinator()
        menu.delegate = coord
        objc_setAssociatedObject(menu, &menuHoverCoordinatorAssocKey, coord, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return coord
    }

    func setActive(_ row: HoverableMenuRow?) {
        if activeRow === row { return }
        activeRow?.setHoverState(false)
        activeRow = row
        row?.setHoverState(true)
    }

    func clearIfActive(_ row: HoverableMenuRow) {
        if activeRow === row {
            setActive(nil)
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if let row = item?.view as? HoverableMenuRow {
            setActive(row)
        } else {
            setActive(nil)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        setActive(nil)
    }
}

final class MenuLinkRowView: NSView, HoverableMenuRow {
    private let label: NSTextField
    private var isHovered = false
    private weak var hoverCoordinator: MenuHoverCoordinator?
    private let onClick: () -> Void

    init(
        title: String,
        width: CGFloat,
        hoverCoordinator: MenuHoverCoordinator? = nil,
        onClick: @escaping () -> Void
    ) {
        self.label = NSTextField(labelWithString: title)
        self.hoverCoordinator = hoverCoordinator
        self.onClick = onClick
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        autoresizingMask = [.width]
        wantsLayer = true

        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 29),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    func setHoverState(_ hovered: Bool) {
        if isHovered == hovered { return }
        isHovered = hovered
        label.textColor = hovered ? .white : .labelColor
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
    }

    override func mouseExited(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.clearIfActive(self) } else { setHoverState(false) }
    }

    override func mouseUp(with event: NSEvent) {
        enclosingMenuItem?.menu?.cancelTracking()
        DispatchQueue.main.async { [onClick] in
            onClick()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isHovered {
            let pill = bounds.insetBy(dx: 5, dy: 1)
            let path = NSBezierPath(roundedRect: pill, xRadius: 4.5, yRadius: 4.5)
            NSColor.controlAccentColor.setFill()
            path.fill()
        }
    }
}

final class InlineActionRowView: NSView, HoverableMenuRow {
    private let idleTitle: String
    private let busyTitle: String
    private let checkLabel = NSTextField(labelWithString: "✓")
    private let label: NSTextField
    private let rightLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var isHovered = false
    private var isBusy = false
    private weak var hoverCoordinator: MenuHoverCoordinator?
    private let onTrigger: (@escaping (String?, String?) -> Void) -> Void

    init(
        title: String,
        busyTitle: String,
        rightSubtitle: String? = nil,
        checked: Bool = false,
        width: CGFloat,
        hoverCoordinator: MenuHoverCoordinator? = nil,
        onTrigger: @escaping (@escaping (String?, String?) -> Void) -> Void
    ) {
        self.idleTitle = title
        self.busyTitle = busyTitle
        self.label = NSTextField(labelWithString: title)
        self.hoverCoordinator = hoverCoordinator
        self.onTrigger = onTrigger
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        autoresizingMask = [.width]
        wantsLayer = true

        checkLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        checkLabel.textColor = .labelColor
        checkLabel.isHidden = !checked
        checkLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkLabel)

        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        rightLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        rightLabel.textColor = .secondaryLabelColor
        rightLabel.alignment = .right
        rightLabel.stringValue = rightSubtitle ?? ""
        rightLabel.isHidden = (rightSubtitle == nil || rightSubtitle!.isEmpty)
        rightLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rightLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)

        NSLayoutConstraint.activate([
            checkLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            checkLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 29),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: rightLabel.leadingAnchor, constant: -8),
            rightLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 14),
            spinner.heightAnchor.constraint(equalToConstant: 14)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    func setHoverState(_ hovered: Bool) {
        if isHovered == hovered { return }
        isHovered = hovered
        updateAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
    }

    override func mouseExited(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.clearIfActive(self) } else { setHoverState(false) }
    }

    override func mouseUp(with event: NSEvent) {
        guard !isBusy else { return }
        isBusy = true
        label.stringValue = busyTitle
        rightLabel.isHidden = true
        spinner.startAnimation(nil)
        updateAppearance()

        onTrigger { [weak self] transientMsg, updatedRightSubtitle in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.spinner.stopAnimation(nil)
                if let newSub = updatedRightSubtitle {
                    self.rightLabel.stringValue = newSub
                }
                if let msg = transientMsg, !msg.isEmpty {
                    self.label.stringValue = msg
                    self.rightLabel.isHidden = true
                    self.updateAppearance()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                        guard let self = self else { return }
                        self.isBusy = false
                        self.label.stringValue = self.idleTitle
                        self.rightLabel.isHidden = self.rightLabel.stringValue.isEmpty
                        self.updateAppearance()
                    }
                } else {
                    self.isBusy = false
                    self.label.stringValue = self.idleTitle
                    self.rightLabel.isHidden = self.rightLabel.stringValue.isEmpty
                    self.updateAppearance()
                }
            }
        }
    }

    func setRightSubtitle(_ text: String) {
        rightLabel.stringValue = text
        if !isBusy {
            rightLabel.isHidden = text.isEmpty
        }
    }

    func setChecked(_ checked: Bool) {
        checkLabel.isHidden = !checked
    }

    private func updateAppearance() {
        checkLabel.textColor = isHovered ? .white : .labelColor
        label.textColor = isHovered ? .white : (isBusy ? .secondaryLabelColor : .labelColor)
        rightLabel.textColor = isHovered ? NSColor.white.withAlphaComponent(0.85) : .secondaryLabelColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isHovered {
            let pill = bounds.insetBy(dx: 5, dy: 1)
            let path = NSBezierPath(roundedRect: pill, xRadius: 4.5, yRadius: 4.5)
            NSColor.controlAccentColor.setFill()
            path.fill()
        }
    }
}

final class ProfileCardRowView: NSView, HoverableMenuRow {
    private let idleTitle: String
    private let busyTitle: String
    private let checkLabel = NSTextField(labelWithString: "✓")
    private let titleLabel: NSTextField
    private let rightLabel = NSTextField(labelWithString: "")
    private let switchSpinner = NSProgressIndicator()

    private let usageLabel = NSTextField(labelWithString: "")
    private let refreshIconView = NSImageView()
    private let usageSpinner = NSProgressIndicator()

    private var usage: SubscriptionUsageInfo?
    private var isHovered = false
    private var isRefreshHovered = false
    private var isSwitching = false
    private var isRefreshingUsage = false
    private weak var hoverCoordinator: MenuHoverCoordinator?

    private let onSelectProfile: (@escaping (String?, String?) -> Void) -> Void
    private let onRefreshUsage: (@escaping (SubscriptionUsageInfo?, String?) -> Void) -> Void

    private var refreshHitRect: NSRect {
        refreshIconView.frame.insetBy(dx: -4, dy: -4)
    }

    init(
        title: String,
        busyTitle: String,
        rightSubtitle: String? = nil,
        checked: Bool = false,
        usage: SubscriptionUsageInfo?,
        width: CGFloat,
        hoverCoordinator: MenuHoverCoordinator? = nil,
        onSelectProfile: @escaping (@escaping (String?, String?) -> Void) -> Void,
        onRefreshUsage: @escaping (@escaping (SubscriptionUsageInfo?, String?) -> Void) -> Void
    ) {
        self.idleTitle = title
        self.busyTitle = busyTitle
        self.titleLabel = NSTextField(labelWithString: title)
        self.usage = usage
        self.hoverCoordinator = hoverCoordinator
        self.onSelectProfile = onSelectProfile
        self.onRefreshUsage = onRefreshUsage
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 48))
        autoresizingMask = [.width]
        wantsLayer = true

        checkLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        checkLabel.isHidden = !checked
        checkLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(checkLabel)

        titleLabel.font = NSFont.menuFont(ofSize: 0)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        rightLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        rightLabel.alignment = .right
        rightLabel.stringValue = rightSubtitle ?? ""
        rightLabel.isHidden = (rightSubtitle == nil || rightSubtitle!.isEmpty)
        rightLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rightLabel)

        switchSpinner.style = .spinning
        switchSpinner.controlSize = .small
        switchSpinner.isDisplayedWhenStopped = false
        switchSpinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(switchSpinner)

        usageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
        usageLabel.lineBreakMode = .byTruncatingTail
        usageLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(usageLabel)

        let symCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        let sym = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "刷新用量")?
            .withSymbolConfiguration(symCfg)
        sym?.isTemplate = true
        refreshIconView.image = sym
        refreshIconView.imageScaling = .scaleNone
        refreshIconView.toolTip = "刷新剩余流量"
        refreshIconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(refreshIconView)

        usageSpinner.style = .spinning
        usageSpinner.controlSize = .mini
        usageSpinner.isDisplayedWhenStopped = false
        usageSpinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(usageSpinner)

        NSLayoutConstraint.activate([
            checkLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            checkLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 29),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightLabel.leadingAnchor, constant: -8),

            rightLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            switchSpinner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            switchSpinner.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            switchSpinner.widthAnchor.constraint(equalToConstant: 13),
            switchSpinner.heightAnchor.constraint(equalToConstant: 13),

            usageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 29),
            usageLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            usageLabel.trailingAnchor.constraint(lessThanOrEqualTo: refreshIconView.leadingAnchor, constant: -6),

            refreshIconView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            refreshIconView.centerYAnchor.constraint(equalTo: usageLabel.centerYAnchor),
            refreshIconView.widthAnchor.constraint(equalToConstant: 16),
            refreshIconView.heightAnchor.constraint(equalToConstant: 16),

            usageSpinner.centerXAnchor.constraint(equalTo: refreshIconView.centerXAnchor),
            usageSpinner.centerYAnchor.constraint(equalTo: refreshIconView.centerYAnchor),
            usageSpinner.widthAnchor.constraint(equalToConstant: 12),
            usageSpinner.heightAnchor.constraint(equalToConstant: 12)
        ])

        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setChecked(_ checked: Bool) {
        checkLabel.isHidden = !checked
    }

    func setRightSubtitle(_ text: String) {
        rightLabel.stringValue = text
        if !isSwitching {
            rightLabel.isHidden = text.isEmpty
        }
    }

    func setUsage(_ info: SubscriptionUsageInfo?) {
        self.usage = info
        if !isRefreshingUsage {
            refreshAppearance()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    func setHoverState(_ hovered: Bool) {
        if isHovered == hovered && !hovered && !isRefreshHovered { return }
        isHovered = hovered
        if !hovered { isRefreshHovered = false }
        refreshAppearance()
    }

    private func updateRefreshHover(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let overBtn = refreshHitRect.contains(pt)
        if overBtn != isRefreshHovered {
            isRefreshHovered = overBtn
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
        updateRefreshHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        if let coord = hoverCoordinator { coord.setActive(self) } else { setHoverState(true) }
        updateRefreshHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        isRefreshHovered = false
        if let coord = hoverCoordinator { coord.clearIfActive(self) } else { setHoverState(false) }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if refreshHitRect.contains(pt) {
            triggerUsageRefresh()
            return
        }
        triggerProfileSwitch()
    }

    private func triggerUsageRefresh() {
        guard !isRefreshingUsage else { return }
        isRefreshingUsage = true
        usageLabel.stringValue = "查询流量中…"
        refreshIconView.isHidden = true
        usageSpinner.startAnimation(nil)
        refreshAppearance()

        onRefreshUsage { [weak self] info, errMsg in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.usageSpinner.stopAnimation(nil)
                self.refreshIconView.isHidden = false
                if let info = info {
                    self.usage = info
                    self.isRefreshingUsage = false
                    self.refreshAppearance()
                } else {
                    self.usageLabel.stringValue = errMsg ?? "查询失败"
                    self.refreshAppearance()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        guard let self = self else { return }
                        self.isRefreshingUsage = false
                        self.refreshAppearance()
                    }
                }
            }
        }
    }

    private func triggerProfileSwitch() {
        guard !isSwitching else { return }
        isSwitching = true
        titleLabel.stringValue = busyTitle
        rightLabel.isHidden = true
        switchSpinner.startAnimation(nil)
        refreshAppearance()

        onSelectProfile { [weak self] transientMsg, updatedRightSubtitle in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.switchSpinner.stopAnimation(nil)
                if let newSub = updatedRightSubtitle {
                    self.rightLabel.stringValue = newSub
                }
                if let msg = transientMsg, !msg.isEmpty {
                    self.titleLabel.stringValue = msg
                    self.rightLabel.isHidden = true
                    self.refreshAppearance()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                        guard let self = self else { return }
                        self.isSwitching = false
                        self.titleLabel.stringValue = self.idleTitle
                        self.rightLabel.isHidden = self.rightLabel.stringValue.isEmpty
                        self.refreshAppearance()
                    }
                } else {
                    self.isSwitching = false
                    self.titleLabel.stringValue = self.idleTitle
                    self.rightLabel.isHidden = self.rightLabel.stringValue.isEmpty
                    self.refreshAppearance()
                }
            }
        }
    }

    private func refreshAppearance() {
        if !isRefreshingUsage {
            usageLabel.stringValue = usage?.summaryText ?? "点击右侧刷新查看流量"
        }
        checkLabel.textColor = isHovered ? .white : .labelColor
        titleLabel.textColor = isHovered ? .white : (isSwitching ? .secondaryLabelColor : .labelColor)
        rightLabel.textColor = isHovered ? NSColor.white.withAlphaComponent(0.85) : .secondaryLabelColor
        usageLabel.textColor = isHovered
            ? NSColor.white.withAlphaComponent(0.88)
            : (usage != nil ? .secondaryLabelColor : .tertiaryLabelColor)
        refreshIconView.contentTintColor = isHovered
            ? NSColor.white.withAlphaComponent(0.92)
            : .secondaryLabelColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isHovered {
            let pill = bounds.insetBy(dx: 5, dy: 1)
            let path = NSBezierPath(roundedRect: pill, xRadius: 5.5, yRadius: 5.5)
            NSColor.controlAccentColor.setFill()
            path.fill()
        }

        if isRefreshHovered && !isRefreshingUsage {
            let btnBg = NSRect(x: refreshIconView.frame.midX - 9, y: refreshIconView.frame.midY - 9, width: 18, height: 18)
            let circle = NSBezierPath(ovalIn: btnBg)
            let tint = isHovered
                ? NSColor.white.withAlphaComponent(0.24)
                : NSColor.labelColor.withAlphaComponent(0.10)
            tint.setFill()
            circle.fill()
        }

        if let u = usage, u.total > 0 {
            let barX: CGFloat = 29
            let barW = max(20, bounds.width - barX - 14)
            let barH: CGFloat = 2.5
            let barY: CGFloat = 6.0
            let trackRect = NSRect(x: barX, y: barY, width: barW, height: barH)
            let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: barH / 2, yRadius: barH / 2)
            let trackColor = isHovered
                ? NSColor.white.withAlphaComponent(0.28)
                : NSColor.labelColor.withAlphaComponent(0.12)
            trackColor.setFill()
            trackPath.fill()

            let frac = CGFloat(u.usedFraction)
            let fillW = frac > 0 ? max(barH, barW * frac) : 0
            if fillW > 0 {
                let fillRect = NSRect(x: barX, y: barY, width: fillW, height: barH)
                let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: barH / 2, yRadius: barH / 2)
                let fillColor: NSColor
                if isHovered {
                    fillColor = NSColor.white.withAlphaComponent(0.92)
                } else if u.usedFraction >= 0.9 {
                    fillColor = .systemRed
                } else if u.usedFraction >= 0.8 {
                    fillColor = .systemOrange
                } else {
                    fillColor = .controlAccentColor
                }
                fillColor.setFill()
                fillPath.fill()
            }
        }
    }
}
