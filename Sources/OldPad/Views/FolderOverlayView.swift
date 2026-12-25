import AppKit
import QuartzCore

final class FolderOverlayView: NSView, NSTextFieldDelegate {
    private(set) var folder: FolderItem?
    private let titleField = NSTextField()
    private let panelContainer = NSView()
    private let panelShadowLayer = CALayer()
    private let panelView = NSView()
    private let sheenLayer = CAGradientLayer()
    private let borderLayer = CALayer()
    private let contentContainer = NSView()
    private let trackView = NSView()
    private let pageIndicator = PageIndicatorView()

    private var tiles: [ItemTileView] = []
    private var tileCacheByFolderID: [UUID: [ItemTileView]] = [:]
    private var currentPage: Int = 0
    private var scrollOffset: CGFloat = 0
    private var isScrollTracking = false
    private var lastScrollVelocityX: CGFloat = 0
    private var lastScrollTimestamp: TimeInterval = 0
    private var wheelAccumulator: CGFloat = 0
    private var wheelFlipCooldown = false
    private var lastAnchorRect: NSRect?
    private let folderColumns = 3
    private let folderRows = 3
    private let gridPadX: CGFloat = 26
    private let gridPadTop: CGFloat = 26
    private let gridPadBottom: CGFloat = 34
    private var itemsPerPage: Int { folderColumns * folderRows }

    // Drag inside/out state
    private var mouseDownPoint: NSPoint?
    private var mouseDownTile: ItemTileView?
    private var draggedTile: ItemTileView?
    private var draggedIndex: Int?
    private var dragOffset: NSPoint = .zero
    private var hasTriggeredDragOut = false
    private var dragOutTimer: Timer?
    private var longPressTimer: Timer?

    private(set) var isJiggling = false

    var onCloseRequested: (() -> Void)?
    var onTitleChanged: ((UUID, String) -> Void)?
    var onAppLaunched: ((AppItem, ItemTileView) -> Void)?
    var onReorder: ((UUID, [AppItem]) -> Void)?
    var onDragOutApp: ((UUID, AppItem, NSPoint) -> Void)?
    var onRequestJiggle: (() -> Void)?
    var onDeleteApp: ((AppItem) -> Void)?
    var onContextMenu: ((AppItem, NSEvent) -> Void)?

    var isEditingTitle: Bool {
        guard let editor = titleField.currentEditor() else { return false }
        return window?.firstResponder === editor
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { folder?.title ?? "Folder" }
    override func accessibilityChildren() -> [Any]? {
        guard !isHidden else { return [] }
        let pageStart = currentPage * itemsPerPage
        let pageEnd = min(pageStart + itemsPerPage, tiles.count)
        var children: [Any] = [titleField]
        if pageStart < pageEnd {
            for tile in tiles[pageStart..<pageEnd] {
                children.append(tile)
            }
        }
        if !pageIndicator.isHidden {
            children.append(pageIndicator)
        }
        return children
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        // Let inline title editor and page dots receive clicks normally
        if titleField.frame.contains(local) {
            return titleField.hitTest(local) ?? titleField
        }
        let inPanel = panelView.convert(local, from: self)
        if !pageIndicator.isHidden && pageIndicator.frame.contains(inPanel) {
            return pageIndicator
        }
        // Route all other clicks/drags directly to FolderOverlayView so the very first drag always registers
        return self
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
        // Container holds both the dark frosted shelf and title so they animate together as one smooth GPU unit
        panelContainer.wantsLayer = true
        panelContainer.layer?.masksToBounds = false
        addSubview(panelContainer)

        titleField.delegate = self
        titleField.isBordered = false
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.alignment = .center
        titleField.font = NSFont.systemFont(ofSize: 30, weight: .light)
        titleField.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.96)
        titleField.lineBreakMode = .byTruncatingTail
        panelContainer.addSubview(titleField)

        // Dedicated shadow layer behind panelView so masksToBounds = true on panelView doesn't clip the shadow
        panelShadowLayer.backgroundColor = NSColor.clear.cgColor
        panelShadowLayer.shadowColor = NSColor.black.cgColor
        panelShadowLayer.shadowOpacity = 0.36
        panelShadowLayer.shadowRadius = 28
        panelShadowLayer.shadowOffset = CGSize(width: 0, height: -10)
        panelContainer.layer?.addSublayer(panelShadowLayer)

        // Pure GPU-composited dark frosted folder shelf (locked 120Hz — no WindowServer blur stalls on open/close/swipe)
        panelView.wantsLayer = true
        panelView.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 0.72).cgColor
        panelView.layer?.cornerRadius = 36
        panelView.layer?.cornerCurve = .continuous
        panelView.layer?.masksToBounds = true
        panelContainer.addSubview(panelView)

