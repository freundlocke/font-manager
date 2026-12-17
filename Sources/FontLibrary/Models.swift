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
        if let m = raw.firstMatch(of: /(\d+)\.(\d+)/) {
            major = Int(m.1) ?? 0
            // „1.1“ bedeutet in Schriftdateien 1.100, deshalb auf drei Stellen auffüllen
            let digits = String(m.2.prefix(6))
            minorDigits = digits.count
            minor = Int(digits.padding(toLength: 6, withPad: "0", startingAt: 0)) ?? 0
        } else if let m = raw.firstMatch(of: /(\d+)/) {
            major = Int(m.1) ?? 0; minor = 0; minorDigits = 0
        } else {
            major = 0; minor = 0; minorDigits = 0
        }
    }

    public static func == (a: Self, b: Self) -> Bool { a.major == b.major && a.minor == b.minor }
    public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
    public func hash(into h: inout Hasher) { h.combine(major); h.combine(minor) }

    public var description: String {
        let m = String(format: "%06d", minor).prefix(max(3, minorDigits))
        return "\(major).\(m)"
    }
}
