# Übergabe

Stand: 24.12.2026, 112 automatische Tests, Klickprobe und Zeigerprobe bestanden. Diese Datei ist der Einstieg für jede neue Sitzung, egal mit welchem Programm.

## Wo was liegt

- Code: dieser Ordner, Branch `indesign-auto`. Nur lokal, kein Remote.
- Planungsordner: Der Pfad steht in `CLAUDE.local.md` (bewusst nicht in Git, weil das Repository öffentlich werden soll). Öffne die Dateien dort bei Bedarf:
  - `PHASENPLAN.md`: Stand, Nachweise, Checklisten, offene Entscheidungen. Bitte aktuell halten.
  - `STAND-UND-VERGLEICH.md`: jede Anforderung mit Status, dazu der Vergleich mit anderen Fontmanagern.
  - `ANFORDERUNGEN.md`: F1 bis F18 mit Abnahmekriterien. `ARCHITEKTUR.md`, `MACHBARKEIT.md`: Aufbau und was belegt ist.
  - `UEBERGABE.md` dort ist die ältere Fassung vom 17.12. Sie gilt nur noch für den Abmelde-Test und die Testprogramme aus Phase 0.
  - `Vorschau 2026-12-18 v5`: Bilder der heutigen Oberfläche.

## Git

- `main`: Phase 1. `phase-2`, darauf `indesign-auto`: alles Weitere, committet, nichts hochgeladen.

## Befehle

| Befehl | Zweck |
|---|---|
| `scripts/test.sh` | Alle Tests. Nicht `swift test` direkt aufrufen |
| `swift build -c release --product FontManagerApp` | Schnell bauen (rund 35 s) |
| `scripts/build-app.sh` | `dist/Font-Manager.app` bauen |
| `scripts/check-repo.sh` | Keine Schriften, Schlüssel, persönlichen Pfade. Prüft nur Dateien, die Git schon kennt |

Nur Command Line Tools, kein Xcode. Probeläufe der App (`klicks`, `fenster`, `ansichten`, `rollen`) stehen in `CLAUDE.md` unter „Testen“, immer mit eigener Datenbank über `FONTMANAGER_DB`. Die Klickprobe braucht das vordere Fenster: nicht starten, während Felix arbeitet.

## Stand je Phase

| Phase | Stand |
|---|---|
| 0 Risikotests | Fertig bis auf Abmelde-Test, Neustart der Creative Cloud, Affinity |
| 1 Kern (F1 bis F8) | Gebaut und getestet. Offen: kurze Prüfungen durch Felix, Umstieg von FontBase |
| 2 Quellen, Suche, KI (F10 bis F14, F18) | Adobe, Google, MCP-Server und Formmerkmale gebaut. Dazu Stil-Klassen (F14). Offen: 14.1 durch Felix, F18, echter Google-Download |
| 3 Integrationen (F15 bis F17) | InDesign gebaut (F15 Weg 2) und mit Testdokument geprüft. Rest nicht begonnen |
| 4 Oberfläche (F9) | Auf Felix' Wunsch weitgehend vorgezogen, vierte Fassung |

| Anforderung | Stand |
|---|---|
| R Dateien unberührt, F1 Bibliothek, F3 Tags, F8 Mengentext | Kriterien erfüllt |
| F2 Aktivierung | Echte Abmeldung und Neustart der Creative Cloud ungeprüft |
| F4 Sets | Ziehen mit der Maus fehlt, geht per Menü |
| F5 Duplikate | „Zurücklegen“ im Papierkorb ungeprüft |
| F6 Glyphen, F7 OpenType | Einfügen in Pages und Illustrator sowie Tempo ungeprüft |
| F9 Darstellung | Bildrate, Speicher und Bedienung ohne Maus offen |
| F10 Google | Nur mit nachgebautem Google getestet |
| F11 Adobe, F12 MCP | Gebaut, je ein echter Durchlauf offen |
| F13 Formmerkmale | Stichprobe von 50 Schriften durch Felix offen |
| F14 Stil | Gebaut. 14.2 und 14.3 automatisch geprüft, 14.1 braucht Felix' Blick auf 100 Familien |
| F15 Auto-Aktivierung | InDesign: Testschrift 4,8 s nach dem Öffnen aktiv, Dokument unverändert. Ungeprüft: mehrere fehlende Schriften, offener Dialog „Fehlende Schriften“, 15.4 |
| F16 Version, F17 Anwenden | Offen |
| F18 Klartextsuche | Ruht, bis Felix Merkmale und Modell (E12) festlegt |

## Oberfläche, vierte Fassung

