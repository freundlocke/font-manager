import FontLibrary
import FontSources
import FontStore
import Foundation
import GRDB

public enum GoogleState: Sendable, Equatable {
    case notLoaded
    /// Liegt im Google-Bestand. `version` nur bekannt, wenn die App die Dateien selbst geladen hat.
    case present(version: String?)
    case updateAvailable(have: String, new: String)
}

public struct GoogleDownload: Sendable {
    public var paths: [String]
    public var skipped: Int
    public var faces: [FontKey]
}

/// F10: Katalog, Download und Versionen. Dateien landen ausschließlich im Google-Ordner neben der Datenbank (10.2).
extension FontManager {
    public nonisolated var googleFolder: String { dataFolder + "/Google" }
    nonisolated var googleCatalogFile: String { dataFolder + "/google-catalog.json" }

    /// Zuletzt geladener Katalog, auch ohne Internet (10.3).
    public nonisolated func googleCatalog() -> GoogleFonts.Catalog? {
        guard let d = FileManager.default.contents(atPath: googleCatalogFile) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(GoogleFonts.Catalog.self, from: d)
    }

    @discardableResult
    public func refreshGoogleCatalog(key: String? = GoogleFonts.apiKey(), fetch: GoogleFonts.Fetch = GoogleFonts.liveFetch) async throws -> GoogleFonts.Catalog {
        guard let key else { throw GoogleFonts.MissingKey() }
        let c = try await GoogleFonts.fetchCatalog(key: key, fetch: fetch)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(atPath: dataFolder, withIntermediateDirectories: true)
        try enc.encode(c).write(to: URL(fileURLWithPath: googleCatalogFile), options: .atomic)
        return c
    }

    /// Prüft einen neuen Schlüssel, indem damit der Katalog geladen wird. Erst wenn das klappt, kommt er in den Schlüsselbund.
    @discardableResult
    public func connectGoogle(key: String, save: @Sendable (String) throws -> Void = GoogleFonts.saveKey, fetch: GoogleFonts.Fetch = GoogleFonts.liveFetch) async throws -> GoogleFonts.Catalog {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { throw GoogleFonts.MissingKey() }
        let c = try await refreshGoogleCatalog(key: k, fetch: fetch)
        try save(k)
        return c
    }

    /// Stand aller Familien des Katalogs auf einmal, für die Liste
    public func googleStates(_ c: GoogleFonts.Catalog) throws -> [String: GoogleState] {
        let rows = try store.db.read { try Row.fetchAll($0, sql: "SELECT DISTINCT family, version FROM google_download") }
        let have = Dictionary(grouping: rows) { $0["family"] as String }.mapValues { $0.map { $0["version"] as String } }
        let present = Set(catalog.faces.lazy.filter { $0.kind == .google && $0.usable }.map(\.family))
        var out: [String: GoogleState] = [:]
        for f in c.families {
            if let h = have[f.family] { out[f.family] = h.contains(f.version) ? .present(version: f.version) : .updateAvailable(have: h.max { $0.compare($1, options: .numeric) == .orderedAscending }!, new: f.version) }
            else if present.contains(f.family) { out[f.family] = .present(version: nil) }
        }
        return out
    }

    public func googleState(_ f: GoogleFonts.Family) throws -> GoogleState {
        let have = try store.db.read { try String.fetchAll($0, sql: "SELECT DISTINCT version FROM google_download WHERE family=?", arguments: [f.family]) }
        if !have.isEmpty {
            return have.contains(f.version) ? .present(version: f.version) : .updateAvailable(have: have.max { $0.compare($1, options: .numeric) == .orderedAscending }!, new: f.version)
        }
        let present = catalog.faces(for: .family(f.family)).contains { $0.kind == .google && $0.usable }
        return present ? .present(version: nil) : .notLoaded
    }

    /// Lädt eine Familie. Erst wenn alle Dateien da und lesbar sind, wird geschrieben, jede Datei als Ganzes.
    /// Eine neue Version kommt in einen eigenen Ordner; die alte bleibt, bis du sie ersetzt (10.4).
    public func downloadGoogle(_ name: String, preferStatic: Bool = false, fetch: GoogleFonts.Fetch = GoogleFonts.liveFetch) async throws -> GoogleDownload {
        guard let cat = googleCatalog() else { throw StoreError.notFound("Google-Katalog. Erst den Katalog laden") }
        guard let f = cat.family(name) else { throw StoreError.notFound("Familie bei Google: \(name)") }
        let files = GoogleFonts.files(f, in: cat, preferStatic: preferStatic)
        let hasVariable = !(f.axes ?? []).isEmpty, variable = !preferStatic && hasVariable
        // Statische Dateien einer variablen Familie bekommen einen eigenen Ordner, sonst lägen zwei Fassungen durcheinander
        let dir = googleFolder + "/" + GoogleFonts.folderName(f.family) + "/" + GoogleFonts.folderName(f.version) + (hasVariable && !variable ? " statisch" : "")
        let base = f.family.replacingOccurrences(of: " ", with: "")
        var loaded: [(path: String, variant: String, data: Data)] = []
        for (variant, url) in files {
            let path = dir + "/" + base + "-" + GoogleFonts.folderName(variant) + "." + (url.pathExtension.isEmpty ? "ttf" : url.pathExtension.lowercased())
            if FileManager.default.fileExists(atPath: path) { continue }
            let data = try await fetch(url)
            guard Self.looksLikeFont(data) else { throw FontSystemErrorText("Google lieferte für \(variant) keine Schriftdatei") }
            loaded.append((path, variant, data))
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for x in loaded { try x.data.write(to: URL(fileURLWithPath: x.path), options: .atomic) }
        let rows = loaded.map { ($0.path, $0.variant) }
        try await store.db.write { db in
            for x in rows {
                try db.execute(sql: "INSERT OR REPLACE INTO google_download(path, family, version, variant, variable, date) VALUES(?,?,?,?,?,?)",
                               arguments: [FolderScanner.canonicalPath(x.0) ?? x.0, f.family, f.version, x.1, variable, Date().timeIntervalSince1970])
            }
        }
        if try !store.roots().contains(where: { $0.path == FolderScanner.canonicalPath(googleFolder) }) { try addFolder(googleFolder, kind: .google) }
        let root = try store.roots().first { $0.path == FolderScanner.canonicalPath(googleFolder) }?.id
        try await sync(root: root)
        let real = Set((try? FileManager.default.subpathsOfDirectory(atPath: dir))?.compactMap { FolderScanner.canonicalPath(dir + "/" + $0) } ?? [])
        let faces = catalog.faces.filter { real.contains($0.path) }.map { FontKey.face($0.psName) }
        return GoogleDownload(paths: loaded.map(\.path), skipped: files.count - loaded.count, faces: Array(Set(faces)).sorted { $0.key < $1.key })
    }

    static func looksLikeFont(_ d: Data) -> Bool {
        guard d.count > 12 else { return false }
        let tag = [UInt8](d.prefix(4))
        return tag == [0, 1, 0, 0] || tag == Array("OTTO".utf8) || tag == Array("true".utf8) || tag == Array("ttcf".utf8)
            || tag == Array("wOFF".utf8) || tag == Array("wOF2".utf8)
    }
}

struct FontSystemErrorText: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
