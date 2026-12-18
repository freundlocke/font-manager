import CoreText
import FontPreview
import FontStore
import os
import SwiftUI

/// Die Familie in ihrer eigenen Schrift, direkt aus der Datei, ohne sie zu aktivieren
struct Specimen: View {
    let face: CatalogFace?
    let text: String
    let size: Double

    static func regular(_ faces: [CatalogFace]) -> CatalogFace? {
        faces.filter(\.usable).min { a, b in (a.italic ? 1000 : 0) + abs(a.weight - 400) < (b.italic ? 1000 : 0) + abs(b.weight - 400) }
    }

    /// Wird hochgezählt, sobald die Schrift im Hintergrund geöffnet ist
    @State private var loaded = 0
    var body: some View {
        let _ = loaded
        if let face, let font = FontCache.ready(face, size) {
            Text(text).font(Font(font)).lineLimit(1).truncationMode(.tail)
        } else if let face, !FontCache.isBroken(face) {
            // Das Öffnen darf das Rollen nicht anhalten
            Text(" ").font(.system(size: size)).task(id: face.id) { await Task.detached(priority: .userInitiated) { _ = FontCache.load(face) }.value; loaded += 1 }
        } else {
            Text(text).font(.system(size: size * 0.6)).foregroundStyle(.tertiary).lineLimit(1)
        }
    }
}

/// Schriften aus Dateien sind teuer zu öffnen; einmal geöffnet bleiben sie im Speicher, bis er knapp wird
enum FontCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, CTFont>()
    private static let broken = OSAllocatedUnfairLock(initialState: Set<String>())
    private static func key(_ f: CatalogFace) -> String { "\(f.path)#\(f.index)" }
    /// Nur, wenn die Schrift schon geöffnet ist
    static func ready(_ face: CatalogFace, _ size: Double) -> CTFont? {
        let k = key(face)
        guard let base = cache.object(forKey: k as NSString) else { return nil }
        // Jede neue Größe vermisst ihre Zeichen neu, deshalb bleibt auch sie im Speicher
        let s = "\(k)@\(size)" as NSString
        if let c = sized.object(forKey: s) { return c }
        let f = CTFontCreateCopyWithAttributes(base, size, nil, nil)
        sized.setObject(f, forKey: s)
        return f
    }
    nonisolated(unsafe) private static let sized: NSCache<NSString, CTFont> = { let c = NSCache<NSString, CTFont>(); c.countLimit = 6000; return c }()
    /// Abseits der Oberfläche schon einmal setzen, damit die Maße beim Rollen bereitliegen
    static func prime(_ face: CatalogFace, _ size: Double, _ text: String) {
        guard load(face) != nil, let f = ready(face, size) else { return }
        _ = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: f])), nil, nil, nil)
    }
    static func isBroken(_ face: CatalogFace) -> Bool { broken.withLock { $0.contains(key(face)) } }
    @discardableResult static func load(_ face: CatalogFace) -> CTFont? {
        let k = key(face)
        if let c = cache.object(forKey: k as NSString) { return c }
        guard let h = try? FontHandle(path: face.path, index: face.index, size: 48) else { broken.withLock { _ = $0.insert(k) }; return nil }
        cache.setObject(h.font, forKey: k as NSString)
        return h.font
    }
    static func font(_ face: CatalogFace, _ size: Double) -> CTFont? { load(face).map { CTFontCreateCopyWithAttributes($0, size, nil, nil) } }

    /// Eine Zeile bei 100 pt, waagerecht mittig. Der Nullpunkt liegt auf halber Versalhöhe, so stehen Zeichen nebeneinander auf einer Linie. Fehlende fallen weg.
    static func single(_ face: CatalogFace, _ text: String) -> Path {
        guard let font = font(face, 100), let l = line(font, text, strict: false) else { return Path() }
        let b = l.boundingBoxOfPath
        guard !b.isNull, b.width > 0 else { return Path() }
        let cap = CTFontGetCapHeight(font), middle = cap > 30 && cap < 110 && abs(b.midY - cap / 2) < 45 ? cap / 2 : b.midY
        return Path(l).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.midX, ty: middle))
    }

    /// Umriss eines kurzen Textes bei 100 pt, um den Nullpunkt zentriert. Leer, wenn der Schrift Zeichen fehlen.
    static func outline(_ face: CatalogFace, _ text: String) -> Path {
        guard let font = font(face, 100), let l = line(font, text, strict: true) else { return Path() }
        let b = l.boundingBoxOfPath
        guard !b.isNull, b.width > 0 else { return Path() }
        return Path(l).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.midX, ty: b.midY))
    }

    /// Wie `outline`, aber mehrzeilig: an Zeilenumbrüchen, sonst ab fünf Zeichen so, dass der Block ungefähr quadratisch wird. Fehlende Zeichen fallen weg.
    static func block(_ face: CatalogFace, _ text: String) -> Path {
        guard let font = font(face, 100) else { return Path() }
        var lines = text.split(separator: "\n").map(String.init)
        if lines.count == 1, text.count > 4 {
            let per = text.count <= 8 ? (text.count + 1) / 2 : text.count <= 12 ? (text.count + 2) / 3 : 4, all = Array(text)
            lines = stride(from: 0, to: all.count, by: per).map { String(all[$0..<min($0 + per, all.count)]) }
        }
        let left = text.contains("\n"), out = CGMutablePath()
        for (i, s) in lines.enumerated() {
            guard let l = line(font, s, strict: false) else { continue }
            let b = l.boundingBoxOfPath
            guard !b.isNull else { continue }
            out.addPath(l, transform: CGAffineTransform(translationX: left ? 0 : -b.midX, y: -CGFloat(i) * (left ? 130 : 105)))
        }
        let b = out.boundingBoxOfPath
        guard !b.isNull, b.width > 0 else { return Path() }
        return Path(out).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.midX, ty: b.midY))
    }

    static func line(_ font: CTFont, _ text: String, strict: Bool) -> CGPath? {
        let chars = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count), advances = [CGSize](repeating: .zero, count: chars.count)
        if !CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count), strict { return nil }
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, chars.count)
        let out = CGMutablePath()
        var x: CGFloat = 0
        for (g, a) in zip(glyphs, advances) where g != 0 {
            if let p = CTFontCreatePathForGlyph(font, g, nil) { out.addPath(p, transform: CGAffineTransform(translationX: x, y: 0)) }
            x += a.width
        }
        return out
    }
}

/// Anzeigename: Zusätze wie „Unlicensed Trial“ stehen blass dahinter, damit der eigentliche Name lesbar bleibt
enum FamilyName {
    private static let suffixes = ["Variable Unlicensed Trial", "Unlicensed Trial", "VF TRIAL", "Variable Trial", "Variable TRIAL", "Trial", "TRIAL", "Variable"]
    static func split(_ name: String) -> (String, String) {
        for s in suffixes where name.hasSuffix(" " + s) { return (String(name.dropLast(s.count + 1)), s) }
        return (name, "")
    }
    static func text(_ name: String) -> Text {
        let (a, b) = split(name)
        return b.isEmpty ? Text(a) : Text("\(Text(a)) \(Text(b).foregroundStyle(.tertiary))")
    }
}
