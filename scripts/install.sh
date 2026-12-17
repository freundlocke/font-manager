#!/bin/zsh
# Installiert oder aktualisiert Font-Manager. Bibliothek, Tags und Sets bleiben erhalten.
#   curl -fsSL https://raw.githubusercontent.com/<konto>/<repo>/main/scripts/install.sh | zsh
set -euo pipefail
BASE="${FONTMANAGER_BASE:?Adresse des Releases fehlt (wird mit dem Repository festgelegt)}"
TARGET="${FONTMANAGER_DIR:-/Applications}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]] || { echo "Braucht macOS 26 oder neuer." >&2; exit 1 }
curl -fsSL "$BASE/Font-Manager.zip" -o "$TMP/Font-Manager.zip"
curl -fsSL "$BASE/Font-Manager.zip.sha256" -o "$TMP/Font-Manager.zip.sha256"
(cd "$TMP" && shasum -a 256 -c Font-Manager.zip.sha256)
ditto -x -k "$TMP/Font-Manager.zip" "$TMP/neu"
codesign --verify --strict "$TMP/neu/Font-Manager.app"
APP="$TARGET/Font-Manager.app"
if pgrep -f "$APP/Contents/MacOS/Font-Manager" >/dev/null; then
  osascript -e 'tell application id "io.github.freundlocke.fontmanager" to quit' || true
  for _ in {1..20}; do pgrep -f "$APP/Contents/MacOS/Font-Manager" >/dev/null || break; sleep 0.5; done
fi
mkdir -p "$TARGET"
[[ -d "$APP" ]] && mv "$APP" "$TMP/alt"
ditto "$TMP/neu/Font-Manager.app" "$APP"
echo "✓ Installiert: $APP ($(defaults read "$APP/Contents/Info" CFBundleShortVersionString))"
