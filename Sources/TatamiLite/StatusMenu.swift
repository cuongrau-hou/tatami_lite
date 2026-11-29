import AppKit
import Carbon
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - StatusMenu

/// Menu bar item: shows whether tiling runs and offers the hotkey commands,
/// the config and the log with the mouse. Commands act on the focused window
/// of the frontmost app; opening this menu does not activate TatamiLite, so
/// that focus is kept.
final class StatusMenu: NSObject, NSMenuDelegate {
  static let shared = StatusMenu()

  private var item: NSStatusItem?
  private let menu = NSMenu()

  func install() {
    guard item == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
    self.item = item
    refresh()
  }

  /// Update the icon after a state change made elsewhere (e.g. a hotkey).
  func refresh() {
    let paused = Manager.shared.isPaused
    item?.button?.image = StatusMenu.icon(paused: paused)
    item?.button?.appearsDisabled = paused || !Manager.shared.isRunning
    item?.button?.toolTip = "TatamiLite — \(statusText)"
  }

  /// A tatami layout as a menu bar template: a tall tile on the left and the
  /// right column split top/bottom. Filled while tiling, outlined while paused.
  static func icon(paused: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
      let area = NSRect(x: 1.5, y: 2.5, width: 15, height: 13)
      let gap: CGFloat = 1.5
      let leftW: CGFloat = 7
      let rightX = area.minX + leftW + gap
      let rightW = area.maxX - rightX
      let topH = (area.height - gap) / 2
      let bottomY = area.minY + topH + gap
      let tiles = [
        NSRect(x: area.minX, y: area.minY, width: leftW, height: area.height),
        NSRect(x: rightX, y: area.minY, width: rightW, height: topH),
        NSRect(x: rightX, y: bottomY, width: rightW, height: area.maxY - bottomY),
      ]
      NSColor.black.set()
      for tile in tiles {
        if paused {
          let path = NSBezierPath(roundedRect: tile.insetBy(dx: 0.5, dy: 0.5), xRadius: 0.9, yRadius: 0.9)
          path.lineWidth = 1
          path.stroke()
        } else {
          NSBezierPath(roundedRect: tile, xRadius: 1.1, yRadius: 1.1).fill()
        }
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "TatamiLite"
    return image
  }

  private var statusText: String {
    if !Manager.shared.isRunning { return "waiting for Accessibility permission" }
    return Manager.shared.isPaused ? "paused" : "tiling"
  }

  // MARK: NSMenuDelegate

  /// Rebuilt on every open so titles, states and hotkeys are current.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let running = Manager.shared.isRunning
    let paused = Manager.shared.isPaused

    let status = NSMenuItem(title: "TatamiLite — \(statusText)", action: nil, keyEquivalent: "")
    status.isEnabled = false
    menu.addItem(status)
    menu.addItem(.separator())

    menu.addItem(command(paused ? "Resume Tiling" : "Pause Tiling", .togglePause, enabled: running))
    menu.addItem(.separator())

    let layout = running && !paused
    menu.addItem(command("Balance", .balance, enabled: layout))
    menu.addItem(command("Rotate Split", .rotate, enabled: layout))
    menu.addItem(command("Grow Window", .grow, enabled: layout))
    menu.addItem(command("Shrink Window", .shrink, enabled: layout))
    menu.addItem(command("Float / Tile Window", .toggleFloat, enabled: layout))
    menu.addItem(.separator())

    menu.addItem(action("Open Config", #selector(openConfig)))
    menu.addItem(command("Reload Config", .reload, enabled: running))
    menu.addItem(action("Open Log", #selector(openLog)))
    menu.addItem(.separator())

    menu.addItem(loginItem())
    menu.addItem(.separator())

    let quit = action("Quit TatamiLite", #selector(quit))
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  func menuDidClose(_ menu: NSMenu) { refresh() }

  // MARK: Items

  private func command(_ title: String, _ command: Command, enabled: Bool) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(runCommand(_:)), keyEquivalent: "")
    item.target = self
    item.representedObject = CommandBox(command)
    item.isEnabled = enabled
    // Show the bound hotkey; it works globally, not only in this menu.
    if let key = Manager.shared.config.bindings.first(where: { $0.1 == command })?.0 {
      StatusMenu.decorate(item, with: key)
    }
    return item
  }

  /// "Start at Login" through SMAppService (installs from a DMG). An
  /// install made with `install.sh --login` uses a LaunchAgent instead; that
  /// one is shown checked and left to the script, so the app never starts twice.
  private func loginItem() -> NSMenuItem {
    let item = action("Start at Login", #selector(toggleLogin))
    if StatusMenu.hasLaunchAgent {
      item.state = .on
      item.isEnabled = false
      item.toolTip = "Managed by install.sh --login"
      return item
    }
    switch SMAppService.mainApp.status {
    case .enabled: item.state = .on
    case .requiresApproval:
      item.state = .mixed
      item.toolTip = "Waiting for approval in System Settings › General › Login Items"
    default: item.state = .off
    }
    return item
  }

  private static var hasLaunchAgent: Bool {
    let id = Bundle.main.bundleIdentifier ?? "dev.local.tatami-lite"
    let agent = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/\(id).plist")
    return FileManager.default.fileExists(atPath: agent.path)
  }

  private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
    item.target = self
    return item
  }

  /// Display `key` as the item's shortcut when it has a printable character.
  private static func decorate(_ item: NSMenuItem, with key: HotKey) {
    guard
      let name = HotKey.keyCodes.first(where: { $0.value == key.keyCode })?.key,
      name.count == 1
    else { return }
    item.keyEquivalent = name
    var mask: NSEvent.ModifierFlags = []
    if key.modifiers & UInt32(controlKey) != 0 { mask.insert(.control) }
    if key.modifiers & UInt32(optionKey) != 0 { mask.insert(.option) }
    if key.modifiers & UInt32(shiftKey) != 0 { mask.insert(.shift) }
    if key.modifiers & UInt32(cmdKey) != 0 { mask.insert(.command) }
    item.keyEquivalentModifierMask = mask
  }

  // MARK: Actions

  @objc private func runCommand(_ sender: NSMenuItem) {
    guard let box = sender.representedObject as? CommandBox else { return }
    Manager.shared.run(box.command)
    refresh()
  }

  @objc private func toggleLogin() {
    let service = SMAppService.mainApp
    do {
      switch service.status {
      case .enabled:
        try service.unregister()
        log("start at login: off")
      case .requiresApproval:
        SMAppService.openSystemSettingsLoginItems()
      default:
        try service.register()
        log("start at login: \(service.status == .enabled ? "on" : "needs approval")")
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
      }
    } catch {
      log("start at login failed: \(error.localizedDescription)")
      let alert = NSAlert()
      alert.messageText = "Could not change Start at Login"
      alert.informativeText = error.localizedDescription
      alert.runModal()
    }
  }

  @objc private func openConfig() {
    let url = Config.path
    if !FileManager.default.fileExists(atPath: url.path) {
      // First use: start from the documented example shipped in the bundle.
      try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if let example = Bundle.main.url(forResource: "config", withExtension: "example") {
        try? FileManager.default.copyItem(at: example, to: url)
      } else {
        FileManager.default.createFile(atPath: url.path, contents: Data("# See config.example\n".utf8))
      }
    }
    // The file has no extension: open it in the default text editor.
    if let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) {
      NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    } else {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func openLog() {
    NSWorkspace.shared.open(LogFile.shared.url)
  }

  @objc private func quit() {
    log("quit from menu bar")
    // A clean exit: the login agent restarts only on a crash.
    NSApp.terminate(nil)
  }
}

/// Lets a Swift enum ride in `NSMenuItem.representedObject`.
private final class CommandBox {
  let command: Command
  init(_ command: Command) { self.command = command }
}
