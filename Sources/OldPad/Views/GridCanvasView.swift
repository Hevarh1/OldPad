import AppKit
import QuartzCore

final class GridCanvasView: NSView {
    private var pages: [[LaunchpadItem]] = []
    private var tileViewsByID: [String: ItemTileView] = [:]
    private let trackView = NSView()
    private let noResultsLabel = NSTextField(labelWithString: "No Results")

    private(set) var columns: Int = 7
    private(set) var rows: Int = 5
    private var itemsPerPage: Int { columns * rows }
    var pageCount: Int { max(pages.count, 1) }

    private(set) var currentPage: Int = 0
    private var scrollOffset: CGFloat = 0       // Current horizontal translation relative to page 0
    private var isScrollTracking = false
    private var lastScrollVelocityX: CGFloat = 0
    private var lastScrollTimestamp: TimeInterval = 0
    private var wheelAccumulator: CGFloat = 0
    private var wheelFlipCooldown = false
    private var gestureStartPage: Int = 0

    // Keyboard focus
    private var focusedIndexInPage: Int?
    private var focusedTileID: String?

    // Drag & Drop state
    private var mouseDownPoint: NSPoint?
    private var mouseDownTile: ItemTileView?
    private var draggedTile: ItemTileView?
    private var draggedItem: LaunchpadItem?
    private var dragOffset: NSPoint = .zero
    private var externalDragMonitor: Any?
    private var longPressTimer: Timer?
    private var edgeFlipTimer: Timer?
    private var edgeFlipDirection: Int = 0
    private var reflowDebounceTimer: Timer?
    private var pendingReflowIndex: Int?
    private var pendingMergeTargetID: String?
    private var activeMergeTargetID: String?
    private var isSearchMode = false
    private(set) var isJiggling = false

    // Callbacks
    var onPageChanged: ((Int, Int) -> Void)?            // (current, total)
    var onAppClicked: ((AppItem, ItemTileView) -> Void)?
    var onFolderClicked: ((FolderItem, NSRect) -> Void)?
    var onEmptyAreaClicked: (() -> Void)?
    var onLayoutMutated: (([[LaunchpadItem]]) -> Void)?
    var onMergeIntoFolder: (([[LaunchpadItem]], LaunchpadItem, LaunchpadItem) -> Void)?  // (pages, dragged, target)
    var onRequestJiggle: (() -> Void)?
    var onDeleteApp: ((AppItem) -> Void)?
    var onContextMenu: ((LaunchpadItem, NSEvent) -> Void)?
    var onPinchDismiss: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        trackView.wantsLayer = true
        trackView.layer?.masksToBounds = false
        addSubview(trackView)

