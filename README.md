# TatamiLite

> **Unofficial derivative of [Tatami](https://github.com/PangMo5/Tatami) by
> PangMo5 and contributors.** Not affiliated with or endorsed by the Tatami
> project — for the full-featured original, see its repository. Credits and
> license details are in [NOTICE.md](NOTICE.md).

A minimal BSP tiler derived from Tatami's every-Desktop mode. Every
native macOS Desktop on every display keeps its own layout; there are no
workspaces.

- New windows split the focused tile; closed windows give their space back.
- Drop a window on the middle of another to swap them (blue preview), or near
  one of its edges to split it on that side (green preview). Works across displays.
- Drag a shared edge to resize; the split ratio follows.
- A colored border outlines the focused window (configurable, or off).
- Dialogs, panels, fixed-size and "all Desktops" windows are left alone.
- A menu bar icon shows whether tiling runs (grid) or is paused, and offers
  pause/resume, balance, rotate, grow/shrink, float, the config and quit.

![Each new window splits the focused tile](docs/images/tiling.svg)

![Drag a window onto another to swap or split](docs/images/drag-drop.svg)

<p align="center"><img src="docs/images/menu-bar.svg" alt="TatamiLite menu bar menu" width="560"></p>

## Requirements

- macOS 14 (Sonoma) or later on Apple Silicon. Intel Macs are not supported.
- Swift 6 toolchain: Xcode 16+ or the Command Line Tools 16+
  (`xcode-select --install`). Xcode itself is optional. Check with
  `swift --version`.
- Tested on macOS 27 (Apple Silicon).
- Building from source (below) needs the Swift toolchain; installing from a
  DMG does not.

## Install from a DMG

1. Download `TatamiLite-<version>.dmg` from the Releases page, open it and
   drag **TatamiLite** onto **Applications**.
2. Open TatamiLite. macOS blocks the first launch because the app is not
   signed with an Apple Developer ID. Open **System Settings › Privacy &
   Security**, scroll down, click **Open Anyway** and confirm. This is needed
   once per downloaded version.
3. Allow **TatamiLite** under **Privacy & Security › Accessibility** when asked.
4. Optional: menu bar icon › **Start at Login**.

To uninstall, quit it from the menu bar, turn off Start at Login first if it
is on, and move the app to the Trash.

## Install from source

```sh
git clone https://github.com/cuongrau-hou/tatami_lite.git ~/TatamiLite
cd ~/TatamiLite
./install.sh --login    # build, install to ~/Applications/TatamiLite.app, start at login
./install.sh            # same, without the login item
./install.sh --uninstall
```

On first install the script creates a self-signed "Tatami Local Signing"
identity in the login keychain (macOS may ask for your password). Signing
with a stable identity keeps the Accessibility grant across rebuilds.

Grant Accessibility to **TatamiLite** when prompted. Quit any other tiler
(Tatami, yabai, ...) first — two tilers fight over the same windows.

## Configure

`~/.config/tatami-lite/config` is created from `config.example` on first
install and is never overwritten afterwards. Saving it reloads immediately.

## Default hotkeys

| Keys | Action |
| --- | --- |
| ctrl+alt+h/j/k/l | focus west/south/north/east |
| ctrl+alt+shift+h/j/k/l | swap with the neighbor |
| ctrl+alt+= / ctrl+alt+- | grow / shrink |
| ctrl+alt+r | rotate the parent split |
| ctrl+alt+0 | balance |
| ctrl+alt+f | toggle floating for the focused window |
| ctrl+alt+p | pause / resume tiling |
| ctrl+alt+shift+r | reload `~/.config/tatami-lite/config` |

## Troubleshooting

**Windows do not tile / nothing happens.** TatamiLite needs Accessibility
access. Open System Settings › Privacy & Security › Accessibility and turn
**TatamiLite** on. If it is already on but tiling still does not work, remove
it with the − button, then run `./install.sh --login` again and grant access
when asked.

**A hotkey does nothing.** Another app may already own that shortcut. The log
then shows `hotkey N could not be registered`. Pick other keys with `bind`
lines in `~/.config/tatami-lite/config` (see `config.example`). On non-US
keyboard layouts (JIS, AZERTY, QWERTZ) keys such as `=`, `-` and `0` may sit
elsewhere; bind letters instead.

**Windows jump or fight back.** Quit other window managers first: Tatami,
yabai, Amethyst, Rectangle/Magnet snapping, and turn off Stage Manager
(Control Center › Stage Manager). Two tilers move the same windows.

**Building fails with "Swift tools version 6.0".** The toolchain is too old;
install Xcode 16+ or run `softwareupdate --list` and install the latest
Command Line Tools.

**Looking at the log.** Logging is on unless `~/.config/tatami-lite/config`
says `log off`. Run `open ~/Library/Logs/tatami-lite.log` (Finder hides
`~/Library`). The log holds window ids and layout events only and is capped
at 1 MB. Crashes are written to
`~/Library/Logs/tatami-lite.crash.log`.

**Pausing or quitting.** Use the menu bar item, or `ctrl+alt+p` to pause.
`./install.sh --uninstall` removes the app and its login item.

## Make a DMG

```sh
scripts/make-dmg.sh       # → dist/TatamiLite-<version>.dmg
```

The version comes from `VERSION`. The DMG holds the app, an Applications
shortcut, `LICENSE.txt`, `NOTICE.md` and install notes. Build it from a
committed, pushed state: AGPL-3.0 requires the matching source to be
available to everyone who receives the DMG (the script warns about
uncommitted changes). The app is signed with this Mac's "Tatami Local
Signing" identity; keep signing releases with the same identity so users keep
their Accessibility grant across updates.

## Develop

```sh
swift build && swift test
swift run TatamiLite      # foreground; Ctrl-C to quit (grant Accessibility to your terminal)
```

## Credits & license

- Based on [Tatami](https://github.com/PangMo5/Tatami) — Copyright 2026
  PangMo5 and contributors, AGPL-3.0-only. Please support and star the
  original project.
- BSP tiling model adapted (via Tatami) from
  [yabai](https://github.com/koekeishiya/yabai) by koekeishiya, MIT License.
- Modifications by cuongrau; see [NOTICE.md](NOTICE.md) and the git history.

TatamiLite is free software under the [GNU AGPL v3.0 only](LICENSE), the same
license as Tatami. It comes with no warranty.
