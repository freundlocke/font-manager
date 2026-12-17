import AppKit
import CoreText
import Foundation

/// F8: Einstellungen für Mengentext. Maße in Punkt.
public struct TextSettings: Codable, Sendable, Equatable {
    public enum Alignment: String, Codable, Sendable, CaseIterable { case left, center, right, justified }
    public var size = 12.0
    public var lineHeight = 1.4
    /// Laufweite in Tausendstel Geviert
    public var tracking = 0.0
    public var columnWidth = 360.0
    public var alignment = Alignment.left
    public var hyphenation = true
    public var features: [String: Int] = [:]
    public var axes: [String: Double] = [:]
    public init() {}
}

public struct LayoutTemplate: Sendable, Identifiable, Hashable {
    public struct Block: Sendable, Hashable {
        /// Größe im Verhältnis zur eingestellten Schriftgröße
        public var scale: Double
        public var text: String
        public var lineHeight: Double?
        public var usesTabs = false
    }
    public var id: String, name: String
    public var columns = 1
    public var blocks: [Block]

    static let body = """
    Über die Straße führt ein schmaler Weg zum Fluss. Dort saß an Frühlingstagen häufig ein älterer Schriftsetzer, der von Größen, Zurichtung und Grauwert erzählte. „Man sieht es nicht“, sagte er, „aber man spürt es beim Lesen.“ Wer ihm zuhörte, verstand: Eine gute Schrift trägt den Text, ohne sich vorzudrängen.
    Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich – 1.234.567,89 € für 50 % Übermaß? Außergewöhnliche Maßstäbe gelten für Überschriften, Fußnoten und Geschäftsbriefe gleichermaßen.
    """

    public static let all: [LayoutTemplate] = [
        .init(id: "lesetext", name: "Lesetext", blocks: [.init(scale: 1, text: body)]),
        .init(id: "headline", name: "Headline mit Text", blocks: [
            .init(scale: 3.2, text: "Größe entsteht aus Übung", lineHeight: 1.05),
            .init(scale: 1.4, text: "Ein Vorspann über Maß, Weißraum und „leise“ Schriften", lineHeight: 1.25),
            .init(scale: 1, text: body)]),
        .init(id: "spalten", name: "Mehrspaltig", columns: 3, blocks: [.init(scale: 1, text: body + "\n" + body)]),
        .init(id: "tabelle", name: "Tabelle mit Ziffern", blocks: [
            .init(scale: 1, text: "Posten\tMenge\tPreis\tSumme\nBroschüre, geheftet\t1.250\t2,40 €\t3.000,00 €\nPlakat „Frühling“\t480\t6,15 €\t2.952,00 €\nGrußkarte\t2.000\t0,89 €\t1.780,00 €\nGesamt\t3.730\t\t7.732,00 €", usesTabs: true)]),
        .init(id: "groessen", name: "Größenreihe", blocks: [6, 8, 10, 12, 16, 24, 36, 60].map {
            .init(scale: Double($0) / 12, text: "\($0)  Größte Überraschung: spätes, süßes Öl", lineHeight: 1.2) }),
    ]
}

public struct TextLayout {
    public let handle: FontHandle
    public let settings: TextSettings
    public init(_ handle: FontHandle, _ settings: TextSettings = .init()) { self.handle = handle; self.settings = settings }

    /// Zeichen, die in der Schrift fehlen. macOS würde sie sonst still durch eine andere Schrift ersetzen.
    public func missing(in text: String) -> [Range<String.Index>] {
        text.indices.compactMap { i in
            let units = Array(String(text[i]).utf16)
            if text[i].isWhitespace { return nil }
            var g = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(handle.font, units, &g, units.count) ? nil : i..<text.index(after: i)
        }
    }

    public func attributed(_ block: LayoutTemplate.Block, color: NSColor = .black) -> NSAttributedString {
        let size = settings.size * block.scale
        let font = handle.with(size: size, features: settings.features, axes: settings.axes).font as NSFont
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = size * (block.lineHeight ?? settings.lineHeight)
        p.maximumLineHeight = p.minimumLineHeight
        p.hyphenationFactor = settings.hyphenation ? 1 : 0
        p.alignment = switch settings.alignment { case .left: .left; case .center: .center; case .right: .right; case .justified: .justified }
        if block.usesTabs {
            p.alignment = .left
            p.tabStops = [0.6, 0.8, 1].map { NSTextTab(textAlignment: .right, location: settings.columnWidth * $0 - 1) }
        }
        let out = NSMutableAttributedString(string: block.text, attributes: [
            .font: font, .paragraphStyle: p, .foregroundColor: color, .kern: settings.tracking / 1000 * size, .languageIdentifier: "de",
        ])
        for r in missing(in: block.text) {
            out.addAttributes([.backgroundColor: NSColor.systemRed.withAlphaComponent(0.35)], range: NSRange(r, in: block.text))
        }
        return out
    }

    public func attributed(_ t: LayoutTemplate, customText: String? = nil, color: NSColor = .black) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, b) in t.blocks.enumerated() {
            var b = b
            if let customText, !customText.isEmpty, !b.usesTabs, b.scale <= 1 || t.blocks.count == 1 { b.text = customText }
            if i > 0 { out.append(NSAttributedString(string: "\n")) }
            out.append(attributed(b, color: color))
        }
        return out
    }

    /// Setzt eine Vorlage und zeichnet sie als Bild. Nur für Vorschau und Tests, nichts wird im System aktiviert.
    public func render(_ t: LayoutTemplate, customText: String? = nil, scale: CGFloat = 2) -> CGImage? {
        let text = attributed(t, customText: customText)
        let gap = settings.size * 2
        let total = settings.columnWidth * Double(t.columns) + gap * Double(t.columns - 1)
        let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // Erst einspaltig messen, dann gleichmäßig auf die Spalten verteilen
        func containers(_ height: Double) -> Bool {
            while !layout.textContainers.isEmpty { layout.removeTextContainer(at: 0) }
            for _ in 0..<t.columns {
                let c = NSTextContainer(size: NSSize(width: settings.columnWidth, height: height))
                c.lineFragmentPadding = 0
                layout.addTextContainer(c)
            }
            layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: storage.length))
            return NSMaxRange(layout.glyphRange(for: layout.textContainers.last!)) >= layout.numberOfGlyphs
        }
        var height = 1e6
        _ = containers(height)
        height = layout.usedRect(for: layout.textContainers[0]).height
        if t.columns > 1 {
            height /= Double(t.columns)
            while !containers(height) { height += settings.size * settings.lineHeight }
        }
        let w = Int((total * scale).rounded(.up)), h = Int((height * scale).rounded(.up)) + 1
        guard w > 0, h > 0, w < 20000, h < 20000,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        defer { NSGraphicsContext.current = old }
        for (i, container) in layout.textContainers.enumerated() {
            let r = layout.glyphRange(for: container), o = NSPoint(x: Double(i) * (settings.columnWidth + gap), y: 0)
            layout.drawBackground(forGlyphRange: r, at: o)
            layout.drawGlyphs(forGlyphRange: r, at: o)
        }
        return c.makeImage()
    }
}
