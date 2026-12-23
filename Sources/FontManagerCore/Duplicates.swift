import FontLibrary
import FontStore
import Foundation

/// Gleiche Prüfsumme, also derselbe Inhalt an mehreren Orten.
public struct DuplicateGroup: Sendable, Identifiable {
    public var id: String { sha256 }
    public var sha256: String
    public var size: Int64
    public var paths: [String]
    public var family: String
    /// Vorschlag, welches Exemplar bleibt
    public var keep: String
    /// Was nach dem Vorschlag weg kann
    public var surplus: [String] { paths.filter { $0 != keep } }
}

/// Gleicher PostScript-Name, aber anderer Inhalt. Nur zum Vergleichen, hier wird nie Entfernen angeboten.
public struct RelatedGroup: Sendable, Identifiable {
    public var id: String { postScriptName }
    public var postScriptName: String
    public var variants: [(path: String, format: FontFormat, version: String, glyphs: Int)]
}

public enum RemovalError: LocalizedError, Equatable {
    case wouldRemoveAll(String), notADuplicate(String), changedOnDisk(String), survivorGone(String)
    public var errorDescription: String? {
        switch self {
        case .wouldRemoveAll(let f): "Mindestens ein Exemplar muss bleiben: \(f)"
        case .notADuplicate(let p): "Kein bitgleiches Duplikat: \(p)"
        case .changedOnDisk(let p): "Die Datei hat sich inzwischen geändert: \(p)"
        case .survivorGone(let p): "Das verbleibende Exemplar ist nicht mehr da oder verändert: \(p)"
        }
    }
}

/// Geprüfte Auswahl zum Entfernen. Sie tut nichts, bis der Nutzer sie mit `confirm()` bestätigt.
public struct RemovalPlan: Sendable {
    public let paths: [String]
    /// Was von jeder Gruppe übrig bleibt, mit der erwarteten Prüfsumme
    let survivors: [String: [String]]
    let hashes: [String: String]
    public let bytes: Int64
    public let touchesSyncedFolder: Bool
    public struct Confirmed: Sendable { let plan: RemovalPlan; fileprivate init(_ p: RemovalPlan) { plan = p } }
    /// Nur aufrufen, nachdem der Nutzer Pfade und Anzahl gesehen und zugestimmt hat.
    public func confirm() -> Confirmed { Confirmed(self) }
}

public struct RemovalReport: Sendable {
    /// Alter Pfad und neuer Ort im Papierkorb
    public var trashed: [String: String] = [:]
    public var errors: [String: String] = [:]
}

extension FontManager {
    public func duplicates() throws -> [DuplicateGroup] {
        let library = Set(try store.roots().filter { $0.kind.isLibrary && $0.available }.compactMap(\.id))
        let names = Dictionary(catalog.faces.map { ($0.path, $0.family) }, uniquingKeysWith: { a, _ in a })
        let files = try store.files().filter { library.contains($0.rootId) && $0.sha256 != nil && ($0.status == .ok || $0.status == .broken) }
        let active = catalog.activePaths
        return Dictionary(grouping: files, by: { $0.sha256! }).filter { $0.value.count > 1 }.map { h, f in
            let paths = f.map(\.path).sorted()
            return DuplicateGroup(sha256: h, size: f[0].size, paths: paths, family: names[f[0].path] ?? (f[0].path as NSString).lastPathComponent, keep: Self.keeper(paths, active: active))
        }.sorted { ($0.family, $0.sha256) < ($1.family, $1.sha256) }
    }

    /// Welches Exemplar bleibt: das gerade aktive, sonst eines, dessen Pfad nicht nach Kopie aussieht, sonst das mit dem kürzesten Weg.
    static func keeper(_ paths: [String], active: Set<String> = []) -> String {
        func rank(_ p: String) -> (Int, Int, Int, Int, String) {
            (active.contains(p) ? 0 : 1, looksCopied(p) ? 1 : 0, p.split(separator: "/").count, p.count, p)
        }
        return paths.min { rank($0) < rank($1) } ?? ""
    }

