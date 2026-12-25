import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var launchpadController: LaunchpadController!
    private var hotKeyManager = HotKeyManager()
    private var hotCornerMonitor = HotCornerMonitor()
    private var pinchGestureMonitor = PinchGestureMonitor()
    private var preferencesController: PreferencesWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        setupMainMenu()
        launchpadController = LaunchpadController()
        launchpadController.onOpenPreferences = { [weak self] in
            self?.openPreferences()
        }
        launchpadController.shouldHideOnResignKey = { [weak self] in
            guard let prefsWindow = self?.preferencesController?.window else { return true }
            return !prefsWindow.isVisible
        }
        launchpadController.onVisibilityChanged = { [weak self] visible in
            if !visible {
                self?.preferencesController?.setFloatingAboveLaunchpad(false)
            }
        }
        setupStatusItem()
        registerTriggers()

        NotificationCenter.default.addObserver(
            forName: AppSettings.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let kind = note.userInfo?[AppSettings.changeKindUserInfoKey] as? AppSettings.ChangeKind ?? .all
            switch kind {
            case .triggers:
                self.registerTriggers()
            case .menuBar:
                self.statusItem?.isVisible = AppSettings.shared.showMenuBarIcon
            case .all:
                self.registerTriggers()
                self.statusItem?.isVisible = AppSettings.shared.showMenuBarIcon
            case .grid, .appearance, .icons, .badges, .runningIndicators, .hiddenApps:
                break
            }
        }

        // Open OldPad immediately on manual launch, but stay quiet when auto-launched at macOS login
        if !launchedAsLoginItem() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.launchpadController.show()
            }
        }
    }

    private func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              let propData = event.paramDescriptor(forKeyword: keyAEPropData) else {
            return false
        }
        return propData.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        launchpadController.toggle()
        return true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // Application menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit OldPad", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+C, Cmd+V, Cmd+X, Cmd+A, Cmd+Z in all search/text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let img = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "OldPad") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "⊞"
            }
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        item.isVisible = AppSettings.shared.showMenuBarIcon
        statusItem = item
    }

    private func registerTriggers() {
        let settings = AppSettings.shared
        let ok = hotKeyManager.register(preset: settings.hotKeyPreset) { [weak self] in
            self?.launchpadController.toggle()
        }
        preferencesController?.updateHotKeyStatus(active: ok, preset: settings.hotKeyPreset)
        hotCornerMonitor.onTrigger = { [weak self] in
            self?.launchpadController.toggle()
        }
        hotCornerMonitor.configure(corner: settings.hotCorner)

        pinchGestureMonitor.onPinchIn = { [weak self] in
            self?.launchpadController.show()
        }
        pinchGestureMonitor.onPinchOut = { [weak self] in
            self?.launchpadController.hide()
        }
        pinchGestureMonitor.onMissionControlSwipe = { [weak self] in
            self?.launchpadController.hide(animated: false)
        }
        pinchGestureMonitor.setEnabled(settings.pinchGestureEnabled)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            launchpadController.toggle()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
        } else {
            launchpadController.toggle()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()

        let openItem = NSMenuItem(
            title: launchpadController.isVisible ? "Hide OldPad" : "Open OldPad",
            action: #selector(toggleLaunchpad),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        let prefsItem = NSMenuItem(title: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let rescanItem = NSMenuItem(title: "Rescan Applications", action: #selector(rescanApps), keyEquivalent: "r")
        rescanItem.target = self
        menu.addItem(rescanItem)

        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let resetItem = NSMenuItem(title: "Reset Layout…", action: #selector(resetLayout), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit OldPad", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func toggleLaunchpad() {
        launchpadController.toggle()
    }

    @objc private func openPreferences() {
        if preferencesController == nil {
            let prefs = PreferencesWindowController()
            prefs.onResetLayout = { [weak self] in
                self?.launchpadController.resetLayout()
            }
            prefs.onExportLayout = { [weak self] url in
                guard let self else { return }
                try self.launchpadController.exportLayout(to: url)
            }
            prefs.onImportLayout = { [weak self] url in
                guard let self else { return }
                try self.launchpadController.importLayout(from: url)
            }
            preferencesController = prefs
        }
        preferencesController?.updateHotKeyStatus(
            active: hotKeyManager.lastRegistrationSucceeded,
            preset: AppSettings.shared.hotKeyPreset
        )
        preferencesController?.setFloatingAboveLaunchpad(launchpadController.isVisible)
        preferencesController?.showWindow(nil)
        preferencesController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func rescanApps() {
        launchpadController.reloadApps(initial: false)
    }

    @objc private func checkForUpdates() {
        let targetWindow: NSWindow?
        if let prefsWin = preferencesController?.window, prefsWin.isVisible {
            targetWindow = prefsWin
        } else if launchpadController.isVisible {
            targetWindow = launchpadController.overlayWindow
        } else {
            targetWindow = nil
        }
        UpdateChecker.shared.checkForUpdates(presentAbove: targetWindow)
    }

    @objc private func resetLayout() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Reset OldPad Layout?"
        alert.informativeText = "All custom icon order and folders will be reset to the default layout."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        let parent: NSWindow?
        if let prefsWin = preferencesController?.window, prefsWin.isVisible {
            parent = prefsWin
        } else if launchpadController.isVisible {
            parent = launchpadController.overlayWindow
        } else {
            parent = nil
        }
        if let parent {
            alert.beginSheetModal(for: parent) { [weak self] response in
                if response == .alertFirstButtonReturn {
                    self?.launchpadController.resetLayout()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            launchpadController.resetLayout()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
