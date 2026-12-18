import AppKit
import Foundation

final class IconCache {
    static let shared = IconCache()

    private let cache = NSCache<NSString, CGImage>()
    private let queue = DispatchQueue(label: "com.oldpad.app.iconcache", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()
    private var inFlight: [NSString: [(CGImage?) -> Void]] = [:]
    private var cachedKeysByPath: [String: Set<NSString>] = [:]

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 12 * 1024 * 1024 // 12 MB cap
    }

    func cachedIcon(for path: String, size: CGFloat = 160) -> CGImage? {
        let key = cacheKey(path: path, size: size)
        return cache.object(forKey: key)
    }

    func icon(for path: String, size: CGFloat = 160) -> CGImage? {
        let key = cacheKey(path: path, size: size)
        if let existing = cache.object(forKey: key) {
            return existing
        }
        let image = renderIcon(at: path, pixelSize: size)
        if let image {
            store(image, forKey: key, path: path)
        }
        return image
    }

    func loadIconAsync(for path: String, size: CGFloat = 160, completion: @escaping @MainActor (CGImage?) -> Void) {
        let key = cacheKey(path: path, size: size)
        if let existing = cache.object(forKey: key) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { completion(existing) }
            } else {
                DispatchQueue.main.async { completion(existing) }
            }
            return
        }

        let callback: (CGImage?) -> Void = { img in
            DispatchQueue.main.async {
                completion(img)
            }
        }

        lock.lock()
        if inFlight[key] != nil {
            inFlight[key]?.append(callback)
            lock.unlock()
            return
        }
        inFlight[key] = [callback]
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            let rendered: CGImage? = autoreleasepool {
                self.renderIcon(at: path, pixelSize: size)
            }
            if let rendered {
                self.store(rendered, forKey: key, path: path)
            }

            self.lock.lock()
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()

            for cb in callbacks {
                cb(rendered)
            }
        }
    }

    func prewarm(apps: [AppItem], size: CGFloat = 160) {
        let paths = apps.map(\.path)
        queue.async { [weak self] in
            guard let self else { return }
            for path in paths {
                let key = self.cacheKey(path: path, size: size)
                if self.cache.object(forKey: key) != nil { continue }

                self.lock.lock()
                let alreadyLoading = self.inFlight[key] != nil
                self.lock.unlock()
                if alreadyLoading { continue }

                autoreleasepool {
                    if let img = self.renderIcon(at: path, pixelSize: size) {
                        self.store(img, forKey: key, path: path)
                    }
                }
            }
        }
    }

    func invalidate(path: String) {
        lock.lock()
        let keys = cachedKeysByPath.removeValue(forKey: path) ?? []
        lock.unlock()

        for key in keys {
            cache.removeObject(forKey: key)
        }
        cache.removeObject(forKey: cacheKey(path: path, size: 160))
        cache.removeObject(forKey: cacheKey(path: path, size: 256))
        cache.removeObject(forKey: cacheKey(path: path, size: 128))
    }

    func clearAll() {
        lock.lock()
        cachedKeysByPath.removeAll()
        lock.unlock()
        cache.removeAllObjects()
    }

    private func store(_ image: CGImage, forKey key: NSString, path: String) {
        let cost = max(1, image.bytesPerRow * image.height)
        cache.setObject(image, forKey: key, cost: cost)
        lock.lock()
        cachedKeysByPath[path, default: []].insert(key)
        lock.unlock()
    }

    private static func systemIconThemeKey() -> String {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
        let iconTheme = (global["AppleIconAppearanceTheme"] as? String) ?? "default"
        let style = (global["AppleInterfaceStyle"] as? String) ?? "Light"
        let tint = (global["NSGlassTintAmount"] as? NSNumber)?.stringValue ?? ""
        return "\(iconTheme)|\(style)|\(tint)"
    }

    private func cacheKey(path: String, size: CGFloat) -> NSString {
        "\(path)#\(Int(size))#\(Self.systemIconThemeKey())" as NSString
    }

    private func renderIcon(at path: String, pixelSize: CGFloat) -> CGImage? {
        let nsImage = NSWorkspace.shared.icon(forFile: path)
        var targetRect = NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        guard let sourceCG = nsImage.cgImage(forProposedRect: &targetRect, context: nil, hints: nil) else {
            return nil
        }

        // Downsample oversized 512/1024px .icns representations to cap memory usage (thread-safe CGContext)
        let maxDim = Int(pixelSize)
        if sourceCG.width <= maxDim && sourceCG.height <= maxDim {
            return sourceCG
        }

        let aspect = min(CGFloat(maxDim) / CGFloat(sourceCG.width), CGFloat(maxDim) / CGFloat(sourceCG.height))
        let outW = max(1, Int(round(CGFloat(sourceCG.width) * aspect)))
        let outH = max(1, Int(round(CGFloat(sourceCG.height) * aspect)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return sourceCG
        }
        ctx.interpolationQuality = .high
        ctx.draw(sourceCG, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ctx.makeImage() ?? sourceCG
    }
}
