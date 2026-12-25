import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// Modern macOS System Settings-style Preferences window with a sidebar and live animated previews.
final class PreferencesWindowController: NSWindowController {
    private enum Section: Int, CaseIterable {
        case triggers
        case appearance
        case general

        var title: String {
            switch self {
            case .triggers: return "Triggers"
            case .appearance: return "Appearance"
            case .general: return "General"
            }
        }

        var subtitle: String {
            switch self {
            case .triggers: return "Choose how you open and dismiss OldPad."
            case .appearance: return "Customize the Launchpad grid, icons, and backdrop."
            case .general: return "Startup behavior, menu bar access, and layout tools."
            }
        }

        var symbol: String {
            switch self {
            case .triggers: return "command"
            case .appearance: return "sparkles"
            case .general: return "gearshape"
            }
        }

        var tint: NSColor {
            switch self {
            case .triggers: return .systemIndigo
            case .appearance: return .systemPurple
            case .general: return .systemGray
            }
        }
    }

    private let settings = AppSettings.shared
    private var selectedSection: Section = .triggers

    private let appIconView = NSImageView()
    private var sidebarRows: [Section: SidebarRowView] = [:]

    private let sectionTitleLabel = NSTextField(labelWithString: "")
    private let sectionSubtitleLabel = NSTextField(labelWithString: "")
    private let previewView = SettingsPreviewView()
    private let detailContainer = NSStackView()

    private let gridPopup = NSPopUpButton()
    private let showLabelsSwitch = NSSwitch()
    private let showBadgesSwitch = NSSwitch()
    private let showRunningSwitch = NSSwitch()
    private let hotkeyPopup = NSPopUpButton()
    private let hotkeyStatusLabel = NSTextField(labelWithString: "")
    private let hotCornerPopup = NSPopUpButton()
    private let pinchSwitch = NSSwitch()
    private let blurSlider = NSSlider(value: 76.8, minValue: 12, maxValue: 84, target: nil, action: nil)
    private let dimSlider = NSSlider(value: 0.54, minValue: 0.0, maxValue: 0.60, target: nil, action: nil)
    private let loginSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()
    private let restoreHiddenButton = NSButton(title: "Show Hidden Apps", target: nil, action: nil)

    private var sectionViews: [Section: NSView] = [:]

    var onResetLayout: (() -> Void)?
    var onExportLayout: ((URL) throws -> Void)?
    var onImportLayout: ((URL) throws -> Void)?

    convenience init() {
        let fixedSize = NSSize(width: 720, height: 610)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: fixedSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.minSize = fixedSize
        win.maxSize = fixedSize
        win.setContentSize(fixedSize)
        win.title = ""
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.center()
        win.isReleasedWhenClosed = false
        self.init(window: win)
        buildUI()
        syncFromSettings()
        selectSection(.triggers)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Split root: Sidebar (left) | Divider | Detail pane (right)
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .withinWindow
        sidebar.state = .active
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebar)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(divider)

