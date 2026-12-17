import CoreText
import FontActivation
import FontLibrary
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

@Suite struct ActivationTests {
    @Test("2.2 Nach dem Abmelden ist Temporäres vergessen, Dauerhaftes an")
    func logout() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), db = s.dir.appending(path: "db.sqlite").path
        let m = try await s.manager(sys, db: db)
        try await m.start()
        _ = try await m.activate([.family("ZZ Alpha")], scope: .session)
        _ = try await m.activate([.family("ZZ Beta")], scope: .persistent)
        let beta = await m.path("ZZBeta-Regular")
        sys.logout()
        let again = try FontManager(databasePath: db, system: sys)
        try await again.start()
        #expect(sys.registered == [beta: .persistent])
        // Absturz ohne Abmelden: temporär bleibt bestehen
        _ = try await again.activate([.family("ZZ Alpha")], scope: .session)
        let third = try FontManager(databasePath: db, system: sys)
        try await third.start()
        #expect(sys.registered.count == 3)
    }

    @Test("2.3 Installierte und Adobe-Schriften aus- und einschalten, Rückgängig inklusive")
    func installed() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let folder = s.dir.appending(path: "Fonts")
        try FileManager.default.copyItem(at: fixtures.appending(path: "installed"), to: folder)
        let p = folder.appending(path: "ZZInstalled-Regular.ttf").path
        sys.installed = [p]
        try await m.addFolder(folder.path, kind: .installed)
        try await m.sync()
        let hash = try FolderScanner.sha256(p)
        #expect(try await m.deactivate([.family("ZZ Installed")]).deactivated == 1)
        #expect(sys.disabled == [p])
        #expect(await m.state(of: m.catalog.faces.first { $0.path == p }!) == .disabled)
        _ = try await m.activate([.family("ZZ Installed")], scope: .persistent)
        #expect(sys.disabled.isEmpty && sys.registered.isEmpty)
        _ = try await m.deactivate([.family("ZZ Installed")])
        try await m.undo()
        #expect(sys.disabled.isEmpty)
        #expect(try FolderScanner.sha256(p) == hash)
    }

    @Test("2.5 Zweite Version: erst fragen, danach genau eine aktiv")
    func conflict() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let v1 = s.path("versions/v1/ZZGamma-Regular.ttf"), v2 = s.path("versions/v2/ZZGamma-Regular.ttf")
        _ = try await m.activate([.family("ZZ Gamma")], scope: .session)
        #expect(sys.registered == [v2: .session])
        guard case .needsDecision(let c) = try await m.activate(file: v1, scope: .session) else { Issue.record("keine Rückfrage"); return }
        #expect(c.map(\.activeVersion) == ["2.000"] && c.map(\.newVersion) == ["1.000"])
        #expect(sys.registered == [v2: .session])
        #expect(try await m.activate(file: v1, scope: .session, conflicts: .skip).summary?.skippedConflicts.count == 1)
        #expect(sys.registered == [v2: .session])
        _ = try await m.activate(file: v1, scope: .session, conflicts: .replace)
        #expect(sys.registered == [v1: .session])
        try await m.undo()
        #expect(sys.registered == [v2: .session])
    }

    @Test("2.5b Bevorzugte Version wird künftig genommen")
    func preferred() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let v1 = s.path("versions/v1/ZZGamma-Regular.ttf")
        try await m.prefer(file: v1)
        _ = try await m.activate([.family("ZZ Gamma")], scope: .session)
        #expect(sys.registered == [v1: .session])
    }

    @Test("Bitgleiches Duplikat wird nicht doppelt aktiviert")
    func identical() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activate(file: s.path("dup/a/ZZDelta-Regular.ttf"), scope: .session)
        let r = try await m.activate(file: s.path("dup/b/ZZDelta-Regular.ttf"), scope: .session).summary
        #expect(r?.alreadyActive == 1 && r?.activated == 0 && sys.registered.count == 1)
    }

    @Test("2.6 Viele Schriften: Rückfrage, Zusammenfassung, Einzelfehler brechen nichts ab")
    func many() async throws {
        let s = try Sandbox(copy: "many"), sys = FakeFontSystem(), m = try await s.manager(sys)
        let keys = await m.catalog.byFamily.keys.map { FontKey.family($0) }
        sys.failing = [s.path("ZZMany003-Regular.ttf")]
        let r = try await m.activate(keys, scope: .session, confirmed: true).summary
        #expect(r?.activated == 29 && r?.errors.count == 1)
        #expect(FontManager.confirmationLimit == 200)
    }

    @Test("Notausgang stellt den Ausgangszustand her")
    func reset() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activate([.family("ZZ Alpha"), .family("ZZ Var")], scope: .persistent)
        _ = try await m.reset()
        #expect(sys.registered.isEmpty && sys.disabled.isEmpty)
    }

    @Test("Aktive Datei wird gelöscht: Anmeldung verschwindet")
    func deletedWhileActive() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        _ = try await m.activate([.family("ZZ Beta")], scope: .session)
        try FileManager.default.removeItem(atPath: s.path("ZZ Beta/ZZBeta-Regular.ttf"))
        try await m.sync()
        #expect(sys.registered.isEmpty)
    }

    @Test("Webfonts und Unbekanntes lassen sich nicht aktivieren")
    func refuse() async throws {
        let s = try Sandbox(), m = try await s.manager()
        await #expect(throws: FontSystemError.self) { try await m.activate(file: s.path("web/ZZBeta-Regular.woff"), scope: .session) }
        await #expect(throws: StoreError.self) { try await m.activate([.family("Gibt es nicht")], scope: .session) }
    }
}

