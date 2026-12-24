import AppKit
import FontActivation
import FontAnalysis
import FontBridge
import FontIntegrations
import FontLibrary
import FontManagerCore
import FontStore
import Observation
import SwiftUI

struct FamilyRow: Identifiable, Hashable {
    var id: String { name }
    var name: String, styles: Int, active: Int, source: String, tags: String
    /// Schnitte mit Herz
    var hearts = 0
    /// PostScript-Namen aller Schnitte
    var names: [String] = []
    /// Schnitt für die Probe. Fertig ausgesucht, damit beim Rollen nichts zu rechnen bleibt
    var probe: CatalogFace?
    /// Umfang der Strichstärken in Worten
    var range = ""
    /// Achsen, falls es eine variable Fassung gibt
    var axes: Set<String> = []
    var form: FaceForm?
    var isVariable: Bool { !axes.isEmpty }
    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.styles == b.styles && a.active == b.active && a.source == b.source && a.tags == b.tags && a.hearts == b.hearts && a.axes == b.axes && a.form?.form == b.form?.form && a.probe?.path == b.probe?.path
    }
    func hash(into h: inout Hasher) { h.combine(name) }
}

/// Deutsche Namen der üblichen Achsen
enum AxisName {
    static func label(_ tag: String) -> String {
        ["wght": "Strichstärke", "wdth": "Breite", "slnt": "Neigung", "ital": "Kursiv", "opsz": "Optische Größe", "MONO": "Mono", "SERF": "Serifen", "XHGT": "x-Höhe", "CONT": "Kontrast"][tag] ?? tag
    }
    static func list(_ axes: Set<String>) -> String {
        let order = ["wght", "wdth", "opsz", "slnt", "ital"]
        return (order.filter(axes.contains) + axes.subtracting(order).sorted()).map(label).joined(separator: ", ")
    }
}

/// Deutsche Namen für Strichstärken
enum WeightName {
    static func label(_ w: Int) -> String {
        switch w { case ..<150: "Haarfein"; case ..<250: "Fein"; case ..<350: "Leicht"; case ..<450: "Normal"; case ..<550: "Medium"; case ..<650: "Halbfett"; case ..<750: "Fett"; case ..<850: "Extrafett"; default: "Schwarz" }
    }
}

enum Section: Hashable {
    case all, active, favorites, adobe, installed, google, folder(String), sets, set(Int64), tag(Int64), duplicates, related, problems, folders, history
}

/// Ein Schnitt mit allen Dateien, in denen er vorliegt
struct StyleGroup: Identifiable {
    var id: String { face.psName }
    let face: CatalogFace, files: [CatalogFace]
}

/// Reihenfolge der Familien in Liste und Kacheln
enum RowOrder: String, CaseIterable {
    case name, foundry
    var title: String { switch self { case .name: "Name"; case .foundry: "Foundry" } }
}

/// `compact` ist die Liste: Name und Probe in einer Zeile, der Name obenbündig. `browse` sind die Kacheln
enum ViewMode: String { case compact, browse }

