import CoreText
import FontLibrary
import Foundation

/// Eine Schrift direkt aus ihrer Datei, ohne sie im System zu aktivieren.
public struct FontHandle: @unchecked Sendable {
    public let font: CTFont
    public let path: String
    public var tables: SFNT { SFNT(font) }

    public init(path: String, index: Int = 0, size: CGFloat = 48) throws {
        guard let d = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor],
              d.indices.contains(index) else { throw FaceReader.Unreadable(reason: "Core Text kann die Datei nicht lesen") }
        font = CTFontCreateWithFontDescriptor(d[index], size, nil)
        self.path = path
    }

    private init(font: CTFont, path: String) { self.font = font; self.path = path }

    /// Dieselbe Schrift mit anderer Größe, OpenType-Funktionen und Achsenwerten.
    public func with(size: CGFloat? = nil, features: [String: Int] = [:], axes: [String: Double] = [:]) -> FontHandle {
        var attributes: [CFString: Any] = [:]
        if !features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute] = features.sorted { $0.key < $1.key }.map {
                [kCTFontOpenTypeFeatureTag: $0.key, kCTFontOpenTypeFeatureValue: $0.value] as CFDictionary
            }
        }
        if !axes.isEmpty {
            attributes[kCTFontVariationAttribute] = Dictionary(uniqueKeysWithValues: axes.map { (NSNumber(value: Self.code($0.key)), NSNumber(value: $0.value)) })
        }
        let d = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return FontHandle(font: CTFontCreateCopyWithAttributes(font, size ?? CTFontGetSize(font), nil, d), path: path)
    }

    static func code(_ tag: String) -> UInt32 { tag.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static func tag(_ code: UInt32) -> String { String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self) }
}

// MARK: F6 Glyphen

public enum GlyphCategory: String, CaseIterable, Sendable, Hashable {
    case all = "Alle"
    case uppercase = "Großbuchstaben"
    case lowercase = "Kleinbuchstaben"
    case digits = "Ziffern"
    case punctuation = "Zeichensetzung"
    case symbols = "Symbole"
    case unencoded = "Ohne Unicode"
}

public struct Glyph: Sendable, Hashable, Identifiable {
    public var id: UInt16
    public var name: String
    /// Leer bei Alternativen und Ligaturen. Solche Glyphen lassen sich nur als Umriss kopieren.
    public var unicodes: [UInt32]
    public var character: String? { unicodes.first.flatMap(Unicode.Scalar.init).map { String($0) } }
    public var unicodeText: String? { unicodes.first.map { String(format: "U+%04X", $0) } }

    /// Art des Zeichens für den Filter in der Glyphenübersicht.
    public var category: GlyphCategory {
        guard let first = unicodes.first, let scalar = Unicode.Scalar(first) else { return .unencoded }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .titlecaseLetter: return .uppercase
        case .lowercaseLetter, .modifierLetter, .otherLetter: return .lowercase
        case .decimalNumber, .letterNumber, .otherNumber: return .digits
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return .punctuation
        default: return .symbols
        }
    }
}

