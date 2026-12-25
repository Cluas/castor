#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${CASTOR_VERSION:-0.1.8}"
ARCH="$(uname -m)"
APP_PATH="$ROOT_DIR/dist/Castor.app"
DMG_PATH="$ROOT_DIR/dist/Castor-${VERSION}-${ARCH}.dmg"

"$ROOT_DIR/scripts/build-app.sh" "$APP_PATH"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

if [[ "${CASTOR_NOTARIZE:-0}" == "1" ]]; then
  if [[ -z "${APPLE_NOTARY_KEY_PATH:-}" || -z "${APPLE_NOTARY_KEY_ID:-}" || -z "${APPLE_NOTARY_ISSUER_ID:-}" || ! -f "$APPLE_NOTARY_KEY_PATH" ]]; then
    echo "Error: CASTOR_NOTARIZE=1 requires valid APPLE_NOTARY_KEY_PATH, APPLE_NOTARY_KEY_ID, and APPLE_NOTARY_ISSUER_ID." >&2
    exit 1
  fi
  APP_ZIP="$STAGE_DIR/Castor.zip"
  echo "Submitting Castor.app for Apple notarization..."
  ditto -c -k --keepParent "$APP_PATH" "$APP_ZIP"
  xcrun notarytool submit "$APP_ZIP" \
    --key "$APPLE_NOTARY_KEY_PATH" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --wait
  rm -f "$APP_ZIP"
  xcrun stapler staple "$APP_PATH"
  xcrun stapler validate "$APP_PATH"
  spctl --assess --type execute --verbose=4 "$APP_PATH"
fi

ditto "$APP_PATH" "$STAGE_DIR/Castor.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "Castor ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

DMG_SIGN_IDENTITY=""
if [[ -n "${CASTOR_SIGN_IDENTITY:-}" && "${CASTOR_SIGN_IDENTITY:-}" != "-" ]]; then
  DMG_SIGN_IDENTITY="$CASTOR_SIGN_IDENTITY"
elif ! codesign -dvv "$APP_PATH" 2>&1 | grep -q "Signature=adhoc"; then
  DMG_SIGN_IDENTITY="$(codesign -dvv "$APP_PATH" 2>&1 | awk -F= '/^Authority=/{print $2; exit}' || true)"
fi

if [[ -n "$DMG_SIGN_IDENTITY" ]]; then
  echo "Signing DMG with identity '$DMG_SIGN_IDENTITY'..."
  codesign --force --timestamp --sign "$DMG_SIGN_IDENTITY" "$DMG_PATH"
  codesign --verify --verbose=2 "$DMG_PATH"
fi

if [[ "${CASTOR_NOTARIZE:-0}" == "1" ]]; then
  echo "Submitting $DMG_PATH for Apple notarization..."
  xcrun notarytool submit "$DMG_PATH" \
    --key "$APPLE_NOTARY_KEY_PATH" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

echo "Created $DMG_PATH"
shasum -a 256 "$DMG_PATH"
