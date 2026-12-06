#!/usr/bin/env bash
set -euo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$PWD"

# Stable local code signature. macOS ties privacy permissions (Accessibility, Screen Recording…)
# to the signature; an ad-hoc one changes with every build, so permissions would get lost.
# A self-signed identity in its own keychain (~/.local-codesign, shared by all pet projects)
# keeps them across rebuilds. Falls back to ad-hoc signing if anything goes wrong.
sign_app() {
  local app="$1"
  local dir="$HOME/.local-codesign"
  local kc="$dir/signing.keychain-db"
  local name="Local Pet Projects Signing"
  local pass="local-codesign"
  if [ ! -f "$kc" ]; then
    echo "==> Creating local signing identity in $kc"
    mkdir -p "$dir"
    local tmp; tmp="$(mktemp -d)"
    cat > "$tmp/cert.cnf" <<EOF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$name
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 7300 \
      -config "$tmp/cert.cnf" >/dev/null 2>&1 &&
    { openssl pkcs12 -export -legacy -out "$tmp/id.p12" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -passout pass:"$pass" 2>/dev/null ||
      openssl pkcs12 -export -out "$tmp/id.p12" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -passout pass:"$pass"; } &&
    security create-keychain -p "$pass" "$kc" &&
    security set-keychain-settings "$kc" &&
    security import "$tmp/id.p12" -k "$kc" -P "$pass" -T /usr/bin/codesign >/dev/null &&
    security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$kc" >/dev/null
    rm -rf "$tmp"
  fi
  if security unlock-keychain -p "$pass" "$kc" 2>/dev/null &&
     codesign --force --keychain "$kc" --sign "$name" "$app" 2>/dev/null; then
    echo "Signed with \"$name\""
  else
    echo "warning: local signing identity unavailable, signing ad-hoc (permissions may reset after rebuild)" >&2
    codesign --force --sign - "$app"
  fi
}

INSTALL=0
RUN=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --run) RUN=1 ;;
    -h|--help) echo "Usage: scripts/build.sh [--install] [--run]"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

APP="$ROOT/build/DropShelf.app"
CONTENTS="$APP/Contents"

echo "==> swift build -c release"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN_DIR/DropShelf" "$CONTENTS/MacOS/DropShelf"

# Icon (cached in build/AppIcon.icns)
HAS_ICON=0
ICON_CACHE="$ROOT/build/AppIcon.icns"
if [[ ! -f "$ICON_CACHE" ]]; then
  echo "==> Generating icon"
  if ! swift "$ROOT/scripts/make-icon.swift" "$ICON_CACHE"; then
    echo "warning: icon generation failed, continuing without an icon" >&2
    rm -f "$ICON_CACHE"
  fi
fi
if [[ -f "$ICON_CACHE" ]]; then
  cp "$ICON_CACHE" "$CONTENTS/Resources/AppIcon.icns"
  HAS_ICON=1
fi

ICON_ENTRY=""
if [[ "$HAS_ICON" == 1 ]]; then
  ICON_ENTRY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.dropshelf</string>
    <key>CFBundleName</key>
    <string>DropShelf</string>
    <key>CFBundleDisplayName</key>
    <string>DropShelf</string>
    <key>CFBundleExecutable</key>
    <string>DropShelf</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
${ICON_ENTRY}
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026. Personal use.</string>
</dict>
</plist>
PLIST

echo "==> Signing"
sign_app "$APP"

if [[ "$INSTALL" == 1 ]]; then
  echo "==> Installing to ~/Applications"
  pkill -x DropShelf || true
  sleep 0.5
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/DropShelf.app"
  cp -R "$APP" "$HOME/Applications/DropShelf.app"
  open "$HOME/Applications/DropShelf.app"
  echo "Installed and launched: $HOME/Applications/DropShelf.app"
elif [[ "$RUN" == 1 ]]; then
  pkill -x DropShelf || true
  sleep 0.5
  open "$APP"
  echo "Launched: $APP"
else
  echo "Built: $APP"
  echo "Run with:  open \"$APP\""
  echo "Or install: ./scripts/build.sh --install"
fi
