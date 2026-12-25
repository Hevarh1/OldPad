import AppKit
import QuartzCore

final class LaunchpadController {
    private var window: LaunchpadWindow?
    var overlayWindow: NSWindow? { window }
    private let backdropView = BackdropView()
    private let contentContainer = NSView()
    private let searchBar = SearchBarView()
    private let settingsButtonHost = NSView()
    private let settingsButton = NSButton()
    private let clipboardButtonHost = NSView()
    private let clipboardButton = NSButton()
    private let gridCanvas = GridCanvasView()
    private let pageIndicator = PageIndicatorView()
    private let folderOverlay = FolderOverlayView()
    private let clipboardPanel = ClipboardPanelView()
    private let deleteConfirmation = DeleteConfirmationView()

    private let searchController = SearchController()
    private let directoryWatcher = AppDirectoryWatcher()
    private let clipboardService = ClipboardHistoryService.shared

    private var layoutState = LayoutState()
    private var installedApps: [AppItem] = []
    private var currentQuery: String = ""
    private var openFolderID: UUID?
    private var isJiggling = false
    private(set) var isVisible = false
    private var idleTrimWorkItem: DispatchWorkItem?
    private let reloadQueue = DispatchQueue(label: "com.oldpad.app.reload", qos: .userInitiated)
    private var reloadGeneration: UInt64 = 0

    private let settings = AppSettings.shared

    var onOpenPreferences: (() -> Void)?
    var shouldHideOnResignKey: (() -> Bool)?
    var onVisibilityChanged: ((Bool) -> Void)?

    init() {
        setupObservers()
        reloadApps(initial: true)
        directoryWatcher.onChange = { [weak self] in
            self?.reloadApps(initial: false)
        }
        directoryWatcher.startWatching(paths: AppScanner.shared.watchedDirectories)
        clipboardService.onChange = { [weak self] in
            guard let self else { return }
            self.clipboardPanel.update(entries: self.clipboardService.entries)
        }
        clipboardService.startMonitoring()
    }