extension FontHandle {
    public func glyphs() -> [Glyph] {
        let count = CTFontGetGlyphCount(font)
        var map: [UInt16: [UInt32]] = [:]
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        let bitmap = set.bitmapRepresentation
        // Aufbau: 8192 Byte für Ebene 0, danach je weitere Ebene 1 Byte Nummer und 8192 Byte
        func plane(_ p: UInt32, _ start: Int) {
            var scalars: [UInt32] = []
            for i in 0..<8192 where start + i < bitmap.count && bitmap[start + i] != 0 {
                for bit in 0..<8 where bitmap[start + i] & (1 << bit) != 0 { scalars.append(p << 16 | UInt32(i * 8 + bit)) }
            }
            // Alle Zeichen einer Ebene in einem Aufruf: bei CJK-Schriften sonst mehrere Sekunden
            let width = p == 0 ? 1 : 2
            var units: [UniChar] = []
            units.reserveCapacity(scalars.count * width)
            for u in scalars {
                if p == 0 { units.append(UniChar(u)) } else { let v = u - 0x10000; units.append(UniChar(0xD800 + (v >> 10))); units.append(UniChar(0xDC00 + (v & 0x3FF))) }
            }
            var out = [CGGlyph](repeating: 0, count: units.count)
            CTFontGetGlyphsForCharacters(font, units, &out, units.count)
            for (i, u) in scalars.enumerated() where out[i * width] != 0 { map[out[i * width], default: []].append(u) }
        }
        plane(0, 0)
        var o = 8192
        while o < bitmap.count { plane(UInt32(bitmap[o]), o + 1); o += 8193 }
        // Core Text braucht rund 70 µs je Name; bei CJK-Schriften mit 60.000 Glyphen lohnt sich die Aufteilung auf alle Kerne
        var names = [String?](repeating: nil, count: count)
        let block = 512, handle = self
        names.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: (count + block - 1) / block) { n in
                for i in n * block..<min(count, (n + 1) * block) { out[i] = CTFontCopyNameForGlyph(handle.font, CGGlyph(i)) as String? }
            }
        }
        return (0..<count).map { Glyph(id: UInt16($0), name: names[$0] ?? "glyph\($0)", unicodes: map[UInt16($0)] ?? []) }
    }

    public func glyph(for scalar: UInt32) -> UInt16? {
        guard let s = Unicode.Scalar(scalar) else { return nil }
        let units = Array(String(Character(s)).utf16)
        var out = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(font, units, &out, units.count) && out[0] != 0 ? out[0] : nil
    }

    /// Suche nach Zeichen („ß“), Unicode-Wert („U+00DF“, „00DF“) oder Name („germandbls“).
    public static func search(_ q: String, in glyphs: [Glyph]) -> [Glyph] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return glyphs }
        if q.unicodeScalars.count == 1, let u = q.unicodeScalars.first?.value {
            return glyphs.filter { $0.unicodes.contains(u) }
        }
        let hex = q.uppercased().hasPrefix("U+") ? String(q.dropFirst(2)) : q.count >= 4 ? q : ""
        let value = UInt32(hex, radix: 16)
        return glyphs.filter { g in value.map { g.unicodes.contains($0) } ?? false || g.name.localizedCaseInsensitiveContains(q) }
    }

    /// Umriss als eigenständige SVG-Datei. `nil` bei leeren Glyphen und reinen Farbbildern.
    public func svg(_ glyph: UInt16, unitsPerEm: CGFloat = 1000) -> String? {
        let big = CTFontCreateCopyWithAttributes(font, unitsPerEm, nil, nil)
        guard let path = CTFontCreatePathForGlyph(big, glyph, nil), !path.isEmpty else { return nil }
        let box = path.boundingBoxOfPath
        var d = ""
        func n(_ v: CGFloat) -> String {
            let s = String(format: "%.2f", v)
            return s.contains(".") ? s.replacing(/\.?0+$/, with: "") : s
        }
        func p(_ q: CGPoint) -> String { "\(n(q.x - box.minX)) \(n(box.maxY - q.y))" }
        path.applyWithBlock { e in
            let a = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M\(p(a[0]))"
            case .addLineToPoint: d += "L\(p(a[0]))"
            case .addQuadCurveToPoint: d += "Q\(p(a[0])) \(p(a[1]))"
            case .addCurveToPoint: d += "C\(p(a[0])) \(p(a[1])) \(p(a[2]))"
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        return #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \#(n(box.width)) \#(n(box.height))" width="\#(n(box.width))" height="\#(n(box.height))"><path d="\#(d)"/></svg>"#
    }
}

// MARK: F7 OpenType und variable Achsen

public struct Feature: Sendable, Hashable, Identifiable {
    public var id: String { tag }
    public var tag: String
    public var name: String
}

public struct Axis: Sendable, Hashable, Identifiable {
    public var id: String { tag }
    public var tag: String, name: String
    public var min: Double, standard: Double, max: Double
    public var hidden: Bool
}

public struct Instance: Sendable, Hashable { public var name: String; public var axes: [String: Double] }

extension FontHandle {
    public func features() -> [Feature] {
        tables.features.map { f in
            let own = f.nameID.flatMap { tables.name($0) }
            return Feature(tag: f.tag, name: own ?? Self.featureNames[f.tag] ?? (f.tag.hasPrefix("ss") ? "Stylistic Set \(Int(f.tag.dropFirst(2)) ?? 0)" : f.tag))
        }.sorted { $0.tag < $1.tag }
    }

