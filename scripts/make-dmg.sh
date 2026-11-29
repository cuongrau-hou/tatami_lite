#!/bin/zsh
# Package TatamiLite as a drag-to-install disk image for sharing.
#
#   scripts/make-dmg.sh          → dist/TatamiLite-<version>.dmg
#
# The app is signed with the local self-signed identity, not an Apple
# Developer ID, so recipients must approve it once in System Settings ›
# Privacy & Security (see README › Install from a DMG).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
NAME="TatamiLite-$VERSION"
OUT="dist/$NAME.dmg"

if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  echo "warning: uncommitted changes; the DMG will not match a published commit (AGPL: ship matching source)" >&2
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
scripts/build-app.sh "$STAGE/TatamiLite.app"

# Volume contents: the app, a drop target, and the license notices AGPL
# requires to travel with the binary.
ln -s /Applications "$STAGE/Applications"
cp LICENSE "$STAGE/LICENSE.txt"
cp NOTICE.md "$STAGE/NOTICE.md"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
cat > "$STAGE/READ ME FIRST.txt" <<TXT
TatamiLite $VERSION (source commit $COMMIT)

1. Drag TatamiLite into the Applications folder.
2. Open it. macOS blocks the first launch because the app is not signed
   with an Apple Developer ID: open System Settings > Privacy & Security,
   scroll down and click "Open Anyway", then confirm.
3. Allow TatamiLite under Privacy & Security > Accessibility when asked.
4. Optional: menu bar icon > Start at Login.

Source code (AGPL-3.0-only): https://github.com/cuongrau-hou/tatami_lite
Based on Tatami by PangMo5 and contributors: https://github.com/PangMo5/Tatami
TXT

mkdir -p dist
rm -f "$OUT"
hdiutil create -volname "TatamiLite $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
echo "Created $OUT"