    private func setupObservers() {
        NotificationCenter.default.addObserver(
            forName: AppSettings.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let kind = note.userInfo?[AppSettings.changeKindUserInfoKey] as? AppSettings.ChangeKind ?? .all
            self?.applySettingsChange(kind)
        }

        NotificationCenter.default.addObserver(
            forName: BadgeService.didUpdateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.gridCanvas.updateBadges()
            self.folderOverlay.updateBadges()
        }

        NotificationCenter.default.addObserver(
            forName: RunningAppsService.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.gridCanvas.updateRunningIndicators()
            self.folderOverlay.updateRunningIndicators()
        }

        // Automatically reload native macOS icons when system Appearance or Icon Style changes
        let distributed = DistributedNotificationCenter.default()
        for name in ["AppleInterfaceThemeChangedNotification", "AppleIconAppearanceChangedNotification"] {
            distributed.addObserver(
                forName: Notification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                IconCache.shared.clearAll()
                self.gridCanvas.refreshIcons()
                self.folderOverlay.refreshIcons()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.isVisible {
                self.hide(animated: false)
            }
            self.refreshWallpaperIfNeeded(animated: false)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.isVisible else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier != Bundle.main.bundleIdentifier {
                self.hide(animated: false)
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isVisible else { return }
            self.hide(animated: false)
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resizeToActiveScreen()
        }
    }

    private func ensureWindowCreated() {
        if window != nil { return }

        guard let screen = targetScreen() else { return }
        let win = LaunchpadWindow(frame: screen.frame)
        guard let root = win.contentView else { return }
        root.wantsLayer = true
        root.layer?.masksToBounds = true

        backdropView.frame = root.bounds
        backdropView.autoresizingMask = [.width, .height]
        root.addSubview(backdropView)

        contentContainer.frame = root.bounds
        contentContainer.autoresizingMask = [.width, .height]
        contentContainer.wantsLayer = true
        contentContainer.layer?.masksToBounds = false
        root.addSubview(contentContainer)

        gridCanvas.frame = contentContainer.bounds
        gridCanvas.autoresizingMask = [.width, .height]
        gridCanvas.updateGridDimensions(columns: settings.columns, rows: settings.rows)
        contentContainer.addSubview(gridCanvas)

        contentContainer.addSubview(searchBar)
        setupCircleButton(
            host: settingsButtonHost,
            button: settingsButton,
            symbol: "gearshape",
            accessibility: "Preferences",
            toolTip: "Preferences",
            action: #selector(settingsButtonTapped)
        )
        contentContainer.addSubview(settingsButtonHost)
        setupCircleButton(
            host: clipboardButtonHost,
            button: clipboardButton,
            symbol: "doc.on.clipboard",
            accessibility: "Clipboard History",
            toolTip: "Clipboard History",
            action: #selector(clipboardButtonTapped)
        )
        contentContainer.addSubview(clipboardButtonHost)
        contentContainer.addSubview(pageIndicator)

        folderOverlay.frame = root.bounds
        folderOverlay.autoresizingMask = [.width, .height]
        folderOverlay.isHidden = true
        root.addSubview(folderOverlay)

        clipboardPanel.frame = root.bounds
        clipboardPanel.autoresizingMask = [.width, .height]
        clipboardPanel.isHidden = true
        clipboardPanel.update(entries: clipboardService.entries)
        root.addSubview(clipboardPanel)

        deleteConfirmation.frame = root.bounds
        deleteConfirmation.autoresizingMask = [.width, .height]
        deleteConfirmation.isHidden = true
        root.addSubview(deleteConfirmation)

        wireCallbacks(on: win)
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: win,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isVisible else { return }
            if self.shouldHideOnResignKey?() == false {
                return
            }
            self.hide(animated: false)
        }
        self.window = win
        layoutChrome(for: root.bounds.size)
        pushGridItems(preservePage: false, animated: false)
    }

    private func wireCallbacks(on win: LaunchpadWindow) {
        win.onEscapePressed = { [weak self] in
            self?.handleLayeredDismissal()
        }

        win.onKeyEvent = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        win.onFlagsChangedEvent = { [weak self] event in
            guard let self else { return }
            guard self.deleteConfirmation.isHidden, !self.folderOverlay.isEditingTitle else { return }
            if event.keyCode == 58 || event.keyCode == 61 { // Option keys
                guard event.modifierFlags.contains(.option) else { return } // Toggle on press only
                if self.isJiggling {
                    self.setJiggling(false)
                } else if self.openFolderID == nil && self.currentQuery.isEmpty {
                    self.setJiggling(true)
                }
            }
        }

        searchBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            let previousTrimmed = self.currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let newTrimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            self.currentQuery = query
            if !newTrimmed.isEmpty && self.openFolderID != nil {
                self.closeFolder(animated: true)
            }
            if !newTrimmed.isEmpty && self.isJiggling {
                self.setJiggling(false)
            }
            guard previousTrimmed != newTrimmed else { return }
            self.pushGridItems(preservePage: false, animated: false)
        }

        searchBar.onSubmit = { [weak self] in
            _ = self?.gridCanvas.launchFocusedItem()
        }

        searchBar.onEscape = { [weak self] in
            self?.handleLayeredDismissal()
        }

        searchBar.onArrowKey = { [weak self] keyCode in
            guard let self else { return false }
            // Pressing Down from search bar moves focus into the grid and highlights the first item
            if keyCode == 125 {
                self.searchBar.unfocus()
                self.window?.makeFirstResponder(self.gridCanvas)
                self.gridCanvas.focusFirstItemIfNeeded()
                return true
            }
            return self.gridCanvas.handleArrowKey(keyCode)
        }

        pageIndicator.onSelectPage = { [weak self] page in
            self?.gridCanvas.goToPage(page, animated: true)
        }

        gridCanvas.onPageChanged = { [weak self] current, total in
            self?.pageIndicator.update(pageCount: total, currentPage: current)
        }

        gridCanvas.onAppClicked = { [weak self] app, tile in
            self?.launchApp(app, fromTile: tile)
        }

        gridCanvas.onFolderClicked = { [weak self] folder, rect in
            self?.openFolder(folder, anchorRect: rect)
        }

        gridCanvas.onEmptyAreaClicked = { [weak self] in
            self?.handleLayeredDismissal()
        }

        gridCanvas.onLayoutMutated = { [weak self] newPages in
            guard let self, self.currentQuery.isEmpty else { return }
            self.layoutState.pages = newPages
            self.layoutState.removeEmptyPages()
            LayoutStore.shared.save(self.layoutState)
        }

        gridCanvas.onMergeIntoFolder = { [weak self] snapshotPages, dragged, target in
            self?.mergeItems(snapshotPages: snapshotPages, dragged: dragged, into: target)
        }

        gridCanvas.onRequestJiggle = { [weak self] in
            self?.setJiggling(true)
        }

        gridCanvas.onDeleteApp = { [weak self] app in
            self?.confirmAndDeleteApp(app)
        }

        gridCanvas.onContextMenu = { [weak self] item, event in
            guard let self else { return }
            self.showContextMenu(for: item, event: event, in: self.gridCanvas)
        }

        gridCanvas.onPinchDismiss = { [weak self] in
            self?.hide()
        }

        folderOverlay.onCloseRequested = { [weak self] in
            self?.closeFolder(animated: true)
        }

        folderOverlay.onTitleChanged = { [weak self] folderID, newTitle in
            self?.updateFolderTitle(folderID: folderID, newTitle: newTitle)
        }

        folderOverlay.onAppLaunched = { [weak self] app, tile in
            self?.launchApp(app, fromTile: tile)
        }

        folderOverlay.onReorder = { [weak self] folderID, apps in
            self?.updateFolderApps(folderID: folderID, apps: apps)
        }

        folderOverlay.onDragOutApp = { [weak self] folderID, app, windowPoint in
            self?.extractAppFromFolder(folderID: folderID, app: app, at: windowPoint)
        }

        folderOverlay.onRequestJiggle = { [weak self] in
            self?.setJiggling(true)
        }

        folderOverlay.onDeleteApp = { [weak self] app in
            self?.confirmAndDeleteApp(app)
        }

        folderOverlay.onContextMenu = { [weak self] app, event in
            guard let self else { return }
            self.showContextMenu(for: .app(app), event: event, in: self.folderOverlay)
        }

        clipboardPanel.onSelectEntry = { [weak self] entry in
            self?.clipboardService.copy(entry: entry)
            self?.clipboardPanel.dismiss()
        }

        clipboardPanel.onTogglePin = { [weak self] id in
            self?.clipboardService.togglePin(id: id)
        }

        clipboardPanel.onDeleteEntry = { [weak self] id in
            self?.clipboardService.remove(id: id)
        }

        clipboardPanel.onClearAll = { [weak self] in
            self?.clipboardService.clearAll()
        }

        clipboardPanel.onClearSince = { [weak self] date in
            self?.clipboardService.clearSince(date)
        }

        clipboardPanel.onDismiss = { [weak self] in
            self?.clipboardPanel.dismiss()
        }
    }

