import AppKit
import ApplicationServices

// MARK: - Accessibility

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

enum AX {
  static func windowID(_ element: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
  }

  static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
  }

  /// nil when the app did not answer (busy, launching), which is not the
  /// same as answering that it has no windows.
  static func windows(pid: pid_t) -> [AXUIElement]? {
    let app = AXUIElementCreateApplication(pid)
    // A hung app must not stall the daemon for long.
    AXUIElementSetMessagingTimeout(app, 0.5)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return nil }
    return (value as? [AXUIElement]) ?? []
  }

  /// Standard, non-minimized, resizable windows are tiled; everything else
  /// (dialogs, panels, palettes, fixed-size windows) floats.
  static func isTileable(_ window: AXUIElement) -> Bool {
    guard (attribute(window, kAXSubroleAttribute) as String?) == (kAXStandardWindowSubrole as String) else { return false }
    if (attribute(window, kAXMinimizedAttribute) as Bool?) == true { return false }
    // Open/Save panels and other dialogs report a standard subrole and are
    // resizable, but are modal or cannot be minimized. Tiling one squeezes
    // it below its minimum size, so it spills out of its tile.
    if (attribute(window, kAXModalAttribute) as Bool?) == true { return false }
    guard
      let minimize: AXUIElement = attribute(window, kAXMinimizeButtonAttribute),
      (attribute(minimize, kAXEnabledAttribute) as Bool?) != false
    else { return false }
    var settable: DarwinBoolean = false
    guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success else { return false }
    return settable.boolValue
  }

  static func frame(_ window: AXUIElement) -> CGRect? {
    guard
      let posValue: AXValue = attribute(window, kAXPositionAttribute),
      let sizeValue: AXValue = attribute(window, kAXSizeAttribute)
    else { return nil }
    var origin = CGPoint.zero
    var size = CGSize.zero
    AXValueGetValue(posValue, .cgPoint, &origin)
    AXValueGetValue(sizeValue, .cgSize, &size)
    return CGRect(origin: origin, size: size)
  }

  static func setFrame(_ window: AXUIElement, _ frame: CGRect) {
    var origin = frame.origin
    var size = frame.size
    guard
      let pos = AXValueCreate(.cgPoint, &origin),
      let sz = AXValueCreate(.cgSize, &size)
    else { return }
    // Position, size, position: a window shrinking across a display edge
    // can otherwise be clamped by the system before the size lands.
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
  }

  /// Write several windows of one app with animations suppressed. With
  /// `AXEnhancedUserInterface` on (Chrome, Brave, Electron), every frame write
  /// animates, and position/size writes issued mid-animation land on wrong
  /// frames. Turn it off for the batch and restore it afterwards.
  static func setFrames(pid: pid_t, _ writes: [(AXUIElement, CGRect)]) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    let enhanced = "AXEnhancedUserInterface" as CFString
    let wasOn = (attribute(app, enhanced as String) as Bool?) == true
    if wasOn { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }
    defer { if wasOn { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) } }
    for (window, frame) in writes { setFrame(window, frame) }
  }

  /// The focused window of the frontmost app. Chromium and Electron apps
  /// (Brave, VS Code, Slack) often ignore the system-wide AX focus query, so
  /// start from AppKit's frontmost app, ask that app directly, and finally
  /// fall back to its frontmost on-screen window in WindowServer order.
  static func focusedWindow() -> WindowID? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
    let pid = app.processIdentifier
    let element = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(element, 0.5)
    for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
      if let window: AXUIElement = attribute(element, name), let wid = windowID(window) {
        return WindowID(pid: pid, wid: wid)
      }
    }
    return frontmostWindow(of: pid).map { WindowID(pid: pid, wid: $0) }
  }

  /// Topmost layer-0 on-screen window owned by `pid` (WindowServer lists
  /// windows front to back).
  static func frontmostWindow(of pid: pid_t) -> CGWindowID? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
    for info in list where (info[kCGWindowLayer as String] as? Int) == 0 && (info[kCGWindowOwnerPID as String] as? pid_t) == pid {
      if let id = info[kCGWindowNumber as String] as? CGWindowID { return id }
    }
    return nil
  }

  static func focus(_ window: AXUIElement, pid: pid_t) {
    NSRunningApplication(processIdentifier: pid)?.activate()
    AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
  }
}

