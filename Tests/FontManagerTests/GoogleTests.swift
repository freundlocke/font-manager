import FontActivation
import FontLibrary
@testable import FontSources
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

/// F10 mit nachgebautem Google: Katalog als JSON wie in der Doku, Dateien aus den Testschriften.
@Suite(.serialized) struct GoogleTests {
    final class Net: @unchecked Sendable {
        var version = "v1"
        var failOn: String?
        var calls: [URL] = []
        var offline = false
        let lock = NSLock()
        func catalog(_ vf: Bool) -> Data {
            let alpha: [String: Any] = ["family": "ZZ Alpha", "variants": ["regular", "700"], "version": version, "lastModified": "2026-01-01",
                                        "category": "sans-serif", "files": ["regular": "http://fonts.gstatic.com/s/zzalpha/\(version)/a.ttf",
                                                                          "700": "http://fonts.gstatic.com/s/zzalpha/\(version)/b.ttf"]]
            var v: [String: Any] = ["family": "ZZ Var", "variants": ["regular"], "version": "v3", "category": "serif",
                                    "files": ["regular": vf ? "http://fonts.gstatic.com/s/zzvar/v3/vf.ttf" : "http://fonts.gstatic.com/s/zzvar/v3/static.ttf"]]
            if vf { v["axes"] = [["tag": "wght", "start": 400, "end": 900]]; v["tags"] = [["name": "/Serif/Didone", "weight": 80]] }
            return try! JSONSerialization.data(withJSONObject: ["kind": "webfonts#webfontList", "items": [alpha, v]])
        }
        var fetch: GoogleFonts.Fetch {
            { [self] url in
                try lock.withLock {
                    calls.append(url)
                    if offline { throw URLError(.notConnectedToInternet) }
                    if let f = failOn, url.path.hasSuffix(f) { throw URLError(.networkConnectionLost) }
                }
                if url.host == "www.googleapis.com" { return catalog(url.query?.contains("capability=VF") ?? false) }
                #expect(url.scheme == "https")
                let file = switch url.lastPathComponent {
                case "a.ttf": "lib/ZZ Alpha/ZZAlpha-Regular.ttf"
                case "b.ttf": "lib/ZZ Alpha/ZZAlpha-Bold.ttf"
                case "vf.ttf": "lib/ZZVar.ttf"
                default: "lib/ZZ Beta/ZZBeta-Regular.ttf"
                }
                return try Data(contentsOf: fixtures.appending(path: file))
            }
        }
    }

    static func setup() async throws -> (Sandbox, FakeFontSystem, FontManager, Net) {
        let s = try Sandbox(copy: nil), sys = FakeFontSystem(), net = Net()
        let m = try FontManager(databasePath: s.dir.appending(path: "db.sqlite").path, system: sys)
        try await m.refreshGoogleCatalog(key: "test", fetch: net.fetch)
        return (s, sys, m, net)
    }

