import AppKit
import QuartzCore

final class DeleteConfirmationView: NSView {
    private let dimLayer = CALayer()
    private let cardHost = NSView()
    private var cardBackground: NSView?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Move to Trash", target: nil, action: nil)

    private var onConfirm: (() -> Void)?
    private var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        dimLayer.backgroundColor = NSColor(calibratedWhite: 0.0, alpha: 0.45).cgColor
        layer?.addSublayer(dimLayer)

        cardHost.wantsLayer = true
        cardHost.layer?.masksToBounds = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 22
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.contentView = cardHost
            addSubview(glass)
            cardBackground = glass
        } else {
            let visual = NSVisualEffectView()
            visual.material = .hudWindow
            visual.blendingMode = .withinWindow
            visual.state = .active
            visual.appearance = NSAppearance(named: .darkAqua)
            visual.wantsLayer = true
            visual.layer?.cornerRadius = 22
            visual.layer?.cornerCurve = .continuous
            visual.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.28).cgColor
            visual.layer?.borderWidth = 1.0
            addSubview(visual)
            cardBackground = visual
            visual.addSubview(cardHost)
        }

        iconView.imageScaling = .scaleProportionallyUpOrDown
        cardHost.addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.96)
        titleLabel.alignment = .center
        cardHost.addSubview(titleLabel)

        messageLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        messageLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.72)
        messageLabel.alignment = .center
        cardHost.addSubview(messageLabel)

        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cardHost.addSubview(cancelButton)

        deleteButton.bezelStyle = .rounded
        deleteButton.hasDestructiveAction = true
        deleteButton.keyEquivalent = "\r"
        deleteButton.target = self
        deleteButton.action = #selector(confirmTapped)
        cardHost.addSubview(deleteButton)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.frame = bounds
        CATransaction.commit()

        let cardW: CGFloat = 330
        let cardH: CGFloat = 232
        let cardFrame = NSRect(
            x: (bounds.width - cardW) / 2.0,
            y: (bounds.height - cardH) / 2.0,
            width: cardW,
            height: cardH
        )
        cardBackground?.frame = cardFrame
        if cardBackground is NSVisualEffectView {
            cardHost.frame = NSRect(x: 0, y: 0, width: cardW, height: cardH)
        }

        let iconSize: CGFloat = 64
        iconView.frame = NSRect(x: (cardW - iconSize) / 2.0, y: cardH - iconSize - 24, width: iconSize, height: iconSize)
        titleLabel.frame = NSRect(x: 20, y: cardH - 122, width: cardW - 40, height: 24)
        messageLabel.frame = NSRect(x: 24, y: 66, width: cardW - 48, height: 42)

        let btnW: CGFloat = 132
        let btnH: CGFloat = 32
        let gap: CGFloat = 14
        let totalW = btnW * 2 + gap
        let startX = (cardW - totalW) / 2.0
        cancelButton.frame = NSRect(x: startX, y: 22, width: btnW, height: btnH)
        deleteButton.frame = NSRect(x: startX + btnW + gap, y: 22, width: btnW, height: btnH)
    }

    func present(for app: AppItem, onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onConfirm = onConfirm
        self.onCancel = onCancel

        titleLabel.stringValue = "Move “\(app.name)” to Trash?"
        messageLabel.stringValue = "You can put this application back later from the Trash."
        iconView.image = NSWorkspace.shared.icon(forFile: app.path)

        isHidden = false
        needsLayout = true
        layoutSubtreeIfNeeded()

        if let layer = self.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.16
            layer.add(fade, forKey: "confirmFadeIn")
        }
        if let card = cardBackground, let cardLayer = card.layer {
            let cx = card.bounds.width / 2.0
            let cy = card.bounds.height / 2.0
            var startTransform = CATransform3DIdentity
            startTransform = CATransform3DTranslate(startTransform, cx, cy, 0)
            startTransform = CATransform3DScale(startTransform, 0.90, 0.90, 1.0)
            startTransform = CATransform3DTranslate(startTransform, -cx, -cy, 0)

            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = startTransform
            scale.toValue = CATransform3DIdentity
            scale.duration = 0.18
            scale.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            cardLayer.add(scale, forKey: "confirmScaleIn")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = 1.0
        CATransaction.commit()
    }

    func dismiss() {
        guard !isHidden else { return }
        isHidden = true
        onConfirm = nil
        onCancel = nil
    }

    func confirm() {
        guard !isHidden else { return }
        confirmTapped()
    }

    func cancel() {
        guard !isHidden else { return }
        cancelTapped()
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if let bg = cardBackground, !bg.frame.contains(local) {
            cancelTapped()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Consume right-clicks so context menus don't open behind the modal
    }

    override func scrollWheel(with event: NSEvent) {
        // Consume scroll events so pages don't flip behind the modal
    }

    @objc private func cancelTapped() {
        let callback = onCancel
        dismiss()
        callback?()
    }

    @objc private func confirmTapped() {
        let callback = onConfirm
        dismiss()
        callback?()
    }
}