        let detailBg = NSView()
        detailBg.wantsLayer = true
        detailBg.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        detailBg.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(detailBg)

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 204),

            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            detailBg.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detailBg.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            detailBg.topAnchor.constraint(equalTo: content.topAnchor),
            detailBg.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        buildSidebar(in: sidebar)
        buildDetailPane(in: detailBg)
    }

    private func buildSidebar(in container: NSView) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 44)
        ])

        // App Header in Sidebar
        appIconView.image = Self.loadAppIcon()
        appIconView.imageScaling = .scaleProportionallyUpOrDown
        appIconView.widthAnchor.constraint(equalToConstant: 36).isActive = true
        appIconView.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let appTitle = NSTextField(labelWithString: "OldPad")
        appTitle.font = NSFont.systemFont(ofSize: 15, weight: .bold)

        let appSub = NSTextField(labelWithString: "Settings")
        appSub.font = NSFont.systemFont(ofSize: 11.5)
        appSub.textColor = .secondaryLabelColor

        let appText = NSStackView(views: [appTitle, appSub])
        appText.orientation = .vertical
        appText.alignment = .leading
        appText.spacing = 1

        let header = NSStackView(views: [appIconView, appText])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10
        header.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 14, right: 6)

        let headerWrap = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        headerWrap.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: headerWrap.leadingAnchor),
            header.topAnchor.constraint(equalTo: headerWrap.topAnchor),
            header.bottomAnchor.constraint(equalTo: headerWrap.bottomAnchor),
            header.trailingAnchor.constraint(lessThanOrEqualTo: headerWrap.trailingAnchor)
        ])
        stack.addArrangedSubview(headerWrap)

        // Navigation Items
        for section in Section.allCases {
            let row = SidebarRowView(
                title: section.title,
                symbol: section.symbol,
                tint: section.tint
            ) { [weak self] in
                self?.selectSection(section)
            }
            sidebarRows[section] = row
            stack.addArrangedSubview(row)
        }
    }

    private func buildDetailPane(in container: NSView) {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 26, left: 26, bottom: 20, right: 26)
        root.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),
            container.widthAnchor.constraint(equalToConstant: 515),
            container.heightAnchor.constraint(equalToConstant: 610)
        ])

        sectionTitleLabel.font = NSFont.systemFont(ofSize: 20, weight: .bold)
        sectionTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        sectionSubtitleLabel.font = NSFont.systemFont(ofSize: 12)
        sectionSubtitleLabel.textColor = .secondaryLabelColor
        sectionSubtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView(views: [sectionTitleLabel, sectionSubtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.required, for: .vertical)
        root.addArrangedSubview(titleStack)

        root.addArrangedSubview(previewView)
        previewView.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -52).isActive = true

        detailContainer.orientation = .vertical
        detailContainer.alignment = .leading
        detailContainer.spacing = 14
        root.addArrangedSubview(detailContainer)
        detailContainer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -52).isActive = true

        buildControls()
        sectionViews[.triggers] = buildTriggersSection()
        sectionViews[.appearance] = buildAppearanceSection()
        sectionViews[.general] = buildGeneralSection()
    }

    private func buildControls() {
        for preset in HotKeyPreset.allCases { hotkeyPopup.addItem(withTitle: preset.title) }
        hotkeyPopup.target = self
        hotkeyPopup.action = #selector(hotkeyChanged)

        hotkeyStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        hotkeyStatusLabel.isSelectable = false
        hotkeyStatusLabel.lineBreakMode = .byTruncatingTail

        for corner in HotCornerPosition.allCases { hotCornerPopup.addItem(withTitle: corner.title) }
        hotCornerPopup.target = self
        hotCornerPopup.action = #selector(hotCornerChanged)

        pinchSwitch.controlSize = .small
        pinchSwitch.target = self
        pinchSwitch.action = #selector(pinchToggled)

        for preset in GridPreset.all { gridPopup.addItem(withTitle: preset.title) }
        gridPopup.target = self
        gridPopup.action = #selector(gridChanged)

        showLabelsSwitch.controlSize = .small
        showLabelsSwitch.target = self
        showLabelsSwitch.action = #selector(showLabelsToggled)

        showBadgesSwitch.controlSize = .small
        showBadgesSwitch.target = self
        showBadgesSwitch.action = #selector(showBadgesToggled)

        showRunningSwitch.controlSize = .small
        showRunningSwitch.target = self
        showRunningSwitch.action = #selector(showRunningToggled)

        restoreHiddenButton.bezelStyle = .rounded
        restoreHiddenButton.target = self
        restoreHiddenButton.action = #selector(restoreHiddenTapped)

        blurSlider.target = self
        blurSlider.action = #selector(blurChanged)
        blurSlider.isContinuous = true
        blurSlider.widthAnchor.constraint(equalToConstant: 145).isActive = true

        dimSlider.target = self
        dimSlider.action = #selector(dimChanged)
        dimSlider.isContinuous = true
        dimSlider.widthAnchor.constraint(equalToConstant: 145).isActive = true

        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(loginToggled)

        menuBarSwitch.controlSize = .small
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(menuBarToggled)
    }

    private func buildTriggersSection() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12

        let card = makeCard(rows: [
            makeCardRow(
                symbol: "command",
                title: "Shortcut",
                subtitleView: hotkeyStatusLabel,
                control: hotkeyPopup,
                onHover: { [weak self] in
                    self?.previewView.show(.hotkey)
                }
            ),
            makeCardRow(
                symbol: "cursorarrow.click.2",
                title: "Hot Corner",
                subtitle: "Open when hovering a screen corner",
                control: hotCornerPopup,
                onHover: { [weak self] in
                    self?.previewView.show(.hotCorner)
                }
            ),
            makeCardRow(
                symbol: "hand.pinch",
                title: "4-Finger Pinch",
                subtitle: "Pinch in to open, spread out to close",
                control: pinchSwitch,
                onHover: { [weak self] in
                    self?.previewView.show(.pinch)
                }
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let hint = NSTextField(labelWithString: "Hover any option above to preview how it works.")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        stack.addArrangedSubview(hint)

        return stack
    }

    private func buildAppearanceSection() -> NSView {
        let card = makeCard(rows: [
            makeCardRow(
                symbol: "square.grid.3x3",
                title: "Grid Size",
                subtitle: "Number of apps per page",
                control: gridPopup,
                onHover: { [weak self] in
                    self?.previewView.show(.grid)
                }
            ),
            makeCardRow(
                symbol: "textformat",
                title: "Show App Labels",
                subtitle: "Hide for an iPhone-style icons-only grid",
                control: showLabelsSwitch,
                onHover: { [weak self] in
                    self?.previewView.show(.labels)
                }
            ),
            makeCardRow(
                symbol: "app.badge",
                title: "Notification Badges",
                subtitle: "Live Dock badge counts (uses Accessibility)",
                control: showBadgesSwitch,
                onHover: { [weak self] in
                    self?.previewView.show(.badges)
                }
            ),
            makeCardRow(
                symbol: "circle.fill",
                title: "Running Indicators",
                subtitle: "Show a dot beneath open apps",
                control: showRunningSwitch
            ),
            makeCardRow(
                symbol: "aqi.medium",
                title: "Wallpaper Blur",
                control: blurSlider,
                onHover: { [weak self] in
                    self?.previewView.show(.blur)
                }
            ),
            makeCardRow(
                symbol: "circle.lefthalf.filled",
                title: "Backdrop Dim",
                control: dimSlider,
                onHover: { [weak self] in
                    self?.previewView.show(.dim)
                }
            )
        ])
        return card
    }

    private func buildGeneralSection() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12

        let updateBtn = NSButton(title: "Check for Updates…", target: self, action: #selector(checkForUpdatesTapped))
        updateBtn.bezelStyle = .rounded

        let card = makeCard(rows: [
            makeCardRow(
                symbol: "power",
                title: "Launch at Login",
                control: loginSwitch,
                onHover: { [weak self] in
                    self?.previewView.show(.login)
                }
            ),
            makeCardRow(
                symbol: "menubar.rectangle",
                title: "Menu Bar Icon",
                subtitle: "Always accessible via top-left gear",
                control: menuBarSwitch,
                onHover: { [weak self] in
                    self?.previewView.show(.menuBar)
                }
            ),
            makeCardRow(
                symbol: "arrow.triangle.2.circlepath",
                title: "Software Update",
                subtitle: "Current version: v\(UpdateChecker.currentVersion)",
                control: updateBtn
            ),
            makeCardRow(
                symbol: "eye.slash",
                title: "Hidden Apps",
                subtitle: "Restore apps hidden via right-click menu",
                control: restoreHiddenButton
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Layout & System card (grouped rows instead of floating button rows)
        let exportBtn = NSButton(title: "Export…", target: self, action: #selector(exportLayoutTapped))
        exportBtn.bezelStyle = .rounded

        let importBtn = NSButton(title: "Import…", target: self, action: #selector(importLayoutTapped))
        importBtn.bezelStyle = .rounded

        let backupControl = NSStackView(views: [exportBtn, importBtn])
        backupControl.orientation = .horizontal
        backupControl.spacing = 8

        let kbBtn = NSButton(title: "Keyboard…", target: self, action: #selector(openKeyboardSettings))
        kbBtn.bezelStyle = .rounded

        let tpBtn = NSButton(title: "Trackpad…", target: self, action: #selector(openTrackpadSettings))
        tpBtn.bezelStyle = .rounded

        let systemControl = NSStackView(views: [kbBtn, tpBtn])
        systemControl.orientation = .horizontal
        systemControl.spacing = 8

        let toolsCard = makeCard(rows: [
            makeCardRow(
                symbol: "square.and.arrow.up",
                title: "Layout Backup",
                subtitle: "Save or restore your icon order and folders",
                control: backupControl
            ),
            makeCardRow(
                symbol: "slider.horizontal.3",
                title: "System Settings",
                subtitle: "Adjust macOS shortcut and trackpad gestures",
                control: systemControl
            )
        ])
        stack.addArrangedSubview(toolsCard)
        toolsCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Footer actions
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.distribution = .equalSpacing
        footer.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 0, right: 0)

        let resetBtn = NSButton(title: "Reset Layout…", target: self, action: #selector(resetTapped))
        resetBtn.bezelStyle = .rounded

        let quitBtn = NSButton(title: "Quit OldPad", target: self, action: #selector(quitTapped))
        quitBtn.bezelStyle = .rounded
        quitBtn.contentTintColor = .systemRed

        footer.addArrangedSubview(resetBtn)
        footer.addArrangedSubview(quitBtn)
        stack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return stack
    }

    private func selectSection(_ section: Section) {
        selectedSection = section
        sectionTitleLabel.stringValue = section.title
        sectionSubtitleLabel.stringValue = section.subtitle

        for (sec, row) in sidebarRows {
            row.setSelected(sec == section)
        }

        detailContainer.arrangedSubviews.forEach {
            detailContainer.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        if let view = sectionViews[section] {
            detailContainer.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: detailContainer.widthAnchor).isActive = true
        }

        previewView.isHidden = (section == .general)

        switch section {
        case .triggers:
            previewView.show(.hotkey)
        case .appearance:
            previewView.show(.grid)
        case .general:
            break
        }
    }

    private func makeCard(rows: [NSView]) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        card.layer?.borderWidth = 0.5
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor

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
                    sep.leadingAnchor.constraint(equalTo: sepWrap.leadingAnchor, constant: 46),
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
        title: String,
        subtitle: String? = nil,
        subtitleView: NSView? = nil,
        control: NSView,
        onHover: (() -> Void)? = nil
    ) -> NSView {
        let row = HoverableRowView(onHover: onHover)

        let imgView = NSImageView()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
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

        let rowHeight: CGFloat = (subtitle != nil || subtitleView != nil) ? 48 : 40
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: rowHeight),
            imgView.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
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

    func setFloatingAboveLaunchpad(_ floating: Bool) {
        if floating {
            window?.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        } else {
            window?.level = .normal
        }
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
        showRunningSwitch.state = settings.showRunningIndicators ? .on : .off
        updateHiddenAppsButton()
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
        DispatchQueue.main.async { [weak self] in
            self?.settings.setGrid(columns: preset.columns, rows: preset.rows)
            self?.previewView.show(.grid)
        }
    }

    @objc private func showLabelsToggled() {
        let enabled = (showLabelsSwitch.state == .on)
        settings.showAppLabels = enabled
        previewView.show(.labels)
    }

    @objc private func showBadgesToggled() {
        let enabled = (showBadgesSwitch.state == .on)
        settings.showNotificationBadges = enabled
        previewView.show(.badges)
        if enabled {
            BadgeService.shared.requestAccessibilityPermissionIfNeeded()
        }
    }

    @objc private func showRunningToggled() {
        settings.showRunningIndicators = (showRunningSwitch.state == .on)
    }

    private func updateHiddenAppsButton() {
        let count = settings.hiddenAppIDs.count
        restoreHiddenButton.title = count > 0 ? "Restore All (\(count))" : "None Hidden"
        restoreHiddenButton.isEnabled = count > 0
    }

    @objc private func restoreHiddenTapped() {
        settings.unhideAllApps()
        updateHiddenAppsButton()
    }

    @objc private func exportLayoutTapped() {
        guard let onExportLayout, let parent = window else { return }
        let panel = NSSavePanel()
        panel.title = "Export OldPad Layout"
        panel.nameFieldStringValue = "OldPad-Layout.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: parent) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try onExportLayout(url)
                self?.presentAlert(title: "Layout Exported", message: "Saved to \(url.lastPathComponent).")
            } catch {
                self?.presentAlert(title: "Export Failed", message: error.localizedDescription)
            }
        }
    }

    @objc private func importLayoutTapped() {
        guard let onImportLayout, let parent = window else { return }
        let panel = NSOpenPanel()
        panel.title = "Import OldPad Layout"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: parent) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try onImportLayout(url)
                self?.presentAlert(title: "Layout Imported", message: "Restored layout from \(url.lastPathComponent).")
            } catch {
                self?.presentAlert(title: "Import Failed", message: "Could not read layout file: \(error.localizedDescription)")
            }
        }
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let parent = window, parent.isVisible {
            alert.beginSheetModal(for: parent, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    @objc private func hotkeyChanged() {
        let idx = hotkeyPopup.indexOfSelectedItem
        guard HotKeyPreset.allCases.indices.contains(idx) else { return }
        let preset = HotKeyPreset.allCases[idx]
        settings.hotKeyPreset = preset
        previewView.show(.hotkey)
    }

    @objc private func hotCornerChanged() {
        let idx = hotCornerPopup.indexOfSelectedItem
        guard HotCornerPosition.allCases.indices.contains(idx) else { return }
        let corner = HotCornerPosition.allCases[idx]
        settings.hotCorner = corner
        previewView.show(.hotCorner)
    }

    @objc private func blurChanged() {
        settings.blurRadius = blurSlider.doubleValue
        previewView.show(.blur)
    }

    @objc private func dimChanged() {
        settings.backdropDim = dimSlider.doubleValue
        previewView.show(.dim)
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
        previewView.show(.login)
    }

    @objc private func menuBarToggled() {
        let enabled = (menuBarSwitch.state == .on)
        settings.showMenuBarIcon = enabled
        previewView.show(.menuBar)
    }

    @objc private func pinchToggled() {
        let enabled = (pinchSwitch.state == .on)
        settings.pinchGestureEnabled = enabled
        previewView.show(.pinch)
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

    @objc private func checkForUpdatesTapped() {
        UpdateChecker.shared.checkForUpdates(presentAbove: window)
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
        if let parent = window, parent.isVisible {
            alert.beginSheetModal(for: parent) { [weak self] response in
                if response == .alertFirstButtonReturn {
                    self?.onResetLayout?()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            onResetLayout?()
        }
    }
}

/// Clean native macOS System Settings sidebar row with icon badge, proper padding, and crisp selection state.
private final class SidebarRowView: NSView {
    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let tint: NSColor
    private let onClick: () -> Void
    private var isSelected = false

    init(title: String, symbol: String, tint: NSColor, onClick: @escaping () -> Void) {
        self.tint = tint
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = 5
        iconBadge.layer?.cornerCurve = .continuous
        iconBadge.layer?.backgroundColor = tint.cgColor
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            iconView.image = img.withSymbolConfiguration(cfg)
            iconView.contentTintColor = .white
        }
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconBadge)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 21),
            iconBadge.heightAnchor.constraint(equalToConstant: 21),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            label.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 9),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        layer?.backgroundColor = selected ? NSColor.selectedContentBackgroundColor.cgColor : NSColor.clear.cgColor
        label.textColor = selected ? .white : .labelColor
        label.font = NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
        iconBadge.layer?.backgroundColor = selected ? NSColor.white.withAlphaComponent(0.22).cgColor : tint.cgColor
    }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }
}

/// Lightweight row wrapper that highlights on hover and notifies the preview panel.
private final class HoverableRowView: NSView {
    private let onHover: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    init(onHover: (() -> Void)?) {
        self.onHover = onHover
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        self.onHover = nil
        super.init(coder: coder)
        wantsLayer = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.045).cgColor
        onHover?()
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}
