#!/bin/zsh
# Baut die App und packt sie mit Prüfsumme für ein GitHub-Release. Lädt nichts hoch.
set -euo pipefail
cd "${0:A:h}/.."
scripts/check-repo.sh
scripts/build-app.sh
ditto -c -k --keepParent dist/Font-Manager.app dist/Font-Manager.zip
(cd dist && shasum -a 256 Font-Manager.zip > Font-Manager.zip.sha256 && cat Font-Manager.zip.sha256)
