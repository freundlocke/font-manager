import FontActivation
import FontStore
import Foundation
import GRDB

/// Schalterstellung eines Ordners. `off` gibt es nur für Unterordner, die du aus einem eingeschalteten Ordner herausgenommen hast.
public enum FolderSwitch: String, Sendable { case session, persistent, off }

/// Ordner mit Schriften, wie er im Finder liegt. Reine Webfont-Ordner fehlen.
public struct FolderNode: Sendable, Identifiable, Hashable {
    public var id: String { path }
    public var path: String, name: String
    /// Familien in diesem Ordner samt Unterordnern
    public var families: Int
    public var children: [FolderNode]
}

extension Catalog {
    /// Aktivierbare Schnitte eines Ordners samt Unterordnern
    public func faces(inFolder path: String) -> [CatalogFace] {
        let prefix = path + "/"
        return faces.filter { $0.path.hasPrefix(prefix) && !$0.format.isWebFont }
    }

    /// Ordnerbaum der eigenen Ordner und des Google-Ordners, sortiert wie im Finder
    public func folderTree(_ roots: [Root]) -> [FolderNode] {
        var families: [String: Set<String>] = [:], children: [String: Set<String>] = [:]
        let library = roots.filter { $0.kind.isLibrary }
        for r in library { families[r.path] = [] }
        for f in faces where f.kind.isLibrary && !f.format.isWebFont {
            guard let root = library.first(where: { $0.id == f.root })?.path, f.path.hasPrefix(root + "/") else { continue }
            var dir = (f.path as NSString).deletingLastPathComponent
            while true {
                families[dir, default: []].insert(f.family)
                if dir == root { break }
                let parent = (dir as NSString).deletingLastPathComponent
                children[parent, default: []].insert(dir)
                dir = parent
            }
        }
        func node(_ p: String) -> FolderNode {
            FolderNode(path: p, name: (p as NSString).lastPathComponent, families: families[p]?.count ?? 0,
                       children: (children[p] ?? []).map(node).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
        return library.map { node($0.path) }
    }
}

extension FontManager {
    /// Von dir gestellte Schalter. Für jeden Ordner gilt der nächste Schalter nach oben.
    public func folderSwitches() throws -> [String: FolderSwitch] {
        try store.db.read { try Row.fetchAll($0, sql: "SELECT path, scope FROM active_folder").reduce(into: [:]) { $0[$1[0]] = FolderSwitch(rawValue: $1[1]) } }
    }

    /// Ordner, dessen Schalter für diesen Pfad gilt: er selbst oder der nächste darüber
    public static func governing(_ path: String, _ switches: [String: FolderSwitch]) -> String? {
        guard !switches.isEmpty else { return nil }
        var p = path
        while p.count > 1 {
            if switches[p] != nil { return p }
            p = (p as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Schaltet alle Schriften eines Ordners samt Unterordnern ein. Solange der Ordner an ist, kommen neue Dateien darin von selbst dazu.
    public func activateFolder(_ path: String, scope: ActivationScope, conflicts: ConflictPolicy = .ask, confirmed: Bool = false,
                               actor: String = "Nutzer") throws -> ActivationResult {
        let files = choose(from: catalog.faces(inFolder: path))
        guard !files.isEmpty else { throw StoreError.notFound("aktivierbare Schrift in \((path as NSString).lastPathComponent)") }
        return try activate(files: files, installed: [], scope: scope, reason: .folder(path), conflicts: conflicts, confirmed: confirmed, actor: actor)
    }

    /// Schaltet einen Ordner samt Unterordnern aus. Was einzeln oder durch ein Set an ist, bleibt an.
    public func deactivateFolder(_ path: String, actor: String = "Nutzer") throws -> ActivationSummary {
        let switches = try folderSwitches()
        let above = Self.governing((path as NSString).deletingLastPathComponent, switches)
        try store.perform("Ordner \((path as NSString).lastPathComponent) ausgeschaltet", actor: actor) { db in
            try Self.clearFolder(db, path)
            if let above, switches[above] != .off {
                try db.execute(sql: "INSERT INTO active_folder(path, scope) VALUES(?, 'off')", arguments: [path])
            }
        }
        let r = try reconcile()
        try reloadState()
        try refreshActiveFolders()
        var s = ActivationSummary(deactivated: r.deactivated, errors: r.errors)
        let still = Set(catalog.faces(inFolder: path).filter { catalog.activePaths.contains($0.path) }.map(\.path)).count
        if still > 0 { s.notes.append("\(still) Dateien bleiben an, weil sie einzeln, durch ein Set oder ein anderes Programm aktiviert sind") }
        return s
    }

    /// Vergisst alle Schalter, Ausnahmen und Aktivierungsgründe von Ordnern in diesem Ordner.
    static func clearFolder(_ db: Database, _ path: String) throws {
        let inside = "substr(%@, 1, length(?2)) = ?2"
        func sql(_ column: String) -> String { inside.replacingOccurrences(of: "%@", with: column) }
        let a: StatementArguments = [path, path + "/"]
        try db.execute(sql: "DELETE FROM active_folder WHERE path=?1 OR \(sql("path"))", arguments: a)
        try db.execute(sql: "DELETE FROM folder_excluded WHERE folder=?1 OR \(sql("folder"))", arguments: a)
        try db.execute(sql: "DELETE FROM activation_reason WHERE kind='folder' AND fileId IN (SELECT id FROM file WHERE path=?1 OR \(sql("path")))", arguments: a)
    }

    /// Hält eingeschaltete Ordner aktuell: neue Dateien gehen an, entfernte aus. Eine andere Version, die schon aktiv ist, wird nie still ersetzt.
    func refreshActiveFolders() throws {
        let switches = try folderSwitches()
        let rows = try store.db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT fileId, ref FROM activation_reason JOIN file ON file.id=fileId JOIN root ON root.id=rootId WHERE activation_reason.kind='folder' AND paused=0 AND available=1
            """).map { ($0[0] as Int64, $0[1] as String) }
        }
        guard switches.values.contains(where: { $0 != .off }) || !rows.isEmpty else { return }
        let have = Dictionary(grouping: rows, by: \.1).mapValues { Set($0.map(\.0)) }
        var byDir: [String: String?] = [:], pools: [String: [CatalogFace]] = [:]
        for f in catalog.faces where f.kind.isLibrary && !f.format.isWebFont {
            let dir = (f.path as NSString).deletingLastPathComponent
            let g = byDir[dir] ?? Self.governing(dir, switches)
            byDir[dir] = .some(g)
            if let g, switches[g] != .off { pools[g, default: []].append(f) }
        }
        let excluded = try store.db.read { db in
            Dictionary(grouping: try Row.fetchAll(db, sql: "SELECT folder, fileId FROM folder_excluded").map { ($0[0] as String, $0[1] as Int64) }, by: \.0).mapValues { Set($0.map(\.1)) }
        }
        var add: [(Int64, String, String)] = [], drop: [(Int64, String)] = []
        for folder in Set(have.keys).union(pools.keys) {
            let pool = pools[folder] ?? [], mine = have[folder] ?? []
            for id in mine.subtracting(pool.map(\.fileId)) { drop.append((id, folder)) }
            guard let scope = switches[folder], scope != .off else { continue }
            let fresh = choose(from: pool).filter { !mine.contains($0.fileId) && excluded[folder]?.contains($0.fileId) != true }
            for f in fresh where system.activePath(for: f.psName).map({ $0 == f.path }) ?? true { add.append((f.fileId, scope.rawValue, folder)) }
        }
        guard !add.isEmpty || !drop.isEmpty else { return }
        try store.db.write { [add, drop] db in
            for (id, folder) in drop { try db.execute(sql: "DELETE FROM activation_reason WHERE fileId=? AND kind='folder' AND ref=?", arguments: [id, folder]) }
            for (id, scope, folder) in add {
                try db.execute(sql: "INSERT OR IGNORE INTO activation_reason(fileId, scope, kind, ref) VALUES(?,?,'folder',?)", arguments: [id, scope, folder])
            }
        }
        try reconcile()
        try reloadState()
    }

    /// Nach einer neuen Anmeldung: temporäre Ordner vergessen, dazu Ausnahmen, die sich auf nichts mehr beziehen.
    func expireFolders() throws {
        try store.db.write { try $0.execute(sql: "DELETE FROM active_folder WHERE scope='session'") }
        let switches = try folderSwitches()
        let stale = switches.filter { p, s in
            guard s == .off else { return false }
            return Self.governing((p as NSString).deletingLastPathComponent, switches).map { switches[$0] == .off } ?? true
        }.map(\.key)
        try store.db.write { db in
            for p in stale { try db.execute(sql: "DELETE FROM active_folder WHERE path=?", arguments: [p]) }
            try db.execute(sql: "DELETE FROM folder_excluded WHERE folder NOT IN (SELECT path FROM active_folder)")
        }
    }
}
