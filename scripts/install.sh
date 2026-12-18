#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC=""
APP_DEST="/Applications/Castor.app"
OPEN_ONBOARD=true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      APP_SRC="$2"
      shift 2
      ;;
    --no-open)
      OPEN_ONBOARD=false
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Usage: $0 [--app <path/to/Castor.app>] [--no-open]" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$APP_SRC" ]]; then
  "$ROOT_DIR/scripts/build-app.sh" "$ROOT_DIR/dist/Castor.app"
  APP_SRC="$ROOT_DIR/dist/Castor.app"
fi

if [[ ! -d "$APP_SRC" ]]; then
  echo "Error: Castor.app not found at $APP_SRC" >&2
  exit 1
fi

echo "Installing Castor.app to $APP_DEST..."
rm -rf "$APP_DEST"
ditto "$APP_SRC" "$APP_DEST"

BIN_DIR="$HOME/.local/bin"
mkdir -p "$BIN_DIR"
ln -sfn "$APP_DEST/Contents/MacOS/castor" "$BIN_DIR/castor"
echo "Linked CLI at $BIN_DIR/castor -> $APP_DEST/Contents/MacOS/castor"

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    echo "Note: add '$BIN_DIR' to your PATH to invoke \`castor\` from any shell."
    ;;
esac

if [[ "$OPEN_ONBOARD" == true ]]; then
  echo "Opening Castor setup window..."
  open "$APP_DEST"
fi
