import AppKit
import QuartzCore

final class ItemTileView: NSView {
    private(set) var item: LaunchpadItem

    private let contentLayer = CALayer()
    private let jiggleContainer = CALayer()
    private let mergeRingLayer = CALayer()
    private let focusRingLayer = CALayer()
    private let iconLayer = CALayer()
    private var liveClockLayer: LiveClockIconLayer?
    private var liveCalendarLayer: LiveCalendarIconLayer?
    private let folderPreviewLayer = FolderPreviewLayer()
    private let labelLayer = CATextLayer()
    private let runningDotLayer = CALayer()
    private let notificationBadgeLayer = CALayer()
    private let notificationBadgeText = CATextLayer()
    private let deleteBadgeLayer = CALayer()
    private let deleteCrossLayer = CAShapeLayer()

    private(set) var isJiggling = false
    private(set) var isMergeTarget = false
    private(set) var isKeyboardFocused = false
    private var iconSize: CGFloat = 92
    private var lastBadgeLayoutSize: CGFloat = -1
    private var lastFontLayoutSize: CGFloat = -1

    var isDeleteBadgeHit: ((NSPoint) -> Bool)? {
        return { [weak self] point in
            guard let self, self.isJiggling, let app = self.item.asApp, app.isRemovable else { return false }
            // Compute badge rect directly in tile coordinates (immune to ancestor CALayer transform)
            let badgeRect = CGRect(
                x: self.jiggleContainer.frame.origin.x + self.deleteBadgeLayer.frame.origin.x,
                y: self.jiggleContainer.frame.origin.y + self.deleteBadgeLayer.frame.origin.y,
                width: self.deleteBadgeLayer.frame.width,
                height: self.deleteBadgeLayer.frame.height
            )
            let expanded = badgeRect.insetBy(dx: -12, dy: -12)
            return expanded.contains(point)
        }
    }

    init(item: LaunchpadItem, frame: NSRect = .zero, loadIcon: Bool = true) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
        configure(with: item, loadIcon: loadIcon)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var onAccessibilityPress: (() -> Void)?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { item.displayName }
    override func accessibilityPerformPress() -> Bool {
        guard let onAccessibilityPress else { return false }
        onAccessibilityPress()
        return true
    }

    override var isFlipped: Bool { false }

    private func setupLayers() {
        contentLayer.masksToBounds = false
        layer?.addSublayer(contentLayer)

        mergeRingLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
        mergeRingLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.65).cgColor
        mergeRingLayer.borderWidth = 1.5
        mergeRingLayer.cornerCurve = .continuous
        mergeRingLayer.opacity = 0.0
        mergeRingLayer.isHidden = true
        contentLayer.addSublayer(mergeRingLayer)

        focusRingLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
        focusRingLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.72).cgColor
        focusRingLayer.borderWidth = 1.75
        focusRingLayer.cornerCurve = .continuous
        focusRingLayer.opacity = 0.0
        focusRingLayer.isHidden = true
        contentLayer.addSublayer(focusRingLayer)

        // Jiggle container holds icon + folder preview + delete badge so they wobble seamlessly as one unit
        jiggleContainer.masksToBounds = false
        contentLayer.addSublayer(jiggleContainer)

        // macOS app icons already carry their own baked shadow; avoid expensive dynamic per-frame GPU shadow blur across 100+ tiles during swipes
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.masksToBounds = false
        iconLayer.allowsEdgeAntialiasing = false
        jiggleContainer.addSublayer(iconLayer)

        folderPreviewLayer.isHidden = true
        jiggleContainer.addSublayer(folderPreviewLayer)

        // Red notification badge pill at top-right of icon
        notificationBadgeLayer.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).cgColor
        notificationBadgeLayer.shadowColor = NSColor.black.cgColor
        notificationBadgeLayer.shadowOpacity = 0.32
        notificationBadgeLayer.shadowRadius = 4
        notificationBadgeLayer.shadowOffset = CGSize(width: 0, height: -1.5)
        notificationBadgeLayer.isHidden = true
        jiggleContainer.addSublayer(notificationBadgeLayer)

        notificationBadgeText.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        notificationBadgeText.fontSize = 12
        notificationBadgeText.foregroundColor = NSColor.white.cgColor
        notificationBadgeText.alignmentMode = .center
        notificationBadgeText.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        notificationBadgeLayer.addSublayer(notificationBadgeText)

        // Crisp circular delete badge with geometrically centered vector ×
        deleteBadgeLayer.backgroundColor = NSColor(calibratedWhite: 0.90, alpha: 0.96).cgColor
        deleteBadgeLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.55).cgColor
        deleteBadgeLayer.borderWidth = 0.75
        deleteBadgeLayer.masksToBounds = false
        deleteBadgeLayer.shadowColor = NSColor.black.cgColor
        deleteBadgeLayer.shadowOpacity = 0.36
        deleteBadgeLayer.shadowRadius = 4
        deleteBadgeLayer.shadowOffset = CGSize(width: 0, height: -1.5)
        deleteBadgeLayer.opacity = 0.0
        deleteBadgeLayer.isHidden = true
        jiggleContainer.addSublayer(deleteBadgeLayer)

        deleteCrossLayer.fillColor = nil
        deleteCrossLayer.strokeColor = NSColor(calibratedWhite: 0.14, alpha: 0.92).cgColor
        deleteCrossLayer.lineWidth = 2.0
        deleteCrossLayer.lineCap = .round
        deleteCrossLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        deleteBadgeLayer.addSublayer(deleteCrossLayer)

        let initScale = NSScreen.main?.backingScaleFactor ?? 2.0
        labelLayer.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        labelLayer.fontSize = 13
        labelLayer.foregroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.96).cgColor
        labelLayer.alignmentMode = .center
        labelLayer.truncationMode = .end
        labelLayer.isWrapped = false
        labelLayer.contentsScale = initScale
        labelLayer.shadowColor = NSColor.black.cgColor
        labelLayer.shadowOpacity = 0.58
        labelLayer.shadowRadius = 1.5
        labelLayer.shadowOffset = CGSize(width: 0, height: -1)
        contentLayer.addSublayer(labelLayer)

        runningDotLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.90).cgColor
        runningDotLayer.shadowColor = NSColor.black.cgColor
        runningDotLayer.shadowOpacity = 0.45
        runningDotLayer.shadowRadius = 1.5
        runningDotLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        runningDotLayer.isHidden = true
        contentLayer.addSublayer(runningDotLayer)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        labelLayer.contentsScale = scale
        notificationBadgeText.contentsScale = scale
        deleteCrossLayer.contentsScale = scale
        liveCalendarLayer?.updateContentsScale(scale)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        contentLayer.frame = bounds
        let showLabels = AppSettings.shared.showAppLabels
        let labelHeight: CGFloat = showLabels ? 20 : 0
        let labelGap: CGFloat = showLabels ? 7 : 0
        let availableHeight = max(bounds.height - (showLabels ? 28 : 10), 44)
        let widthFactor: CGFloat = showLabels ? 0.72 : 0.78
        let maxIcon: CGFloat = showLabels ? 108 : 120
        iconSize = min(bounds.width * widthFactor, availableHeight * 0.90, maxIcon)
        let iconX = (bounds.width - iconSize) / 2.0
        let totalBlockHeight = iconSize + labelGap + labelHeight
        let blockBottom = (bounds.height - totalBlockHeight) / 2.0
        let iconY = blockBottom + labelHeight + labelGap
        let iconFrame = CGRect(x: iconX, y: iconY, width: iconSize, height: iconSize)

        jiggleContainer.frame = iconFrame
        iconLayer.frame = jiggleContainer.bounds
        liveClockLayer?.frame = jiggleContainer.bounds
        liveCalendarLayer?.frame = jiggleContainer.bounds
        folderPreviewLayer.frame = jiggleContainer.bounds
        layoutNotificationBadge()

        let mergePad = iconSize * 0.12
        let mergeFrame = iconFrame.insetBy(dx: -mergePad, dy: -mergePad)
        mergeRingLayer.frame = mergeFrame
        mergeRingLayer.cornerRadius = mergeFrame.width * 0.25

        let focusFrame = iconFrame.insetBy(dx: -7, dy: -7)
        focusRingLayer.frame = focusFrame
        focusRingLayer.cornerRadius = focusFrame.width * 0.24

        labelLayer.isHidden = false
        labelLayer.opacity = showLabels ? 1.0 : 0.0
        labelLayer.frame = CGRect(x: 2, y: blockBottom, width: bounds.width - 4, height: 20)

        let dotSize: CGFloat = 4.5
        let dotY: CGFloat = showLabels ? max(0, blockBottom - dotSize - 2) : max(0, iconY - dotSize - 4)
        runningDotLayer.frame = CGRect(
            x: (bounds.width - dotSize) / 2.0,
            y: dotY,
            width: dotSize,
            height: dotSize
        )
        runningDotLayer.cornerRadius = dotSize / 2.0

        // Position delete badge at top-left corner of the icon & draw geometrically centered ×
        let badgeSize: CGFloat = 24
        deleteBadgeLayer.frame = CGRect(x: -6, y: iconSize - badgeSize + 6, width: badgeSize, height: badgeSize)
        if lastBadgeLayoutSize != badgeSize {
            lastBadgeLayoutSize = badgeSize
            deleteBadgeLayer.cornerRadius = badgeSize / 2.0
            deleteBadgeLayer.shadowPath = CGPath(ellipseIn: deleteBadgeLayer.bounds, transform: nil)

            deleteCrossLayer.frame = deleteBadgeLayer.bounds
            let center = badgeSize / 2.0
            let arm: CGFloat = 4.2
            let path = CGMutablePath()
            path.move(to: CGPoint(x: center - arm, y: center - arm))
            path.addLine(to: CGPoint(x: center + arm, y: center + arm))
            path.move(to: CGPoint(x: center + arm, y: center - arm))
            path.addLine(to: CGPoint(x: center - arm, y: center + arm))
            deleteCrossLayer.path = path
        }

        let fontSize = (max(11.5, min(13.5, iconSize * 0.135)) * 2.0).rounded() / 2.0
        if abs(lastFontLayoutSize - fontSize) >= 0.5 {
            lastFontLayoutSize = fontSize
            labelLayer.fontSize = fontSize
            labelLayer.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        }

        CATransaction.commit()
    }

    func configure(with item: LaunchpadItem, loadIcon: Bool = true) {
        self.item = item
        labelLayer.string = item.displayName

        switch item {
        case .app(let app):
            folderPreviewLayer.isHidden = true
            let useLiveClock = (app.bundleID == "com.apple.clock") && LiveClockIconLayer.hasNativeDial
            let useLiveCalendar = (app.bundleID == "com.apple.iCal")
            iconLayer.isHidden = useLiveClock || useLiveCalendar
            if useLiveClock {
                liveCalendarLayer?.isHidden = true
                let clockLayer = ensureLiveClockLayer()
                clockLayer.isHidden = false
                clockLayer.frame = jiggleContainer.bounds
                clockLayer.startTicking()
            } else if useLiveCalendar {
                liveClockLayer?.isHidden = true
                liveClockLayer?.stopTicking()
                let calendarLayer = ensureLiveCalendarLayer()
                calendarLayer.isHidden = false
                calendarLayer.frame = jiggleContainer.bounds
                calendarLayer.reloadAppearanceAndDate(force: true)
            } else {
                liveClockLayer?.isHidden = true
                liveClockLayer?.stopTicking()
                liveCalendarLayer?.isHidden = true
                if loadIcon {
                    let cache = IconCache.shared
                    if let cached = cache.cachedIcon(for: app.path, size: 128) {
                        iconLayer.contents = cached
                    } else {
                        iconLayer.contents = nil
                        let expectedID = item.id
                        cache.loadIconAsync(for: app.path, size: 128) { [weak self] image in
                            guard let self, self.item.id == expectedID else { return }
                            self.iconLayer.contents = image
                        }
                    }
                } else {
                    iconLayer.contents = nil
                }
            }
        case .folder(let folder):
            iconLayer.isHidden = true
            liveClockLayer?.isHidden = true
            liveClockLayer?.stopTicking()
            liveCalendarLayer?.isHidden = true
            folderPreviewLayer.isHidden = false
            if loadIcon {
                folderPreviewLayer.update(with: folder.apps, iconCache: .shared)
            } else {
                folderPreviewLayer.releaseIconContents()
            }
        }

        let showLabels = AppSettings.shared.showAppLabels
        labelLayer.isHidden = false
        labelLayer.opacity = showLabels ? 1.0 : 0.0
        updateNotificationBadge()
        updateRunningIndicator()
        updateDeleteBadgeVisibility(animated: false)
    }

    func refreshIcon() {
        configure(with: item)
        needsLayout = true
    }

    func updateLabelVisibility(animated: Bool) {
        let showLabels = AppSettings.shared.showAppLabels
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            needsLayout = true
            layoutSubtreeIfNeeded()
            return
        }

        let targetOpacity: Float = showLabels ? 1.0 : 0.0
        let oldIconFrame = jiggleContainer.frame
        let oldScale = oldIconFrame.width > 0 ? oldIconFrame.width : 1.0
        let oldLabelY = labelLayer.position.y
        let oldLabelOpacity = labelLayer.presentation()?.opacity ?? labelLayer.opacity

        // Apply final geometry with actions disabled so hit-testing stays accurate
        needsLayout = true
        layoutSubtreeIfNeeded()

        let newIconFrame = jiggleContainer.frame
        let scaleRatio = oldScale / max(newIconFrame.width, 1.0)
        let dx = oldIconFrame.midX - newIconFrame.midX
        let dy = oldIconFrame.midY - newIconFrame.midY
        let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
        let duration: CFTimeInterval = 0.28

        var startTransform = CATransform3DMakeTranslation(dx, dy, 0)
        startTransform = CATransform3DScale(startTransform, scaleRatio, scaleRatio, 1.0)

        let iconAnim = CABasicAnimation(keyPath: "transform")
        iconAnim.fromValue = startTransform
        iconAnim.toValue = CATransform3DIdentity
        iconAnim.duration = duration
        iconAnim.timingFunction = timing
        jiggleContainer.add(iconAnim, forKey: "labelToggleIcon")

        let labelFade = CABasicAnimation(keyPath: "opacity")
        labelFade.fromValue = oldLabelOpacity
        labelFade.toValue = targetOpacity
        labelFade.duration = showLabels ? 0.24 : 0.16
        labelFade.timingFunction = CAMediaTimingFunction(name: showLabels ? .easeOut : .easeIn)
        labelLayer.add(labelFade, forKey: "labelToggleFade")

        let labelSlide = CABasicAnimation(keyPath: "position.y")
        labelSlide.fromValue = oldLabelY
        labelSlide.toValue = labelLayer.position.y
        labelSlide.duration = duration
        labelSlide.timingFunction = timing
        labelLayer.add(labelSlide, forKey: "labelToggleSlide")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        labelLayer.isHidden = false
        labelLayer.opacity = targetOpacity
        CATransaction.commit()
    }

    private func ensureLiveClockLayer() -> LiveClockIconLayer {
        if let existing = liveClockLayer {
            return existing
        }
        let clock = LiveClockIconLayer()
        clock.frame = jiggleContainer.bounds
        jiggleContainer.insertSublayer(clock, below: notificationBadgeLayer)
        liveClockLayer = clock
        return clock
    }

    private func ensureLiveCalendarLayer() -> LiveCalendarIconLayer {
        if let existing = liveCalendarLayer {
            return existing
        }
        let calendar = LiveCalendarIconLayer()
        calendar.frame = jiggleContainer.bounds
        if let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor {
            calendar.updateContentsScale(scale)
        }
        jiggleContainer.insertSublayer(calendar, below: notificationBadgeLayer)
        liveCalendarLayer = calendar
        return calendar
    }

    func updateRunningIndicator() {
        guard AppSettings.shared.showRunningIndicators else {
            runningDotLayer.isHidden = true
            return
        }
        let isRunning: Bool
        switch item {
        case .app(let app):
            isRunning = RunningAppsService.shared.isRunning(bundleID: app.bundleID)
        case .folder(let folder):
            isRunning = folder.apps.contains { RunningAppsService.shared.isRunning(bundleID: $0.bundleID) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        runningDotLayer.isHidden = !isRunning
        CATransaction.commit()
    }

    func setClockTicking(_ ticking: Bool) {
        if case .app(let app) = item, app.bundleID == "com.apple.clock", LiveClockIconLayer.hasNativeDial {
            if ticking {
                ensureLiveClockLayer().startTicking()
            } else {
                liveClockLayer?.stopTicking()
            }
        }
    }

    func updateNotificationBadge() {
        let badgeString: String?
        switch item {
        case .app(let app):
            badgeString = BadgeService.shared.badge(for: app.bundleID)
        case .folder(let folder):
            let total = BadgeService.shared.totalBadgeCount(for: folder.apps)
            badgeString = total > 0 ? "\(total)" : nil
        }

        guard let text = badgeString, !text.isEmpty else {
            notificationBadgeLayer.isHidden = true
            return
        }

        notificationBadgeText.string = text
        notificationBadgeLayer.isHidden = false
        layoutNotificationBadge()
    }

    private func layoutNotificationBadge() {
        guard !notificationBadgeLayer.isHidden else { return }
        let text = (notificationBadgeText.string as? String) ?? ""
        let badgeHeight = max(20, min(26, iconSize * 0.24))
        let fontSize = round(badgeHeight * 0.56)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        notificationBadgeText.font = font
        notificationBadgeText.fontSize = fontSize

        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let badgeWidth = max(badgeHeight, ceil(textWidth) + badgeHeight * 0.58)
        let x = iconSize - badgeWidth + 6
        let y = iconSize - badgeHeight + 6

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        notificationBadgeLayer.frame = CGRect(x: x, y: y, width: badgeWidth, height: badgeHeight)
        notificationBadgeLayer.cornerRadius = badgeHeight / 2.0
        notificationBadgeLayer.shadowPath = CGPath(roundedRect: notificationBadgeLayer.bounds, cornerWidth: badgeHeight / 2.0, cornerHeight: badgeHeight / 2.0, transform: nil)
        let textH = fontSize * 1.2
        notificationBadgeText.frame = CGRect(x: 0, y: (badgeHeight - textH) / 2.0 - 0.5, width: badgeWidth, height: textH)
        CATransaction.commit()
    }

    func setPressed(_ pressed: Bool) {
        let targetScale: CGFloat = pressed ? 0.92 : 1.0
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.11)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        contentLayer.transform = CATransform3DMakeScale(targetScale, targetScale, 1.0)
        CATransaction.commit()
    }

    func setLifted(_ lifted: Bool) {
        let scale: CGFloat = lifted ? 1.12 : 1.0
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = (contentLayer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1.0
        anim.toValue = scale
        anim.duration = 0.16
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
        contentLayer.add(anim, forKey: "liftScale")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.transform = CATransform3DMakeScale(scale, scale, 1.0)
        // Keep resting tiles shadow-free (macOS icons bake their own shadow) to avoid per-frame GPU blur.
        iconLayer.shadowOpacity = lifted ? 0.36 : 0.0
        iconLayer.shadowRadius = lifted ? 14 : 0
        CATransaction.commit()
    }

    func playLaunchPulse() {
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1.0, 1.18, 1.08]
        pulse.keyTimes = [0.0, 0.45, 1.0]
        pulse.duration = 0.24
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        contentLayer.add(pulse, forKey: "launchPulse")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.22
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        contentLayer.add(fade, forKey: "launchFade")
    }

    func setMergeTarget(_ active: Bool) {
        guard isMergeTarget != active else { return }
        isMergeTarget = active

        if active {
            mergeRingLayer.isHidden = false
        }

        let opacityTarget: Float = active ? 1.0 : 0.0
        let scaleTarget: CGFloat = active ? 1.08 : 0.92

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = mergeRingLayer.presentation()?.opacity ?? mergeRingLayer.opacity
        fadeAnim.toValue = opacityTarget
        fadeAnim.duration = 0.18
        mergeRingLayer.add(fadeAnim, forKey: "mergeFade")

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = active ? 0.88 : 1.08
        scaleAnim.toValue = scaleTarget
        scaleAnim.duration = 0.22
        scaleAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.15, 0.3, 1.0)
        mergeRingLayer.add(scaleAnim, forKey: "mergeScale")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mergeRingLayer.opacity = opacityTarget
        mergeRingLayer.transform = CATransform3DMakeScale(scaleTarget, scaleTarget, 1.0)
        if !active {
            mergeRingLayer.isHidden = true
        }
        CATransaction.commit()
    }

    func setKeyboardFocused(_ focused: Bool) {
        guard isKeyboardFocused != focused else { return }
        isKeyboardFocused = focused

        if focused {
            focusRingLayer.isHidden = false
        }

        let target: Float = focused ? 1.0 : 0.0
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = focusRingLayer.presentation()?.opacity ?? focusRingLayer.opacity
        anim.toValue = target
        anim.duration = 0.14
        focusRingLayer.add(anim, forKey: "focusFade")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusRingLayer.opacity = target
        if !focused {
            focusRingLayer.isHidden = true
        }
        CATransaction.commit()
    }

    func setJiggling(_ jiggling: Bool) {
        guard isJiggling != jiggling else { return }
        isJiggling = jiggling
        updateDeleteBadgeVisibility(animated: true)

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return
        }

        if jiggling {
            let phaseOffset = Double.random(in: 0.0...0.26)
            let rotDuration = 0.125 + Double.random(in: -0.012...0.012)
            let maxAngle: CGFloat = 0.032 // ~1.83 degrees, identical to Apple's gentle wobble

            // Smooth sinusoidal ease-in-out autoreversing wobble (zero sharp snapping at peaks!)
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = -maxAngle
            rotation.toValue = maxAngle
            rotation.duration = rotDuration
            rotation.autoreverses = true
            rotation.repeatCount = .infinity
            rotation.timeOffset = phaseOffset
            rotation.timingFunction = CAMediaTimingFunction(controlPoints: 0.37, 0.0, 0.63, 1.0)

            let drift = CABasicAnimation(keyPath: "transform.translation.y")
            drift.fromValue = -0.75
            drift.toValue = 0.75
            drift.duration = 0.155 + Double.random(in: -0.015...0.015)
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timeOffset = phaseOffset * 0.65
            drift.timingFunction = CAMediaTimingFunction(controlPoints: 0.37, 0.0, 0.63, 1.0)

            jiggleContainer.add(rotation, forKey: "jiggleRotation")
            jiggleContainer.add(drift, forKey: "jiggleBounce")
        } else {
            // Smoothly settle back to upright instead of snapping
            let currentAngle = (jiggleContainer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
            let currentY = (jiggleContainer.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? 0
            jiggleContainer.removeAnimation(forKey: "jiggleRotation")
            jiggleContainer.removeAnimation(forKey: "jiggleBounce")

            let settleRot = CABasicAnimation(keyPath: "transform.rotation.z")
            settleRot.fromValue = currentAngle
            settleRot.toValue = 0
            settleRot.duration = 0.16
            settleRot.timingFunction = CAMediaTimingFunction(name: .easeOut)
            jiggleContainer.add(settleRot, forKey: "settleRot")

            let settleY = CABasicAnimation(keyPath: "transform.translation.y")
            settleY.fromValue = currentY
            settleY.toValue = 0
            settleY.duration = 0.16
            settleY.timingFunction = CAMediaTimingFunction(name: .easeOut)
            jiggleContainer.add(settleY, forKey: "settleY")
        }
    }

    func updateDeleteBadgeVisibility(animated: Bool) {
        let shouldShow: Bool
        if isJiggling, case .app(let app) = item {
            shouldShow = app.isRemovable
        } else {
            shouldShow = false
        }

        let target: Float = shouldShow ? 1.0 : 0.0
        if shouldShow {
            deleteBadgeLayer.isHidden = false
        }
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = deleteBadgeLayer.presentation()?.opacity ?? deleteBadgeLayer.opacity
            fade.toValue = target
            fade.duration = 0.16
            deleteBadgeLayer.add(fade, forKey: "badgeFade")

            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = shouldShow ? 0.55 : 1.0
            pop.toValue = shouldShow ? 1.0 : 0.65
            pop.duration = 0.18
            pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.2, 0.3, 1.0)
            deleteBadgeLayer.add(pop, forKey: "badgeScale")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        deleteBadgeLayer.opacity = target
        if !shouldShow {
            deleteBadgeLayer.isHidden = true
        }
        CATransaction.commit()
    }

    func resetTransientVisuals() {
        contentLayer.removeAnimation(forKey: "launchPulse")
        contentLayer.removeAnimation(forKey: "launchFade")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.opacity = 1.0
        contentLayer.transform = CATransform3DIdentity
        CATransaction.commit()
        setMergeTarget(false)
    }

    func hitTestIconFrame() -> CGRect {
        let localIcon = jiggleContainer.frame
        return CGRect(
            x: frame.origin.x + localIcon.origin.x,
            y: frame.origin.y + localIcon.origin.y,
            width: localIcon.width,
            height: localIcon.height
        )
    }

    /// Tight hit rect matching the visible app icon (excluding wide label bounds & transparent .icns margin)
    /// so clicking anywhere in the gaps between apps cleanly dismisses OldPad.
    func hitTestContentFrame() -> CGRect {
        let iconRect = jiggleContainer.frame
        let padX = iconRect.width * 0.08
        let padY = iconRect.height * 0.08
        let tight = iconRect.insetBy(dx: padX, dy: padY)
        return CGRect(
            x: frame.origin.x + tight.origin.x,
            y: frame.origin.y + tight.origin.y,
            width: tight.width,
            height: tight.height
        )
    }

    func releaseIconContents() {
        iconLayer.contents = nil
        folderPreviewLayer.releaseIconContents()
    }

    func restoreIconIfNeeded() {
        switch item {
        case .app(let app):
            if !iconLayer.isHidden && iconLayer.contents == nil {
                let cache = IconCache.shared
                if let cached = cache.cachedIcon(for: app.path, size: 128) {
                    iconLayer.contents = cached
                } else {
                    let expectedID = item.id
                    cache.loadIconAsync(for: app.path, size: 128) { [weak self] image in
                        guard let self, self.item.id == expectedID else { return }
                        self.iconLayer.contents = image
                    }
                }
            }
        case .folder(let folder):
            if !folderPreviewLayer.isHidden {
                folderPreviewLayer.restoreIfNeeded(with: folder.apps, iconCache: .shared)
            }
        }
    }

    func setLightweightShadows(_ lightweight: Bool) {
        iconLayer.shadowOpacity = lightweight ? 0.0 : 0.26
    }
}
