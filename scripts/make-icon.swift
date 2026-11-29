// Renders the app icon: a rounded tile with a BSP layout of window tiles.
//
//   swift scripts/make-icon.swift Resources/AppIcon.icns
//
// Draws every size of an .iconset with AppKit, then packs it with iconutil.

import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.icns"

func render(_ pixels: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
  )!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(pixels) / 1024 // design on a 1024 grid

  // macOS icon grid: an 824 pt body centred in 1024, corner radius ~185.
  let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
  let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)

  // Soft drop shadow under the body.
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
  shadow.shadowBlurRadius = 24 * s
  shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
  shadow.set()
  NSColor(srgbRed: 0.10, green: 0.16, blue: 0.32, alpha: 1).setFill()
  shape.fill()
  NSGraphicsContext.restoreGraphicsState()

  // Indigo-to-blue gradient body.
  NSGradient(
    starting: NSColor(srgbRed: 0.16, green: 0.22, blue: 0.52, alpha: 1),
    ending: NSColor(srgbRed: 0.27, green: 0.56, blue: 0.98, alpha: 1)
  )!.draw(in: shape, angle: 60)

  // BSP tiles: one tall tile on the left, the right column split top/bottom.
  let inset: CGFloat = 150 * s
  let gap: CGFloat = 26 * s
  let area = body.insetBy(dx: inset, dy: inset)
  let leftW = (area.width - gap) * 0.55
  let rightX = area.minX + leftW + gap
  let rightW = area.maxX - rightX
  let topH = (area.height - gap) * 0.5
  let bottomH = area.height - gap - topH
  let tiles: [(NSRect, CGFloat)] = [
    (NSRect(x: area.minX, y: area.minY, width: leftW, height: area.height), 0.96),
    (NSRect(x: rightX, y: area.maxY - topH, width: rightW, height: topH), 0.80),
    (NSRect(x: rightX, y: area.minY, width: rightW, height: bottomH), 0.62),
  ]
  for (rect, alpha) in tiles {
    NSColor.white.withAlphaComponent(alpha).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 32 * s, yRadius: 32 * s).fill()
  }

  // Focus ring around the main tile, echoing the focus border.
  let ring = NSBezierPath(
    roundedRect: tiles[0].0.insetBy(dx: -12 * s, dy: -12 * s), xRadius: 42 * s, yRadius: 42 * s
  )
  ring.lineWidth = 9 * s
  NSColor(srgbRed: 0.55, green: 0.95, blue: 0.75, alpha: 1).setStroke()
  ring.stroke()

  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon-\(getpid()).iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  try render(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
  try render(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

let out = URL(fileURLWithPath: output)
try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try task.run()
task.waitUntilExit()
try? fm.removeItem(at: iconset)
guard task.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote \(out.path)")
