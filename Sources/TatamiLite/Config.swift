import AppKit
import Carbon
import Foundation

// MARK: - Command

enum Command: Equatable {
  case focus(Direction)
  case swap(Direction)
  case grow
  case shrink
  case rotate
  case balance
  case toggleFloat
  case togglePause
  case reload

  init?(_ words: [String]) {
    switch words.first {
    case "focus": guard let d = words.dropFirst().first.flatMap(Direction.init(rawValue:)) else { return nil }; self = .focus(d)
    case "swap": guard let d = words.dropFirst().first.flatMap(Direction.init(rawValue:)) else { return nil }; self = .swap(d)
    case "grow": self = .grow
    case "shrink": self = .shrink
    case "rotate": self = .rotate
    case "balance": self = .balance
    case "float": self = .toggleFloat
    case "pause": self = .togglePause
    case "reload": self = .reload
    default: return nil
    }
  }
}

// MARK: - HotKey

struct HotKey: Equatable {
  var keyCode: UInt32
  var modifiers: UInt32

  /// Parses `ctrl+alt+h`, `cmd+shift+left`, ...
  init?(_ spec: String) {
    var mods: UInt32 = 0
    var key: UInt32?
    for part in spec.lowercased().split(separator: "+").map(String.init) {
      switch part {
      case "ctrl", "control": mods |= UInt32(controlKey)
      case "alt", "opt", "option": mods |= UInt32(optionKey)
      case "shift": mods |= UInt32(shiftKey)
      case "cmd", "command": mods |= UInt32(cmdKey)
      default: key = HotKey.keyCodes[part]
      }
    }
    guard let key else { return nil }
    keyCode = key
    modifiers = mods
  }

  /// ANSI key codes.
  static let keyCodes: [String: UInt32] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
    "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
    "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38,
    "k": 40, ";": 41, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48,
    "space": 49, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
  ]
}

// MARK: - Config

struct Config {
  var gapInner: CGFloat = 8
  var gapOuter: CGFloat = 8
  /// Outline around the focused window; width 0 turns it off.
  var borderWidth: CGFloat = 3
  var borderColor = NSColor(hex: "#4C9AFF")!
  /// Corner radius of the window the border follows.
  var borderRadius: CGFloat = 12
  /// Bundle identifiers whose windows never tile.
  var floatingApps: Set<String> = []
  /// `log off` stops writing ~/Library/Logs/tatami-lite.log.
  var logging = true
  var bindings: [(HotKey, Command)] = Config.defaultBindings

  static let path = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/tatami-lite/config")

  static let defaultBindings: [(HotKey, Command)] = [
    ("ctrl+alt+h", "focus west"), ("ctrl+alt+l", "focus east"),
    ("ctrl+alt+k", "focus north"), ("ctrl+alt+j", "focus south"),
    ("ctrl+alt+shift+h", "swap west"), ("ctrl+alt+shift+l", "swap east"),
    ("ctrl+alt+shift+k", "swap north"), ("ctrl+alt+shift+j", "swap south"),
    ("ctrl+alt+=", "grow"), ("ctrl+alt+-", "shrink"),
    ("ctrl+alt+r", "rotate"), ("ctrl+alt+0", "balance"),
    ("ctrl+alt+f", "float"), ("ctrl+alt+p", "pause"),
    ("ctrl+alt+shift+r", "reload"),
  ].compactMap { key, command in
    guard let hk = HotKey(key), let cmd = Command(command.split(separator: " ").map(String.init)) else { return nil }
    return (hk, cmd)
  }

  /// Strip a trailing comment. A comment starts at a `#` that begins the line
  /// or stands alone (`gap 3  # note`); `#44D62C` is a value, not a comment.
  static func stripComment(_ line: String) -> String {
    let chars = Array(line)
    for i in chars.indices where chars[i] == "#" {
      let startsLine = chars[..<i].allSatisfy(\.isWhitespace)
      let spaceBefore = i == 0 || chars[i - 1].isWhitespace
      let spaceAfter = i + 1 == chars.count || chars[i + 1].isWhitespace
      if startsLine || (spaceBefore && spaceAfter) { return String(chars[..<i]) }
    }
    return line
  }

