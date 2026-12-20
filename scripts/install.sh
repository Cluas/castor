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

OLD_DR=""
OLD_CDHASH=""
if [[ -d "$APP_DEST" ]]; then
  OLD_DR="$(codesign -dr - "$APP_DEST" 2>&1 | awk '/designated =>/{print; exit}' || true)"
  OLD_CDHASH="$(codesign -dvvv "$APP_DEST" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}' || true)"
fi
NEW_DR="$(codesign -dr - "$APP_SRC" 2>&1 | awk '/designated =>/{print; exit}' || true)"
NEW_CDHASH="$(codesign -dvvv "$APP_SRC" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}' || true)"
IS_ADHOC=false
if codesign -dvv "$APP_SRC" 2>&1 | grep -q "Signature=adhoc"; then
  IS_ADHOC=true
fi

echo "Installing Castor.app to $APP_DEST..."
pkill -f "^/Applications/Castor\.app/Contents/MacOS/castor$" >/dev/null 2>&1 || true
sleep 0.2
rm -rf "$APP_DEST"
ditto "$APP_SRC" "$APP_DEST"

BIN_DIR="$HOME/.local/bin"
mkdir -p "$BIN_DIR"
ln -sfn "$APP_DEST/Contents/MacOS/castor" "$BIN_DIR/castor"
echo "Linked CLI at $BIN_DIR/castor -> $APP_DEST/Contents/MacOS/castor"

SHOULD_RESET_TCC=false
if [[ -n "$OLD_DR" && -n "$NEW_DR" ]]; then
  if [[ "$OLD_DR" != "$NEW_DR" ]]; then
    SHOULD_RESET_TCC=true
  fi
elif [[ "$IS_ADHOC" == true && "$OLD_CDHASH" != "$NEW_CDHASH" ]]; then
  SHOULD_RESET_TCC=true
fi

if [[ "$SHOULD_RESET_TCC" == true ]]; then
  echo "Detected updated code-signing identity (Designated Requirement changed); resetting stale Accessibility TCC entry for dev.castor.app..."
  if TCC_OUTPUT="$(/usr/bin/tccutil reset Accessibility dev.castor.app 2>&1)"; then
    echo "Reset stale Accessibility TCC entry for dev.castor.app.${TCC_OUTPUT:+ ($TCC_OUTPUT)}"
  else
    echo "Warning: could not automatically reset Accessibility TCC entry${TCC_OUTPUT:+ ($TCC_OUTPUT)}." >&2
    echo "In System Settings → Privacy & Security → Accessibility, select Castor, click '−' to remove it, then drag Castor.app back in." >&2
  fi
fi

UID_NUM="$(id -u)"
if launchctl print "gui/${UID_NUM}/dev.castor.daemon" >/dev/null 2>&1; then
  echo "Restarting LaunchAgent dev.castor.daemon with updated binary..."
  launchctl kickstart -k "gui/${UID_NUM}/dev.castor.daemon" >/dev/null 2>&1 || true
fi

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
