import FontLibrary
import Foundation
import GRDB

public enum RootKind: String, Codable, Sendable, CaseIterable {
    /// eigene Ordner, Google-Bestand, ~/Library/Fonts und /Library/Fonts, Creative Cloud
    case own, google, installed, adobe
    /// Nur diese Dateien aktiviert die App selbst; alles andere ist schon im System und wird nur aus- und eingeschaltet.
    public var isLibrary: Bool { self == .own || self == .google }
}

public struct Root: Codable, Sendable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "root"
    public var id: Int64?
    public var path: String
    public var kind: RootKind
    public var paused = false
    public var available = true
    public mutating func didInsert(_ i: InsertionSuccess) { id = i.rowID }
}

public enum StoreError: LocalizedError, Equatable {
    case notFound(String), cycle, nothingToUndo, emptyName, staticSetExpected
    public var errorDescription: String? {
        switch self {
        case .notFound(let s): "Nicht gefunden: \(s)"
        case .cycle: "Ein Set kann nicht in sich selbst liegen oder sich selbst als Filter benutzen"
        case .nothingToUndo: "Es gibt nichts rückgängig zu machen"
        case .emptyName: "Der Name darf nicht leer sein"
        case .staticSetExpected: "Ein Smart Set füllt sich selbst, Schriften lassen sich nicht von Hand hinzufügen"
        }
    }
}

public final class FontStore: Sendable {
    public let db: DatabaseQueue

    /// Tabellen, deren Änderungen sich rückgängig machen lassen.
    static let undoable = ["tag", "tag_assignment", "font_set", "set_member", "activation_reason", "active_set",
                           "disabled_installed", "font_setting", "preferred_file", "set_excluded",
                           "favorite", "active_folder", "folder_excluded", "style_choice"]
    /// Erst nach v1 dazugekommen, mit eigener Migration
    private static let later: Set = ["set_excluded", "favorite", "active_folder", "folder_excluded", "style_choice"]