/// Großansicht einer Familie. `from` ist die Kachel, aus der sie aufgeht, in Fensterkoordinaten
struct Stage: Equatable {
    var family: String, from: CGRect?
    /// Zeichen der Kachel, aus der sie aufgeht. Leer, wenn sie aus der Liste kommt
    var text = ""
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
    var filters: Set<FilterOption> = [] { didSet { refreshRows() } }
    /// Familien je Filter in der ganzen Bibliothek
    private(set) var filterCounts: [FilterOption: Int] = [:]
    var filtersOpen = UserDefaults.standard.bool(forKey: "filter.offen") { didSet { UserDefaults.standard.set(filtersOpen, forKey: "filter.offen") } }
    var stage: Stage? { didSet { if stage == nil { deep = false } } }
    var colorMode = ColorMode(rawValue: UserDefaults.standard.string(forKey: "farbe") ?? "") ?? (UserDefaults.standard.object(forKey: "stoebern.farbe") as? Bool == false ? .none : .form) {
        didSet { if oldValue != .none { lastColor = oldValue }; UserDefaults.standard.set(colorMode.rawValue, forKey: "farbe"); refreshTones() }
    }
    @ObservationIgnored private(set) var lastColor = ColorMode.form
    var tones: [String: Palette.Pair] = [:]
    /// Das Set, für das gerade Schriften ausgesucht werden
    var picking: FontSet?
    var stageTab = StageTab.overview
    /// Zählt hoch, wenn die Großansicht zurück in die Kachel soll
    var stageClose = 0
    var rows: [FamilyRow] = []
    var folderTree: [FolderNode] = []
    var folderSwitches: [String: FolderSwitch] = [:]
    var expandedFolders: Set<String> = []
    var selection: Set<String> = [] { didSet { if let a = anchor, !selection.contains(a) { anchor = selection.count == 1 ? selection.first : nil } else if anchor == nil { anchor = selection.first } } }
    /// Zuletzt angeklickte Familie, von hier aus gehen Umschalttaste und Pfeile weiter
    private(set) var anchor: String?
    var view = ViewMode(rawValue: UserDefaults.standard.string(forKey: "darstellung") ?? "") ?? .compact { didSet { UserDefaults.standard.set(view.rawValue, forKey: "darstellung") } }
    var order = RowOrder(rawValue: UserDefaults.standard.string(forKey: "reihenfolge") ?? "") ?? .name { didSet { UserDefaults.standard.set(order.rawValue, forKey: "reihenfolge"); refreshRows() } }
    /// Überschriften über der ersten Familie jeder Gruppe, mit Zahl der Familien
    private(set) var groupHeads: [String: (title: String, count: Int)] = [:]
    var tab = DetailTab(rawValue: UserDefaults.standard.string(forKey: "reiter") ?? "") ?? .styles { didSet { UserDefaults.standard.set(tab.rawValue, forKey: "reiter") } }
    var sidebar = UserDefaults.standard.object(forKey: "seitenleiste") as? Bool ?? true { didSet { UserDefaults.standard.set(sidebar, forKey: "seitenleiste") } }
    /// Zählt hoch, wenn der Cursor ins Suchfeld soll
    var searchCall = 0
    /// Steigt beim Vergrößern und sinkt beim Verkleinern der Kacheln über das Menü
    var zoomCall = 0
    /// Familien, deren Schnitte in der Liste aufgeklappt sind
    var openRows: Set<String> = []
    /// Diese Zeile soll ins Bild rollen: bei Pfeiltasten und beim Wechsel zur Liste, nicht beim Klicken
    var scrollTarget: String?
    /// Rollt die Liste gerade? Dann hebt der Zeiger keine Zeilen hervor
    @ObservationIgnored var rolling = false
    @ObservationIgnored let board = Board()
    /// Im Probelauf bleibt der echte Zeiger außen vor, nur die Prüfung des Zeigers selbst schaltet ihn ein
    @ObservationIgnored var probesPointer = false
    /// Liegt die Großansicht über dem Fenster? Was darunter ist, wird unscharf
    var deep = false
    let demo = ProcessInfo.processInfo.environment["FONTMANAGER_PROBELAUF"].map { ["fenster", "klicks", "zeiger"].contains($0) } ?? false
    /// Nur für den Rundgang: zeigt eine Zeile, ein Set oder eine Kachel wie beim Überfahren
    var demoHover: String?
    var demoTile: Int?
    /// Nur für Rundgang und Klickprobe: öffnet die Kachel mit dieser Nummer wie ein ⌥-Klick
    var demoOpen: Int?
    var message = ""
    var searchError = ""
    /// Zählt hoch, wenn ein neuer Google-Katalog da ist
    var googleVersion = 0
    var busy = false
    var question: Question?
    private var bridge: BridgeServer?
    /// Programme, für die fehlende Schriften von selbst angehen (F15). Von Anfang an alle; macOS fragt bei InDesign und Illustrator einmal nach der Erlaubnis
    private(set) var automatic = Set(DesignProgram.allCases.filter { UserDefaults.standard.object(forKey: $0.key) as? Bool ?? true })
    /// Letzte Meldung je Programm, für Menüleiste und Einstellungen
    private(set) var programNotes: [DesignProgram: String] = [:]
    @ObservationIgnored private var watchers: [DesignProgram: DocumentWatcher] = [:]
    @ObservationIgnored private var requests: FontRequests?
    @ObservationIgnored private var indexing: Task<Void, Never>?
    @ObservationIgnored private var indexed = -1

    init() {
        // Der Rundgang für Bilder rührt die Schriftverwaltung von macOS nicht an
        do { manager = demo ? try FontManager(system: DemoFontSystem()) : try FontManager() } catch {
            manager = nil
            message = "Datenbank lässt sich nicht öffnen: \(error.localizedDescription)"
        }
        Task { await launch() }
    }

