import FontAnalysis
import FontLibrary
import Foundation
import GRDB

/// Worauf sich ein Tag oder ein Set-Eintrag bezieht.
public struct FontKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable { case family, face }
    public var kind: Kind
    public var key: String
    public static func family(_ s: String) -> Self { .init(kind: .family, key: s) }
    public static func face(_ s: String) -> Self { .init(kind: .face, key: s) }
    public var description: String { key }
}

public struct Tag: Codable, Sendable, Identifiable, Hashable, FetchableRecord {
    public var id: Int64, name: String, grp: String?
}

public struct FontSet: Codable, Sendable, Identifiable, Hashable, FetchableRecord {
    public var id: Int64, parentId: Int64?, name: String, position: Int, rule: String?
    public var isSmart: Bool { rule != nil }
    public var parsedRule: Rule? { rule.flatMap { try? JSONDecoder().decode(Rule.self, from: Data($0.utf8)) } }
}

public struct CatalogFace: Sendable, Identifiable {
    public var id: Int64, fileId: Int64, index: Int
    public var path: String, root: Int64, kind: RootKind, format: FontFormat, sha256: String?
    public var usable: Bool
    public var psName: String, family: String, style: String, fullName: String, version: FontVersion
    public var weight: Int, italic: Bool, mono: Bool, glyphs: Int, axes: [String]
    public var foundry: String
    /// Gemessene Form; nil, solange die Analyse den Schnitt noch nicht erreicht hat
    public var form: FaceForm?
    let haystack: [UInt8], foldedFamily: [UInt8]
}

/// Momentaufnahme der ganzen Bibliothek im Arbeitsspeicher. Suche und Filter laufen ausschließlich hier.
public struct Catalog: Sendable {
    public private(set) var faces: [CatalogFace] = []
    public private(set) var tags: [Tag] = []
    public private(set) var sets: [FontSet] = []
    public private(set) var assignments: [FontKey: Set<Int64>] = [:]
    public private(set) var members: [Int64: [FontKey]] = [:]
    public private(set) var byFamily: [String: [Int]] = [:]
    public private(set) var byName: [String: [Int]] = [:]
    /// Form je Familie
    public private(set) var forms: [String: FaceForm] = [:]
    /// Stilklasse je Familie: deine Festlegung, sonst der Vorschlag aus allen passenden Schnitten
    public var styles: [String: StyleGuess] { choices.isEmpty ? guesses : guesses.merging(choices) { _, mine in mine } }
    public func style(_ family: String) -> StyleGuess? { choices[family] ?? guesses[family] }
    private var guesses: [String: StyleGuess] = [:]
    private var choices: [String: StyleGuess] = [:]
    /// Foundry je Familie in einheitlicher Schreibweise. Fehlt, wenn die Datei keine nennt
    public private(set) var foundries: [String: String] = [:]
    /// PostScript-Namen der Schnitte mit Herz
    public private(set) var favorites: Set<String> = []
    /// Pfade aller Dateien, die gerade im System aktiv sind; wird von der Aktivierung gesetzt
    public var activePaths: Set<String> = []
    private var tagIDs: [String: Int64] = [:]
    private var styleCount: [String: Int] = [:]

    public init() {}

