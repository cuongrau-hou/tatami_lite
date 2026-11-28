import AppKit
import ApplicationServices

// MARK: - SlotKey

/// One tiling surface: a native Space shown on one physical display. With
/// "Displays have separate Spaces" off, one Space spans every display, so the
/// display component keeps each monitor's layout independent.
struct SlotKey: Hashable {
  var space: UInt64
  var display: String
}

// MARK: - Manager

/// Owns every layout. Runs entirely on the main thread's run loop.
final class Manager {
  static let shared = Manager()

  private(set) var config = Config.load()
  private var trees = [SlotKey: Node]()
  /// Surfaces currently shown, with their layout rect (outer gap applied).
  private var visible = [SlotKey: CGRect]()
  private var elements = [WindowID: AXUIElement]()
  /// Frames most recently written, used for drop targets and drift checks.
  private var applied = [WindowID: CGRect]()
  /// Windows already corrected once toward their current tile. A window that
  /// cannot take its tile (minimum size) must not cause a write loop.
  private var corrected = [WindowID: CGRect]()
  /// Target most recently requested per window. An unforced pass never
  /// re-requests the same target: if the system clamped it (minimum size,
  /// menu bar), writing it again on every event only makes windows jump.
  private var written = [WindowID: CGRect]()
  private var floating = Set<WindowID>()
  private var focused: WindowID?
  private var paused = false
  private var observers = [pid_t: AXObserver]()
  private var watched = Set<WindowID>()
  private var reconcilePending = false
  private var mouseDown = false
  private var dragged: WindowID?
  /// Latest classification of the current drag (see `classify`).
  private var dragKind = DragKind.none
  /// WindowServer frames captured at mouse-down: the true start of a drag.
  /// Apps that snap their size (terminals) never sit exactly on their tile,
  /// so the tile is not a reliable baseline.
  private var pressFrames = [CGWindowID: CGRect]()
  private var configWatcher: DispatchSourceFileSystemObject?
  private var configStamp: Date?

  private var gap: CGFloat { config.gapInner }

  // MARK: Lifecycle

