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
  pause/resume, balance, rotate, grow/shrink, float, the config, the log and quit.

## Install

Requires only the Command Line Tools (`xcode-select --install`); Xcode is
optional.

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