    static func fold(_ s: String) -> String {
        if s.utf8.allSatisfy({ $0 < 128 }) { return s.lowercased() }
        return s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
    /// Bytevergleich statt Zeichenvergleich: beide Seiten sind schon vereinheitlicht
    static func contains(_ text: [UInt8], _ part: String) -> Bool {
        var part = part
        return part.withUTF8 { p in
            p.isEmpty || text.withUnsafeBytes { t in memmem(t.baseAddress, t.count, p.baseAddress, p.count) != nil }
        }
    }
    static func nameKey(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    init(_ db: Database) throws {
        let rows = try Row.fetchCursor(db, sql: """
        SELECT face.id, fileId, idx, file.path, rootId, kind, format, sha256, status, available, paused, psName, family, style, fullName, face.version, COALESCE(m.weight, face.weight), italic, mono, glyphs, axes,
          form, xHeight, stem, contrast, width, serif, slab, note, features, m.weight, COALESCE(face.foundry, ''), m.class, certainty
        FROM face JOIN file ON file.id=fileId JOIN root ON root.id=rootId LEFT JOIN face_form m ON m.faceId=face.id
        WHERE status<>'missing' AND paused=0 ORDER BY family COLLATE NOCASE, 17, italic, psName, file.path
        """)
        while let r = try rows.next() {
            let status: FileStatus = r[8], available: Bool = r[9]
            let ps: String = r[11], family: String = r[12], style: String = r[13], full: String = r[14]
            let axes: String = r[20]
            byFamily[family, default: []].append(faces.count)
            byName[ps, default: []].append(faces.count)
            faces.append(CatalogFace(
                id: r[0], fileId: r[1], index: r[2], path: r[3], root: r[4], kind: r[5], format: r[6], sha256: r[7],
                usable: status == .ok && available, psName: ps, family: family, style: style, fullName: full,
                version: FontVersion(r[15]), weight: r[16], italic: r[17], mono: r[18], glyphs: r[19],
                axes: axes.split(separator: " ").map(String.init), foundry: r[31], form: Self.form(r), haystack: Array(Self.fold("\(family) \(style) \(ps) \(full)").utf8), foldedFamily: Array(Self.fold(family).utf8)))
        }
        for (name, list) in byFamily {
            let all = list.map { faces[$0] }
            forms[name] = Self.leading(all)
            guesses[name] = Self.vote(all)
            styleCount[name] = Set(all.filter { !$0.format.isWebFont }.map(\.psName)).count
        }
        var raw: [String: String] = [:]
        for (family, list) in byFamily { if let i = list.first(where: { !faces[$0].foundry.isEmpty }) { raw[family] = faces[i].foundry } }
        foundries = Foundry.unify(raw)
        try loadTagsAndSets(db)
    }

    private static func form(_ r: Row) -> FaceForm? {
        guard let f: String = r[21] else { return nil }
        let x: Double? = r[22]
        let features: String = r[29]
        return FaceForm(form: FontForm(rawValue: f) ?? .unclear,
                        metrics: x.map { FaceMetrics(xHeight: $0, stem: r[23], contrast: r[24], width: r[25], serif: r[26], slab: r[27]) },
                        note: r[28], features: features.split(separator: " ").map(String.init), weight: r[30],
                        style: (r[32] as String?).flatMap(StyleClass.init).map { StyleGuess($0, r[33] ?? 0) })
    }

    /// Alle aufrechten Schnitte mittlerer Strichstärke stimmen ab, gewichtet mit ihrer Sicherheit. Hat eine Familie Teile mit und ohne Serifen,
    /// sinkt die Sicherheit und die App sagt „unsicher“.
    private static func vote(_ faces: [CatalogFace]) -> StyleGuess? {
        let known = faces.filter { $0.form?.style != nil }, upright = known.filter { !$0.italic }, normal = upright.filter { (300...600).contains($0.weight) }
        let voters = [normal, upright, known].first { !$0.isEmpty } ?? []
        let sums = voters.reduce(into: [StyleClass: Double]()) { s, f in if let g = f.form?.style { s[g.style, default: 0] += g.certainty } }
        return sums.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }.map { StyleGuess($0.key, $0.value / Double(voters.count)) }
    }

    /// Eine Familie hat eine Form. Es zählt der Schnitt mit normaler Strichstärke, denn an ganz feinen und ganz fetten lassen sich Serifen schlecht messen.
    private static func leading(_ faces: [CatalogFace]) -> FaceForm? {
        let all = faces.filter { $0.form != nil }
        func score(_ f: CatalogFace) -> Double { (f.form?.metrics.map { abs($0.stem - 0.13) } ?? 1) + (f.italic ? 0.5 : 0) }
        return all.min { score($0) < score($1) }?.form
    }

    /// Nur Tags und Sets neu lesen. Geht schnell, weil die Schriften selbst unverändert bleiben.
    mutating func loadTagsAndSets(_ db: Database) throws {
        assignments = [:]
        members = [:]
        favorites = Set(try String.fetchAll(db, sql: "SELECT psName FROM favorite"))
        choices = [:]
        for r in try Row.fetchAll(db, sql: "SELECT family, style FROM style_choice") { if let s = StyleClass(rawValue: r[1]) { choices[r[0]] = StyleGuess(s, 1, manual: true) } }
        tags = try Tag.fetchAll(db, sql: "SELECT id, name, grp FROM tag ORDER BY grp, name COLLATE NOCASE")
        tagIDs = Dictionary(uniqueKeysWithValues: tags.map { (Self.nameKey($0.name), $0.id) })
        sets = try FontSet.fetchAll(db, sql: "SELECT * FROM font_set ORDER BY position, name COLLATE NOCASE")
        for r in try Row.fetchAll(db, sql: "SELECT kind, key, tagId FROM tag_assignment") {
            assignments[FontKey(kind: r[0], key: r[1]), default: []].insert(r[2])
        }
        for r in try Row.fetchAll(db, sql: "SELECT setId, kind, key FROM set_member ORDER BY rowid") {
            members[r[0], default: []].append(FontKey(kind: r[1], key: r[2]))
        }
    }

    public func tag(named n: String) -> Tag? { tagIDs[Self.nameKey(n)].flatMap { id in tags.first { $0.id == id } } }
    public func set(_ id: Int64) -> FontSet? { sets.first { $0.id == id } }

    public func tags(of f: CatalogFace) -> Set<Int64> {
        (assignments[.family(f.family)] ?? []).union(assignments[.face(f.psName)] ?? [])
    }

    public func faces(for key: FontKey) -> [CatalogFace] {
        ((key.kind == .family ? byFamily : byName)[key.key] ?? []).map { faces[$0] }
    }

    /// Familien- und Schnittnamen eines Sets inklusive aller Unter-Sets.
    public func keys(inSet id: Int64) -> [FontKey] {
        var out: [FontKey] = [], seen = Set<FontKey>()
        func visit(_ id: Int64) {
            guard let s = set(id) else { return }
            if let r = s.parsedRule {
                for f in match(r) where seen.insert(.face(f.psName)).inserted { out.append(.face(f.psName)) }
            } else {
                for k in members[id] ?? [] where seen.insert(k).inserted { out.append(k) }
            }
            for c in sets where c.parentId == id { visit(c.id) }
        }
        visit(id)
        return out
    }

    /// Alle passenden Schnitte. Webfonts fehlen, solange die Regel nicht ausdrücklich danach fragt.
    public func match(_ rule: Rule, includeWebFonts: Bool = false) -> [CatalogFace] {
        var cache: [Int64: (families: Set<String>, names: Set<String>)] = [:]
        for id in rule.referencedSets {
            let k = keys(inSet: id)
            cache[id] = (Set(k.filter { $0.kind == .family }.map(\.key)), Set(k.filter { $0.kind == .face }.map(\.key)))
        }
        let web = includeWebFonts || rule.asksForWebFonts
        let compiled = compile(rule)
        return faces.filter { (web || !$0.format.isWebFont) && test(compiled, $0, cache) }
    }

    public func families(_ rule: Rule, includeWebFonts: Bool = false) -> [(name: String, faces: [CatalogFace])] {
        var order: [String] = [], groups: [String: [CatalogFace]] = [:]
        for f in match(rule, includeWebFonts: includeWebFonts) {
            if groups[f.family] == nil { order.append(f.family) }
            groups[f.family, default: []].append(f)
        }
        return order.map { ($0, groups[$0]!) }
    }

    /// Suchtexte vorab vereinheitlichen, Tags in Nummern übersetzen.
    private func compile(_ r: Rule) -> Rule {
        switch r {
        case .all(let x): .all(x.map(compile))
        case .any(let x): .any(x.map(compile))
        case .not(let x): .not(compile(x))
        case .text(let s): .text(Self.fold(s))
        case .family(let s): .family(Self.fold(s))
        case .foundry(let s): .foundry(Self.fold(s))
        case .tag(let s): .tag(tagIDs[Self.nameKey(s)].map(String.init) ?? "")
        default: r
        }
    }

    private func test(_ r: Rule, _ f: CatalogFace, _ sets: [Int64: (families: Set<String>, names: Set<String>)]) -> Bool {
        switch r {
        case .all(let x): x.allSatisfy { test($0, f, sets) }
        case .any(let x): x.contains { test($0, f, sets) }
        case .not(let x): !test(x, f, sets)
        case .text(let s): Self.contains(f.haystack, s)
        case .family(let s): Self.contains(f.foldedFamily, s)
        case .foundry(let s): foundries[f.family].map { Self.fold($0).contains(s) } ?? s.isEmpty
        case .tag(let id): Int64(id).map { tags(of: f).contains($0) } ?? false
        case .format(let x): f.format == x
        case .axis(let a): f.axes.contains(a)
        case .variable: !f.axes.isEmpty
        case .folder(let p): f.path.localizedCaseInsensitiveContains(p)
        case .active: activePaths.contains(f.path)
        case .set(let id): sets[id].map { $0.families.contains(f.family) || $0.names.contains(f.psName) } ?? false
        case .kind(let k): f.kind == k
        case .italic: f.italic
        case .monospaced: f.mono
        case .favorite: favorites.contains(f.psName)
        case .weight(let a, let b): f.weight >= a && f.weight <= b
        case .form(let x): forms[f.family]?.form == x
        case .style(let s): style(f.family)?.sure == s
        case .trait(let t): f.form?.traits.contains(t) ?? false
        case .feature(let t): f.form?.features.contains(t) ?? false
        case .styles(let a, let b): (a...max(a, b)).contains(styleCount[f.family] ?? 0)
        }
    }
}

extension Rule {
    var asksForWebFonts: Bool {
        switch self {
        case .all(let r), .any(let r): r.contains { $0.asksForWebFonts }
        case .format(let f): f.isWebFont
        default: false
        }
    }
}

extension FontStore {
    public func catalog() throws -> Catalog { try db.read { try Catalog($0) } }
    public func refreshTagsAndSets(_ c: inout Catalog) throws {
        var new = c
        try db.read { try new.loadTagsAndSets($0) }
        c = new
    }
}
