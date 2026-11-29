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
# Command Line Tools are enough; prefer Xcode's toolchain when installed.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift not found. Install the Command Line Tools: xcode-select --install" >&2
  exit 1
fi
cd "$(dirname "$0")"

# Create a self-signed code-signing identity in the login keychain, once per
# Mac. Without a stable identity every rebuild looks like a new app to macOS
# and silently loses its Accessibility grant.
ensure_identity() {
  security find-identity -p codesigning | grep -q "\"$IDENTITY\"" && return 0
  [[ "$IDENTITY" == "Tatami Local Signing" ]] || return 1
  echo "Creating local signing identity '$IDENTITY' (login keychain; macOS may ask for your password)..."
  local dir; dir="$(mktemp -d)"
  cat > "$dir/ext.cnf" <<'CNF'
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = Tatami Local Signing
OU = LOCALDEV
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  local pass; pass="$(uuidgen)"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$dir/key.pem" -out "$dir/cert.pem" -config "$dir/ext.cnf" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" \
    -out "$dir/id.p12" -passout "pass:$pass" -name "$IDENTITY" 2>/dev/null
  security import "$dir/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$pass" -T /usr/bin/codesign >/dev/null
  rm -rf "$dir"
}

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
# App icon, shown in System Settings (Accessibility) and Finder.
# Regenerate with: swift scripts/make-icon.swift Resources/AppIcon.icns
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>TatamiLite</string>
  <key>CFBundleExecutable</key><string>TatamiLite</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

if ensure_identity; then
  codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --timestamp=none "$APP"
else
  echo "warning: identity '$IDENTITY' not found; ad-hoc signing (Accessibility must be re-granted after each build)"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi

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