- Kacheln (`BrowseView`): eine Zeile Zeichen, mehr Zeichen machen die Kachel breiter. Beim Verschieben des Fensters bleiben die Kacheln am Bildschirm stehen. Angaben erscheinen in Stufen.
- Farbe (`Colors`): sechs Arten, überall über die Palette oder ⇧⌘C. „Stil“ ist voreingestellt. Welches System bleibt, entscheidet Felix.
- Liste (`FamilyTable`): Zeilen sind in einem Stück gezeichnet (`RowArt`), Knöpfe entstehen erst unter dem Zeiger.
- Sets: zarter Ordner „Neues Set“, „Schriften hinzufügen“ mit Suche (`FontPicker`).
- Doppelklick oder ⌥-Klick öffnet die Großansicht.

**Bekannte Schwächen**

- Rollen (`rollen`, 24.12.): Mitte 5,5 bis 5,9 ms, 1 bis 4 von 500 Bildern über 16 ms. Stöbern und Google-Seite sind nicht gemessen.
- Nahe am Rand der Kachelwand bleiben die Kacheln beim Verschieben des Fensters nicht ganz stehen, dort bremst der Rand.
- Im Auswahlfenster schimmern Schriften unten leicht unter der Fußleiste durch.
- Echtes Trackpad und VoiceOver sind ungeprüft, die Probe ahmt Gesten nur nach.

## Offen bei Felix

- [ ] Änderungen committen? Farbsystem auswählen.
- [ ] Google-API-Schlüssel selbst in der App unter „Google-Katalog“ eintragen.
- [ ] Abmelde-Test: ab- und wieder anmelden, nicht neu starten, danach auswerten (Ablauf in der `UEBERGABE.md` im Planungsordner). **Bis dahin die Testschriften `ZZProbe…` nicht aufräumen.** Eine Adobe-Schrift ist dafür absichtlich ausgeschaltet.
- [ ] InDesign: offen lassen, im Font-Manager eine Schrift einschalten, zurückwechseln. Ist sie ohne Neustart da?
- [ ] Stilerkennung: 50 Schriften stichprobenartig prüfen (13.2). Bekannt falsch: Aachen gilt als Sans.
- [ ] GitHub-Repository: noch nicht angelegt, nur nach ausdrücklichem Ja.

## Nächste Aufgabe: Auto-Aktivierung (F15, Phase 3)

1. `ANFORDERUNGEN.md` (F15, 15.1 bis 15.8), in `PHASENPLAN.md` Phase 3 und P0-3 bis P0-5, dazu `MACHBARKEIT.md` lesen.
2. Reihenfolge: 3.1 Dokument über den Manager öffnen (15.7), dann 3.2 Systemanfragen, dann 3.3 InDesign und Illustrator.
3. Vor 3.2 erneut prüfen, ob Pages unter macOS 27 noch Schriftanfragen sendet. Typeface bestreitet das, unser Test zeigte es in drei von vier Läufen.
4. Den Grund `document` gibt es in `Reason` schon. Antworten auf Schriftanfragen müssen Datei-Adressen sein, sonst stürzt der Empfänger ab.
5. Phase 3 braucht Felix' Freigabe: erst einen kurzen Plan vorlegen, dann bauen.

## Startprompt für Antigravity

Ordner öffnen, neuen Chat beginnen, das hier einfügen:

```text
Du übernimmst mein Projekt Font-Manager, eine native macOS-App in Swift. Der Projektordner ist der geöffnete Ordner. Sprich Deutsch mit mir.

Lies zuerst vollständig UEBERGABE.md und AGENTS.md, dann CLAUDE.md und CLAUDE.local.md. Im Planungsordner, dessen Pfad in CLAUDE.local.md steht, lies PHASENPLAN.md und in ANFORDERUNGEN.md den Abschnitt F15.

Feste Regeln: Schriftdateien nie ändern oder verschieben. Entfernen nur nach meiner Bestätigung und nur in den Papierkorb. Nichts hochladen, nicht pushen. Nicht committen, ohne mich zu fragen. Keine Schlüssel eingeben. Meine anderen Programme nicht bedienen, ohne zu fragen. Keine Schnittstellen erfinden, sondern belegen.

Prüfe dann mit git status und scripts/test.sh, ob der Stand zur Übergabe passt, und nenne mir Abweichungen. Ändere dabei noch nichts.

Nächste Aufgabe ist die Auto-Aktivierung (F15), beginnend mit Schritt 3.1. Lege mir dafür einen kurzen Plan mit offenen Fragen vor und warte auf meine Freigabe, bevor du Code schreibst.
```
