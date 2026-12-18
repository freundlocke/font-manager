import FontLibrary
import Foundation
import GRDB

public struct SyncReport: Sendable, Equatable {
    public var added = 0, changed = 0, moved = 0, missing = 0, unchanged = 0, broken = 0
    /// Dateien, deren Inhalt oder Ort sich geändert hat; aktive Schriften müssen dann neu angemeldet werden
    public var touched: [Int64] = []
    public init() {}
    public var hasChanges: Bool { added + changed + moved + missing > 0 }
}

public struct FileRow: Codable, Sendable, FetchableRecord {
    public var id: Int64, rootId: Int64, path: String, size: Int64, modified: Int64, inode: Int64
    public var sha256: String?, format: FontFormat, status: FileStatus, error: String?
}

extension FontStore {
    public func roots() throws -> [Root] { try db.read { try Root.order(Column("id")).fetchAll($0) } }

    @discardableResult
    public func addRoot(_ path: String, kind: RootKind) throws -> Root {
        try db.write { db in
            if let r = try Root.filter(Column("path") == path).fetchOne(db) { return r }
            var r = Root(path: path, kind: kind)
            try r.insert(db)
            return r
        }
    }

    public func updateRoot(_ root: Root) throws { try db.write { try root.update($0) } }

    public func removeRoot(_ id: Int64) throws { _ = try db.write { try Root.deleteOne($0, key: id) } }

    public func files(root: Int64? = nil) throws -> [FileRow] {
        try db.read { try FileRow.fetchAll($0, sql: "SELECT * FROM file WHERE ?1 IS NULL OR rootId=?1", arguments: [root]) }
    }

    public func file(path: String) throws -> FileRow? {
        try db.read { try FileRow.fetchOne($0, sql: "SELECT * FROM file WHERE path=?", arguments: [path]) }
    }

    /// Dateien, die neu gelesen werden müssen. Unveränderte erkennt die App an Größe, Zeit und Dateinummer.
    public func needsIndexing(_ listing: [ScannedFile], root: Int64) throws -> [ScannedFile] {
        let known = Dictionary(uniqueKeysWithValues: try files().map { ($0.path, $0) })
        return listing.filter { f in
            guard let k = known[f.path] else { return true }
            if k.rootId != root { return false }
            return k.size != f.size || k.modified != f.modified || k.status == .missing || (k.status == .cloudOnly) != f.isCloudOnly
        }
    }

    /// Gleicht die Datenbank mit dem Ordner ab. Verschobene Dateien behalten ihren Eintrag und damit ihren Aktiv-Status.
    public func apply(root: Int64, listing: [ScannedFile], indexed: [IndexedFile]) throws -> SyncReport {
        try db.write { db in
            var report = SyncReport()
            let known = try FileRow.fetchAll(db, sql: "SELECT * FROM file WHERE rootId=?", arguments: [root])
            let present = Set(listing.map(\.path))
            var gone = known.filter { !present.contains($0.path) }
            let knownPaths = Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })

            for x in indexed {
                let f = x.file
                var id: Int64
                if let k = knownPaths[f.path] {
                    id = k.id
                    try Self.write(db, id: id, x)
                    if k.sha256 != x.sha256 || k.status != x.status { report.changed += 1; report.touched.append(id) } else { report.unchanged += 1 }
                } else if let hash = x.sha256, let i = gone.firstIndex(where: { $0.sha256 == hash }) {
                    id = gone.remove(at: i).id
                    if let old = known.first(where: { $0.id == id })?.path {
                        try db.execute(sql: "UPDATE OR IGNORE disabled_installed SET path=? WHERE path=?", arguments: [f.path, old])
                    }
                    try db.execute(sql: "UPDATE file SET path=? WHERE id=?", arguments: [f.path, id])
                    try Self.write(db, id: id, x)
                    report.moved += 1; report.touched.append(id)
                } else {
                    try db.execute(sql: "INSERT OR IGNORE INTO file(rootId, path, size, modified, inode, format, status) VALUES(?,?,?,?,?,?,?)",
                                   arguments: [root, f.path, f.size, f.modified, f.inode, x.format.rawValue, x.status.rawValue])
                    guard db.changesCount > 0 else { continue }
                    id = db.lastInsertedRowID
                    try Self.write(db, id: id, x)
                    report.added += 1
                }
                if x.status == .broken { report.broken += 1 }
                try db.execute(sql: "DELETE FROM face WHERE fileId=?", arguments: [id])
                let insert = try db.cachedStatement(sql: "INSERT INTO face(fileId, idx, psName, family, style, fullName, version, weight, italic, mono, glyphs, axes, foundry) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)")
                for a in x.faces {
                    try insert.execute(arguments: [id, a.index, a.postScriptName, a.family, a.style, a.fullName, a.version, a.weightClass,
                                                   a.isItalic, a.isMonospaced, a.glyphCount, a.axes.joined(separator: " "), a.foundry])
                }
            }
            for g in gone where g.status != .missing {
                try db.execute(sql: "UPDATE file SET status='missing' WHERE id=?", arguments: [g.id])
                report.missing += 1; report.touched.append(g.id)
            }
            report.unchanged += listing.count - indexed.count
            return report
        }
    }

    private static func write(_ db: Database, id: Int64, _ x: IndexedFile) throws {
        try db.execute(sql: "UPDATE file SET size=?, modified=?, inode=?, sha256=?, format=?, status=?, error=? WHERE id=?",
                       arguments: [x.file.size, x.file.modified, x.file.inode, x.sha256, x.format.rawValue, x.status.rawValue, x.error, id])
    }

    public func setFileStatus(_ id: Int64, _ status: FileStatus) throws {
        try db.write { try $0.execute(sql: "UPDATE file SET status=? WHERE id=?", arguments: [status.rawValue, id]) }
    }
}