    private func launch() async {
        guard let manager else { return }
        await manager.setChangeHandler { [weak self] in Task { @MainActor in self?.updateRequests(); await self?.refresh() } }
        do {
            try await manager.start()
            try await manager.backupIfNeeded()
            await refresh()
            if roots.isEmpty { section = .folders; message = "Füge zuerst einen Ordner mit Schriften hinzu." } else { await sync() }
            await manager.startWatching()
            startAssistant(manager)
            DesignProgram.allCases.forEach(watch)
            switch ProcessInfo.processInfo.environment["FONTMANAGER_PROBELAUF"] {
            case "ansichten": await walkThrough()
            case "aktivieren": await massActivation()
            case "fenster": await windowTour()
            case "klicks": await clickTest()
            case "zeiger": await pointerTest()
            case "rollen": await scrollTest()
            case "erlaubnis": await permissionTest()
            default: break
            }
        } catch { message = error.localizedDescription }
    }

    /// Löst nur die macOS-Abfrage aus und liest danach die Version von InDesign
    private func permissionTest() async {
        let host = InDesignHost(), ok = await host.requestPermission()
        print("Erlaubnis: \(ok.map { $0 ? "ja" : "nein" } ?? "InDesign läuft nicht")")
        if ok == true { do { print("Version: \(try await host.version())") } catch { print("Fehler: \(error)") } }
        fflush(stdout)
        NSApp.terminate(nil)
    }

    func setAutomatic(_ p: DesignProgram, _ on: Bool) {
        if on { automatic.insert(p) } else { automatic.remove(p) }
        UserDefaults.standard.set(on, forKey: p.key)
        watch(p)
    }

    private func note(_ p: DesignProgram, _ e: DocumentEvent) { programNotes[p] = e.text(p.name); message = e.text(p.name) }

    /// Testläufe sprechen kein Programm an
    private func watch(_ p: DesignProgram) {
        programNotes[p] = nil
        guard let manager, ProcessInfo.processInfo.environment["FONTMANAGER_PROBELAUF"] == nil else { return }
        let on = automatic.contains(p), host: any DocumentHost
        switch p {
        case .indesign: host = InDesignHost()
        case .illustrator: let s = manager.system; host = IllustratorHost { s.activePath(for: $0) != nil }
        case .photoshop: answerRequests(on); return
        }
        let old = watchers[p], new = on ? DocumentWatcher(manager: manager, host: host) { [weak self] e in Task { @MainActor in self?.note(p, e) } } : nil
        watchers[p] = new
        Task { await old?.stop(); await new?.start() }
    }

    /// Photoshop fragt macOS nach fehlenden Schriften, die App antwortet. Dafür muss sie vor Photoshop laufen.
    private func answerRequests(_ on: Bool) {
        let id = DesignProgram.photoshop.bundleID
        if on, requests == nil {
            requests = FontRequests(serves: { FontRequests.bundleID($0) == id }) { [weak self] paths in
                Task { @MainActor in
                    guard let self else { return }
                    let names = self.catalog.faces.filter { paths.contains($0.path) }.map { "\($0.family) \($0.style)" }
                    self.note(.photoshop, .provided(names))
                }
            }
            if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { note(.photoshop, .startedEarlier) }
        }
        requests?.setOn(on)
        updateRequests()
    }

    /// Nur, wenn sich die Bibliothek selbst ändert, nicht bei jedem Schalten: Das Verzeichnis kostet rund 0,2 s im Hintergrund
    private func updateRequests() {
        guard let manager, let requests, automatic.contains(.photoshop) else { return }
        indexing?.cancel()
        indexing = Task {
            try? await Task.sleep(for: .milliseconds(300))
            let version = await manager.libraryVersion
            guard !Task.isCancelled, version != indexed else { return }
            indexed = version
            requests.update(await manager.requestIndex())
        }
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
        let (tree, counts) = await Task.detached { (c.folderTree(r), FilterOption.counts(c)) }.value
        filterCounts = counts
        if tree != folderTree {
            // Neue Ordner zeigen ihre erste Ebene sofort
            expandedFolders.formUnion(Set(tree.map(\.path)).subtracting(folderTree.map(\.path)))
            folderTree = tree
        }
        refreshTones()
        warm()
    }