  /// Missing file → defaults. Invalid lines are reported and skipped.
  /// Also applies the `log` setting, before reporting, so `log off` silences
  /// the report too.
  static func load(report: Bool = true) -> Config {
    var config = Config()
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      loggingEnabled = config.logging
      return config
    }
    var custom = [(HotKey, Command)]()
    var ignored = [String]()
    for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let line = Config.stripComment(String(raw))
      let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
      guard let head = words.first else { continue }
      switch head {
      case "gap_inner": if let v = words.dropFirst().first.flatMap(Double.init) { config.gapInner = max(0, v); continue }
      case "gap_outer": if let v = words.dropFirst().first.flatMap(Double.init) { config.gapOuter = max(0, v); continue }
      case "border_width": if let v = words.dropFirst().first.flatMap(Double.init) { config.borderWidth = max(0, v); continue }
      case "border_radius": if let v = words.dropFirst().first.flatMap(Double.init) { config.borderRadius = max(0, v); continue }
      case "border_color": if let c = words.dropFirst().first.flatMap(NSColor.init(hex:)) { config.borderColor = c; continue }
      case "float": if words.count == 2 { config.floatingApps.insert(words[1]); continue }
      case "log":
        if words.count == 2, words[1] == "on" || words[1] == "off" { config.logging = words[1] == "on"; continue }
      case "bind":
        if words.count >= 3, let hk = HotKey(words[1]), let cmd = Command(Array(words.dropFirst(2))) {
          custom.append((hk, cmd))
          continue
        }
      default: break
      }
      ignored.append("config line \(index + 1) ignored: \(line)")
    }
    // Any `bind` line replaces the whole default keymap.
    if !custom.isEmpty { config.bindings = custom }
    loggingEnabled = config.logging
    if report { ignored.forEach(log) }
    return config
  }
}

// MARK: - HotKeyCenter

/// Global hotkeys through Carbon (no Accessibility input monitoring needed).
final class HotKeyCenter {
  static let shared = HotKeyCenter()

  private var refs = [EventHotKeyRef]()
  private var commands = [UInt32: Command]()
  var handler: ((Command) -> Void)?

  private init() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
      var id = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &id)
      if let command = HotKeyCenter.shared.commands[id.id] {
        HotKeyCenter.shared.handler?(command)
      }
      return noErr
    }, 1, &spec, nil, nil)
  }

  func register(_ bindings: [(HotKey, Command)]) {
    refs.forEach { UnregisterEventHotKey($0) }
    refs.removeAll()
    commands.removeAll()
    for (index, (key, command)) in bindings.enumerated() {
      var ref: EventHotKeyRef?
      let id = EventHotKeyID(signature: OSType(0x544C_4954), id: UInt32(index + 1)) // 'TLIT'
      if RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
        refs.append(ref)
        commands[id.id] = command
      } else {
        log("hotkey \(index + 1) could not be registered (already used by another app?)")
      }
    }
  }
}

// MARK: - Log

/// Append-only log at ~/Library/Logs/tatami-lite.log, capped in size: once it
/// grows past `limit`, only the newest `keep` bytes are retained.
final class LogFile {
  static let shared = LogFile(
    url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/tatami-lite.log")
  )

  let url: URL
  let limit: UInt64
  let keep: Int
  private var handle: FileHandle?
  private var size: UInt64 = 0

  init(url: URL, limit: UInt64 = 1_000_000, keep: Int = 256_000) {
    self.url = url
    self.limit = limit
    self.keep = keep
    open()
  }

  func write(_ line: Data) {
    handle?.write(line)
    size += UInt64(line.count)
    if size > limit { trim() }
  }

  private func open() {
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    handle = try? FileHandle(forWritingTo: url)
    size = (try? handle?.seekToEnd()) ?? 0
    if size > limit { trim() }
  }

  /// Keep the newest `keep` bytes, starting at a line boundary, and replace
  /// the file atomically so a crash mid-trim cannot lose the whole log.
  private func trim() {
    try? handle?.close()
    handle = nil
    if let data = try? Data(contentsOf: url) {
      var tail = data.suffix(keep)
      if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) {
        tail = tail[tail.index(after: newline)...]
      }
      try? Data(tail).write(to: url, options: .atomic)
    }
    handle = try? FileHandle(forWritingTo: url)
    size = (try? handle?.seekToEnd()) ?? 0
  }
}

/// Set from the config's `log on|off`; when false nothing is written and the
/// log file is never opened.
var loggingEnabled = true

/// Appends to the log file (and stderr when run from a terminal).
func log(_ message: String) {
  guard loggingEnabled else { return }
  let line = Data("\(Date().formatted(.iso8601)) \(message)\n".utf8)
  LogFile.shared.write(line)
  if isatty(STDERR_FILENO) != 0 { FileHandle.standardError.write(line) }
}
