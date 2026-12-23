import CoreText
import FontAnalysis
import FontLibrary
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

/// Nacheinander: Jede Systemschrift fragt den Schriftdienst von macOS. Gleichzeitig belegten die Anfragen alle Threads, und der ganze Testlauf stand.
@Suite("F13 und F14 Formanalyse", .serialized) struct FormTests {
    /// Systemschrift nach PostScript-Namen. Liefert nichts, wenn macOS sie durch eine andere ersetzt
    private func font(_ name: String) throws -> CTFont {
        let f = CTFontCreateWithName(name as CFString, 1000, nil)
        try #require(CTFontCopyPostScriptName(f) as String == name)
        return f
    }
    private func metrics(_ name: String) throws -> FaceMetrics {
        guard case .ok(let m) = Measure.measure(try font(name)) else { throw CocoaError(.featureUnsupported) }
        return m
    }
    private func form(_ name: String) throws -> FontForm { Classify.form(try font(name), name: name, os2: nil, features: []).form }

    @Test("13.1 Strichkontrast: Didot und Bodoni vor Georgia vor Helvetica")
    func contrast() throws {
        let didot = try metrics("Didot").contrast, bodoni = try metrics("BodoniSvtyTwoITCTT-Book").contrast, georgia = try metrics("Georgia").contrast, helvetica = try metrics("Helvetica").contrast
        #expect(min(didot, bodoni) > georgia)
        #expect(georgia > helvetica)
        #expect(helvetica < 1.4)
    }

    @Test("13.1 Der Stamm wächst mit der Strichstärke")
    func stem() throws {
        #expect(try metrics("HelveticaNeue-Light").stem < metrics("HelveticaNeue").stem)
        #expect(try metrics("HelveticaNeue").stem < metrics("HelveticaNeue-Bold").stem)
        #expect(try metrics("HelveticaNeue-CondensedBold").width < metrics("HelveticaNeue-Bold").width)
    }

