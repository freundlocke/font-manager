#!/usr/bin/env bash
# Erzeugt Testschriften und führt alle Tests aus. Braucht nur die Command Line Tools und python3 mit fontTools.
set -euo pipefail
cd "$(dirname "$0")/.."
FIX="$PWD/.build/fixtures"
python3 scripts/make-fixtures.py "$FIX"
FW="$(xcode-select -p)/Library/Developer/Frameworks"
LIB="$(xcode-select -p)/Library/Developer/usr/lib"
ARGS=()
if [[ -d "$FW/Testing.framework" ]]; then
  # Das Zusatzmodul für Testing+Foundation fehlt in den Command Line Tools, deshalb abschalten
  ARGS=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc "$FW" -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB")
fi
FONT_FIXTURES="$FIX" swift test ${ARGS[@]+"${ARGS[@]}"} "$@"