    private func layoutChrome(for size: CGSize) {
        let topInset = max(window?.screen?.safeAreaInsets.top ?? 0, 38)
        let barH: CGFloat = 36
        let barY = size.height - topInset - 18 - barH

        let searchW: CGFloat = 264
        searchBar.frame = NSRect(
            x: (size.width - searchW) / 2.0,
            y: barY,
            width: searchW,
            height: barH
        )

        let btnSize: CGFloat = 34
        let btnY = barY + (barH - btnSize) / 2.0
        settingsButtonHost.frame = NSRect(x: 28, y: btnY, width: btnSize, height: btnSize)
        clipboardButtonHost.frame = NSRect(x: 28 + btnSize + 12, y: btnY, width: btnSize, height: btnSize)

        pageIndicator.frame = NSRect(
            x: 0,
            y: 28,
            width: size.width,
            height: 24
        )
    }

    private func setupCircleButton(
        host: NSView,
        button: NSButton,
        symbol: String,
        accessibility: String,
        toolTip: String,
        action: Selector
    ) {
        let size: CGFloat = 34
        host.frame = NSRect(origin: host.frame.origin, size: NSSize(width: size, height: size))
        host.wantsLayer = true
        host.layer?.masksToBounds = false
        host.subviews.forEach { $0.removeFromSuperview() }

        let visual = NSVisualEffectView()
        visual.material = .hudWindow
        visual.blendingMode = .withinWindow
        visual.state = .active
        visual.appearance = NSAppearance(named: .darkAqua)
        visual.wantsLayer = true
        visual.layer?.cornerRadius = size / 2.0
        visual.layer?.masksToBounds = true
        visual.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        visual.layer?.borderWidth = 0.75
        visual.frame = host.bounds
        visual.autoresizingMask = [.width, .height]

        button.title = ""
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.frame = visual.bounds
        button.autoresizingMask = [.width, .height]
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility) {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            button.image = img.withSymbolConfiguration(config)
        }
        button.contentTintColor = NSColor(calibratedWhite: 1.0, alpha: 0.88)
        button.toolTip = toolTip
        button.target = self
        button.action = action

