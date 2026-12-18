import AppKit
import Foundation

final class HotCornerMonitor {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var dwellTimer: Timer?
    private var hasFiredForCurrentEntry = false
    private var corner: HotCornerPosition = .none
    var onTrigger: (() -> Void)?

    func configure(corner: HotCornerPosition) {
        self.corner = corner
        stopMonitoring()

        guard corner != .none else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            self?.handleMouseMoved()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.handleMouseMoved()
            return event
        }
    }

    private func stopMonitoring() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        dwellTimer?.invalidate()
        dwellTimer = nil
        hasFiredForCurrentEntry = false
    }

    private func handleMouseMoved() {
        guard corner != .none else { return }
        let loc = NSEvent.mouseLocation
        let inCorner = NSScreen.screens.contains { screen in
            let f = screen.frame
            let pad: CGFloat = 6
            let cornerRect: NSRect
            switch corner {
            case .none:
                return false
            case .topLeft:
                cornerRect = NSRect(x: f.minX, y: f.maxY - pad, width: pad, height: pad)
            case .topRight:
                cornerRect = NSRect(x: f.maxX - pad, y: f.maxY - pad, width: pad, height: pad)
            case .bottomLeft:
                cornerRect = NSRect(x: f.minX, y: f.minY, width: pad, height: pad)
            case .bottomRight:
                cornerRect = NSRect(x: f.maxX - pad, y: f.minY, width: pad, height: pad)
            }
            return cornerRect.contains(loc)
        }

        if inCorner {
            if !hasFiredForCurrentEntry && dwellTimer == nil {
                dwellTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    self.dwellTimer = nil
                    self.hasFiredForCurrentEntry = true
                    self.onTrigger?()
                }
            }
        } else {
            dwellTimer?.invalidate()
            dwellTimer = nil
            hasFiredForCurrentEntry = false
        }
    }

    deinit {
        stopMonitoring()
    }
}
