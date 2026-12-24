import FontActivation
import FontIntegrations
import FontLibrary
import FontStore
import Foundation

public enum DocumentEvent: Sendable, Equatable {
    /// Aktiviert, das Programm hat sie aber noch nicht übernommen
    case activated([String])
    /// Aktiviert. Ob das Programm sie übernommen hat, sagt es nicht, und solange sein Fenster für fehlende Schriften offen ist, tut es das nicht.
    case activatedUnseen([String])
    /// Das Programm benutzt die Schriften jetzt
    case ready([String])
    /// Aktiviert, aber das Programm zeigt sie noch nicht: ein Fensterwechsel ist nötig
    case needsSwitch([String])
    case notInLibrary([String])
    /// Eine andere Version ist aktiv. Sie bleibt an, gewechselt wird nie still.
    case otherVersion([VersionConflict])
    /// Programm beendet, so viele Schriften sind wieder aus
    case released(Int)
    /// Auf eine Systemanfrage hin bereitgestellt, gilt nur in diesem Programm
    case provided([String])
    /// Das Programm lief schon vor der App und fragt deshalb nicht an
    case startedEarlier
    case notAllowed
    case failed(String)

    public func text(_ app: String) -> String {
        func list(_ n: [String]) -> String { n.prefix(4).joined(separator: ", ") + (n.count > 4 ? " und \(n.count - 4) weitere" : "") }
        return switch self {
        case .activated(let n): "Für \(app) aktiviert: \(list(n))"
        case .activatedUnseen(let n): "Für \(app) aktiviert: \(list(n)). Schließe dort das Fenster für fehlende Schriften, nach einigen Sekunden sind sie da."
        case .ready(let n): "\(app) benutzt jetzt: \(list(n))"
        case .needsSwitch(let n): "Aktiviert: \(list(n)). Wechsle kurz in ein anderes Programm und zurück, dann zeigt \(app) sie an."
        case .notInLibrary(let n): "\(app) sucht, nicht in der Bibliothek: \(list(n))"
        case .otherVersion(let c): "Andere Version ist aktiv und bleibt an: \(list(c.map { "\($0.postScriptName) \($0.activeVersion)" }))"
        case .released(let n): "\(app) beendet, \(n == 1 ? "1 Schrift" : "\(n) Schriften") wieder aus"
        case .provided(let n): "Für \(app) bereitgestellt: \(list(n))"
        case .startedEarlier: "\(app) lief schon vor dem Font-Manager. Starte \(app) einmal neu, dann bekommt es fehlende Schriften von selbst."
        case .notAllowed: "\(app) lässt sich nicht abfragen. Erlaube es unter Systemeinstellungen, Datenschutz & Sicherheit, Automation."
        case .failed(let t): "\(app) antwortet nicht wie erwartet: \(t)"
        }
    }
}

extension FontManager {
    /// Schnitt der Bibliothek zu einer Schrift aus einem Dokument. Erst der PostScript-Name, sonst Familie und Stil.
    public func match(_ m: MissingFont) -> FontKey? {
        func ok(_ f: CatalogFace) -> Bool { f.usable && !f.format.isWebFont }
        if catalog.faces(for: .face(m.postScriptName)).contains(where: ok) { return .face(m.postScriptName) }
        guard !m.family.isEmpty else { return nil }
        let style = m.style.isEmpty ? "Regular" : m.style
        return catalog.faces.first {
            ok($0) && $0.family.caseInsensitiveCompare(m.family) == .orderedSame && $0.style.caseInsensitiveCompare(style) == .orderedSame
        }.map { .face($0.psName) }
    }

    /// Beendet die Aktivierungen für ein Programm. Was aus einem anderen Grund an ist, bleibt an.
    /// - Returns: Anzahl der ausgeschalteten Dateien, nil wenn es nichts zu beenden gab
    @discardableResult
    public func release(host: DocumentHost) throws -> Int? {
        let ref = Reason.document(host.id)
        let any = try store.db.read {
            try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM activation_reason WHERE kind=? AND ref=?)", arguments: [ref.kind, ref.ref]) ?? false
        }
        guard any else { return nil }
        try store.perform("Schriften für \(host.name) ausgeschaltet", actor: host.name) {
            try $0.execute(sql: "DELETE FROM activation_reason WHERE kind=? AND ref=?", arguments: [ref.kind, ref.ref])
        }
        let r = try reconcile()
        try reloadState()
        return r.deactivated
    }
}

extension FontManager {
    /// Verzeichnis für Schriftanfragen von macOS. Je Name dieselbe Datei, die auch der Schalter in der Liste nähme.
    public func requestIndex() -> FontRequests.Index {
        let chosen = Set(choose(from: catalog.faces).map(\.fileId))
        var files: [String: String] = [:], families: [String: [String]] = [:]
        for f in catalog.faces where chosen.contains(f.fileId) && f.usable {
            guard files[f.psName] == nil else { continue }
            files[f.psName] = f.path
            if families[f.family]?.contains(f.path) != true { families[f.family, default: []].append(f.path) }
        }
        return .init(files: files, families: families)
    }
}

