import AppKit

// MARK: - FocusBorder

/// Colored outline around the focused window. A click-through, non-activating
/// panel ordered directly above the target window, so other windows that
/// cover the target also cover its border.
final class FocusBorder {
  static let shared = FocusBorder()

  private let panel: NSPanel
  private let ring = CAShapeLayer()
  private var current: (CGWindowID, CGRect)?

  private init() {
    panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .normal
    // Belong to one Space so a Desktop swipe carries the border away with
    // its window; `moveToActiveSpace` brings it along when shown again.
    panel.collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .transient]
    let view = NSView()
    view.wantsLayer = true
    view.layer?.addSublayer(ring)
    ring.fillColor = nil
    panel.contentView = view
  }

  /// `frame` is the window's frame in AX (top-left origin) coordinates.
  func show(around windowID: CGWindowID, frame: CGRect, config: Config) {
    let width = config.borderWidth
    guard width > 0 else { return hide() }
    let outer = frame.insetBy(dx: -width, dy: -width)
    if let current, current.0 == windowID, current.1 == outer {
      panel.order(.above, relativeTo: Int(windowID))
      return
    }
    current = (windowID, outer)
    let height = NSScreen.screens.first?.frame.height ?? 0
    panel.setFrame(CGRect(x: outer.minX, y: height - outer.maxY, width: outer.width, height: outer.height), display: false)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let bounds = CGRect(origin: .zero, size: outer.size)
    ring.frame = bounds
    ring.lineWidth = width
    ring.strokeColor = config.borderColor.cgColor
    let radius = config.borderRadius + width / 2
    ring.path = CGPath(
      roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2),
      cornerWidth: radius, cornerHeight: radius, transform: nil
    )
    CATransaction.commit()
    panel.order(.above, relativeTo: Int(windowID))
  }

  func hide() {
    guard current != nil else { return }
    current = nil
    panel.orderOut(nil)
  }
}

// MARK: - Color parsing

extension NSColor {
  /// `#RRGGBB` or `#RRGGBBAA`.
  convenience init?(hex: String) {
    var text = hex.trimmingCharacters(in: .whitespaces)
    if text.hasPrefix("#") { text.removeFirst() }
    guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
    let rgba = text.count == 6 ? (value << 8) | 0xFF : value
    self.init(
      srgbRed: CGFloat((rgba >> 24) & 0xFF) / 255,
      green: CGFloat((rgba >> 16) & 0xFF) / 255,
      blue: CGFloat((rgba >> 8) & 0xFF) / 255,
      alpha: CGFloat(rgba & 0xFF) / 255
    )
  }
}
