#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${CASTOR_VERSION:-0.1.0}"
ARCH="$(uname -m)"
APP_PATH="$ROOT_DIR/dist/Castor.app"
DMG_PATH="$ROOT_DIR/dist/Castor-${VERSION}-${ARCH}.dmg"

"$ROOT_DIR/scripts/build-app.sh" "$APP_PATH"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP_PATH" "$STAGE_DIR/Castor.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "Castor ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

echo "Created $DMG_PATH"
shasum -a 256 "$DMG_PATH"
