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

# Build into a staging folder first, so a failed build leaves the installed
# app untouched and running.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
scripts/build-app.sh "$STAGE/TatamiLite.app"

stop
mkdir -p "$(dirname "$APP")"
rm -rf "$APP"
ditto "$STAGE/TatamiLite.app" "$APP"

# First install: start from the bundled config. Never overwrite an existing one.
CONFIG="$HOME/.config/tatami-lite/config"
if [[ ! -e "$CONFIG" ]]; then
  mkdir -p "$(dirname "$CONFIG")"
  cp config.example "$CONFIG"
  echo "Created $CONFIG from config.example"
fi

# Make Finder and System Settings pick up the (new) icon.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true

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
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/tatami-lite.crash.log</string>
</dict>
</plist>
EOF
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
  echo "Installed and started at login. Log: ~/Library/Logs/tatami-lite.log"
else
  open "$APP"
  echo "Installed to $APP and launched."
fi
