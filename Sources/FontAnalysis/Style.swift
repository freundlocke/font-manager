import CoreText
import Foundation

/// Stil einer Schrift nach den Klassen, die in Gestaltung und Schriftgeschichte üblich sind (F14)
public enum StyleClass: String, Codable, Sendable, CaseIterable {
    case renaissance, barock, didone, egyptienne, grotesk, geometrisch, humanistisch, monospace, schreibschrift, handschrift, fraktur, display, symbol
    public var label: String {
        switch self {
        case .renaissance: "Renaissance-Antiqua"; case .barock: "Barock-Antiqua"; case .didone: "Didone"; case .egyptienne: "Egyptienne"
        case .grotesk: "Grotesk"; case .geometrisch: "Geometrische Sans"; case .humanistisch: "Humanistische Sans"; case .monospace: "Monospace"
        case .schreibschrift: "Schreibschrift"; case .handschrift: "Handschrift"; case .fraktur: "Fraktur"; case .display: "Display"; case .symbol: "Symbol"
        }
    }
}

/// Vorschlag mit Sicherheit zwischen 0 und 1, oder deine Festlegung
public struct StyleGuess: Codable, Sendable, Hashable {
    /// Darunter zeigt die App „unsicher“ statt einer Klasse (14.2)
    public static let threshold = 0.6
    public var style: StyleClass, certainty: Double, manual: Bool
    public init(_ style: StyleClass, _ certainty: Double, manual: Bool = false) { self.style = style; self.certainty = certainty; self.manual = manual }

    /// Die Klasse, sofern sie sicher genug ist
    public var sure: StyleClass? { manual || certainty >= Self.threshold ? style : nil }
    /// Zum Anzeigen, automatische Vorschläge immer mit ihrer Sicherheit
    public var label: String {
        manual ? "\(style.label) (von dir festgelegt)" : sure == nil ? "unsicher, am ehesten \(style.label) (\(percent) %)" : "\(style.label) (automatisch, \(percent) %)"
    }
    public var percent: Int { Int((certainty * 100).rounded(.down)) }
}

extension Classify {
    /// Drei Stufen: eindeutige Merkmale (feste Breite, Symbole), dann der Vergleich der Messwerte mit typischen Werten jeder Klasse,
    /// dazu Hinweise aus Name und Datei. Nil, wenn die Schrift keine lateinischen Buchstaben zum Messen hat und auch sonst nichts verrät.
    static func style(_ font: CTFont, family name: String, os2: [UInt8]?, metrics m: FaceMetrics?) -> StyleGuess? {
        let words = " " + name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
        func says(_ list: [String]) -> Bool { list.contains { words.contains(" \($0) ") } }
        let panose = os2.flatMap { $0.count >= 42 ? Array($0[32..<42]) : nil } ?? [], file = os2.flatMap { $0.count > 31 ? (Int($0[30]), Int($0[31])) : nil } ?? (0, 0)

        if panose.first == 5 || file.0 == 12 || says(Hints.symbol) { return StyleGuess(.symbol, 0.95) }
        let widths = "imWa1".compactMap { advance(font, $0) }
        if widths.count == 5, let a = widths.min(), let b = widths.max(), a > 0, b - a < b * 0.01 { return StyleGuess(.monospace, 0.97) }

        var bonus: [StyleClass: Double] = [:]
        for (s, list) in Hints.names where says(list) { bonus[s, default: 0] += 3.5 }
        for (s, list) in Hints.words where says(list) { bonus[s, default: 0] += 2 }
        switch (file.0, file.1) {
        case (1, _): bonus[.renaissance, default: 0] += 0.7; bonus[.barock, default: 0] += 0.7
        case (2, _): bonus[.barock, default: 0] += 1
        case (3, _): bonus[.didone, default: 0] += 1.5
        case (4, _), (5, _): bonus[.egyptienne, default: 0] += 1.5
        case (9, _): bonus[.display, default: 0] += 1
        case (10, _): bonus[.schreibschrift, default: 0] += 1.5; bonus[.handschrift, default: 0] += 1.5
        default: break
        }
        if panose.first == 3 { bonus[.schreibschrift, default: 0] += 1.5; bonus[.handschrift, default: 0] += 1.5 }
        if panose.first == 4 { bonus[.display, default: 0] += 1.5 }

        let s = StyleSignals.measure(font), v = Typical.values(m, s), known = v.filter { $0 != nil }.count
        guard known >= 4 || !bonus.isEmpty else { return nil }
        var score: [StyleClass: Double] = [:]
        for (c, t) in Typical.table { score[c] = t.score(v, s.singleStorey) * 0.5 + (bonus[c] ?? 0) }
        guard let best = score.max(by: { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }) else { return nil }
        let share = 1 / score.values.reduce(0) { $0 + exp($1 - best.value) }
        // Wenige Messwerte tragen kein sicheres Urteil
        return StyleGuess(best.key, share * min(1, 0.4 + Double(known) / 13 + (bonus[best.key] ?? 0) / 6))
    }