    @Test("Einordnung bekannter Schriften", arguments: [("Georgia", FontForm.serif), ("TimesNewRomanPSMT", .serif), ("Didot", .serif), ("Rockwell-Regular", .slab), ("AmericanTypewriter", .slab),
                                                         ("Helvetica", .sans), ("Futura-Medium", .sans), ("Menlo-Regular", .sans)])
    func known(_ name: String, _ expected: FontForm) throws { #expect(try form(name) == expected) }

    @Test("13.3 Symbolschriften bekommen keinen falschen Wert")
    func symbols() throws {
        let f = Classify.form(try font("ZapfDingbatsITC"), name: "Zapf Dingbats", os2: nil, features: [])
        #expect(f.metrics == nil && f.note != nil && f.traits.isEmpty)
    }

    @Test("13.4 Messen läuft einmal und setzt nach einem Abbruch fort")
    func resume() async throws {
        let s = try Sandbox(), m = try await s.manager()
        let all = try await m.store.unmeasured()
        #expect(!all.isEmpty)
        try await m.store.save([(all[0].id, FaceForm(form: .serif, features: ["smcp"], weight: 300))])
        #expect(try await m.measureForms() == all.count - 1)
        #expect(try await m.measureForms() == 0)
        let first = await m.catalog.faces.first { $0.id == all[0].id }
        #expect(first?.form?.form == .serif && first?.weight == 300)
        #expect(try await m.names("form:serif UND funktion:smcp").contains(all[0].family))
    }

    @Test("Regeln für Form, Merkmal, Funktion und Umfang")
    func rules() async throws {
        let s = try Sandbox(), m = try await s.manager()
        for r in ["form:serif", "merkmal:schmal", "funktion:smcp", "schnitte:2-7", "NICHT form:sans"] { await #expect(throws: Never.self) { _ = try await m.names(r) } }
        await #expect(throws: (any Error).self) { _ = try await m.names("form:gibtsnicht") }
        await #expect(throws: (any Error).self) { _ = try await m.names("merkmal:gibtsnicht") }
        #expect(try await m.names("schnitte:1-999") == m.names(""))
    }

    @Test("Foundry-Backfill füllt bestehende Einträge ohne Fehler")
    func foundryBackfill() async throws {
        let s = try Sandbox(), m = try await s.manager()
        try await m.store.db.write { try $0.execute(sql: "UPDATE face SET foundry=NULL") }
        let updated = try await m.fillFoundries()
        #expect(updated > 0)
        #expect(try await m.fillFoundries() == 0)
    }

    @Test("Schreibweisen derselben Foundry fallen zusammen")
    func foundryNames() {
        let same = [["Dinamo", "Dinamo Typefaces GmbH"], ["Pangram Pangram®", "The Pangram Pangram Foundry", "PangramPangram®Foundry"], ["Grilli Type", "Grilli Type AG"],
                    ["Charlotte Rohde", "Studio Charlotte Rohde"], ["Adobe Systems Incorporated", "Adobe"], ["FSI Fonts und Software GmbH", "FSI Fonts und Software"]]
        for group in same { #expect(Set(group.map(Foundry.key)).count == 1, "\(group)") }
        #expect(Set(same.map { Foundry.key($0[0]) }).count == same.count)
        // Besteht ein Name nur aus Beiwerk, bleibt er erhalten
        #expect(Foundry.key("The Type Foundry") != "" && Foundry.key("The Type Foundry") != Foundry.key("Studio Type"))
        let u = Foundry.unify(["A": "Dinamo", "B": "Dinamo Typefaces GmbH", "C": "Dinamo", "D": "Anna Muster, Grilli Type", "E": "Grilli Type AG", "F": "®"])
        #expect(u["A"] == "Dinamo" && u["B"] == "Dinamo" && u["D"] == "Grilli Type" && u["E"] == "Grilli Type" && u["F"] == nil)
    }

    @Test("Foundry aus dem Copyright nur, wenn sie eindeutig dasteht")
    func foundryCopyright() {
        #expect(Foundry.fromCopyright("Copyright (c) 2009 by The Type Founders, LLC. All rights reserved.") == "The Type Founders")
        #expect(Foundry.fromCopyright("© 1990 Adobe Systems Incorporated") == "Adobe")
        #expect(Foundry.fromCopyright("All rights reserved") == "")
        #expect(Foundry.fromCopyright("Copyright (c) 2010 by the people who made this lovely font for you") == "")
        #expect(Foundry.fromCopyright("") == "")
    }

    @Test("Regel foundry: sucht im einheitlichen Namen")
    func foundryRule() async throws {
        let s = try Sandbox(), m = try await s.manager()
        try await m.store.db.write { try $0.execute(sql: "UPDATE face SET foundry='Dinamo Typefaces GmbH'") }
        try await m.reload()
        #expect(try await m.names("foundry:dinamo") == m.names(""))
        #expect(try await m.names("foundry:grilli").isEmpty)
    }

    // MARK: F14 Stil-Sortierung

    @Test("F14 Klassen bekannter Systemschriften", arguments: [
        ("Didot", StyleClass.didone), ("BodoniSvtyTwoITCTT-Book", .didone), ("Baskerville", .barock), ("Rockwell-Regular", .egyptienne), ("Helvetica", .grotesk),
        ("Futura-Medium", .geometrisch), ("GillSans", .humanistisch), ("Menlo-Regular", .monospace), ("ZapfDingbatsITC", .symbol), ("SnellRoundhand", .schreibschrift),
    ])
    func styles(_ name: String, _ expected: StyleClass) throws {
        let f = try font(name), g = Classify.form(f, name: name, family: CTFontCopyFamilyName(f) as String, os2: nil, features: []).style
        #expect(g?.sure == expected, "\(g?.label ?? "nichts")")
    }

    @Test("14.2 Unter 60 Prozent heißt es unsicher")
    func unsure() {
        let low = StyleGuess(.grotesk, 0.599), high = StyleGuess(.grotesk, 0.6)
        #expect(low.sure == nil && low.label.hasPrefix("unsicher") && low.percent == 59)
        #expect(high.sure == .grotesk && high.label == "Grotesk (automatisch, 60 %)")
        #expect(StyleGuess(.didone, 1, manual: true).label.contains("von dir"))
    }

    @Test("14.3 Deine Festlegung übersteht eine neue Messung, gewinnt immer und lässt sich zurücknehmen")
    func manual() async throws {
        let s = try Sandbox(), m = try await s.manager()
        try await m.measureForms()
        let family = try #require(await m.catalog.byFamily.keys.sorted().first), before = await m.catalog.style(family)
        try await m.edit { try $0.setStyle([family], .fraktur) }
        #expect(await m.catalog.style(family)?.manual == true)
        #expect(try await m.names("stil:fraktur").contains(family))
        // Neues Verfahren: alles gilt wieder als ungemessen
        try await m.store.db.write { try $0.execute(sql: "UPDATE face_form SET version=0, class='didone', certainty=1") }
        #expect(try await m.measureForms() > 0)
        #expect(await m.catalog.style(family)?.sure == .fraktur)
        #expect(String(decoding: try await m.exportJSON(), as: UTF8.self).contains("\"fraktur\""))
        try await m.edit { _ = try $0.undo() }
        #expect(await m.catalog.style(family) == before)
        try await m.edit { try $0.setStyle([family], .fraktur) }
        try await m.edit { try $0.setStyle([family], nil) }
        #expect(await m.catalog.style(family) == before)
        await #expect(throws: (any Error).self) { _ = try await m.names("stil:gibtsnicht") }
        await #expect(throws: Never.self) { _ = try await m.names("stil:unsicher") }
    }
}
