import FontActivation
import Foundation
import JavaScriptCore
import Synchronization
import Testing
@testable import FontIntegrations
@testable import FontManagerCore

/// Nachbau von InDesign: Dokumente nennen Schriften, die im System fehlen. Neue übernimmt es wie das Original erst nach einem Fokuswechsel.
final class FakeHost: DocumentHost, @unchecked Sendable {
    let id = "test.host", name = "Testprogramm"
    var running = true, front = true, refocusWorks = true, error: HostError?
    var docs: [(id: String, fonts: [MissingFont])] = []
    /// nil: Das Programm startet noch
    var allowed: Bool? = true
    private(set) var queries = 0, refocused = 0, asked = 0
    private var known: Set<String> = []
    let system: FakeFontSystem
    init(_ s: FakeFontSystem) { system = s }
    func isRunning() -> Bool { running }
    func isFrontmost() -> Bool { front }
    func requestPermission() async -> Bool? { asked += 1; return allowed }
    func openDocuments() async throws -> [OpenDocument] {
        queries += 1
        if let error { throw error }
        return docs.map { d in OpenDocument(id: d.id, name: d.id, missing: d.fonts.filter { !known.contains($0.postScriptName) }) }
    }
    func refocus() async { refocused += 1; if refocusWorks { switchWindow() } }
    func switchWindow() { known = Set(docs.flatMap(\.fonts).map(\.postScriptName).filter { system.activePath(for: $0) != nil }) }
}

final class Events: Sendable {
    private let list = Mutex<[DocumentEvent]>([])
    func add(_ e: DocumentEvent) { list.withLock { $0.append(e) } }
    /// Seit dem letzten Aufruf
    func take() -> [DocumentEvent] { list.withLock { let l = $0; $0 = []; return l } }
}

@Suite("F15 Auto-Aktivierung über Dokumente") struct DocumentTests {
    let alpha = MissingFont(postScriptName: "ZZAlpha-Regular", family: "ZZ Alpha", style: "Regular")
    let beta = MissingFont(postScriptName: "ZZBeta-Regular", family: "ZZ Beta", style: "Regular")
    let none = MissingFont(postScriptName: "ZZNirgends-Regular", family: "ZZ Nirgends", style: "Regular")

    private func setup() async throws -> (Sandbox, FakeFontSystem, FontManager, FakeHost, Events, DocumentWatcher) {
        let s = try Sandbox(), sys = FakeFontSystem(), m = try await s.manager(sys), h = FakeHost(sys), e = Events()
        return (s, sys, m, h, e, DocumentWatcher(manager: m, host: h) { e.add($0) })
    }

    @Test("15.1 Fehlende Schriften gehen temporär an und kommen im Programm an")
    func activates() async throws {
        let (s, sys, m, h, e, w) = try await setup()
        h.docs = [("1", [alpha, beta])]
        await w.tick()
        #expect(sys.registered == [await m.path("ZZAlpha-Regular"): .session, await m.path("ZZBeta-Regular"): .session])
        #expect(h.refocused == 1)
        #expect(e.take() == [.activated(["ZZ Alpha Regular", "ZZ Beta Regular"])])
        await w.tick()
        #expect(e.take() == [.ready(["ZZ Alpha Regular", "ZZ Beta Regular"])])
        #expect(try m.store.actions().first?.actor == "Testprogramm")
        withExtendedLifetime(s) {}
    }

    @Test("15.2 Übernimmt das Programm die Schrift nicht, nennt die App den Handgriff, genau einmal")
    func hint() async throws {
        let (s, _, _, h, e, w) = try await setup()
        h.refocusWorks = false
        h.docs = [("1", [alpha])]
        for _ in 0..<6 { await w.tick() }
        #expect(e.take() == [.activated(["ZZ Alpha Regular"]), .needsSwitch(["ZZ Alpha Regular"])])
        withExtendedLifetime(s) {}
    }

