import AppKit
import QuartzCore

final class ClipboardPanelView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let panelShadowLayer = CALayer()
    private let panelView = NSVisualEffectView()
    private let topSheenLayer = CAGradientLayer()
    private let borderLayer = CALayer()

    private let headerIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Clipboard")
    private let countBadgeContainer = NSView()
    private let countBadge = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)

    private let searchContainer = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let searchClearButton = NSButton()

    private let dividerLayer = CALayer()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyContainer = NSView()
    private let emptyIcon = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "Clipboard is empty")
    private let emptySublabel = NSTextField(labelWithString: "Copy any text to save it here")

    private let toastPill = NSView()
    private let toastLabel = NSTextField(labelWithString: "Copied")

    private var allEntries: [ClipboardEntry] = []
    private var filteredEntries: [ClipboardEntry] = []
    private var hoveredRow: Int = -1
    private var tableTrackingArea: NSTrackingArea?
    private let relativeFormatter = RelativeDateTimeFormatter()

    var onSelectEntry: ((ClipboardEntry) -> Void)?
    var onTogglePin: ((UUID) -> Void)?
    var onDeleteEntry: ((UUID) -> Void)?
    var onClearAll: (() -> Void)?
    var onClearSince: ((Date) -> Void)?
    var onDismiss: (() -> Void)?

    var isSearchFocused: Bool {
        guard let editor = searchField.currentEditor() else { return false }
        return window?.firstResponder === editor
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        isHidden = true
        relativeFormatter.unitsStyle = .abbreviated
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        panelShadowLayer.backgroundColor = NSColor.clear.cgColor
        panelShadowLayer.shadowColor = NSColor.black.cgColor
        panelShadowLayer.shadowOpacity = 0.50
        panelShadowLayer.shadowRadius = 32
        panelShadowLayer.shadowOffset = CGSize(width: 0, height: -12)
        layer?.addSublayer(panelShadowLayer)

        panelView.material = .hudWindow
        panelView.blendingMode = .behindWindow
        panelView.state = .active
        panelView.appearance = NSAppearance(named: .darkAqua)
        panelView.wantsLayer = true
        panelView.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.28).cgColor
        panelView.layer?.cornerRadius = 22
        panelView.layer?.cornerCurve = .continuous
        panelView.layer?.masksToBounds = true
        addSubview(panelView)

        topSheenLayer.colors = [
            NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: 0.0).cgColor
        ]
        topSheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        topSheenLayer.endPoint = CGPoint(x: 0.5, y: 0.72)
        panelView.layer?.addSublayer(topSheenLayer)

        borderLayer.borderWidth = 0.75
        borderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
        borderLayer.cornerRadius = 22
        borderLayer.cornerCurve = .continuous
        panelView.layer?.addSublayer(borderLayer)

        // Header
        if let icon = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Clipboard") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            headerIcon.image = icon.withSymbolConfiguration(cfg)
            headerIcon.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.85)
        }
        panelView.addSubview(headerIcon)

        titleLabel.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.95)
        panelView.addSubview(titleLabel)

        countBadgeContainer.wantsLayer = true
        countBadgeContainer.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.11).cgColor
        countBadgeContainer.layer?.cornerRadius = 9
        panelView.addSubview(countBadgeContainer)

        countBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        countBadge.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.72)
        countBadge.alignment = .center
        countBadge.isSelectable = false
        countBadgeContainer.addSubview(countBadge)

        clearButton.isBordered = false
        clearButton.wantsLayer = true
        clearButton.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.08).cgColor
        clearButton.layer?.cornerRadius = 11
        clearButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        clearButton.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.78)
        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        panelView.addSubview(clearButton)

        // Pill Search Bar
        searchContainer.wantsLayer = true
        searchContainer.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.07).cgColor
        searchContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        searchContainer.layer?.borderWidth = 0.75
        searchContainer.layer?.cornerRadius = 17
        searchContainer.layer?.cornerCurve = .continuous
        panelView.addSubview(searchContainer)

        if let magImg = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            searchIcon.image = magImg.withSymbolConfiguration(cfg)
            searchIcon.imageScaling = .scaleNone
            searchIcon.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.45)
        }
        searchContainer.addSubview(searchIcon)

        searchField.delegate = self
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        searchField.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.95)
        searchField.lineBreakMode = .byTruncatingTail
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Search copied text…",
            attributes: [
                .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.40),
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
        searchContainer.addSubview(searchField)

        searchClearButton.title = ""
        searchClearButton.isBordered = false
        if let xImg = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear search") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
            searchClearButton.image = xImg.withSymbolConfiguration(cfg)
            searchClearButton.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.50)
        }
        searchClearButton.target = self
        searchClearButton.action = #selector(clearSearchTapped)
        searchClearButton.isHidden = true
        searchContainer.addSubview(searchClearButton)

        dividerLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.08).cgColor
        panelView.layer?.addSublayer(dividerLayer)

        // List
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ClipboardColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.rowHeight = 68
        tableView.intercellSpacing = NSSize(width: 0, height: 6)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        panelView.addSubview(scrollView)

        // Empty State
        if let emptyImg = NSImage(systemSymbolName: "clipboard", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 28, weight: .ultraLight)
            emptyIcon.image = emptyImg.withSymbolConfiguration(cfg)
            emptyIcon.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.25)
        }
        emptyContainer.addSubview(emptyIcon)

        emptyLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        emptyLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.55)
        emptyLabel.alignment = .center
        emptyContainer.addSubview(emptyLabel)

        emptySublabel.font = NSFont.systemFont(ofSize: 11.5)
        emptySublabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.35)
        emptySublabel.alignment = .center
        emptyContainer.addSubview(emptySublabel)

        emptyContainer.isHidden = true
        panelView.addSubview(emptyContainer)

        // Copied Toast Pill
        toastPill.wantsLayer = true
        toastPill.layer?.backgroundColor = NSColor(calibratedRed: 0.20, green: 0.72, blue: 0.42, alpha: 0.94).cgColor
        toastPill.layer?.cornerRadius = 13
        toastPill.layer?.opacity = 0.0
        toastLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastPill.addSubview(toastLabel)
        panelView.addSubview(toastPill)
    }

    override func layout() {
        super.layout()
        let topInset = max(window?.screen?.safeAreaInsets.top ?? 0, 38)
        let panelW = min(356, max(300, bounds.width - 48))
        let panelH = min(500, max(300, bounds.height - topInset - 110))
        let panelFrame = NSRect(x: 28, y: bounds.height - topInset - 64 - panelH, width: panelW, height: panelH)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panelView.frame = panelFrame
        panelShadowLayer.frame = panelFrame
        panelShadowLayer.shadowPath = CGPath(roundedRect: panelShadowLayer.bounds, cornerWidth: 22, cornerHeight: 22, transform: nil)
        topSheenLayer.frame = panelView.bounds
        borderLayer.frame = panelView.bounds
        dividerLayer.frame = CGRect(x: 14, y: panelH - 102, width: panelW - 28, height: 0.75)
        CATransaction.commit()

        headerIcon.frame = NSRect(x: 18, y: panelH - 36, width: 18, height: 18)
        titleLabel.frame = NSRect(x: 41, y: panelH - 37, width: 76, height: 20)

        let lblSize = countBadge.intrinsicContentSize
        let badgeH: CGFloat = 18
        let badgeW = max(22, ceil(lblSize.width) + 12)
        countBadgeContainer.frame = NSRect(
            x: 115,
            y: panelH - 36,
            width: badgeW,
            height: badgeH
        )
        countBadge.frame = NSRect(
            x: 0,
            y: round((badgeH - ceil(lblSize.height)) / 2.0),
            width: badgeW,
            height: ceil(lblSize.height)
        )
        clearButton.frame = NSRect(x: panelW - 68, y: panelH - 38, width: 52, height: 22)

        let searchH: CGFloat = 34
        searchContainer.frame = NSRect(x: 14, y: panelH - 86, width: panelW - 28, height: searchH)
        searchIcon.frame = NSRect(x: 12, y: (searchH - 14) / 2.0, width: 14, height: 14)
        searchClearButton.frame = NSRect(x: searchContainer.bounds.width - 28, y: (searchH - 18) / 2.0, width: 18, height: 18)
        let fieldH = ceil(max(searchField.intrinsicContentSize.height, 17))
        let rightPad: CGFloat = searchClearButton.isHidden ? 12 : 30
        searchField.frame = NSRect(
            x: 32,
            y: round((searchH - fieldH) / 2.0) - 0.5,
            width: max(40, searchContainer.bounds.width - 32 - rightPad),
            height: fieldH
        )

        let listH = panelH - 114
        scrollView.frame = NSRect(x: 12, y: 10, width: panelW - 24, height: listH)

        emptyContainer.frame = NSRect(x: 24, y: 10 + (listH - 96) / 2.0, width: panelW - 48, height: 96)
        emptyIcon.frame = NSRect(x: (emptyContainer.bounds.width - 36) / 2.0, y: 52, width: 36, height: 36)
        emptyLabel.frame = NSRect(x: 0, y: 24, width: emptyContainer.bounds.width, height: 20)
        emptySublabel.frame = NSRect(x: 0, y: 4, width: emptyContainer.bounds.width, height: 16)

        toastPill.frame = NSRect(x: (panelW - 104) / 2.0, y: 18, width: 104, height: 26)
        toastLabel.frame = NSRect(x: 0, y: 4, width: 104, height: 18)
    }

    func update(entries: [ClipboardEntry]) {
        allEntries = entries
        applyFilter()
    }

    func present(animated: Bool = true) {
        isHidden = false
        needsLayout = true
        layoutSubtreeIfNeeded()
        applyFilter()
        window?.makeFirstResponder(searchField)

        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = panelView.layer else {
            return
        }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        self.layer?.add(fade, forKey: "clipFadeIn")

        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 12.0
        slide.toValue = 0.0
        slide.duration = 0.20
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        layer.add(slide, forKey: "clipSlideIn")
    }

    func focusSearchAndAppend(_ text: String) {
        window?.makeFirstResponder(searchField)
        if !text.isEmpty {
            searchField.stringValue += text
            if let editor = window?.fieldEditor(true, for: searchField) {
                let len = (searchField.stringValue as NSString).length
                editor.selectedRange = NSRange(location: len, length: 0)
            }
            applyFilter()
        }
    }

    func deleteLastSearchCharacter() {
        if !searchField.stringValue.isEmpty {
            searchField.stringValue.removeLast()
            applyFilter()
        }
    }

    func dismiss(animated: Bool = false) {
        guard !isHidden else { return }
        if isSearchFocused {
            window?.makeFirstResponder(window?.contentView)
        }
        searchField.stringValue = ""
        isHidden = true
    }

    private func showCopiedToast() {
        toastLabel.stringValue = "Copied ✓"
        guard let layer = toastPill.layer else { return }
        layer.removeAllAnimations()
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 1.0, 1.0, 0.0]
        fade.keyTimes = [0.0, 0.15, 0.72, 1.0]
        fade.duration = 0.9
        layer.add(fade, forKey: "toast")
    }

    private func applyFilter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        searchClearButton.isHidden = searchField.stringValue.isEmpty
        if query.isEmpty {
            filteredEntries = allEntries
        } else {
            filteredEntries = allEntries.filter { $0.text.lowercased().contains(query) }
        }
        countBadge.stringValue = "\(filteredEntries.count)"
        countBadgeContainer.isHidden = allEntries.isEmpty
        emptyLabel.stringValue = query.isEmpty ? "Clipboard is empty" : "No matches"
        emptySublabel.stringValue = query.isEmpty ? "Copy any text to save it here" : "Try a different search term"
        emptyContainer.isHidden = !filteredEntries.isEmpty
        let hasClearable = allEntries.contains { !$0.isPinned }
        clearButton.isEnabled = hasClearable
        clearButton.layer?.opacity = hasClearable ? 1.0 : 0.4
        needsLayout = true
        tableView.reloadData()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tableTrackingArea {
            removeTrackingArea(tableTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tableTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateHoveredRow(from: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        setHoveredRow(-1)
    }

    @objc private func scrollDidChange() {
        guard let window else { return }
        updateHoveredRow(from: window.mouseLocationOutsideOfEventStream)
    }

    private func updateHoveredRow(from pointInWindow: NSPoint) {
        let pointInTable = tableView.convert(pointInWindow, from: nil)
        let pointInClip = scrollView.contentView.convert(pointInWindow, from: nil)
        guard scrollView.contentView.bounds.contains(pointInClip) else {
            setHoveredRow(-1)
            return
        }
        let row = tableView.row(at: pointInTable)
        setHoveredRow(row)
    }

    private func setHoveredRow(_ newRow: Int) {
        guard newRow != hoveredRow else { return }
        let oldRow = hoveredRow
        hoveredRow = newRow
        if oldRow >= 0, let oldCell = tableView.view(atColumn: 0, row: oldRow, makeIfNecessary: false) as? ClipboardRowView {
            oldCell.setHovered(false)
        }
        if newRow >= 0, let newCell = tableView.view(atColumn: 0, row: newRow, makeIfNecessary: false) as? ClipboardRowView {
            newCell.setHovered(true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if !panelView.frame.contains(local) {
            onDismiss?()
        }
    }

    override func rightMouseDown(with event: NSEvent) { }
    override func scrollWheel(with event: NSEvent) { }

    @objc private func clearTapped() {
        guard !allEntries.isEmpty else { return }
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)

        let today = NSMenuItem(title: "Clear Today", action: #selector(clearToday), keyEquivalent: "")
        today.target = self
        menu.addItem(today)

        let week = NSMenuItem(title: "Clear Last 7 Days", action: #selector(clearLast7Days), keyEquivalent: "")
        week.target = self
        menu.addItem(week)

        let month = NSMenuItem(title: "Clear Last 30 Days", action: #selector(clearLast30Days), keyEquivalent: "")
        month.target = self
        menu.addItem(month)

        menu.addItem(.separator())

        let allTitle = allEntries.contains(where: \.isPinned) ? "Clear All (Unpinned)" : "Clear All"
        let all = NSMenuItem(title: allTitle, action: #selector(clearAllConfirmed), keyEquivalent: "")
        all.target = self
        menu.addItem(all)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: clearButton.bounds.height + 4), in: clearButton)
    }

    @objc private func clearToday() {
        let start = Calendar.current.startOfDay(for: Date())
        onClearSince?(start)
    }

    @objc private func clearLast7Days() {
        guard let since = Calendar.current.date(byAdding: .day, value: -7, to: Date()) else { return }
        onClearSince?(since)
    }

    @objc private func clearLast30Days() {
        guard let since = Calendar.current.date(byAdding: .day, value: -30, to: Date()) else { return }
        onClearSince?(since)
    }

    @objc private func clearAllConfirmed() {
        onClearAll?()
    }

    @objc private func clearSearchTapped() {
        searchField.stringValue = ""
        applyFilter()
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0 && row < filteredEntries.count else { return }
        showCopiedToast()
        onSelectEntry?(filteredEntries[row])
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        searchContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.34).cgColor
        searchContainer.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.11).cgColor
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        searchContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        searchContainer.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.07).cgColor
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onDismiss?()
            return true
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = filteredEntries[row]
        let cellID = NSUserInterfaceItemIdentifier("ClipboardCardCell")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? ClipboardRowView) ?? ClipboardRowView(identifier: cellID)
        let timestamp = relativeFormatter.localizedString(for: entry.copiedAt, relativeTo: Date())
        cell.configure(
            entry: entry,
            timestamp: timestamp,
            isHovered: row == hoveredRow,
            onTogglePin: { [weak self] id in
                self?.onTogglePin?(id)
            },
            onDelete: { [weak self] id in
                self?.onDeleteEntry?(id)
            }
        )
        return cell
    }
}

