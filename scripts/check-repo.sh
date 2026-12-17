#!/usr/bin/env bash
# Prüft, dass keine Schriften, Schlüssel, Dokumente oder persönlichen Pfade ins Repository geraten.
#   scripts/check-repo.sh            prüft alle versionierten und vorgemerkten Dateien
#   scripts/check-repo.sh --history  prüft zusätzlich den ganzen Git-Verlauf auf Dateinamen
set -euo pipefail
cd "$(dirname "$0")/.."
fail=0
bad_ext='\.(otf|ttf|ttc|otc|dfont|woff2?|indd|ai|psd|afdesign|afpub|pages|p12|pem|key|keychain-db|sqlite[^/]*)$'

files="$(git ls-files --cached)"
if hits="$(grep -iE "$bad_ext" <<<"$files")"; then echo "✗ verbotene Dateitypen:"; echo "$hits"; fail=1; fi

while IFS= read -r f; do
  [[ -f "$f" ]] || continue
  # Dateikennung prüfen, damit umbenannte Schriften auffallen
  magic="$(head -c 4 "$f" | xxd -p)"
  case "$magic" in
    00010000|4f54544f|74746366|774f4646|774f4632|74727565) echo "✗ Schriftdatei: $f"; fail=1 ;;
  esac
  [[ "$f" == scripts/check-repo.sh ]] && continue
  if grep -nEI '/Users/[a-z]|AIza[0-9A-Za-z_-]{20,}|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{20,}|SynologyDrive' "$f"; then
    echo "✗ persönlicher Pfad oder Schlüssel: $f"; fail=1
  fi
done <<<"$files"

if [[ "${1:-}" == --history ]] && git rev-parse -q --verify HEAD >/dev/null; then
  if hits="$(git log --all --name-only --format= | sort -u | grep -iE "$bad_ext")"; then echo "✗ im Verlauf:"; echo "$hits"; fail=1; fi
  # Schlüssel auch in alten Fassungen jeder Datei suchen (10.5)
  if git log --all -p --format= -- . ':!scripts/check-repo.sh' | grep -qE 'AIza[0-9A-Za-z_-]{20,}'; then echo "✗ API-Schlüssel im Verlauf"; fail=1; fi
fi
[[ $fail == 0 ]] && echo "✓ Repository sauber"
exit $fail
