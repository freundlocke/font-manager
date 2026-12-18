import AppKit
import FontActivation
import FontBridge
import FontLibrary
import FontManagerCore
import FontPreview
import FontStore
import Observation
import SwiftUI

struct FamilyRow: Identifiable, Hashable {
    var id: String { name }
    var name: String, styles: Int, active: Int, source: String, tags: String
    /// Schnitte mit Herz
    var hearts = 0
}

enum Section: Hashable {
    case all, active, favorites, adobe, installed, google, folder(String), set(Int64), tag(Int64), duplicates, related, problems, folders, history
}

/// Häufige Filter zum Anklicken, zusätzlich zur Suche
enum QuickFilter: String, CaseIterable, Identifiable {
    case active = "Aktiv", favorite = "Favoriten", variable = "Variabel", italic = "Kursiv", mono = "Mono"
    var id: String { rawValue }
    var rule: Rule { switch self { case .active: .active; case .favorite: .favorite; case .variable: .variable; case .italic: .italic; case .mono: .monospaced } }
}

/// Frage an den Nutzer, bevor etwas geschieht.
struct Question: Identifiable {
    let id = UUID()
    var title: String, text: String
    var choices: [(label: String, destructive: Bool, run: @MainActor () -> Void)]
}

@MainActor @Observable
final class AppModel {
    let manager: FontManager?
    var catalog = Catalog()
    var roots: [Root] = []
    var activeSets: Set<Int64> = []
    var section: Section? = .all { didSet { refreshRows() } }
    var search = "" { didSet { refreshRows() } }
    var quick: Set<QuickFilter> = [] { didSet { refreshRows() } }
    var rows: [FamilyRow] = []
    var folderTree: [FolderNode] = []
    var folderSwitches: [String: FolderSwitch] = [:]
    var expandedFolders: Set<String> = []
    var selection: Set<String> = []
    var message = ""
    var searchError = ""
    var busy = false
    var question: Question?
    private var bridge: BridgeServer?

    init() {
        do { manager = try FontManager() } catch {
            manager = nil
            message = "Datenbank lässt sich nicht öffnen: \(error.localizedDescription)"
        }
        Task { await launch() }
    }

    private func launch() async {
        guard let manager else { return }
        await manager.setChangeHandler { [weak self] in Task { @MainActor in await self?.refresh() } }
        do {
            try await manager.start()
            try await manager.backupIfNeeded()
            await refresh()
            if roots.isEmpty { section = .folders; message = "Füge zuerst einen Ordner mit Schriften hinzu." } else { await sync() }
            await manager.startWatching()
            startAssistant(manager)
            switch ProcessInfo.processInfo.environment["FONTMANAGER_PROBELAUF"] {
            case "ansichten": await walkThrough()
            case "aktivieren": await massActivation()
            case "bild": snapshot()
            case "fenster": await windowTour()
            default: break
            }
        } catch { message = error.localizedDescription }
    }

    /// Socket für das Hilfsprogramm `fontmanager-mcp` (F12). Größere Aktivierungen bestätigst du hier in der App.
    private func startAssistant(_ manager: FontManager) {
        let service = AssistantService(manager: manager) { text in
            await MainActor.run {
                NSApp.activate()
                let a = NSAlert()
                a.messageText = "Anfrage von Claude"
                a.informativeText = text + "\n\nSehr viele aktive Schriften machen Programme langsamer."
                a.addButton(withTitle: "Ablehnen")
                a.addButton(withTitle: "Aktivieren")
                return a.runModal() == .alertSecondButtonReturn
            }
        }
        do { bridge = try BridgeServer { await service.handle($0) } }
        catch { message = "Claude-Zugang nicht verfügbar: \(error.localizedDescription)" }
    }