    func sync() async {
        guard let manager else { return }
        busy = true
        defer { busy = false }
        do {
            let r = try await manager.sync { p in Task { @MainActor [weak self] in if self?.busy == true { self?.message = "Lese \(p.done) von \(p.total)" } } }
            await refresh()
            let n = try await manager.measureForms { p in Task { @MainActor [weak self] in if self?.busy == true { self?.message = "Messe Formen, \(p.done) von \(p.total)" } } }
            let f = try await manager.fillFoundries()
            if n > 0 || f > 0 { await refresh() }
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
        if !filters.isEmpty { rule = .all((rule.map { [$0] } ?? []) + [FilterOption.rule(filters)]) }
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
            let weights = faces.filter { $0.usable && !$0.italic }.map(\.weight), ends = [weights.min(), weights.max()].compactMap { $0.map(WeightName.label) }
            return FamilyRow(name: name, styles: Set(faces.map(\.psName)).count, active: Set(faces.filter { catalog.activePaths.contains($0.path) }.map(\.psName)).count,
                             source: RootKind.allCases.filter { k in faces.contains { $0.kind == k } }.map(\.label).joined(separator: ", "),
                             tags: catalog.tags.filter { t.contains($0.id) }.map(\.name).joined(separator: ", "),
                             hearts: Set(faces.map(\.psName)).intersection(catalog.favorites).count, names: Array(Set(faces.map(\.psName))),
                             probe: Specimen.regular(faces),
                             range: Set(ends).count == 2 ? ends.joined(separator: " bis ") : ends.first ?? "",
                             axes: Set(faces.flatMap(\.axes)), form: catalog.forms[name])
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        groupHeads = [:]
        if order == .foundry {
            let groups = Dictionary(grouping: rows) { familyFoundry($0.name) }
            // Ohne Angabe ans Ende
            let names = groups.keys.sorted { a, b in a.isEmpty != b.isEmpty ? b.isEmpty : a.localizedStandardCompare(b) == .orderedAscending }
            rows = names.flatMap { groups[$0]! }
            for n in names { groupHeads[groups[n]![0].name] = (n.isEmpty ? "Ohne Angabe" : n, groups[n]!.count) }
        }
        let still = selection.intersection(rows.map(\.name))
        if still != selection { selection = still }
    }

    @ObservationIgnored private var warming: Task<Void, Never>?
    /// Öffnet die Schriften der Liste im Voraus abseits der Oberfläche
    private func warm() {
        warming?.cancel()
        let probes = rows.compactMap { r in r.probe.map { ($0, FamilyName.split(r.name).0) } }
        let d = UserDefaults.standard, size = d.object(forKey: "probegroesse.kompakt") as? Double ?? 20
        warming = Task.detached(priority: .utility) {
            for (f, t) in probes.prefix(4000) { if Task.isCancelled { return }; FontCache.prime(f, size, t) }
        }
    }
    /// Familien zu einem Suchtext, dieselbe Sprache wie im Suchfeld. Leer bei einem Tippfehler in der Regel
    func names(matching text: String, _ filters: Set<FilterOption> = []) -> [String] {
        let sets = catalog.sets
        var rules: [Rule] = []
        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let r = try? RuleParser.parse(text, resolveSet: { s in Int64(s) ?? sets.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }?.id }) else { return [] }
            rules.append(r)
        }
        if !filters.isEmpty { rules.append(FilterOption.rule(filters)) }
        let found = rules.isEmpty ? catalog.byFamily.keys.filter { n in catalog.faces(for: .family(n)).contains { !$0.format.isWebFont } } : catalog.families(.all(rules)).map(\.name)
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var selectedKeys: [FontKey] { selection.sorted().map { .family($0) } }

