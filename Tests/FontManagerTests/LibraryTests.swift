import FontLibrary
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

@Suite struct LibraryTests {
    @Test("1.1 Dateizahl stimmt, kaputte Dateien stehen in einer Liste")
    func count() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let find = Process(), pipe = Pipe()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/find")
        find.arguments = [s.lib, "-type", "f", "(", "-iname", "*.ttf", "-o", "-iname", "*.otf", "-o", "-iname", "*.woff", ")"]
        find.standardOutput = pipe
        try find.run()
        let n = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").count
        let files = try m.store.files()
        #expect(files.count == n)
        let problems = try await m.problems()
        #expect(problems.map { ($0.path as NSString).lastPathComponent } == ["ZZKaputt.ttf"])
        #expect(problems.first?.error != nil)
    }

    @Test("1.2 Neustart liest unveränderte Dateien nicht erneut")
    func restart() async throws {
        let s = try Sandbox(), db = s.dir.appending(path: "db.sqlite").path
        _ = try await s.manager(db: db)
        let again = try FontManager(databasePath: db, system: FakeFontSystem())
        let r = try await again.sync()
        #expect(!r.hasChanges && r.unchanged > 10)
        #expect(await !again.catalog.faces.isEmpty)
    }

    @Test("1.3 Neue, geänderte und gelöschte Dateien erscheinen nach höchstens 5 Sekunden")
    func watch() async throws {
        let s = try Sandbox(), m = try await s.manager()
        await m.startWatching()
        try await Task.sleep(for: .milliseconds(300))
        func wait(_ what: String, _ ok: () async -> Bool) async {
            let t = ContinuousClock.now
            while ContinuousClock.now - t < .seconds(5) {
                if await ok() { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("\(what) nicht innerhalb von 5 Sekunden")
        }
        let new = s.path("neu.ttf")
        try FileManager.default.copyItem(at: fixtures.appending(path: "installed/ZZInstalled-Regular.ttf"), to: URL(fileURLWithPath: new))
        await wait("neu") { await m.catalog.byName["ZZInstalled-Regular"] != nil }
        let other = try Data(contentsOf: fixtures.appending(path: "many/ZZMany001-Regular.ttf"))
        try other.write(to: URL(fileURLWithPath: new))
        await wait("geändert") { let c = await m.catalog; return c.byName["ZZInstalled-Regular"] == nil && c.byName["ZZMany001-Regular"] != nil }
        try FileManager.default.removeItem(atPath: new)
        await wait("gelöscht") { await m.catalog.byName["ZZMany001-Regular"] == nil }
        await m.stopWatching()
    }

    @Test("1.4 Umbenennen und Verschieben erhält Tags, Sets und Aktiv-Status")
    func move() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let set = try await m.edit { try $0.createSet("S") }
        try await m.edit { try $0.tag([.family("ZZ Alpha")], with: ["Kunde"]); try $0.add([.face("ZZAlpha-Bold")], toSet: set) }
        _ = try await m.activate([.face("ZZAlpha-Bold")], scope: .session)
        let old = await m.path("ZZAlpha-Bold")
        try FileManager.default.createDirectory(atPath: s.path("woanders"), withIntermediateDirectories: true)
        let new = s.path("woanders/Neuer Name.ttf")
        try FileManager.default.moveItem(atPath: old, toPath: new)
        let r = try await m.sync()
        #expect(r.moved == 1 && r.missing == 0 && r.added == 0)
        #expect(try await m.names("tag:kunde") == ["ZZ Alpha"])
        #expect(await m.catalog.keys(inSet: set) == [.face("ZZAlpha-Bold")])
        #expect(sys.registered == [new: .session])
    }

    @Test("1.5 Ordner weg und wieder da: Tags und Sets bleiben")
    func unmount() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let set = try await m.edit { try $0.createSet("S") }
        try await m.edit { try $0.tag([.family("ZZ Beta")], with: ["x"]); try $0.add([.family("ZZ Beta")], toSet: set) }
        let away = s.dir.appending(path: "weg").path
        try FileManager.default.moveItem(atPath: s.lib, toPath: away)
        var r = try await m.sync()
        #expect(r.missing == 0)
        #expect(await m.catalog.faces.allSatisfy { !$0.usable })
        #expect(await m.catalog.tags.count == 1)
        try FileManager.default.moveItem(atPath: away, toPath: s.lib)
        r = try await m.sync()
        #expect(!r.hasChanges)
        #expect(try await m.names("tag:x") == ["ZZ Beta"])
        #expect(await m.catalog.faces.contains { $0.usable })
    }

    @Test("1.5b Tags überstehen auch Entfernen und erneutes Einbinden des Ordners")
    func removeRoot() async throws {
        let s = try Sandbox(), m = try await s.manager()
        try await m.edit { try $0.tag([.family("ZZ Beta")], with: ["x"]) }
        let id = try m.store.roots()[0].id!
        try await m.removeFolder(id)
        #expect(await m.catalog.faces.isEmpty)
        #expect(FileManager.default.fileExists(atPath: s.path("ZZ Beta/ZZBeta-Regular.ttf")))
        try await m.addFolder(s.lib)
        try await m.sync()
        #expect(try await m.names("tag:x") == ["ZZ Beta"])
    }

    @Test("1.6 Links erzeugen keine zweiten Einträge, Kreise keine Endlosschleife")
    func links() async throws {
        let s = try Sandbox(), m = try await s.manager()
        #expect(await m.catalog.byName["ZZAlpha-Regular"]?.count == 1)
        #expect(try m.store.files().allSatisfy { !$0.path.contains("/links/") })
    }

    @Test("Pausierter Ordner verschwindet aus der Ansicht und kommt zurück")
    func pause() async throws {
        let s = try Sandbox(), m = try await s.manager(), id = try m.store.roots()[0].id!
        try await m.setPaused(id, true)
        #expect(await m.catalog.faces.isEmpty)
        try await m.setPaused(id, false)
        #expect(await !m.catalog.faces.isEmpty)
    }

    @Test("Webfonts sind ausgeblendet, aber per Filter sichtbar")
    func web() async throws {
        let s = try Sandbox(), m = try await s.manager()
        #expect(await m.catalog.match(.family("ZZ Beta")).allSatisfy { !$0.format.isWebFont })
        #expect(await m.catalog.match(.format(.woff)).count == 1)
    }

    @Test("Versionen werden als Zahl verglichen")
    func versions() {
        #expect(FontVersion("Version 1.005;hotconv 1.0") < FontVersion("Version 1.5"))
        #expect(FontVersion("Version 1.1") == FontVersion("1.100"))
        #expect(FontVersion("Version 10.0") > FontVersion("Version 9.9"))
        #expect(FontVersion("Version 2.1").description == "2.100")
        #expect(FontVersion("2 beta Version 3.5") == FontVersion("3.500") && FontVersion("ohne Zahl").major == 0 && FontVersion("7").major == 7)
    }

    @Test("R.1 Schriftdateien bleiben nach allen Vorgängen bitgleich")
    func untouched() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        func sums() throws -> [String: String] {
            try Dictionary(uniqueKeysWithValues: FolderScanner.list(URL(fileURLWithPath: s.lib)).files.map { ($0.path, try FolderScanner.sha256($0.path)) })
        }
        let before = try sums()
        try await m.edit { try $0.tag([.family("ZZ Alpha")], with: ["a"]) }
        _ = try await m.activate([.family("ZZ Alpha"), .family("ZZ Var")], scope: .persistent)
        _ = try await m.deactivate([.family("ZZ Alpha")])
        _ = try await m.reset()
        try await m.sync()
        #expect(try sums() == before)
    }
}
