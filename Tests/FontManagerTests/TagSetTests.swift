import FontStore
import Foundation
import Testing
@testable import FontManagerCore

@Suite struct TagSetTests {
    @Test("3.1 300 Familien taggen in unter 1 Sekunde, ein Schritt zurück")
    func many() throws {
        let s = try FontStore()
        let keys = (0..<300).map { FontKey.family("F\($0)") }
        let t = ContinuousClock.now
        try s.tag(keys, with: ["Kunde A"])
        #expect(ContinuousClock.now - t < .seconds(1))
        #expect(try s.catalog().assignments.count == 300)
        try s.undo()
        let c = try s.catalog()
        #expect(c.assignments.isEmpty && c.tags.isEmpty)
        #expect(throws: StoreError.nothingToUndo) { try s.undo() }
    }

    @Test("3.2 Filter mit UND, ODER, NICHT")
    func filter() async throws {
        let s = try Sandbox(), m = try await s.manager()
        try await m.edit {
            try $0.tag([.family("ZZ Alpha"), .family("ZZ Beta"), .family("ZZ Beta Trial")], with: ["Kunde A"])
            try $0.tag([.family("ZZ Alpha"), .family("ZZ Beta Trial"), .family("ZZ Gamma")], with: ["elegant"])
            try $0.tag([.family("ZZ Beta Trial")], with: ["Trial"])
        }
        #expect(try await m.names(#"tag:"Kunde A" UND tag:elegant, NICHT tag:trial"#) == ["ZZ Alpha"])
        #expect(try await m.names(#"(tag:trial ODER tag:elegant) -tag:"kunde a""#) == ["ZZ Gamma"])
        #expect(try await m.names("tag:gibtsnicht") == [])
        #expect(try await m.names("ist:variabel") == ["ZZ Var"])
        #expect(try await m.names("alpha gewicht:600-900") == ["ZZ Alpha"])
        for bad in ["(", "tag:a UND", "ist:blau", "\"offen", ")"] { await #expect(throws: RuleSyntaxError.self) { try await m.parse(bad) } }
    }

    @Test("3.3 Groß- und Kleinschreibung ergibt keinen zweiten Tag")
    func caseInsensitive() throws {
        let s = try FontStore()
        try s.tag([.family("A")], with: ["Elegant"])
        try s.tag([.family("B")], with: [" elegant ", "ELEGANT"])
        let c = try s.catalog()
        #expect(c.tags.map(\.name) == ["Elegant"] && c.assignments.count == 2)
        try s.tag([.family("A")], with: ["Österreich"]); try s.tag([.family("A")], with: ["österreich"])
        #expect(try s.catalog().tags.count == 2)
    }

    @Test("3.4 Umbenennen und Zusammenführen verliert nichts, Rückgängig stellt alles her")
    func merge() throws {
        let s = try FontStore()
        try s.tag([.family("A"), .family("B")], with: ["eins"])
        try s.tag([.family("B"), .face("C-Bold")], with: ["zwei"])
        let before = try s.catalog().assignments
        try s.renameTag("eins", to: "Zwei")
        var c = try s.catalog()
        #expect(c.tags.count == 1 && Set(c.assignments.keys) == [.family("A"), .family("B"), .face("C-Bold")])
        try s.undo()
        c = try s.catalog()
        #expect(c.assignments == before && c.tags.count == 2)
        try s.renameTag("eins", to: "Eins")
        #expect(try s.catalog().tag(named: "eins")?.name == "Eins")
        #expect(throws: StoreError.notFound("Tag „nix“")) { try s.renameTag("nix", to: "x") }
        #expect(throws: StoreError.emptyName) { try s.renameTag("eins", to: "  ") }
    }

    @Test("4.1 Vier Ebenen, Umsortieren, keine Kreise")
    func nesting() throws {
        let s = try FontStore()
        let a = try s.createSet("A"), b = try s.createSet("B", parent: a), c = try s.createSet("C", parent: b), d = try s.createSet("D", parent: c)
        try s.add([.family("X")], toSet: d)
        #expect(try s.catalog().keys(inSet: a) == [.family("X")])
        #expect(throws: StoreError.cycle) { try s.moveSet(a, to: d) }
        #expect(throws: StoreError.cycle) { try s.moveSet(a, to: a) }
        #expect(try s.catalog().set(a)?.parentId == nil)
        let e = try s.createSet("E", parent: a)
        try s.moveSet(e, to: a, position: 0)
        #expect(try s.catalog().sets.filter { $0.parentId == a }.sorted { $0.position < $1.position }.map(\.id) == [e, b])
        try s.moveSet(c, to: nil)
        #expect(try s.catalog().keys(inSet: a).isEmpty)
    }

    @Test("4.1b Smart Sets dürfen sich nicht im Kreis benutzen")
    func smartCycle() throws {
        let s = try FontStore()
        let a = try s.createSet("A", rule: .text("x")), b = try s.createSet("B", rule: .set(a))
        #expect(throws: StoreError.cycle) { try s.setRule(a, .not(.set(b))) }
        let p = try s.createSet("P")
        #expect(throws: StoreError.cycle) { try s.createSet("K", parent: p, rule: .set(p)) }
        #expect(throws: StoreError.staticSetExpected) { try s.add([.family("x")], toSet: a) }
    }

    @Test("4.2 Smart Set enthält eine frisch getaggte Schrift sofort, auch wenn es aktiv ist")
    func smart() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        try await m.edit { try $0.tag([.family("ZZ Alpha")], with: ["Projekt"]) }
        let rule = try await m.parse("tag:projekt")
        let id = try await m.edit { try $0.createSet("Smart", rule: rule) }
        _ = try await m.activateSet(id, scope: .session)
        #expect(sys.registered.count == 2)
        let t = ContinuousClock.now
        try await m.edit { try $0.tag([.family("ZZ Beta")], with: ["projekt"]) }
        #expect(ContinuousClock.now - t < .seconds(1))
        #expect(await m.catalog.keys(inSet: id).contains(.face("ZZBeta-Regular")))
        #expect(sys.registered.count == 3)
        try await m.edit { try $0.untag([.family("ZZ Alpha")], "Projekt") }
        #expect(sys.registered.count == 1)
    }

