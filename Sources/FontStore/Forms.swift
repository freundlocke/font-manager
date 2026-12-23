import FontAnalysis
import Foundation
import GRDB

extension FontStore {
    public struct Unmeasured: Sendable, FetchableRecord, Decodable { public var id: Int64, path: String, idx: Int, family: String, style: String }

    /// Schnitte, die noch nicht oder mit einem älteren Verfahren gemessen wurden. Webfonts bleiben außen vor.
    public func unmeasured() throws -> [Unmeasured] {
        try db.read {
            try Unmeasured.fetchAll($0, sql: """
            SELECT face.id, path, idx, family, style FROM face JOIN file ON file.id=fileId LEFT JOIN face_form m ON m.faceId=face.id
            WHERE status='ok' AND format NOT IN ('woff', 'woff2') AND (m.version IS NULL OR m.version<>?) ORDER BY path, idx
            """, arguments: [Classify.version])
        }
    }

    /// Speichert Messungen. Schnitte, die es inzwischen nicht mehr gibt, fallen weg.
    public func save(_ forms: [(Int64, FaceForm)]) throws {
        try db.write { db in
            for (id, f) in forms where try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM face WHERE id=?)", arguments: [id]) == true {
                let m = f.metrics
                try db.execute(sql: "INSERT OR REPLACE INTO face_form VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)", arguments: [
                    id, Classify.version, f.form.rawValue, m?.xHeight, m?.stem, m?.contrast, m?.width, m?.serif, m?.slab, f.note, f.features.joined(separator: " "), f.weight, f.style?.style.rawValue, f.style?.certainty])
            }
        }
    }

    /// Legt die Stilklasse einer Familie fest. Nil nimmt die Festlegung zurück, dann gilt wieder der Vorschlag.
    public func setStyle(_ families: [String], _ style: StyleClass?, actor: String = "Nutzer") throws {
        let what = families.count == 1 ? families[0] : "\(families.count) Familien"
        try perform(style.map { "\(what) ist \($0.label)" } ?? "\(what): Stil wieder automatisch", actor: actor) { db in
            for f in families {
                try db.execute(sql: "DELETE FROM style_choice WHERE family=?", arguments: [f])
                if let style { try db.execute(sql: "INSERT INTO style_choice(family, style) VALUES(?,?)", arguments: [f, style.rawValue]) }
            }
        }
    }

    /// Schnitte in bestehenden Datenbanken, deren Foundry noch nicht ausgelesen wurde. `empty` nimmt auch die, bei denen nichts zu finden war.
    public func withoutFoundry(empty: Bool = false) throws -> [Unmeasured] {
        try db.read {
            try Unmeasured.fetchAll($0, sql: """
            SELECT face.id, path, idx, family, style FROM face JOIN file ON file.id=fileId
            WHERE status='ok' AND format NOT IN ('woff', 'woff2') AND (face.foundry IS NULL OR (? AND face.foundry='')) ORDER BY path, idx
            """, arguments: [empty])
        }
    }

    public func saveFoundries(_ values: [(Int64, String)]) throws {
        try db.write { db in
            let update = try db.cachedStatement(sql: "UPDATE face SET foundry=? WHERE id=?")
            for (id, foundry) in values { try update.execute(arguments: [foundry, id]) }
        }
    }
}