/// Echte macOS-Schriftverwaltung, nur mit erzeugten Testschriften. Alles wird am Ende abgemeldet.
@Suite(.serialized) struct RealSystemTests {
    /// Fragt in einem zweiten Prozess nach, welche Datei macOS für einen Namen benutzt.
    static func otherProcess(_ name: String) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = fixtures.deletingLastPathComponent().appending(path: "debug/fontctl")
        p.arguments = ["system-pfad", name]
        p.standardOutput = out
        try p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("2.1 Aktivierte Schrift ist in einem zweiten Prozess sichtbar, Pfad zeigt auf das Original")
    func visible() async throws {
        let s = try Sandbox(), m = try await s.manager(CoreTextFontSystem())
        for scope in [ActivationScope.session, .persistent] {
            let r = try await m.activate([.family("ZZ Alpha")], scope: scope).summary
            #expect(r?.errors == [:] && r?.activated == 2)
            let path = await m.path("ZZAlpha-Regular")
            #expect(try Self.otherProcess("ZZAlpha-Regular") == path)
            #expect(await m.state(of: m.catalog.faces.first { $0.path == path }!) == (scope == .session ? .session : .persistent))
            _ = try await m.reset()
            #expect(try Self.otherProcess("ZZAlpha-Regular") == "")
        }
    }

    @Test("2.6 Ein schon offenes Programm sieht neue Schriften sofort und bekommt eine einzige Meldung")
    func runningApp() async throws {
        let s = try Sandbox(copy: "many"), m = try await s.manager(CoreTextFontSystem())
        let p = Process(), out = Pipe()
        p.executableURL = fixtures.deletingLastPathComponent().appending(path: "debug/fontctl")
        p.arguments = ["lauschen", "ZZMany007-Regular", "3"]
        p.standardOutput = out
        try p.run()
        // erst aktivieren, wenn das Programm läuft und lauscht
        let ready = out.fileHandleForReading.availableData
        #expect(String(decoding: ready, as: UTF8.self).contains("bereit"))
        let r = try await m.activate((0..<30).map { .family(String(format: "ZZ Many %03d", $0)) }, scope: .session).summary
        #expect(r?.activated == 30)
        p.waitUntilExit()
        let line = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: " ").map(String.init)
        _ = try await m.reset()
        #expect(line.count == 3)
        #expect(line.first == "1", "30 Schriften, eine Meldung")
        #expect(line.dropFirst().first == s.path("ZZMany007-Regular.ttf"))
        #expect(line.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "true", "auch in der Cocoa-Schriftliste des laufenden Programms")
    }

    @Test("2.5 Versionswechsel im echten System")
    func version() async throws {
        let s = try Sandbox(), m = try await s.manager(CoreTextFontSystem())
        let v1 = s.path("versions/v1/ZZGamma-Regular.ttf"), v2 = s.path("versions/v2/ZZGamma-Regular.ttf")
        _ = try await m.activate([.family("ZZ Gamma")], scope: .session)
        #expect(try Self.otherProcess("ZZGamma-Regular") == v2)
        guard case .needsDecision = try await m.activate(file: v1, scope: .session) else { Issue.record("keine Rückfrage"); return }
        _ = try await m.activate(file: v1, scope: .session, conflicts: .replace)
        #expect(try Self.otherProcess("ZZGamma-Regular") == v1)
        _ = try await m.reset()
        #expect(try Self.otherProcess("ZZGamma-Regular") == "")
    }
}
