import FontActivation
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

@Suite struct FolderTests {
    private func active(_ sys: FakeFontSystem, _ s: Sandbox) -> Set<String> { Set(sys.registered.keys.map { String($0.dropFirst(s.lib.count + 1)) }) }

    @Test("Ordnerbaum zeigt die Unterordner wie im Finder")
    func tree() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let t = await m.catalog.folderTree(try m.store.roots())
        #expect(t.count == 1 && t[0].path == s.lib)
        #expect(t[0].children.map(\.name) == ["dup", "versions", "ZZ Alpha", "ZZ Beta", "ZZ Beta Trial"])
        #expect(t[0].children[0].children.map(\.name) == ["a", "b", "c"])
        #expect(t[0].children[1].families == 1)
    }

    @Test("Ordner an und aus, nur seine Dateien, ein Schritt zurück")
    func onOff() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let r = try await m.activateFolder(s.path("ZZ Alpha"), scope: .session).summary
        #expect(r?.activated == 2)
        #expect(active(sys, s) == ["ZZ Alpha/ZZAlpha-Regular.ttf", "ZZ Alpha/ZZAlpha-Bold.ttf"])
        _ = try await m.deactivateFolder(s.path("ZZ Alpha"))
        #expect(sys.registered.isEmpty)
        try await m.undo()
        #expect(sys.registered.count == 2)
        try await m.undo()
        #expect(sys.registered.isEmpty)
        #expect(try await m.folderSwitches().isEmpty)
        await #expect(throws: StoreError.self) { try await m.activateFolder(s.path("web"), scope: .session) }
    }

    @Test("„ZZ Beta“ schaltet „ZZ Beta Trial“ nicht mit")
    func prefix() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.path("ZZ Beta"), scope: .session)
        _ = try await m.activateFolder(s.path("ZZ Beta Trial"), scope: .session)
        _ = try await m.deactivateFolder(s.path("ZZ Beta"))
        #expect(active(sys, s) == ["ZZ Beta Trial/ZZBetaTrial-Regular.ttf"])
    }

    @Test("Eingeschalteter Ordner: neue Dateien gehen an, gelöschte aus, ohne Schalter passiert nichts")
    func watched() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.path("ZZ Alpha"), scope: .persistent)
        func copy(_ n: String, _ to: String) throws { try FileManager.default.copyItem(at: fixtures.appending(path: "many/\(n).ttf"), to: URL(fileURLWithPath: s.path(to))) }
        try FileManager.default.createDirectory(atPath: s.path("ZZ Alpha/neu"), withIntermediateDirectories: true)
        try copy("ZZMany001-Regular", "ZZ Alpha/neu/x.ttf")
        try copy("ZZMany002-Regular", "ZZ Beta/y.ttf")
        try await m.sync()
        #expect(sys.registered[s.path("ZZ Alpha/neu/x.ttf")] == .persistent)
        #expect(sys.registered.count == 3)
        try FileManager.default.moveItem(atPath: s.path("ZZ Alpha/neu/x.ttf"), toPath: s.path("ZZ Beta/x.ttf"))
        try await m.sync()
        #expect(sys.registered.count == 2)
    }

    @Test("Unterordner im eingeschalteten Ordner lässt sich herausnehmen und bleibt aus, auch für neue Dateien")
    func nested() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.lib, scope: .session)
        let all = sys.registered.count
        _ = try await m.deactivateFolder(s.path("ZZ Alpha"))
        #expect(sys.registered.count == all - 2)
        #expect(try await m.folderSwitches() == [s.lib: .session, s.path("ZZ Alpha"): .off])
        try FileManager.default.copyItem(at: fixtures.appending(path: "many/ZZMany001-Regular.ttf"), to: URL(fileURLWithPath: s.path("ZZ Alpha/x.ttf")))
        try await m.sync()
        #expect(sys.registered.count == all - 2)
        _ = try await m.activateFolder(s.lib, scope: .session)
        #expect(sys.registered.count == all + 1)
        #expect(try await m.folderSwitches() == [s.lib: .session])
        _ = try await m.deactivateFolder(s.lib)
        #expect(sys.registered.isEmpty)
    }

    @Test("Einzeln ausgeschaltet bleibt aus; einzeln oder im Set aktiviert bleibt an, wenn der Ordner ausgeht")
    func mixed() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.path("ZZ Alpha"), scope: .session)
        _ = try await m.deactivate([.face("ZZAlpha-Bold")])
        try FileManager.default.copyItem(at: fixtures.appending(path: "many/ZZMany001-Regular.ttf"), to: URL(fileURLWithPath: s.path("ZZ Alpha/x.ttf")))
        try await m.sync()
        #expect(active(sys, s) == ["ZZ Alpha/ZZAlpha-Regular.ttf", "ZZ Alpha/x.ttf"])
        _ = try await m.activate([.face("ZZAlpha-Bold")], scope: .persistent)
        let r = try await m.deactivateFolder(s.path("ZZ Alpha"))
        #expect(active(sys, s) == ["ZZ Alpha/ZZAlpha-Bold.ttf"] && r.notes.count == 1)
    }

    @Test("Nach der Abmeldung: temporärer Ordner aus, dauerhafter an")
    func login() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.path("ZZ Alpha"), scope: .session)
        _ = try await m.activateFolder(s.path("ZZ Beta"), scope: .persistent)
        try await m.start()
        sys.logout()
        try await m.start()
        #expect(active(sys, s) == ["ZZ Beta/ZZBeta-Regular.ttf"])
        #expect(try await m.folderSwitches() == [s.path("ZZ Beta"): .persistent])
        _ = try await m.reset()
        #expect(try await m.folderSwitches().isEmpty && sys.registered.isEmpty)
    }

    @Test("Pausierter Ordner kommt nach dem Fortsetzen wieder, entfernter nicht")
    func pause() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activateFolder(s.path("ZZ Alpha"), scope: .session)
        let id = try #require(try m.store.roots().first?.id)
        try await m.setPaused(id, true)
        try await m.edit { try $0.tag([.family("ZZ Alpha")], with: ["x"]) }
        try await m.setPaused(id, false)
        try await m.sync()
        #expect(sys.registered.count == 2)
        try await m.removeFolder(id)
        #expect(sys.registered.isEmpty)
        #expect(try await m.folderSwitches().isEmpty)
    }
}

@Suite struct FavoriteTests {
    @Test("Herz je Schnitt, Filter ist:favorit, Rückgängig, übersteht Neustart")
    func heart() async throws {
        let s = try Sandbox(), db = s.dir.appending(path: "db.sqlite").path, m = try await s.manager(db: db)
        try await m.edit { try $0.setFavorite(["ZZAlpha-Bold"], true) }
        #expect(try await m.catalog.match(m.parse("ist:favorit")).map(\.psName) == ["ZZAlpha-Bold"])
        let again = try FontManager(databasePath: db, system: FakeFontSystem())
        #expect(await again.catalog.favorites == ["ZZAlpha-Bold"])
        try await m.edit { try $0.setFavorite(["ZZAlpha-Bold"], false) }
        #expect(await m.catalog.favorites.isEmpty)
        try await m.undo()
        #expect(await m.catalog.favorites == ["ZZAlpha-Bold"])
        try await m.undo()
        #expect(await m.catalog.favorites.isEmpty)
    }
}