    @Test("15.3 Fehlt die Schrift in der Bibliothek, kommt genau eine Meldung; später hinzugefügt geht sie an")
    func unknown() async throws {
        let (s, sys, m, h, e, w) = try await setup()
        let late = MissingFont(postScriptName: "ZZInstalled-Regular", family: "ZZ Installed", style: "Regular")
        h.docs = [("1", [none, late]), ("2", [none])]
        for _ in 0..<3 { await w.tick() }
        #expect(e.take() == [.notInLibrary(["ZZ Nirgends Regular", "ZZ Installed Regular"])])
        #expect(sys.registered.isEmpty)
        try FileManager.default.copyItem(at: fixtures.appending(path: "installed/ZZInstalled-Regular.ttf"), to: URL(fileURLWithPath: s.path("Neu.ttf")))
        try await m.sync()
        await w.tick()
        #expect(sys.registered.count == 1 && e.take() == [.activated(["ZZ Installed Regular"])])
    }

    @Test("15.4 Nach dem Beenden des Programms ist nur aus, was dafür an war")
    func quits() async throws {
        let (s, sys, m, h, e, w) = try await setup()
        _ = try await m.activate([.family("ZZ Beta")], scope: .session)
        h.docs = [("1", [alpha, beta])]
        await w.tick()
        #expect(sys.registered.count == 2)
        h.running = false
        _ = e.take()
        await w.tick(); await w.tick()
        #expect(sys.registered.keys.sorted() == [await m.path("ZZBeta-Regular")])
        #expect(e.take() == [.released(1)])
        withExtendedLifetime(s) {}
    }

    @Test("Von Hand ausgeschaltet bleibt aus, solange das Dokument offen ist")
    func manualOff() async throws {
        let (s, sys, m, h, _, w) = try await setup()
        h.refocusWorks = false
        h.docs = [("1", [alpha])]
        await w.tick()
        _ = try await m.deactivate([.family("ZZ Alpha")])
        for _ in 0..<3 { await w.tick() }
        #expect(sys.registered.isEmpty)
        // Neu geöffnet zählt neu
        h.docs = []; await w.tick()
        h.docs = [("2", [alpha])]; await w.tick()
        #expect(sys.registered.count == 1)
        withExtendedLifetime(s) {}
    }

    @Test("Eine andere aktive Version wird nie still ersetzt")
    func version() async throws {
        let (s, sys, m, h, e, w) = try await setup()
        let v1 = s.path("versions/v1/ZZGamma-Regular.ttf")
        _ = try await m.activate(file: v1, scope: .session)
        h.docs = [("1", [MissingFont(postScriptName: "ZZGamma-Regular", family: "ZZ Gamma", style: "Regular")])]
        await w.tick()
        #expect(sys.registered == [v1: .session])
        guard case .otherVersion(let c)? = e.take().first else { Issue.record("keine Meldung"); return }
        #expect(c.map(\.activeVersion) == ["1.000"])
    }

    @Test("Gefragt wird nur, wenn das Programm läuft und vorne ist; Fehler kommen einmal")
    func quiet() async throws {
        let (s, _, _, h, e, w) = try await setup()
        h.running = false; await w.tick()
        h.running = true; h.front = false; await w.tick()
        #expect(h.queries == 0)
        h.front = true; h.error = .notAllowed
        await w.tick(); await w.tick()
        #expect(e.take() == [.notAllowed])
        h.error = .busy; await w.tick()
        h.error = nil; h.docs = [("1", [alpha])]; await w.tick()
        #expect(e.take() == [.activated(["ZZ Alpha Regular"])])
        withExtendedLifetime(s) {}
    }

    @Test("Nach der Erlaubnis wird je Programmstart einmal gefragt, auch wenn das Programm erst später startet")
    func permission() async throws {
        let (s, _, _, h, e, w) = try await setup()
        h.docs = [("1", [alpha])]
        h.running = false; await w.tick()
        #expect(h.asked == 0)
        // Startet noch: weder abfragen noch einen Fehler melden, beim nächsten Mal wieder versuchen
        h.running = true; h.allowed = nil; await w.tick()
        #expect(h.asked == 1 && h.queries == 0 && e.take().isEmpty)
        h.allowed = true; await w.tick(); await w.tick()
        #expect(h.asked == 2 && h.queries == 2)
        _ = e.take()
        h.running = false; await w.tick()
        _ = e.take()
        // Abgelehnt: einmal melden, das Programm vorher nicht ansprechen
        h.running = true; h.allowed = false; await w.tick()
        #expect(h.asked == 3 && h.queries == 2 && e.take() == [.notAllowed])
        // Später in den Systemeinstellungen erlaubt
        await w.tick()
        #expect(h.asked == 3 && h.queries == 3)
        withExtendedLifetime(s) {}
    }