  func start() {
    let center = NSWorkspace.shared.notificationCenter
    let reconcileOn: [Notification.Name] = [
      NSWorkspace.didLaunchApplicationNotification,
      NSWorkspace.didActivateApplicationNotification,
      NSWorkspace.didHideApplicationNotification,
      NSWorkspace.didUnhideApplicationNotification,
      NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didWakeNotification,
    ]
    for name in reconcileOn {
      center.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in scheduleReconcile() }
    }
    center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [unowned self] note in
      if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
        stopObserving(app.processIdentifier)
      }
      scheduleReconcile()
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in scheduleReconcile() }

    NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [unowned self] event in
      switch event.type {
      case .leftMouseDown:
        mouseDown = true
        dragged = nil
        dragKind = .none
        pressFrames = onScreenWindowFrames()
      case .leftMouseDragged:
        updatePreview()
      default:
        mouseUp()
      }
    }

    HotKeyCenter.shared.handler = { [unowned self] command in run(command) }
    HotKeyCenter.shared.register(config.bindings)
    watchConfig()
    log("started: \(config.bindings.count) hotkeys, gaps \(Int(config.gapInner))/\(Int(config.gapOuter))")
    reconcile()
  }

  /// Coalesce bursts of events into one pass on the next run-loop turn.
  func scheduleReconcile() {
    guard !reconcilePending else { return }
    reconcilePending = true
    DispatchQueue.main.async { [unowned self] in
      reconcilePending = false
      reconcile()
    }
  }

  // MARK: Census

  private func reconcile() {
    guard !mouseDown else {
      // The user is dragging: settle once the button is released.
      return
    }
    guard let spaces = SkyLight.displaySpaces() else {
      log("Space information unavailable; keeping layouts")
      return
    }
    let screens = Screen.all()
    guard !screens.isEmpty else { return }
    let onScreen = onScreenWindowFrames()

    var found = [WindowID: AXUIElement]()
    let me = ProcessInfo.processInfo.processIdentifier
    for app in NSWorkspace.shared.runningApplications
      where app.activationPolicy == .regular && app.processIdentifier != me && !app.isHidden
    {
      let pid = app.processIdentifier
      observe(pid)
      if let bundle = app.bundleIdentifier, config.floatingApps.contains(bundle) { continue }
      for element in AX.windows(pid: pid) {
        guard let wid = AX.windowID(element), onScreen[wid] != nil, AX.isTileable(element) else { continue }
        let key = WindowID(pid: pid, wid: wid)
        found[key] = element
        watch(key, element)
      }
    }
    elements = found
    watched.formIntersection(found.keys)
    if let current = AX.focusedWindow() { focused = current }

    // Surfaces shown right now.
    var shown = [SlotKey: CGRect]()
    var bounds = [SlotKey: CGRect]()
    for screen in screens {
      guard
        let space = spaces.first(where: { $0.displayIdentifier == screen.uuid }) ?? (spaces.count == 1 ? spaces[0] : nil),
        space.isUserDesktop
      else { continue }
      let key = SlotKey(space: space.currentSpace, display: screen.uuid)
      shown[key] = screen.workArea.insetBy(dx: config.gapOuter, dy: config.gapOuter)
      bounds[key] = screen.bounds
    }

    // Assign each window to one surface. A window already in a shown layout
    // stays there while it remains on that Space: WindowServer geometry lags
    // behind our own writes, so position is only trusted for new windows.
    // Moving a window between displays is an explicit drop (see mouseUp).
    var members = [SlotKey: [WindowID]]()
    for w in found.keys.sorted(by: { $0.wid < $1.wid }) where !floating.contains(w) {
      // Windows on all Desktops belong to more than one Space and float.
      let ids = SkyLight.spaces(for: w.wid)
      guard ids.count <= 1 else { continue }
      let onSpace: (SlotKey) -> Bool = { ids.isEmpty || ids == [$0.space] }
      let owner = shown.keys.first { trees[$0]?.contains(w) == true && onSpace($0) }
        ?? onScreen[w.wid].flatMap { frame in
          let center = CGPoint(x: frame.midX, y: frame.midY)
          return bounds.first { onSpace($0.key) && $0.value.contains(center) }?.key
        }
      if let owner { members[owner, default: []].append(w) }
    }
    let claimed = Set(members.values.joined())
    for (key, rect) in shown {
      trees[key] = Manager.reconcile(trees[key], members: members[key] ?? [], anchor: focused, in: rect, gap: gap)
    }
    // A window that moved here from a hidden Desktop must not leave a hole there.
    for (key, tree) in trees where shown[key] == nil {
      let moved = Set(tree.windows).intersection(claimed)
      if !moved.isEmpty { trees[key] = tree.removing(moved) }
    }
    visible = shown
    apply(force: false)
  }

  /// Drop windows that left the surface; insert new ones beside the focus.
  static func reconcile(_ tree: Node?, members: [WindowID], anchor: WindowID?, in rect: CGRect, gap: CGFloat) -> Node? {
    var tree = tree
    let stale = Set(tree?.windows ?? []).subtracting(members)
    if !stale.isEmpty { tree = tree?.removing(stale) }
    for w in members where !(tree?.contains(w) ?? false) {
      if let current = tree {
        tree = current.inserting(w, near: anchor.flatMap { current.contains($0) ? $0 : nil }, in: rect, gap: gap)
      } else {
        tree = .leaf(w)
      }
    }
    return tree
  }

  // MARK: Layout

  private func apply(force: Bool) {
    guard !paused else { return }
    var frames = [WindowID: CGRect]()
    for (key, rect) in visible {
      guard let tree = trees[key] else { continue }
      frames.merge(tree.frames(in: rect, gap: gap)) { first, _ in first }
    }
    let current = onScreenWindowFrames()
    var writesByPID = [pid_t: [(AXUIElement, CGRect)]]()
    for (w, frame) in frames {
      guard let element = elements[w] else { continue }
      let inPlace = current[w.wid].map { Manager.matches($0, frame) } ?? false
      guard force || (!inPlace && written[w] != frame) else { continue }
      writesByPID[w.pid, default: []].append((element, frame))
      written[w] = frame
    }
    for (pid, writes) in writesByPID { AX.setFrames(pid: pid, writes) }
    if !writesByPID.isEmpty {
      log("apply force=\(force): \(writesByPID.values.map(\.count).reduce(0, +)) of \(frames.count) windows")
    }
    written = written.filter { frames[$0.key] != nil }
    corrected = corrected.filter { frames[$0.key] == $0.value }
    applied = frames
  }

  private func slot(of w: WindowID) -> SlotKey? {
    visible.keys.first { trees[$0]?.contains(w) == true }
  }

  enum DragKind { case none, move, resize }

  /// A move shifts both edges of at least one axis; a resize keeps at least
  /// one edge fixed on every axis it changes. Comparing sizes instead fails for
  /// apps that snap their size while moving (terminals snap to the cell grid,
  /// and re-snap when crossing to a display with different metrics).
  static func classify(from start: CGRect, to frame: CGRect) -> DragKind {
    let tol: CGFloat = 2
    let minX = abs(frame.minX - start.minX) > tol, maxX = abs(frame.maxX - start.maxX) > tol
    let minY = abs(frame.minY - start.minY) > tol, maxY = abs(frame.maxY - start.maxY) > tol
    if (minX && maxX) || (minY && maxY) { return .move }
    if minX || maxX || minY || maxY { return .resize }
    return .none
  }

  static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && sameSize(a, b)
  }

  static func sameSize(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
  }

  // MARK: Mouse

  private func mouseUp() {
    mouseDown = false
    defer { scheduleReconcile() }
    DropPreview.shared.hide()
    let drop = dragged
    dragged = nil
    guard let w = drop, !paused else { return }
    guard
      let element = elements[w],
      let assigned = applied[w],
      let frame = AX.frame(element),
      let source = slot(of: w),
      let tree = trees[source],
      let rect = visible[source]
    else { return }
    let start = pressFrames[w.wid] ?? assigned
    switch Manager.classify(from: start, to: frame) {
    case .resize:
      trees[source] = tree.resized(w, to: frame, from: start, in: rect, gap: gap)
    case .move:
      switch plan(for: w, from: source, at: Manager.mouseLocation()) {
      case .swap(let target)?:
        trees[source] = tree.swapping(w, target)
      case .move(let targetSlot, let anchor)?:
        move(w, from: source, to: targetSlot, near: anchor)
      case nil:
        break
      }
    case .none:
      break
    }
    apply(force: true)
  }

  private enum DropPlan {
    /// Exchange tiles with a window in the same layout.
    case swap(WindowID)
    /// Insert into another display's layout, beside `near` when dropped on a window.
    case move(SlotKey, near: WindowID?)
  }

  /// What releasing the mouse at `point` would do. Shared by the live preview
  /// and the drop itself so the preview never promises a different result.
  private func plan(for w: WindowID, from source: SlotKey, at point: CGPoint) -> DropPlan? {
    if
      let target = applied.first(where: { $0.key != w && $0.value.contains(point) })?.key,
      let targetSlot = slot(of: target)
    {
      return targetSlot == source ? .swap(target) : .move(targetSlot, near: target)
    }
    if let targetSlot = visible.first(where: { $0.value.contains(point) })?.key, targetSlot != source {
      return .move(targetSlot, near: nil)
    }
    return nil
  }

  /// Follow the pointer during a window move with the frame it would get.
  private func updatePreview() {
    guard mouseDown, !paused, dragKind == .move, let w = dragged, let source = slot(of: w) else {
      DropPreview.shared.hide()
      return
    }
    switch plan(for: w, from: source, at: Manager.mouseLocation()) {
    case .swap(let target)?:
      guard let frame = applied[target] else { return DropPreview.shared.hide() }
      DropPreview.shared.show(frame, kind: .swap)
    case .move(let targetSlot, let anchor)?:
      guard let rect = visible[targetSlot] else { return DropPreview.shared.hide() }
      let landing = trees[targetSlot]
        .map { $0.inserting(w, near: anchor, in: rect, gap: gap).frames(in: rect, gap: gap)[w] } ?? rect
      guard let landing else { return DropPreview.shared.hide() }
      DropPreview.shared.show(landing, kind: .move)
    case nil:
      DropPreview.shared.hide()
    }
  }

  private func move(_ w: WindowID, from source: SlotKey, to target: SlotKey, near anchor: WindowID?) {
    trees[source] = trees[source]?.removing(w)
    if let tree = trees[target], let rect = visible[target] {
      trees[target] = tree.inserting(w, near: anchor, in: rect, gap: gap)
    } else {
      trees[target] = .leaf(w)
    }
  }

  private static func mouseLocation() -> CGPoint {
    let p = NSEvent.mouseLocation
    let height = NSScreen.screens.first?.frame.height ?? 0
    return CGPoint(x: p.x, y: height - p.y)
  }

  // MARK: Config

  private func reloadConfig() {
    config = Config.load()
    HotKeyCenter.shared.register(config.bindings)
    log("config reloaded: gaps \(Int(config.gapInner))/\(Int(config.gapOuter)), \(config.bindings.count) hotkeys")
    scheduleReconcile()
  }

  /// Reload automatically when the config file is saved. Editors replace the
  /// file atomically, so watch the directory and compare modification dates.
  private func watchConfig() {
    let directory = Config.path.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    configStamp = Manager.modificationDate(Config.path)
    let fd = open(directory.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
    source.setEventHandler { [unowned self] in
      let stamp = Manager.modificationDate(Config.path)
      guard stamp != configStamp else { return }
      configStamp = stamp
      reloadConfig()
    }
    source.setCancelHandler { close(fd) }
    source.resume()
    configWatcher = source
  }

  private static func modificationDate(_ url: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
  }

  // MARK: Commands

  func run(_ command: Command) {
    switch command {
    case .reload:
      reloadConfig()
      return
    case .togglePause:
      paused.toggle()
      log(paused ? "paused" : "resumed")
      if !paused {
        // Windows were moved freely while paused; retile all of them.
        written.removeAll()
        scheduleReconcile()
      }
      return
    default:
      break
    }
    guard let f = AX.focusedWindow() ?? focused else { return }
    focused = f

    if command == .toggleFloat {
      if floating.remove(f) == nil {
        floating.insert(f)
        for (key, tree) in trees where tree.contains(f) { trees[key] = tree.removing(f) }
        apply(force: true)
      } else {
        scheduleReconcile()
      }
      return
    }
    if case .focus(let direction) = command {
      // Focus may cross to another display, so search every visible tile.
      if let n = neighbor(of: f, direction, frames: applied), let element = elements[n] {
        AX.focus(element, pid: n.pid)
        focused = n
      }
      return
    }

    guard !paused, let key = slot(of: f), let tree = trees[key], let rect = visible[key] else { return }
    switch command {
    case .swap(let direction):
      guard let n = neighbor(of: f, direction, frames: tree.frames(in: rect, gap: gap)) else { return }
      trees[key] = tree.swapping(f, n)
    case .grow: trees[key] = tree.resizing(f, delta: 0.05)
    case .shrink: trees[key] = tree.resizing(f, delta: -0.05)
    case .rotate: trees[key] = tree.rotatingParent(of: f)
    case .balance: trees[key] = tree.balanced()
    default: return
    }
    apply(force: true)
  }

  // MARK: Accessibility notifications

  private func observe(_ pid: pid_t) {
    guard observers[pid] == nil else { return }
    var observer: AXObserver?
    guard AXObserverCreate(pid, axCallback, &observer) == .success, let observer else { return }
    let app = AXUIElementCreateApplication(pid)
    let refcon = UnsafeMutableRawPointer(bitPattern: Int(pid))
    for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
      AXObserverAddNotification(observer, app, name as CFString, refcon)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
  }

  private func stopObserving(_ pid: pid_t) {
    guard let observer = observers.removeValue(forKey: pid) else { return }
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    watched = watched.filter { $0.pid != pid }
  }

  private func watch(_ w: WindowID, _ element: AXUIElement) {
    guard !watched.contains(w), let observer = observers[w.pid] else { return }
    let refcon = UnsafeMutableRawPointer(bitPattern: Int(w.pid))
    for name in [
      kAXUIElementDestroyedNotification,
      kAXWindowMovedNotification,
      kAXWindowResizedNotification,
      kAXWindowMiniaturizedNotification,
    ] {
      AXObserverAddNotification(observer, element, name as CFString, refcon)
    }
    watched.insert(w)
  }

  fileprivate func handle(_ element: AXUIElement, _ notification: String, pid: pid_t) {
    switch notification {
    case kAXFocusedWindowChangedNotification:
      if let wid = AX.windowID(element) { focused = WindowID(pid: pid, wid: wid) }

    case kAXWindowMovedNotification, kAXWindowResizedNotification:
      guard let wid = AX.windowID(element) else { return }
      let w = WindowID(pid: pid, wid: wid)
      if mouseDown {
        dragged = w
        if let start = pressFrames[wid], let frame = AX.frame(element) {
          dragKind = Manager.classify(from: start, to: frame)
        }
        return
      }
      // App-initiated geometry change: converge back once.
      guard
        !paused,
        let target = applied[w],
        let frame = AX.frame(element),
        !Manager.matches(frame, target),
        corrected[w] != target
      else { return }
      corrected[w] = target
      AX.setFrames(pid: pid, [(element, target)])

    default:
      scheduleReconcile()
    }
  }
}

private func axCallback(_: AXObserver, element: AXUIElement, notification: CFString, refcon: UnsafeMutableRawPointer?) {
  let pid = pid_t(Int(bitPattern: refcon))
  Manager.shared.handle(element, notification as String, pid: pid)
}
