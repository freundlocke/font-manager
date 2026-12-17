import FontActivation
import FontBridge
import FontStore
import Foundation

/// Führt die Werkzeuge für Claude aus (F12). Jede Änderung läuft unter dem Auslöser „Claude · Sitzung“ ins Protokoll.
/// Namen aus Schriftdateien werden nur als Daten zurückgegeben, nie ausgewertet.
public final class AssistantService: Sendable {
    public let manager: FontManager
    /// Fragt den Nutzer in der App. Liefert true nur bei ausdrücklicher Zustimmung.
    let confirm: @Sendable (String) async -> Bool

    public init(manager: FontManager, confirm: @escaping @Sendable (String) async -> Bool) {
        self.manager = manager
        self.confirm = confirm
    }

    public static func actor(_ session: String) -> String { "Claude · \(session)" }

    public func handle(_ r: FontBridge.Request) async -> FontBridge.Response {
        do {
            let out = try await run(r.tool, r.arguments, actor: Self.actor(r.session))
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return .init(ok: true, text: String(decoding: try enc.encode(out), as: UTF8.self))
        } catch {
            return .init(ok: false, text: error.localizedDescription)
        }
    }

    struct Failure: LocalizedError { let errorDescription: String? }
    private func fail(_ s: String) -> Failure { Failure(errorDescription: s) }

    private func run(_ tool: String, _ a: JSONValue, actor: String) async throws -> JSONValue {
        let m = manager
        switch tool {
        case "search_fonts":
            let c = await m.catalog
            let found = c.families(try await m.parse(a["query"]?.string ?? ""))
            let limit = min(max(a["limit"]?.int ?? 50, 1), 500)
            return .object(["total": .number(Double(found.count)), "families": .array(found.prefix(limit).map { name, faces in family(name, faces, c) })])

        case "get_font":
            guard let name = a["family"]?.string else { throw fail("family fehlt") }
            let c = await m.catalog
            guard let real = c.byFamily[name] != nil ? name : c.byFamily.keys.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
            else { throw fail("Familie nicht gefunden: \(name)") }
            var faces: [JSONValue] = []
            for f in c.faces(for: .family(real)) where !f.format.isWebFont {
                let sets = c.sets.filter { s in c.keys(inSet: s.id).contains { $0 == .family(real) || $0 == .face(f.psName) } }.map { JSONValue.string($0.name) }
                faces.append(.object([
                    "postscript_name": .string(f.psName), "style": .string(f.style), "version": .string(f.version.description),
                    "format": .string(f.format.rawValue), "source": .string(f.kind.rawValue), "state": .string(await m.state(of: f).rawValue),
                    "weight": .number(Double(f.weight)), "italic": .bool(f.italic), "monospaced": .bool(f.mono),
                    "axes": .array(f.axes.map(JSONValue.string)), "tags": .array(tagNames(c.tags(of: f), c)), "sets": .array(sets),
                ]))
            }
            return .object(["family": .string(real), "faces": .array(faces)])

        case "list_tags":
            let c = await m.catalog
            return .array(c.tags.map { t in
                .object(["name": .string(t.name), "group": t.grp.map(JSONValue.string) ?? .null,
                         "entries": .number(Double(c.assignments.values.filter { $0.contains(t.id) }.count))])
            })

        case "list_sets":
            let c = await m.catalog, active = try await m.activeSets()
            return .array(c.sets.map { s in
                .object(["id": .number(Double(s.id)), "name": .string(s.name), "parent": s.parentId.map { .number(Double($0)) } ?? .null,
                         "smart": .bool(s.isSmart), "entries": .number(Double(c.keys(inSet: s.id).count)), "active": .bool(active.contains(s.id))])
            })

        case "tag_fonts":
            guard let tag = a["tag"]?.string, !tag.trimmingCharacters(in: .whitespaces).isEmpty else { throw fail("tag fehlt") }
            let keys = try await keys(a), group = a["group"]?.string
            try await m.edit { try $0.tag(keys, with: [tag], group: group, actor: actor) }
            return .object(["tagged": .number(Double(keys.count)), "tag": .string(tag)])

        case "create_set":
            guard let name = a["name"]?.string else { throw fail("name fehlt") }
            let parent = a["parent"]?.int.map(Int64.init)
            var rule: Rule?
            if let text = a["rule"]?.string { rule = try await m.parse(text) }
            let id = try await m.edit { [rule] in try $0.createSet(name, parent: parent, rule: rule, actor: actor) }
            return .object(["id": .number(Double(id)), "name": .string(name)])

        case "add_to_set":
            guard let ref = a["set"]?.string ?? a["set"]?.int.map(String.init) else { throw fail("set fehlt") }
            let c = await m.catalog
            guard let set = Int64(ref).flatMap(c.set) ?? c.sets.first(where: { $0.name.caseInsensitiveCompare(ref) == .orderedSame })
            else { throw fail("Set nicht gefunden: \(ref)") }
            let keys = try await keys(a)
            try await m.edit { try $0.add(keys, toSet: set.id, actor: actor) }
            return .object(["set": .number(Double(set.id)), "added": .number(Double(keys.count))])

        case "activate_fonts":
            let keys = try await keys(a), c = await m.catalog
            let count = Set(keys.flatMap { c.faces(for: $0) }.filter { $0.usable && !$0.format.isWebFont }.map(\.psName)).count
            if count > FontBridge.maxActivationsWithoutConfirmation {
                let ok = await confirm("Claude möchte \(count) Schnitte aus \(keys.count) Familien oder Schnitten aktivieren.")
                guard ok else { throw fail("Der Nutzer hat die Aktivierung von \(count) Schnitten in der App nicht bestätigt. Nichts wurde geändert.") }
            }
            let scope: ActivationScope = a["permanent"]?.bool == true ? .persistent : .session
            guard case .done(let s) = try await m.activate(keys, scope: scope, reason: .assistant, conflicts: .skip, confirmed: true, actor: actor)
            else { throw fail("Nicht ausgeführt") }
            return summary(s)

        case "deactivate_fonts":
            return summary(try await m.deactivate(try await keys(a), actor: actor))

        case "undo":
            let n = a["all"]?.bool == true ? Int(Int32.max) : max(a["count"]?.int ?? 1, 1)
            do {
                return .object(["undone": .array(try await m.undo(count: n, actor: actor).map(JSONValue.string))])
            } catch StoreError.nothingToUndo {
                throw fail("In dieser Sitzung gibt es nichts mehr zurückzunehmen")
            }

        default:
            throw fail("Unbekanntes Werkzeug: \(tool)")
        }
    }

