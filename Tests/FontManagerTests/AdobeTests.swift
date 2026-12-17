import FontActivation
import FontLibrary
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

/// Nachbau des Creative-Cloud-Ordners: versteckter Ordner, versteckte Dateien mit Nummern statt Namen.
@Suite struct AdobeTests {
    final class Cloud {
        let s: Sandbox, sys = FakeFontSystem(), dir: String
        init(_ copy: String? = nil) throws {
            s = try Sandbox(copy: copy)
            dir = s.dir.path + "/livetype/.r"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for i in 0..<5 { try add("many/ZZMany00\(i)-Regular.ttf", ".100\(i).otf") }
        }
        func add(_ fixture: String, _ name: String) throws {
            try FileManager.default.copyItem(atPath: fixtures.appending(path: fixture).path, toPath: dir + "/" + name)
            sys.installed.insert(dir + "/" + name)
        }
        func remove(_ name: String) throws {
            try FileManager.default.removeItem(atPath: dir + "/" + name)
            sys.installed.remove(dir + "/" + name)
        }
        func manager() async throws -> FontManager {
            let m = try FontManager(databasePath: nil, system: sys)
            if FileManager.default.fileExists(atPath: s.lib) { try await m.addFolder(s.lib) }
            try await m.addFolder(dir, kind: .adobe)
            try await m.sync()
            return m
        }
        func path(_ n: String) -> String { dir + "/" + n }
    }

    @Test("11.1 Zahl der Adobe-Schriften entspricht der Systemliste, Abweichungen werden genannt")
    func count() async throws {
        let c = try Cloud(), m = try await c.manager()
        #expect(try await m.adobeStatus() == AdobeStatus(files: 5, listed: 5, notListed: [], unknown: [], available: true))
        #expect(try await m.names("quelle:adobe").count == 5)
        _ = try await m.deactivate([.family("ZZ Many 002")])
        #expect(try await m.adobeStatus().notListed == [c.path(".1002.otf")])
        try c.add("installed/ZZInstalled-Regular.ttf", ".2000.otf")
        #expect(try await m.adobeStatus().unknown == [c.path(".2000.otf")])
    }

