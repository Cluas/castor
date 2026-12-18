#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_PNG="${1:-$ROOT_DIR/assets/castor-icon-1024.png}"
SQUIRCLE_PNG="$ROOT_DIR/assets/castor-icon-squircle.png"
ICNS_OUT="$ROOT_DIR/assets/AppIcon.icns"

if [[ ! -f "$SRC_PNG" ]]; then
  echo "Error: source PNG not found at $SRC_PNG" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Render Apple HIG macOS squircle (824x824 inside 1024x1024 transparent canvas with subtle drop shadow)
swift - "$SRC_PNG" "$SQUIRCLE_PNG" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else { exit(2) }
let inputURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])

guard let srcImage = NSImage(contentsOf: inputURL),
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 1024,
        pixelsHigh: 1024,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ) else {
    fputs("Failed to load image or allocate bitmap\n", stderr)
    exit(1)
}

rep.size = NSSize(width: 1024, height: 1024)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: 1024, height: 1024))

let iconSize: CGFloat = 824
let origin = (1024.0 - iconSize) / 2.0
let iconRect = CGRect(x: origin, y: origin, width: iconSize, height: iconSize)
let radius = iconSize * 0.2237
let squirclePath = CGPath(roundedRect: iconRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Soft macOS dock shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))
ctx.addPath(squirclePath)
ctx.setFillColor(CGColor(red: 0.04, green: 0.06, blue: 0.14, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Clip and draw source artwork
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()
srcImage.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)

// Subtle top inner glass rim highlight
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.18))
ctx.setLineWidth(3.0)
ctx.addPath(CGPath(roundedRect: iconRect.insetBy(dx: 1.5, dy: 1.5), cornerWidth: radius - 1.5, cornerHeight: radius - 1.5, transform: nil))
ctx.strokePath()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode squircle PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outputURL, options: .atomic)
SWIFT

ICONSET_DIR="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

for pair in \
  "16 icon_16x16.png" \
  "32 icon_16x16@2x.png" \
  "32 icon_32x32.png" \
  "64 icon_32x32@2x.png" \
  "128 icon_128x128.png" \
  "256 icon_128x128@2x.png" \
  "256 icon_256x256.png" \
  "512 icon_256x256@2x.png" \
  "512 icon_512x512.png" \
  "1024 icon_512x512@2x.png"
do
  size="${pair%% *}"
  name="${pair#* }"
  sips -z "$size" "$size" "$SQUIRCLE_PNG" --out "$ICONSET_DIR/$name" >/dev/null
done

iconutil -c icns "$ICONSET_DIR" -o "$ICNS_OUT"
echo "Generated $SQUIRCLE_PNG and $ICNS_OUT"
