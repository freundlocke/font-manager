import AppKit
import FontActivation
import FontIntegrations
import FontAnalysis
import FontLibrary
import FontManagerCore
import FontPreview
import FontSources
import FontStore
import Foundation
import UniformTypeIdentifiers

let usage = """
fontctl – alle Funktionen des Fontmanagers auf der Kommandozeile

Bibliothek   ordner | ordner-dazu <pfad> [own|google] | ordner-weg <nr> | pause <nr> an|aus | systemordner
             sync | beobachten | probleme | status | adobe (Abgleich mit der Systemliste) | adobe-seite [suchtext] (öffnet Adobe Fonts)
Google       google-schluessel (fragt den Schlüssel ab, prüft und sichert ihn) | google-katalog (lädt den Katalog neu) | google [suchtext] | google-laden <familie> [--statisch] [--an] [--dauerhaft]
Suche        suche <filter>          z. B.  suche 'tag:"Kunde A" UND tag:elegant, NICHT tag:trial'
             Felder: tag familie foundry format achse ordner set quelle gewicht:300-500 ist:variabel|aktiv|kursiv|mono|favorit
             stil:renaissance|barock|didone|…|unsicher form:serif|slab|sans|script|unclear merkmal:schmal|breit|kontrastreich|… funktion:smcp schnitte:8-99
Formen       foundries | messen (misst neue Schnitte) | formen [filter] (Form und Messwerte je Familie)
Stil         stile [filter] (Stilklasse je Familie mit Sicherheit) | stil <klasse|auto> <filter> (selbst festlegen)
Aktivieren   an <filter> [--dauerhaft] [--ersetzen|--auslassen] [--ja]      aus <filter>
             datei-an <pfad> [--dauerhaft] [--ersetzen]    bevorzugen <pfad>    notausgang
Tags         tags | tag <name> <filter> [--gruppe g] | tag-weg <name> <filter> | tag-name <alt> <neu> | tag-loeschen <name>
Sets         sets | set-neu <name> [--in nr] [--regel filter] | set-dazu <nr> <filter> | set-raus <nr> <filter>
             set-an <nr> [--dauerhaft] [--ersetzen|--auslassen] [--ja] | set-aus <nr> | set-nach <nr> <nr|oben> | set-loeschen <nr>
Favoriten    favorit <filter> | favorit-weg <filter>
Ordner       ordnerbaum | schalter | verzeichnis-an <pfad> [--dauerhaft] [--ersetzen|--auslassen] [--ja] | verzeichnis-aus <pfad>
             Ein eingeschalteter Ordner aktiviert auch neue Dateien darin, solange die App läuft.
Adobe        indesign | illustrator (zeigt fehlende Schriften offener Dokumente, ändert nichts), mit --an (aktiviert sie) oder --beobachten
Duplikate    duplikate | verwandt | entfernen <pfad>… (zeigt nur an) | entfernen <pfad>… --papierkorb
             aufraeumen (zeigt, was nach Vorschlag weg kann) | aufraeumen --papierkorb
Vorschau     glyphen <schnitt> [suche] | svg <schnitt> <zeichen|glyphenname> | opentype <schnitt>
             setzen <schnitt> <vorlage> <bild.png> [--groesse n] [--breite n] [--fkt onum=1] [--achse wght=700] [--text …]
Verlauf      verlauf | zurueck [anzahl] | export <datei.json>
"""

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
@MainActor func option(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()
// Hilfsbefehl für die Tests: fragt nur macOS, braucht keine Datenbank
if command == "system-pfad" { print(CoreTextFontSystem().activePath(for: args[0]) ?? ""); exit(0) }
// Verhält sich wie ein offenes Programm (InDesign): wartet auf Änderungsmeldungen von macOS und prüft danach, ob die Schrift da ist
enum Heard { nonisolated(unsafe) static var count = 0 }
func spin(_ seconds: Double) { _ = CFRunLoopRunInMode(.defaultMode, seconds, false) }
if command == "lauschen" {
    let name = args[0], seconds = Double(args.count > 1 ? args[1] : "5") ?? 5
    // Wie jedes Programm, das schon Schriften benutzt: erst dann meldet sich Core Text bei Änderungen
    _ = NSFontManager.shared.availableFonts.count
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), nil, { _, _, _, _, _ in Heard.count += 1 },
                                    kCTFontManagerRegisteredFontsChangedNotification, nil, .deliverImmediately)
    print("bereit"); fflush(stdout)
    spin(seconds)
    print(Heard.count, CoreTextFontSystem().activePath(for: name) ?? "-", NSFontManager.shared.availableFonts.contains(name))
    exit(0)
}

