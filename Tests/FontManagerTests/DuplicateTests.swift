import FontLibrary
import Foundation
import Testing
@testable import FontManagerCore

@Suite struct DuplicateTests {
    @Test("5.1 Bitgleiche Gruppen stimmen mit shasum überein")
    func identical() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "find \"$0\" -type f \\( -name '*.ttf' -o -name '*.woff' \\) -exec shasum -a 256 {} + | cut -d' ' -f1 | sort | uniq -d", s.lib]
        p.standardOutput = out
        try p.run()
        let want = Set(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init))
        let g = try await m.duplicates()
        #expect(Set(g.map(\.sha256)) == want && g.count == 1 && g[0].paths.count == 3)
    }

    @Test("5.2 Zwei Versionen erscheinen nur unter „Verwandt“")
    func related() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let r = await m.related()
        #expect(r.first { $0.postScriptName == "ZZGamma-Regular" }?.variants.map(\.version) == ["2.000", "1.000"])
        #expect(!r.contains { $0.postScriptName == "ZZDelta-Regular" })
        #expect(try await !m.duplicates().contains { $0.family == "ZZ Gamma" })
        await #expect(throws: RemovalError.self) { try await m.planRemoval([s.path("versions/v1/ZZGamma-Regular.ttf")]) }
    }

    @Test("5.3 Nie alle Exemplare; 5.5 ohne Bestätigung passiert nichts")
    func guardAll() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let all = try await m.duplicates()[0].paths
        await #expect(throws: RemovalError.wouldRemoveAll("ZZ Delta")) { try await m.planRemoval(all) }
        _ = try await m.planRemoval(Array(all.dropFirst()))
        #expect(all.allSatisfy(FileManager.default.fileExists))
    }

    @Test("5.4 Entfernen legt in den Papierkorb, Datei bleibt bitgleich, Aktivierung geht auf das verbleibende Exemplar über")
    func trash() async throws {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys)
        let g = try await m.duplicates()[0]
        _ = try await m.activate(file: g.paths[0], scope: .session)
        let plan = try await m.planRemoval([g.paths[0]])
        let r = try await m.remove(plan.confirm())
        #expect(r.errors.isEmpty && r.trashed.count == 1)
        let bin = try #require(r.trashed[g.paths[0]])
        defer { try? FileManager.default.removeItem(atPath: bin) }
        #expect(bin.contains("Trash") && !FileManager.default.fileExists(atPath: g.paths[0]))
        #expect(try FolderScanner.sha256(bin) == g.sha256)
        #expect(sys.registered == [g.paths[1]: .session])
        #expect(try await m.duplicates()[0].paths.count == 2)
    }

    @Test("5 Verändert sich das verbleibende Exemplar vor dem Entfernen, wird abgebrochen")
    func survivorChanged() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let g = try await m.duplicates()[0]
        let plan = try await m.planRemoval(Array(g.paths.dropFirst()))
        try Data("kaputt".utf8).write(to: URL(fileURLWithPath: g.paths[0]))
        let r = try await m.remove(plan.confirm())
        #expect(r.trashed.isEmpty && r.errors.count == 2)
        #expect(g.paths.allSatisfy(FileManager.default.fileExists))
    }

    @Test("5 Abgeglichene Ordner werden erkannt")
    func synced() {
        #expect(FontManager.isSynced("/x/Synology Drive/a.ttf") && FontManager.isSynced("/x/Library/Mobile Documents/a.ttf"))
        #expect(!FontManager.isSynced("/x/Fonts/a.ttf"))
    }

    @Test("R.2 Genau eine Stelle im Code entfernt Dateien, und sie nutzt den Papierkorb")
    func onlyOnePlace() throws {
        let src = fixtures.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        var trash = 0
        for case let u as URL in FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil)! where u.pathExtension == "swift" {
            let t = try String(contentsOf: u, encoding: .utf8)
            trash += t.components(separatedBy: "trashItem(").count - 1
            // Einzige Ausnahme: der Socket für Claude räumt seine eigene Socket-Datei weg, nie eine Schrift
            let checked = u.lastPathComponent == "Socket.swift" ? t.replacingOccurrences(of: "unlink(path)", with: "") : t
            for bad in ["removeItem(", "unlink(", "moveItem(", "replaceItem", "recycle(", "rmdir("] { #expect(!checked.contains(bad), "\(bad) in \(u.lastPathComponent)") }
        }
        #expect(trash == 1)
    }
}
