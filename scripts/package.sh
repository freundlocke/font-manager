#!/bin/zsh
# Baut die App und packt sie mit Prüfsumme für ein GitHub-Release. Lädt nichts hoch.
set -euo pipefail
cd "${0:A:h}/.."
scripts/check-repo.sh
scripts/build-app.sh
# Kein Schlüssel in der veröffentlichten App (10.5)
if grep -raqE 'AIza[0-9A-Za-z_-]{20,}' dist/Font-Manager.app; then echo "✗ API-Schlüssel in der App"; exit 1; fi
ditto -c -k --keepParent dist/Font-Manager.app dist/Font-Manager.zip
(cd dist && shasum -a 256 Font-Manager.zip > Font-Manager.zip.sha256 && cat Font-Manager.zip.sha256)