    public func axes() -> [Axis] {
        (CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []).compactMap { a in
            guard let id = (a[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value else { return nil }
            func v(_ k: CFString) -> Double { (a[k] as? NSNumber)?.doubleValue ?? 0 }
            let tag = Self.tag(id)
            return Axis(tag: tag, name: a[kCTFontVariationAxisNameKey] as? String ?? tag, min: v(kCTFontVariationAxisMinimumValueKey),
                        standard: v(kCTFontVariationAxisDefaultValueKey), max: v(kCTFontVariationAxisMaximumValueKey),
                        hidden: (a[kCTFontVariationAxisHiddenKey] as? NSNumber)?.boolValue ?? false)
        }
    }

    /// Aktuelle Achsenwerte, auch die einer benannten Instanz
    public func variation() -> [String: Double] {
        let set = CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:]
        return Dictionary(axes().map { a in (a.tag, set[NSNumber(value: Self.code(a.tag))]?.doubleValue ?? a.standard) }, uniquingKeysWith: { a, _ in a })
    }

    public func instances() -> [Instance] {
        tables.instances.enumerated().map { Instance(name: tables.name($1.nameID) ?? "Instanz \($0 + 1)", axes: $1.coordinates) }
    }

    static let featureNames: [String: String] = [
        "aalt": "Alle Alternativen", "c2sc": "Kapitälchen aus Versalien", "calt": "Kontextbedingte Varianten", "case": "Versalsatz-Formen",
        "ccmp": "Zeichen zusammensetzen", "clig": "Kontextbedingte Ligaturen", "cpsp": "Versalien-Laufweite", "dlig": "Bedingte Ligaturen",
        "dnom": "Nenner", "frac": "Brüche", "hist": "Historische Formen", "hlig": "Historische Ligaturen", "kern": "Unterschneidung",
        "liga": "Standard-Ligaturen", "lnum": "Versalziffern", "locl": "Sprachabhängige Formen", "mark": "Akzentpositionierung",
        "mkmk": "Akzent auf Akzent", "numr": "Zähler", "onum": "Mediävalziffern", "ordn": "Ordnungszeichen", "ornm": "Ornamente",
        "pnum": "Proportionale Ziffern", "salt": "Stilvarianten", "sinf": "Wissenschaftliche Tiefstellung", "smcp": "Kapitälchen",
        "subs": "Tiefgestellt", "sups": "Hochgestellt", "swsh": "Schwungformen", "titl": "Titelsatz", "tnum": "Tabellenziffern",
        "unic": "Unicase", "zero": "Null mit Strich",
    ]
}

public struct FontMetadataItem: Sendable, Hashable, Identifiable {
    public var id: String { label }
    public let label: String
    public let value: String
    public let isURL: Bool
}

extension FontHandle {
    /// Alle verfügbaren Angaben aus den Namenstabellen der Schriftdatei.
    public func metadata() -> [FontMetadataItem] {
        let t = tables
        func ct(_ key: CFString) -> String? {
            (CTFontCopyName(font, key) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let pairs: [(String, String?, Bool)] = [
            ("Copyright", ct(kCTFontCopyrightNameKey), false),
            ("Designer", ct(kCTFontDesignerNameKey), false),
            ("Designer-URL", ct(kCTFontDesignerURLNameKey), true),
            ("Schriftfamilie", ct(kCTFontFamilyNameKey), false),
            ("Schnitt-Familie", ct(kCTFontSubFamilyNameKey), false),
            ("Vollständiger Name", ct(kCTFontFullNameKey), false),
            ("Lizenz", ct(kCTFontLicenseNameKey), false),
            ("Lizenz-URL", ct(kCTFontLicenseURLNameKey), true),
            ("Hersteller (Foundry)", ct(kCTFontManufacturerNameKey), false),
            ("Hersteller-URL", ct(kCTFontVendorURLNameKey), true),
            ("PostScript-Name", ct(kCTFontPostScriptNameKey), false),
            ("Bevorzugte Familie", t.name(16)?.trimmingCharacters(in: .whitespacesAndNewlines), false),
            ("Bevorzugter Schnitt", t.name(17)?.trimmingCharacters(in: .whitespacesAndNewlines), false),
            ("Version", ct(kCTFontVersionNameKey), false),
            ("Markenzeichen", ct(kCTFontTrademarkNameKey), false),
            ("Beschreibung", ct(kCTFontDescriptionNameKey), false),
        ]
        return pairs.compactMap { label, raw, url in
            guard let v = raw, !v.isEmpty else { return nil }
            return FontMetadataItem(label: label, value: v, isURL: url)
        }
    }
}
