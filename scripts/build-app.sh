#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${CASTOR_VERSION:-0.1.4}"
OUT_APP="${1:-$ROOT_DIR/dist/Castor.app}"
if [[ -n "${CASTOR_SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$CASTOR_SIGN_IDENTITY"
else
  DEV_ID_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/"Developer ID Application:/{print $2; exit}' || true)"
  if [[ -n "$DEV_ID_IDENTITY" ]]; then
    SIGN_IDENTITY="$DEV_ID_IDENTITY"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"Castor Local Dev"'; then
    SIGN_IDENTITY="Castor Local Dev"
  else
    SIGN_IDENTITY="-"
  fi
fi

cd "$ROOT_DIR"

if [[ ! -f "$ROOT_DIR/assets/AppIcon.icns" ]]; then
  echo "AppIcon.icns missing; running scripts/make-icns.sh..."
  "$ROOT_DIR/scripts/make-icns.sh"
fi

echo "Building Castor release binary..."
swift build -c release

RELEASE_BIN="$ROOT_DIR/.build/release/castor"
if [[ ! -x "$RELEASE_BIN" ]]; then
  echo "Error: release binary not found at $RELEASE_BIN" >&2
  exit 1
fi

rm -rf "$OUT_APP"
mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources/skills"

cp "$RELEASE_BIN" "$OUT_APP/Contents/MacOS/castor"
chmod 755 "$OUT_APP/Contents/MacOS/castor"

cp "$ROOT_DIR/assets/AppIcon.icns" "$OUT_APP/Contents/Resources/AppIcon.icns"
if [[ -f "$ROOT_DIR/assets/castor-icon-squircle.png" ]]; then
  cp "$ROOT_DIR/assets/castor-icon-squircle.png" "$OUT_APP/Contents/Resources/castor-icon-squircle.png"
fi

cp -R "$ROOT_DIR/skills/castor-host" "$OUT_APP/Contents/Resources/skills/"
cp -R "$ROOT_DIR/skills/castor-worker" "$OUT_APP/Contents/Resources/skills/"

cat > "$OUT_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh_CN</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>Castor</string>
    <key>CFBundleExecutable</key>
    <string>castor</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.castor.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Castor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "Signing $OUT_APP with identity '$SIGN_IDENTITY'..."
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign "-" "$OUT_APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$OUT_APP/Contents/MacOS/castor"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$OUT_APP"
fi
codesign --verify --deep --strict --verbose=2 "$OUT_APP"
codesign -dr - "$OUT_APP"

echo "Built and verified $OUT_APP"
