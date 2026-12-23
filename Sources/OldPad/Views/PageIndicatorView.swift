import AppKit
import QuartzCore

final class PageIndicatorView: NSView {
    private var dotLayers: [CALayer] = []
    private(set) var pageCount: Int = 1
    private(set) var currentPage: Int = 0

    var onSelectPage: ((Int) -> Void)?

    private let dotDiameter: CGFloat = 7.5
    private let dotSpacing: CGFloat = 12.0

    override func isAccessibilityElement() -> Bool { pageCount > 1 }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Pages" }
    override func accessibilityValue() -> Any? { "Page \(currentPage + 1) of \(pageCount)" }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(pageCount: Int, currentPage: Int) {
        let clampedCount = max(pageCount, 1)
        let clampedPage = max(0, min(currentPage, clampedCount - 1))

        if clampedCount != self.pageCount {
            dotLayers.forEach { $0.removeFromSuperlayer() }
            dotLayers.removeAll()
            self.pageCount = clampedCount

            for _ in 0..<clampedCount {
                let dot = CALayer()
                dot.cornerRadius = dotDiameter / 2.0
                dot.backgroundColor = NSColor.white.cgColor
                dot.opacity = 0.34
                layer?.addSublayer(dot)
                dotLayers.append(dot)
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }

        self.currentPage = clampedPage
        isHidden = clampedCount <= 1

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (idx, dot) in dotLayers.enumerated() {
            let active = idx == clampedPage
            dot.opacity = active ? 0.96 : 0.34
            dot.transform = active ? CATransform3DMakeScale(1.12, 1.12, 1.0) : CATransform3DIdentity
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard !dotLayers.isEmpty else { return }

        let totalWidth = CGFloat(dotLayers.count) * dotDiameter + CGFloat(max(dotLayers.count - 1, 0)) * dotSpacing
        let startX = (bounds.width - totalWidth) / 2.0
        let y = (bounds.height - dotDiameter) / 2.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (idx, dot) in dotLayers.enumerated() {
            let x = startX + CGFloat(idx) * (dotDiameter + dotSpacing)
            dot.frame = CGRect(x: x, y: y, width: dotDiameter, height: dotDiameter)
        }
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        selectPage(for: event)
    }

    override func mouseDragged(with event: NSEvent) {
        selectPage(for: event)
    }

    private func selectPage(for event: NSEvent) {
        guard !dotLayers.isEmpty else { return }
        let loc = convert(event.locationInWindow, from: nil)
        var bestIdx = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (idx, dot) in dotLayers.enumerated() {
            let center = CGPoint(x: dot.frame.midX, y: dot.frame.midY)
            let dist = abs(loc.x - center.x)
            if dist < bestDistance {
                bestDistance = dist
                bestIdx = idx
            }
        }
        if bestIdx != currentPage {
            onSelectPage?(bestIdx)
        }
    }
}