    @Test("10.1 Nicht vorhandene Familie: laden und aktivieren in einem Schritt; variable Fassung bevorzugt")
    func load() async throws {
        let (s, sys, m, net) = try await Self.setup()
        defer { withExtendedLifetime(s) {} }
        let cat = try #require(m.googleCatalog())
        #expect(try await m.googleState(cat.family("ZZ Alpha")!) == .notLoaded)
        let d = try await m.downloadGoogle("zz alpha", fetch: net.fetch)
        #expect(d.paths.count == 2 && d.faces == [.face("ZZAlpha-Bold"), .face("ZZAlpha-Regular")])
        _ = try await m.activate(d.faces, scope: .session)
        #expect(sys.registered.count == 2)
        #expect(try await m.googleState(cat.family("ZZ Alpha")!) == .present(version: "v1"))
        // nochmal: nichts wird doppelt geladen
        let again = try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch)
        #expect(again.paths.isEmpty && again.skipped == 2)
        let v = try await m.downloadGoogle("ZZ Var", fetch: net.fetch)
        #expect(v.paths.count == 1 && v.paths[0].contains("/ZZ Var/v3/"))
        #expect(net.calls.contains { $0.lastPathComponent == "vf.ttf" })
        let st = try await m.downloadGoogle("ZZ Var", preferStatic: true, fetch: net.fetch)
        #expect(st.paths.count == 1 && st.paths[0].contains("/ZZ Var/v3 statisch/"))
        #expect(net.calls.contains { $0.lastPathComponent == "static.ttf" })
    }

    @Test("10.2 Dateien nur im App-Ordner; ein abgebrochener Download hinterlässt nichts")
    func onlyAppFolder() async throws {
        let (s, _, m, net) = try await Self.setup()
        net.failOn = "b.ttf"
        await #expect(throws: URLError.self) { try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch) }
        let dir = m.googleFolder + "/ZZ Alpha"
        #expect(((try? FileManager.default.subpathsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".ttf") }.isEmpty)
        net.failOn = nil
        let d = try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch)
        #expect(d.paths.allSatisfy { $0.hasPrefix(m.googleFolder + "/") })
        // außer Datenbank, Katalog und Google-Ordner entsteht nichts
        let top = try FileManager.default.contentsOfDirectory(atPath: s.dir.path).filter { !$0.hasPrefix("db.sqlite") }.sorted()
        #expect(top == ["Google", "google-catalog.json"])
    }

    @Test("10.3 Offline bleibt der zuletzt geladene Katalog durchsuchbar")
    func offline() async throws {
        let (s, _, _, net) = try await Self.setup()
        net.offline = true
        let again = try FontManager(databasePath: s.dir.appending(path: "db.sqlite").path, system: FakeFontSystem())
        await #expect(throws: URLError.self) { try await again.refreshGoogleCatalog(key: "test", fetch: net.fetch) }
        let cat = try #require(again.googleCatalog())
        #expect(cat.search("var").map(\.family) == ["ZZ Var"] && cat.search("serif").count == 2)
        #expect(cat.family("ZZ Var")?.axes?.first?.tag == "wght" && cat.family("ZZ Var")?.tags?.first?.name == "/Serif/Didone")
    }

    @Test("10.4 Neue Version: wird angezeigt, kommt daneben, alte bleibt")
    func update() async throws {
        let (s, _, m, net) = try await Self.setup()
        defer { withExtendedLifetime(s) {} }
        let old = try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch)
        net.version = "v2"
        try await m.refreshGoogleCatalog(key: "test", fetch: net.fetch)
        let fam = try #require(m.googleCatalog()?.family("ZZ Alpha"))
        #expect(try await m.googleState(fam) == .updateAvailable(have: "v1", new: "v2"))
        let new = try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch)
        #expect(new.paths.count == 2 && new.paths.allSatisfy { $0.contains("/v2/") }, "\(new.paths)")
        #expect(old.paths.allSatisfy(FileManager.default.fileExists))
        #expect(try await m.googleState(fam) == .present(version: "v2"))
    }

    @Test("10.5 Ohne Schlüssel klare Meldung; der Schlüssel steht in keiner Adresse, die gemeldet wird")
    func key() async throws {
        let s = try Sandbox(copy: nil), m = try FontManager(databasePath: s.dir.appending(path: "db.sqlite").path, system: FakeFontSystem())
        await #expect(throws: GoogleFonts.MissingKey.self) { try await m.refreshGoogleCatalog(key: nil) }
        #expect(GoogleFonts.MissingKey().localizedDescription.contains("security add-generic-password"))
        // kein Schlüssel im gebauten Programm
        let bin = fixtures.deletingLastPathComponent().appending(path: "debug")
        for name in ["fontctl", "fontmanager-mcp"] {
            let d = try Data(contentsOf: bin.appending(path: name))
            #expect(d.range(of: Data("AIza".utf8)) == nil)
        }
    }

    @Test("Schlüssel kommt erst nach erfolgreicher Prüfung in den Schlüsselbund")
    func connect() async throws {
        let s = try Sandbox(copy: nil), net = Net(), saved = Saved()
        let m = try FontManager(databasePath: s.dir.appending(path: "db.sqlite").path, system: FakeFontSystem())
        net.offline = true
        await #expect(throws: URLError.self) { try await m.connectGoogle(key: "abc", save: saved.save, fetch: net.fetch) }
        #expect(saved.keys.isEmpty && m.googleCatalog() == nil)
        net.offline = false
        try await m.connectGoogle(key: "  abc\n", save: saved.save, fetch: net.fetch)
        #expect(saved.keys == ["abc"] && m.googleCatalog()?.families.count == 2)
        #expect(net.calls.last?.query?.contains("key=abc") == true)
    }
    final class Saved: @unchecked Sendable { var keys: [String] = []; var save: @Sendable (String) throws -> Void { { [self] k in keys.append(k) } } }

    @Test("Stand aller Familien auf einmal stimmt mit dem einzelnen überein")
    func states() async throws {
        let (s, _, m, net) = try await Self.setup()
        defer { withExtendedLifetime(s) {} }
        try await m.downloadGoogle("ZZ Alpha", fetch: net.fetch)
        for v in ["v1", "v10"] {
            net.version = v
            let c = try await m.refreshGoogleCatalog(key: "test", fetch: net.fetch), all = try await m.googleStates(c)
            for f in c.families { #expect(try await m.googleState(f) == all[f.family] ?? .notLoaded) }
        }
    }

    @Test("Fehler von Google werden verständlich; Dateien nur von Googles Schriftserver")
    func errors() {
        let body = Data(#"{"error":{"code":400,"details":[{"reason":"API_KEY_INVALID"},{"locale":"en"}]}}"#.utf8)
        #expect(GoogleFonts.ServerError(status: 400, body: body).localizedDescription.contains("kennt diesen Schlüssel nicht"))
        #expect(GoogleFonts.ServerError(status: 500, body: Data()).localizedDescription.contains("500"))
        #expect(GoogleFonts.fileURL("http://fonts.gstatic.com/s/a.ttf")?.absoluteString == "https://fonts.gstatic.com/s/a.ttf")
        #expect(GoogleFonts.fileURL("https://example.com/a.ttf") == nil)
    }
}
