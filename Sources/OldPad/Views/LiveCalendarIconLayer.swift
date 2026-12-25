import AppKit
import QuartzCore

/// Renders a crisp, dynamic macOS Calendar icon displaying the current weekday and day of the month,
/// matching the standard macOS icon squircle geometry and Dark/Light appearance automatically.
final class LiveCalendarIconLayer: CALayer {
    private let cardLayer = CALayer()
    private let headerLayer = CALayer()
    private let borderLayer = CALayer()
    private let weekdayLayer = CATextLayer()
    private let dayLayer = CATextLayer()

    private var lastIsDark: Bool?
    private var lastRenderedDayKey: String?
    private var midnightTimer: Timer?
    private var dayChangeObserver: NSObjectProtocol?

    private static var isSystemDark: Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
        return (global["AppleInterfaceStyle"] as? String) == "Dark"
    }

    override init() {
        super.init()
        setupLayers()
        observeDayChanges()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        midnightTimer?.invalidate()
        if let dayChangeObserver {
            NotificationCenter.default.removeObserver(dayChangeObserver)
        }
    }

    private func setupLayers() {
        masksToBounds = false

        cardLayer.masksToBounds = true
        cardLayer.cornerCurve = .continuous
        addSublayer(cardLayer)

        cardLayer.addSublayer(headerLayer)

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        weekdayLayer.alignmentMode = .center
        weekdayLayer.foregroundColor = NSColor.white.cgColor
        weekdayLayer.contentsScale = scale
        weekdayLayer.truncationMode = .none
        cardLayer.addSublayer(weekdayLayer)

        dayLayer.alignmentMode = .center
        dayLayer.contentsScale = scale
        dayLayer.truncationMode = .none
        cardLayer.addSublayer(dayLayer)

        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 0.75
        cardLayer.addSublayer(borderLayer)

        reloadAppearanceAndDate(force: true)
    }

    private func observeDayChanges() {
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadAppearanceAndDate(force: true)
            self?.scheduleNextMidnightRefresh()
        }
        scheduleNextMidnightRefresh()
    }

    private func scheduleNextMidnightRefresh() {
        midnightTimer?.invalidate()
        let cal = Calendar.current
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else { return }
        let startOfTomorrow = cal.startOfDay(for: tomorrow).addingTimeInterval(1.0)
        let interval = max(5.0, startOfTomorrow.timeIntervalSinceNow)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            self?.reloadAppearanceAndDate(force: true)
            self?.scheduleNextMidnightRefresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        midnightTimer = timer
    }

    func updateContentsScale(_ scale: CGFloat) {
        weekdayLayer.contentsScale = scale
        dayLayer.contentsScale = scale
    }

    func reloadAppearanceAndDate(force: Bool = false) {
        let now = Date()
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .weekday], from: now)
        let dayKey = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
        let isDark = Self.isSystemDark

        guard force || lastIsDark != isDark || lastRenderedDayKey != dayKey else { return }
        lastIsDark = isDark
        lastRenderedDayKey = dayKey

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale.current
        weekdayFormatter.dateFormat = "EEE"
        let weekdayText = weekdayFormatter.string(from: now).uppercased()
        let dayText = "\(comps.day ?? 1)"

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if isDark {
            cardLayer.backgroundColor = NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.15, alpha: 1.0).cgColor
            headerLayer.backgroundColor = NSColor(calibratedRed: 0.90, green: 0.25, blue: 0.22, alpha: 1.0).cgColor
            weekdayLayer.foregroundColor = NSColor.white.cgColor
            dayLayer.foregroundColor = NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor
            borderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        } else {
            cardLayer.backgroundColor = NSColor(calibratedWhite: 0.985, alpha: 1.0).cgColor
            headerLayer.backgroundColor = NSColor(calibratedRed: 0.96, green: 0.26, blue: 0.23, alpha: 1.0).cgColor
            weekdayLayer.foregroundColor = NSColor.white.cgColor
            dayLayer.foregroundColor = NSColor(calibratedWhite: 0.10, alpha: 1.0).cgColor
            borderLayer.borderColor = NSColor(calibratedWhite: 0.0, alpha: 0.10).cgColor
        }

        weekdayLayer.string = weekdayText
        dayLayer.string = dayText

        CATransaction.commit()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        guard bounds.width > 0, bounds.height > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let inset = bounds.width * 0.096
        let size = bounds.width - inset * 2
        let corner = size * 0.225
        let cardRect = CGRect(x: inset, y: inset, width: size, height: size)

        cardLayer.frame = cardRect
        cardLayer.cornerRadius = corner
        borderLayer.frame = cardLayer.bounds
        borderLayer.cornerRadius = corner

        let headerH = round(size * 0.29)
        headerLayer.frame = CGRect(x: 0, y: size - headerH, width: size, height: headerH)

        let weekdayFontSize = max(8.0, round(size * 0.155))
        weekdayLayer.font = NSFont.systemFont(ofSize: weekdayFontSize, weight: .bold)
        weekdayLayer.fontSize = weekdayFontSize
        let weekdayH = weekdayFontSize * 1.25
        weekdayLayer.frame = CGRect(
            x: 0,
            y: size - headerH + (headerH - weekdayH) / 2.0 - 0.5,
            width: size,
            height: weekdayH
        )

        let dayFontSize = max(16.0, round(size * 0.50))
        dayLayer.font = NSFont.systemFont(ofSize: dayFontSize, weight: .light)
        dayLayer.fontSize = dayFontSize
        let bodyH = size - headerH
        let dayH = dayFontSize * 1.18
        dayLayer.frame = CGRect(
            x: 0,
            y: (bodyH - dayH) / 2.0 + 1.0,
            width: size,
            height: dayH
        )

        CATransaction.commit()
        reloadAppearanceAndDate()
    }
}
