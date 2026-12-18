# Font-Manager

Nativer Fontmanager für macOS 27 (Swift, SwiftUI/AppKit), nur für den Eigengebrauch. Er soll FontBase vollständig ersetzen.
Der Nutzer ist Gestalter und schreibt Deutsch. Antworten, Dokumente, Oberfläche und Code-Kommentare sind auf Deutsch.

Anforderungen, Machbarkeit, Architektur, Phasenplan und Übergabe liegen außerhalb dieses Repositorys in einem Planungsordner.
Der Pfad steht in `CLAUDE.local.md`. Fehlt die Datei (etwa in einem Worktree), frag den Nutzer nach dem Ordner.
Lies zu Beginn einer neuen Aufgabe `UEBERGABE.md` und `PHASENPLAN.md`.

## Unverhandelbare Regeln (vom Nutzer)

- Schriftdateien bleiben in ihren Ordnern. Die App verändert und verschiebt sie nicht.
- Einzige Ausnahme: Entfernen, nur nach Bestätigung und nur in den Papierkorb.
- Erfinde keine APIs. Belege jede Schnittstelle mit offizieller Doku (Apple, Adobe, Figma, Google) oder dem SDK-Header. Doku allein reicht nicht: Kritisches Verhalten unter macOS 27 musst du mit einem Test belegen.
- Geht etwas nicht wie beschrieben, sag es vor der Umsetzung und nenne eine Alternative.
- Kennzeichne jede Aussage zur Machbarkeit: getestet, dokumentiert oder vermutet.
- Eine Phase ist fertig, wenn die App läuft und jede Funktion getestet ist: automatisiert, wo möglich, sonst per Checkliste für den Nutzer in den echten Programmen. Sag klar, was du nicht selbst testen konntest.
- Die nächste Phase beginnt erst nach Freigabe durch den Nutzer.
- Halte den Stand in `PHASENPLAN.md` aktuell.
- Erst alle Funktionen technisch fertig, dann Oberfläche und Bedienung. Bis dahin genügen schlichte Listen.
- Die App läuft primär eigenständig. Plugins in anderen Programmen sind höchstens eine Ergänzung.
- ZFontManager (GitHub, GPL-3.0) ist nur Ideenquelle. Keinen Code übernehmen.
- Nicht Teil: Team-Funktionen, Lizenzverwaltung, Vorschau in eigenen Layouts, Sync zwischen Rechnern, CSS-Export, Windows, Linux.

## Befehle

| Befehl | Zweck |
|---|---|
| `scripts/test.sh` | Testschriften erzeugen, alle Tests (braucht `python3` mit `fonttools`). Filter: `scripts/test.sh --filter TagSetTests` |
| `scripts/build-app.sh` | `dist/Font-Manager.app` samt `fontctl` bauen |
| `scripts/check-repo.sh --history` | Schriften, Schlüssel und persönliche Pfade suchen |
| `scripts/package.sh` | Prüfen, bauen, ZIP mit Prüfsumme. Lädt nichts hoch |

Nicht `swift test` direkt aufrufen: Ohne Xcode fehlen Suchpfade und ein Zusatzmodul, `scripts/test.sh` setzt die nötigen Schalter.
Nach dem Klonen einmal `git config core.hooksPath .githooks`.

## Aufbau

Abhängigkeiten laufen nur nach unten. App, `fontctl` und später der MCP-Server benutzen ausschließlich `FontManagerCore`.

- `FontManagerApp`, `fontctl`: Oberfläche und Kommandozeile. Jede Funktion gibt es auch in `fontctl`.
- `FontManagerCore`: Actor `FontManager`. Ordner, Abgleich, Aktivierung (`Activation.swift`), Duplikate, Sicherung.
- `FontStore`: SQLite über GRDB 7, Tags, Sets, Filtersprache (`Rule.swift`), Suche im Arbeitsspeicher (`Catalog.swift`).
- `FontActivation`: Protokoll `FontSystem` und `CoreTextFontSystem`. Nur hier wird die macOS-Schriftverwaltung verändert.
- `FontPreview`: Glyphen, SVG, OpenType, Achsen, Mengentext.
- `FontLibrary`: Dateien lesen und Ordner beobachten.