/// Aktiviert fehlende Schriften offener Dokumente (F15). Fragt nur, solange das Programm läuft und vorne ist.
public actor DocumentWatcher {
    private let manager: FontManager, host: any DocumentHost
    private let refocuses: Bool, report: @Sendable (DocumentEvent) -> Void
    /// Je Dokument schon versuchte Schriften. Was du danach von Hand ausschaltest, bleibt so aus.
    private var tried: [String: Set<MissingFont>] = [:]
    /// Aktiviert, vom Programm noch nicht übernommen, mit Zahl der Abfragen seitdem
    private var waiting: [MissingFont: Int] = [:]
    private var reported: Set<MissingFont> = []
    private var lastError: HostError?
    private var released = false
    /// Je Programmstart einmal nach der Erlaubnis gefragt
    private var asked = false
    private var loop: Task<Void, Never>?

    public init(manager: FontManager, host: any DocumentHost, refocuses: Bool = true, report: @escaping @Sendable (DocumentEvent) -> Void) {
        self.manager = manager; self.host = host; self.refocuses = refocuses; self.report = report
    }

    public func start(every interval: Duration = .seconds(3)) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                // Ohne Erlaubnis selten fragen, das Programm wird dabei nicht angesprochen
                let pause = await self?.lastError == .notAllowed ? .seconds(60) : interval
                try? await Task.sleep(for: pause)
            }
        }
    }

    public func stop() { loop?.cancel(); loop = nil }

    /// Eine Abfrage. `always` fragt auch, wenn das Programm im Hintergrund ist.
    public func tick(always: Bool = false) async {
        guard host.isRunning() else {
            tried = [:]; waiting = [:]; reported = []; lastError = nil; asked = false
            guard !released else { return }
            do { if let n = try await manager.release(host: host) { report(.released(n)) }; released = true } catch { fail(.failed(error.localizedDescription)) }
            return
        }
        released = false
        // Vor der ersten Abfrage: Sonst löst erst `osascript` die Frage von macOS aus, und dessen Zeitgrenze läuft ab, bevor jemand geantwortet hat
        if !asked {
            guard let ok = await host.requestPermission() else { return }
            asked = true
            guard ok else { fail(.notAllowed); return }
        }
        guard always || host.isFrontmost() || !waiting.isEmpty else { return }
        do {
            let docs = try await host.openDocuments()
            lastError = nil
            try await handle(docs)
        } catch HostError.busy { // Dialog offen oder Dokument lädt: beim nächsten Mal wieder
        } catch { fail(error as? HostError ?? .failed(error.localizedDescription)) }
    }

    /// Derselbe Fehler wird nur einmal gemeldet
    private func fail(_ e: HostError) {
        guard e != lastError else { return }
        lastError = e
        switch e { case .notAllowed: report(.notAllowed); case .failed(let t): report(.failed(t)); case .busy: break }
    }

    private func handle(_ docs: [OpenDocument]) async throws {
        let ids = Set(docs.map(\.id))
        tried = tried.filter { ids.contains($0.key) }
        settle(Set(docs.flatMap(\.missing)))

        var found: [(font: MissingFont, key: FontKey)] = [], unknown: [MissingFont] = [], seen = Set<MissingFont>()
        for d in docs {
            for f in d.missing where !tried[d.id, default: []].contains(f) {
                // Nicht Gefundenes bleibt offen: Kommt die Schrift später in die Bibliothek, geht sie an
                guard let k = await manager.match(f) else { if reported.insert(f).inserted { unknown.append(f) }; continue }
                tried[d.id, default: []].insert(f)
                if seen.insert(f).inserted { found.append((f, k)) }
            }
        }
        if !unknown.isEmpty { report(.notInLibrary(unknown.map(\.label))) }
        guard !found.isEmpty else { return }

        let result = try await manager.activate(found.map(\.key), scope: .session, reason: .document(host.id), conflicts: .skip,
                                                confirmed: found.count <= FontManager.confirmationLimit, actor: host.name)
        guard case .done(let s) = result else { report(.failed("\(found.count) fehlende Schriften auf einmal, bitte von Hand aktivieren")); return }
        if !s.skippedConflicts.isEmpty { report(.otherVersion(s.skippedConflicts)) }
        if let e = s.errors.first { report(.failed("\((e.key as NSString).lastPathComponent): \(e.value)")) }
        let blocked = Set(s.skippedConflicts.map(\.postScriptName)), active = await manager.catalog.activePaths, catalog = await manager.catalog
        let on = found.filter { x in !blocked.contains(x.key.key) && catalog.faces(for: x.key).contains { active.contains($0.path) } }
        guard !on.isEmpty else { return }
        if host.confirms { for x in on { waiting[x.font] = 0 } }
        report(host.confirms ? .activated(on.map(\.font.label)) : .activatedUnseen(on.map(\.font.label)))
        if refocuses, host.isFrontmost() { await host.refocus() }
    }

    /// Was nicht mehr fehlt, hat das Programm übernommen. Nach zwei Abfragen ohne Wirkung sagt die App, was zu tun ist.
    private func settle(_ missing: Set<MissingFont>) {
        let gone = waiting.keys.filter { !missing.contains($0) }
        for f in gone { waiting[f] = nil }
        // Ist das Dokument inzwischen zu, sagt das nichts über die Schrift
        let ready = gone.filter { f in tried.values.contains { $0.contains(f) } }
        if !ready.isEmpty { report(.ready(ready.map(\.label).sorted())) }
        for f in waiting.keys { waiting[f]! += 1 }
        let stuck = waiting.filter { $0.value >= 2 }.keys
        for f in stuck { waiting[f] = nil }
        if !stuck.isEmpty { report(.needsSwitch(stuck.map(\.label).sorted())) }
    }
}
