import CoreGraphics
import CoreText
import Foundation

/// Formmerkmale eines Schnitts, gemessen an den Umrissen (F13). Alle Werte sind Verhältnisse und damit unabhängig von der Größe.
public struct FaceMetrics: Codable, Sendable, Hashable {
    /// x-Höhe geteilt durch Versalhöhe, gemessen an „x“ und „H“
    public var xHeight: Double
    /// Stammbreite von „I“ und „l“ geteilt durch die Versalhöhe
    public var stem: Double
    /// Dickster zu dünnstem Strich am „o“
    public var contrast: Double
    /// Mittlere Breite der Kleinbuchstaben a–z geteilt durch die x-Höhe
    public var width: Double
    /// Fuß des „H“ geteilt durch den Stamm darüber. Um 1 heißt: keine Serifen
    public var serif: Double
    /// Dicke der Serife geteilt durch die Stammbreite. 0 ohne Serifen
    public var slab: Double

    public init(xHeight: Double, stem: Double, contrast: Double, width: Double, serif: Double = 1, slab: Double = 0) {
        self.xHeight = xHeight; self.stem = stem; self.contrast = contrast; self.width = width; self.serif = serif; self.slab = slab
    }
}

public enum Measurement: Sendable, Equatable {
    case ok(FaceMetrics)
    /// Nicht messbar, mit Grund. Wird angezeigt statt eines falschen Werts (13.3).
    case unmeasurable(String)
}

public enum Measure {
    /// Pixel je Einheit beim Rastern (Schriftgröße 1000 → 1 px je 2 Einheiten)
    static let scale: CGFloat = 0.5

    public static func measure(_ font: CTFont) -> Measurement {
        let f = CTFontCreateCopyWithAttributes(font, 1000, nil, nil)
        func glyph(_ c: Character) -> CGGlyph? {
            var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: u.count)
            guard CTFontGetGlyphsForCharacters(f, &u, &g, u.count), g[0] != 0 else { return nil }
            return g[0]
        }
        func shape(_ c: Character) -> Raster? {
            guard let g = glyph(c), let p = CTFontCreatePathForGlyph(f, g, nil), !p.boundingBoxOfPath.isEmpty else { return nil }
            return Raster(p)
        }
        guard let H = shape("H") else { return .unmeasurable("kein H") }
        guard let x = shape("x") else { return .unmeasurable("kein x") }
        guard let o = shape("o") else { return .unmeasurable("kein o") }
        let cap = H.box.maxY, xh = x.box.maxY
        guard cap > 100, xh > 0.2 * cap, xh < 1.1 * cap else { return .unmeasurable("x-Höhe oder Versalhöhe unplausibel") }

        // Stamm: waagerechter Schnitt durch die Mitte, breitester Abschnitt
        var stems: [Double] = []
        for (c, h) in [("I", cap), ("l", nil as CGFloat?)] as [(Character, CGFloat?)] {
            guard let r = shape(c) else { continue }
            let runs = r.horizontal(at: (h ?? r.box.maxY) / 2)
            if runs.count == 1 { stems.append(runs[0]) }
        }
        guard !stems.isEmpty else { return .unmeasurable("kein einfacher Stamm bei I oder l") }

        // Kontrast am o: dickste senkrechte Flanke gegen dünnste waagerechte Stelle, jeweils im mittleren Drittel.
        // Bei fetten und engen Schriften trifft nicht jeder Schnitt die Öffnung, fünf Treffer genügen
        let b = o.box
        var thick: [Double] = [], thin: [Double] = []
        for i in 0...20 {
            let sides = o.horizontal(at: b.minY + b.height * (1.0 / 3 + CGFloat(i) / 60)), caps = o.vertical(at: b.minX + b.width * (1.0 / 3 + CGFloat(i) / 60))
            if sides.count == 2 { thick.append(sides.max()!) }
            if caps.count == 2 { thin.append(caps.min()!) }
        }
        guard thick.count >= 5, thin.count >= 5, let most = thick.max(), let least = thin.min() else { return .unmeasurable("o ist kein geschlossener Ring") }
        let contrast = most / least
        guard contrast < 30 else { return .unmeasurable("Kontrast unplausibel") }