let preferStatic = flag("--statisch"), andOn = flag("--an")
let persistent = flag("--dauerhaft"), replace = flag("--ersetzen"), skip = flag("--auslassen"), yes = flag("--ja"), trash = flag("--papierkorb")
let scope: ActivationScope = persistent ? .persistent : .session
let policy: ConflictPolicy = replace ? .replace : skip ? .skip : .ask

@MainActor func arg(_ i: Int, _ what: String) -> String {
    guard i < args.count else { fail("Es fehlt: \(what)\n\n\(usage)") }
    return args[i]
}
@MainActor func number(_ i: Int) -> Int64 {
    guard let n = Int64(arg(i, "Nummer")) else { fail("Keine Nummer: \(args[i])") }
    return n
}

func show(_ r: ActivationResult) {
    switch r {
    case .done(let s): show(s)
    case .needsConfirmation(let n): fail("Das sind \(n) Schnitte. Nichts geändert. Mit --ja bestätigen.")
    case .needsDecision(let c):
        for x in c.prefix(20) { print("\(x.postScriptName): aktiv ist \(x.activeVersion) (\(x.activePath)), gewünscht \(x.newVersion) (\(x.newPath))") }
        fail("\(c.count) Konflikte. Nichts geändert. Mit --ersetzen wechseln oder mit --auslassen überspringen.")
    }
}
func show(_ s: ActivationSummary) {
    print("\(s.activated) aktiviert, \(s.alreadyActive) waren schon aktiv, \(s.deactivated) deaktiviert, \(s.errors.count) Fehler, \(s.skippedConflicts.count) Konflikte ausgelassen")
    for n in s.notes { print("Hinweis: \(n)") }
    for (p, e) in s.errors.sorted(by: { $0.key < $1.key }) { print("Fehler: \(p): \(e)") }
}

