import CoreText
import FontAnalysis
import FontStore
import Foundation
import Testing
@testable import FontManagerCore

@Suite("F13 Formanalyse") struct FormTests {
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
}