    /// Wählt jede Familie einmal in beiden Ansichten aus und beendet das Programm. Findet Abstürze der Oberfläche.
    private func walkThrough() async {
        var slowest = (Duration.zero, "")
        for view in [0, 1] {
            UserDefaults.standard.set(view, forKey: "ansicht")
            for row in rows {
                let t = ContinuousClock.now
                selection = [row.name]
                for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(5)) }
                let d = ContinuousClock.now - t
                if d > slowest.0 { slowest = (d, row.name) }
            }
        }
        print("Probelauf bestanden: \(rows.count) Familien in zwei Ansichten, langsamste \(slowest.1) mit \(slowest.0)")
        UserDefaults.standard.set(0, forKey: "ansicht")
        NSApp.terminate(nil)
    }

    /// Geht durch alle Bereiche und legt je ein Bild des eigenen Fensters in den Ordner FONTMANAGER_BILD.
    private func windowTour() async {
        let dir = ProcessInfo.processInfo.environment["FONTMANAGER_BILD"] ?? NSTemporaryDirectory()
        func shot(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(1200))
            guard let v = NSApp.windows.first(where: { $0.title == "Font-Manager" })?.contentView?.superview,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return print("kein Fenster") }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        await shot("alle")
        if let f = folderTree.first?.children.dropFirst().first { section = .folder(f.path); if let r = rows.first { selection = [r.name] }; await shot("ordner") }
        let areas: [(String, Section)] = [("favoriten", .favorites), ("adobe", .adobe), ("google", .google), ("verwalten", .folders), ("duplikate", .duplicates),
                                          ("verwandt", .related), ("probleme", .problems), ("verlauf", .history)]
        for (n, s) in areas { selection = []; section = s; await shot(n) }
        // Seitenleiste für sich, samt Auswahl über die Liste selbst
        func tables(_ v: NSView) -> [NSTableView] { (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables) }
        if let w = NSApp.windows.first(where: { $0.title == "Font-Manager" }), let v = w.contentView, let t = tables(v).first {
            print("Darstellung \(t.effectiveAppearance.name.rawValue), \(t.numberOfRows) Zeilen")
            for r in 0..<min(t.numberOfRows, 16) { t.selectRowIndexes([r], byExtendingSelection: false); try? await Task.sleep(for: .milliseconds(60)); print(r, section.map { "\($0)".suffix(60) } ?? "–") }
            if let rep = t.bitmapImageRepForCachingDisplay(in: t.bounds) {
                t.cacheDisplay(in: t.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/leiste.png"))
            }
        }
        UserDefaults.standard.set(false, forKey: "karten")
        section = .all; selection = rows.first.map { [$0.name] } ?? []
        await shot("liste")
        UserDefaults.standard.removeObject(forKey: "karten")
        print("Rundgang fertig")
        NSApp.terminate(nil)
    }

    /// Zeichnet die ersten Karten in eine PNG-Datei (FONTMANAGER_BILD) und beendet das Programm. Für Prüfungen ohne Bildschirmzugriff.
    private func snapshot() {
        let open = ProcessInfo.processInfo.environment["FONTMANAGER_OFFEN"]
        let shown = Array(rows.prefix(9).enumerated())
        let view = VStack(spacing: -10) {
            ForEach(shown, id: \.element.id) { i, row in
                Card(row: row, color: Palette.color(i), sample: "", size: 34, open: row.name == open, toggleOpen: {})
            }
        }.padding(16).frame(width: 1000).background(Color(white: 0.09)).environment(self)
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["FONTMANAGER_BILD"] ?? "/dev/null"))
        }
        NSApp.terminate(nil)
    }

    /// Aktiviert alle Familien eines Filters temporär und misst, wie lange die Oberfläche höchstens stillsteht. Danach Notausgang.
    private func massActivation() async {
        guard let manager else { return }
        search = ProcessInfo.processInfo.environment["FONTMANAGER_FILTER"] ?? "ist:mono"
        let keys = rows.map { FontKey.family($0.name) }
        var pause = Duration.zero, running = true
        let clock = Task { @MainActor in
            var last = ContinuousClock.now
            while running {
                try? await Task.sleep(for: .milliseconds(10))
                let now = ContinuousClock.now
                pause = max(pause, now - last); last = now
            }
        }
        func step(_ name: String, _ work: () async throws -> ActivationSummary?) async {
            pause = .zero
            let t = ContinuousClock.now
            let s = try? await work()
            await refresh()
            print("\(name): \(s.map(text) ?? "Fehler"); Dauer \(ContinuousClock.now - t), längste Pause der Oberfläche \(pause)")
        }
        await step("Aktivieren") {
            if case .done(let s) = try await manager.activate(keys, scope: .session, conflicts: .skip, confirmed: true) { return s }
            return nil
        }
        await step("Notausgang") { try await manager.reset() }
        running = false
        await clock.value
        NSApp.terminate(nil)
    }

    func refresh() async {
        guard let manager else { return }
        catalog = await manager.catalog
        roots = (try? manager.store.roots()) ?? []
        activeSets = (try? await manager.activeSets()) ?? []
        folderSwitches = (try? await manager.folderSwitches()) ?? [:]
        refreshRows()
        let (c, r) = (catalog, roots)
        let tree = await Task.detached { c.folderTree(r) }.value
        if tree != folderTree {
            // Neue Ordner zeigen ihre erste Ebene sofort
            expandedFolders.formUnion(Set(tree.map(\.path)).subtracting(folderTree.map(\.path)))
            folderTree = tree
        }
    }

    func sync() async {
        guard let manager else { return }
        busy = true
        defer { busy = false }
        do {
            let r = try await manager.sync { p in Task { @MainActor [weak self] in if self?.busy == true { self?.message = "Lese \(p.done) von \(p.total)" } } }
            message = "\(catalog.byFamily.count) Familien; neu \(r.added), geändert \(r.changed), verschoben \(r.moved), weg \(r.missing), unlesbar \(r.broken)"
        } catch { message = error.localizedDescription }
    }

    private func refreshRows() {
        var rule: Rule?
        searchError = ""
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            let sets = catalog.sets
            do { rule = try RuleParser.parse(search) { s in Int64(s) ?? sets.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }?.id } }
            catch { searchError = error.localizedDescription }
        }
        if !quick.isEmpty { rule = .all((rule.map { [$0] } ?? []) + QuickFilter.allCases.filter(quick.contains).map(\.rule)) }
        var allowed: Set<String>?
        switch section {
        case .active: allowed = Set(catalog.faces.filter { $0.kind.isLibrary && catalog.activePaths.contains($0.path) }.map(\.family))
        case .favorites: allowed = Set(catalog.faces.filter { catalog.favorites.contains($0.psName) }.map(\.family))
        case .installed: allowed = Set(catalog.faces.filter { $0.kind == .installed }.map(\.family))
        case .folder(let p): allowed = Set(catalog.faces(inFolder: p).map(\.family))
        case .adobe: allowed = Set(catalog.faces.filter { $0.kind == .adobe }.map(\.family))
        case .set(let id): allowed = Set(catalog.keys(inSet: id).flatMap { catalog.faces(for: $0) }.map(\.family))
        case .tag(let id): allowed = Set(catalog.faces.filter { catalog.tags(of: $0).contains(id) }.map(\.family))
        default: break
        }
        let found: [(name: String, faces: [CatalogFace])] = rule.map { catalog.families($0) }
            ?? catalog.byFamily.keys.map { n in (n, catalog.faces(for: .family(n)).filter { !$0.format.isWebFont }) }.filter { !$0.1.isEmpty }
        rows = found.filter { allowed?.contains($0.name) ?? true }.map { name, faces in
            let t = faces.reduce(into: Set<Int64>()) { $0.formUnion(catalog.tags(of: $1)) }
            return FamilyRow(name: name, styles: Set(faces.map(\.psName)).count, active: Set(faces.filter { catalog.activePaths.contains($0.path) }.map(\.psName)).count,
                             source: RootKind.allCases.filter { k in faces.contains { $0.kind == k } }.map(\.label).joined(separator: ", "),
                             tags: catalog.tags.filter { t.contains($0.id) }.map(\.name).joined(separator: ", "),
                             hearts: Set(faces.map(\.psName)).intersection(catalog.favorites).count)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let still = selection.intersection(rows.map(\.name))
        if still != selection { selection = still }
    }

    var selectedKeys: [FontKey] { selection.sorted().map { .family($0) } }

    // MARK: Vorgänge

    private func run(_ work: @escaping (FontManager) async throws -> String?) {
        guard let manager else { return }
        Task {
            busy = true
            message = "Arbeite …"
            defer { busy = false; if message == "Arbeite …" { message = "" } }
            do { if let m = try await work(manager) { message = m } } catch { message = error.localizedDescription }
            await refresh()
        }
    }

    private func text(_ s: ActivationSummary) -> String {
        var t = "\(s.activated) aktiviert, \(s.alreadyActive) schon aktiv, \(s.deactivated) deaktiviert"
        if !s.skippedConflicts.isEmpty { t += ", \(s.skippedConflicts.count) Konflikte ausgelassen" }
        if let e = s.errors.first { t += ", \(s.errors.count) Fehler (\((e.key as NSString).lastPathComponent): \(e.value))" }
        return ([t] + s.notes).joined(separator: ". ")
    }

    /// Führt eine Aktivierung aus und fragt nach, wenn der Kern eine Entscheidung braucht.
    private func attempt(_ conflicts: ConflictPolicy = .ask, _ confirmed: Bool = false,
                         _ work: @escaping (FontManager, ConflictPolicy, Bool) async throws -> ActivationResult) {
        run { m in
            switch try await work(m, conflicts, confirmed) {
            case .done(let s): return self.text(s)
            case .needsConfirmation(let n):
                self.question = Question(title: "\(n) Schnitte aktivieren?", text: "Sehr viele aktive Schriften machen Programme langsamer.",
                                         choices: [("Aktivieren", false, { self.attempt(conflicts, true, work) })])
            case .needsDecision(let c):
                let list = c.prefix(8).map { "\($0.postScriptName): aktiv \($0.activeVersion), neu \($0.newVersion)" }.joined(separator: "\n")
                self.question = Question(title: "Andere Version ist schon aktiv", text: list + (c.count > 8 ? "\nund \(c.count - 8) weitere" : ""),
                                         choices: [("Ersetzen", false, { self.attempt(.replace, confirmed, work) }), ("Überspringen", false, { self.attempt(.skip, confirmed, work) })])
            }
            return nil
        }
    }

    func activate(_ keys: [FontKey], _ scope: ActivationScope) {
        attempt { m, c, ok in try await m.activate(keys, scope: scope, conflicts: c, confirmed: ok) }
    }
    func activate(file: String, _ scope: ActivationScope) { attempt { m, c, _ in try await m.activate(file: file, scope: scope, conflicts: c) } }
    func deactivate(_ keys: [FontKey]) { run { self.text(try await $0.deactivate(keys)) } }
    func activateSet(_ id: Int64, _ scope: ActivationScope) { attempt { m, c, ok in try await m.activateSet(id, scope: scope, conflicts: c, confirmed: ok) } }
    func deactivateSet(_ id: Int64) { run { self.text(try await $0.deactivateSet(id)) } }
    func activateFolder(_ path: String, _ scope: ActivationScope) { attempt { m, c, ok in try await m.activateFolder(path, scope: scope, conflicts: c, confirmed: ok) } }
    func deactivateFolder(_ path: String) { run { self.text(try await $0.deactivateFolder(path)) } }
    /// Gilt der nächste Schalter nach oben, ist auch ein Unterordner an
    func isFolderOn(_ path: String) -> Bool { FontManager.governing(path, folderSwitches).map { folderSwitches[$0] != .off } ?? false }
    func isConnected(_ k: RootKind) -> Bool { roots.contains { $0.kind == k } }

    /// Herz an allen genannten Schnitten; haben es schon alle, geht es weg
    func toggleFavorite(_ names: [String]) {
        let names = Set(names).sorted(), on = !catalog.favorites.isSuperset(of: names)
        guard !names.isEmpty else { return }
        run { try await $0.edit { try $0.setFavorite(names, on) }; return on ? "Zu den Favoriten" : "Aus den Favoriten genommen" }
    }
    func faceNames(_ families: Set<String>) -> [String] {
        families.flatMap { catalog.faces(for: .family($0)) }.filter { !$0.format.isWebFont }.map(\.psName)
    }
    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    func prefer(_ path: String) { run { try await $0.prefer(file: path); return "Wird künftig bevorzugt" } }
    func undo() { run { "Zurückgenommen: " + (try await $0.undo().joined(separator: ", ")) } }
    func reset() {
        question = Question(title: "Alles zurücksetzen?", text: "Meldet alle Schriften ab, die dieses Programm aktiviert hat, und schaltet alle wieder ein, die es ausgeschaltet hat. Dateien, Tags und Sets bleiben.",
                            choices: [("Zurücksetzen", true, { self.run { self.text(try await $0.reset()) } })])
    }
    func edit(_ work: @escaping @Sendable (FontStore) throws -> Void) { run { try await $0.edit(work); return "Gespeichert" } }
    func createSet(_ name: String, parent: Int64?, rule: String) {
        run { m in
            let r = rule.trimmingCharacters(in: .whitespaces).isEmpty ? nil : try await m.parse(rule)
            _ = try await m.edit { try $0.createSet(name, parent: parent, rule: r) }
            return "Set angelegt"
        }
    }

    func addFolder(_ kind: RootKind) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Hinzufügen"
        guard p.runModal() == .OK, let u = p.url else { return }
        run { try await $0.addFolder(u.path, kind: kind); await self.refresh(); await self.sync(); return nil }
    }
    /// Lädt eine Familie von Google und aktiviert sie temporär (10.1)
    func loadGoogle(_ family: String, preferStatic: Bool = false) {
        run { m in
            let d = try await m.downloadGoogle(family, preferStatic: preferStatic)
            guard !d.faces.isEmpty else { return "\(family): keine lesbaren Dateien" }
            if case .done(let s) = try await m.activate(d.faces, scope: .session, conflicts: .skip, confirmed: true) {
                return "\(family): \(d.paths.count) Dateien geladen. " + self.text(s)
            }
            return nil
        }
    }
    func refreshGoogleCatalog() { run { "\(try await $0.refreshGoogleCatalog().families.count) Familien im Google-Katalog" } }

    func openAdobeFonts(_ text: String = "") { NSWorkspace.shared.open(FontManager.adobeFontsPage(searching: text)) }
    func connect(_ kind: RootKind) {
        run { m in
            try await m.addSystemFolders([kind])
            await self.refresh()
            guard self.isConnected(kind) else { return kind == .adobe ? "Kein Adobe-Ordner gefunden. Ist die Creative Cloud installiert und mindestens eine Schrift aktiviert?" : "Kein Ordner gefunden" }
            await self.sync()
            return nil
        }
    }
    func pause(_ r: Root) { run { try await $0.setPaused(r.id!, !r.paused); return nil } }
    func removeFolder(_ r: Root) {
        question = Question(title: "Ordner aus der Bibliothek nehmen?", text: "\(r.path)\n\nDie Dateien bleiben unverändert liegen. Aktivierte Schriften daraus werden abgemeldet.",
                            choices: [("Aus Bibliothek nehmen", true, { self.run { try await $0.removeFolder(r.id!); return "Ordner entfernt, Dateien unverändert" } })])
    }

    func askRemoval(_ paths: [String]) {
        run { m in
            let plan = try await m.planRemoval(paths)
            var t = plan.paths.prefix(12).joined(separator: "\n")
            if plan.paths.count > 12 { t += "\nund \(plan.paths.count - 12) weitere" }
            if plan.touchesSyncedFolder { t += "\n\nAchtung: Der Ordner wird synchronisiert. Die Dateien verschwinden auch auf anderen Geräten." }
            self.question = Question(title: "\(plan.paths.count) Dateien in den Papierkorb legen?", text: t, choices: [("In den Papierkorb", true, {
                self.run { m in
                    let r = try await m.remove(plan.confirm())
                    return "\(r.trashed.count) im Papierkorb, \(r.errors.count) Fehler" + (r.errors.first.map { ": \($0.value)" } ?? "")
                }
            })])
            return nil
        }
    }
}

extension RootKind {
    var label: String {
        switch self { case .own: "Eigene"; case .google: "Google"; case .installed: "Installiert"; case .adobe: "Adobe" }
    }
}
