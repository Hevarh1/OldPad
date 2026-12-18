import AppKit
import QuartzCore

final class SearchBarView: NSView, NSTextFieldDelegate {
    private let contentHost = NSView()
    private var glassBackgroundView: NSView?
    private let fallbackBorderLayer = CALayer()
    private let iconView = NSImageView()
    private let textField = NSTextField()
    private let clearButton = NSButton()

    private let placeholderTitle = "App Library"

    var onQueryChanged: ((String) -> Void)?
    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onArrowKey: ((UInt16) -> Bool)?

    var query: String {
        get { textField.stringValue }
        set {
            textField.stringValue = newValue
            updateClearButtonVisibility()
            layoutContent()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        contentHost.wantsLayer = true
        contentHost.layer?.masksToBounds = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = nil
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.cornerRadius = bounds.height > 0 ? bounds.height / 2.0 : 18
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = true
            }
            glass.contentView = contentHost
            glass.frame = bounds
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
            glassBackgroundView = glass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .hudWindow
            visual.blendingMode = .withinWindow
            visual.state = .active
            visual.appearance = NSAppearance(named: .darkAqua)
            visual.wantsLayer = true
            visual.layer?.masksToBounds = true
            visual.layer?.cornerCurve = .continuous
            visual.frame = bounds
            visual.autoresizingMask = [.width, .height]
            addSubview(visual)
            glassBackgroundView = visual

            fallbackBorderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.30).cgColor
            fallbackBorderLayer.borderWidth = 0.85
            fallbackBorderLayer.cornerCurve = .continuous
            layer?.addSublayer(fallbackBorderLayer)

