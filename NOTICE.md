# Notice

TatamiLite is a modified version of **[Tatami]** by **PangMo5 and
contributors** (Copyright 2026 PangMo5 and contributors), licensed under
[AGPL-3.0-only](LICENSE). TatamiLite is distributed under the same license.

TatamiLite is an unofficial, independent derivative. It is not affiliated
with, endorsed by, or supported by the Tatami project or its authors. Please
report TatamiLite issues to this repository, not to Tatami.

## Modifications

Modified by cuongrau, starting 2026-11-28 (see the git history of this
repository for every change):

- Reduced Tatami to its every-Desktop BSP tiling mode as a small,
  dependency-free Swift package; workspaces and the settings UI are not
  included.
- Added `install.sh` (build, self-signed signing, login agent), a size-capped
  log file, a focus border, drop previews and edge drop zones.
- Added a menu bar item and a new app icon (`scripts/make-icon.swift`); these
  are original artwork, not Tatami's branding.
- Reworked window detection so tiles update when apps launch, quit, or close
  windows, and dialogs that spill off a display are handled.

## Prior work credited by Tatami

Tatami's [NOTICE](https://github.com/PangMo5/Tatami/blob/main/NOTICE.md)
credits the following, which therefore also apply to TatamiLite:

- The window-tiling model and its BSP operations are adapted from [yabai] by
  koekeishiya (MIT License); its copyright notice is reproduced below.
- Tatami's virtual workspace-switching concept is inspired by [FlashSpace] by
  Wojciech Kulik (GPL-3.0), reimplemented rather than copied. TatamiLite does
  not include workspaces.

TatamiLite is not affiliated with yabai, FlashSpace, or their authors.

TatamiLite has no third-party package dependencies, so Tatami's
`THIRD_PARTY_NOTICES.md` (notices for Tatami's own package dependencies) does
not apply to it.

## yabai (MIT License)

```
MIT License

Copyright (c) 2019 Åsmund Vikane

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

[Tatami]: https://github.com/PangMo5/Tatami
[yabai]: https://github.com/koekeishiya/yabai
[FlashSpace]: https://github.com/wojciech-kulik/FlashSpace
