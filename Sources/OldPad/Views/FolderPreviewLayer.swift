import AppKit
import QuartzCore

final class FolderPreviewLayer: CALayer {
    private let backgroundLayer = CALayer()
    private let borderLayer = CALayer()
    private let highlightLayer = CAGradientLayer()
    private var miniIconLayers: [CALayer] = []
    private var updateGeneration: UInt64 = 0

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

    private func setupLayers() {
        masksToBounds = false

        backgroundLayer.backgroundColor = NSColor(calibratedWhite: 0.92, alpha: 0.24).cgColor
        backgroundLayer.cornerCurve = .continuous
        backgroundLayer.masksToBounds = true
        addSublayer(backgroundLayer)

        highlightLayer.colors = [
            NSColor(calibratedWhite: 1.0, alpha: 0.26).cgColor,
            NSColor(calibratedWhite: 1.0, alpha: 0.04).cgColor
        ]
        highlightLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        highlightLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        backgroundLayer.addSublayer(highlightLayer)

        borderLayer.borderWidth = 1.0
        borderLayer.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.34).cgColor
        borderLayer.cornerCurve = .continuous
        addSublayer(borderLayer)

        // Subtle ambient shadow behind the frosted tile
        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.28
        shadowRadius = 10
        shadowOffset = CGSize(width: 0, height: -5)

        for _ in 0..<9 {
            let mini = CALayer()
            mini.contentsGravity = .resizeAspect
            mini.masksToBounds = false
            backgroundLayer.addSublayer(mini)
            miniIconLayers.append(mini)
        }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let corner = bounds.width * 0.225
        backgroundLayer.frame = bounds
        backgroundLayer.cornerRadius = corner
        highlightLayer.frame = bounds
        borderLayer.frame = bounds
        borderLayer.cornerRadius = corner
        shadowPath = CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil)

        let padding = bounds.width * 0.13
        let spacing = bounds.width * 0.055
        let cellSize = (bounds.width - padding * 2 - spacing * 2) / 3.0

        for idx in 0..<9 {
            let row = idx / 3
            let col = idx % 3
            // Core Animation origin is bottom-left on macOS layers
            let x = padding + CGFloat(col) * (cellSize + spacing)
            let y = bounds.height - padding - cellSize - CGFloat(row) * (cellSize + spacing)
            miniIconLayers[idx].frame = CGRect(x: x, y: y, width: cellSize, height: cellSize)
        }

        CATransaction.commit()
    }

    func releaseIconContents() {
        updateGeneration &+= 1
        for layer in miniIconLayers {
            layer.contents = nil
        }
    }

    func restoreIfNeeded(with apps: [AppItem], iconCache: IconCache) {
        let previewApps = Array(apps.prefix(9))
        let needsRestore = previewApps.indices.contains { miniIconLayers[$0].contents == nil }
        if needsRestore {
            update(with: apps, iconCache: iconCache)
        }
    }

    func update(with apps: [AppItem], iconCache: IconCache) {
        updateGeneration &+= 1
        let expectedGen = updateGeneration
        let previewApps = Array(apps.prefix(9))
        for idx in 0..<9 {
            let layer = miniIconLayers[idx]
            if idx < previewApps.count {
                let app = previewApps[idx]
                layer.isHidden = false
                if let cached = iconCache.cachedIcon(for: app.path, size: 64) {
                    layer.contents = cached
                } else {
                    layer.contents = nil
                    iconCache.loadIconAsync(for: app.path, size: 64) { [weak self, weak layer] img in
                        guard let self, self.updateGeneration == expectedGen else { return }
                        layer?.contents = img
                    }
                }
            } else {
                layer.isHidden = true
                layer.contents = nil
            }
        }
    }
}