Wichtig beim Ändern:

- Tags und Sets hängen am Familien- oder PostScript-Namen, nie am Pfad.
- Eine Schrift bleibt an, solange ein Grund besteht (`Reason`: manual, set, folder, document, assistant). `reconcile()` gleicht macOS an. Nur was in `registered` steht, wird wieder abgemeldet.
- Ordnerschalter (`Folders.swift`): Es gilt der nächste Schalter nach oben. Eingeschaltete Ordner nehmen neue Dateien beim Abgleich auf (`refreshActiveFolders`).
- Änderungen an Tags und Sets laufen über `FontManager.edit`. Rückgängig entsteht durch SQLite-Trigger. Neue Tabellen, die rückgängig sein sollen, brauchen ebenfalls Trigger.
- Schema nur über eine neue Migration erweitern, `v1` nicht mehr ändern.
- `Duplicates.swift` enthält die einzige Stelle mit `trashItem`. Ein Test prüft das.
- Nach Änderungen an Tags, Sets oder Aktivierung nur `reloadState()`, nicht `reload()`. `reload()` liest die ganze Bibliothek neu und bremst jede Änderung.

## Testen

- Tests benutzen nur erzeugte Schriften und `FakeFontSystem`. `RealSystemTests` melden Testschriften kurz bei macOS an und wieder ab.
- Läufe mit der echten Bibliothek immer mit eigener Datenbank: `FONTMANAGER_DB=/pfad/test.sqlite`. Danach `fontctl notausgang` mit derselben Datenbank.
- Probeläufe der App: `FONTMANAGER_PROBELAUF=ansichten` wählt jede Familie einmal aus und beendet sich. `FONTMANAGER_PROBELAUF=aktivieren` mit `FONTMANAGER_FILTER='ist:mono'` aktiviert viele Schriften, misst und räumt auf. `FONTMANAGER_PROBELAUF=fenster` legt Bilder aller Bereiche in den Ordner `FONTMANAGER_BILD` (die Seitenleiste erscheint darin falsch gefärbt). Alles nur mit `FONTMANAGER_DB`.
- Nur Instanzen beenden, die du selbst gestartet hast, per Prozessnummer. Kein `pkill`, der Nutzer kann die App offen haben.

## Bekannte Fallen

- Ohne Xcode, nur Command Line Tools. Das Mindestsystem muss gesetzt sein (`platforms: [.macOS(.v26)]`), sonst startet die App nicht (Fehler -10825).
- Kein `fixedSize(vertical:)` an Erklärtexten im Hauptbereich: Das Fenster rechnet dann mit riesiger Mindesthöhe und schiebt Kopf und Fuß aus dem Bild.
- Kein `HSplitView` in der Detailansicht: Er führte zu einer Endlosschleife im Layout und zum Absturz.
- Antworten auf Schriftanfragen von macOS müssen Datei-Adressen sein. Schrift-Beschreibungen lassen den Empfänger abstürzen.
- Die App darf keine Sandbox haben, sonst kommen Schriftanfragen nicht an.
- Von zwei Dateien mit gleichem PostScript-Namen gewinnt in macOS immer die höhere Version.
- Swift-Regex im Einlesepfad ist zu langsam, deshalb ist `FontVersion` von Hand geparst.

## Öffentliches Repository

Das Repository soll öffentlich werden. Keine Schriften, Dokumente, Schlüssel oder persönlichen Pfade, auch nicht in dieser Datei. Der Hook prüft das, nie umgehen.
Anlegen, Hochladen und Veröffentlichen nur nach ausdrücklichem Ja des Nutzers.
