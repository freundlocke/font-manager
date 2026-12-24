import FontActivation
import FontLibrary
import FontStore
import Foundation
import GRDB

public enum Reason: Sendable, Equatable {
    case manual, set(Int64), folder(String), document(String), assistant
    var kind: String { switch self { case .manual: "manual"; case .set: "set"; case .folder: "folder"; case .document: "document"; case .assistant: "assistant" } }
    var ref: String { switch self { case .set(let i): String(i); case .folder(let p), .document(let p): p; default: "" } }
}

public struct VersionConflict: Sendable, Equatable {
    public var postScriptName: String
    public var activePath: String, activeVersion: String
    public var newPath: String, newVersion: String
}

public struct ActivationSummary: Sendable, Equatable {
    public var activated = 0, alreadyActive = 0, deactivated = 0
    public var errors: [String: String] = [:]
    public var skippedConflicts: [VersionConflict] = []
    /// Hinweise, die der Nutzer kennen sollte
    public var notes: [String] = []
}

public enum ActivationResult: Sendable, Equatable {
    case done(ActivationSummary)
    /// Andere Version ist aktiv. Nichts wurde geändert, die Entscheidung liegt beim Nutzer.
    case needsDecision([VersionConflict])
    /// Sehr viele Schnitte. Nichts wurde geändert.
    case needsConfirmation(faces: Int)
}

public enum ConflictPolicy: Sendable { case ask, replace, skip }

public enum FontState: String, Sendable { case off, session, persistent, system, disabled }

extension FontManager {
    public static let confirmationLimit = 200

    // MARK: Auswahl

    /// Wählt zu Familien und Schnitten die Dateien aus. Je PostScript-Name genau eine: erst die bevorzugte, dann die höchste Version.
    public func chooseFiles(_ keys: [FontKey]) throws -> [CatalogFace] { choose(from: keys.flatMap { catalog.faces(for: $0) }) }

    func choose(from faces: [CatalogFace]) -> [CatalogFace] {
        let preferred = (try? store.db.read { db in
            try Row.fetchAll(db, sql: "SELECT psName, sha256 FROM preferred_file").reduce(into: [String: String]()) { $0[$1[0]] = $1[1] }
        }) ?? [:]
        var wanted: [String: [CatalogFace]] = [:], order: [String] = []
        for f in faces where f.usable && !f.format.isWebFont && f.kind.isLibrary {
            if wanted[f.psName] == nil { order.append(f.psName) }
            wanted[f.psName, default: []].append(f)
        }
        let ids = Set(faces.map(\.fileId))
        let namesPerFile = Dictionary(grouping: catalog.faces.filter { ids.contains($0.fileId) }, by: \.fileId).mapValues { $0.map(\.psName) }
        let facesPerFile = Dictionary(grouping: wanted.values.joined(), by: \.fileId).mapValues { Set($0.map(\.psName)).count }
        func better(_ a: CatalogFace, _ b: CatalogFace) -> Bool {
            let pa = preferred[a.psName] == a.sha256 && a.sha256 != nil, pb = preferred[b.psName] == b.sha256 && b.sha256 != nil
            if pa != pb { return pa }
            if a.version != b.version { return a.version > b.version }
            let na = facesPerFile[a.fileId] ?? 1, nb = facesPerFile[b.fileId] ?? 1
            if na != nb { return na > nb }
            return a.path.utf8.count != b.path.utf8.count ? a.path.utf8.count < b.path.utf8.count : a.path < b.path
        }
        var covered = Set<String>(), files: [CatalogFace] = [], chosen = Set<Int64>()
        for name in order where !covered.contains(name) {
            guard let best = wanted[name]?.min(by: better), chosen.insert(best.fileId).inserted else { continue }
            files.append(best)
            covered.formUnion(namesPerFile[best.fileId] ?? [])
        }
        return files
    }

    /// Legt fest, welche Datei für diesen Schnitt künftig aktiviert wird.
    public func prefer(file path: String) throws {
        let faces = catalog.faces.filter { $0.path == path }
        guard let hash = faces.first?.sha256 else { throw StoreError.notFound(path) }
        try store.perform("Bevorzugte Datei gewählt") { db in
            for f in faces {
                try db.execute(sql: "DELETE FROM preferred_file WHERE psName=?", arguments: [f.psName])
                try db.execute(sql: "INSERT INTO preferred_file(psName, sha256) VALUES(?,?)", arguments: [f.psName, hash])
            }
        }
        preferenceChanged()
    }

