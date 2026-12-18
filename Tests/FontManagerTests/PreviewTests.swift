import CoreGraphics
import FontActivation
import FontLibrary
import Foundation
import Testing
@testable import FontPreview

struct Reference: Decodable { var glyphs: Int, features: [String], axes: [String] }

func pixels(_ i: CGImage) -> Data { i.dataProvider!.data! as Data }

@Suite struct PreviewTests {
    let lib = fixtures.appending(path: "lib").path
    func font(_ p: String) throws -> FontHandle { try FontHandle(path: lib + "/" + p) }
    var reference: [String: Reference] {
        get throws { try JSONDecoder().decode([String: Reference].self, from: Data(contentsOf: fixtures.appending(path: "reference.json"))) }
    }

    @Test("6.1 und 7.1 Glyphenzahl, Funktionen und Achsen stimmen mit fontTools überein")
    func againstFontTools() throws {
        for (p, r) in try reference {
            let f = try font(p)
            #expect(f.glyphs().count == r.glyphs, "\(p)")
            #expect(f.features().map(\.tag) == r.features, "\(p)")
            #expect(f.axes().map(\.tag) == r.axes, "\(p)")
        }
    }

    @Test("6 Suche nach Zeichen, Unicode und Name; Glyphen ohne Unicode sind dabei")
    func search() throws {
        let g = try font("ZZFeature-Regular.ttf").glyphs()
        #expect(FontHandle.search("ß", in: g).map(\.unicodes) == [[0xDF]])
        #expect(FontHandle.search("U+20AC", in: g).first?.character == "€")
        #expect(FontHandle.search("00df", in: g).count == 1)
        let alt = FontHandle.search("a.sc", in: g)
        #expect(alt.count == 1 && alt[0].unicodes.isEmpty && alt[0].character == nil)
        #expect(FontHandle.search("", in: g).count == g.count)
    }

    @Test("6.4 Umriss als SVG")
    func svg() throws {
        let f = try font("ZZ Alpha/ZZAlpha-Regular.ttf")
        let s = try #require(f.svg(f.glyph(for: 65)!))
        #expect(s.contains(#"viewBox="0 0 400 700""#) && s.contains("M0 700"))
        #expect(f.svg(f.glyph(for: 32)!) == nil)
    }

    @Test("7 Namen, Instanzen, Achsengrenzen")
    func names() throws {
        let f = try font("ZZFeature-Regular.ttf").features()
        #expect(f.first { $0.tag == "ss01" }?.name == "Rundes a")
        #expect(f.first { $0.tag == "ss02" }?.name == "Stylistic Set 2")
        #expect(f.first { $0.tag == "onum" }?.name == "Mediävalziffern")
        let v = try font("ZZVar.ttf")
        #expect(v.instances().map(\.name) == ["Regular", "Black"] && v.instances().last?.axes == ["wght": 900])
        #expect(v.axes().first.map { [$0.min, $0.standard, $0.max] } == [400, 400, 900])
    }

    @Test("7.2 Jede Funktion verändert sichtbar die Vorschau", arguments: [("onum", "1111"), ("smcp", "aaaa"), ("liga", "fifi"), ("ss01", "aaaa")])
    func visible(_ tag: String, _ text: String) throws {
        let f = try font("ZZFeature-Regular.ttf")
        func image(_ on: Int) -> Data {
            var s = TextSettings(); s.features = [tag: on]
            return pixels(TextLayout(f, s).render(LayoutTemplate.all[0], customText: text)!)
        }
        #expect(image(0) != image(1))
    }

    @Test("7.3 Achse verändert die Vorschau")
    func axis() throws {
        let f = try font("ZZVar.ttf")
        func image(_ w: Double) -> Data { var s = TextSettings(); s.axes = ["wght": w]; return pixels(TextLayout(f, s).render(LayoutTemplate.all[0], customText: "HAUS")!) }
        #expect(image(400) != image(900))
        #expect(image(400) == image(400))
    }

    @Test("8.1 Fünf Vorlagen mit deutschen Sonderzeichen, alle lassen sich setzen")
    func templates() throws {
        #expect(LayoutTemplate.all.count >= 5)
        let f = try font("ZZ Alpha/ZZAlpha-Regular.ttf")
        for t in LayoutTemplate.all {
            let text = t.blocks.map(\.text).joined()
            for c in ["ä", "ö", "ü", "ß"] where t.id != "tabelle" { #expect(text.localizedCaseInsensitiveContains(c), "\(t.name): \(c)") }
            let i = try #require(TextLayout(f).render(t), "\(t.name)")
            #expect(pixels(i).contains { $0 < 128 }, "\(t.name) ist leer")
        }
        #expect(LayoutTemplate.all.contains { $0.blocks.contains { $0.text.contains("„") && $0.text.contains("“") } })
    }

    @Test("8.2 Fehlendes ß ist markiert, vorhandene Zeichen nicht")
    func missing() throws {
        let l = TextLayout(try font("ZZNoEszett-Regular.ttf")), t = "Große Straße, süß"
        #expect(l.missing(in: t).map { String(t[$0]) } == ["ß", "ß", "ß"])
        let a = l.attributed(.init(scale: 1, text: t))
        var marked = ""
        a.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: a.length)) { v, r, _ in if v != nil { marked += (t as NSString).substring(with: r) } }
        #expect(marked == "ßßß")
        #expect(TextLayout(try font("ZZ Alpha/ZZAlpha-Regular.ttf")).missing(in: t).isEmpty)
    }

    @Test("8.3 Schriftwechsel behält Text und Einstellungen")
    func swap() throws {
        var s = TextSettings(); s.size = 20; s.tracking = 50; s.alignment = .justified
        let a = TextLayout(try font("ZZ Alpha/ZZAlpha-Regular.ttf"), s).attributed(LayoutTemplate.all[0], customText: "Eigener Text")
        let b = TextLayout(try font("ZZ Beta/ZZBeta-Regular.ttf"), s).attributed(LayoutTemplate.all[0], customText: "Eigener Text")
        #expect(a.string == b.string)
        #expect(a.attribute(.kern, at: 0, effectiveRange: nil) as? Double == b.attribute(.kern, at: 0, effectiveRange: nil) as? Double)
    }

    @Test("8.4 Vorschau aktiviert nichts im System")
    func noActivation() throws {
        _ = TextLayout(try font("ZZFeature-Regular.ttf")).render(LayoutTemplate.all[1])
        #expect(CoreTextFontSystem().activePath(for: "ZZFeature-Regular") == nil)
    }

    @Test("Glyphen-Kategorien und Datei-Metadaten")
    func categoriesAndMetadata() throws {
        let f = try font("ZZFeature-Regular.ttf")
        let glyphs = f.glyphs()
        #expect(glyphs.contains { $0.character == "A" && $0.category == .uppercase })
        #expect(glyphs.contains { $0.character == "a" && $0.category == .lowercase })
        #expect(glyphs.contains { $0.character == "1" && $0.category == .digits })
        #expect(glyphs.contains { $0.name == "a.sc" && $0.category == .unencoded })
        let meta = f.metadata()
        #expect(meta.contains { $0.label == "PostScript-Name" && $0.value == "ZZFeature-Regular" })
        #expect(meta.contains { $0.label == "Schriftfamilie" && $0.value == "ZZ Feature" })
    }
}