do {
    let m = try FontManager()
    try await m.start()
    let catalog = await m.catalog

    /// Filter auf ganze Familien, wenn alle Schnitte passen, sonst auf einzelne Schnitte
    func keys(_ text: String) async throws -> [FontKey] {
        let found = catalog.families(try await m.parse(text), includeWebFonts: false)
        let out = found.flatMap { name, faces in
            faces.count == catalog.faces(for: .family(name)).filter { !$0.format.isWebFont }.count ? [FontKey.family(name)] : faces.map { .face($0.psName) }
        }
        guard !out.isEmpty else { fail("Nichts gefunden: \(text)") }
        return out
    }
    func font(_ name: String) -> FontHandle {
        guard let f = catalog.byName[name]?.map({ catalog.faces[$0] }).first(where: \.usable) ?? catalog.faces.first(where: { $0.usable && $0.fullName.caseInsensitiveCompare(name) == .orderedSame })
        else { fail("Schnitt nicht gefunden: \(name)") }
        do { return try FontHandle(path: f.path, index: f.index) } catch { fail(error.localizedDescription) }
    }

    switch command {
    case "ordner":
        for r in try m.store.roots() { print(r.id!, r.kind.rawValue, r.paused ? "pausiert" : r.available ? "da" : "nicht verfügbar", r.path, separator: "\t") }
    case "ordner-dazu":
        try await m.addFolder(arg(0, "Pfad"), kind: args.count > 1 ? RootKind(rawValue: args[1]) ?? .own : .own)
    case "systemordner": try await m.addSystemFolders()
    case "ordner-weg": try await m.removeFolder(number(0))
    case "pause": try await m.setPaused(number(0), arg(1, "an oder aus") == "an")
    case "sync":
        let t = ContinuousClock.now
        let r = try await m.sync { p in FileHandle.standardError.write(Data("\r\(p.done)/\(p.total) ".utf8)) }
        print("\rneu \(r.added), geändert \(r.changed), verschoben \(r.moved), weg \(r.missing), unverändert \(r.unchanged), unlesbar \(r.broken) – \(ContinuousClock.now - t)")
    case "beobachten":
        await m.setChangeHandler { Task { print("Bibliothek geändert: \(await m.catalog.faces.count) Schnitte") } }
        await m.startWatching()
        print("Beobachte Ordner, Abbruch mit Ctrl-C")
        while true { try await Task.sleep(for: .seconds(3600)) }
    case "probleme": for f in try await m.problems() { print(f.status.rawValue, f.error ?? "", f.path, separator: "\t") }
    case "status":
        print("\(catalog.byFamily.count) Familien, \(catalog.faces.count) Schnitte, \(Set(catalog.faces.map(\.fileId)).count) Dateien, \(catalog.tags.count) Tags, \(catalog.sets.count) Sets")
        let lib = catalog.faces.filter { $0.kind.isLibrary && catalog.activePaths.contains($0.path) }
        print("Aktiv aus der Bibliothek: \(Set(lib.map(\.fileId)).count) Dateien; von der App ausgeschaltet: \(try await m.disabledInstalled().count)")
    case "adobe":
        let a = try await m.adobeStatus(), off = try await m.disabledInstalled()
        print("\(a.files) Dateien in der Bibliothek, \(a.listed) in der Systemliste, \(a.notListed.count) unsichtbar, \(a.unknown.count) noch nicht eingelesen\(a.available ? "" : "; Ordner der Creative Cloud fehlt")")
        for p in a.notListed { print(off.contains(p) ? "von der App ausgeschaltet" : "anderswo ausgeschaltet", catalog.faces.first { $0.path == p }?.fullName ?? "?", p, separator: "\t") }
        for p in a.unknown { print("nicht eingelesen", p, separator: "\t") }
    case "adobe-seite": NSWorkspace.shared.open(FontManager.adobeFontsPage(searching: args.joined(separator: " ")))
    case "google-schluessel":
        // getpass zeigt die Eingabe nicht an, und im Verlauf der Shell steht sie so auch nicht
        guard let c = getpass("API-Schlüssel von Google: ") else { fail("Kein Schlüssel") }
        print("Gesichert. \(try await m.connectGoogle(key: String(cString: c)).families.count) Familien im Katalog")
    case "google-katalog":
        let c = try await m.refreshGoogleCatalog()
        print("\(c.families.count) Familien im Katalog, davon \(c.families.filter { !($0.axes ?? []).isEmpty }.count) variabel")
    case "google":
        guard let c = m.googleCatalog() else { fail("Noch kein Katalog. Zuerst: fontctl google-katalog") }
        let found = c.search(args.joined(separator: " "))
        for f in found {
            let st = switch try await m.googleState(f) {
            case .notLoaded: "nicht geladen"
            case .present(let v): v.map { "vorhanden (\($0))" } ?? "vorhanden (Stand unbekannt)"
            case .updateAvailable(let a, let b): "Update \(a) → \(b)"
            }
            print(f.family, f.category ?? "", (f.axes ?? []).isEmpty ? "statisch" : "variabel " + (f.axes ?? []).map(\.tag).joined(separator: " "), f.version, st, separator: "\t")
        }
        print("\(found.count) von \(c.families.count) Familien, Katalog vom \(c.fetched.formatted(date: .numeric, time: .shortened))")
    case "google-laden":
        let d = try await m.downloadGoogle(args.joined(separator: " "), preferStatic: preferStatic)
        print("\(d.paths.count) Dateien geladen, \(d.skipped) waren schon da")
        d.paths.forEach { print("   \($0)") }
        if andOn || persistent { show(try await m.activate(d.faces, scope: scope, conflicts: policy, confirmed: yes)) }
    case "suche":
        let t = ContinuousClock.now
        let found = catalog.families(try await m.parse(args.joined(separator: " ")))
        let d = ContinuousClock.now - t
        for (name, faces) in found {
            let state = await m.state(of: faces[0]), on = faces.filter { catalog.activePaths.contains($0.path) }.count
            let tags = Set(faces.flatMap { catalog.tags(of: $0) })
            print(name, "\(faces.count) Schnitte", on == 0 ? "aus" : "\(on) an (\(state.rawValue))", catalog.tags.filter { tags.contains($0.id) }.map(\.name).joined(separator: ", "), separator: "\t")
        }
        print("\(found.count) Familien in \(d)")
    case "an": show(try await m.activate(try await keys(args.joined(separator: " ")), scope: scope, conflicts: policy, confirmed: yes))
    case "aus": show(try await m.deactivate(try await keys(args.joined(separator: " "))))
    case "datei-an": show(try await m.activate(file: FolderScanner.canonicalPath(arg(0, "Pfad")) ?? args[0], scope: scope, conflicts: policy))
    case "bevorzugen": try await m.prefer(file: FolderScanner.canonicalPath(arg(0, "Pfad")) ?? args[0])
    case "notausgang": show(try await m.reset())
    case "tags":
        for t in catalog.tags { print(t.grp ?? "-", t.name, catalog.assignments.values.filter { $0.contains(t.id) }.count, separator: "\t") }
    case "tag":
        let group = option("--gruppe"), name = arg(0, "Name"), k = try await keys(args.dropFirst().joined(separator: " "))
        try await m.edit { try $0.tag(k, with: [name], group: group) }
        print("\(k.count) Einträge getaggt")
    case "tag-weg":
        let name = arg(0, "Name"), k = try await keys(args.dropFirst().joined(separator: " "))
        try await m.edit { try $0.untag(k, name) }
    case "tag-name": let (a, b) = (arg(0, "alter Name"), arg(1, "neuer Name")); try await m.edit { try $0.renameTag(a, to: b) }
    case "tag-loeschen": let a = arg(0, "Name"); try await m.edit { try $0.deleteTag(a) }
    case "sets":
        let active = try await m.activeSets()
        func tree(_ parent: Int64?, _ depth: Int) {
            for s in catalog.sets where s.parentId == parent {
                print(String(repeating: "  ", count: depth) + "\(s.id)  \(s.name)\(s.isSmart ? " (Smart Set)" : "")  \(catalog.keys(inSet: s.id).count) Einträge\(active.contains(s.id) ? "  AN" : "")")
                tree(s.id, depth + 1)
            }
        }
        tree(nil, 0)
    case "set-neu":
        let parent = option("--in").flatMap(Int64.init), text = option("--regel"), name = arg(0, "Name")
        var rule: Rule?
        if let text { rule = try await m.parse(text) }
        print(try await m.edit { [rule] in try $0.createSet(name, parent: parent, rule: rule) })
    case "set-dazu": let id = number(0), k = try await keys(args.dropFirst().joined(separator: " ")); try await m.edit { try $0.add(k, toSet: id) }
    case "set-raus": let id = number(0), k = try await keys(args.dropFirst().joined(separator: " ")); try await m.edit { try $0.remove(k, fromSet: id) }
    case "set-nach": let id = number(0), to = Int64(arg(1, "Ziel")); try await m.edit { try $0.moveSet(id, to: to) }
    case "set-loeschen": let id = number(0); try await m.edit { try $0.deleteSet(id) }
    case "set-an": show(try await m.activateSet(number(0), scope: scope, conflicts: policy, confirmed: yes))
    case "set-aus": show(try await m.deactivateSet(number(0)))
    case "favorit", "favorit-weg":
        let names = Set(catalog.match(try await m.parse(args.joined(separator: " "))).map(\.psName)).sorted()
        guard !names.isEmpty else { fail("Nichts gefunden") }
        let on = command == "favorit"
        try await m.edit { try $0.setFavorite(names, on) }
        print("\(names.count) Schnitte")
    case "ordnerbaum":
        func show(_ n: FolderNode, _ depth: Int) {
            print(String(repeating: "  ", count: depth) + "\(n.name) (\(n.families))")
            for c in n.children { show(c, depth + 1) }
        }
        for n in catalog.folderTree(try m.store.roots()) { show(n, 0) }
    case "schalter": for (p, s) in try await m.folderSwitches().sorted(by: { $0.key < $1.key }) { print(s.rawValue, p, separator: "\t") }
    case "verzeichnis-an": show(try await m.activateFolder(FolderScanner.canonicalPath(arg(0, "Pfad")) ?? args[0], scope: scope, conflicts: policy, confirmed: yes))
    case "verzeichnis-aus": show(try await m.deactivateFolder(FolderScanner.canonicalPath(arg(0, "Pfad")) ?? args[0]))
    case "indesign", "illustrator":
        let s = m.system, once = andOn
        let host: any DocumentHost = command == "indesign" ? InDesignHost() : IllustratorHost { s.activePath(for: $0) != nil }
        guard host.isRunning() else { fail("\(host.name) läuft nicht") }
        if flag("--beobachten") || once {
            // Kein Fokuswechsel: Die Kommandozeile hat kein eigenes Fenster, nach dem Aktivieren selbst kurz wechseln
            let w = DocumentWatcher(manager: m, host: host, refocuses: false) { print($0.text(host.name)); fflush(stdout) }
            if once { await w.tick(always: true); break }
            while true { await w.tick(always: true); try await Task.sleep(for: .seconds(3)) }
        }
        let t = ContinuousClock.now
        do {
            let docs = try await host.openDocuments()
            for d in docs {
                print(d.name, "\(d.missing.count) fehlen", separator: "\t")
                for f in d.missing { print("  ", f.label, f.postScriptName, await m.match(f).map { "in der Bibliothek: \($0.key)" } ?? "nicht in der Bibliothek", separator: "\t") }
            }
            print("\(docs.count) Dokumente, Antwort in \(ContinuousClock.now - t)")
        } catch HostError.notAllowed { fail(DocumentEvent.notAllowed.text(host.name)) }
        catch HostError.busy { fail("\(host.name) antwortet gerade nicht, vermutlich ist ein Dialog offen") }
        catch HostError.failed(let e) { fail(e) }
    case "duplikate":
        let g = try await m.duplicates()
        for x in g { print(x.family, "\(x.paths.count)×", "\(x.size) Byte"); x.paths.forEach { print($0 == x.keep ? " = \($0)" : " x \($0)") } }
        print("\(g.count) Gruppen, \(g.reduce(0) { $0 + $1.paths.count - 1 }) überzählige Dateien. = bleibt nach Vorschlag, x kann weg.")
    case "verwandt":
        let r = await m.related()
        for x in r { print(x.postScriptName); x.variants.forEach { print("   \($0.version)\t\($0.format.rawValue)\t\($0.glyphs) Glyphen\t\($0.path)") } }
        print("\(r.count) Namen mit mehreren Fassungen")
    case "entfernen", "aufraeumen":
        // `aufraeumen` nimmt für alle Gruppen den Vorschlag
        let plan = try await m.planRemoval(command == "aufraeumen" ? m.duplicates().flatMap(\.surplus) : args)
        print("In den Papierkorb, \(plan.paths.count) Dateien, \(plan.bytes) Byte:"); plan.paths.forEach { print("   \($0)") }
        if plan.touchesSyncedFolder { print("Achtung: Der Ordner wird synchronisiert. Die Dateien verschwinden auch auf deinen anderen Geräten.") }
        guard trash else { print("Nichts entfernt. Zum Ausführen --papierkorb anhängen."); break }
        let r = try await m.remove(plan.confirm())
        print("\(r.trashed.count) im Papierkorb, \(r.errors.count) Fehler"); r.errors.forEach { print("   \($0.key): \($0.value)") }
    case "foundries":
        try await m.fillFoundries()
        let c = await m.catalog
        let sizes = c.foundries.values.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        for (n, count) in sizes.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) { print(count, n, separator: "\t") }
        print("\(c.byFamily.count - c.foundries.count) Familien ohne Angabe")
    case "messen": print("\(try await m.measureForms { p in print("\r\(p.done) von \(p.total)", terminator: ""); fflush(stdout) }) Schnitte gemessen")
    case "formen":
        let c = await m.catalog
        for f in c.families(try await m.parse(args.joined(separator: " "))) {
            guard let x = c.forms[f.name] else { print(f.name, "noch nicht gemessen", separator: "\t"); continue }
            print(f.name, x.form.label, x.traits.map(\.label).joined(separator: ", "), x.metrics.map { String(format: "Kontrast %.2f  Breite %.2f  x-Höhe %.2f  Strich %.3f", $0.contrast, $0.width, $0.xHeight, $0.stem) } ?? "nicht messbar: \(x.note ?? "")", separator: "\t")
        }
    case "stile":
        let c = await m.catalog
        for f in c.families(try await m.parse(args.joined(separator: " "))) { print(f.name, c.style(f.name)?.label ?? "unbekannt", separator: "\t") }
    case "stil":
        let name = arg(0, "Klasse"), found = catalog.families(try await m.parse(args.dropFirst().joined(separator: " "))).map(\.name)
        guard !found.isEmpty, args.count > 1 else { fail("Nichts gefunden") }
        guard let s = StyleClass(rawValue: name) ?? (name == "auto" ? .symbol : nil) else { fail("Klassen: \(StyleClass.allCases.map(\.rawValue).joined(separator: ", ")), auto") }
        try await m.edit { try $0.setStyle(found, name == "auto" ? nil : s) }
        print("\(found.count) Familien")
    case "glyphen":
        let g = FontHandle.search(args.dropFirst().joined(separator: " "), in: font(arg(0, "Schnitt")).glyphs())
        for x in g { print(x.id, x.character ?? "–", x.unicodeText ?? "ohne Unicode", x.name, separator: "\t") }
        print("\(g.count) Glyphen")
    case "svg":
        let f = font(arg(0, "Schnitt"))
        guard let g = FontHandle.search(arg(1, "Zeichen"), in: f.glyphs()).first, let s = f.svg(g.id) else { fail("Kein Umriss") }
        print(s)
    case "opentype":
        let f = font(arg(0, "Schnitt"))
        for x in f.features() { print(x.tag, x.name, separator: "\t") }
        for a in f.axes() { print("Achse \(a.tag)", a.name, "\(a.min) bis \(a.max), Standard \(a.standard)", a.hidden ? "versteckt" : "", separator: "\t") }
        for i in f.instances() { print("Instanz", i.name, i.axes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "), separator: "\t") }
    case "setzen":
        var s = TextSettings()
        if let v = option("--groesse").flatMap(Double.init) { s.size = v }
        if let v = option("--breite").flatMap(Double.init) { s.columnWidth = v }
        while let v = option("--fkt") { let p = v.split(separator: "="); s.features[String(p[0])] = p.count > 1 ? Int(p[1]) ?? 1 : 1 }
        while let v = option("--achse") { let p = v.split(separator: "="); if p.count > 1 { s.axes[String(p[0])] = Double(p[1]) } }
        let text = option("--text"), f = font(arg(0, "Schnitt")), id = arg(1, "Vorlage")
        guard let t = LayoutTemplate.all.first(where: { $0.id == id }) else { fail("Vorlagen: " + LayoutTemplate.all.map(\.id).joined(separator: ", ")) }
        guard let i = TextLayout(f, s).render(t, customText: text),
              let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arg(2, "Bilddatei")) as CFURL, UTType.png.identifier as CFString, 1, nil) else { fail("Bild nicht möglich") }
        CGImageDestinationAddImage(d, i, nil)
        guard CGImageDestinationFinalize(d) else { fail("Bild nicht geschrieben") }
    case "verlauf":
        for a in try m.store.actions() { print(a.id, Date(timeIntervalSince1970: a.date).formatted(date: .numeric, time: .shortened), a.actor, a.title, a.undone ? "(zurückgenommen)" : "", separator: "\t") }
    case "zurueck": for t in try await m.undo(count: args.first.flatMap(Int.init) ?? 1) { print("Zurückgenommen: \(t)") }
    case "export": try await m.exportJSON().write(to: URL(fileURLWithPath: arg(0, "Datei")))
    default: fail("Unbekannter Befehl: \(command)\n\n\(usage)")
    }
} catch { fail(error.localizedDescription) }
