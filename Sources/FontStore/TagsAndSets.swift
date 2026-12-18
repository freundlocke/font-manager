import Foundation
import GRDB

extension FontStore {
    // MARK: Tags

    private static func ensureTag(_ db: Database, _ name: String, group: String?) throws -> Int64 {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StoreError.emptyName }
        let key = Catalog.nameKey(clean)
        if let id = try Int64.fetchOne(db, sql: "SELECT id FROM tag WHERE nameKey=?", arguments: [key]) { return id }
        try db.execute(sql: "INSERT INTO tag(name, nameKey, grp) VALUES(?,?,?)", arguments: [clean, key, group])
        return db.lastInsertedRowID
    }

    private static func tagID(_ db: Database, _ name: String) throws -> Int64 {
        guard let id = try Int64.fetchOne(db, sql: "SELECT id FROM tag WHERE nameKey=?", arguments: [Catalog.nameKey(name)])
        else { throw StoreError.notFound("Tag „\(name)“") }
        return id
    }

    public func tag(_ keys: [FontKey], with names: [String], group: String? = nil, actor: String = "Nutzer") throws {
        try perform("Tag \(names.joined(separator: ", ")) an \(keys.count) Schriften", actor: actor) { db in
            let insert = try db.cachedStatement(sql: "INSERT OR IGNORE INTO tag_assignment(tagId, kind, key) VALUES(?,?,?)")
            for n in names {
                let id = try Self.ensureTag(db, n, group: group)
                for k in keys { try insert.execute(arguments: [id, k.kind.rawValue, k.key]) }
            }
        }
    }

    public func untag(_ keys: [FontKey], _ name: String, actor: String = "Nutzer") throws {
        try perform("Tag \(name) entfernt von \(keys.count) Schriften", actor: actor) { db in
            let id = try Self.tagID(db, name)
            for k in keys { try db.execute(sql: "DELETE FROM tag_assignment WHERE tagId=? AND kind=? AND key=?", arguments: [id, k.kind.rawValue, k.key]) }
        }
    }

    /// Umbenennen. Gibt es den neuen Namen schon, werden beide Tags zusammengeführt.
    public func renameTag(_ old: String, to new: String, actor: String = "Nutzer") throws {
        try perform("Tag \(old) umbenannt in \(new)", actor: actor) { db in
            let id = try Self.tagID(db, old)
            let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw StoreError.emptyName }
            if let other = try Int64.fetchOne(db, sql: "SELECT id FROM tag WHERE nameKey=? AND id<>?", arguments: [Catalog.nameKey(clean), id]) {
                try db.execute(sql: "INSERT OR IGNORE INTO tag_assignment(tagId, kind, key) SELECT ?, kind, key FROM tag_assignment WHERE tagId=?", arguments: [other, id])
                try db.execute(sql: "DELETE FROM tag WHERE id=?", arguments: [id])
            } else {
                try db.execute(sql: "UPDATE tag SET name=?, nameKey=? WHERE id=?", arguments: [clean, Catalog.nameKey(clean), id])
            }
        }
    }

    public func setTagGroup(_ name: String, _ group: String?) throws {
        try perform("Gruppe von Tag \(name) geändert") { db in
            try db.execute(sql: "UPDATE tag SET grp=? WHERE id=?", arguments: [group, try Self.tagID(db, name)])
        }
    }

    public func deleteTag(_ name: String, actor: String = "Nutzer") throws {
        try perform("Tag \(name) gelöscht", actor: actor) { db in
            try db.execute(sql: "DELETE FROM tag WHERE id=?", arguments: [try Self.tagID(db, name)])
        }
    }

    // MARK: Favoriten

    /// Setzt oder entfernt das Herz an einzelnen Schnitten.
    public func setFavorite(_ names: [String], _ on: Bool, actor: String = "Nutzer") throws {
        let what = names.count == 1 ? names[0] : "\(names.count) Schnitte"
        try perform(on ? "\(what) zu Favoriten" : "\(what) aus Favoriten", actor: actor) { db in
            for n in names { try db.execute(sql: on ? "INSERT OR IGNORE INTO favorite(psName) VALUES(?)" : "DELETE FROM favorite WHERE psName=?", arguments: [n]) }
        }
    }

    // MARK: Sets

    @discardableResult
    public func createSet(_ name: String, parent: Int64? = nil, rule: Rule? = nil, actor: String = "Nutzer") throws -> Int64 {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StoreError.emptyName }
        return try perform("Set \(clean) angelegt", actor: actor) { db in
            let pos = try Int.fetchOne(db, sql: "SELECT coalesce(max(position),-1)+1 FROM font_set WHERE parentId IS ?", arguments: [parent]) ?? 0
            try db.execute(sql: "INSERT INTO font_set(parentId, name, position, rule) VALUES(?,?,?,?)", arguments: [parent, clean, pos, try rule.map(Self.encode)])
            let id = db.lastInsertedRowID
            if rule != nil { try Self.checkCycles(db) }
            return id
        }
    }

    static func encode(_ r: Rule) throws -> String { String(decoding: try JSONEncoder().encode(r), as: UTF8.self) }

    public func setRule(_ id: Int64, _ rule: Rule) throws {
        try perform("Filter eines Smart Sets geändert") { db in
            try db.execute(sql: "UPDATE font_set SET rule=? WHERE id=? AND rule IS NOT NULL", arguments: [try Self.encode(rule), id])
            guard db.changesCount > 0 else { throw StoreError.notFound("Smart Set \(id)") }
            try Self.checkCycles(db)
        }
    }

    public func renameSet(_ id: Int64, to name: String) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StoreError.emptyName }
        try perform("Set umbenannt in \(clean)") { db in
            try db.execute(sql: "UPDATE font_set SET name=? WHERE id=?", arguments: [clean, id])
        }
    }

    /// Verschiebt ein Set unter ein anderes (oder nach ganz oben) an eine Position.
    public func moveSet(_ id: Int64, to parent: Int64?, position: Int = .max) throws {
        try perform("Set verschoben") { db in
            var siblings = try Int64.fetchAll(db, sql: "SELECT id FROM font_set WHERE parentId IS ? AND id<>? ORDER BY position, name", arguments: [parent, id])
            siblings.insert(id, at: min(max(0, position), siblings.count))
            try db.execute(sql: "UPDATE font_set SET parentId=? WHERE id=?", arguments: [parent, id])
            for (i, s) in siblings.enumerated() { try db.execute(sql: "UPDATE font_set SET position=? WHERE id=?", arguments: [i, s]) }
            try Self.checkCycles(db)
        }
    }

    public func deleteSet(_ id: Int64, actor: String = "Nutzer") throws {
        try perform("Set gelöscht", actor: actor) { db in
            try db.execute(sql: "DELETE FROM font_set WHERE id=?", arguments: [id])
            guard db.changesCount > 0 else { throw StoreError.notFound("Set \(id)") }
        }
    }

    public func add(_ keys: [FontKey], toSet id: Int64, actor: String = "Nutzer") throws {
        try perform("\(keys.count) Schriften zu Set hinzugefügt", actor: actor) { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT rule FROM font_set WHERE id=?", arguments: [id]) else { throw StoreError.notFound("Set \(id)") }
            guard row["rule"] == nil else { throw StoreError.staticSetExpected }
            for k in keys { try db.execute(sql: "INSERT OR IGNORE INTO set_member(setId, kind, key) VALUES(?,?,?)", arguments: [id, k.kind.rawValue, k.key]) }
        }
    }

    public func remove(_ keys: [FontKey], fromSet id: Int64, actor: String = "Nutzer") throws {
        try perform("\(keys.count) Schriften aus Set entfernt", actor: actor) { db in
            for k in keys { try db.execute(sql: "DELETE FROM set_member WHERE setId=? AND kind=? AND key=?", arguments: [id, k.kind.rawValue, k.key]) }
        }
    }

    /// Der Inhalt eines Sets hängt von seinen Unter-Sets und den Sets in seiner Regel ab. Dieser Graph darf keinen Kreis haben.
    private static func checkCycles(_ db: Database) throws {
        var edges: [Int64: [Int64]] = [:]
        for s in try FontSet.fetchAll(db, sql: "SELECT * FROM font_set") {
            if let p = s.parentId { edges[p, default: []].append(s.id) }
            edges[s.id, default: []].append(contentsOf: s.parsedRule?.referencedSets ?? [])
        }
        var state: [Int64: Int] = [:]
        func visit(_ n: Int64) throws {
            if state[n] == 1 { throw StoreError.cycle }
            if state[n] == 2 { return }
            state[n] = 1
            for m in edges[n] ?? [] { try visit(m) }
            state[n] = 2
        }
        for n in Array(edges.keys) { try visit(n) }
    }

    // MARK: Einstellungen je Schrift

    public func setting(_ psName: String) throws -> String? {
        try db.read { try String.fetchOne($0, sql: "SELECT json FROM font_setting WHERE psName=?", arguments: [psName]) }
    }
    public func saveSetting(_ psName: String, _ json: String?) throws {
        try perform("Einstellung für \(psName) gespeichert") { db in
            try db.execute(sql: "DELETE FROM font_setting WHERE psName=?", arguments: [psName])
            if let json { try db.execute(sql: "INSERT INTO font_setting(psName, json) VALUES(?,?)", arguments: [psName, json]) }
        }
    }
}
