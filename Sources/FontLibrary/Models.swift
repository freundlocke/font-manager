import Foundation

public enum FontFormat: String, Codable, Sendable, CaseIterable {
    case otf, ttf, ttc, otc, dfont, woff, woff2

    public init?(pathExtension: String) { self.init(rawValue: pathExtension.lowercased()) }
    public var isWebFont: Bool { self == .woff || self == .woff2 }
}

public enum FileStatus: String, Codable, Sendable {
    case ok, missing, cloudOnly, broken
}

/// Ein Schnitt, wie Core Text ihn in einer Datei findet. Variable Schriften liefern einen Eintrag je benannter Instanz.
public struct FaceInfo: Codable, Hashable, Sendable {
    public var index: Int
    public var postScriptName: String
    public var family: String
    public var style: String
    public var fullName: String
    public var version: String
    public var weightClass: Int
    public var isItalic: Bool
    public var isMonospaced: Bool
    public var glyphCount: Int
    public var axes: [String]
    public var foundry: String

    public init(index: Int, postScriptName: String, family: String, style: String, fullName: String, version: String,
                weightClass: Int, isItalic: Bool, isMonospaced: Bool, glyphCount: Int, axes: [String], foundry: String = "") {
        self.index = index; self.postScriptName = postScriptName; self.family = family; self.style = style
        self.fullName = fullName; self.version = version; self.weightClass = weightClass; self.isItalic = isItalic
        self.isMonospaced = isMonospaced; self.glyphCount = glyphCount; self.axes = axes; self.foundry = foundry
    }
}

public struct ScannedFile: Hashable, Sendable {
    public var path: String
    public var size: Int64
    /// Änderungszeit in Nanosekunden
    public var modified: Int64
    public var inode: Int64
    public var isCloudOnly: Bool
}

public struct IndexedFile: Sendable {
    public var file: ScannedFile
    public var format: FontFormat
    public var status: FileStatus
    public var sha256: String?
    public var error: String?
    public var faces: [FaceInfo]
}

/// Versionsangaben aus Schriftdateien („Version 1.005;hotconv …“) vergleichbar machen.
public struct FontVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let minorDigits: Int
    public let raw: String

    public init(_ raw: String) {
        self.raw = raw
        // Von Hand gelesen: ein regulärer Ausdruck kostet bei 30.000 Schnitten über eine Sekunde
        let u = Array(raw.utf8), isDigit = { (c: UInt8) in c >= 48 && c <= 57 }
        func number(_ from: Int, _ limit: Int) -> (value: Int, digits: Int, end: Int) {
            var v = 0, i = from
            while i < u.count, isDigit(u[i]) { if i - from < limit { v = v * 10 + Int(u[i] - 48) }; i += 1 }
            return (v, min(i - from, limit), i)
        }
        var first: Int?, i = 0
        while i < u.count {
            guard isDigit(u[i]) else { i += 1; continue }
            let a = number(i, 9)
            if first == nil { first = a.value }
            if a.end + 1 < u.count, u[a.end] == 46, isDigit(u[a.end + 1]) {
                // „1.1“ bedeutet in Schriftdateien 1.100, deshalb auf sechs Stellen auffüllen
                var b = number(a.end + 1, 6)
                let digits = b.digits
                while b.digits < 6 { b.value *= 10; b.digits += 1 }
                major = a.value; minor = b.value; minorDigits = digits
                return
            }
            i = a.end
        }
        major = first ?? 0; minor = 0; minorDigits = 0
    }

    public static func == (a: Self, b: Self) -> Bool { a.major == b.major && a.minor == b.minor }
    public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
    public func hash(into h: inout Hasher) { h.combine(major); h.combine(minor) }

    public var description: String {
        let m = String(format: "%06d", minor).prefix(max(3, minorDigits))
        return "\(major).\(m)"
    }
}