            contentHost.frame = bounds
            contentHost.autoresizingMask = [.width, .height]
            addSubview(contentHost)
        }

        if let searchImg = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: placeholderTitle) {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            iconView.image = searchImg.withSymbolConfiguration(config)
            iconView.imageScaling = .scaleNone
            iconView.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.78)
        }
        contentHost.addSubview(iconView)

        textField.delegate = self
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        textField.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.96)
        textField.placeholderAttributedString = NSAttributedString(
            string: placeholderTitle,
            attributes: [
                .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.65),
                .font: NSFont.systemFont(ofSize: 14, weight: .regular)
            ]
        )
        textField.alignment = .left
        textField.lineBreakMode = .byTruncatingTail
        contentHost.addSubview(textField)

        if let xImg = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear") {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            clearButton.image = xImg.withSymbolConfiguration(config)
            clearButton.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.72)
        }
        clearButton.isBordered = false
        clearButton.title = ""
        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.isHidden = true
        contentHost.addSubview(clearButton)
    }

    override func layout() {
        super.layout()
        let corner = bounds.height / 2.0

        glassBackgroundView?.frame = bounds
        if #available(macOS 26.0, *), let glass = glassBackgroundView as? NSGlassEffectView {
            glass.cornerRadius = corner
        } else {
            glassBackgroundView?.layer?.cornerRadius = corner
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fallbackBorderLayer.frame = bounds
            fallbackBorderLayer.cornerRadius = corner
            CATransaction.commit()
            contentHost.frame = bounds
        }

        layoutContent()
    }

    private func layoutContent() {
        let hostBounds = contentHost.bounds.width > 0 ? contentHost.bounds : bounds
        let iconSize: CGFloat = 15
        let gap: CGFloat = 6
        let fieldHeight = ceil(max(textField.intrinsicContentSize.height, 17))
        let clearSize: CGFloat = 18

        let iconY = round((hostBounds.height - iconSize) / 2.0) - 0.5
        let fieldY = round((hostBounds.height - fieldHeight) / 2.0) - 0.5

        clearButton.frame = NSRect(x: hostBounds.width - clearSize - 8, y: round((hostBounds.height - clearSize) / 2.0), width: clearSize, height: clearSize)

        let isEmpty = textField.stringValue.isEmpty
        if isEmpty {
            // Center magnifying glass + "App Library" together as one optical unit inside the pill
            let textWidth = ceil(textField.placeholderAttributedString?.size().width ?? 78)
            let totalWidth = iconSize + gap + textWidth
            let startX = max(12, round((hostBounds.width - totalWidth) / 2.0))

            iconView.frame = NSRect(x: startX, y: iconY, width: iconSize, height: iconSize)
            let fieldX = startX + iconSize + gap
            textField.frame = NSRect(x: fieldX, y: fieldY, width: max(40, hostBounds.width - fieldX - 10), height: fieldHeight)
        } else {
            // When typing, slide icon cleanly to left edge with clear button on right
            iconView.frame = NSRect(x: 12, y: iconY, width: iconSize, height: iconSize)
            let fieldX: CGFloat = 12 + iconSize + gap
            let fieldWidth = hostBounds.width - fieldX - clearSize - 11
            textField.frame = NSRect(x: fieldX, y: fieldY, width: max(40, fieldWidth), height: fieldHeight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Clicking anywhere on the search pill (including top/bottom padding and rounded edges) focuses search instead of closing OldPad.
        window?.makeFirstResponder(textField)
        updateFocusAppearance(focused: true)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        // Generous ±8pt vertical hit cushion so a slightly off-center click never closes OldPad.
        guard bounds.insetBy(dx: -8, dy: -8).contains(local) else {
            return nil
        }
        return super.hitTest(point) ?? self
    }

    func focusAndAppend(_ text: String) {
        window?.makeFirstResponder(textField)
        updateFocusAppearance(focused: true)
        if !text.isEmpty {
            textField.stringValue += text
            if let editor = window?.fieldEditor(true, for: textField) {
                let len = (textField.stringValue as NSString).length
                editor.selectedRange = NSRange(location: len, length: 0)
            }
            updateClearButtonVisibility()
            layoutContent()
            onQueryChanged?(textField.stringValue)
        }
    }

    func clear(resignFocus: Bool = true, notify: Bool = true) {
        textField.stringValue = ""
        updateClearButtonVisibility()
        layoutContent()
        if resignFocus, let editor = textField.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(window?.contentView)
            updateFocusAppearance(focused: false)
        }
        if notify {
            onQueryChanged?("")
        }
    }

    func unfocus() {
        if let editor = textField.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(window?.contentView)
            updateFocusAppearance(focused: false)
        }
    }

    var isFocused: Bool {
        guard let editor = textField.currentEditor() else { return false }
        return window?.firstResponder === editor
    }

    private func updateFocusAppearance(focused: Bool) {
        if #available(macOS 26.0, *), let glass = glassBackgroundView as? NSGlassEffectView {
            glass.tintColor = focused ? NSColor(calibratedWhite: 1.0, alpha: 0.08) : nil
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            fallbackBorderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: focused ? 0.52 : 0.30).cgColor
            CATransaction.commit()
        }
    }

    @objc private func clearTapped() {
        clear(resignFocus: false)
    }

    private func updateClearButtonVisibility() {
        clearButton.isHidden = textField.stringValue.isEmpty
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        updateFocusAppearance(focused: true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        updateFocusAppearance(focused: false)
    }

    func controlTextDidChange(_ obj: Notification) {
        updateClearButtonVisibility()
        layoutContent()
        onQueryChanged?(textField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return true
        }
        if commandSelector == #selector(NSResponder.moveLeft(_:)) {
            if let onArrowKey, textField.stringValue.isEmpty { return onArrowKey(123) }
        }
        if commandSelector == #selector(NSResponder.moveRight(_:)) {
            if let onArrowKey, textField.stringValue.isEmpty { return onArrowKey(124) }
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            if let onArrowKey { return onArrowKey(125) }
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            if let onArrowKey { return onArrowKey(126) }
        }
        return false
    }
}
