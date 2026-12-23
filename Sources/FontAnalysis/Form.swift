import CoreText
import Foundation

/// Grobe Einordnung eines Schnitts nach seiner Form
public enum FontForm: String, Codable, Sendable, CaseIterable {
    case serif, slab, sans, script, unclear
    public var label: String {
        switch self { case .serif: "Serif"; case .slab: "Slab Serif"; case .sans: "Sans Serif"; case .script: "Schreibschrift"; case .unclear: "Nicht eingeordnet" }
    }
}

/// Auffällige Merkmale, abgeleitet aus den Messwerten
public enum FontTrait: String, Codable, Sendable, CaseIterable {
    case highContrast = "kontrastreich", lowContrast = "gleichmäßig", narrow = "schmal", wide = "breit", tallX = "große-x-höhe", smallX = "kleine-x-höhe"
    public var label: String {
        switch self {
        case .highContrast: "Hoher Kontrast"; case .lowContrast: "Gleichmäßiger Strich"
        case .narrow: "Schmal"; case .wide: "Breit"; case .tallX: "Große x-Höhe"; case .smallX: "Kleine x-Höhe"
        }
    }
}

/// Alles, was die Analyse über einen Schnitt weiß
public struct FaceForm: Codable, Sendable, Hashable {
    public var form: FontForm
    public var metrics: FaceMetrics?
    /// Warum nicht gemessen werden konnte
    public var note: String?
    /// OpenType-Funktionen, für die Suche
    public var features: [String]
    /// Strichstärke von 1 bis 1000. Bei variablen Schriften aus der Achse, denn die Datei nennt für alle Instanzen nur einen Wert
    public var weight: Int?
    /// Stilklasse als automatischer Vorschlag (F14)
    public var style: StyleGuess?

    public init(form: FontForm, metrics: FaceMetrics? = nil, note: String? = nil, features: [String] = [], weight: Int? = nil, style: StyleGuess? = nil) {
        self.style = style
        self.form = form; self.metrics = metrics; self.note = note; self.features = features; self.weight = weight
    }

    public var traits: [FontTrait] {
        guard let m = metrics else { return [] }
        var t: [FontTrait] = []
        if m.contrast >= 3 { t.append(.highContrast) } else if m.contrast <= 1.2 { t.append(.lowContrast) }
        if m.width <= 0.85 { t.append(.narrow) } else if m.width >= 1.2 { t.append(.wide) }
        if m.xHeight >= 0.75 { t.append(.tallX) } else if m.xHeight <= 0.66 { t.append(.smallX) }
        return t
    }
}

public enum Classify {
    /// Fassung des Verfahrens. Steigt sie, misst die App neu.
    public static let version = 2

    /// Wert der Gewichtsachse dieser Instanz
    static func axisWeight(_ font: CTFont) -> Int? {
        let wght = 0x77676874
        guard let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]],
              let axis = axes.first(where: { ($0[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.intValue == wght }) else { return nil }
        let set = (CTFontCopyVariation(font) as? [NSNumber: NSNumber])?[NSNumber(value: wght)] ?? axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber
        return set.map(\.intValue).flatMap { (1...1000).contains($0) ? $0 : nil }
    }

    /// Angaben in der Datei gehen vor, wenn sie eine Schreibschrift nennen; sonst entscheidet die gemessene Form.
    /// - Parameter os2: Tabelle OS/2, darin Familienklasse (Byte 30) und PANOSE (ab Byte 32)
    public static func form(_ font: CTFont, name: String, family title: String? = nil, os2: [UInt8]?, features: [String]) -> FaceForm {
        let panose = os2.flatMap { $0.count >= 42 ? Array($0[32..<42]) : nil } ?? []
        let family = os2.flatMap { $0.count > 30 ? $0[30] : nil } ?? 0
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        let script = panose.first == 3 || family == 10 || !words.isDisjoint(with: ["script", "brush", "handwriting", "handwritten", "calligraphy"])
        let weight = axisWeight(font)
        switch Measure.measure(font) {
        case .unmeasurable(let why):
            let foot = Measure.foot(font)
            return FaceForm(form: script ? .script : foot.map { $0.serif < 1.35 ? .sans : $0.slab >= 0.6 ? .slab : .serif } ?? .unclear, note: why, features: features, weight: weight, style: style(font, family: title ?? name, os2: os2, metrics: nil))
        case .ok(let m):
            let form: FontForm = script ? .script : m.serif < 1.35 ? .sans : m.slab >= 0.5 && m.contrast < 2 ? .slab : .serif
            return FaceForm(form: form, metrics: m, features: features, weight: weight, style: style(font, family: title ?? name, os2: os2, metrics: m))
        }
    }
}
