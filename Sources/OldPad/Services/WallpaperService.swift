import AppKit
import CoreImage
import Foundation

final class WallpaperService {
    static let shared = WallpaperService()

    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])
    private let queue = DispatchQueue(label: "com.oldpad.app.wallpaper", qos: .userInitiated)
    private var cachedImages: [String: CGImage] = [:]
    private var requestGeneration: [String: UInt64] = [:]
    private let lock = NSLock()

    func invalidateCache() {
        lock.lock()
        cachedImages.removeAll()
        lock.unlock()
    }

    func blurredWallpaper(for screen: NSScreen, blurRadius: Double, dimAmount: Double, completion: @escaping (CGImage) -> Void) {
        let screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "main"
        let wallpaperURL = NSWorkspace.shared.desktopImageURL(for: screen)
        let pixelSize = CGSize(
            width: Int(screen.frame.width),
            height: Int(screen.frame.height)
        )

        lock.lock()
        let nextGen = (requestGeneration[screenID] ?? 0) &+ 1
        requestGeneration[screenID] = nextGen
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }

            // Drop stale queued renders when newer settings/screen updates arrived
            self.lock.lock()
            let currentGen = self.requestGeneration[screenID]
            self.lock.unlock()
            guard currentGen == nextGen else { return }

            let modDate = wallpaperURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
            let key = "\(screenID)|\(wallpaperURL?.path ?? "fallback")|\(modDate?.timeIntervalSince1970 ?? 0)|\(Int(pixelSize.width))x\(Int(pixelSize.height))|\(Int(blurRadius))|\(Int(dimAmount * 100))"

            self.lock.lock()
            if let existing = self.cachedImages[key] {
                self.lock.unlock()
                DispatchQueue.main.async {
                    completion(existing)
                }
                return
            }
            self.lock.unlock()

            let rendered = self.renderBlurredWallpaper(
                url: wallpaperURL,
                size: pixelSize,
                blurRadius: blurRadius,
                dimAmount: dimAmount
            )

            self.lock.lock()
            if self.cachedImages.count > 6 {
                self.cachedImages.removeAll()
            }
            self.cachedImages[key] = rendered
            let stillLatest = self.requestGeneration[screenID] == nextGen
            self.lock.unlock()

            guard stillLatest else { return }
            DispatchQueue.main.async {
                completion(rendered)
            }
        }
    }

    private func renderBlurredWallpaper(url: URL?, size: CGSize, blurRadius: Double, dimAmount: Double) -> CGImage {
        let width = max(Int(size.width), 800)
        let height = max(Int(size.height), 600)

        // Downscale target for ultra-fast smooth Gaussian blur (upscaling a heavily blurred image looks identical & saves GPU RAM)
        let scale: CGFloat = 0.5
        let renderWidth = max(Int(CGFloat(width) * scale), 400)
        let renderHeight = max(Int(CGFloat(height) * scale), 300)
        let renderRect = CGRect(x: 0, y: 0, width: renderWidth, height: renderHeight)

        var baseImage: CIImage?
        if let url, let loaded = loadSourceImage(from: url) {
            baseImage = aspectFill(image: loaded, to: renderRect.size)
        }

        if baseImage == nil {
            baseImage = makeFallbackGradient(rect: renderRect)
        }

        var working = baseImage!.clampedToExtent()

        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(working, forKey: kCIInputImageKey)
            blur.setValue(max(4.0, blurRadius * Double(scale)), forKey: kCIInputRadiusKey)
            if let out = blur.outputImage {
                working = out.cropped(to: renderRect)
            }
        }

        if let colorControls = CIFilter(name: "CIColorControls") {
            colorControls.setValue(working, forKey: kCIInputImageKey)
            colorControls.setValue(1.16, forKey: kCIInputSaturationKey)
            colorControls.setValue(-0.04 - (dimAmount * 0.14), forKey: kCIInputBrightnessKey)
            colorControls.setValue(1.03, forKey: kCIInputContrastKey)
            if let out = colorControls.outputImage {
                working = out
            }
        }

        if let vignette = CIFilter(name: "CIVignette") {
            vignette.setValue(working, forKey: kCIInputImageKey)
            vignette.setValue(0.32 + (dimAmount * 0.4), forKey: kCIInputIntensityKey)
            vignette.setValue(1.65, forKey: kCIInputRadiusKey)
            if let out = vignette.outputImage {
                working = out
            }
        }

        // Apply subtle dark scrim for crisp white icon label readability
        let scrimAlpha = max(0.0, min(0.75, dimAmount))
        let scrimColor = CIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: scrimAlpha)
        let scrim = CIImage(color: scrimColor).cropped(to: renderRect)
        working = scrim.composited(over: working).cropped(to: renderRect)

        if let cgImage = ciContext.createCGImage(working, from: renderRect) {
            return cgImage
        }

        // Ultra-safe solid fallback
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: max(width / 8, 1),
            height: max(height / 8, 1),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.1, green: 0.12, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx.makeImage()!
    }

    private func loadSourceImage(from url: URL) -> CIImage? {
        if let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
            return ci
        }
        if let nsImage = NSImage(contentsOf: url) {
            var rect = NSRect(origin: .zero, size: nsImage.size)
            if let cg = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                return CIImage(cgImage: cg)
            }
        }
        return nil
    }

    private func aspectFill(image: CIImage, to targetSize: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0 && extent.height > 0 else { return image }

        let scaleX = targetSize.width / extent.width
        let scaleY = targetSize.height / extent.height
        let scale = max(scaleX, scaleY)

        let scaled = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))

        let offsetX = (scaled.extent.width - targetSize.width) / 2.0
        let offsetY = (scaled.extent.height - targetSize.height) / 2.0
        let cropRect = CGRect(x: offsetX, y: offsetY, width: targetSize.width, height: targetSize.height)
        return scaled.cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -offsetX, y: -offsetY))
    }

    private func makeFallbackGradient(rect: CGRect) -> CIImage {
        let gradient = CIFilter(name: "CILinearGradient")!
        gradient.setValue(CIVector(x: 0, y: rect.height), forKey: "inputPoint0")
        gradient.setValue(CIColor(red: 0.14, green: 0.22, blue: 0.42, alpha: 1.0), forKey: "inputColor0")
        gradient.setValue(CIVector(x: rect.width, y: 0), forKey: "inputPoint1")
        gradient.setValue(CIColor(red: 0.09, green: 0.11, blue: 0.20, alpha: 1.0), forKey: "inputColor1")
        return gradient.outputImage!.cropped(to: rect)
    }
}