    @Test("Zuordnung: PostScript-Name, sonst Familie und Stil, nie eine Webschrift")
    func matching() async throws {
        let (s, _, m, _, _, _) = try await setup()
        #expect(await m.match(alpha) == .face("ZZAlpha-Regular"))
        #expect(await m.match(MissingFont(postScriptName: "", family: "zz alpha", style: "bold")) == .face("ZZAlpha-Bold"))
        #expect(await m.match(MissingFont(postScriptName: "ZZ Alpha", family: "ZZ Alpha", style: "")) == .face("ZZAlpha-Regular"))
        #expect(await m.match(none) == nil)
        withExtendedLifetime(s) {}
    }

    // MARK: InDesign

    /// Führt das echte Skript gegen ein nachgebautes `app` aus. ExtendScript selbst ist damit nicht geprüft.
    @Test("InDesign-Skript: nennt nur fehlende Schriften, verträgt Sonderzeichen und Fehler einzelner Felder")
    func script() throws {
        let js = try #require(JSContext())
        js.evaluateScript("""
        var FontStatus = { INSTALLED: 1, SUBSTITUTED: 2, NOT_AVAILABLE: 3, FAUXED: 4 };
        function fonts(list) { list.everyItem = function () { return { status: list.length == 1 ? list[0].status : list.map(function (f) { return f.status; }) }; }; return list; }
        var broken = { status: 2, fontFamily: "Größe\\tA", fontStyleName: "Fett\\nB" };
        Object.defineProperty(broken, "postscriptName", { get: function () { throw new Error("fehlt"); } });
        var app = { documents: [
          { id: 7, name: "Heft \\"1\\".indd", fonts: fonts([{ status: 1, postscriptName: "Da" }, { status: 2, postscriptName: "Weg-Regular", fontFamily: "Weg", fontStyleName: "Regular" }, broken]) },
          { id: 8, name: "Leer", fonts: fonts([]) },
          { id: 9, name: "Eine", fonts: fonts([{ status: 3, postscriptName: "X", fontFamily: "X", fontStyleName: "" }]) } ] };
        """)
        let text = try #require(js.evaluateScript(InDesignHost.script)?.toString())
        #expect(js.exception == nil)
        #expect(InDesignHost.parse(text) == [
            OpenDocument(id: "7", name: "Heft \"1\".indd", missing: [MissingFont(postScriptName: "Weg-Regular", family: "Weg", style: "Regular"),
                                                                     MissingFont(postScriptName: "", family: "Größe\tA", style: "Fett\nB")]),
            OpenDocument(id: "8", name: "Leer", missing: []),
            OpenDocument(id: "9", name: "Eine", missing: [MissingFont(postScriptName: "X", family: "X", style: "")]),
        ])
        #expect(InDesignHost.parse("").isEmpty)
    }

    @Test("InDesign-Skript liest nur")
    func readOnly() {
        for word in ["save", "close", "open(", "remove", "add(", "delete", "updateFonts", "exportFile", "Preferences", "$.", "File("] {
            #expect(!InDesignHost.script.contains(word), "\(word)")
        }
// Zuweisungen gibt es nur an eigene Variablen, nie an Eigenschaften von InDesign
        #expect(InDesignHost.script.range(of: #"\.\w+\s*=[^=]"#, options: .regularExpression) == nil)
    }

    @Test("osascript: Ergebnis, Fehlernummern und Zeitgrenze")
    func osascript() throws {
        #expect(try OSAScript.run("on run a\nreturn (item 1 of a) & \"!\"\nend run", ["ä\"\\"], timeout: 10) == "ä\"\\!")
        #expect(throws: HostError.notAllowed) { try OSAScript.run("error \"x\" number -1743", [], timeout: 10) }
        #expect(throws: HostError.busy) { try OSAScript.run("error \"x\" number -1712", [], timeout: 10) }
        #expect(throws: HostError.busy) { try OSAScript.run("delay 20", [], timeout: 0.5) }
        // Ein Programm, das nicht läuft, wird nicht gestartet
        #expect(InDesignHost.appleScript(app: "/A \"B\".app", seconds: 5).contains(#"if application "/A \"B\".app" is not running then return """#))
    }
}