        noResultsLabel.font = NSFont.systemFont(ofSize: 22, weight: .light)
        noResultsLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.62)
        noResultsLabel.alignment = .center
        noResultsLabel.isHidden = true
        addSubview(noResultsLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        cancelActiveDrag()
    }

    override var acceptsFirstResponder: Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Launchpad Applications" }
    override func accessibilityChildren() -> [Any]? {
        guard currentPage < pages.count else { return [] }
        return pages[currentPage].compactMap { tileViewsByID[$0.id] }
    }

    override func layout() {
        super.layout()
        trackView.frame = bounds
        noResultsLabel.frame = NSRect(x: 0, y: bounds.height / 2.0 - 18, width: bounds.width, height: 36)
        layoutPages(animated: false)
    }

    func resetAllTransientVisuals() {
        for tile in tileViewsByID.values {
            tile.resetTransientVisuals()
        }
    }

    func cancelActiveDrag() {
        if let monitor = externalDragMonitor {
            NSEvent.removeMonitor(monitor)
            externalDragMonitor = nil
        }
        longPressTimer?.invalidate()
        longPressTimer = nil
        stopEdgeFlipTimer()
        clearMergeTarget()
        cancelReflowTimer()
        if let tile = draggedTile {
            tile.setLifted(false)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tile.layer?.zPosition = 0
            CATransaction.commit()
        }
        draggedTile = nil
        draggedItem = nil
        mouseDownTile?.setPressed(false)
        mouseDownTile = nil
        mouseDownPoint = nil
    }

    func updateGridDimensions(columns: Int, rows: Int, relayout: Bool = true) {
        self.columns = columns
        self.rows = rows
        if relayout {
            layoutPages(animated: false)
        }
    }

    func setItems(pages: [[LaunchpadItem]], isSearchMode: Bool, preservePage: Bool = true, animated: Bool = false) {
        self.pages = pages.isEmpty ? [[]] : pages
        self.isSearchMode = isSearchMode

        let maxPage = max(0, self.pages.count - 1)
        if !preservePage {
            currentPage = 0
            scrollOffset = 0
        } else {
            currentPage = min(currentPage, maxPage)
            scrollOffset = -CGFloat(currentPage) * bounds.width
        }

        let flatItems = self.pages.flatMap { $0 }
        noResultsLabel.isHidden = !(isSearchMode && flatItems.isEmpty)

        var keepIDs = Set<String>()
        keepIDs.reserveCapacity(flatItems.count)
        var newlyShownIDs = Set<String>()
        let visibleRange = (currentPage - 1)...(currentPage + 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (pageIndex, page) in self.pages.enumerated() {
            let isNearCurrent = visibleRange.contains(pageIndex)
            for item in page {
                keepIDs.insert(item.id)
                if let existing = tileViewsByID[item.id] {
                    if existing.isHidden && isNearCurrent {
                        existing.isHidden = false
                        newlyShownIDs.insert(item.id)
                    }
                    if existing.item != item {
                        existing.configure(with: item, loadIcon: isNearCurrent)
                    } else if isNearCurrent {
                        existing.restoreIconIfNeeded()
                    }
                    existing.resetTransientVisuals()
                } else {
                    let tile = ItemTileView(item: item, loadIcon: isNearCurrent)
                    tile.onAccessibilityPress = { [weak self, weak tile] in
                        guard let self, let tile else { return }
                        switch tile.item {
                        case .app(let app):
                            self.onAppClicked?(app, tile)
                        case .folder(let folder):
                            let offsetX = -CGFloat(self.currentPage) * self.bounds.width
                            self.onFolderClicked?(folder, NSRect(x: tile.frame.origin.x + offsetX, y: tile.frame.origin.y, width: tile.frame.width, height: tile.frame.height))
                        }
                    }
                    tile.isHidden = !isNearCurrent
                    trackView.addSubview(tile)
                    tileViewsByID[item.id] = tile
                    newlyShownIDs.insert(item.id)
                }
            }
        }

        for (id, tile) in tileViewsByID where !keepIDs.contains(id) {
            if isSearchMode {
                // Keep tile alive in pool during search to avoid churning CALayers, icon decodes, and text rasterization on every keystroke.
                if !tile.isHidden {
                    tile.layer?.removeAnimation(forKey: "tileReflow")
                    tile.isHidden = true
                }
            } else {
                tile.removeFromSuperview()
                tileViewsByID.removeValue(forKey: id)
            }
        }

        CATransaction.commit()

        syncJiggleToVisiblePage()

        if isSearchMode && !self.pages[currentPage].isEmpty {
            setKeyboardFocus(indexInPage: 0)
        } else {
            setKeyboardFocus(indexInPage: nil)
        }

        layoutPages(animated: animated, skippingAnimationFor: newlyShownIDs)
        onPageChanged?(currentPage, self.pages.count)
    }

    func setJiggling(_ jiggling: Bool) {
        isJiggling = jiggling
        syncJiggleToVisiblePage()
    }

    func releaseOffPageIcons() {
        let keepIDs: Set<String>
        if currentPage < pages.count {
            keepIDs = Set(pages[currentPage].map(\.id))
        } else {
            keepIDs = []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, tile) in tileViewsByID where !keepIDs.contains(id) {
            tile.isHidden = true
            tile.releaseIconContents()
        }
        CATransaction.commit()
    }

    func restoreIconsForVisiblePages() {
        let visibleRange = (currentPage - 1)...(currentPage + 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pageIndex, page) in pages.enumerated() {
            let shouldBeVisible = visibleRange.contains(pageIndex)
            for item in page {
                if shouldBeVisible {
                    if let tile = tileViewsByID[item.id] {
                        tile.isHidden = false
                        tile.restoreIconIfNeeded()
                    }
                } else if let tile = tileViewsByID[item.id], tile !== draggedTile {
                    tile.isHidden = true
                }
            }
        }
        CATransaction.commit()
    }

    func refreshIcons() {
        for tile in tileViewsByID.values {
            tile.refreshIcon()
        }
        layoutPages(animated: false)
    }

    func updateLabelVisibility(animated: Bool) {
        let visibleIDs: Set<String>
        if currentPage < pages.count {
            visibleIDs = Set(pages[currentPage].map(\.id))
        } else {
            visibleIDs = []
        }
        for (id, tile) in tileViewsByID {
            tile.updateLabelVisibility(animated: animated && visibleIDs.contains(id))
        }
    }

    func updateBadges() {
        for tile in tileViewsByID.values {
            tile.updateNotificationBadge()
        }
    }

    func updateRunningIndicators() {
        for tile in tileViewsByID.values {
            tile.updateRunningIndicator()
        }
    }

    func setClockTicking(_ ticking: Bool) {
        for tile in tileViewsByID.values {
            tile.setClockTicking(ticking)
        }
    }

    private func syncJiggleToVisiblePage() {
        let shouldJiggle = isJiggling && !isSearchMode
        let visibleIDs: Set<String>
        if shouldJiggle, currentPage < pages.count {
            visibleIDs = Set(pages[currentPage].map(\.id))
        } else {
            visibleIDs = []
        }
        for (id, tile) in tileViewsByID {
            tile.setJiggling(visibleIDs.contains(id))
        }
    }

    func goToPage(_ page: Int, animated: Bool) {
        let maxPage = max(0, pages.count - 1)
        let clamped = max(0, min(page, maxPage))
        let previousOffset = currentPresentationOffsetX()
        currentPage = clamped
        let targetOffset = -CGFloat(currentPage) * bounds.width
        scrollOffset = targetOffset

        if isJiggling {
            syncJiggleToVisiblePage()
        }
        restoreIconsForVisiblePages()

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateTrack(to: targetOffset, from: previousOffset, velocityX: lastScrollVelocityX)
        } else {
            applyTrackTransform(offsetX: targetOffset)
        }
        lastScrollVelocityX = 0
        onPageChanged?(currentPage, pages.count)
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

        let delta = targetOffset - startOffset
        guard abs(delta) > 0.5 else {
            applyTrackTransform(offsetX: targetOffset)
            return
        }

        // Critically damped 120Hz Launchpad spring (zero overshoot, zero sluggish tail)
        let spring = CASpringAnimation(keyPath: "transform.translation.x")
        spring.fromValue = startOffset
        spring.toValue = targetOffset
        spring.mass = 1.0
        spring.stiffness = 340.0
        spring.damping = 37.0
        // In Core Animation, initialVelocity is normalized by signed (toValue - fromValue).
        // Using signed delta ensures velocity toward targetOffset is POSITIVE (no backward bounce!).
        spring.initialVelocity = max(-8.0, min(8.0, velocityX / delta))
        spring.duration = spring.settlingDuration
        spring.isRemovedOnCompletion = true
        layer.add(spring, forKey: "trackSlide")

        applyTrackTransform(offsetX: targetOffset)
    }

    /// Seamlessly takes over an active drag gesture handed off from an open folder so the user keeps holding the icon.
    func beginExternalDrag(for item: LaunchpadItem, at windowPoint: NSPoint) {
        guard let tile = tileViewsByID[item.id] else { return }
        if let existingMonitor = externalDragMonitor {
            NSEvent.removeMonitor(existingMonitor)
            externalDragMonitor = nil
        }
        window?.makeFirstResponder(self)

        mouseDownPoint = windowPoint
        mouseDownTile = tile
        draggedTile = tile
        draggedItem = item

        let localPoint = convert(windowPoint, from: nil)
        let activeOffset = -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: localPoint.x - activeOffset, y: localPoint.y)

        tile.setLifted(true)
        dragOffset = .zero

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tile.layer?.removeAnimation(forKey: "tileReflow")
        tile.layer?.zPosition = 1000
        tile.frame.origin = NSPoint(
            x: trackPoint.x - tile.frame.width / 2.0,
            y: trackPoint.y - tile.frame.height / 2.0
        )
        CATransaction.commit()

        trackView.sortSubviews({ lhs, rhs, _ in
            let lz = lhs.layer?.zPosition ?? 0
            let rz = rhs.layer?.zPosition ?? 0
            if lz == rz { return .orderedSame }
            return lz < rz ? .orderedAscending : .orderedDescending
        }, context: nil)

        // Track mouse movement & release until user lets go (cleaned up on cancelActiveDrag / deinit as well)
        externalDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDragged {
                self.mouseDragged(with: event)
                return nil
            } else if event.type == .leftMouseUp {
                self.mouseUp(with: event)
                if let m = self.externalDragMonitor {
                    NSEvent.removeMonitor(m)
                    self.externalDragMonitor = nil
                }
                return nil
            }
            return event
        }
    }

    func tileFrame(forFolderID id: UUID) -> NSRect? {
        let key = "folder:\(id.uuidString)"
        guard let tile = tileViewsByID[key] else { return nil }
        let offsetX = -CGFloat(currentPage) * bounds.width
        return NSRect(x: tile.frame.origin.x + offsetX, y: tile.frame.origin.y, width: tile.frame.width, height: tile.frame.height)
    }

    func focusFirstItemIfNeeded() {
        if focusedIndexInPage == nil, !pages.isEmpty, !pages[currentPage].isEmpty {
            setKeyboardFocus(indexInPage: 0)
        }
    }

    func handleArrowKey(_ keyCode: UInt16) -> Bool {
        guard currentPage < pages.count, !pages[currentPage].isEmpty else { return false }
        let count = pages[currentPage].count
        let current = focusedIndexInPage ?? -1

        switch keyCode {
        case 123: // Left
            if current <= 0 {
                if currentPage > 0 {
                    goToPage(currentPage - 1, animated: true)
                    let newCount = pages[currentPage].count
                    setKeyboardFocus(indexInPage: max(0, newCount - 1))
                } else {
                    setKeyboardFocus(indexInPage: 0)
                }
            } else {
                setKeyboardFocus(indexInPage: current - 1)
            }
            return true
        case 124: // Right
            if current < 0 {
                setKeyboardFocus(indexInPage: 0)
            } else if current + 1 >= count {
                if currentPage + 1 < pages.count {
                    goToPage(currentPage + 1, animated: true)
                    setKeyboardFocus(indexInPage: 0)
                }
            } else {
                setKeyboardFocus(indexInPage: current + 1)
            }
            return true
        case 125: // Down
            if current < 0 {
                setKeyboardFocus(indexInPage: 0)
            } else if current + columns < count {
                setKeyboardFocus(indexInPage: current + columns)
            }
            return true
        case 126: // Up
            if current < 0 {
                setKeyboardFocus(indexInPage: 0)
            } else if current - columns >= 0 {
                setKeyboardFocus(indexInPage: current - columns)
            }
            return true
        default:
            return false
        }
    }

    func launchFocusedItem() -> Bool {
        guard let idx = focusedIndexInPage, currentPage < pages.count, idx < pages[currentPage].count else { return false }
        let item = pages[currentPage][idx]
        guard let tile = tileViewsByID[item.id] else { return false }
        switch item {
        case .app(let app):
            onAppClicked?(app, tile)
        case .folder(let folder):
            let offsetX = -CGFloat(currentPage) * bounds.width
            onFolderClicked?(folder, NSRect(x: tile.frame.origin.x + offsetX, y: tile.frame.origin.y, width: tile.frame.width, height: tile.frame.height))
        }
        return true
    }

    func setKeyboardFocus(indexInPage: Int?) {
        focusedIndexInPage = indexInPage
        if let prevID = focusedTileID {
            tileViewsByID[prevID]?.setKeyboardFocused(false)
            focusedTileID = nil
        }
        guard let idx = indexInPage, currentPage < pages.count, idx < pages[currentPage].count else { return }
        let item = pages[currentPage][idx]
        focusedTileID = item.id
        tileViewsByID[item.id]?.setKeyboardFocused(true)
    }

    // MARK: - Layout Math
    private func gridMetrics() -> (originX: CGFloat, originY: CGFloat, cellW: CGFloat, cellH: CGFloat, pageW: CGFloat) {
        let w = bounds.width
        let h = bounds.height
        let horizontalPad = max(56, w * 0.075)
        let topPad: CGFloat = 124
        let bottomPad: CGFloat = 78
        let usableW = max(200, w - horizontalPad * 2)
        let usableH = max(200, h - topPad - bottomPad)
        let cellW = usableW / CGFloat(columns)
        let cellH = usableH / CGFloat(rows)
        return (horizontalPad, bottomPad, cellW, cellH, w)
    }

    private func frameForSlot(page: Int, index: Int) -> NSRect {
        let m = gridMetrics()
        let row = index / columns
        let col = index % columns
        let x = CGFloat(page) * m.pageW + m.originX + CGFloat(col) * m.cellW
        let y = m.originY + CGFloat(rows - 1 - row) * m.cellH
        return NSRect(x: x, y: y, width: m.cellW, height: m.cellH)
    }

    private func layoutPages(animated: Bool, skippingAnimationFor skipIDs: Set<String> = []) {
        guard bounds.width > 0 && bounds.height > 0 else { return }
        if !isScrollTracking && draggedTile == nil {
            scrollOffset = -CGFloat(currentPage) * bounds.width
        }
        applyTrackTransform(offsetX: scrollOffset)

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateTilesToCurrentLayout(duration: 0.26, springy: false, skippingAnimationFor: skipIDs)
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pageIndex, page) in pages.enumerated() {
            let isNearCurrent = abs(pageIndex - currentPage) <= 1
            for (itemIndex, item) in page.enumerated() {
                guard let tile = tileViewsByID[item.id], tile !== draggedTile else { continue }
                tile.layer?.removeAnimation(forKey: "tileReflow")
                tile.frame = frameForSlot(page: pageIndex, index: itemIndex)
                tile.isHidden = !isNearCurrent
            }
        }
        CATransaction.commit()
    }

    private func animateTilesToCurrentLayout(duration: TimeInterval, springy: Bool, skippingAnimationFor skipIDs: Set<String> = []) {
        let timing = springy
            ? CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            : CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (pageIndex, page) in pages.enumerated() {
            let isCurrent = (pageIndex == currentPage)
            let isNearCurrent = abs(pageIndex - currentPage) <= 1

            for (itemIndex, item) in page.enumerated() {
                guard let tile = tileViewsByID[item.id], tile !== draggedTile else { continue }
                let targetFrame = frameForSlot(page: pageIndex, index: itemIndex)

                // Only animate the visible current page; snap adjacent/hidden pages with zero animation overhead.
                if !isCurrent || skipIDs.contains(item.id) {
                    tile.layer?.removeAnimation(forKey: "tileReflow")
                    tile.frame = targetFrame
                    tile.isHidden = !isNearCurrent
                    continue
                }

                let targetPos = CGPoint(x: targetFrame.origin.x, y: targetFrame.origin.y)
                if let layer = tile.layer {
                    let currentPos = layer.presentation()?.position ?? layer.position
                    let dx = abs(targetPos.x - currentPos.x)
                    let dy = abs(targetPos.y - currentPos.y)
                    let sizeChanged = abs(tile.frame.width - targetFrame.width) > 0.5 || abs(tile.frame.height - targetFrame.height) > 0.5

                    if dx > 0.5 || dy > 0.5 || sizeChanged {
                        let oldCenter = CGPoint(x: tile.frame.midX, y: tile.frame.midY)
                        let oldWidth = tile.frame.width
                        tile.frame = targetFrame
                        tile.isHidden = false

                        if sizeChanged && oldWidth > 1 && targetFrame.width > 1 {
                            let scale = oldWidth / targetFrame.width
                            let newCenter = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
                            var fromTransform = CATransform3DMakeTranslation(oldCenter.x - newCenter.x, oldCenter.y - newCenter.y, 0)
                            fromTransform = CATransform3DScale(fromTransform, scale, scale, 1.0)
                            let anim = CABasicAnimation(keyPath: "transform")
                            anim.fromValue = fromTransform
                            anim.toValue = CATransform3DIdentity
                            anim.duration = duration
                            anim.timingFunction = timing
                            layer.add(anim, forKey: "tileReflow")
                        } else {
                            let anim = CABasicAnimation(keyPath: "position")
                            anim.fromValue = currentPos
                            anim.toValue = targetPos
                            anim.duration = duration
                            anim.timingFunction = timing
                            layer.add(anim, forKey: "tileReflow")
                        }
                    }
                } else {
                    tile.frame = targetFrame
                }
            }
        }

        CATransaction.commit()
    }

    // MARK: - Trackpad / Scroll-Wheel Pagination
    override func scrollWheel(with event: NSEvent) {
        guard pages.count > 1, draggedTile == nil else { return }

        // Continuous trackpad two-finger swipe
        if event.hasPreciseScrollingDeltas {
            if event.momentumPhase != [] {
                // Suppress inertia tail so a single flick moves smoothly once
                return
            }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let delta = abs(dx) >= abs(dy) ? dx : 0

            switch event.phase {
            case .began:
                let currentX = currentPresentationOffsetX()
                trackView.layer?.removeAnimation(forKey: "trackSlide")
                scrollOffset = currentX
                let pageW = max(bounds.width, 1.0)
                gestureStartPage = max(0, min(pages.count - 1, Int(round(-currentX / pageW))))
                isScrollTracking = true
                lastScrollVelocityX = 0
                lastScrollTimestamp = event.timestamp
                applyTrackTransform(offsetX: scrollOffset)
            case .changed:
                if !isScrollTracking {
                    let currentX = currentPresentationOffsetX()
                    trackView.layer?.removeAnimation(forKey: "trackSlide")
                    scrollOffset = currentX
                    let pageW = max(bounds.width, 1.0)
                    gestureStartPage = max(0, min(pages.count - 1, Int(round(-currentX / pageW))))
                    isScrollTracking = true
                    lastScrollVelocityX = 0
                    lastScrollTimestamp = event.timestamp
                }
                let rawDt = event.timestamp - lastScrollTimestamp
                if rawDt > 0.0005 {
                    let instantVel = delta / CGFloat(rawDt)
                    let clampedVel = max(-4500, min(4500, instantVel))
                    lastScrollVelocityX = lastScrollVelocityX * 0.4 + clampedVel * 0.6
                    lastScrollTimestamp = event.timestamp
                }

                let rawOffset = scrollOffset + delta
                let minOffset = -CGFloat(pages.count - 1) * bounds.width
                let maxOffset: CGFloat = 0

                if rawOffset > maxOffset {
                    let over = rawOffset - maxOffset
                    scrollOffset = maxOffset + rubberBand(over, limit: bounds.width)
                } else if rawOffset < minOffset {
                    let over = minOffset - rawOffset
                    scrollOffset = minOffset - rubberBand(over, limit: bounds.width)
                } else {
                    scrollOffset = rawOffset
                }
                applyTrackTransform(offsetX: scrollOffset)
            case .ended, .cancelled:
                guard isScrollTracking else { return }
                isScrollTracking = false
                let pageW = max(bounds.width, 1.0)
                let baseOffset = -CGFloat(gestureStartPage) * pageW
                let dragged = scrollOffset - baseOffset
                let threshold = pageW * 0.16

                var targetPage = gestureStartPage
                if dragged < -threshold || lastScrollVelocityX < -280 {
                    targetPage = min(pages.count - 1, gestureStartPage + 1)
                } else if dragged > threshold || lastScrollVelocityX > 280 {
                    targetPage = max(0, gestureStartPage - 1)
                }
                goToPage(targetPage, animated: true)
            default:
                break
            }
        } else {
            // Discrete mouse wheel horizontal flip
            guard !wheelFlipCooldown else { return }
            let delta = abs(event.scrollingDeltaX) > 0.1 ? event.scrollingDeltaX : event.scrollingDeltaY
            wheelAccumulator += delta
            if abs(wheelAccumulator) > 6 {
                let dir = wheelAccumulator < 0 ? 1 : -1
                wheelAccumulator = 0
                wheelFlipCooldown = true
                goToPage(currentPage + dir, animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.wheelFlipCooldown = false
                }
            }
        }
    }

    private func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        let constant: CGFloat = 0.42
        return (offset * limit * constant) / (limit + constant * offset)
    }

    override func magnify(with event: NSEvent) {
        if event.magnification < -0.18 {
            onPinchDismiss?()
        }
    }

    // MARK: - Mouse, Long Press & Drag-Drop
    override func mouseDown(with event: NSEvent) {
        let windowPoint = event.locationInWindow
        let localPoint = convert(windowPoint, from: nil)
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: localPoint.x - activeOffset, y: localPoint.y)

        // First, check delete badges across ALL tiles on current page (badge overhangs icon top-left corner)
        if isJiggling && !isSearchMode && currentPage < pages.count {
            for item in pages[currentPage] {
                guard let tile = tileViewsByID[item.id], let app = item.asApp, app.isRemovable else { continue }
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

        guard let tile = hitTileOnCurrentPage(at: localPoint) else {
            onEmptyAreaClicked?()
            return
        }

        mouseDownPoint = windowPoint
        mouseDownTile = tile
        tile.setPressed(true)

        if !isSearchMode {
            longPressTimer?.invalidate()
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                guard let self, self.draggedTile == nil else { return }
                self.onRequestJiggle?()
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isSearchMode, let start = mouseDownPoint, let tile = mouseDownTile else { return }
        let current = event.locationInWindow
        let dist = hypot(current.x - start.x, current.y - start.y)

        if draggedTile == nil && dist > 4.5 {
            longPressTimer?.invalidate()
            beginDragging(tile: tile, at: current)
        }

        guard let active = draggedTile else { return }
        let localPoint = convert(current, from: nil)
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: localPoint.x - activeOffset, y: localPoint.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        active.frame.origin = NSPoint(
            x: trackPoint.x - dragOffset.x - active.frame.width / 2.0,
            y: trackPoint.y - dragOffset.y - active.frame.height / 2.0
        )
        CATransaction.commit()

        handleDragMove(cursorInView: localPoint)
    }

    override func mouseUp(with event: NSEvent) {
        longPressTimer?.invalidate()
        stopEdgeFlipTimer()
        cancelMergeTimer()
        cancelReflowTimer()

        if let active = draggedTile {
            finishDragging(tile: active)
            return
        }

        if let tile = mouseDownTile {
            tile.setPressed(false)
            let item = tile.item
            mouseDownTile = nil
            mouseDownPoint = nil

            if isJiggling {
                return
            }

            switch item {
            case .app(let app):
                onAppClicked?(app, tile)
            case .folder(let folder):
                let offsetX = -CGFloat(currentPage) * bounds.width
                onFolderClicked?(folder, NSRect(x: tile.frame.origin.x + offsetX, y: tile.frame.origin.y, width: tile.frame.width, height: tile.frame.height))
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        if let tile = hitTileOnCurrentPage(at: localPoint) {
            onContextMenu?(tile.item, event)
        } else {
            onEmptyAreaClicked?()
        }
    }

    private func beginDragging(tile: ItemTileView, at windowPoint: NSPoint) {
        guard findItemLocation(id: tile.item.id) != nil else { return }
        tile.setPressed(false)
        tile.setLifted(true)
        setKeyboardFocus(indexInPage: nil)

        draggedTile = tile
        draggedItem = tile.item

        let localPoint = convert(windowPoint, from: nil)
        let activeOffset = -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: localPoint.x - activeOffset, y: localPoint.y)
        dragOffset = NSPoint(x: trackPoint.x - tile.frame.midX, y: trackPoint.y - tile.frame.midY)

        // Keep tile inside trackView (zero reparenting!) and simply elevate its zPosition above siblings.
        // This completely eliminates the page 2+ layer transform flash/glitch when dropping.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tile.layer?.removeAnimation(forKey: "tileReflow")
        tile.layer?.zPosition = 1000
        CATransaction.commit()
        trackView.sortSubviews({ lhs, rhs, _ in
            let lz = lhs.layer?.zPosition ?? 0
            let rz = rhs.layer?.zPosition ?? 0
            if lz == rz { return .orderedSame }
            return lz < rz ? .orderedAscending : .orderedDescending
        }, context: nil)
    }

    private func handleDragMove(cursorInView point: NSPoint) {
        // Edge-hover auto page flip
        let edgeMargin: CGFloat = 58
        if point.x < edgeMargin && currentPage > 0 {
            scheduleEdgeFlip(direction: -1)
            clearMergeTarget()
            return
        } else if point.x > bounds.width - edgeMargin {
            scheduleEdgeFlip(direction: 1)
            clearMergeTarget()
            return
        } else {
            stopEdgeFlipTimer()
        }

        guard let draggedItem else { return }

        // Check merge zone FIRST — generous zone for existing folders so they never feel fiddly or run away!
        if !draggedItem.isFolder, let mergeCandidate = hitMergeCandidate(at: point, excludingID: draggedItem.id) {
            cancelReflowTimer()
            if pendingMergeTargetID != mergeCandidate.id && activeMergeTargetID != mergeCandidate.id {
                cancelMergeTimer()
                pendingMergeTargetID = mergeCandidate.id
                activateMergeTarget(id: mergeCandidate.id)
            }
            return
        }

        clearMergeTarget()

        // Debounce reflow slightly (~0.24s) so neighboring icons/folders stay put while aiming to merge
        guard let targetIdx = slotIndexForDrag(at: point) else {
            cancelReflowTimer()
            return
        }
        guard let currentLoc = findItemLocation(id: draggedItem.id) else { return }

        if currentLoc.page == currentPage && currentLoc.index == targetIdx {
            cancelReflowTimer()
            return
        }

        if pendingReflowIndex != targetIdx {
            cancelReflowTimer()
            pendingReflowIndex = targetIdx
            let delay: TimeInterval = (currentPage < pages.count && targetIdx < pages[currentPage].count && pages[currentPage][targetIdx].isFolder) ? 0.38 : 0.22
            reflowDebounceTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.performReflow(to: targetIdx)
            }
        }
    }

    private func performReflow(to targetIdx: Int) {
        pendingReflowIndex = nil
        reflowDebounceTimer = nil
        guard let draggedItem, let currentLoc = findItemLocation(id: draggedItem.id) else { return }
        if currentLoc.page == currentPage && currentLoc.index == targetIdx { return }

        // Remove from old page
        let moved = pages[currentLoc.page].remove(at: currentLoc.index)

        // Ensure target page exists
        while pages.count <= currentPage {
            pages.append([])
        }

        let clampedIdx = min(targetIdx, pages[currentPage].count)
        pages[currentPage].insert(moved, at: clampedIdx)

        // Cascade overflow to next pages if full
        var p = currentPage
        while pages[p].count > itemsPerPage {
            let overflow = pages[p].removeLast()
            if p + 1 >= pages.count {
                pages.append([])
            }
            pages[p + 1].insert(overflow, at: 0)
            p += 1
        }

        animateTilesToCurrentLayout(duration: 0.24, springy: false)
    }

    private func cancelReflowTimer() {
        reflowDebounceTimer?.invalidate()
        reflowDebounceTimer = nil
        pendingReflowIndex = nil
    }

    private func finishDragging(tile: ItemTileView) {
        tile.setLifted(false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tile.layer?.zPosition = 0
        CATransaction.commit()

        if let targetID = activeMergeTargetID ?? pendingMergeTargetID,
           let dragged = draggedItem,
           !dragged.isFolder,
           let targetTile = tileViewsByID[targetID] {
            let targetItem = targetTile.item
            let snapshotPages = pages
            clearMergeTarget()
            draggedTile = nil
            draggedItem = nil
            mouseDownTile = nil
            mouseDownPoint = nil
            onMergeIntoFolder?(snapshotPages, dragged, targetItem)
            return
        }

        clearMergeTarget()
        draggedTile = nil
        draggedItem = nil
        mouseDownTile = nil
        mouseDownPoint = nil

        // Clean up empty trailing/internal pages
        pages.removeAll { $0.isEmpty }
        if pages.isEmpty { pages = [[]] }
        currentPage = min(currentPage, pages.count - 1)
        scrollOffset = -CGFloat(currentPage) * bounds.width

        animateTilesToCurrentLayout(duration: 0.24, springy: true)
        onPageChanged?(currentPage, pages.count)
        onLayoutMutated?(pages)
    }

    private func scheduleEdgeFlip(direction: Int) {
        if edgeFlipDirection == direction && edgeFlipTimer != nil { return }
        stopEdgeFlipTimer()
        edgeFlipDirection = direction
        edgeFlipTimer = Timer.scheduledTimer(withTimeInterval: 0.52, repeats: true) { [weak self] _ in
            guard let self else { return }
            let nextPage = self.currentPage + direction
            var flipped = false
            if nextPage >= 0 && nextPage < self.pages.count {
                self.goToPage(nextPage, animated: true)
                flipped = true
            } else if nextPage == self.pages.count && self.pages.last?.isEmpty == false {
                // Allow creating one new page by dragging past the last page edge
                self.pages.append([])
                self.goToPage(nextPage, animated: true)
                flipped = true
            }
            if flipped, let active = self.draggedTile, let win = self.window {
                let localPoint = self.convert(win.mouseLocationOutsideOfEventStream, from: nil)
                let activeOffset = -CGFloat(self.currentPage) * self.bounds.width
                let trackPoint = NSPoint(x: localPoint.x - activeOffset, y: localPoint.y)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                active.frame.origin = NSPoint(
                    x: trackPoint.x - self.dragOffset.x - active.frame.width / 2.0,
                    y: trackPoint.y - self.dragOffset.y - active.frame.height / 2.0
                )
                CATransaction.commit()
            }
        }
    }

    private func stopEdgeFlipTimer() {
        edgeFlipTimer?.invalidate()
        edgeFlipTimer = nil
        edgeFlipDirection = 0
    }

    private func activateMergeTarget(id: String) {
        if let prev = activeMergeTargetID, prev != id {
            tileViewsByID[prev]?.setMergeTarget(false)
        }
        activeMergeTargetID = id
        tileViewsByID[id]?.setMergeTarget(true)
    }

    private func clearMergeTarget() {
        cancelMergeTimer()
        if let prev = activeMergeTargetID {
            tileViewsByID[prev]?.setMergeTarget(false)
        }
        activeMergeTargetID = nil
    }

    private func cancelMergeTimer() {
        pendingMergeTargetID = nil
    }

    private func hitTileOnCurrentPage(at point: NSPoint) -> ItemTileView? {
        guard currentPage < pages.count else { return nil }
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: point.x - activeOffset, y: point.y)
        for item in pages[currentPage] {
            if let tile = tileViewsByID[item.id], tile.hitTestContentFrame().contains(trackPoint) {
                return tile
            }
        }
        return nil
    }

    private func hitMergeCandidate(at point: NSPoint, excludingID: String) -> LaunchpadItem? {
        guard currentPage < pages.count else { return nil }
        let activeOffset = isScrollTracking ? scrollOffset : -CGFloat(currentPage) * bounds.width
        let trackPoint = NSPoint(x: point.x - activeOffset, y: point.y)
        let draggedCenter = draggedTile.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) }

        // Pass 1: prioritize existing folders with a generous magnetic drop zone
        var bestFolder: (item: LaunchpadItem, distance: CGFloat)?
        for item in pages[currentPage] where item.id != excludingID && item.isFolder {
            guard let tile = tileViewsByID[item.id] else { continue }
            let iconRect = tile.hitTestIconFrame()
            let folderZone = iconRect.insetBy(dx: -iconRect.width * 0.26, dy: -iconRect.height * 0.26)
            let centerHits = draggedCenter.map { folderZone.contains($0) } ?? false
            if folderZone.contains(trackPoint) || centerHits {
                let d = hypot(trackPoint.x - iconRect.midX, trackPoint.y - iconRect.midY)
                if bestFolder == nil || d < bestFolder!.distance {
                    bestFolder = (item, d)
                }
            }
        }
        if let bestFolder {
            return bestFolder.item
        }

        // Pass 2: regular apps use their icon bounds (keeps creating new folders crisp)
        for item in pages[currentPage] where item.id != excludingID && !item.isFolder {
            guard let tile = tileViewsByID[item.id] else { continue }
            let iconRect = tile.hitTestIconFrame()
            if iconRect.contains(trackPoint) {
                return item
            }
        }
        return nil
    }

    private func slotIndexForDrag(at point: NSPoint) -> Int? {
        let m = gridMetrics()
        let relX = point.x - m.originX
        let relY = point.y - m.originY
        let col = max(0, min(columns - 1, Int(relX / m.cellW)))
        let rowFromBottom = max(0, min(rows - 1, Int(relY / m.cellH)))
        let row = (rows - 1) - rowFromBottom
        let idx = row * columns + col
        let maxCount = currentPage < pages.count ? pages[currentPage].count : 0
        return min(max(0, idx), maxCount)
    }

    private func findItemLocation(id: String) -> GridLocation? {
        for (pIdx, page) in pages.enumerated() {
            if let iIdx = page.firstIndex(where: { $0.id == id }) {
                return GridLocation(page: pIdx, index: iIdx)
            }
        }
        return nil
    }
}