    public init(path: String? = nil) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        if let path {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            db = try DatabaseQueue(path: path, configuration: config)
        } else {
            db = try DatabaseQueue(configuration: config)
        }
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE root(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, paused INTEGER NOT NULL DEFAULT 0, available INTEGER NOT NULL DEFAULT 1);
            CREATE TABLE file(id INTEGER PRIMARY KEY, rootId INTEGER NOT NULL REFERENCES root(id) ON DELETE CASCADE, path TEXT NOT NULL UNIQUE,
              size INTEGER NOT NULL, modified INTEGER NOT NULL, inode INTEGER NOT NULL, sha256 TEXT, format TEXT NOT NULL, status TEXT NOT NULL, error TEXT);
            CREATE INDEX file_sha ON file(sha256);
            CREATE INDEX file_root ON file(rootId);
            CREATE TABLE face(id INTEGER PRIMARY KEY, fileId INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE, idx INTEGER NOT NULL,
              psName TEXT NOT NULL, family TEXT NOT NULL, style TEXT NOT NULL, fullName TEXT NOT NULL, version TEXT NOT NULL,
              weight INTEGER NOT NULL, italic INTEGER NOT NULL, mono INTEGER NOT NULL, glyphs INTEGER NOT NULL, axes TEXT NOT NULL);
            CREATE INDEX face_file ON face(fileId);
            CREATE INDEX face_ps ON face(psName);
            CREATE INDEX face_family ON face(family);
            -- Tags und Sets hängen an Familien- oder PostScript-Namen, nie an Pfaden. So überstehen sie Umbenennen und Aushängen.
            CREATE TABLE tag(id INTEGER PRIMARY KEY, name TEXT NOT NULL, nameKey TEXT NOT NULL UNIQUE, grp TEXT);
            CREATE TABLE tag_assignment(tagId INTEGER NOT NULL REFERENCES tag(id) ON DELETE CASCADE, kind TEXT NOT NULL, key TEXT NOT NULL, UNIQUE(tagId, kind, key));
            CREATE TABLE font_set(id INTEGER PRIMARY KEY, parentId INTEGER REFERENCES font_set(id) ON DELETE CASCADE, name TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0, rule TEXT);
            CREATE TABLE set_member(setId INTEGER NOT NULL REFERENCES font_set(id) ON DELETE CASCADE, kind TEXT NOT NULL, key TEXT NOT NULL, UNIQUE(setId, kind, key));
            CREATE TABLE activation_reason(fileId INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE, scope TEXT NOT NULL, kind TEXT NOT NULL, ref TEXT NOT NULL DEFAULT '', UNIQUE(fileId, kind, ref));
            CREATE TABLE active_set(setId INTEGER NOT NULL UNIQUE REFERENCES font_set(id) ON DELETE CASCADE, scope TEXT NOT NULL);
            CREATE TABLE disabled_installed(path TEXT NOT NULL UNIQUE);
            CREATE TABLE preferred_file(psName TEXT NOT NULL UNIQUE, sha256 TEXT NOT NULL);
            CREATE TABLE font_setting(psName TEXT NOT NULL UNIQUE, json TEXT NOT NULL);
            -- was die App tatsächlich bei macOS angemeldet hat; bewusst nicht rückgängig machbar
            CREATE TABLE registered(path TEXT NOT NULL UNIQUE, scope TEXT NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE action(id INTEGER PRIMARY KEY, date REAL NOT NULL, actor TEXT NOT NULL, title TEXT NOT NULL, undone INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE undo_log(seq INTEGER PRIMARY KEY, actionId INTEGER NOT NULL REFERENCES action(id) ON DELETE CASCADE, sql TEXT NOT NULL);
            """)
            for t in Self.undoable where !Self.later.contains(t) { try Self.createUndoTriggers(db, t) }
        }
        m.registerMigration("v2") { db in
            // Aus einem aktiven Set einzeln ausgeschaltete Dateien. Ohne diese Liste schaltete die nächste Änderung sie wieder ein.
            try db.execute(sql: """
            CREATE TABLE set_excluded(setId INTEGER NOT NULL REFERENCES font_set(id) ON DELETE CASCADE,
              fileId INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE, UNIQUE(setId, fileId));
            """)
            try Self.createUndoTriggers(db, "set_excluded")
        }
        m.registerMigration("v3") { db in
            // Von Google geladene Dateien mit Googles Stand („v21“), damit Updates erkennbar sind (F10). Bewusst nicht rückgängig machbar.
            try db.execute(sql: """
            CREATE TABLE google_download(path TEXT NOT NULL UNIQUE, family TEXT NOT NULL, version TEXT NOT NULL, variant TEXT NOT NULL,
              variable INTEGER NOT NULL, date REAL NOT NULL);
            CREATE INDEX google_download_family ON google_download(family);
            """)
        }
        m.registerMigration("v4") { db in
            // Favoriten hängen wie Tags am PostScript-Namen. Ordnerschalter hängen am Pfad, denn gemeint ist der Ordner im Finder.
            try db.execute(sql: """
            CREATE TABLE favorite(psName TEXT NOT NULL UNIQUE);
            CREATE TABLE active_folder(path TEXT NOT NULL UNIQUE, scope TEXT NOT NULL);
            CREATE TABLE folder_excluded(folder TEXT NOT NULL, fileId INTEGER NOT NULL REFERENCES file(id) ON DELETE CASCADE, UNIQUE(folder, fileId));
            """)
            for t in ["favorite", "active_folder", "folder_excluded"] { try Self.createUndoTriggers(db, t) }
        }
        m.registerMigration("v5") { db in
            // Formmerkmale (F13). Hängen am Schnitt der Datei: Ändert sie sich, entsteht der Schnitt neu und wird neu gemessen.
            try db.execute(sql: """
            CREATE TABLE face_form(faceId INTEGER PRIMARY KEY REFERENCES face(id) ON DELETE CASCADE, version INTEGER NOT NULL, form TEXT NOT NULL,
              xHeight REAL, stem REAL, contrast REAL, width REAL, serif REAL, slab REAL, note TEXT, features TEXT NOT NULL, weight INTEGER);
            """)
        }
        m.registerMigration("v6") { db in
            // Type-Foundry (Hersteller / Designer) für Farbgruppierung und Details. NULL heißt noch nicht ausgelesen.
            try db.execute(sql: "ALTER TABLE face ADD COLUMN foundry TEXT")
        }
        m.registerMigration("v7") { db in
            // Stilklasse (F14): Vorschlag je Schnitt, deine Festlegung je Familie. Sie hängt am Namen und übersteht jede neue Messung.
            try db.execute(sql: """
            ALTER TABLE face_form ADD COLUMN class TEXT;
            ALTER TABLE face_form ADD COLUMN certainty REAL;
            CREATE TABLE style_choice(family TEXT NOT NULL UNIQUE, style TEXT NOT NULL);
            """)
            try Self.createUndoTriggers(db, "style_choice")
        }
        try m.migrate(db)
    }

    /// Schreibt zu jeder Änderung die Umkehrung als SQL mit (Verfahren aus der SQLite-Doku „Automatic Undo/Redo“).
    private static func createUndoTriggers(_ db: Database, _ t: String) throws {
        let cols = try db.columns(in: t).map(\.name)
        let hasID = cols.contains("id")
        let quoted = { (p: String) in cols.map { "quote(\(p).\($0))" }.joined(separator: "||','||") }
        let insertCols = (hasID ? [] : ["rowid"]) + cols
        let insertVals = (hasID ? "" : "old.rowid||','||") + quoted("old")
        let sets = cols.map { "'\($0)='||quote(old.\($0))" }.joined(separator: "||','||")
        let log = "INSERT INTO undo_log(actionId, sql) SELECT value,"
        let when = "WHEN (SELECT value FROM meta WHERE key='action') IS NOT NULL"
        let from = "FROM meta WHERE key='action'"
        try db.execute(sql: """
        CREATE TRIGGER undo_\(t)_i AFTER INSERT ON \(t) \(when) BEGIN \(log) 'DELETE FROM \(t) WHERE rowid='||new.rowid \(from); END;
        CREATE TRIGGER undo_\(t)_d AFTER DELETE ON \(t) \(when) BEGIN \(log) 'INSERT INTO \(t)(\(insertCols.joined(separator: ",")))VALUES('||\(insertVals)||')' \(from); END;
        CREATE TRIGGER undo_\(t)_u AFTER UPDATE ON \(t) \(when) BEGIN \(log) 'UPDATE \(t) SET '||\(sets)||' WHERE rowid='||old.rowid \(from); END;
        """)
    }

    // MARK: Protokoll und Rückgängig

    public struct Action: Sendable, Identifiable, FetchableRecord, Decodable {
        public var id: Int64, date: Double, actor: String, title: String, undone: Bool
    }

    /// Führt eine Änderung aus und protokolliert sie als einen Schritt. Verschachtelte Aufrufe gehören zum äußeren Schritt.
    @discardableResult
    public func perform<T>(_ title: String, actor: String = "Nutzer", _ work: (Database) throws -> T) throws -> T {
        try db.write { db in try Self.perform(db, title, actor: actor, work) }
    }

    static func perform<T>(_ db: Database, _ title: String, actor: String, _ work: (Database) throws -> T) throws -> T {
        try db.execute(sql: "INSERT INTO action(date, actor, title) VALUES(?,?,?)", arguments: [Date().timeIntervalSince1970, actor, title])
        let id = db.lastInsertedRowID
        try db.execute(sql: "INSERT OR REPLACE INTO meta(key, value) VALUES('action', ?)", arguments: [String(id)])
        let result = try work(db)
        try db.execute(sql: "DELETE FROM meta WHERE key='action'")
        if try Int.fetchOne(db, sql: "SELECT count(*) FROM undo_log WHERE actionId=?", arguments: [id]) == 0 {
            try db.execute(sql: "DELETE FROM action WHERE id=?", arguments: [id])
        }
        return result
    }

    public func actions(limit: Int = 100) throws -> [Action] {
        try db.read { try Action.fetchAll($0, sql: "SELECT * FROM action ORDER BY id DESC LIMIT ?", arguments: [limit]) }
    }

    /// Nimmt die letzten Schritte zurück, wahlweise nur die eines bestimmten Auslösers (zum Beispiel „Claude“).
    @discardableResult
    public func undo(count: Int = 1, actor: String? = nil) throws -> [Action] {
        try db.write { db in
            let actions = try Action.fetchAll(db, sql: "SELECT * FROM action WHERE undone=0 AND (?1 IS NULL OR actor=?1) ORDER BY id DESC LIMIT ?2", arguments: [actor, count])
            guard !actions.isEmpty else { throw StoreError.nothingToUndo }
            try db.execute(sql: "PRAGMA defer_foreign_keys=ON")
            for a in actions {
                for sql in try String.fetchAll(db, sql: "SELECT sql FROM undo_log WHERE actionId=? ORDER BY seq DESC", arguments: [a.id]) {
                    try db.execute(sql: sql)
                }
                try db.execute(sql: "UPDATE action SET undone=1 WHERE id=?", arguments: [a.id])
            }
            return actions
        }
    }

    // MARK: Einfache Werte

    public func meta(_ key: String) throws -> String? {
        try db.read { try String.fetchOne($0, sql: "SELECT value FROM meta WHERE key=?", arguments: [key]) }
    }
    public func setMeta(_ key: String, _ value: String?) throws {
        try db.write { try $0.execute(sql: "INSERT OR REPLACE INTO meta(key, value) VALUES(?,?)", arguments: [key, value]) }
    }

    /// Sichert die Datenbank in eine neue Datei.
    public func backup(to path: String) throws {
        let target = try DatabaseQueue(path: path)
        try db.backup(to: target)
        try target.close()
    }
}

extension RootKind: DatabaseValueConvertible {}
extension FontFormat: DatabaseValueConvertible {}
extension FileStatus: DatabaseValueConvertible {}
extension FontKey.Kind: DatabaseValueConvertible {}
