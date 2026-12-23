#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_JPG="${1:-}"
if [ -z "$SRC_JPG" ] || [ ! -f "$SRC_JPG" ]; then
    echo "Usage: $0 <path-to-icon-image>"
    exit 1
fi
OUT_PNG="$ROOT_DIR/Resources/AppIcon.png"
OUT_ICNS="$ROOT_DIR/Resources/AppIcon.icns"

echo "Removing white background and centering to macOS Dock proportions..."
SRC_JPG="$SRC_JPG" OUT_PNG="$OUT_PNG" swift -e '
import AppKit
import CoreGraphics

let srcURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRC_JPG"]!)
let outPNG = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OUT_PNG"]!)

guard let img = NSImage(contentsOf: srcURL),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Failed to load source image")
}

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bpp = 4
let bpr = size * bpp
var pixels = [UInt8](repeating: 0, count: size * bpr)

guard let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: bpr, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Failed to create context")
}
ctx.interpolationQuality = .high
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

func isNearWhite(_ x: Int, _ y: Int) -> Bool {
    let i = y * bpr + x * bpp
    return Int(pixels[i]) > 240 && Int(pixels[i+1]) > 240 && Int(pixels[i+2]) > 240
}

var visited = [Bool](repeating: false, count: size * size)
var queue: [(Int, Int)] = []
for x in 0..<size {
    if isNearWhite(x, 0) { queue.append((x, 0)); visited[x] = true }
    if isNearWhite(x, size - 1) { queue.append((x, size - 1)); visited[(size - 1) * size + x] = true }
}
for y in 0..<size {
    if isNearWhite(0, y) && !visited[y * size] { queue.append((0, y)); visited[y * size] = true }
    if isNearWhite(size - 1, y) && !visited[y * size + size - 1] { queue.append((size - 1, y)); visited[y * size + size - 1] = true }
}

var head = 0
var minX = size, maxX = 0, minY = size, maxY = 0
let dirs = [(1,0), (-1,0), (0,1), (0,-1)]
while head < queue.count {
    let (x, y) = queue[head]; head += 1
    let i = y * bpr + x * bpp
    pixels[i] = 0; pixels[i+1] = 0; pixels[i+2] = 0; pixels[i+3] = 0
    for (dx, dy) in dirs {
        let nx = x + dx, ny = y + dy
        if nx >= 0 && nx < size && ny >= 0 && ny < size {
            let idx = ny * size + nx
            if !visited[idx] && isNearWhite(nx, ny) { visited[idx] = true; queue.append((nx, ny)) }
        }
    }
}
for y in 0..<size {
    for x in 0..<size {
        if pixels[y * bpr + x * bpp + 3] > 20 {
            if x < minX { minX = x }; if x > maxX { maxX = x }
            if y < minY { minY = y }; if y > maxY { maxY = y }
        }
    }
}

guard let trimmedSrc = ctx.makeImage()?.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) else {
    fatalError("Crop failed")
}
guard let finalCtx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Final ctx failed")
}
finalCtx.interpolationQuality = .high
let iconDrawSize: CGFloat = 840
let offset = (CGFloat(size) - iconDrawSize) / 2.0
finalCtx.draw(trimmedSrc, in: CGRect(x: offset, y: offset, width: iconDrawSize, height: iconDrawSize))

guard let finalCG = finalCtx.makeImage(),
      let data = NSBitmapImageRep(cgImage: finalCG).representation(using: .png, properties: [:]) else {
    fatalError("Encode failed")
}
try data.write(to: outPNG)
print("Saved transparent PNG: \(outPNG.path)")
'

echo "Building AppIcon.icns..."
ICONSET="/tmp/OldPad.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
sips -z 16 16     "$OUT_PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32     "$OUT_PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$OUT_PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64     "$OUT_PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$OUT_PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256   "$OUT_PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$OUT_PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512   "$OUT_PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$OUT_PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
sips -z 1024 1024 "$OUT_PNG" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
iconutil -c icns "$ICONSET" -o "$OUT_ICNS"
rm -rf "$ICONSET"

echo "Rebuilding and launching OldPad.app..."
pkill -x OldPad || true
"$ROOT_DIR/Scripts/build_app.sh"
open "$ROOT_DIR/build/OldPad.app"
echo "Done! New icon installed in $ROOT_DIR/build/OldPad.app"
