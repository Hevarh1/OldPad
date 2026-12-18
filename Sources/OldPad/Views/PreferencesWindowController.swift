import AppKit
import ServiceManagement

/// Modern macOS System Settings-style Preferences window (grouped translucent cards, hairline dividers, SF Symbol badges).
final class PreferencesWindowController: NSWindowController {
    private let settings = AppSettings.shared

    private let appIconView = NSImageView()
    private let gridPopup = NSPopUpButton()
    private let showLabelsSwitch = NSSwitch()
    private let showBadgesSwitch = NSSwitch()
    private let hotkeyPopup = NSPopUpButton()
    private let hotkeyStatusLabel = NSTextField(labelWithString: "")
    private let hotCornerPopup = NSPopUpButton()
    private let pinchSwitch = NSSwitch()
    private let blurSlider = NSSlider(value: 76.8, minValue: 12, maxValue: 84, target: nil, action: nil)
    private let dimSlider = NSSlider(value: 0.54, minValue: 0.0, maxValue: 0.60, target: nil, action: nil)
    private let loginSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()

    var onResetLayout: (() -> Void)?

    convenience init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 492, height: 704),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = ""
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.center()
        win.isReleasedWhenClosed = false
        self.init(window: win)
        buildUI()
        syncFromSettings()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let bg = NSVisualEffectView()
        bg.material = .sidebar
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bg)
        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bg.topAnchor.constraint(equalTo: content.topAnchor),
            bg.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 32, left: 24, bottom: 22, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            root.topAnchor.constraint(equalTo: bg.topAnchor),
            root.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
        ])

        // Header
        appIconView.image = Self.loadAppIcon()
        appIconView.imageScaling = .scaleProportionallyUpOrDown
        appIconView.widthAnchor.constraint(equalToConstant: 56).isActive = true
        appIconView.heightAnchor.constraint(equalToConstant: 56).isActive = true

        let title = NSTextField(labelWithString: "OldPad")
        title.font = NSFont.systemFont(ofSize: 22, weight: .bold)

        let subtitle = NSTextField(labelWithString: "Launchpad, shortcuts & appearance")
        subtitle.font = NSFont.systemFont(ofSize: 12.5)
        subtitle.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let header = NSStackView(views: [appIconView, titleStack])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14
        root.addArrangedSubview(header)

        // Card 1: Triggers
        for preset in HotKeyPreset.allCases { hotkeyPopup.addItem(withTitle: preset.title) }
        hotkeyPopup.target = self
        hotkeyPopup.action = #selector(hotkeyChanged)
        hotkeyPopup.controlSize = .regular

        hotkeyStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        hotkeyStatusLabel.isSelectable = false
        hotkeyStatusLabel.lineBreakMode = .byTruncatingTail

        for corner in HotCornerPosition.allCases { hotCornerPopup.addItem(withTitle: corner.title) }
        hotCornerPopup.target = self
        hotCornerPopup.action = #selector(hotCornerChanged)

        pinchSwitch.controlSize = .small
        pinchSwitch.target = self
        pinchSwitch.action = #selector(pinchToggled)

        root.addArrangedSubview(makeCard(rows: [
            makeCardRow(
                symbol: "command",
                color: .systemIndigo,
                title: "Shortcut",
                subtitleView: hotkeyStatusLabel,
                control: hotkeyPopup
            ),
            makeCardRow(
                symbol: "cursorarrow.click.2",
                color: .systemBlue,
                title: "Hot Corner",
                subtitle: "Open when hovering a screen corner",
                control: hotCornerPopup
            ),
            makeCardRow(
                symbol: "hand.pinch",
                color: .systemTeal,
                title: "4-Finger Pinch",
                subtitle: "Pinch in to open, spread out to close",
                control: pinchSwitch
            )
        ]))

        // Card 2: Appearance
        for preset in GridPreset.all { gridPopup.addItem(withTitle: preset.title) }
        gridPopup.target = self
        gridPopup.action = #selector(gridChanged)

        showLabelsSwitch.controlSize = .small
        showLabelsSwitch.target = self
        showLabelsSwitch.action = #selector(showLabelsToggled)

        showBadgesSwitch.controlSize = .small
        showBadgesSwitch.target = self
        showBadgesSwitch.action = #selector(showBadgesToggled)

        blurSlider.target = self
        blurSlider.action = #selector(blurChanged)
        blurSlider.isContinuous = false
        blurSlider.widthAnchor.constraint(equalToConstant: 145).isActive = true

        dimSlider.target = self
        dimSlider.action = #selector(dimChanged)
        dimSlider.isContinuous = false
        dimSlider.widthAnchor.constraint(equalToConstant: 145).isActive = true

        root.addArrangedSubview(makeCard(rows: [
            makeCardRow(
                symbol: "square.grid.3x3",
                color: .systemPurple,
                title: "Grid Size",
                subtitle: "Number of apps per page",
                control: gridPopup
            ),
            makeCardRow(
                symbol: "textformat",
                color: .systemBlue,
                title: "Show App Labels",
                subtitle: "Hide for an iPhone-style icons-only grid",
                control: showLabelsSwitch
            ),
            makeCardRow(
                symbol: "app.badge",
                color: .systemRed,
                title: "Notification Badges",
                subtitle: "Live Dock badge counts (uses Accessibility)",
                control: showBadgesSwitch
            ),
            makeCardRow(
                symbol: "aqi.medium",
                color: .systemCyan,
                title: "Wallpaper Blur",
                subtitle: nil,
                control: blurSlider
            ),
            makeCardRow(
                symbol: "circle.lefthalf.filled",
                color: .systemGray,
                title: "Backdrop Dim",
                subtitle: nil,
                control: dimSlider
            )
        ]))

        // Card 3: General
        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(loginToggled)

        menuBarSwitch.controlSize = .small
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(menuBarToggled)

        root.addArrangedSubview(makeCard(rows: [
            makeCardRow(
                symbol: "power",
                color: .systemGreen,
                title: "Launch at Login",
                subtitle: nil,
                control: loginSwitch
            ),
            makeCardRow(
                symbol: "menubar.rectangle",
                color: .systemOrange,
                title: "Menu Bar Icon",
                subtitle: "Always accessible via top-left gear",
                control: menuBarSwitch
            )
        ]))

        // Quick Setup Buttons Row
        let kbBtn = NSButton(title: "Keyboard Settings…", target: self, action: #selector(openKeyboardSettings))
        kbBtn.bezelStyle = .rounded
        kbBtn.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        kbBtn.imagePosition = .imageLeading

        let tpBtn = NSButton(title: "Trackpad Settings…", target: self, action: #selector(openTrackpadSettings))
        tpBtn.bezelStyle = .rounded
        tpBtn.image = NSImage(systemSymbolName: "trackpad", accessibilityDescription: nil)
        tpBtn.imagePosition = .imageLeading

        let setupHint = NSTextField(labelWithString: "Turn off Spotlight for ⌘ Space, or Launchpad & Show Desktop for gestures.")
        setupHint.font = NSFont.systemFont(ofSize: 11)
        setupHint.textColor = .secondaryLabelColor
        setupHint.isSelectable = false

        let setupBtns = NSStackView(views: [kbBtn, tpBtn])
        setupBtns.orientation = .horizontal
        setupBtns.spacing = 10

        let setupStack = NSStackView(views: [setupHint, setupBtns])
        setupStack.orientation = .vertical
        setupStack.alignment = .leading
        setupStack.spacing = 6
        root.addArrangedSubview(setupStack)

        // Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.distribution = .equalSpacing
        footer.widthAnchor.constraint(equalToConstant: 444).isActive = true

        let resetBtn = NSButton(title: "Reset Layout…", target: self, action: #selector(resetTapped))
        resetBtn.bezelStyle = .rounded

        let quitBtn = NSButton(title: "Quit OldPad", target: self, action: #selector(quitTapped))
        quitBtn.bezelStyle = .rounded
        quitBtn.contentTintColor = .systemRed

        footer.addArrangedSubview(resetBtn)
        footer.addArrangedSubview(quitBtn)
        root.addArrangedSubview(footer)
    }

    private func makeCard(rows: [NSView]) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55).cgColor
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        card.layer?.borderWidth = 0.5
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        card.widthAnchor.constraint(equalToConstant: 444).isActive = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])

        for (index, row) in rows.enumerated() {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if index < rows.count - 1 {
                let sepWrap = NSView()
                sepWrap.heightAnchor.constraint(equalToConstant: 1).isActive = true
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                sepWrap.addSubview(sep)
                NSLayoutConstraint.activate([
                    sep.leadingAnchor.constraint(equalTo: sepWrap.leadingAnchor, constant: 48),
                    sep.trailingAnchor.constraint(equalTo: sepWrap.trailingAnchor, constant: -14),
                    sep.centerYAnchor.constraint(equalTo: sepWrap.centerYAnchor)
                ])
                stack.addArrangedSubview(sepWrap)
                sepWrap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        return card
    }

    private func makeCardRow(
        symbol: String,
        color: NSColor,
        title: String,
        subtitle: String? = nil,
        subtitleView: NSView? = nil,
        control: NSView
    ) -> NSView {
        let row = NSView()

        let imgView = NSImageView()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            imgView.image = img.withSymbolConfiguration(cfg)
            imgView.contentTintColor = .secondaryLabelColor
        }
        imgView.imageScaling = .scaleProportionallyDown
        imgView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.isSelectable = false

        let textStack = NSStackView(views: [titleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false

        if let subtitleView {
            textStack.addArrangedSubview(subtitleView)
        } else if let subtitle {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = NSFont.systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            sub.isSelectable = false
            textStack.addArrangedSubview(sub)
        }

        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(imgView)
        row.addSubview(textStack)
        row.addSubview(control)

        let rowHeight: CGFloat = (subtitle != nil || subtitleView != nil) ? 50 : 42
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: rowHeight),
            imgView.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 15),
            imgView.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            imgView.widthAnchor.constraint(equalToConstant: 20),
            imgView.heightAnchor.constraint(equalToConstant: 20),
            textStack.leadingAnchor.constraint(equalTo: imgView.trailingAnchor, constant: 11),
            textStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -12),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])

        return row
    }

    override func showWindow(_ sender: Any?) {
        appIconView.image = Self.loadAppIcon()
        syncFromSettings()
        super.showWindow(sender)
    }

    private static func loadAppIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }

    private func syncFromSettings() {
        let currentGrid = GridPreset(columns: settings.columns, rows: settings.rows)
        if let idx = GridPreset.all.firstIndex(of: currentGrid) {
            gridPopup.selectItem(at: idx)
        }
        showLabelsSwitch.state = settings.showAppLabels ? .on : .off
        showBadgesSwitch.state = settings.showNotificationBadges ? .on : .off
        if let idx = HotKeyPreset.allCases.firstIndex(of: settings.hotKeyPreset) {
            hotkeyPopup.selectItem(at: idx)
        }
        if let idx = HotCornerPosition.allCases.firstIndex(of: settings.hotCorner) {
            hotCornerPopup.selectItem(at: idx)
        }
        blurSlider.doubleValue = settings.blurRadius
        dimSlider.doubleValue = settings.backdropDim
        loginSwitch.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menuBarSwitch.state = settings.showMenuBarIcon ? .on : .off
        pinchSwitch.state = settings.pinchGestureEnabled ? .on : .off
    }

    func updateHotKeyStatus(active: Bool, preset: HotKeyPreset) {
        if active {
            hotkeyStatusLabel.stringValue = "● Active"
            hotkeyStatusLabel.textColor = .systemGreen
        } else {
            hotkeyStatusLabel.stringValue = preset == .commandSpace
                ? "● In use — turn off Spotlight shortcut"
                : "● Already in use by another app"
            hotkeyStatusLabel.textColor = .systemOrange
        }
    }

    @objc private func gridChanged() {
        let idx = gridPopup.indexOfSelectedItem
        guard GridPreset.all.indices.contains(idx) else { return }
        let preset = GridPreset.all[idx]
        settings.setGrid(columns: preset.columns, rows: preset.rows)
    }

    @objc private func showLabelsToggled() {
        settings.showAppLabels = (showLabelsSwitch.state == .on)
    }

    @objc private func showBadgesToggled() {
        let enabled = (showBadgesSwitch.state == .on)
        settings.showNotificationBadges = enabled
        if enabled {
            BadgeService.shared.requestAccessibilityPermissionIfNeeded()
        }
    }

    @objc private func hotkeyChanged() {
        let idx = hotkeyPopup.indexOfSelectedItem
        guard HotKeyPreset.allCases.indices.contains(idx) else { return }
        settings.hotKeyPreset = HotKeyPreset.allCases[idx]
    }

    @objc private func hotCornerChanged() {
        let idx = hotCornerPopup.indexOfSelectedItem
        guard HotCornerPosition.allCases.indices.contains(idx) else { return }
        settings.hotCorner = HotCornerPosition.allCases[idx]
    }

    @objc private func blurChanged() {
        settings.blurRadius = blurSlider.doubleValue
    }

    @objc private func dimChanged() {
        settings.backdropDim = dimSlider.doubleValue
    }

    @objc private func loginToggled() {
        do {
            if loginSwitch.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginSwitch.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }

    @objc private func menuBarToggled() {
        settings.showMenuBarIcon = (menuBarSwitch.state == .on)
    }

    @objc private func pinchToggled() {
        settings.pinchGestureEnabled = (pinchSwitch.state == .on)
    }

    @objc private func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openTrackpadSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitTapped() {
        NSApp.terminate(nil)
    }

    @objc private func resetTapped() {
        let alert = NSAlert()
        alert.messageText = "Reset OldPad Layout?"
        alert.informativeText = "All custom icon order and folders will be reset to the default layout."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            onResetLayout?()
        }
    }
}