    /// Familien und Schnitte aus den Argumenten, jeweils geprüft
    private func keys(_ a: JSONValue) async throws -> [FontKey] {
        let c = await manager.catalog
        var out: [FontKey] = [], missing: [String] = []
        for f in a["families"]?.strings ?? [] { if c.byFamily[f] != nil { out.append(.family(f)) } else { missing.append(f) } }
        for f in a["faces"]?.strings ?? [] { if c.byName[f] != nil { out.append(.face(f)) } else { missing.append(f) } }
        if !missing.isEmpty { throw fail("Nicht gefunden: \(missing.prefix(5).joined(separator: ", "))\(missing.count > 5 ? " und \(missing.count - 5) weitere" : "")") }
        if out.isEmpty { throw fail("Keine Familien oder Schnitte angegeben") }
        return out
    }

    private func tagNames(_ ids: Set<Int64>, _ c: Catalog) -> [JSONValue] { c.tags.filter { ids.contains($0.id) }.map { .string($0.name) } }

    private func family(_ name: String, _ faces: [CatalogFace], _ c: Catalog) -> JSONValue {
        let tags = faces.reduce(into: Set<Int64>()) { $0.formUnion(c.tags(of: $1)) }
        return .object([
            "family": .string(name), "styles": .number(Double(Set(faces.map(\.psName)).count)),
            "active": .number(Double(Set(faces.filter { c.activePaths.contains($0.path) }.map(\.psName)).count)),
            "sources": .array(Set(faces.map(\.kind.rawValue)).sorted().map(JSONValue.string)),
            "variable": .bool(faces.contains { !$0.axes.isEmpty }), "tags": .array(tagNames(tags, c)),
        ])
    }

    private func summary(_ s: ActivationSummary) -> JSONValue {
        .object([
            "activated": .number(Double(s.activated)), "already_active": .number(Double(s.alreadyActive)), "deactivated": .number(Double(s.deactivated)),
            "other_version_active_not_replaced": .array(s.skippedConflicts.map { .string("\($0.postScriptName): aktiv \($0.activeVersion), gewünscht \($0.newVersion)") }),
            "errors": .array(s.errors.sorted { $0.key < $1.key }.map { .string("\(($0.key as NSString).lastPathComponent): \($0.value)") }),
            "notes": .array(s.notes.map(JSONValue.string)),
        ])
    }
}
