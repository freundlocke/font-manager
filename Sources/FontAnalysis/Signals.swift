import CoreGraphics
import CoreText
import Foundation

/// Weitere Messwerte für die Stil-Sortierung (F14). Fehlt ein Zeichen oder ist es nicht messbar, bleibt der Wert leer.
public struct StyleSignals: Sendable, Hashable {
    /// Breite des „o“ durch seine Höhe. Um 1 heißt kreisförmig
    public var roundness: Double?
    /// Neigung der Achse des „o“ in Grad. 0 heißt senkrecht, positiv nach links geneigt wie bei der Breitfeder
    public var tilt: Double?
    /// „a“ mit einem Stockwerk
    public var singleStorey: Bool?
    /// Öffnung von „c“ und „e“ rechts, geteilt durch die x-Höhe
    public var aperture: Double?
    /// Breite von „E“ und „S“ durch die Breite des „O“. Klein bei klassischen Proportionen
    public var capRatio: Double?
    /// Anteil der Kleinbuchstaben, die links und rechts bis an den Nachbarn reichen
    public var joined: Double?
    /// Wie stark Füße und Köpfe gerader Buchstaben von ihrer Linie abweichen, geteilt durch die x-Höhe
    public var wobble: Double?
    /// Punkte im Umriss von „H“, „n“ und „o“ zusammen
    public var points: Int?
    /// Kleinbuchstaben sehen aus wie Versalien
    public var unicase: Bool?
    /// Neigung in Grad laut Datei
    public var slant: Double?

    public init() {}

    static func measure(_ font: CTFont) -> StyleSignals {
        let f = CTFontCreateCopyWithAttributes(font, 1000, nil, nil)
        func path(_ c: Character) -> (CGPath, CGFloat)? {
            var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: u.count)
            guard CTFontGetGlyphsForCharacters(f, &u, &g, u.count), g[0] != 0, let p = CTFontCreatePathForGlyph(f, g[0], nil), !p.boundingBoxOfPath.isEmpty else { return nil }
            var a = CGSize.zero
            CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &a, 1)
            return (p, a.width)
        }
        func box(_ c: Character) -> CGRect? { path(c)?.0.boundingBoxOfPath }
        var s = StyleSignals()
        s.slant = abs(CTFontGetSlantAngle(f))
        guard let x = box("x"), x.maxY > 50 else { return s }
        let xh = x.maxY

        if let o = path("o").flatMap({ Raster($0.0) }) {
            s.roundness = o.box.width / o.box.height
            s.tilt = o.tilt()
        }
        if let a = path("a").flatMap({ Raster($0.0) }) {
            let counts = (0...6).map { a.vertical(at: a.box.minX + a.box.width * (0.4 + CGFloat($0) / 40)).count }
            if let m = counts.max(), m >= 2 { s.singleStorey = m == 2 }
        }
        let gaps = "ce".compactMap { c -> Double? in
            guard let r = path(c).flatMap({ Raster($0.0) }) else { return nil }
            // Lücke zwischen dem unteren Ende und dem, was darüber folgt, kurz vor dem rechten Rand
            let spans = r.spans(column: r.box.maxX - r.box.width * 0.14)
            guard spans.count >= 2 else { return nil }
            return Double(spans[1].lowerBound - spans[0].upperBound) / xh
        }
        if !gaps.isEmpty { s.aperture = gaps.reduce(0, +) / Double(gaps.count) }
        if let E = box("E"), let S = box("S"), let O = box("O"), O.width > 0 { s.capRatio = (E.width + S.width) / 2 / O.width }

        let letters = "acdehimnu".compactMap { path($0) }
        if letters.count >= 7 { s.joined = Double(letters.filter { $0.0.boundingBoxOfPath.minX <= 12 && $0.0.boundingBoxOfPath.maxX >= $0.1 - 12 }.count) / Double(letters.count) }

        let feet = "hikmnrx".compactMap { box($0)?.minY }, heads = "uvwxyz".compactMap { box($0)?.maxY }
        if feet.count >= 5, heads.count >= 4 { s.wobble = Double(spread(feet) + spread(heads)) / 2 / xh }

        let shapes = "Hno".compactMap { path($0)?.0 }
        if shapes.count == 3 { s.points = shapes.reduce(0) { n, p in var c = 0; p.applyWithBlock { if $0.pointee.type != .closeSubpath { c += 1 } }; return n + c } }
        let pairs = [("a", "A"), ("e", "E"), ("g", "G"), ("r", "R")].compactMap { l, u -> Bool? in
            guard let l = path(Character(l))?.0, let u = path(Character(u))?.0 else { return nil }
            var a = 0, b = 0
            l.applyWithBlock { _ in a += 1 }; u.applyWithBlock { _ in b += 1 }
            return a == b && abs(l.boundingBoxOfPath.width / l.boundingBoxOfPath.height - u.boundingBoxOfPath.width / u.boundingBoxOfPath.height) < 0.03
        }
        if pairs.count == 4 { s.unicase = pairs.filter { $0 }.count >= 3 }
        return s
    }

    /// Standardabweichung
    private static func spread(_ v: [CGFloat]) -> CGFloat {
        let m = v.reduce(0, +) / CGFloat(v.count)
        return (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / CGFloat(v.count)).squareRoot()
    }
}

extension Raster {
    /// Neigung der dünnsten Achse gegenüber der Senkrechten, gemessen vom Mittelpunkt aus. Nil bei gleichmäßigem Strich
    func tilt() -> Double? {
        let c = CGPoint(x: box.midX, y: box.midY)
        func thickness(_ a: Double) -> Double? {
            var sum = 0.0
            for d in [a, a + 180] {
                var inside = 0, r = 0.0
                while r < Double(max(box.width, box.height)) { if hit(CGPoint(x: c.x + r * cos(d * .pi / 180), y: c.y + r * sin(d * .pi / 180))) { inside += 1 }; r += 2 }
                if inside == 0 { return nil }
                sum += Double(inside)
            }
            return sum
        }
        let v = stride(from: 45.0, through: 135, by: 3).compactMap { a in thickness(a).map { (a, $0) } }
        guard v.count > 25, let least = v.map(\.1).min(), let most = v.map(\.1).max(), most / least > 1.12 else { return nil }
        // Mitte aller fast gleich dünnen Stellen, sonst entscheidet das Raster
        let thin = v.filter { $0.1 <= least * 1.06 + 1 }.map(\.0)
        return thin.reduce(0, +) / Double(thin.count) - 90
    }
}