        sheenLayer.colors = [
            NSColor(calibratedWhite: 1.0, alpha: 0.11).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: 0.02).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.08).cgColor
        ]
        sheenLayer.locations = [0.0, 0.45, 1.0]
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        panelView.layer?.addSublayer(sheenLayer)

        borderLayer.borderWidth = 0.85
        borderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
        borderLayer.cornerRadius = 36
        borderLayer.cornerCurve = .continuous
        panelView.layer?.addSublayer(borderLayer)

        // Clip at panelView's exact rounded border (cornerRadius = 36, continuous) so icons vanish right at the folder edge
        contentContainer.wantsLayer = true
        contentContainer.layer?.masksToBounds = false
        panelView.addSubview(contentContainer)

        trackView.wantsLayer = true
        trackView.layer?.masksToBounds = false
        contentContainer.addSubview(trackView)

        pageIndicator.onSelectPage = { [weak self] page in
            self?.goToPage(page, animated: true)
        }
        panelView.addSubview(pageIndicator)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panelContainer.frame = bounds

        let panelSide = min(bounds.width * 0.56, bounds.height * 0.60, 520)
        let panelWidth = panelSide
        let panelHeight = panelSide
        let panelX = (bounds.width - panelWidth) / 2.0
        let panelY = (bounds.height - panelHeight) / 2.0 - 20

        panelView.frame = NSRect(x: panelX, y: panelY, width: panelWidth, height: panelHeight)
        panelShadowLayer.frame = panelView.frame
        panelShadowLayer.shadowPath = CGPath(roundedRect: panelShadowLayer.bounds, cornerWidth: 36, cornerHeight: 36, transform: nil)
        panelView.layer?.cornerRadius = 36
        borderLayer.cornerRadius = 36
        sheenLayer.frame = panelView.bounds
        borderLayer.frame = panelView.bounds
        contentContainer.frame = panelView.bounds
        trackView.frame = contentContainer.bounds
        pageIndicator.frame = NSRect(x: 0, y: 8, width: panelWidth, height: 22)
        titleField.frame = NSRect(x: panelX - 60, y: panelY + panelHeight + 22, width: panelWidth + 120, height: 42)
        CATransaction.commit()

        layoutTiles(animated: false)
    }

    func present(folder: FolderItem, fromAnchorRect anchorRect: NSRect?, animated: Bool) {
        self.folder = folder
        self.lastAnchorRect = anchorRect
        self.currentPage = 0
        self.scrollOffset = 0
        self.isScrollTracking = false
        self.lastScrollVelocityX = 0
        self.wheelAccumulator = 0
        trackView.layer?.removeAnimation(forKey: "trackSlide")
        titleField.stringValue = folder.title
        isHidden = false
        rebuildTiles()
        if panelView.bounds.width <= 0 {
            needsLayout = true
            layoutSubtreeIfNeeded()
        } else {
            layoutTiles(animated: false)
        }

        clearAnimations()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panelView.layer?.transform = CATransform3DIdentity
        titleField.layer?.opacity = 1.0
        layer?.opacity = 1.0
        CATransaction.commit()

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let startTransform = folderTransform(toward: anchorRect, scale: 0.28)

            let spring = CASpringAnimation(keyPath: "transform")
            spring.fromValue = startTransform
            spring.toValue = CATransform3DIdentity
            spring.mass = 0.85
            spring.stiffness = 460.0
            spring.damping = 34.0
            spring.duration = spring.settlingDuration
            panelView.layer?.add(spring, forKey: "folderOpen")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.14
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer?.add(fade, forKey: "folderFadeIn")

            let titleSlide = CABasicAnimation(keyPath: "transform.translation.y")
            titleSlide.fromValue = -12.0
            titleSlide.toValue = 0.0
            titleSlide.duration = 0.18
            titleSlide.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            titleField.layer?.add(titleSlide, forKey: "titleSlideIn")
        }
    }

    func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
        commitTitleEdit()
        cancelDragState()

        guard !isHidden else {
            completion?()
            return
        }

        clearAnimations()

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let endTransform = folderTransform(toward: lastAnchorRect, scale: 0.14)
            let startTransform = panelView.layer?.presentation()?.transform ?? CATransform3DIdentity
            let startOpacity = layer?.presentation()?.opacity ?? 1.0

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                guard let self else { return }
                if self.layer?.opacity == 0.0 {
                    self.isHidden = true
                    self.folder = nil
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.panelView.layer?.transform = CATransform3DIdentity
                CATransaction.commit()
                completion?()
            }

            let closeAnim = CABasicAnimation(keyPath: "transform")
            closeAnim.fromValue = startTransform
            closeAnim.toValue = endTransform
            closeAnim.duration = 0.23
            closeAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.0, 0.75, 0.35)
            panelView.layer?.add(closeAnim, forKey: "folderCloseTransform")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = startOpacity
            fade.toValue = 0.0
            fade.duration = 0.21
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer?.add(fade, forKey: "folderCloseFade")

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panelView.layer?.transform = endTransform
            layer?.opacity = 0.0
            CATransaction.commit()

            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panelView.layer?.transform = CATransform3DIdentity
            layer?.opacity = 0.0
            CATransaction.commit()
            isHidden = true
            folder = nil
            completion?()
        }
    }

    private func clearAnimations() {
        layer?.removeAnimation(forKey: "folderFadeIn")
        layer?.removeAnimation(forKey: "folderCloseFade")
        panelView.layer?.removeAnimation(forKey: "folderOpen")
        panelView.layer?.removeAnimation(forKey: "folderCloseTransform")
        titleField.layer?.removeAnimation(forKey: "titleSlideIn")
    }

    private func folderTransform(toward anchorRect: NSRect?, scale: CGFloat) -> CATransform3D {
        let localCenterX = panelView.bounds.width / 2.0
        let localCenterY = panelView.bounds.height / 2.0
        let panelCenterX = panelView.frame.midX
        let panelCenterY = panelView.frame.midY
        let targetX = anchorRect?.midX ?? panelCenterX
        let targetY = anchorRect?.midY ?? panelCenterY
        let dx = targetX - panelCenterX
        let dy = targetY - panelCenterY

        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, dx + localCenterX, dy + localCenterY, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -localCenterX, -localCenterY, 0)
        return t
    }

    func updateFolder(_ updated: FolderItem) {
        self.folder = updated
        titleField.stringValue = updated.title
        rebuildTiles()
        layoutTiles(animated: true)
    }

    func setJiggling(_ jiggling: Bool) {
        isJiggling = jiggling
        for tile in tiles {
            tile.setJiggling(jiggling)
        }
    }

    func refreshIcons() {
        for tile in tiles {
            tile.refreshIcon()
        }
        layoutTiles(animated: false)
    }

    func updateLabelVisibility(animated: Bool) {
        for tile in tiles {
            tile.updateLabelVisibility(animated: animated && !isHidden)
        }
        for (_, cachedTiles) in tileCacheByFolderID {
            for tile in cachedTiles where !tiles.contains(where: { $0 === tile }) {
                tile.updateLabelVisibility(animated: false)
            }
        }
    }

    func updateBadges() {
        for tile in tiles {
            tile.updateNotificationBadge()
        }
    }

    func updateRunningIndicators() {
        for tile in tiles {
            tile.updateRunningIndicator()
        }
    }

    func setClockTicking(_ ticking: Bool) {
        for tile in tiles {
            tile.setClockTicking(ticking)
        }
    }

    func commitTitleEdit() {
        guard isEditingTitle, let folder else { return }
        window?.makeFirstResponder(window?.contentView)
        let newTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = newTitle.isEmpty ? "Folder" : newTitle
        titleField.stringValue = finalTitle
        if finalTitle != folder.title {
            self.folder?.title = finalTitle
            onTitleChanged?(folder.id, finalTitle)
        }
    }

    func evictUnusedFolders(keeping validIDs: Set<UUID>) {
        tileCacheByFolderID = tileCacheByFolderID.filter { validIDs.contains($0.key) }
    }

    func releaseCachedIcons() {
        for (id, cachedTiles) in tileCacheByFolderID where id != folder?.id {
            for tile in cachedTiles {
                tile.releaseIconContents()
            }
        }
        if isHidden {
            for tile in tiles {
                tile.releaseIconContents()
            }
        }
    }

    private func rebuildTiles() {
        for tile in tiles {
            tile.removeFromSuperview()
        }
        tiles.removeAll()

        guard let folder else { return }
        if let cached = tileCacheByFolderID[folder.id],
           cached.count == folder.apps.count,
           zip(cached, folder.apps).allSatisfy({ $0.0.item == .app($0.1) }) {
            for tile in cached {
                tile.restoreIconIfNeeded()
                tile.setJiggling(isJiggling)
                trackView.addSubview(tile)
                tiles.append(tile)
            }
        } else {
            for app in folder.apps {
                let tile = ItemTileView(item: .app(app))
                tile.onAccessibilityPress = { [weak self, weak tile] in
                    guard let self, let tile, let app = tile.item.asApp else { return }
                    self.onAppLaunched?(app, tile)
                }
                tile.setLightweightShadows(true)
                tile.setJiggling(isJiggling)
                trackView.addSubview(tile)
                tiles.append(tile)
            }
            tileCacheByFolderID[folder.id] = tiles
        }

        let pageCount = max(1, Int(ceil(Double(folder.apps.count) / Double(itemsPerPage))))
        currentPage = min(currentPage, pageCount - 1)
        scrollOffset = -CGFloat(currentPage) * contentContainer.bounds.width
        pageIndicator.update(pageCount: pageCount, currentPage: currentPage)
    }

    private func layoutTiles(animated: Bool) {
        guard contentContainer.bounds.width > 0 else { return }
        let pageW = contentContainer.bounds.width
        let gridW = max(1, pageW - gridPadX * 2)
        let gridH = max(1, contentContainer.bounds.height - gridPadTop - gridPadBottom)
        let cellW = gridW / CGFloat(folderColumns)
        let cellH = gridH / CGFloat(folderRows)

        if !isScrollTracking && draggedTile == nil {
            scrollOffset = -CGFloat(currentPage) * pageW
            applyTrackTransform(offsetX: scrollOffset)
        }

        for (idx, tile) in tiles.enumerated() {
            if tile === draggedTile { continue }
            let page = idx / itemsPerPage
            let inPage = idx % itemsPerPage
            let row = inPage / folderColumns
            let col = inPage % folderColumns
            let x = CGFloat(page) * pageW + gridPadX + CGFloat(col) * cellW
            let y = gridPadBottom + gridH - CGFloat(row + 1) * cellH
            let target = NSRect(x: x, y: y, width: cellW, height: cellH)

            if animated, let layer = tile.layer {
                let currentPos = layer.presentation()?.position ?? layer.position
                let targetPos = CGPoint(x: target.origin.x, y: target.origin.y)
                if abs(targetPos.x - currentPos.x) > 0.5 || abs(targetPos.y - currentPos.y) > 0.5 || tile.frame.size != target.size {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    tile.frame = target
                    CATransaction.commit()

                    let anim = CABasicAnimation(keyPath: "position")
                    anim.fromValue = currentPos
                    anim.toValue = targetPos
                    anim.duration = 0.24
                    anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
                    layer.add(anim, forKey: "folderTileReflow")
                }
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tile.frame = target
                CATransaction.commit()
            }
        }
    }

    private func goToPage(_ page: Int, animated: Bool) {
        guard let folder else { return }
        let pageCount = max(1, Int(ceil(Double(folder.apps.count) / Double(itemsPerPage))))
        let clamped = max(0, min(page, pageCount - 1))
        let pageW = contentContainer.bounds.width
        let previousOffset = currentPresentationOffsetX()
        currentPage = clamped
        let targetOffset = -CGFloat(currentPage) * pageW
        scrollOffset = targetOffset

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateTrack(to: targetOffset, from: previousOffset, velocityX: lastScrollVelocityX)
        } else {
            applyTrackTransform(offsetX: targetOffset)
        }
        lastScrollVelocityX = 0
        pageIndicator.update(pageCount: pageCount, currentPage: currentPage)
    }

    private func currentPresentationOffsetX() -> CGFloat {
        if let pres = trackView.layer?.presentation() {
            return pres.transform.m41
        }
        return trackView.layer?.transform.m41 ?? scrollOffset
    }

    private func applyTrackTransform(offsetX: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackView.layer?.transform = CATransform3DMakeTranslation(offsetX, 0, 0)
        CATransaction.commit()
    }

    private func animateTrack(to targetOffset: CGFloat, from startOffset: CGFloat, velocityX: CGFloat) {
        guard let layer = trackView.layer else { return }
        layer.removeAnimation(forKey: "trackSlide")

        let spring = CASpringAnimation(keyPath: "transform.translation.x")
        spring.fromValue = startOffset
        spring.toValue = targetOffset
        spring.mass = 1.0
        spring.stiffness = 230.0
        spring.damping = 28.0
        let distance = max(abs(targetOffset - startOffset), 1.0)
        spring.initialVelocity = max(-6.0, min(6.0, velocityX / distance))
        spring.duration = spring.settlingDuration
        spring.fillMode = .forwards
        spring.isRemovedOnCompletion = true
        layer.add(spring, forKey: "trackSlide")

        applyTrackTransform(offsetX: targetOffset)
    }

    private func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        let constant: CGFloat = 0.42
        return (offset * limit * constant) / (limit + constant * offset)
    }

    // MARK: - NSTextFieldDelegate
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) ||
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitTitleEdit()
            return true
        }
        return false
    }

    // MARK: - Mouse / Scroll Interaction
    override func scrollWheel(with event: NSEvent) {
        // Consume all scroll events while a folder is open so Spaces/desktops never switch underneath
        guard let folder else { return }
        let pageCount = max(1, Int(ceil(Double(folder.apps.count) / Double(itemsPerPage))))
        guard pageCount > 1, draggedTile == nil else { return }

        let pageW = contentContainer.bounds.width
        guard pageW > 0 else { return }

        if event.hasPreciseScrollingDeltas {
            if event.momentumPhase != [] {
                return
            }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let delta = abs(dx) >= abs(dy) ? dx : 0

            switch event.phase {
            case .began:
                trackView.layer?.removeAnimation(forKey: "trackSlide")
                scrollOffset = currentPresentationOffsetX()
                isScrollTracking = true
                lastScrollVelocityX = 0
                lastScrollTimestamp = event.timestamp
                fallthrough
            case .changed:
                isScrollTracking = true
                let dt = max(event.timestamp - lastScrollTimestamp, 0.008)
                let instantVel = delta / CGFloat(dt)
                lastScrollVelocityX = lastScrollVelocityX * 0.45 + instantVel * 0.55
                lastScrollTimestamp = event.timestamp

                let rawOffset = scrollOffset + delta
                let minOffset = -CGFloat(pageCount - 1) * pageW
                let maxOffset: CGFloat = 0

                if rawOffset > maxOffset {
                    let over = rawOffset - maxOffset
                    scrollOffset = maxOffset + rubberBand(over, limit: pageW)
                } else if rawOffset < minOffset {
                    let over = minOffset - rawOffset
                    scrollOffset = minOffset - rubberBand(over, limit: pageW)
                } else {
                    scrollOffset = rawOffset
                }
                applyTrackTransform(offsetX: scrollOffset)
            case .ended, .cancelled:
                isScrollTracking = false
                let baseOffset = -CGFloat(currentPage) * pageW
                let dragged = scrollOffset - baseOffset
                let threshold = pageW * 0.18

                var targetPage = currentPage
                if dragged < -threshold || lastScrollVelocityX < -380 {
                    targetPage = min(pageCount - 1, currentPage + 1)
                } else if dragged > threshold || lastScrollVelocityX > 380 {
                    targetPage = max(0, currentPage - 1)
                }
                goToPage(targetPage, animated: true)
            default:
                break
            }
        } else {
            guard !wheelFlipCooldown else { return }
            let delta = abs(event.scrollingDeltaX) > 0.1 ? event.scrollingDeltaX : event.scrollingDeltaY
            wheelAccumulator += delta
            if abs(wheelAccumulator) > 6 {
                let dir = wheelAccumulator < 0 ? 1 : -1
                wheelAccumulator = 0
                wheelFlipCooldown = true
                goToPage(currentPage + dir, animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                    self?.wheelFlipCooldown = false
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        commitTitleEdit()
        let windowPoint = event.locationInWindow
        let localPoint = convert(windowPoint, from: nil)

        if !panelView.frame.contains(localPoint) && !titleField.frame.contains(localPoint) {
            onCloseRequested?()
            return
        }

        let contentPoint = contentContainer.convert(windowPoint, from: nil)
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * contentContainer.bounds.width
        let trackPoint = NSPoint(x: contentPoint.x - activeOffset, y: contentPoint.y)

        if isJiggling {
            let pageStart = currentPage * itemsPerPage
            let pageEnd = min(pageStart + itemsPerPage, tiles.count)
            if pageStart < pageEnd {
                for tile in tiles[pageStart..<pageEnd] {
                    guard let app = tile.item.asApp, app.isRemovable else { continue }
                    let tilePoint = NSPoint(x: trackPoint.x - tile.frame.origin.x, y: trackPoint.y - tile.frame.origin.y)
                    if tile.isDeleteBadgeHit?(tilePoint) == true {
                        mouseDownTile = nil
                        mouseDownPoint = nil
                        longPressTimer?.invalidate()
                        onDeleteApp?(app)
                        return
                    }
                }
            }
        }

        guard let tile = hitTile(at: trackPoint), tile.item.asApp != nil else {
            return
        }

        mouseDownPoint = windowPoint
        mouseDownTile = tile
        tile.setPressed(true)

        longPressTimer?.invalidate()
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            guard let self, self.draggedTile == nil else { return }
            self.onRequestJiggle?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let tile = mouseDownTile else { return }
        let current = event.locationInWindow
        let dist = hypot(current.x - start.x, current.y - start.y)

        if draggedTile == nil && dist > 5 {
            longPressTimer?.invalidate()
            tile.setPressed(false)
            tile.setLifted(true)
            draggedTile = tile
            draggedIndex = tiles.firstIndex(where: { $0 === tile })

            // Promote dragged tile to FolderOverlayView (ABOVE panelView!) so dragging out is never clipped by the folder
            let localInSelf = convert(current, from: nil)
            let activeOffset = -CGFloat(currentPage) * contentContainer.bounds.width
            let frameInContent = NSRect(
                x: tile.frame.origin.x + activeOffset,
                y: tile.frame.origin.y,
                width: tile.frame.width,
                height: tile.frame.height
            )
            let frameInSelf = convert(frameInContent, from: contentContainer)
            dragOffset = NSPoint(x: localInSelf.x - frameInSelf.midX, y: localInSelf.y - frameInSelf.midY)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tile.layer?.removeAnimation(forKey: "folderTileReflow")
            tile.removeFromSuperview()
            tile.frame = frameInSelf
            tile.layer?.zPosition = 2000
            addSubview(tile, positioned: .above, relativeTo: panelContainer)
            CATransaction.commit()
        }

        guard let active = draggedTile, let folder else { return }
        let localInSelf = convert(current, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        active.frame.origin = NSPoint(
            x: localInSelf.x - dragOffset.x - active.frame.width / 2.0,
            y: localInSelf.y - dragOffset.y - active.frame.height / 2.0
        )
        CATransaction.commit()

        if !panelView.frame.insetBy(dx: -18, dy: -18).contains(localInSelf) {
            if dragOutTimer == nil && !hasTriggeredDragOut {
                dragOutTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: false) { [weak self] _ in
                    guard let self,
                          let active = self.draggedTile,
                          let app = active.item.asApp,
                          let folder = self.folder else { return }
                    self.hasTriggeredDragOut = true
                    self.dragOutTimer = nil
                    let currentWindowPoint = self.window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow
                    self.cancelDragState()
                    // Hand off seamlessly to GridCanvasView so the user keeps holding the icon!
                    self.onDragOutApp?(folder.id, app, currentWindowPoint)
                }
            }
            return
        } else {
            dragOutTimer?.invalidate()
            dragOutTimer = nil
        }

        let contentPoint = contentContainer.convert(current, from: nil)
        if let targetIdx = slotIndex(at: contentPoint), let currentIdx = draggedIndex, targetIdx != currentIdx,
           targetIdx < folder.apps.count {
            let movedTile = tiles.remove(at: currentIdx)
            tiles.insert(movedTile, at: targetIdx)
            draggedIndex = targetIdx
            layoutTiles(animated: true)
        }
    }

    override func mouseUp(with event: NSEvent) {
        longPressTimer?.invalidate()
        dragOutTimer?.invalidate()
        dragOutTimer = nil

        if let active = draggedTile, let folder {
            active.setLifted(false)
            reparentBackIntoFolder(active)
            let updatedApps = tiles.compactMap { $0.item.asApp }
            self.folder?.apps = updatedApps
            draggedTile = nil
            draggedIndex = nil
            mouseDownTile = nil
            mouseDownPoint = nil
            layoutTiles(animated: true)
            onReorder?(folder.id, updatedApps)
            return
        }

        if let tile = mouseDownTile, let app = tile.item.asApp {
            tile.setPressed(false)
            mouseDownTile = nil
            mouseDownPoint = nil
            if !isJiggling {
                onAppLaunched?(app, tile)
            }
        }
    }

    private func reparentBackIntoFolder(_ tile: ItemTileView) {
        guard tile.superview === self else { return }
        let frameInContent = contentContainer.convert(tile.frame, from: self)
        let activeOffset = -CGFloat(currentPage) * contentContainer.bounds.width
        let frameInTrack = NSRect(
            x: frameInContent.origin.x - activeOffset,
            y: frameInContent.origin.y,
            width: frameInContent.width,
            height: frameInContent.height
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tile.removeFromSuperview()
        tile.frame = frameInTrack
        tile.layer?.zPosition = 0
        trackView.addSubview(tile)
        CATransaction.commit()
    }

    override func rightMouseDown(with event: NSEvent) {
        let contentPoint = contentContainer.convert(event.locationInWindow, from: nil)
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * contentContainer.bounds.width
        let trackPoint = NSPoint(x: contentPoint.x - activeOffset, y: contentPoint.y)
        if let tile = hitTile(at: trackPoint), let app = tile.item.asApp {
            onContextMenu?(app, event)
        }
    }

    private func hitTile(at point: NSPoint) -> ItemTileView? {
        let pageStart = currentPage * itemsPerPage
        let pageEnd = min(pageStart + itemsPerPage, tiles.count)
        guard pageStart < pageEnd else { return nil }
        for tile in tiles[pageStart..<pageEnd].reversed() {
            if tile.hitTestContentFrame().contains(point) {
                return tile
            }
        }
        return nil
    }

    private func slotIndex(at point: NSPoint) -> Int? {
        let gridW = contentContainer.bounds.width - gridPadX * 2
        let gridH = contentContainer.bounds.height - gridPadTop - gridPadBottom
        guard gridW > 0, gridH > 0 else { return nil }
        let cellW = gridW / CGFloat(folderColumns)
        let cellH = gridH / CGFloat(folderRows)
        let col = max(0, min(folderColumns - 1, Int((point.x - gridPadX) / cellW)))
        let rowFromBottom = max(0, min(folderRows - 1, Int((point.y - gridPadBottom) / cellH)))
        let row = (folderRows - 1) - rowFromBottom
        let idx = currentPage * itemsPerPage + row * folderColumns + col
        return min(max(0, idx), max(0, tiles.count - 1))
    }

    private func cancelDragState() {
        longPressTimer?.invalidate()
        longPressTimer = nil
        dragOutTimer?.invalidate()
        dragOutTimer = nil
        if let tile = draggedTile {
            tile.setLifted(false)
            reparentBackIntoFolder(tile)
        }
        draggedTile = nil
        draggedIndex = nil
        mouseDownTile?.setPressed(false)
        mouseDownTile = nil
        mouseDownPoint = nil
        hasTriggeredDragOut = false
    }
}