    /// Klick in Liste oder Kachel: Ist die Familie schon allein gewählt, klappt die Schriftübersicht wieder ein
    func click(_ name: String, adding: Bool = false, extending: Bool = false) {
        if !adding, !extending, selection == [name] { selection = [] } else { select(name, adding: adding, extending: extending) }
    }
    /// Wählt eine Familie, mit ⌘ kommt sie dazu oder geht weg, mit ⇧ alles bis dorthin
    func select(_ name: String, adding: Bool = false, extending: Bool = false) {
        if extending, let a = anchor, let i = rows.firstIndex(where: { $0.name == a }), let j = rows.firstIndex(where: { $0.name == name }) {
            selection.formUnion(rows[min(i, j)...max(i, j)].map(\.name))
        } else if adding {
            if selection.contains(name) { selection.remove(name) } else { selection.insert(name); anchor = name }
        } else {
            selection = [name]
            anchor = name
        }
    }
    /// Leertaste: Ist alles Gewählte schon an, geht es aus, sonst an
    func toggleSelection() -> Bool {
        let chosen = rows.filter { selection.contains($0.name) }
        guard !chosen.isEmpty else { return false }
        setActive(selectedKeys, !chosen.allSatisfy { $0.active > 0 })
        return true
    }
    func setActive(_ keys: [FontKey], _ on: Bool) { on ? activate(keys, .session) : deactivate(keys) }
    func faces(_ family: String) -> [CatalogFace] { catalog.faces(for: .family(family)).filter { !$0.format.isWebFont } }
    /// Jeder Schnitt einmal. Gibt es ihn in mehreren Dateien (OTF und TTF, Kopien), steht die aktive vorne, sonst die erste lesbare.
    func styles(_ family: String) -> [StyleGroup] {
        var order: [String] = [], groups: [String: [CatalogFace]] = [:]
        for f in faces(family) { if groups[f.psName] == nil { order.append(f.psName) }; groups[f.psName, default: []].append(f) }
        return order.map { n in
            let g = groups[n]!
            return StyleGroup(face: g.first { catalog.activePaths.contains($0.path) } ?? g.first(where: \.usable) ?? g[0], files: g)
        }
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Kopiert"
    }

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
    /// Gehört die Familie schon in dieses Set?
    func sets(of family: String) -> [FontSet] { catalog.sets.filter { !$0.isSmart && (catalog.members[$0.id] ?? []).contains(.family(family)) } }
    func open(_ family: String, from: CGRect? = nil, text: String = "") { stageTab = .overview; stage = Stage(family: family, from: from, text: text) }
    func faceNames(_ families: Set<String>) -> [String] { families.flatMap(faces).map(\.psName) }
    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    func prefer(_ path: String) { run { try await $0.prefer(file: path); return "Wird künftig bevorzugt" } }
    func undo() { run { "Zurückgenommen: " + (try await $0.undo().joined(separator: ", ")) } }
    func reset() {
        question = Question(title: "Alles zurücksetzen?", text: "Meldet alle Schriften ab, die dieses Programm aktiviert hat, und schaltet alle wieder ein, die es ausgeschaltet hat. Dateien, Tags und Sets bleiben.",
                            choices: [("Zurücksetzen", true, { self.run { self.text(try await $0.reset()) } })])
    }
    func edit(_ work: @escaping @Sendable (FontStore) throws -> Void) { run { try await $0.edit(work); return "Gespeichert" } }
    /// Aus dem zarten Ordner heraus: anlegen und gleich Schriften aussuchen
    func createSet(named name: String) {
        run { m in
            let id = try await m.edit { try $0.createSet(name, parent: nil, rule: nil) }
            // Gleich öffnen, das übrige Auffrischen folgt danach
            self.catalog = await m.catalog
            self.section = .set(id)
            return "Set angelegt"
        }
    }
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
    /// Prüft den Schlüssel bei Google und legt ihn in den Schlüsselbund. Eine Meldung nur bei Fehlern
    func connectGoogle(_ key: String) async -> String? {
        guard let manager else { return "Keine Datenbank" }
        do { let c = try await manager.connectGoogle(key: key); googleVersion += 1; message = "Google Fonts verbunden, \(c.families.count.formatted()) Familien"; return nil }
        catch { return error.localizedDescription }
    }
    /// Liegt schon ein Google-Bestand im Ordner der App, der noch nicht zur Bibliothek gehört?
    var unusedGoogleFolder: String? {
        guard let p = manager?.googleFolder, !roots.contains(where: { $0.kind == .google }), FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }
    func addGoogleFolder() {
        guard let p = unusedGoogleFolder else { return }
        run { try await $0.addFolder(p, kind: .google); await self.refresh(); await self.sync(); return nil }
    }
    func refreshGoogleCatalog() { run { let n = try await $0.refreshGoogleCatalog().families.count; self.googleVersion += 1; return "\(n.formatted()) Familien im Google-Katalog" } }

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
            t += "\n\nZusammen \(plan.bytes.formatted(.byteCount(style: .file))). Von jeder Schrift bleibt mindestens ein bitgleiches Exemplar. War eine entfernte Datei aktiv, übernimmt das verbleibende."
            if plan.touchesSyncedFolder { t += "\n\nAchtung: Der Ordner wird synchronisiert. Die Dateien verschwinden auch auf anderen Geräten." }
            self.question = Question(title: "\(UI.count(plan.paths.count, "Datei", "Dateien")) in den Papierkorb legen?", text: t, choices: [("In den Papierkorb", true, {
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