    /// Installierte und Adobe-Schriften der Auswahl. Ein Schnitt, den schon eine Datei der Bibliothek liefert, fehlt hier, sonst wäre er doppelt aktiv.
    private func systemFiles(_ keys: [FontKey], besides files: [CatalogFace]) -> [CatalogFace] {
        let ids = Set(files.map(\.fileId))
        let covered = ids.isEmpty ? [] : Set(catalog.faces.filter { ids.contains($0.fileId) }.map(\.psName))
        var seen = Set<Int64>()
        return keys.flatMap { catalog.faces(for: $0) }.filter { f in
            !f.kind.isLibrary && f.usable && !f.format.isWebFont && !covered.contains(f.psName) && seen.insert(f.fileId).inserted
        }
    }

    // MARK: Aktivieren

    public func activate(_ keys: [FontKey], scope: ActivationScope, reason: Reason = .manual, conflicts: ConflictPolicy = .ask,
                         confirmed: Bool = false, actor: String = "Nutzer") throws -> ActivationResult {
        let files = try chooseFiles(keys), installed = systemFiles(keys, besides: files)
        if files.isEmpty && installed.isEmpty {
            throw StoreError.notFound("aktivierbare Schrift zu \(keys.map(\.key).prefix(3).joined(separator: ", "))")
        }
        return try activate(files: files, installed: installed, scope: scope, reason: reason, conflicts: conflicts, confirmed: confirmed, actor: actor)
    }

    /// Aktiviert genau diese Datei, unabhängig von der automatischen Auswahl.
    public func activate(file path: String, scope: ActivationScope, reason: Reason = .manual, conflicts: ConflictPolicy = .ask,
                         actor: String = "Nutzer") throws -> ActivationResult {
        guard let f = catalog.faces.first(where: { $0.path == path && $0.usable }) else { throw StoreError.notFound(path) }
        guard !f.format.isWebFont else { throw FontSystemError("Diese Datei lässt sich nicht aktivieren") }
        let library = f.kind.isLibrary
        return try activate(files: library ? [f] : [], installed: library ? [] : [f], scope: scope, reason: reason, conflicts: conflicts, confirmed: true, actor: actor)
    }

