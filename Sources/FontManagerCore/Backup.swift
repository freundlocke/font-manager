import FontAnalysis
import FontStore
import Foundation

public struct LibraryExport: Codable, Sendable {
    public struct SetEntry: Codable, Sendable { public var id: Int64, parent: Int64?, name: String, rule: Rule?, members: [FontKey] }
    public struct TagEntry: Codable, Sendable { public var name: String, group: String?, fonts: [FontKey] }
    public var date: Date, tags: [TagEntry], sets: [SetEntry], favorites: [String]
    /// Von Hand festgelegte Stilklassen je Familie
    public var styles: [String: StyleClass]?
}

extension FontManager {
    /// Sichert höchstens einmal täglich. 14 feste Dateinamen im Wechsel, deshalb muss nie etwas gelöscht werden.
    @discardableResult
    public func backupIfNeeded(now: Date = .now) throws -> String? {
        guard store.db.path != ":memory:", !store.db.path.isEmpty else { return nil }
        let day = Int(now.timeIntervalSince1970 / 86400)
        guard try store.meta("backup") != String(day) else { return nil }
        let dir = (store.db.path as NSString).deletingLastPathComponent + "/Sicherungen"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + String(format: "/sicherung-%02d.sqlite", day % 14)
        try store.backup(to: path)
        try exportJSON().write(to: URL(fileURLWithPath: path + ".json"), options: .atomic)
        try store.setMeta("backup", String(day))
        return path
    }

    /// Tags und Sets in lesbarer Form.
    public func exportJSON() throws -> Data {
        let c = catalog
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(LibraryExport(
            date: .now,
            tags: c.tags.map { t in .init(name: t.name, group: t.grp, fonts: c.assignments.filter { $0.value.contains(t.id) }.map(\.key).sorted { $0.key < $1.key }) },
            sets: c.sets.map { .init(id: $0.id, parent: $0.parentId, name: $0.name, rule: $0.parsedRule, members: c.members[$0.id] ?? []) },
            favorites: c.favorites.sorted(), styles: c.styles.filter(\.value.manual).mapValues(\.style)))
    }
}
