import AppKit
import QuartzCore

/// Renders the exact native macOS Clock icon layers (`ClockFace`, `HourHand`, `MinuteHand`)
/// directly from `Clock.app/Contents/PlugIns/ClockDockTile.docktileplugin`'s `Assets.car`,
/// matching the system Dark/Light appearance automatically.
final class LiveClockIconLayer: CALayer {
    private static let pluginPath = "/System/Applications/Clock.app/Contents/PlugIns/ClockDockTile.docktileplugin"
    private static let pluginBundle = Bundle(path: pluginPath)

    private let dialContainer = CALayer()
    private let dialImageLayer = CALayer()
    private let dialBorderLayer = CALayer()
    private let hourHandLayer = CALayer()
    private let minuteHandLayer = CALayer()
    private var timer: Timer?
    private var lastIsDark: Bool?

    static var hasNativeDial: Bool {
        pluginBundle?.image(forResource: "ClockFace") != nil
    }

    private static var isSystemDark: Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
        return (global["AppleInterfaceStyle"] as? String) == "Dark"
    }

    override init() {
        super.init()
        setupLayers()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopTicking()
    }

    private func setupLayers() {
        masksToBounds = false

        // Subtle icon drop shadow matching native macOS icons
        dialContainer.masksToBounds = true
        dialContainer.cornerCurve = .continuous
        addSublayer(dialContainer)

        dialImageLayer.contentsGravity = .resizeAspectFill
        dialContainer.addSublayer(dialImageLayer)

        dialBorderLayer.cornerCurve = .continuous
        dialBorderLayer.borderWidth = 0.75
        dialContainer.addSublayer(dialBorderLayer)

        // Real Apple HourHand & MinuteHand centered at (0.5, 0.5)
        hourHandLayer.contentsGravity = .resizeAspect
        hourHandLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        dialContainer.addSublayer(hourHandLayer)

        minuteHandLayer.contentsGravity = .resizeAspect
        minuteHandLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        dialContainer.addSublayer(minuteHandLayer)

        reloadAppearanceAssetsIfNeeded()
    }

    private static var cachedAssets: [Bool: (face: CGImage?, hour: CGImage?, minute: CGImage?)] = [:]

    func reloadAppearanceAssetsIfNeeded(force: Bool = false) {
        let isDark = Self.isSystemDark
        guard force || lastIsDark != isDark else { return }
        lastIsDark = isDark

        let assets: (face: CGImage?, hour: CGImage?, minute: CGImage?)
        if !force, let cached = Self.cachedAssets[isDark] {
            assets = cached
        } else {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
            let tint: NSColor = isDark ? NSColor(calibratedWhite: 0.96, alpha: 1.0) : NSColor(calibratedWhite: 0.08, alpha: 1.0)
            let loaded = (
                face: Self.loadCGImage(named: "ClockFace", appearance: appearance, tint: nil),
                hour: Self.loadCGImage(named: "HourHand", appearance: appearance, tint: tint),
                minute: Self.loadCGImage(named: "MinuteHand", appearance: appearance, tint: tint)
            )
            Self.cachedAssets[isDark] = loaded
            assets = loaded
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let faceImg = assets.face {
            dialImageLayer.contents = faceImg
        }
        if let hourImg = assets.hour {
            hourHandLayer.contents = hourImg
        }
        if let minImg = assets.minute {
            minuteHandLayer.contents = minImg
        }

        dialBorderLayer.borderColor = (isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
            : NSColor(calibratedWhite: 0.0, alpha: 0.10)).cgColor

        CATransaction.commit()
    }

    private static func loadCGImage(named name: String, appearance: NSAppearance, tint: NSColor?) -> CGImage? {
        guard let nsImage = pluginBundle?.image(forResource: name) else { return nil }
        var result: CGImage?
        appearance.performAsCurrentDrawingAppearance {
            var rect = NSRect(x: 0, y: 0, width: 256, height: 256)
            guard let baseCG = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }

            let size = 256
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                result = baseCG
                return
            }

            let drawRect = CGRect(x: 0, y: 0, width: size, height: size)
            ctx.interpolationQuality = .high
            if let tint {
                ctx.clip(to: drawRect, mask: baseCG)
                ctx.setFillColor(tint.cgColor)
                ctx.fill(drawRect)
            } else {
                ctx.draw(baseCG, in: drawRect)
            }
            result = ctx.makeImage() ?? baseCG
        }
        return result
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Match the standard macOS icon squircle inset (~9.6% margin inside the .icns canvas)
        let inset = bounds.width * 0.096
        let dialSize = bounds.width - inset * 2
        let corner = dialSize * 0.225
        let dialRect = CGRect(x: inset, y: inset, width: dialSize, height: dialSize)

        dialContainer.frame = dialRect
        dialContainer.cornerRadius = corner
        dialImageLayer.frame = dialContainer.bounds
        dialBorderLayer.frame = dialContainer.bounds
        dialBorderLayer.cornerRadius = corner

        hourHandLayer.bounds = dialContainer.bounds
        hourHandLayer.position = CGPoint(x: dialSize / 2.0, y: dialSize / 2.0)

        minuteHandLayer.bounds = dialContainer.bounds
        minuteHandLayer.position = CGPoint(x: dialSize / 2.0, y: dialSize / 2.0)

        CATransaction.commit()
        updateHands()
    }

    func startTicking() {
        reloadAppearanceAssetsIfNeeded()
        updateHands()
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateHands()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    func updateHands() {
        let comps = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        let hour = CGFloat(comps.hour ?? 0).truncatingRemainder(dividingBy: 12)
        let minute = CGFloat(comps.minute ?? 0)
        let second = CGFloat(comps.second ?? 0)

        // Core Animation non-flipped coordinates: positive Z rotation is counter-clockwise
        let hourAngle = -((hour + minute / 60.0) * (.pi / 6.0))
        let minuteAngle = -((minute + second / 60.0) * (.pi / 30.0))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hourHandLayer.transform = CATransform3DMakeRotation(hourAngle, 0, 0, 1)
        minuteHandLayer.transform = CATransform3DMakeRotation(minuteAngle, 0, 0, 1)
        CATransaction.commit()
    }
}
