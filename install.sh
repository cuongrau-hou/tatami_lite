#!/bin/zsh
# Build tatami-lite, wrap it in a UI-less app bundle, sign it, and install it.
#
#   ./install.sh            build + install to ~/Applications/TatamiLite.app
#   ./install.sh --login    also start it at login (LaunchAgent)
#   ./install.sh --uninstall
set -euo pipefail

APP="$HOME/Applications/TatamiLite.app"
BUNDLE_ID="dev.local.tatami-lite"
AGENT="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
# Signing with a fixed identity keeps the Accessibility grant across rebuilds.
IDENTITY="${CODESIGN_IDENTITY:-Tatami Local Signing}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"

stop() {
  launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
  pkill -x TatamiLite 2>/dev/null || true
}

if [[ "${1:-}" == "--uninstall" ]]; then
  stop
  rm -f "$AGENT"
  rm -rf "$APP"
  echo "Uninstalled. Remove TatamiLite from System Settings › Privacy & Security › Accessibility if listed."
  exit 0
fi

swift build -c release
BIN="$(swift build -c release --show-bin-path)/TatamiLite"

stop
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/TatamiLite"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>TatamiLite</string>
  <key>CFBundleExecutable</key><string>TatamiLite</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --timestamp=none "$APP"
else
  echo "warning: identity '$IDENTITY' not found; ad-hoc signing (Accessibility must be re-granted after each build)"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi

if [[ "${1:-}" == "--login" ]]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$BUNDLE_ID</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/TatamiLite</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/tatami-lite.log</string>
</dict>
</plist>
EOF
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
  echo "Installed and started at login. Log: ~/Library/Logs/tatami-lite.log"
else
  open "$APP"
  echo "Installed to $APP and launched."
fi
