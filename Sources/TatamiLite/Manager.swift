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
  /// Target most recently requested per window and how often it was sent.
  /// An app can drop a write (Chromium while it is being activated), so an
  /// unforced pass re-sends a target that did not land, but only a few
  /// times: if the system clamped it (minimum size, menu bar), writing it
  /// again on every event only makes windows jump.
  private var written = [WindowID: (frame: CGRect, sent: Int)]()
  private static let maxSends = 3
  private var floating = Set<WindowID>()
  private var focused: WindowID?
  /// Where the next new window splits: the most recently focused window that
  /// was already tiled. A new window is focused as soon as it opens, before it
  /// has a tile, so the live focus alone cannot anchor its own insertion.
  private var anchor: WindowID?
  private var paused = false
  private(set) var isRunning = false
  var isPaused: Bool { paused }
  private var observers = [pid_t: AXObserver]()
  /// Failed subscription attempts per app still launching (see `observe`).
  private var observeAttempts = [pid_t: Int]()
  private var watched = Set<WindowID>()
  private var reconcilePending = false
  /// Windows reported destroyed but possibly still listed by AX/WindowServer
  /// during their close animation. Excluded from the census until they vanish.
  private var closing = Set<WindowID>()
  private var mouseDown = false
  private var dragged: WindowID?
  /// Latest classification of the current drag (see `classify`).
  private var dragKind = DragKind.none
  /// WindowServer frames captured at mouse-down: the true start of a drag.
  /// Apps that snap their size (terminals) never sit exactly on their tile,
  /// so the tile is not a reliable baseline.
  private var pressFrames = [CGWindowID: CGRect]()
  private var configWatcher: DispatchSourceFileSystemObject?
  private var configFileWatcher: DispatchSourceFileSystemObject?
  private var configStamp: Date?
  private var vanishTimer: Timer?
  /// Tiled window temporarily given its whole surface because an attached
  /// sheet (an Open/Save panel) does not fit on screen. macOS centres a sheet
  /// on its parent and it cannot move on its own, so a narrow tile near a
  /// display edge pushes the sheet's buttons off screen.
  private var sheetZoom: WindowID?
  /// The dialog that caused `sheetZoom`; the zoom lasts while it is shown.
  private var sheetDialog: CGWindowID?

  private var gap: CGFloat { config.gapInner }

  // MARK: Lifecycle

  func start() {
    isRunning = true
    defer { StatusMenu.shared.refresh() }
    let center = NSWorkspace.shared.notificationCenter
    // A launched app shows its first window some time after the launch
    // notification, so keep looking for a moment.
    center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [unowned self] _ in
      scheduleReconcile()
      settle()
    }
    let reconcileOn: [Notification.Name] = [
      NSWorkspace.didActivateApplicationNotification,
      NSWorkspace.didHideApplicationNotification,
      NSWorkspace.didUnhideApplicationNotification,
      NSWorkspace.didWakeNotification,
    ]
    for name in reconcileOn {
      center.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in scheduleReconcile() }
    }
    center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [unowned self] _ in
      spaceChanged()
    }
    center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [unowned self] note in
      if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
        let pid = app.processIdentifier
        stopObserving(pid)
        // Its windows may still be listed while they fade out: drop them now.
        forget(elements.keys.filter { $0.pid == pid })
      }
      scheduleReconcile()
      reconcileLater()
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
    watchVanishing()
    log("started: \(config.bindings.count) hotkeys, gaps \(Int(config.gapInner))/\(Int(config.gapOuter))")
    reconcile()
  }

  /// macOS reports a Desktop switch only after the swipe animation ends. Put
  /// the border on the new Desktop's focused window first (one cheap query),
  /// then run the full census.
  private func spaceChanged() {
    let start = ContinuousClock.now
    FocusBorder.shared.hide()
    if let current = AX.focusedWindow() { noteFocus(current) }
    let border = ContinuousClock.now - start
    reconcile()
    log("space changed: border \(Manager.ms(border)), census \(Manager.ms(ContinuousClock.now - start - border))")
  }

  static func ms(_ d: Duration) -> String {
    "\(Int((Double(d.components.attoseconds) / 1e15).rounded()) + Int(d.components.seconds) * 1000)ms"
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

  /// A census after the system has caught up, e.g. once a close animation ends.
  private func reconcileLater(_ delay: TimeInterval = 0.3) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [unowned self] in scheduleReconcile() }
  }

  /// A new window becomes visible, standard and listed by WindowServer at
  /// different moments after it is created. Re-run the census a few times so
  /// it is tiled without waiting for an unrelated event (such as a click).
  /// Extra passes are cheap: unchanged windows are not written.
  private func settle() {
    for delay in [0.05, 0.15, 0.3, 0.6, 1.2] { reconcileLater(delay) }
  }

  /// Apps that keep running after their window is closed (Chromium,
  /// Electron) often send no destroyed notification, and nothing else
  /// follows. Poll WindowServer, which is cheap, for tiled windows that left
  /// the screen, and run the census only when one did.
  private func watchVanishing() {
    vanishTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [unowned self] _ in
      guard !mouseDown, !paused, !elements.isEmpty else { return }
      if sheetZoom != nil { updateSheetZoom() }
      let onScreen = onScreenWindowFrames()
      if elements.keys.contains(where: { onScreen[$0.wid] == nil }) { scheduleReconcile() }
    }
    // Let macOS batch this wakeup with others to save power.
    vanishTimer?.tolerance = 0.05
  }

  /// A window closed: drop its tile right away instead of waiting for the
  /// census, which may still see it while it animates out.
  private func windowDestroyed(_ element: AXUIElement) {
    if let w = elements.first(where: { CFEqual($0.value, element) })?.key {
      forget([w])
    }
    scheduleReconcile()
    // The neighbours' new frames are re-checked (and re-sent if dropped).
    settle()
  }

  /// Remove closed windows from every layout and retile at once.
  private func forget(_ gone: [WindowID]) {
    guard !gone.isEmpty else { return }
    let set = Set(gone)
    closing.formUnion(set)
    for w in set {
      elements[w] = nil
      watched.remove(w)
      floating.remove(w)
    }
    for (key, tree) in trees where !set.isDisjoint(with: tree.windows) { trees[key] = tree.removing(set) }
    if let f = focused, set.contains(f) { focused = nil }
    if let a = anchor, set.contains(a) { anchor = nil }
    apply(force: false)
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
    // Window ids are not reused soon; forget a closed window once it is gone.
    closing = closing.filter { onScreen[$0.wid] != nil }

    var found = [WindowID: AXUIElement]()
    let me = ProcessInfo.processInfo.processIdentifier
    for app in NSWorkspace.shared.runningApplications
      where app.activationPolicy == .regular && app.processIdentifier != me && !app.isHidden
    {
      let pid = app.processIdentifier
      observe(pid)
      if let bundle = app.bundleIdentifier, config.floatingApps.contains(bundle) { continue }
      let knows = elements.keys.contains { $0.pid == pid }
      var listed = AX.windows(pid: pid)
      // An empty answer for an app with tiled windows is read twice: it is
      // either a real close (drop at once, before the close animation ends)
      // or a momentary glitch.
      if listed?.isEmpty == true, knows { listed = AX.windows(pid: pid) }
      guard let axWindows = listed else {
        // The app did not answer. Keep its known windows that WindowServer
        // still shows, or one failed read drops them until the next event.
        for (key, element) in elements where key.pid == pid && onScreen[key.wid] != nil && !closing.contains(key) {
          found[key] = element
        }
        continue
      }
      for element in axWindows {
        guard let wid = AX.windowID(element), onScreen[wid] != nil, AX.isTileable(element) else { continue }
        let key = WindowID(pid: pid, wid: wid)
        guard !closing.contains(key) else { continue }
        found[key] = element
        watch(key, element)
      }
    }
    let added = Set(found.keys).subtracting(elements.keys), removed = Set(elements.keys).subtracting(found.keys)
    if !added.isEmpty || !removed.isEmpty {
      log("windows +\(added.map { "\($0.pid)/\($0.wid)" }) -\(removed.map { "\($0.pid)/\($0.wid)" })")
    }
    elements = found
    watched.formIntersection(found.keys)
    if let current = AX.focusedWindow() {
      noteFocus(current)
    } else {
      // Desktop or a window-less app is focused.
      focused = nil
      FocusBorder.shared.hide()
    }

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
      trees[key] = Manager.reconcile(trees[key], members: members[key] ?? [], anchor: anchor, in: rect, gap: gap)
    }
    // The window that just opened now has a tile; the next one splits it.
    if let focused { noteFocus(focused) }
    // A window that moved here from a hidden Desktop must not leave a hole there.
    for (key, tree) in trees where shown[key] == nil {
      let moved = Set(tree.windows).intersection(claimed)
      if !moved.isEmpty { trees[key] = tree.removing(moved) }
    }
    visible = shown
    updateSheetZoom(apply: false)
    apply(force: false)
  }

  /// Drop windows that left the surface; insert new ones beside the focus.
  /// Drop windows that left the surface; each new window splits `anchor`,
  /// then becomes the anchor for the next one. A burst of new windows (an app
  /// restoring its session) therefore spirals like windows opened one by one.
  static func reconcile(_ tree: Node?, members: [WindowID], anchor: WindowID?, in rect: CGRect, gap: CGFloat) -> Node? {
    var tree = tree
    var anchor = anchor
    let stale = Set(tree?.windows ?? []).subtracting(members)
    if !stale.isEmpty { tree = tree?.removing(stale) }
    for w in members where !(tree?.contains(w) ?? false) {
      if let current = tree {
        tree = current.inserting(w, near: anchor.flatMap { current.contains($0) ? $0 : nil }, in: rect, gap: gap)
      } else {
        tree = .leaf(w)
      }
      anchor = w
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
    if let w = sheetZoom, let key = slot(of: w), let rect = visible[key], frames[w] != nil {
      frames[w] = rect
    }
    let current = onScreenWindowFrames()
    var writesByPID = [pid_t: [(AXUIElement, CGRect)]]()
    for (w, frame) in frames {
      guard let element = elements[w] else { continue }
      let inPlace = current[w.wid].map { Manager.matches($0, frame) } ?? false
      let sent = written[w].map { $0.frame == frame ? $0.sent : 0 } ?? 0
      guard force || (!inPlace && sent < Manager.maxSends) else { continue }
      writesByPID[w.pid, default: []].append((element, frame))
      written[w] = (frame, force ? 1 : sent + 1)
    }
    for (pid, writes) in writesByPID { AX.setFrames(pid: pid, writes) }
    if !writesByPID.isEmpty {
      log("apply force=\(force): \(writesByPID.values.map(\.count).reduce(0, +)) of \(frames.count) windows")
    }
    written = written.filter { frames[$0.key] != nil }
    corrected = corrected.filter { frames[$0.key] == $0.value }
    applied = frames
    refreshBorder()
  }

  /// Zoom a tiled window while a dialog centred on it (an Open/Save panel)
  /// spills off its display; restore its tile once the dialog is gone.
  /// Detected through WindowServer: such panels are often not listed among
  /// the app's AX windows.
  private func updateSheetZoom(apply applyNow: Bool = true) {
    let shown = onScreenWindowList()
    var next: (window: WindowID, dialog: CGWindowID)?
    if let w = sheetZoom, let d = sheetDialog, elements[w] != nil, shown.contains(where: { $0.id == d }) {
      next = (w, d)
    } else if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
      let tracked = Set(elements.keys.map(\.wid))
      let screens = Screen.all()
      for dialog in shown where dialog.pid == pid && !tracked.contains(dialog.id) {
        let center = CGPoint(x: dialog.frame.midX, y: dialog.frame.midY)
        guard
          let parent = applied.first(where: { $0.key.pid == pid && $0.value.contains(center) })?.key,
          let key = slot(of: parent),
          let area = screens.first(where: { $0.uuid == key.display })?.workArea,
          !area.insetBy(dx: -2, dy: -2).contains(dialog.frame)
        else { continue }
        next = (parent, dialog.id)
        break
      }
    }
    guard next?.window != sheetZoom || next?.dialog != sheetDialog else { return }
    log(next == nil ? "dialog closed: restoring tile" : "dialog does not fit: zooming its window")
    sheetZoom = next?.window
    sheetDialog = next?.dialog
    if applyNow { apply(force: true) }
  }

  private func noteFocus(_ w: WindowID) {
    focused = w
    if trees.values.contains(where: { $0.contains(w) }) { anchor = w }
    refreshBorder()
  }

  /// Outline the focused window; hidden while a drag is in progress.
  private func refreshBorder() {
    guard dragged == nil, let w = focused else { return FocusBorder.shared.hide() }
    let frame = elements[w].flatMap(AX.frame) ?? onScreenWindowFrames()[w.wid]
    guard let frame else { return FocusBorder.shared.hide() }
    FocusBorder.shared.show(around: w.wid, frame: frame, config: config)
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
    // A click may close a window (its close button) whose app stays running
    // and reports nothing; look again once the close has gone through.
    defer { scheduleReconcile(); settle() }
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
      if let plan = plan(for: w, from: source, at: Manager.mouseLocation()) {
        for (key, tree) in outcome(of: plan, for: w, from: source) { trees[key] = tree }
      }
    case .none:
      break
    }
    apply(force: true)
  }

  private enum DropPlan {
    /// Dropped on the middle of another window: exchange tiles.
    case swap(WindowID, in: SlotKey)
    /// Dropped near an edge of another window: split it on that side.
    case insert(beside: WindowID, side: Direction, in: SlotKey)
    /// Dropped on empty space of another display's layout.
    case append(SlotKey)
  }

  /// Edge zones cover the outer quarter of a window on each side; the middle
  /// half swaps. Returns the edge to split on, or nil for a swap.
  static func dropZone(_ point: CGPoint, in frame: CGRect) -> Direction? {
    let left = (point.x - frame.minX) / max(1, frame.width)
    let top = (point.y - frame.minY) / max(1, frame.height)
    let edges: [(Direction, CGFloat)] = [(.west, left), (.east, 1 - left), (.north, top), (.south, 1 - top)]
    let nearest = edges.min { $0.1 < $1.1 }!
    return nearest.1 < 0.25 ? nearest.0 : nil
  }

  /// What releasing the mouse at `point` would do.
  private func plan(for w: WindowID, from source: SlotKey, at point: CGPoint) -> DropPlan? {
    if
      let (target, frame) = applied.first(where: { $0.key != w && $0.value.contains(point) }),
      let targetSlot = slot(of: target)
    {
      if let side = Manager.dropZone(point, in: frame) {
        return .insert(beside: target, side: side, in: targetSlot)
      }
      return .swap(target, in: targetSlot)
    }
    if let targetSlot = visible.first(where: { $0.value.contains(point) })?.key, targetSlot != source {
      return .append(targetSlot)
    }
    return nil
  }

  /// The trees a plan produces. The live preview and the drop both use this,
  /// so the preview never promises a different result.
  private func outcome(of plan: DropPlan, for w: WindowID, from source: SlotKey) -> [SlotKey: Node?] {
    var result = [SlotKey: Node?]()
    switch plan {
    case .swap(let target, let targetSlot):
      // `swapping` maps both ids, so it also works across two trees.
      result[source] = trees[source]?.swapping(w, target)
      if targetSlot != source { result[targetSlot] = trees[targetSlot]?.swapping(w, target) }
    case .insert(let target, let side, let targetSlot):
      let without = trees[source]?.removing(w)
      result[source] = without
      let base = targetSlot == source ? without : trees[targetSlot]
      result[targetSlot] = base?.inserting(w, beside: target, side: side)
    case .append(let targetSlot):
      result[source] = trees[source]?.removing(w)
      if let tree = trees[targetSlot], let rect = visible[targetSlot] {
        result[targetSlot] = tree.inserting(w, near: nil, in: rect, gap: gap)
      } else {
        result[targetSlot] = .leaf(w)
      }
    }
    return result
  }

  /// Follow the pointer during a window move with the frame it would get.
  private func updatePreview() {
    guard
      mouseDown, !paused, dragKind == .move,
      let w = dragged,
      let source = slot(of: w),
      let plan = plan(for: w, from: source, at: Manager.mouseLocation())
    else {
      DropPreview.shared.hide()
      return
    }
    let changed = outcome(of: plan, for: w, from: source)
    let landing = changed.lazy.compactMap { key, tree -> CGRect? in
      guard let tree, let rect = self.visible[key] else { return nil }
      return tree.frames(in: rect, gap: self.gap)[w]
    }.first
    guard let landing else { return DropPreview.shared.hide() }
    if case .swap = plan {
      DropPreview.shared.show(landing, kind: .swap)
    } else {
      DropPreview.shared.show(landing, kind: .move)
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
    FocusBorder.shared.hide()
    scheduleReconcile()
  }

  /// Reload automatically when the config file is saved. Some editors replace
  /// the file (a directory event), others write it in place (a file event),
  /// so watch both and compare modification dates to skip duplicates.
  private func watchConfig() {
    let directory = Config.path.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    configStamp = Manager.modificationDate(Config.path)
    configWatcher = Manager.watch(directory.path, events: .write) { [unowned self] in
      // A replaced file is a new inode: re-arm the file watcher on it.
      watchConfigFile()
      configChanged()
    }
    watchConfigFile()
  }

  private func watchConfigFile() {
    configFileWatcher?.cancel()
    configFileWatcher = Manager.watch(Config.path.path, events: [.write, .extend, .delete, .rename]) { [unowned self] in
      configChanged()
    }
  }

  private func configChanged() {
    let stamp = Manager.modificationDate(Config.path)
    guard stamp != configStamp else { return }
    configStamp = stamp
    reloadConfig()
  }

  private static func watch(
    _ path: String,
    events: DispatchSource.FileSystemEvent,
    handler: @escaping () -> Void
  ) -> DispatchSourceFileSystemObject? {
    let fd = open(path, O_EVTONLY)
    guard fd >= 0 else { return nil }
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
    source.setEventHandler(handler: handler)
    source.setCancelHandler { close(fd) }
    source.resume()
    return source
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
      StatusMenu.shared.refresh()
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
    noteFocus(f)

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
        noteFocus(n)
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

  /// Subscribe to an app's window notifications. Right after launch an app
  /// often cannot accept the subscription yet; keep the observer only once
  /// it succeeds, and retry on a timer, or the app's new windows would go
  /// unnoticed until some unrelated event.
  private func observe(_ pid: pid_t) {
    guard observers[pid] == nil else { return }
    var observer: AXObserver?
    guard AXObserverCreate(pid, axCallback, &observer) == .success, let observer else { return }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    let refcon = UnsafeMutableRawPointer(bitPattern: Int(pid))
    let done: Set<AXError> = [.success, .notificationAlreadyRegistered, .notificationUnsupported]
    for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXSheetCreatedNotification] {
      let result = AXObserverAddNotification(observer, app, name as CFString, refcon)
      guard !done.contains(result) else { continue }
      let attempt = observeAttempts[pid, default: 0] + 1
      observeAttempts[pid] = attempt
      guard attempt > 20 else {
        // The next census calls observe(pid) again.
        reconcileLater(0.25)
        return
      }
      // Give up (about 5 s): keep what subscribed so a hung app does not
      // stall every census with timed-out retries.
      log("cannot observe pid \(pid): AXError \(result.rawValue)")
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
    if observeAttempts.removeValue(forKey: pid) != nil {
      // Windows may have opened while the subscription was failing.
      settle()
    }
  }

  private func stopObserving(_ pid: pid_t) {
    observeAttempts[pid] = nil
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
      if let wid = AX.windowID(element) { noteFocus(WindowID(pid: pid, wid: wid)) }
      // Some apps close a window without a destroyed notification; the focus
      // moving to a sibling window is then the only hint. The close animation
      // can outlast the first check, so look again a little later.
      reconcileLater()
      reconcileLater(1.0)

    case kAXSheetCreatedNotification:
      // The sheet is positioned a moment after it is created.
      updateSheetZoom()
      settle()

    case kAXWindowCreatedNotification:
      scheduleReconcile()
      settle()

    case kAXUIElementDestroyedNotification:
      windowDestroyed(element)

    case kAXWindowMovedNotification, kAXWindowResizedNotification:
      guard let wid = AX.windowID(element) else { return }
      let w = WindowID(pid: pid, wid: wid)
      if mouseDown {
        dragged = w
        FocusBorder.shared.hide()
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