    @Test("4.3 Schrift bleibt an, solange ein anderes aktives Set sie enthält")
    func reasons() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let (a, b) = try await m.edit { try ($0.createSet("A"), $0.createSet("B")) }
        try await m.edit { try $0.add([.family("ZZ Alpha"), .family("ZZ Beta")], toSet: a); try $0.add([.family("ZZ Beta")], toSet: b) }
        _ = try await m.activateSet(a, scope: .session)
        _ = try await m.activateSet(b, scope: .persistent)
        let beta = await m.path("ZZBeta-Regular")
        #expect(sys.registered[beta] == .persistent)
        _ = try await m.deactivateSet(a)
        #expect(sys.registered == [beta: .persistent])
        _ = try await m.deactivateSet(b)
        #expect(sys.registered.isEmpty)
    }

    @Test("4.4 Set löschen löscht weder Schrift noch Tag, beendet aber seine Aktivierung")
    func deleteSet() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let a = try await m.edit { try $0.createSet("A") }
        let b = try await m.edit { try $0.createSet("B", parent: a) }
        try await m.edit { try $0.add([.family("ZZ Alpha")], toSet: b); try $0.tag([.family("ZZ Alpha")], with: ["t"]) }
        _ = try await m.activateSet(a, scope: .session)
        let faces = await m.catalog.faces.count
        try await m.edit { try $0.deleteSet(a) }
        #expect(await m.catalog.faces.count == faces)
        let after = await m.catalog
        #expect(after.tags.count == 1 && after.sets.isEmpty)
        #expect(sys.registered.isEmpty)
        try await m.undo()
        #expect(await m.catalog.keys(inSet: a) == [.family("ZZ Alpha")])
        #expect(sys.registered.count == 2)
    }

    @Test("Leeres Set aktivieren ist kein Fehler")
    func empty() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let a = try await m.edit { try $0.createSet("leer") }
        #expect(try await m.activateSet(a, scope: .session).summary?.notes == ["Das Set ist leer"])
    }
}

@Suite struct ActiveSetTests {
    @Test("Einzeln ausgeschaltete Schrift eines aktiven Sets bleibt aus, bis das Set neu aktiviert wird")
    func stayOff() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let set = try await m.edit { let i = try $0.createSet("S"); try $0.add([.family("ZZ Alpha"), .family("ZZ Beta")], toSet: i); return i }
        _ = try await m.activateSet(set, scope: .session)
        #expect(sys.registered.count == 3)
        _ = try await m.deactivate([.family("ZZ Beta")])
        try await m.edit { try $0.tag([.family("ZZ Gamma")], with: ["x"]) }
        try await m.edit { try $0.add([.family("ZZ Delta")], toSet: set) }
        #expect(sys.registered.count == 3 && !sys.registered.keys.contains { $0.contains("ZZBeta") })
        try await m.undo(count: 2)
        try await m.undo()
        #expect(sys.registered.count == 3 && sys.registered.keys.contains { $0.contains("ZZBeta") })
        _ = try await m.deactivate([.family("ZZ Beta")])
        _ = try await m.activateSet(set, scope: .session)
        #expect(sys.registered.count == 3 && sys.registered.keys.contains { $0.contains("ZZBeta") })
    }
}
