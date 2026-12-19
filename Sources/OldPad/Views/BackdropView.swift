import AppKit
import QuartzCore

final class BackdropView: NSView {
    private let blurView = NSVisualEffectView()
    private let tintView = NSView()
    private let folderDimView = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        // Live behind-window blur — always blurs your actual current desktop, windows & dynamic wallpapers
        blurView.material = .fullScreenUI
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.appearance = NSAppearance(named: .darkAqua)
        blurView.frame = bounds
        blurView.autoresizingMask = [.width, .height]
        addSubview(blurView)

        tintView.wantsLayer = true
        tintView.frame = bounds
        tintView.autoresizingMask = [.width, .height]
        addSubview(tintView)

        folderDimView.wantsLayer = true
        folderDimView.layer?.backgroundColor = NSColor(calibratedWhite: 0.0, alpha: 0.46).cgColor
        folderDimView.layer?.opacity = 0.0
        folderDimView.frame = bounds
        folderDimView.autoresizingMask = [.width, .height]
        addSubview(folderDimView)

        updateBlurRadius(AppSettings.shared.blurRadius)
        updateDimAmount(AppSettings.shared.backdropDim)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        blurView.frame = bounds
        tintView.frame = bounds
        folderDimView.frame = bounds
    }

    override func scrollWheel(with event: NSEvent) {
        // Eat scroll events so macOS doesn't switch Spaces/desktops behind OldPad
    }

    func setActive(_ active: Bool) {
        blurView.isHidden = !active
        blurView.state = active ? .active : .inactive
    }

    func updateBlurRadius(_ radius: Double) {
        let clamped = max(12.0, min(84.0, radius))
        let normalized = (clamped - 12.0) / (84.0 - 12.0)
        // Map slider range [12, 84] to visual frost intensity [0.22, 1.0]
        blurView.alphaValue = CGFloat(0.22 + normalized * 0.78)
    }

    func updateDimAmount(_ dim: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintView.layer?.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: CGFloat(max(0.0, min(0.75, dim)))).cgColor
        CATransaction.commit()
    }

    func setWallpaperImage(_ image: CGImage, animated: Bool = false) {
        // Live behind-window blur is now used directly; keep method for compatibility.
    }

    func setFolderDimmed(_ dimmed: Bool, animated: Bool) {
        guard let folderDimLayer = folderDimView.layer else { return }
        let target: Float = dimmed ? 1.0 : 0.0
        if animated {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = folderDimLayer.presentation()?.opacity ?? folderDimLayer.opacity
            anim.toValue = target
            anim.duration = dimmed ? 0.26 : 0.22
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            folderDimLayer.add(anim, forKey: "dimFade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        folderDimLayer.opacity = target
        CATransaction.commit()
    }
}
