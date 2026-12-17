# Font-Manager

Schriftverwaltung für macOS 26 und neuer. Schriftdateien bleiben in ihren Ordnern; die App verändert und verschiebt sie nicht.
Entfernt wird nur nach Bestätigung, nur bei bitgleichen Duplikaten und nur in den Papierkorb.

| Befehl | Zweck |
|---|---|
| `scripts/test.sh` | Testschriften erzeugen (braucht `fonttools`), alle Tests ausführen |
| `scripts/build-app.sh` | `dist/Font-Manager.app` bauen (Command Line Tools genügen) |
| `scripts/package.sh` | Repository prüfen, bauen, als ZIP mit Prüfsumme packen |
| `dist/Font-Manager.app/Contents/MacOS/fontctl` | Alle Funktionen auf der Kommandozeile |

Nach dem Klonen: `git config core.hooksPath .githooks`. Der Hook verhindert, dass Schriftdateien, Schlüssel oder persönliche Pfade ins Repository geraten.

Module: `FontLibrary` (Dateien lesen und beobachten), `FontStore` (SQLite, Tags, Sets, Suche, Rückgängig), `FontActivation` (macOS-Schriftverwaltung), `FontPreview` (Glyphen, OpenType, Mengentext), `FontManagerCore` (Fassade für App, Kommandozeile und später MCP).

Die Datenbank liegt in `~/Library/Application Support/Font-Manager`, mit täglicher Sicherung. `FONTMANAGER_DB=/pfad/test.sqlite` benutzt eine andere.
