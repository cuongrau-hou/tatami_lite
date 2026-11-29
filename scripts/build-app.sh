#!/bin/zsh
# Build TatamiLite and wrap it in a signed, UI-less app bundle.
#
#   scripts/build-app.sh <path/to/TatamiLite.app>
#
# Used by install.sh (local install) and scripts/make-dmg.sh (distribution).
# Signs with a stable self-signed identity, created once per Mac, so macOS
# keeps the Accessibility grant across rebuilds and updates.
set -euo pipefail

APP="${1:?usage: build-app.sh <path/to/TatamiLite.app>}"
BUNDLE_ID="dev.local.tatami-lite"
IDENTITY="${CODESIGN_IDENTITY:-Tatami Local Signing}"
# Command Line Tools are enough; prefer Xcode's toolchain when installed.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift not found. Install the Command Line Tools: xcode-select --install" >&2
  exit 1
fi
cd "$(dirname "$0")/.."
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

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

swift build -c release
BIN="$(swift build -c release --show-bin-path)/TatamiLite"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TatamiLite"
# App icon, shown in System Settings (Accessibility) and Finder.
# Regenerate with: swift scripts/make-icon.swift Resources/AppIcon.icns
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Starting point for ~/.config/tatami-lite/config ("Open Config" copies it).
cp config.example "$APP/Contents/Resources/config.example"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>TatamiLite</string>
  <key>CFBundleExecutable</key><string>TatamiLite</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

if ensure_identity; then
  codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --timestamp=none "$APP"
else
  echo "warning: identity '$IDENTITY' not found; ad-hoc signing (Accessibility must be re-granted after each build)"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
echo "Built $APP ($VERSION, build $BUILD)"