        var advances: [Double] = []
        for c in "abcdefghijklmnopqrstuvwxyz" {
            guard var g = glyph(c) else { continue }
            var a = CGSize.zero
            CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &a, 1)
            advances.append(a.width)
        }
        guard advances.count >= 20 else { return .unmeasurable("zu wenige Kleinbuchstaben") }

        let (serif, slab) = foot(H, cap)
        return .ok(FaceMetrics(xHeight: xh / cap, stem: stems.reduce(0, +) / Double(stems.count) / cap, contrast: contrast,
                               width: advances.reduce(0, +) / Double(advances.count) / xh, serif: serif, slab: slab))
    }

    /// Nur die Serifen, für Schriften, an denen sich sonst nicht alles messen lässt
    static func foot(_ font: CTFont) -> (serif: Double, slab: Double)? {
        let f = CTFontCreateCopyWithAttributes(font, 1000, nil, nil)
        var c = UniChar(72), g = CGGlyph(0)
        guard CTFontGetGlyphsForCharacters(f, &c, &g, 1), g != 0, let p = CTFontCreatePathForGlyph(f, g, nil), let H = Raster(p), H.box.maxY > 100,
              H.spans(row: H.box.maxY * 0.25).count == 2 else { return nil }
        return foot(H, H.box.maxY)
    }

    /// Vergleicht den linken Fuß des „H“ mit dem Stamm darüber
    private static func foot(_ H: Raster, _ cap: CGFloat) -> (Double, Double) {
        guard let stem = H.spans(row: cap * 0.25).first else { return (1, 0) }
        // Haarfeine Serifen sind nur wenige Einheiten hoch, deshalb dicht über der Grundlinie suchen
        let base = [4, 8, 14, 20].compactMap { H.spans(row: $0).first { $0.upperBound > stem.lowerBound && $0.lowerBound < stem.upperBound } }.max { $0.length < $1.length }
        guard let base else { return (1, 0) }
        let ratio = base.length / stem.length
        guard ratio > 1.2, base.lowerBound < stem.lowerBound else { return (ratio, 0) }
        let x = (base.lowerBound + stem.lowerBound) / 2
        return (ratio, (H.vertical(at: x, from: -10, to: cap * 0.4).first ?? 0) / stem.length)
    }
}

/// Glyphe als Schwarzweiß-Bitmap, um Strichstärken entlang einer Linie zu zählen.
struct Raster {
    let box: CGRect
    let w: Int, h: Int
    let pixels: [UInt8]
    let origin: CGPoint

    init?(_ path: CGPath) {
        box = path.boundingBoxOfPath
        origin = CGPoint(x: floor(box.minX) - 2, y: floor(box.minY) - 2)
        w = Int(ceil((box.width + 4) * Measure.scale)) + 1
        h = Int(ceil((box.height + 4) * Measure.scale)) + 1
        guard w > 2, h > 2, w < 4000, h < 4000 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h)
        let (w, h, origin) = (w, h, origin)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.scaleBy(x: Measure.scale, y: Measure.scale)
            ctx.translateBy(x: -origin.x, y: -origin.y)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.addPath(path)
            ctx.fillPath()
            return true
        }
        guard ok else { return nil }
        pixels = px
    }

    /// Bitmap-Zeilen laufen von oben nach unten
    private func filled(_ x: Int, _ y: Int) -> Bool { pixels[(h - 1 - y) * w + x] > 127 }

    /// Gefüllte Abschnitte auf einer Waagerechten, in Einheiten der Schrift
    func spans(row y: CGFloat) -> [Range<CGFloat>] {
        let row = Int(((y - origin.y) * Measure.scale).rounded())
        guard row >= 0, row < h else { return [] }
        return spans((0..<w).map { filled($0, row) }, origin.x)
    }
    func horizontal(at y: CGFloat) -> [Double] { spans(row: y).map(\.length) }

    func spans(column x: CGFloat) -> [Range<CGFloat>] {
        let col = Int(((x - origin.x) * Measure.scale).rounded())
        guard col >= 0, col < w else { return [] }
        return spans((0..<h).map { filled(col, $0) }, origin.y)
    }
    func vertical(at x: CGFloat, from: CGFloat = -.infinity, to: CGFloat = .infinity) -> [Double] {
        spans(column: x).filter { $0.lowerBound >= from && $0.lowerBound <= to }.map(\.length)
    }
    func hit(_ p: CGPoint) -> Bool {
        let x = Int(((p.x - origin.x) * Measure.scale).rounded()), y = Int(((p.y - origin.y) * Measure.scale).rounded())
        return x >= 0 && x < w && y >= 0 && y < h && filled(x, y)
    }

    private func spans(_ line: [Bool], _ start: CGFloat) -> [Range<CGFloat>] {
        var out: [Range<CGFloat>] = [], first: Int?
        for (i, v) in (line + [false]).enumerated() {
            if v { first = first ?? i } else if let f = first { out.append(start + CGFloat(f) / Measure.scale..<start + CGFloat(i) / Measure.scale); first = nil }
        }
        return out
    }
}

extension Range where Bound == CGFloat { var length: Double { Double(upperBound - lowerBound) } }