// MARK: - SkyLight (private WindowServer API)

/// Native Space information. Bound by symbol because SkyLight is private.
enum SkyLight {
  private typealias MainConnectionFn = @convention(c) () -> Int32
  private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
  private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

  private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
  private static let connection: Int32 = handle
    .flatMap { dlsym($0, "SLSMainConnectionID") }
    .map { unsafeBitCast($0, to: MainConnectionFn.self)() } ?? 0
  private static let copyDisplaySpaces = handle
    .flatMap { dlsym($0, "SLSCopyManagedDisplaySpaces") }
    .map { unsafeBitCast($0, to: CopyManagedDisplaySpacesFn.self) }
  private static let copySpacesForWindows = handle
    .flatMap { dlsym($0, "SLSCopySpacesForWindows") }
    .map { unsafeBitCast($0, to: CopySpacesForWindowsFn.self) }

  struct DisplaySpace {
    var displayIdentifier: String
    var currentSpace: UInt64
    /// Ordinary Desktop (type 0); native fullscreen Spaces are not tiled.
    var isUserDesktop: Bool
  }

  /// nil means "unknown", never "no Spaces".
  static func displaySpaces() -> [DisplaySpace]? {
    guard
      connection != 0,
      let copy = copyDisplaySpaces,
      let rows = copy(connection)?.takeRetainedValue() as? [[String: Any]]
    else { return nil }
    var out = [DisplaySpace]()
    for row in rows {
      guard
        let id = row["Display Identifier"] as? String,
        let current = row["Current Space"] as? [String: Any],
        let space = current["id64"] as? NSNumber,
        let type = current["type"] as? NSNumber
      else { return nil }
      out.append(DisplaySpace(displayIdentifier: id, currentSpace: space.uint64Value, isUserDesktop: type.intValue == 0))
    }
    return out.isEmpty ? nil : out
  }

  /// Spaces containing `wid`; more than one means "on all Desktops".
  static func spaces(for wid: CGWindowID) -> [UInt64] {
    guard connection != 0, let copy = copySpacesForWindows else { return [] }
    guard let result = copy(connection, 0x7, [wid] as CFArray)?.takeRetainedValue() else { return [] }
    return (result as? [UInt64]) ?? []
  }
}

// MARK: - Screens

struct Screen {
  /// CGDisplay UUID string, matched against SkyLight's display identifier.
  var uuid: String
  /// Full display bounds in AX (top-left origin) coordinates.
  var bounds: CGRect
  /// Area excluding menu bar and Dock, in AX coordinates.
  var workArea: CGRect

  static func all() -> [Screen] {
    guard let primary = NSScreen.screens.first else { return [] }
    let height = primary.frame.height
    func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
    return NSScreen.screens.compactMap { screen in
      guard
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
        let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
        let string = CFUUIDCreateString(nil, uuid) as String?
      else { return nil }
      return Screen(uuid: string, bounds: flip(screen.frame), workArea: flip(screen.visibleFrame))
    }
  }
}

/// On-screen layer-0 windows with their WindowServer frames (AX coordinates).
func onScreenWindowFrames() -> [CGWindowID: CGRect] {
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
  var out = [CGWindowID: CGRect]()
  for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
    guard
      let id = info[kCGWindowNumber as String] as? CGWindowID,
      let bounds = info[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds)
    else { continue }
    out[id] = rect
  }
  return out
}

/// On-screen layer-0 windows with their owner, in WindowServer order.
func onScreenWindowList() -> [(id: CGWindowID, pid: pid_t, frame: CGRect)] {
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
  return list.compactMap { info in
    guard
      (info[kCGWindowLayer as String] as? Int) == 0,
      let id = info[kCGWindowNumber as String] as? CGWindowID,
      let pid = info[kCGWindowOwnerPID as String] as? pid_t,
      let bounds = info[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    return (id, pid, rect)
  }
}