    /// „Kopie“, „copy“, „backup“ als eigenes Wort irgendwo im Pfad oder eine Zählung am Ende wie „Schrift (1).otf“, „Schrift 2.otf“
    static func looksCopied(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        let words = Set(parts.flatMap { $0.split { !$0.isLetter }.map(String.init) })
        if !words.isDisjoint(with: ["kopie", "kopien", "copy", "copies", "backup", "backups", "duplikat", "duplikate", "duplicate", "duplicates", "papierkorb", "trash"]) { return true }
        let name = ((parts.last ?? "") as NSString).deletingPathExtension
        return name.range(of: #"(\(\d+\)| \d)$"#, options: .regularExpression) != nil
    }

    public func related() -> [RelatedGroup] {
        catalog.byName.compactMap { name, idx in
            let f = idx.map { catalog.faces[$0] }.filter { $0.kind.isLibrary }
            guard Set(f.map(\.sha256)).count > 1 else { return nil }
            var seen = Set<String?>()
            let v = f.filter { seen.insert($0.sha256).inserted }.sorted { $0.version > $1.version }
            return RelatedGroup(postScriptName: name, variants: v.map { ($0.path, $0.format, $0.version.description, $0.glyphs) })
        }.sorted { $0.postScriptName < $1.postScriptName }
    }

    /// Prüft eine Auswahl. Wirft, wenn eine Datei kein Duplikat ist oder von einer Gruppe nichts übrig bliebe.
    public func planRemoval(_ paths: [String]) throws -> RemovalPlan {
        let groups = try duplicates(), chosen = Set(paths)
        var survivors: [String: [String]] = [:], hashes: [String: String] = [:], bytes: Int64 = 0
        for g in groups {
            let out = g.paths.filter(chosen.contains)
            guard !out.isEmpty else { continue }
            let stay = g.paths.filter { !chosen.contains($0) }
            guard !stay.isEmpty else { throw RemovalError.wouldRemoveAll(g.family) }
            for p in out { survivors[p] = stay; hashes[p] = g.sha256 }
            bytes += g.size * Int64(out.count)
        }
        if let p = chosen.subtracting(hashes.keys).sorted().first { throw RemovalError.notADuplicate(p) }
        return RemovalPlan(paths: chosen.sorted(), survivors: survivors, hashes: hashes, bytes: bytes,
                           touchesSyncedFolder: chosen.contains(where: Self.isSynced))
    }

    /// Einzige Stelle im ganzen Programm, die eine Schriftdatei entfernt, und nur in den Papierkorb (Regel R2).
    public func remove(_ confirmed: RemovalPlan.Confirmed) async throws -> RemovalReport {
        let plan = confirmed.plan
        var report = RemovalReport()
        for p in plan.paths {
            do {
                // unmittelbar vorher noch einmal prüfen: Datei und ein verbleibendes Exemplar sind wirklich bitgleich
                guard let want = plan.hashes[p], try FolderScanner.sha256(p) == want else { throw RemovalError.changedOnDisk(p) }
                guard (plan.survivors[p] ?? []).contains(where: { (try? FolderScanner.sha256($0)) == want && !Self.sameFile($0, p) }) else { throw RemovalError.survivorGone(p) }
                var target: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &target)
                report.trashed[p] = target?.path ?? ""
            } catch { report.errors[p] = error.localizedDescription }
        }
        try await handOverActivation(from: Array(report.trashed.keys), survivors: plan.survivors)
        try await sync()
        return report
    }

    /// Liegt die Datei in einem abgeglichenen Ordner (Synology, iCloud, andere Cloud-Anbieter)?
    static func isSynced(_ path: String) -> Bool {
        path.lowercased().split(separator: "/").contains { $0.hasPrefix("synology") || $0 == "cloudstorage" || $0 == "mobile documents" }
    }

    private static func sameFile(_ a: String, _ b: String) -> Bool {
        var x = stat(), y = stat()
        return stat(a, &x) == 0 && stat(b, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    /// War das entfernte Exemplar aktiv, übernimmt das verbleibende.
    private func handOverActivation(from removed: [String], survivors: [String: [String]]) async throws {
        try await store.db.write { db in
            for p in removed {
                guard let heir = survivors[p]?.first else { continue }
                try db.execute(sql: """
                INSERT OR IGNORE INTO activation_reason(fileId, scope, kind, ref)
                SELECT (SELECT id FROM file WHERE path=?1), scope, kind, ref FROM activation_reason WHERE fileId=(SELECT id FROM file WHERE path=?2)
                """, arguments: [heir, p])
                try db.execute(sql: "DELETE FROM activation_reason WHERE fileId=(SELECT id FROM file WHERE path=?)", arguments: [p])
            }
        }
        try reconcile()
    }
}
