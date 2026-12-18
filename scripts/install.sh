#!/bin/bash
# Installiert die neueste Fassung des Font-Managers nach /Applications.
#   curl -fsSL https://raw.githubusercontent.com/freundlocke/font-manager/main/scripts/install.sh | bash
set -euo pipefail
repo="freundlocke/font-manager"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
echo "Lade Font-Manager …"
curl -fsSL -o "$tmp/Font-Manager.zip" "https://github.com/$repo/releases/latest/download/Font-Manager.zip"
curl -fsSL -o "$tmp/Font-Manager.zip.sha256" "https://github.com/$repo/releases/latest/download/Font-Manager.zip.sha256"
(cd "$tmp" && shasum -a 256 -c Font-Manager.zip.sha256)
ditto -x -k "$tmp/Font-Manager.zip" "$tmp/out"
rm -rf /Applications/Font-Manager.app
ditto "$tmp/out/Font-Manager.app" /Applications/Font-Manager.app
echo "Hinweis: Die App ist weder mit einem Apple-Zertifikat signiert noch notarisiert."
echo "Damit Gatekeeper sie nicht blockiert, entferne ich jetzt die Quarantäne-Markierung (xattr) von dieser App."
xattr -dr com.apple.quarantine /Applications/Font-Manager.app
echo "✓ Installiert: /Applications/Font-Manager.app"