    /// `installed` sind Schriften, die schon im System liegen: Sie werden nur eingeschaltet, nie angemeldet.
    func activate(files: [CatalogFace], installed: [CatalogFace], scope: ActivationScope, reason: Reason, conflicts policy: ConflictPolicy,
                          confirmed: Bool, actor: String) throws -> ActivationResult {
        var summary = ActivationSummary()
        let off = try disabledInstalled()
        // Was schon an ist, braucht keine Prüfung auf andere Versionen und keine Rückfrage
        let hidden = installed.filter { !catalog.activePaths.contains($0.path) }
        let ids = Set((files + hidden).map(\.fileId))
        let all = catalog.faces.filter { ids.contains($0.fileId) }
        if !confirmed, all.count > Self.confirmationLimit { return .needsConfirmation(faces: all.count) }

        var found: [VersionConflict] = [], blocked = Set<Int64>(), identical = Set<Int64>()
        var replace = Set<String>()
        for f in all {
            guard let active = system.activePath(for: f.psName), active != f.path else { continue }
            let other = catalog.byName[f.psName]?.map { catalog.faces[$0] }.first { $0.path == active }
            if let h = other?.sha256, h == f.sha256 { blocked.insert(f.fileId); identical.insert(f.fileId); continue } // bitgleich, schon da
            found.append(VersionConflict(postScriptName: f.psName, activePath: active, activeVersion: other?.version.description ?? "unbekannt",
                                         newPath: f.path, newVersion: f.version.description))
            switch policy {
            case .ask: break
            case .skip: blocked.insert(f.fileId)
            case .replace:
                if active.hasPrefix("/System/") {
                    blocked.insert(f.fileId)
                    summary.errors[f.psName] = "Systemschriften lassen sich nicht ersetzen"
                } else { replace.insert(active) }
            }
        }
        if policy == .ask, !found.isEmpty { return .needsDecision(found) }
        if policy == .skip { summary.skippedConflicts = found }
        summary.alreadyActive += identical.count

        let go = files.filter { !blocked.contains($0.fileId) }
        let on = installed.filter { !blocked.contains($0.fileId) }
        let enable = Set(on.filter { off.contains($0.path) || !catalog.activePaths.contains($0.path) }.map(\.path))
        // Was jemand außerhalb der App ausgeschaltet hat, erst als ausgeschaltet vermerken. So führt Rückgängig dorthin zurück.
        for p in enable.subtracting(off) {
            try store.db.write { try $0.execute(sql: "INSERT OR IGNORE INTO disabled_installed(path) VALUES(?)", arguments: [p]) }
        }
        let chosen = go + on
        var title = chosen.count == 1 ? "\(chosen[0].fullName) aktiviert" : "\(chosen.count) Schriften aktiviert"
        if case .folder(let p) = reason { title = "Ordner \((p as NSString).lastPathComponent) eingeschaltet" }
        try store.perform(title, actor: actor) { db in
            for p in replace { try Self.turnOff(db, p, library: self.isLibrary(p)) }
            // Der Schalter eines Ordners gilt auch für alle Unterordner, frühere Schalter darin verfallen
            if case .folder(let p) = reason {
                try Self.clearFolder(db, p)
                try db.execute(sql: "INSERT INTO active_folder(path, scope) VALUES(?,?)", arguments: [p, scope.rawValue])
            }
            // Von Hand und dauerhaft: wieder ganz normal an. Sonst nur so lange, wie der Grund besteht.
            let lasting = reason == .manual && scope == .persistent
            if lasting { for p in enable { try db.execute(sql: "DELETE FROM disabled_installed WHERE path=?", arguments: [p]) } }
            for f in go + (lasting ? [] : on.filter { reason != .manual || enable.contains($0.path) }) {
                try db.execute(sql: "INSERT INTO activation_reason(fileId, scope, kind, ref) VALUES(?,?,?,?) ON CONFLICT(fileId, kind, ref) DO UPDATE SET scope=excluded.scope",
                               arguments: [f.fileId, scope.rawValue, reason.kind, reason.ref])
            }
            if case .set(let id) = reason {
                try db.execute(sql: "DELETE FROM set_excluded WHERE setId=?", arguments: [id])
                try db.execute(sql: "INSERT INTO active_set(setId, scope) VALUES(?,?) ON CONFLICT(setId) DO UPDATE SET scope=excluded.scope", arguments: [id, scope.rawValue])
            }
        }
        for p in replace where isLibrary(p) {
            // von einem anderen Programm aktiviert: ebenfalls abmelden, sonst bleibt der Konflikt bestehen
            let ours = try store.db.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM registered WHERE path=?)", arguments: [p]) ?? false }
            if !ours, let s = system.scope(of: p) { try? system.unregister(p, s) }
        }
        let r = try reconcile(enable: enable)
        summary.activated += r.activated
        summary.deactivated += r.deactivated
        let paths = Set(chosen.map(\.path))
        summary.alreadyActive += chosen.count - r.activatedPaths.intersection(paths).count - paths.intersection(r.errors.keys).count
        summary.errors.merge(r.errors) { a, _ in a }
        try reloadState()
        return .done(summary)
    }

    private static func turnOff(_ db: Database, _ path: String, library: Bool) throws {
        // Gehört die Datei zu einem aktiven Set, merken: Sie bleibt aus, bis das Set neu aktiviert wird
        try db.execute(sql: """
        INSERT OR IGNORE INTO set_excluded(setId, fileId) SELECT CAST(ref AS INTEGER), fileId FROM activation_reason
        WHERE kind='set' AND fileId=(SELECT id FROM file WHERE path=?)
        """, arguments: [path])
        try db.execute(sql: """
        INSERT OR IGNORE INTO folder_excluded(folder, fileId) SELECT ref, fileId FROM activation_reason
        WHERE kind='folder' AND fileId=(SELECT id FROM file WHERE path=?)
        """, arguments: [path])
        try db.execute(sql: "DELETE FROM activation_reason WHERE fileId=(SELECT id FROM file WHERE path=?)", arguments: [path])
        if !library {
            try db.execute(sql: "INSERT OR IGNORE INTO disabled_installed(path) VALUES(?)", arguments: [path])
        }
    }

    func isLibrary(_ path: String) -> Bool {
        if let f = catalog.faces.first(where: { $0.path == path }) { return f.kind.isLibrary }
        return false
    }

    // MARK: Deaktivieren

    /// Schaltet Schriften aus, egal warum sie an sind. Installierte und Adobe-Schriften werden nur ausgeschaltet, nie verschoben.
    public func deactivate(_ keys: [FontKey], actor: String = "Nutzer") throws -> ActivationSummary {
        var summary = ActivationSummary()
        let faces = keys.flatMap { catalog.faces(for: $0) }
        let library = Set(faces.filter { $0.kind.isLibrary }.map(\.path))
        let installed = Set(faces.filter { !$0.kind.isLibrary && catalog.activePaths.contains($0.path) }.map(\.path))
        if faces.isEmpty {
            for k in keys where (system.activePath(for: k.key) ?? "").hasPrefix("/System/") {
                throw FontSystemError("\(k.key) ist eine Systemschrift und lässt sich nicht deaktivieren")
            }
            throw StoreError.notFound(keys.map(\.key).prefix(3).joined(separator: ", "))
        }
        try store.perform("\(keys.count == 1 ? keys[0].key : "\(keys.count) Schriften") deaktiviert", actor: actor) { db in
            for p in library { try Self.turnOff(db, p, library: true) }
            for p in installed { try Self.turnOff(db, p, library: false) }
        }
        let r = try reconcile()
        summary.deactivated += r.deactivated
        summary.errors.merge(r.errors) { a, _ in a }
        try reloadState()
        let still = library.filter { catalog.activePaths.contains($0) }
        if !still.isEmpty { summary.notes.append("\(still.count) Dateien sind weiter aktiv, weil ein anderes Programm sie aktiviert hat") }
        return summary
    }

    // MARK: Sets

    public func activateSet(_ id: Int64, scope: ActivationScope, conflicts: ConflictPolicy = .ask, confirmed: Bool = false,
                            actor: String = "Nutzer") throws -> ActivationResult {
        let keys = catalog.keys(inSet: id)
        guard !keys.isEmpty else { return .done(ActivationSummary(notes: ["Das Set ist leer"])) }
        return try activate(keys, scope: scope, reason: .set(id), conflicts: conflicts, confirmed: confirmed, actor: actor)
    }

    /// Beendet nur die Aktivierung durch dieses Set. Was ein anderes Set oder du selbst aktiviert hast, bleibt an.
    public func deactivateSet(_ id: Int64, actor: String = "Nutzer") throws -> ActivationSummary {
        try store.perform("Set deaktiviert", actor: actor) { db in
            try db.execute(sql: "DELETE FROM active_set WHERE setId=?", arguments: [id])
            try db.execute(sql: "DELETE FROM set_excluded WHERE setId=?", arguments: [id])
            try db.execute(sql: "DELETE FROM activation_reason WHERE kind='set' AND ref=?", arguments: [String(id)])
        }
        let r = try reconcile()
        try reloadState()
        return ActivationSummary(deactivated: r.deactivated, errors: r.errors)
    }

    public func activeSets() throws -> Set<Int64> {
        try store.db.read { Set(try Int64.fetchAll($0, sql: "SELECT setId FROM active_set")) }
    }

    /// Hält aktive Sets aktuell, wenn sich ihr Inhalt ändert. Versionskonflikte werden dabei nie still gelöst.
    func refreshActiveSets() throws {
        let active = try store.db.read { try Row.fetchAll($0, sql: "SELECT setId, scope FROM active_set").map { ($0[0] as Int64, $0[1] as String) } }
        let known = try store.db.read { Set(try String.fetchAll($0, sql: "SELECT DISTINCT ref FROM activation_reason WHERE kind='set'")) }
        guard !active.isEmpty || !known.isEmpty else { return }
        var changed = false
        for orphan in known.subtracting(active.map { String($0.0) }) {
            try store.db.write { try $0.execute(sql: "DELETE FROM activation_reason WHERE kind='set' AND ref=?", arguments: [orphan]) }
            changed = true
        }
        for (id, scope) in active {
            let keys = catalog.keys(inSet: id), library = try chooseFiles(keys), files = library + systemFiles(keys, besides: library)
            let excluded = try store.db.read { Set(try Int64.fetchAll($0, sql: "SELECT fileId FROM set_excluded WHERE setId=?", arguments: [id])) }
            let want = Set(files.filter { f in system.activePath(for: f.psName).map { $0 == f.path } ?? true }.map(\.fileId)).subtracting(excluded)
            let have = try store.db.read { Set(try Int64.fetchAll($0, sql: "SELECT fileId FROM activation_reason WHERE kind='set' AND ref=?", arguments: [String(id)])) }
            let all = Set(files.map(\.fileId))
            let add = want.subtracting(have), drop = have.subtracting(all)
            guard !add.isEmpty || !drop.isEmpty else { continue }
            changed = true
            try store.db.write { db in
                for f in drop { try db.execute(sql: "DELETE FROM activation_reason WHERE fileId=? AND kind='set' AND ref=?", arguments: [f, String(id)]) }
                for f in add { try db.execute(sql: "INSERT OR IGNORE INTO activation_reason(fileId, scope, kind, ref) VALUES(?,?,'set',?)", arguments: [f, scope, String(id)]) }
            }
        }
        if changed { try reconcile(); try reloadState() }
    }

    // MARK: Soll und Ist

    struct Reconciled { var activated = 0, deactivated = 0; var activatedPaths = Set<String>(); var errors: [String: String] = [:] }

    /// Bringt macOS auf den gewünschten Stand. Meldet nur ab, was die App selbst angemeldet hat.
    /// `enable`: Schriften im System, die gerade eingeschaltet werden sollen, auch wenn sie nirgends mehr als ausgeschaltet stehen.
    @discardableResult
    func reconcile(enable: Set<String> = []) throws -> Reconciled {
        var out = Reconciled()
        // Ausgeschaltete installierte und Adobe-Schriften bleiben aus, solange kein Grund besteht (Set, Dokument, Claude, temporär)
        let off = try disabledInstalled()
        var turnOn = enable.subtracting(off)
        if !off.isEmpty {
            let needed = try store.db.read { Set(try String.fetchAll($0, sql: "SELECT path FROM file JOIN activation_reason ON file.id=fileId")) }
            let active = system.activePaths()
            turnOn.formUnion(off.intersection(needed).subtracting(active))
            let paths = off.subtracting(needed).intersection(active).sorted()
            let failed = system.setEnabled(paths, false)
            for p in paths { if let e = failed[p] { out.errors[p] = e.localizedDescription } else { out.deactivated += 1 } }
        }
        let (want, have) = try store.db.read { db in
            let want = try Row.fetchAll(db, sql: """
            SELECT file.path, max(scope='persistent') FROM activation_reason JOIN file ON file.id=fileId JOIN root ON root.id=rootId
            WHERE status='ok' AND available=1 AND paused=0 AND root.kind IN ('own', 'google') GROUP BY file.path
            """).reduce(into: [String: ActivationScope]()) { $0[$1[0]] = ($1[1] as Bool) ? .persistent : .session }
            let have = try Row.fetchAll(db, sql: "SELECT path, scope FROM registered")
                .reduce(into: [String: ActivationScope]()) { $0[$1[0]] = ActivationScope(rawValue: $1[1]) }
            return (want, have)
        }
        // Je Umfang ein einziger Aufruf: offene Programme (InDesign, Illustrator) bauen ihre Schriftliste dann einmal neu statt je Datei
        for scope in [ActivationScope.session, .persistent] {
            let paths = have.filter { $0.value == scope && want[$0.key] != scope }.map(\.key).sorted()
            guard !paths.isEmpty else { continue }
            let failed = system.unregister(paths, scope)
            for p in paths {
                if let e = failed[p] { if FileManager.default.fileExists(atPath: p) { out.errors[p] = e.localizedDescription } }
                else if want[p] == nil { out.deactivated += 1 }
            }
            try store.db.write { db in for p in paths { try db.execute(sql: "DELETE FROM registered WHERE path=?", arguments: [p]) } }
        }
        for scope in [ActivationScope.session, .persistent] {
            let paths = want.filter { $0.value == scope && (have[$0.key] != scope || system.scope(of: $0.key) != scope) }.map(\.key).sorted()
            guard !paths.isEmpty else { continue }
            let failed = system.register(paths, scope)
            try store.db.write { db in
                for p in paths {
                    if let e = failed[p] {
                        out.errors[p] = e.localizedDescription
                        try db.execute(sql: "DELETE FROM activation_reason WHERE fileId=(SELECT id FROM file WHERE path=?)", arguments: [p])
                    } else {
                        try db.execute(sql: "INSERT OR REPLACE INTO registered(path, scope) VALUES(?,?)", arguments: [p, scope.rawValue])
                        if have[p] == nil { out.activated += 1; out.activatedPaths.insert(p) }
                    }
                }
            }
        }
        // Zuletzt, damit eine ersetzte Datei vorher abgemeldet ist. Fehlende Dateien kommen dran, sobald sie wieder da sind.
        let enable = turnOn.sorted().filter { FileManager.default.fileExists(atPath: $0) }
        let failedOn = system.setEnabled(enable, true)
        for p in enable {
            if let e = failedOn[p] { out.errors[p] = e.localizedDescription } else { out.activated += 1; out.activatedPaths.insert(p) }
        }
        return out
    }

    /// Beim Programmstart: abgelaufene temporäre Aktivierungen vergessen, dauerhafte prüfen.
    public func start() throws {
        let now = system.loginSession()
        if try store.meta("login") != now {
            try store.db.write { db in
                try db.execute(sql: "DELETE FROM activation_reason WHERE scope='session'")
                try db.execute(sql: "DELETE FROM active_set WHERE scope='session'")
                try db.execute(sql: "DELETE FROM registered WHERE scope='session'")
            }
            try expireFolders()
            try store.setMeta("login", now)
        }
        try reconcile()
        try reloadState()
    }

    /// Datei wurde verschoben, ersetzt oder gelöscht, während die Schrift aktiv war.
    func refreshRegistrations(_ ids: [Int64]) throws {
        let have = try store.db.read { try Row.fetchAll($0, sql: "SELECT path, scope FROM registered").map { ($0[0] as String, $0[1] as String) } }
        guard !have.isEmpty else { return }
        let touched = try store.db.read { db in
            Set(try ids.compactMap { try String.fetchOne(db, sql: "SELECT path FROM file WHERE id=?", arguments: [$0]) })
        }
        for (p, s) in have where touched.contains(p) || !FileManager.default.fileExists(atPath: p) {
            try? system.unregister(p, ActivationScope(rawValue: s) ?? .session)
            try store.db.write { try $0.execute(sql: "DELETE FROM registered WHERE path=?", arguments: [p]) }
        }
        try reconcile()
    }

    func unregisterIfOurs(_ path: String) {
        guard let s = try? store.db.read({ try String.fetchOne($0, sql: "SELECT scope FROM registered WHERE path=?", arguments: [path]) }),
              let scope = ActivationScope(rawValue: s) else { return }
        try? system.unregister(path, scope)
        try? store.db.write { try $0.execute(sql: "DELETE FROM registered WHERE path=?", arguments: [path]) }
    }

    public func disabledInstalled() throws -> Set<String> {
        try store.db.read { Set(try String.fetchAll($0, sql: "SELECT path FROM disabled_installed")) }
    }

    /// Notausgang: alles abmelden, was die App aktiviert hat, und alles wieder einschalten, was sie ausgeschaltet hat.
    public func reset() throws -> ActivationSummary {
        var s = ActivationSummary()
        let off = try disabledInstalled()
        try store.perform("Notausgang: alles zurückgesetzt") { db in
            for t in ["activation_reason", "active_set", "disabled_installed", "set_excluded", "active_folder", "folder_excluded"] { try db.execute(sql: "DELETE FROM \(t)") }
        }
        for p in off {
            do { try system.setEnabled(p, true); s.activated += 1 } catch { s.errors[p] = error.localizedDescription }
        }
        let r = try reconcile()
        s.deactivated = r.deactivated
        s.errors.merge(r.errors) { a, _ in a }
        try reloadState()
        return s
    }

    /// Tatsächlicher Zustand einer Datei im System, nicht der gewünschte.
    public func state(of f: CatalogFace) -> FontState {
        guard catalog.activePaths.contains(f.path) else {
            return f.kind.isLibrary ? .off : .disabled
        }
        guard f.kind.isLibrary else { return .system }
        switch system.scope(of: f.path) {
        case .session: return .session
        case .persistent: return .persistent
        case nil: return .system
        }
    }
}
