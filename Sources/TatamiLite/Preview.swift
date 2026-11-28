import AppKit

// MARK: - DropPreview

/// Translucent frame showing where a dragged window will land. Blue means a
/// swap with the tile underneath; green means a move into another layout.
/// Never takes focus or mouse input, so the drag stays with the real window.
final class DropPreview {
  static let shared = DropPreview()

  enum Kind { case swap, move }

  private let panel: NSPanel
  private let box = CALayer()
  private var shown: (CGRect, Kind)?

  private init() {
    panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .transient, .fullScreenAuxiliary]
    let view = NSView()
    view.wantsLayer = true
    view.layer?.addSublayer(box)
    box.cornerRadius = 8
    box.borderWidth = 2
    panel.contentView = view
  }

  /// `frame` is in AX (top-left origin) coordinates.
  func show(_ frame: CGRect, kind: Kind) {
    if let shown, shown.0 == frame, shown.1 == kind { return }
    shown = (frame, kind)
    let tint: NSColor = kind == .swap ? .systemBlue : .systemGreen
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    box.backgroundColor = tint.withAlphaComponent(0.22).cgColor
    box.borderColor = tint.withAlphaComponent(0.7).cgColor
    box.frame = CGRect(origin: .zero, size: frame.size).insetBy(dx: 2, dy: 2)
    CATransaction.commit()
    let height = NSScreen.screens.first?.frame.height ?? 0
    panel.setFrame(CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height), display: true)
    panel.orderFrontRegardless()
  }

  func hide() {
    guard shown != nil else { return }
    shown = nil
    panel.orderOut(nil)
  }
}