    @Test("11.2 Neue Schrift im Creative-Cloud-Ordner erscheint nach höchstens 10 Sekunden")
    func appears() async throws {
        let c = try Cloud(), m = try await c.manager()
        await m.startWatching()
        try await Task.sleep(for: .milliseconds(300))
        try c.add("installed/ZZInstalled-Regular.ttf", ".2000.otf")
        let t = ContinuousClock.now
        while await m.catalog.byName["ZZInstalled-Regular"] == nil, ContinuousClock.now - t < .seconds(10) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await m.catalog.byName["ZZInstalled-Regular"] != nil)
        await m.stopWatching()
    }

    @Test("11.3 Keine Datei wird aus dem Adobe-Ordner kopiert, verschoben, verändert oder zum Entfernen angeboten")
    func untouched() async throws {
        // Bitgleiche Schrift liegt auch in der eigenen Bibliothek
        let c = try Cloud("many"), m = try await c.manager()
        func sums() throws -> [String: String] {
            let l = FolderScanner.list(c.s.dir, includeHidden: true).files
            return try Dictionary(uniqueKeysWithValues: l.map { ($0.path, "\(try FolderScanner.sha256($0.path)) \($0.modified) \($0.inode)") })
        }
        let before = try sums()
        #expect(before.count == 35)
        let adobe = c.path(".1001.otf"), key = FontKey.family("ZZ Many 001")
        try await m.edit { try $0.tag([key], with: ["a"]) }
        let set = try await m.edit { let i = try $0.createSet("S"); try $0.add([key], toSet: i); return i }
        _ = try await m.activateSet(set, scope: .session, conflicts: .replace)
        _ = try await m.deactivate([key])
        _ = try await m.activate(file: adobe, scope: .persistent, conflicts: .replace)
        _ = try await m.deactivate([key])
        _ = try await m.reset()
        try await m.sync()
        #expect(try await m.duplicates().isEmpty)
        await #expect(throws: RemovalError.notADuplicate(adobe)) { try await m.planRemoval([adobe]) }
        #expect(try sums() == before)
        #expect(c.sys.registered.isEmpty)
    }

    @Test("11.4 Tags und Sets bleiben, wenn eine Adobe-Schrift in der Creative Cloud aus- und wieder eingeschaltet wird")
    func tags() async throws {
        let c = try Cloud(), m = try await c.manager(), key = FontKey.family("ZZ Many 003")
        try await m.edit { try $0.tag([key], with: ["Kunde"]); let i = try $0.createSet("S"); try $0.add([key], toSet: i) }
        try c.remove(".1003.otf")
        try await m.sync()
        #expect(await m.catalog.byFamily["ZZ Many 003"] == nil)
        // kommt unter anderer Nummer zurück
        try c.add("many/ZZMany003-Regular.ttf", ".9003.otf")
        try await m.sync()
        #expect(try await m.names("tag:kunde set:S") == ["ZZ Many 003"])
    }

    @Test("Creative Cloud abgemeldet: lokal Ausgeschaltetes bleibt nach der Rückkehr aus, auch unter neuer Nummer")
    func signedOut() async throws {
        let c = try Cloud(), m = try await c.manager()
        _ = try await m.deactivate([.family("ZZ Many 003")])
        try c.remove(".1003.otf")
        try await m.sync()
        c.sys.disabled = []
        try c.add("many/ZZMany003-Regular.ttf", ".9003.otf")
        try await m.sync()
        #expect(c.sys.disabled == [c.path(".9003.otf")])
        #expect(await !m.catalog.activePaths.contains(c.path(".9003.otf")))
    }

    @Test("Set schaltet eine ausgeschaltete Adobe-Schrift ein und danach wieder aus; was ohnehin an war, bleibt an")
    func set() async throws {
        let c = try Cloud(), m = try await c.manager(), off = c.path(".1001.otf")
        let set = try await m.edit { let i = try $0.createSet("S"); try $0.add([.family("ZZ Many 001"), .family("ZZ Many 002")], toSet: i); return i }
        _ = try await m.deactivate([.family("ZZ Many 001")])
        let r = try await m.activateSet(set, scope: .session).summary
        #expect(r?.activated == 1 && r?.alreadyActive == 1 && r?.errors == [:])
        #expect(try await m.activeSets() == [set])
        #expect(c.sys.disabled.isEmpty && c.sys.registered.isEmpty)
        try await m.sync()
        #expect(c.sys.disabled.isEmpty)
        #expect(try await m.deactivateSet(set).deactivated == 1)
        #expect(c.sys.disabled == [off])
        try await m.undo()
        #expect(c.sys.disabled.isEmpty)
        try await m.undo()
        #expect(c.sys.disabled == [off])
        try await m.undo()
        #expect(c.sys.disabled.isEmpty)
    }

    @Test("Temporär eingeschaltet gilt bis zum Abmelden, dauerhaft bleibt")
    func scopes() async throws {
        let c = try Cloud(), m = try await c.manager()
        try await m.start()
        _ = try await m.deactivate([.family("ZZ Many 001"), .family("ZZ Many 002")])
        _ = try await m.activate([.family("ZZ Many 001")], scope: .session)
        _ = try await m.activate([.family("ZZ Many 002")], scope: .persistent)
        #expect(c.sys.disabled.isEmpty)
        c.sys.logout()
        try await m.start()
        #expect(c.sys.disabled == [c.path(".1001.otf")])
    }

    @Test("Anderswo ausgeschaltet: lässt sich einschalten, Rückgängig stellt den alten Zustand her")
    func external() async throws {
        let c = try Cloud()
        c.sys.disabled = [c.path(".1001.otf")]
        let m = try await c.manager()
        try await m.start()
        #expect(c.sys.disabled.count == 1)
        #expect(try await m.activate([.family("ZZ Many 001")], scope: .persistent).summary?.activated == 1)
        #expect(c.sys.disabled.isEmpty)
        try await m.undo()
        #expect(c.sys.disabled == [c.path(".1001.otf")])
    }

    @Test("Gleiche Schrift auch in der eigenen Bibliothek: nie beide zugleich aktiv")
    func both() async throws {
        let c = try Cloud("many"), m = try await c.manager(), adobe = c.path(".1001.otf"), own = c.s.path("ZZMany001-Regular.ttf")
        // bitgleich und schon über Adobe an: nichts zu tun
        #expect(try await m.activate([.family("ZZ Many 001")], scope: .session).summary?.alreadyActive == 1)
        #expect(c.sys.registered.isEmpty)
        // Adobe aus: die eigene Datei springt ein, Adobe bleibt aus
        _ = try await m.deactivate([.family("ZZ Many 001")])
        _ = try await m.activate([.family("ZZ Many 001")], scope: .session)
        #expect(c.sys.registered == [own: .session] && c.sys.disabled == [adobe])
    }

    @Test("Absprung zu Adobe Fonts")
    func page() {
        #expect(FontManager.adobeFontsPage().absoluteString == "https://fonts.adobe.com/fonts")
        #expect(FontManager.adobeFontsPage(searching: " Freight Sans & Co ").absoluteString == "https://fonts.adobe.com/search?query=Freight%20Sans%20%26%20Co")
    }
}
