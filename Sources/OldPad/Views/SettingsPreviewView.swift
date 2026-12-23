import AppKit
import CoreImage

/// Live Retina preview using your actual macOS wallpaper, real installed app icons, and real app names.
final class SettingsPreviewView: NSView {
    enum Mode: String {
        case hotkey
        case hotCorner
        case pinch
        case grid
        case labels
        case badges
        case blur
        case dim
        case login
        case menuBar
    }

    private struct SampleApp {
        let name: String
        let iconCG: CGImage?
        let badge: String?
    }

    private var currentMode: Mode = .hotkey
    private let stageLayer = CALayer()
    private let captionLabel = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var phase: Bool = false
    private var windowCloseObserver: NSObjectProtocol?
    private var windowBecomeKeyObserver: NSObjectProtocol?

    private let wallpaperImage: NSImage?
    private let wallpaperCI: CIImage?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let sampleApps: [SampleApp]
    private var blurCache: [Int: CGImage] = [:]

    override init(frame frameRect: NSRect) {
        self.wallpaperImage = Self.loadDesktopWallpaper()
        if let img = self.wallpaperImage,
           let tiff = img.tiffRepresentation,
           let ci = CIImage(data: tiff) {
            // Downscale once for fast live Gaussian blur
            let maxW: CGFloat = 480
            let scale = min(1.0, maxW / max(1, ci.extent.width))
            self.wallpaperCI = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        } else {
            self.wallpaperCI = nil
        }
        self.sampleApps = Self.loadSampleApps()
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopTimer()
        removeWindowObservers()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        layer?.masksToBounds = true

        stageLayer.masksToBounds = true
        layer?.addSublayer(stageLayer)

        captionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 236),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            captionLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            captionLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])

        render()
        startTimer()
    }

    override func layout() {
        super.layout()
        stageLayer.frame = bounds
        render()
    }

    func show(_ mode: Mode) {
        let changed = (currentMode != mode)
        currentMode = mode
        if changed {
            phase = false
            startTimer()
        }
        render()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()
        guard let window else {
            stopTimer()
            return
        }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.stopTimer()
        }
        windowBecomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.startTimer()
        }
        if window.isVisible {
            startTimer()
        } else {
            stopTimer()
        }
    }

    private func removeWindowObservers() {
        if let obs = windowCloseObserver {
            NotificationCenter.default.removeObserver(obs)
            windowCloseObserver = nil
        }
        if let obs = windowBecomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            windowBecomeKeyObserver = nil
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startTimer() {
        guard window?.isVisible == true else {
            stopTimer()
            return
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.window?.isVisible == true else {
                self.stopTimer()
                return
            }
            self.phase.toggle()
            // Only re-render looping modes; slider/grid modes stay rock-solid
            switch self.currentMode {
            case .hotkey, .hotCorner, .pinch, .login, .menuBar:
                self.render()
            default:
                break
            }
        }
    }

    // MARK: - Asset Loading

    private static func loadDesktopWallpaper() -> NSImage? {
        // Use a built-in system wallpaper so we never trigger Downloads/Documents folder prompts
        let candidates = [
            "/System/Library/Desktop Pictures/Sequoia Sunrise.heic",
            "/System/Library/Desktop Pictures/Sonoma Horizon.heic",
            "/System/Library/Desktop Pictures/Sonoma.heic",
            "/System/Library/Desktop Pictures/Ventura Graphic.heic",
            "/System/Library/Desktop Pictures/Monterey Graphic.heic",
            "/System/Library/Desktop Pictures/Big Sur Graphic.heic",
            "/System/Library/Desktop Pictures/Hello Blue.heic",
            "/System/Library/Desktop Pictures/Chroma Blue.heic",
            "/System/Library/Desktop Pictures/Solid Colors/Stone.png"
        ]
        let fm = FileManager.default
        for path in candidates where fm.fileExists(atPath: path) {
            if let img = NSImage(contentsOfFile: path) {
                return img
            }
        }
        if let files = try? fm.contentsOfDirectory(atPath: "/System/Library/Desktop Pictures") {
            for file in files where file.hasSuffix(".heic") || file.hasSuffix(".jpg") || file.hasSuffix(".png") {
                if let img = NSImage(contentsOfFile: "/System/Library/Desktop Pictures/\(file)") {
                    return img
                }
            }
        }
        return nil
    }

    private static func loadSampleApps() -> [SampleApp] {
        let candidates: [(String, String?)] = [
            ("/System/Applications/Safari.app", nil),
            ("/System/Applications/Messages.app", "3"),
            ("/System/Applications/Mail.app", "12"),
            ("/System/Applications/Music.app", nil),
            ("/System/Applications/Photos.app", nil),
            ("/System/Applications/Calendar.app", nil),
            ("/System/Applications/Notes.app", nil),
            ("/System/Applications/Reminders.app", "2"),
            ("/System/Applications/Maps.app", nil),
            ("/System/Applications/FaceTime.app", nil),
            ("/System/Applications/App Store.app", "1"),
            ("/System/Applications/System Settings.app", nil),
            ("/System/Applications/Utilities/Terminal.app", nil),
            ("/System/Applications/Preview.app", nil),
            ("/System/Applications/Weather.app", nil),
            ("/System/Applications/Calculator.app", nil),
            ("/System/Applications/Contacts.app", nil),
            ("/System/Applications/Clock.app", nil),
            ("/System/Applications/Books.app", nil),
            ("/System/Applications/Podcasts.app", nil),
            ("/System/Applications/Shortcuts.app", nil),
            ("/System/Applications/Freeform.app", nil),
            ("/System/Applications/Stocks.app", nil),
            ("/System/Applications/TV.app", nil),
            ("/System/Applications/VoiceMemos.app", nil),
            ("/System/Applications/News.app", nil),
            ("/System/Applications/Home.app", nil),
            ("/System/Applications/FindMy.app", nil),
            ("/System/Applications/Stickies.app", nil),
            ("/System/Applications/Dictionary.app", nil),
            ("/System/Applications/TextEdit.app", nil),
            ("/System/Applications/Font Book.app", nil),
            ("/System/Applications/Image Capture.app", nil),
            ("/System/Applications/QuickTime Player.app", nil),
            ("/System/Applications/Utilities/Activity Monitor.app", nil),
            ("/System/Applications/Utilities/Console.app", nil)
        ]

        var result: [SampleApp] = []
        let fm = FileManager.default
        for (path, badge) in candidates where fm.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            let name = url.deletingPathExtension().lastPathComponent
            let icon = NSWorkspace.shared.icon(forFile: path)
            var proposed = NSRect(x: 0, y: 0, width: 128, height: 128)
            let cg = icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
            result.append(SampleApp(name: name, iconCG: cg, badge: badge))
        }
        return result
    }

    private func blurredWallpaperCG(radius: Double) -> CGImage? {
        let bucket = Int((radius / 6.0).rounded()) * 6
        if let cached = blurCache[bucket] { return cached }
        guard let ci = wallpaperCI else { return wallpaperImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) }

        let clamped = ci.clampedToExtent()
        let scaledRadius = max(0, (Double(bucket) / 84.0) * 18.0)
        guard let filter = CIFilter(name: "CIGaussianBlur", parameters: [
            kCIInputImageKey: clamped,
            kCIInputRadiusKey: scaledRadius
        ]), let output = filter.outputImage else {
            return nil
        }
        let cropped = output.cropped(to: ci.extent)
        if let cg = ciContext.createCGImage(cropped, from: ci.extent) {
            blurCache[bucket] = cg
            return cg
        }
        return nil
    }

    // MARK: - Rendering

    private func render() {
        switch currentMode {
        case .hotkey, .hotCorner, .pinch, .labels, .badges:
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.22
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            stageLayer.add(fade, forKey: "smoothTransition")
        default:
            stageLayer.removeAnimation(forKey: "smoothTransition")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        defer { CATransaction.commit() }
        let w = stageLayer.bounds.width
        let h = stageLayer.bounds.height
        guard w > 0, h > 0 else { return }

        let s = AppSettings.shared
        // Match real Mac screen aspect ratio (16:10) filling the preview card
        let maxH = h - 42
        let maxW = w - 28
        let aspect: CGFloat = 16.0 / 10.0
        var screenH = maxH
        var screenW = screenH * aspect
        if screenW > maxW {
            screenW = maxW
            screenH = screenW / aspect
        }
        let screenSize = CGSize(width: screenW, height: screenH)
        let center = CGPoint(x: w / 2, y: (h + 22) / 2)

        switch currentMode {
        case .hotkey:
            captionLabel.stringValue = "Press \(s.hotKeyPreset.title) anywhere to open or close OldPad"
            drawScreen(center: center, size: screenSize, blur: phase ? s.blurRadius : 0, dim: phase ? s.backdropDim : 0) { screen in
                if self.phase {
                    self.addAppGrid(to: screen, cols: min(7, s.columns), rows: min(4, s.rows), showLabels: s.showAppLabels, showBadges: s.showNotificationBadges)
                }
                self.addKeycap(to: screen, title: s.hotKeyPreset.title, active: self.phase)
            }
        case .hotCorner:
            captionLabel.stringValue = s.hotCorner == .none
                ? "Hot Corner is disabled"
                : "Move cursor to \(s.hotCorner.title) corner to open OldPad"
            drawScreen(center: center, size: screenSize, blur: phase && s.hotCorner != .none ? s.blurRadius : 0, dim: phase && s.hotCorner != .none ? s.backdropDim : 0) { screen in
                if self.phase && s.hotCorner != .none {
                    self.addAppGrid(to: screen, cols: 6, rows: 3, showLabels: false, showBadges: false)
                }
                self.addHotCornerIndicator(to: screen, corner: s.hotCorner, triggered: self.phase)
            }
        case .pinch:
            captionLabel.stringValue = s.pinchGestureEnabled
                ? "Pinch 4 fingers in to open, spread out to close"
                : "4-Finger Pinch gesture is turned off"
            drawScreen(center: center, size: screenSize, blur: phase && s.pinchGestureEnabled ? s.blurRadius : 0, dim: phase && s.pinchGestureEnabled ? s.backdropDim : 0) { screen in
                if self.phase && s.pinchGestureEnabled {
                    self.addAppGrid(to: screen, cols: 6, rows: 3, showLabels: false, showBadges: false)
                }
                self.addPinchOverlay(to: screen, enabled: s.pinchGestureEnabled, pinched: self.phase)
            }
        case .grid:
            captionLabel.stringValue = "\(s.columns) × \(s.rows) grid — \(s.itemsPerPage) apps per page"
            drawScreen(center: center, size: screenSize, blur: s.blurRadius, dim: s.backdropDim) { screen in
                self.addAppGrid(to: screen, cols: s.columns, rows: s.rows, showLabels: s.showAppLabels, showBadges: s.showNotificationBadges)
            }
        case .labels:
            captionLabel.stringValue = s.showAppLabels
                ? "App names appear beneath each icon"
                : "Icons-only layout (no text labels)"
            drawScreen(center: center, size: screenSize, blur: s.blurRadius, dim: s.backdropDim) { screen in
                self.addAppGrid(to: screen, cols: 5, rows: 2, showLabels: s.showAppLabels, showBadges: false)
            }
        case .badges:
            captionLabel.stringValue = s.showNotificationBadges
                ? "Live Dock notification counts appear on icons"
                : "Notification badges are hidden"
            drawScreen(center: center, size: screenSize, blur: s.blurRadius, dim: s.backdropDim) { screen in
                self.addAppGrid(to: screen, cols: 4, rows: 2, showLabels: true, showBadges: s.showNotificationBadges)
            }
        case .blur:
            let pct = Int(max(0, min(100, ((s.blurRadius - 12.0) / (84.0 - 12.0)) * 100)))
            captionLabel.stringValue = "Wallpaper blur: \(pct)%"
            drawScreen(center: center, size: screenSize, blur: s.blurRadius, dim: s.backdropDim) { screen in
                self.addAppGrid(to: screen, cols: 5, rows: 2, showLabels: s.showAppLabels, showBadges: false)
            }
        case .dim:
            let pct = Int(max(0, min(100, (s.backdropDim / 0.60) * 100)))
            captionLabel.stringValue = "Backdrop dim: \(pct)%"
            drawScreen(center: center, size: screenSize, blur: s.blurRadius, dim: s.backdropDim) { screen in
                self.addAppGrid(to: screen, cols: 5, rows: 2, showLabels: s.showAppLabels, showBadges: false)
            }
        case .login:
            captionLabel.stringValue = "OldPad launches automatically when you sign in"
            drawScreen(center: center, size: screenSize, blur: phase ? s.blurRadius : 0, dim: phase ? s.backdropDim : 0.2) { screen in
                let icon = CALayer()
                let sz: CGFloat = self.phase ? 48 : 34
                icon.bounds = CGRect(x: 0, y: 0, width: sz, height: sz)
                icon.position = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY + 6)
                icon.contents = NSApp.applicationIconImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                icon.opacity = self.phase ? 1.0 : 0.5
                screen.addSublayer(icon)

                let bar = CALayer()
                bar.bounds = CGRect(x: 0, y: 0, width: 110, height: 4)
                bar.position = CGPoint(x: screen.bounds.midX, y: 20)
                bar.cornerRadius = 2
                bar.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
                screen.addSublayer(bar)

                let fill = CALayer()
                fill.frame = CGRect(x: 0, y: 0, width: self.phase ? 110 : 42, height: 4)
                fill.cornerRadius = 2
                fill.backgroundColor = NSColor.white.cgColor
                bar.addSublayer(fill)
            }
        case .menuBar:
            captionLabel.stringValue = s.showMenuBarIcon
                ? "Quick access icon stays in your macOS menu bar"
                : "Menu bar icon hidden (use top-left gear in OldPad)"
            drawScreen(center: center, size: screenSize, blur: 0, dim: 0) { screen in
                let bar = CALayer()
                bar.frame = CGRect(x: 0, y: screen.bounds.height - 18, width: screen.bounds.width, height: 18)
                bar.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.88).cgColor
                screen.addSublayer(bar)
                guard s.showMenuBarIcon else { return }

                let dot = CALayer()
                dot.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
                dot.position = CGPoint(x: screen.bounds.width - 26, y: 9)
                dot.contents = NSApp.applicationIconImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                bar.addSublayer(dot)

                if self.phase {
                    let menu = CALayer()
                    menu.bounds = CGRect(x: 0, y: 0, width: 92, height: 48)
                    menu.position = CGPoint(x: screen.bounds.width - 54, y: screen.bounds.height - 46)
                    menu.cornerRadius = 7
                    menu.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.96).cgColor
                    menu.borderWidth = 0.5
                    menu.borderColor = NSColor.separatorColor.cgColor
                    screen.addSublayer(menu)
                }
            }
        }
    }

    private func drawScreen(center: CGPoint, size: CGSize, blur: Double, dim: Double, content: (CALayer) -> Void) {
        let screen = CALayer()
        screen.bounds = CGRect(origin: .zero, size: size)
        screen.position = center
        screen.cornerRadius = 10
        screen.cornerCurve = .continuous
        screen.borderWidth = 1
        screen.borderColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        screen.masksToBounds = true

        // Real desktop wallpaper with live Core Image Gaussian blur
        let wall = CALayer()
        wall.frame = screen.bounds
        wall.contentsGravity = .resizeAspectFill
        if let cg = blurredWallpaperCG(radius: blur) {
            wall.contents = cg
        } else {
            wall.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        screen.addSublayer(wall)

        if dim > 0 {
            let dimLayer = CALayer()
            dimLayer.frame = screen.bounds
            dimLayer.backgroundColor = NSColor.black.withAlphaComponent(dim).cgColor
            screen.addSublayer(dimLayer)
        }

        stageLayer.addSublayer(screen)
        content(screen)
    }

    private func addAppGrid(to screen: CALayer, cols: Int, rows: Int, showLabels: Bool, showBadges: Bool) {
        guard !sampleApps.isEmpty else { return }
        let padX: CGFloat = 16
        let padY: CGFloat = 10
        let availW = screen.bounds.width - padX * 2
        let availH = screen.bounds.height - padY * 2
        let cellW = availW / CGFloat(cols)
        let cellH = availH / CGFloat(rows)
        let iconSize: CGFloat = showLabels
            ? max(12, min(cellW * 0.68, cellH - 15))
            : max(14, min(cellW * 0.80, cellH - 4))
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        for r in 0..<rows {
            for c in 0..<cols {
                let idx = (r * cols + c) % sampleApps.count
                let app = sampleApps[idx]
                let x = padX + (CGFloat(c) + 0.5) * cellW
                let y = screen.bounds.height - padY - (CGFloat(r) + 0.5) * cellH + (showLabels ? 4 : 0)

                let iconLayer = CALayer()
                iconLayer.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
                iconLayer.position = CGPoint(x: x, y: y)
                iconLayer.contentsGravity = .resizeAspect
                iconLayer.contentsScale = scale
                iconLayer.minificationFilter = .trilinear
                iconLayer.magnificationFilter = .trilinear
                iconLayer.contents = app.iconCG
                screen.addSublayer(iconLayer)

                if showBadges, let badgeText = app.badge {
                    let bs = max(9, iconSize * 0.42)
                    let badge = CATextLayer()
                    badge.string = badgeText
                    badge.font = NSFont.systemFont(ofSize: max(6, bs * 0.62), weight: .bold)
                    badge.fontSize = max(6, bs * 0.62)
                    badge.alignmentMode = .center
                    badge.foregroundColor = NSColor.white.cgColor
                    badge.backgroundColor = NSColor.systemRed.cgColor
                    badge.cornerRadius = bs / 2
                    badge.contentsScale = scale
                    badge.bounds = CGRect(x: 0, y: 0, width: max(bs, badgeText.count > 1 ? bs * 1.35 : bs), height: bs)
                    badge.position = CGPoint(x: x + iconSize * 0.36, y: y + iconSize * 0.36)
                    screen.addSublayer(badge)
                }

                if showLabels {
                    let label = CATextLayer()
                    label.string = app.name
                    label.font = NSFont.systemFont(ofSize: max(6, min(8.5, iconSize * 0.28)), weight: .medium)
                    label.fontSize = max(6, min(8.5, iconSize * 0.28))
                    label.alignmentMode = .center
                    label.truncationMode = .end
                    label.foregroundColor = NSColor.white.cgColor
                    label.contentsScale = scale
                    label.bounds = CGRect(x: 0, y: 0, width: cellW - 2, height: 11)
                    label.position = CGPoint(x: x, y: y - iconSize * 0.5 - 6)
                    screen.addSublayer(label)
                }
            }
        }
    }

    private func addKeycap(to screen: CALayer, title: String, active: Bool) {
        let cap = CATextLayer()
        cap.string = title
        cap.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        cap.fontSize = 14
        cap.alignmentMode = .center
        cap.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        cap.foregroundColor = (active ? NSColor.white : NSColor.labelColor).cgColor
        cap.backgroundColor = (active ? NSColor.controlAccentColor : NSColor.controlBackgroundColor.withAlphaComponent(0.95)).cgColor
        cap.cornerRadius = 8
        cap.borderWidth = 1
        cap.borderColor = NSColor.white.withAlphaComponent(active ? 0.5 : 0.25).cgColor
        cap.bounds = CGRect(x: 0, y: 0, width: 108, height: 30)
        cap.position = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        screen.addSublayer(cap)
    }

    private func addHotCornerIndicator(to screen: CALayer, corner: HotCornerPosition, triggered: Bool) {
        guard corner != .none else { return }
        let pad: CGFloat = 14
        let target: CGPoint
        switch corner {
        case .topLeft: target = CGPoint(x: pad, y: screen.bounds.height - pad)
        case .topRight: target = CGPoint(x: screen.bounds.width - pad, y: screen.bounds.height - pad)
        case .bottomLeft: target = CGPoint(x: pad, y: pad)
        case .bottomRight: target = CGPoint(x: screen.bounds.width - pad, y: pad)
        case .none: target = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        }
        let ring = CALayer()
        ring.bounds = CGRect(x: 0, y: 0, width: triggered ? 38 : 14, height: triggered ? 38 : 14)
        ring.position = target
        ring.cornerRadius = ring.bounds.width / 2
        ring.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
        ring.borderWidth = 1.5
        ring.borderColor = NSColor.white.cgColor
        screen.addSublayer(ring)
    }

    private func addPinchOverlay(to screen: CALayer, enabled: Bool, pinched: Bool) {
        let spread: CGFloat = pinched ? 18 : 42
        let mid = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        for off in [CGPoint(x: -spread, y: spread * 0.6), CGPoint(x: spread, y: spread * 0.6), CGPoint(x: -spread * 0.85, y: -spread * 0.6), CGPoint(x: spread * 0.85, y: -spread * 0.6)] {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
            dot.position = CGPoint(x: mid.x + off.x, y: mid.y + off.y)
            dot.cornerRadius = 8
            dot.backgroundColor = (enabled ? NSColor.controlAccentColor : NSColor.systemGray).withAlphaComponent(0.9).cgColor
            dot.borderWidth = 2
            dot.borderColor = NSColor.white.cgColor
            screen.addSublayer(dot)
        }
    }
}
