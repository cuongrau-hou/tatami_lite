# TatamiLite

A minimal, UI-less BSP tiler derived from Tatami's every-Desktop mode. Every
native macOS Desktop on every display keeps its own layout; there are no
workspaces.

- New windows split the focused tile; closed windows give their space back.
- Drop a window on the middle of another to swap them (blue preview), or near
  one of its edges to split it on that side (green preview). Works across displays.
- Drag a shared edge to resize; the split ratio follows.
- A colored border outlines the focused window (configurable, or off).
- Dialogs, panels, fixed-size and "all Desktops" windows are left alone.

## Install

Requires Xcode (any Swift 6 toolchain).

```sh
./install.sh            # build, install to ~/Applications/TatamiLite.app, launch
./install.sh --login    # same, and start automatically at login
./install.sh --uninstall
```

Grant Accessibility to **TatamiLite** when prompted. Quit any other tiler
(Tatami, yabai, ...) first — two tilers fight over the same windows.

## Configure

Optional: copy `config.example` to `~/.config/tatami-lite/config`.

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

License: AGPL-3.0-only (derived from Tatami).
