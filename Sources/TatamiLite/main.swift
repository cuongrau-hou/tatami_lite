import AppKit
import ApplicationServices

// tatami-lite: BSP tiling for every native Desktop of every display.
//
//   tatami-lite            run the tiler (foreground; Ctrl-C to quit)
//   tatami-lite --help     show usage

let arguments = CommandLine.arguments.dropFirst()
if arguments.contains("--help") || arguments.contains("-h") {
  print("""
  tatami-lite — automatic BSP tiling on every macOS Desktop

  Usage: tatami-lite

  Config: ~/.config/tatami-lite/config (optional)
    gap_inner 8
    gap_outer 8
    float com.apple.systempreferences
    log off                         # stop writing ~/Library/Logs/tatami-lite.log
    bind ctrl+alt+h focus west      # focus|swap west|east|north|south
    bind ctrl+alt+r rotate          # grow shrink rotate balance float pause reload

  Mouse: drop a window on another to swap; on another display to move it;
         drag an edge to resize.
  """)
  exit(0)
}

// Apply `log off` before the first log line below (Manager reloads the
// config and reports invalid lines itself).
_ = Config.load(report: false)

// One instance only: a login item and the install.sh LaunchAgent (or a
// second launch from Finder) must not run two tilers at once.
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id)
     .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })
{
  log("another TatamiLite is already running; exiting")
  exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
StatusMenu.shared.install()

let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
if AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) {
  Manager.shared.start()
} else {
  log("waiting for Accessibility permission (System Settings › Privacy & Security › Accessibility)")
  // TCC posts no notification when access is granted; poll until it is.
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { timer in
    guard AXIsProcessTrusted() else { return }
    timer.invalidate()
    Manager.shared.start()
  }
}

app.run()