    private static func advance(_ f: CTFont, _ c: Character) -> CGFloat? {
        var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: u.count), a = CGSize.zero
        guard CTFontGetGlyphsForCharacters(f, &u, &g, u.count), g[0] != 0 else { return nil }
        CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &a, 1)
        return a.width
    }
}

/// Hinweise im Familiennamen. Bekannte Schriften zählen stärker als allgemeine Wörter
private enum Hints {
    static let symbol = ["icons", "icon", "symbols", "symbol", "dingbats", "wingdings", "webdings", "ornaments", "emoji", "pictograms", "barcode", "arrows", "glyphicons", "fontawesome"]
    static let names: [StyleClass: [String]] = [
        .renaissance: ["garamond", "jenson", "bembo", "sabon", "palatino", "minion", "goudy", "centaur", "granjon", "galliard", "arno", "plantin", "stempel garamond", "aldus", "dante"],
        .barock: ["baskerville", "caslon", "times", "fournier", "janson", "ehrhardt", "kis", "bell", "bulmer", "tiempos", "mercury", "georgia"],
        .didone: ["bodoni", "didot", "walbaum", "ambroise", "century schoolbook", "scotch", "madison"],
        .egyptienne: ["rockwell", "clarendon", "memphis", "serifa", "glypha", "sentinel", "archer", "lubalin graph", "courier", "beton"],
        .grotesk: ["helvetica", "akzidenz", "univers", "franklin gothic", "trade gothic", "news gothic", "bureau grot", "folio", "unica", "neuzeit", "din", "arial"],
        .geometrisch: ["futura", "avant garde", "avenir", "gotham", "erbar", "kabel", "century gothic", "bauhaus", "proxima nova", "neutraface", "eurostile"],
        .humanistisch: ["gill sans", "frutiger", "myriad", "optima", "syntax", "meta", "thesis", "thesans", "scala sans", "verdana", "tahoma", "segoe ui", "lucida grande", "freight sans", "calibri"],
    ]
    static let words: [StyleClass: [String]] = [
        .renaissance: ["old style", "oldstyle", "garalde", "venetian"], .barock: ["transitional"], .didone: ["didone", "modern no"], .egyptienne: ["slab", "egyptian", "egyptienne"],
        .grotesk: ["grotesk", "grotesque", "grotesco", "neogrotesk"], .geometrisch: ["geometric", "geo"], .humanistisch: ["humanist", "humanistic"],
        .schreibschrift: ["script", "calligraphy", "calligraphic", "copperplate"], .handschrift: ["hand", "handwriting", "handwritten", "handschrift", "marker", "brush", "pencil"],
        .fraktur: ["fraktur", "blackletter", "textura", "schwabacher", "gotisch", "rotunda", "old english"],
    ]
}

/// Typische Messwerte einer Klasse: Mitte und Streuung. Bestimmt an 230 Google-Schriften, die von Hand zugeordnet wurden;
/// an jeweils nicht mitgezählten Schriften geprüft trifft allein die Messung in 77 von 100 Fällen (24.12.2026).
struct Typical {
    /// Wahrscheinlichkeit für ein „a“ mit einem Stockwerk
    let oneStorey: Double
    let v: [(middle: Double, spread: Double)?]
    init(oneStorey: Double, _ v: [(Double, Double)?]) { self.oneStorey = oneStorey; self.v = v.map { $0.map { ($0.0, $0.1) } } }

    /// Reihenfolge wie in der Tabelle. Verhältnisse logarithmisch, damit doppelt und halb gleich weit weg sind
    static func values(_ m: FaceMetrics?, _ s: StyleSignals) -> [Double?] {
        func l(_ x: Double?) -> Double? { x.map { log(max($0, 0.02)) } }
        return [m?.xHeight, l(m?.stem), l(m?.contrast), l(m?.width), l(m?.serif), m?.slab, l(s.roundness), s.tilt.map { min(max($0, -25), 25) },
                s.aperture, s.capRatio, s.joined, s.wobble.map { log(max($0 + 0.004, 0.02)) }, l(s.points.map(Double.init))]
    }

    /// Student-Verteilung statt Glockenkurve: Ein einzelner Ausreißer entscheidet dann nicht allein
    func score(_ x: [Double?], _ single: Bool?) -> Double {
        var sum = 0.0
        for (a, t) in zip(x, v) {
            guard let a, let t else { continue }
            let z = (a - t.middle) / t.spread
            sum -= log(t.spread) + 2.5 * log(1 + z * z / 4)
        }
        if let single { sum += log(single ? oneStorey : 1 - oneStorey) }
        return sum
    }

