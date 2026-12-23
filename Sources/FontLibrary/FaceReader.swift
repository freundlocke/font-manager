import CoreText
import Foundation

public enum FaceReader {
    public struct Unreadable: LocalizedError {
        public let reason: String
        public init(reason: String) { self.reason = reason }
        public var errorDescription: String? { reason }
    }

    /// Liest alle Schnitte einer Datei, ohne sie im System zu aktivieren.
    public static func read(_ url: URL) throws -> [FaceInfo] {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty
        else { throw Unreadable(reason: "Core Text kann die Datei nicht lesen") }

        return descriptors.enumerated().map { index, descriptor in
            let font = CTFontCreateWithFontDescriptor(descriptor, 0, nil)
            let traits = CTFontGetSymbolicTraits(font)
            let tables = SFNT(font)
            let psName = CTFontCopyPostScriptName(font) as String
            return FaceInfo(
                index: index,
                postScriptName: psName,
                family: CTFontCopyFamilyName(font) as String,
                style: (CTFontCopyName(font, kCTFontStyleNameKey) as String?) ?? "",
                fullName: CTFontCopyFullName(font) as String,
                version: (CTFontCopyName(font, kCTFontVersionNameKey) as String?) ?? "",
                weightClass: tables.weightClass ?? 400,
                isItalic: traits.contains(.traitItalic),
                isMonospaced: traits.contains(.traitMonoSpace),
                glyphCount: CTFontGetGlyphCount(font),
                axes: tables.axisTags,
                foundry: Self.foundry(of: font)
            )
        }
    }

    /// Hersteller oder Designer aus den Namen der Schrift, bereinigt.
    public static func foundry(of font: CTFont) -> String {
        for key in [kCTFontManufacturerNameKey, kCTFontDesignerNameKey] {
            if let s = (CTFontCopyName(font, key) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return Foundry.fromCopyright((CTFontCopyName(font, kCTFontCopyrightNameKey) as String?) ?? "")
    }
}

/// Liest einzelne Angaben direkt aus den Tabellen der Schrift, dort wo Core Text sie nicht oder nur unvollständig liefert.
public struct SFNT {
    private let font: CTFont
    public init(_ font: CTFont) { self.font = font }

    public func table(_ tag: String) -> [UInt8]? {
        let code = tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return (CTFontCopyTable(font, code, []) as Data?).map { [UInt8]($0) }
    }

    static func u16(_ b: [UInt8], _ o: Int) -> Int? { o >= 0 && o + 1 < b.count ? Int(b[o]) << 8 | Int(b[o + 1]) : nil }
    static func tag(_ b: [UInt8], _ o: Int) -> String? {
        guard o >= 0, o + 3 < b.count else { return nil }
        return String(decoding: b[o..<o + 4], as: UTF8.self)
    }
    static func fixed(_ b: [UInt8], _ o: Int) -> Double? {
        guard let hi = u16(b, o), let lo = u16(b, o + 2) else { return nil }
        return Double(Int32(bitPattern: UInt32(hi) << 16 | UInt32(lo))) / 65536
    }

    public var weightClass: Int? { table("OS/2").flatMap { Self.u16($0, 4) } }

    public var axisTags: [String] {
        guard let b = table("fvar"), let start = Self.u16(b, 4), let count = Self.u16(b, 8), let size = Self.u16(b, 10)
        else { return [] }
        return (0..<count).compactMap { Self.tag(b, start + $0 * size) }
    }

    /// Eine benannte Instanz einer variablen Schrift.
    public var instances: [(nameID: Int, coordinates: [String: Double])] {
        guard let b = table("fvar"), let start = Self.u16(b, 4), let axes = Self.u16(b, 8), let axisSize = Self.u16(b, 10),
              let count = Self.u16(b, 12), let size = Self.u16(b, 14)
        else { return [] }
        let tags = axisTags
        return (0..<count).compactMap { i in
            let o = start + axes * axisSize + i * size
            guard let id = Self.u16(b, o) else { return nil }
            var c: [String: Double] = [:]
            for (n, t) in tags.enumerated() { c[t] = Self.fixed(b, o + 4 + n * 4) }
            return (id, c)
        }
    }

    /// OpenType-Funktionen aus GSUB und GPOS mit der Namensnummer für Stylistic Sets.
    public var features: [(tag: String, table: String, nameID: Int?)] {
        var result: [(String, String, Int?)] = []
        for name in ["GSUB", "GPOS"] {
            guard let b = table(name), let list = Self.u16(b, 6), list > 0, let count = Self.u16(b, list) else { continue }
            for i in 0..<count {
                guard let tag = Self.tag(b, list + 2 + i * 6), let off = Self.u16(b, list + 6 + i * 6) else { break }
                if result.contains(where: { $0.0 == tag }) { continue }
                var nameID: Int?
                if tag.hasPrefix("ss"), let params = Self.u16(b, list + off), params > 0 {
                    nameID = Self.u16(b, list + off + params + 2)
                }
                result.append((tag, name, nameID))
            }
        }
        return result
    }

    /// Text aus der Namenstabelle, bevorzugt Deutsch, dann Englisch.
    public func name(_ id: Int) -> String? {
        guard let b = table("name"), let count = Self.u16(b, 2), let strings = Self.u16(b, 4) else { return nil }
        var best: (rank: Int, text: String)?
        for i in 0..<count {
            let r = 6 + i * 12
            guard let platform = Self.u16(b, r), let language = Self.u16(b, r + 4), Self.u16(b, r + 6) == id,
                  let length = Self.u16(b, r + 8), let offset = Self.u16(b, r + 10) else { continue }
            let s = strings + offset
            guard s + length <= b.count else { continue }
            let bytes = b[s..<s + length]
            let text = platform == 1 ? String(bytes: bytes, encoding: .macOSRoman) : String(bytes: bytes, encoding: .utf16BigEndian)
            let rank = platform == 3 && language == 0x407 ? 3 : platform == 3 && language == 0x409 ? 2 : platform == 3 ? 1 : 0
            if let text, rank > (best?.rank ?? -1) { best = (rank, text) }
        }
        return best?.text
    }
}