private final class ClipboardRowView: NSTableCellView {
    private let previewLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let copyHintIcon = NSImageView()
    private let pinButton = NSButton()
    private let deleteButton = NSButton()
    private var entryID: UUID?
    private var isPinned = false
    private var isRowHovered = false
    private var onTogglePin: ((UUID) -> Void)?
    private var onDelete: ((UUID) -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 68))
        self.identifier = identifier
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.055).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.07).cgColor

        previewLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        previewLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.92)
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.maximumNumberOfLines = 2
        previewLabel.cell?.wraps = true
        addSubview(previewLabel)

        timeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        timeLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.42)
        addSubview(timeLabel)

        if let cpy = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            copyHintIcon.image = cpy.withSymbolConfiguration(cfg)
            copyHintIcon.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.55)
        }
        copyHintIcon.isHidden = true
        addSubview(copyHintIcon)

        pinButton.title = ""
        pinButton.isBordered = false
        pinButton.wantsLayer = true
        pinButton.layer?.cornerRadius = 10
        pinButton.toolTip = "Pin item"
        pinButton.target = self
        pinButton.action = #selector(pinTapped)
        pinButton.isHidden = true
        addSubview(pinButton)

        deleteButton.title = ""
        deleteButton.isBordered = false
        deleteButton.wantsLayer = true
        deleteButton.layer?.cornerRadius = 10
        deleteButton.toolTip = "Delete"
        if let img = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            deleteButton.image = img.withSymbolConfiguration(cfg)
            deleteButton.contentTintColor = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.45, alpha: 0.85)
        }
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)
        deleteButton.isHidden = true
        addSubview(deleteButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        deleteButton.frame = NSRect(x: bounds.width - 30, y: bounds.height - 30, width: 22, height: 22)
        pinButton.frame = NSRect(x: bounds.width - 54, y: bounds.height - 30, width: 22, height: 22)
        copyHintIcon.frame = NSRect(x: bounds.width - 28, y: 8, width: 16, height: 16)
        previewLabel.frame = NSRect(x: 12, y: 24, width: bounds.width - 70, height: 34)
        timeLabel.frame = NSRect(x: 12, y: 7, width: bounds.width - 48, height: 14)
    }

    private func updatePinAppearance() {
        let symbolName = isPinned ? "pin.fill" : "pin"
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: isPinned ? "Unpin" : "Pin") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            pinButton.image = img.withSymbolConfiguration(cfg)
        }
        pinButton.contentTintColor = isPinned
            ? NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.28, alpha: 0.96)
            : NSColor(calibratedWhite: 1.0, alpha: 0.62)
        pinButton.toolTip = isPinned ? "Unpin item" : "Pin item"
    }

    private func applyVisualState() {
        if isPinned {
            layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.30, alpha: isRowHovered ? 0.16 : 0.08).cgColor
            layer?.borderColor = NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.30, alpha: isRowHovered ? 0.42 : 0.24).cgColor
        } else {
            layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: isRowHovered ? 0.14 : 0.06).cgColor
            layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: isRowHovered ? 0.22 : 0.08).cgColor
        }
        deleteButton.isHidden = !isRowHovered
        copyHintIcon.isHidden = !isRowHovered
        pinButton.isHidden = !(isRowHovered || isPinned)
    }

    func setHovered(_ hovered: Bool) {
        isRowHovered = hovered
        applyVisualState()
    }

    func configure(
        entry: ClipboardEntry,
        timestamp: String,
        isHovered: Bool,
        onTogglePin: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void
    ) {
        entryID = entry.id
        isPinned = entry.isPinned
        self.onTogglePin = onTogglePin
        self.onDelete = onDelete
        let singleLine = entry.text
            .replacingOccurrences(of: "\n", with: " ↵ ")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        previewLabel.stringValue = singleLine
        let prefix = entry.isPinned ? "Pinned  •  " : ""
        timeLabel.stringValue = "\(prefix)\(timestamp)  •  \(entry.text.count) chars"
        updatePinAppearance()
        setHovered(isHovered)
    }

    @objc private func pinTapped() {
        if let entryID {
            onTogglePin?(entryID)
        }
    }

    @objc private func deleteTapped() {
        if let entryID {
            onDelete?(entryID)
        }
    }
}