    // x-Höhe, Strich, Kontrast, Breite, Serife, Serifendicke, Rundung, Achse, Öffnung, Versalien, verbunden, Unruhe, Punkte
    static let table: [StyleClass: Typical] = [
        .renaissance: Typical(oneStorey: 0.05, [(0.65, 0.06), (-2.11, 0.12), (0.86, 0.29), (0.09, 0.06), (1.08, 0.12), (0.40, 0.11), (-0.05, 0.05), (11.25, 5.93), (0.49, 0.07), (0.71, 0.05), (0.00, 0.12), (-3.91, 0.35), (4.93, 0.25)]),
        .barock: Typical(oneStorey: 0.05, [(0.70, 0.03), (-2.04, 0.12), (0.91, 0.18), (0.04, 0.07), (1.04, 0.10), (0.40, 0.08), (-0.06, 0.07), (0.00, 4.00), (0.47, 0.05), (0.75, 0.04), (0.00, 0.12), (-3.91, 0.35), (4.69, 0.20)]),
        .didone: Typical(oneStorey: 0.05, [(0.69, 0.05), (-1.89, 0.34), (1.69, 0.48), (0.07, 0.08), (0.89, 0.28), (0.21, 0.10), (-0.03, 0.09), (0.00, 4.00), (0.44, 0.05), (0.80, 0.05), (0.00, 0.12), (-3.91, 0.35), (4.49, 0.20)]),
        .egyptienne: Typical(oneStorey: 0.14, [(0.71, 0.05), (-2.04, 0.34), (0.27, 0.10), (0.09, 0.10), (1.01, 0.30), (0.82, 0.20), (-0.05, 0.09), (0.00, 4.00), (0.32, 0.11), (0.81, 0.07), (0.00, 0.12), (-3.91, 0.35), (4.49, 0.22)]),
        .grotesk: Typical(oneStorey: 0.14, [(0.74, 0.05), (-2.05, 0.15), (0.23, 0.10), (-0.03, 0.15), (0.00, 0.10), (0.00, 0.07), (-0.12, 0.16), (0.00, 4.00), (0.27, 0.05), (0.81, 0.07), (0.00, 0.12), (-3.91, 0.35), (4.05, 0.13)]),
        .geometrisch: Typical(oneStorey: 0.42, [(0.72, 0.04), (-2.15, 0.15), (0.17, 0.10), (0.03, 0.06), (0.00, 0.10), (0.00, 0.07), (-0.02, 0.05), (0.75, 4.00), (0.35, 0.08), (0.68, 0.04), (0.00, 0.12), (-3.91, 0.35), (4.04, 0.12)]),
        .humanistisch: Typical(oneStorey: 0.07, [(0.72, 0.03), (-2.08, 0.12), (0.26, 0.10), (-0.02, 0.06), (0.00, 0.10), (0.00, 0.07), (-0.11, 0.05), (1.50, 4.07), (0.49, 0.05), (0.68, 0.05), (0.00, 0.12), (-3.91, 0.35), (4.06, 0.19)]),
        .schreibschrift: Typical(oneStorey: 0.45, [(0.57, 0.12), (-2.33, 0.62), (1.11, 0.45), (-0.03, 0.13), (0.00, 0.41), (0.00, 0.20), (0.06, 0.19), (3.30, 26.31), (0.37, 0.09), (1.00, 0.16), (0.89, 0.28), (-3.30, 0.57), (5.06, 0.38)]),
        .handschrift: Typical(oneStorey: 0.76, [(0.71, 0.09), (-2.29, 0.30), (0.40, 0.21), (-0.10, 0.19), (-0.13, 0.44), (0.00, 0.07), (-0.19, 0.36), (-1.50, 16.67), (0.42, 0.15), (0.94, 0.16), (0.00, 0.12), (-3.06, 0.78), (5.02, 0.42)]),
        .fraktur: Typical(oneStorey: 0.58, [(0.71, 0.05), (-1.84, 0.20), (0.67, 0.34), (-0.07, 0.17), (0.00, 0.63), (0.00, 0.10), (-0.18, 0.16), (18.00, 10.84), (0.36, 0.11), (0.90, 0.06), (0.00, 0.12), (-2.79, 0.57), (4.86, 0.27)]),
        .display: Typical(oneStorey: 0.33, [(0.81, 0.14), (-1.38, 0.47), (0.60, 0.59), (0.02, 0.24), (0.00, 0.30), (0.00, 0.07), (0.00, 0.21), (0.00, 5.82), (0.26, 0.14), (0.87, 0.11), (0.00, 0.12), (-3.91, 0.35), (4.88, 0.90)]),
    ]
}