        visual.addSubview(button)
        host.addSubview(visual)
    }

    @objc private func settingsButtonTapped() {
        clipboardPanel.dismiss()
        onOpenPreferences?()
    }

    @objc private func clipboardButtonTapped() {
        if clipboardPanel.isHidden {
            if isJiggling { setJiggling(false) }
            clipboardService.refreshNow()
            clipboardPanel.update(entries: clipboardService.entries)
            clipboardPanel.present(animated: true)
        } else {
            clipboardPanel.dismiss()
        }
    }

    private func targetScreen() -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func resizeToActiveScreen() {
        guard let window, let screen = targetScreen() else { return }
        window.setFrame(screen.frame, display: true)
        if let root = window.contentView {
            layoutChrome(for: root.bounds.size)
        }
        refreshWallpaperIfNeeded(animated: false)
    }

    // MARK: - Public API
    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        ensureWindowCreated()
        guard let window, let screen = targetScreen() else { return }

        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
            if let root = window.contentView {
                layoutChrome(for: root.bounds.size)
            }
        }

        refreshWallpaperIfNeeded(animated: false)
        gridCanvas.resetAllTransientVisuals()

        if !currentQuery.isEmpty {
            currentQuery = ""
            searchBar.clear(resignFocus: false, notify: false)
            pushGridItems(preservePage: true, animated: false)
        }

        let wasHidden = !isVisible
        isVisible = true
        onVisibilityChanged?(true)
        idleTrimWorkItem?.cancel()
        idleTrimWorkItem = nil
        backdropView.setActive(true)
        gridCanvas.restoreIconsForVisiblePages()
        BadgeService.shared.startPolling()
        gridCanvas.setClockTicking(true)
        folderOverlay.setClockTicking(true)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.makeFirstResponder(gridCanvas)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard let backdropLayer = backdropView.layer, let gridLayer = contentContainer.layer else { return }

        let currentBackdropOpacity = wasHidden ? 0.0 : (backdropLayer.presentation()?.opacity ?? backdropLayer.opacity)
        let currentGridOpacity = wasHidden ? 0.0 : (gridLayer.presentation()?.opacity ?? gridLayer.opacity)

        CATransaction.begin()

        let backdropAnim = CABasicAnimation(keyPath: "opacity")
        backdropAnim.fromValue = currentBackdropOpacity
        backdropAnim.toValue = 1.0
        backdropAnim.duration = reduceMotion ? 0.14 : 0.24
        backdropAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        backdropLayer.add(backdropAnim, forKey: "openBackdrop")

        let gridFade = CABasicAnimation(keyPath: "opacity")
        gridFade.fromValue = currentGridOpacity
        gridFade.toValue = 1.0
        gridFade.duration = reduceMotion ? 0.14 : 0.24
        gridFade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        gridLayer.add(gridFade, forKey: "openGridFade")

        if !reduceMotion {
            let startScale: CGFloat = wasHidden ? 1.14 : 1.04
            let scaleAnim = CABasicAnimation(keyPath: "transform")
            scaleAnim.fromValue = centeredScaleTransform(scale: startScale, in: contentContainer.bounds.size)
            scaleAnim.toValue = CATransform3DIdentity
            scaleAnim.duration = 0.27
            scaleAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            gridLayer.add(scaleAnim, forKey: "openGridScale")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.opacity = 1.0
        gridLayer.opacity = 1.0
        gridLayer.transform = CATransform3DIdentity
        CATransaction.commit()

        CATransaction.commit()
    }

    func hide(animated: Bool = true, completion: (() -> Void)? = nil) {
        guard let window, isVisible else {
            completion?()
            return
        }

        if !deleteConfirmation.isHidden {
            deleteConfirmation.dismiss()
        }
        if !clipboardPanel.isHidden {
            clipboardPanel.dismiss()
        }
        gridCanvas.cancelActiveDrag()
        if openFolderID != nil {
            closeFolder(animated: false)
        }
        if isJiggling {
            setJiggling(false)
        }
        searchBar.unfocus()

        isVisible = false
        onVisibilityChanged?(false)
        BadgeService.shared.stopPolling()
        gridCanvas.setClockTicking(false)
        folderOverlay.setClockTicking(false)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated, let backdropLayer = backdropView.layer, let gridLayer = contentContainer.layer else {
            if let backdropLayer = backdropView.layer, let gridLayer = contentContainer.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backdropLayer.opacity = 0.0
                gridLayer.opacity = 0.0
                gridLayer.transform = CATransform3DIdentity
                CATransaction.commit()
            }
            window.orderOut(nil)
            backdropView.setActive(false)
            scheduleIdleMemoryTrim()
            completion?()
            return
        }

        let currentBackdropOpacity = backdropLayer.presentation()?.opacity ?? backdropLayer.opacity
        let currentGridOpacity = gridLayer.presentation()?.opacity ?? gridLayer.opacity

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            if !self.isVisible {
                window.orderOut(nil)
                self.backdropView.setActive(false)
                self.scheduleIdleMemoryTrim()
            }
            completion?()
        }

        let backdropAnim = CABasicAnimation(keyPath: "opacity")
        backdropAnim.fromValue = currentBackdropOpacity
        backdropAnim.toValue = 0.0
        backdropAnim.duration = reduceMotion ? 0.12 : 0.20
        backdropAnim.timingFunction = CAMediaTimingFunction(name: .easeIn)
        backdropLayer.add(backdropAnim, forKey: "closeBackdrop")

        let gridFade = CABasicAnimation(keyPath: "opacity")
        gridFade.fromValue = currentGridOpacity
        gridFade.toValue = 0.0
        gridFade.duration = reduceMotion ? 0.12 : 0.19
        gridFade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        gridLayer.add(gridFade, forKey: "closeGridFade")

        if !reduceMotion {
            let endTransform = centeredScaleTransform(scale: 1.09, in: contentContainer.bounds.size)
            let scaleAnim = CABasicAnimation(keyPath: "transform")
            scaleAnim.fromValue = gridLayer.presentation()?.transform ?? CATransform3DIdentity
            scaleAnim.toValue = endTransform
            scaleAnim.duration = 0.20
            scaleAnim.timingFunction = CAMediaTimingFunction(name: .easeIn)
            gridLayer.add(scaleAnim, forKey: "closeGridScale")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.opacity = 0.0
        gridLayer.opacity = 0.0
        gridLayer.transform = reduceMotion ? CATransform3DIdentity : centeredScaleTransform(scale: 1.09, in: contentContainer.bounds.size)
        CATransaction.commit()

        CATransaction.commit()
    }

    func reloadApps(initial: Bool) {
        reloadGeneration &+= 1
        let expectedGen = reloadGeneration
        let itemsPerPage = settings.itemsPerPage

        reloadQueue.async { [weak self] in
            guard let self else { return }
            let apps = AppScanner.shared.scanInstalledApps()
            let hidden = AppSettings.shared.hiddenAppIDs
            let visibleApps = apps.filter { !hidden.contains($0.id) }
            let state = LayoutStore.shared.loadAndReconcile(with: visibleApps, itemsPerPage: itemsPerPage)
            // Only prewarm the first visible page at 160px instead of decoding every installed app up front
            let firstPageApps = state.pages.first?.compactMap { item -> AppItem? in
                if case .app(let app) = item { return app }
                return nil
            } ?? Array(visibleApps.prefix(itemsPerPage))
            IconCache.shared.prewarm(apps: firstPageApps, size: 128)

            DispatchQueue.main.async {
                guard self.reloadGeneration == expectedGen else { return }
                self.installedApps = apps
                self.layoutState = state
                self.pushGridItems(preservePage: !initial, animated: !initial && self.isVisible)

                // Evict cached folder overlays that no longer exist
                let validFolderIDs = Set(self.layoutState.pages.flatMap { page in
                    page.compactMap { $0.asFolder?.id }
                })
                self.folderOverlay.evictUnusedFolders(keeping: validFolderIDs)

                // Keep open folder overlay in sync if an app inside it was deleted or changed
                if let activeFolderID = self.openFolderID {
                    if let found = self.layoutState.folder(withID: activeFolderID) {
                        self.folderOverlay.updateFolder(found.folder)
                    } else {
                        self.closeFolder(animated: true)
                    }
                }
            }
        }
    }

    func resetLayout() {
        let hidden = settings.hiddenAppIDs
        let visibleApps = installedApps.filter { !hidden.contains($0.id) }
        let fresh = LayoutStore.shared.resetLayout(with: visibleApps, itemsPerPage: settings.itemsPerPage)
        layoutState = fresh
        deleteConfirmation.dismiss()
        closeFolder(animated: false)
        setJiggling(false)
        currentQuery = ""
        searchBar.clear(resignFocus: true, notify: false)
        pushGridItems(preservePage: false, animated: true)
    }

    func exportLayout(to url: URL) throws {
        try LayoutStore.shared.exportLayout(layoutState, to: url)
    }

    func importLayout(from url: URL) throws {
        let hidden = settings.hiddenAppIDs
        let visibleApps = installedApps.filter { !hidden.contains($0.id) }
        let imported = try LayoutStore.shared.importLayout(from: url, with: visibleApps, itemsPerPage: settings.itemsPerPage)
        layoutState = imported
        deleteConfirmation.dismiss()
        closeFolder(animated: false)
        setJiggling(false)
        currentQuery = ""
        searchBar.clear(resignFocus: true, notify: false)
        pushGridItems(preservePage: false, animated: isVisible)
    }

    private func scheduleIdleMemoryTrim() {
        idleTrimWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isVisible else { return }
            // Keep current page icon contents hot for instant reopen,
            // while releasing off-page icons, cached folder icons, duplicate NSCache entries, and empty malloc pages.
            self.gridCanvas.releaseOffPageIcons()
            self.folderOverlay.releaseCachedIcons()
            IconCache.shared.clearAll()
            malloc_zone_pressure_relief(nil, 0)
        }
        idleTrimWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)
    }

    func refreshWallpaperIfNeeded(animated: Bool) {
        backdropView.updateBlurRadius(settings.blurRadius)
        backdropView.updateDimAmount(settings.backdropDim)
    }

    private func applySettingsChange(_ kind: AppSettings.ChangeKind) {
        switch kind {
        case .grid:
            let newPerPage = settings.itemsPerPage
            layoutState = LayoutStore.shared.reflow(state: layoutState, itemsPerPage: newPerPage)
            LayoutStore.shared.save(layoutState)
            gridCanvas.updateGridDimensions(columns: settings.columns, rows: settings.rows, relayout: false)
            pushGridItems(preservePage: true, animated: isVisible)
        case .appearance:
            refreshWallpaperIfNeeded(animated: isVisible)
        case .icons:
            gridCanvas.updateLabelVisibility(animated: isVisible)
            folderOverlay.updateLabelVisibility(animated: isVisible)
        case .badges:
            BadgeService.shared.refreshNow()
            gridCanvas.updateBadges()
            folderOverlay.updateBadges()
        case .runningIndicators:
            RunningAppsService.shared.refreshSnapshot()
            gridCanvas.updateRunningIndicators()
            folderOverlay.updateRunningIndicators()
        case .hiddenApps:
            reloadApps(initial: false)
        case .triggers, .menuBar:
            break
        case .all:
            let newPerPage = settings.itemsPerPage
            layoutState = LayoutStore.shared.reflow(state: layoutState, itemsPerPage: newPerPage)
            LayoutStore.shared.save(layoutState)
            gridCanvas.updateGridDimensions(columns: settings.columns, rows: settings.rows, relayout: false)
            pushGridItems(preservePage: true, animated: isVisible)
            refreshWallpaperIfNeeded(animated: isVisible)
            IconCache.shared.clearAll()
            gridCanvas.refreshIcons()
            folderOverlay.refreshIcons()
            BadgeService.shared.refreshNow()
            gridCanvas.updateBadges()
            folderOverlay.updateBadges()
            RunningAppsService.shared.refreshSnapshot()
            gridCanvas.updateRunningIndicators()
            folderOverlay.updateRunningIndicators()
        }
    }

    private func pushGridItems(preservePage: Bool, animated: Bool) {
        if currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            gridCanvas.setItems(pages: layoutState.pages, isSearchMode: false, preservePage: preservePage, animated: animated)
        } else {
            let matches = searchController.filter(apps: layoutState.allApps(), query: currentQuery)
            let perPage = max(1, settings.itemsPerPage)
            var resultPages: [[LaunchpadItem]] = []
            var idx = 0
            while idx < matches.count {
                let end = min(idx + perPage, matches.count)
                resultPages.append(matches[idx..<end].map { .app($0) })
                idx = end
            }
            if resultPages.isEmpty { resultPages = [[]] }
            gridCanvas.setItems(pages: resultPages, isSearchMode: true, preservePage: false, animated: animated)
        }
    }

    // MARK: - Layered Dismissal & Keyboard Handling
    private func handleLayeredDismissal() {
        // 0. Dismiss delete confirmation
        if !deleteConfirmation.isHidden {
            deleteConfirmation.dismiss()
            return
        }
        // 0.5. Dismiss clipboard panel
        if !clipboardPanel.isHidden {
            clipboardPanel.dismiss()
            return
        }
        // 1. Commit folder title edit
        if folderOverlay.isEditingTitle {
            folderOverlay.commitTitleEdit()
            return
        }
        // 2. Exit jiggle mode
        if isJiggling {
            setJiggling(false)
            return
        }
        // 3. Close open folder
        if openFolderID != nil {
            closeFolder(animated: true)
            return
        }
        // 4. Clear search query
        if !currentQuery.isEmpty {
            currentQuery = ""
            searchBar.clear(resignFocus: true, notify: false)
            pushGridItems(preservePage: true, animated: false)
            return
        }
        // 5. Dismiss Launchpad
        hide()
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        // When delete confirmation modal is open, capture all keyboard input
        if !deleteConfirmation.isHidden {
            switch event.keyCode {
            case 53: // Esc
                deleteConfirmation.cancel()
            case 36, 76: // Return / Enter
                deleteConfirmation.confirm()
            default:
                break
            }
            return true
        }

        if !clipboardPanel.isHidden {
            if clipboardPanel.isSearchFocused || event.modifierFlags.contains(.command) {
                return false
            }
            switch event.keyCode {
            case 53: // Esc
                clipboardPanel.dismiss()
                return true
            case 51: // Backspace
                clipboardPanel.deleteLastSearchCharacter()
                return true
            default:
                break
            }
            let mods = event.modifierFlags.intersection([.command, .control])
            if mods.isEmpty,
               let chars = event.characters,
               chars.count == 1,
               let scalar = chars.unicodeScalars.first,
               CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).union(.whitespaces).contains(scalar) {
                clipboardPanel.focusSearchAndAppend(chars)
                return true
            }
            return true
        }

        if folderOverlay.isEditingTitle {
            return false
        }

        switch event.keyCode {
        case 53: // Esc
            handleLayeredDismissal()
            return true
        case 36, 76: // Return / Enter
            if openFolderID == nil {
                return gridCanvas.launchFocusedItem()
            }
            return false
        case 123, 124, 125, 126: // Arrow keys
            if openFolderID == nil {
                return gridCanvas.handleArrowKey(event.keyCode)
            }
            return false
        case 115: // Home
            if openFolderID == nil {
                gridCanvas.goToPage(0, animated: true)
                return true
            }
            return false
        case 119: // End
            if openFolderID == nil {
                gridCanvas.goToPage(gridCanvas.pageCount - 1, animated: true)
                return true
            }
            return false
        case 51: // Backspace
            if !searchBar.isFocused && !currentQuery.isEmpty {
                currentQuery.removeLast()
                searchBar.query = currentQuery
                pushGridItems(preservePage: false, animated: false)
                return true
            }
            return false
        default:
            break
        }

        // Type-anywhere-to-search for printable characters (without Command/Control)
        let mods = event.modifierFlags.intersection([.command, .control])
        if mods.isEmpty,
           !searchBar.isFocused,
           let chars = event.characters,
           chars.count == 1,
           let scalar = chars.unicodeScalars.first,
           CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).contains(scalar) {
            searchBar.focusAndAppend(chars)
            return true
        }

        return false
    }

    // MARK: - Folders
    private func openFolder(_ folder: FolderItem, anchorRect: NSRect) {
        openFolderID = folder.id
        backdropView.setFolderDimmed(true, animated: true)
        animateGridRecede(true)
        folderOverlay.present(folder: folder, fromAnchorRect: anchorRect, animated: true)
        window?.makeFirstResponder(folderOverlay)
    }

    private func closeFolder(animated: Bool) {
        guard openFolderID != nil else { return }
        openFolderID = nil
        backdropView.setFolderDimmed(false, animated: animated)
        animateGridRecede(false)
        folderOverlay.dismiss(animated: animated) { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.gridCanvas)
        }
    }

    private func animateGridRecede(_ recede: Bool) {
        guard let gridLayer = contentContainer.layer else { return }
        let targetOpacity: Float = recede ? 0.35 : 1.0
        let targetScale: CGFloat = recede ? 0.96 : 1.0

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = gridLayer.presentation()?.opacity ?? gridLayer.opacity
        fade.toValue = targetOpacity
        fade.duration = 0.24
        gridLayer.add(fade, forKey: "recedeFade")

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let targetTransform = centeredScaleTransform(scale: targetScale, in: contentContainer.bounds.size)
            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = gridLayer.presentation()?.transform ?? gridLayer.transform
            scale.toValue = targetTransform
            scale.duration = 0.26
            scale.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            gridLayer.add(scale, forKey: "recedeScale")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gridLayer.opacity = targetOpacity
        gridLayer.transform = centeredScaleTransform(scale: targetScale, in: contentContainer.bounds.size)
        CATransaction.commit()
    }

    /// Scales a layer cleanly around its exact visual center regardless of AppKit's default (0,0) anchorPoint.
    private func centeredScaleTransform(scale: CGFloat, in size: CGSize) -> CATransform3D {
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    private func mergeItems(snapshotPages: [[LaunchpadItem]], dragged: LaunchpadItem, into target: LaunchpadItem) {
        if currentQuery.isEmpty {
            layoutState.pages = snapshotPages
        }
        guard case .app(let draggedApp) = dragged,
              let dragLoc = layoutState.location(ofItemID: dragged.id),
              let targetLoc = layoutState.location(ofItemID: target.id) else {
            return
        }

        // Remove dragged app first (adjusting target index if on same page & before target)
        layoutState.pages[dragLoc.page].remove(at: dragLoc.index)
        var adjustedTargetIdx = targetLoc.index
        if dragLoc.page == targetLoc.page && dragLoc.index < targetLoc.index {
            adjustedTargetIdx -= 1
        }

        switch target {
        case .app(let targetApp):
            let newFolder = FolderItem(title: "Folder", apps: [targetApp, draggedApp])
            layoutState.pages[targetLoc.page][adjustedTargetIdx] = .folder(newFolder)
            layoutState.removeEmptyPages()
            LayoutStore.shared.save(layoutState)
            pushGridItems(preservePage: true, animated: true)

            if let rect = gridCanvas.tileFrame(forFolderID: newFolder.id) {
                openFolder(newFolder, anchorRect: rect)
            }

        case .folder(var existingFolder):
            existingFolder.apps.append(draggedApp)
            layoutState.pages[targetLoc.page][adjustedTargetIdx] = .folder(existingFolder)
            layoutState.removeEmptyPages()
            LayoutStore.shared.save(layoutState)
            pushGridItems(preservePage: true, animated: true)
        }
    }

    private func updateFolderTitle(folderID: UUID, newTitle: String) {
        guard let found = layoutState.folder(withID: folderID) else { return }
        var updated = found.folder
        updated.title = newTitle
        layoutState.pages[found.location.page][found.location.index] = .folder(updated)
        LayoutStore.shared.save(layoutState)
        pushGridItems(preservePage: true, animated: false)
    }

    private func updateFolderApps(folderID: UUID, apps: [AppItem]) {
        guard let found = layoutState.folder(withID: folderID) else { return }
        if apps.count <= 1 {
            if let last = apps.first {
                layoutState.pages[found.location.page][found.location.index] = .app(last)
            } else {
                layoutState.pages[found.location.page].remove(at: found.location.index)
            }
            layoutState.removeEmptyPages()
            LayoutStore.shared.save(layoutState)
            closeFolder(animated: true)
            pushGridItems(preservePage: true, animated: true)
            return
        }

        var updated = found.folder
        updated.apps = apps
        layoutState.pages[found.location.page][found.location.index] = .folder(updated)
        LayoutStore.shared.save(layoutState)
        pushGridItems(preservePage: true, animated: false)
    }

    private func extractAppFromFolder(folderID: UUID, app: AppItem, at windowPoint: NSPoint) {
        guard let found = layoutState.folder(withID: folderID) else { return }
        var updatedApps = found.folder.apps
        updatedApps.removeAll { $0.id == app.id }

        let folderPage = found.location.page
        let folderIndex = found.location.index

        if updatedApps.count == 1, let single = updatedApps.first {
            layoutState.pages[folderPage][folderIndex] = .app(single)
        } else if updatedApps.isEmpty {
            layoutState.pages[folderPage].remove(at: folderIndex)
        } else {
            var updatedFolder = found.folder
            updatedFolder.apps = updatedApps
            layoutState.pages[folderPage][folderIndex] = .folder(updatedFolder)
        }

        // Insert extracted app right next to its parent folder (cascading if page is full)
        layoutState.ensurePageExists(folderPage)
        let insertIndex = min(folderIndex + 1, layoutState.pages[folderPage].count)
        layoutState.pages[folderPage].insert(.app(app), at: insertIndex)

        var p = folderPage
        while layoutState.pages[p].count > settings.itemsPerPage {
            let overflow = layoutState.pages[p].removeLast()
            layoutState.ensurePageExists(p + 1)
            layoutState.pages[p + 1].insert(overflow, at: 0)
            p += 1
        }

        layoutState.removeEmptyPages()
        LayoutStore.shared.save(layoutState)
        pushGridItems(preservePage: true, animated: true)
        closeFolder(animated: true)

        // Immediately hand off the live drag to GridCanvasView so the user keeps holding the icon!
        gridCanvas.beginExternalDrag(for: .app(app), at: windowPoint)
    }

    // MARK: - Jiggle, Launch, Delete & Context Menu
    private func setJiggling(_ jiggling: Bool) {
        isJiggling = jiggling
        gridCanvas.setJiggling(jiggling)
        folderOverlay.setJiggling(jiggling)
    }

    private func openApplicationBundle(_ app: AppItem) {
        let primaryURL: URL
        if FileManager.default.fileExists(atPath: app.path) {
            primaryURL = app.url
        } else if !app.bundleID.isEmpty,
                  let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
            primaryURL = resolved
        } else {
            primaryURL = app.url
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = true

        NSWorkspace.shared.openApplication(at: primaryURL, configuration: config) { runningApp, error in
            if let error {
                NSLog("[OldPad] openApplication failed for %@ (%@): %@", app.name, primaryURL.path, error.localizedDescription)
                DispatchQueue.main.async {
                    if !NSWorkspace.shared.open(primaryURL) {
                        if !app.bundleID.isEmpty,
                           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first {
                            existing.unhide()
                            existing.activate()
                        } else {
                            NSSound.beep()
                        }
                    }
                }
            } else if let runningApp, runningApp.isHidden {
                DispatchQueue.main.async {
                    runningApp.unhide()
                    runningApp.activate()
                }
            }
        }
    }

    private func launchApp(_ app: AppItem, fromTile tile: ItemTileView) {
        tile.playLaunchPulse()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            self.openApplicationBundle(app)
            self.hide(animated: true)
        }
    }

    private func confirmAndDeleteApp(_ app: AppItem) {
        guard app.isRemovable else { return }

        deleteConfirmation.present(
            for: app,
            onConfirm: { [weak self] in
                NSWorkspace.shared.recycle([app.url]) { _, error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if let error {
                            NSSound.beep()
                            NSLog("[OldPad] Failed to move %@ to Trash: %@", app.name, error.localizedDescription)
                            return
                        }
                        IconCache.shared.invalidate(path: app.path)
                        self.reloadApps(initial: false)
                    }
                }
            },
            onCancel: { }
        )
    }

    private func showContextMenu(for item: LaunchpadItem, event: NSEvent, in sourceView: NSView) {
        let menu = NSMenu()
        switch item {
        case .app(let app):
            let isRunning = RunningAppsService.shared.isRunning(bundleID: app.bundleID)
            let openItem = NSMenuItem(
                title: isRunning ? "Switch to \(app.name)" : "Open",
                action: #selector(contextOpen(_:)),
                keyEquivalent: ""
            )
            openItem.target = self
            openItem.representedObject = app
            menu.addItem(openItem)

            let revealItem = NSMenuItem(title: "Show in Finder", action: #selector(contextReveal(_:)), keyEquivalent: "")
            revealItem.target = self
            revealItem.representedObject = app
            menu.addItem(revealItem)

            if isRunning {
                let quitItem = NSMenuItem(title: "Quit \(app.name)", action: #selector(contextQuit(_:)), keyEquivalent: "")
                quitItem.target = self
                quitItem.representedObject = app
                menu.addItem(quitItem)
            }

            menu.addItem(NSMenuItem.separator())

            let jiggleItem = NSMenuItem(
                title: isJiggling ? "Done Rearranging" : "Rearrange Apps…",
                action: #selector(contextToggleJiggle),
                keyEquivalent: ""
            )
            jiggleItem.target = self
            menu.addItem(jiggleItem)

            let hideItem = NSMenuItem(title: "Hide from OldPad", action: #selector(contextHide(_:)), keyEquivalent: "")
            hideItem.target = self
            hideItem.representedObject = app
            menu.addItem(hideItem)

            if app.isRemovable {
                let trashItem = NSMenuItem(title: "Move to Trash…", action: #selector(contextTrash(_:)), keyEquivalent: "")
                trashItem.target = self
                trashItem.representedObject = app
                menu.addItem(trashItem)
            }

        case .folder(let folder):
            let openItem = NSMenuItem(title: "Open Folder", action: #selector(contextOpenFolder(_:)), keyEquivalent: "")
            openItem.target = self
            openItem.representedObject = folder
            menu.addItem(openItem)

            let jiggleItem = NSMenuItem(
                title: isJiggling ? "Done Rearranging" : "Rearrange Apps…",
                action: #selector(contextToggleJiggle),
                keyEquivalent: ""
            )
            jiggleItem.target = self
            menu.addItem(jiggleItem)
        }

        NSMenu.popUpContextMenu(menu, with: event, for: sourceView)
    }

    @objc private func contextOpen(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppItem else { return }
        openApplicationBundle(app)
        hide(animated: true)
    }

    @objc private func contextReveal(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppItem else { return }
        hide {
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        }
    }

    @objc private func contextQuit(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppItem else { return }
        RunningAppsService.shared.runningApplication(for: app.bundleID)?.terminate()
    }

    @objc private func contextHide(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppItem else { return }
        if let activeFolderID = openFolderID,
           let folder = layoutState.folder(withID: activeFolderID)?.folder,
           folder.apps.count <= 2 && folder.apps.contains(where: { $0.id == app.id }) {
            closeFolder(animated: true)
        }
        settings.hideApp(id: app.id)
    }

    @objc private func contextToggleJiggle() {
        let next = !isJiggling
        DispatchQueue.main.async { [weak self] in
            self?.setJiggling(next)
        }
    }

    @objc private func contextTrash(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppItem else { return }
        confirmAndDeleteApp(app)
    }

    @objc private func contextOpenFolder(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? FolderItem else { return }
        let rect = gridCanvas.tileFrame(forFolderID: folder.id) ?? NSRect(x: 0, y: 0, width: 100, height: 100)
        openFolder(folder, anchorRect: rect)
    }
}
