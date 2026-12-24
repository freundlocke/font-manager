import CoreText
import Foundation
import Synchronization

/// Fehlende Schriften offener Illustrator-Dokumente (F15, Weg 2). Illustrator meldet sie als vorhanden [getestet in P0-4].
/// Deshalb nennt Illustrator nur die Pfade der offenen Dokumente. Die Schriften stehen in der gespeicherten Datei, was davon fehlt, prüft die App selbst.
public struct IllustratorHost: ScriptedHost {
    public let id = "com.adobe.illustrator", name = "Illustrator"
    /// Ob Illustrator die Schrift übernommen hat, lässt sich nicht abfragen
    public let confirms = false
    public static let command = "do javascript js"
    private let isActive: @Sendable (String) -> Bool
    private let cache = Cache()

    /// - Parameter isActive: ob macOS die Schrift mit diesem PostScript-Namen gerade kennt
    public init(isActive: @escaping @Sendable (String) -> Bool) { self.isActive = isActive }

    static let script = """
    (function () {
      function get(f) { try { return encodeURIComponent(String(f())); } catch (e) { return ""; } }
      var out = [];
      for (var i = 0; i < app.documents.length; i++) {
        var d = app.documents[i];
        out.push(["D", get(function () { return d.name; }), get(function () { return d.fullName.fsName; })].join("\\t"));
      }
      return out.join("\\n");
    }())
    """

    /// Illustrator übernimmt neue Schriften von selbst, sobald sein Fenster „Missing Fonts“ zu ist [getestet, 31.0.1].
    /// Ein Fokuswechsel ändert daran nichts und würde nur beim Arbeiten stören.
    public func refocus() async {}

    static func parse(_ text: String) -> [(name: String, path: String)] {
        text.split(whereSeparator: \.isNewline).compactMap {
            let p = $0.split(separator: "\t", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding ?? "" }
            return p.count == 3 && p[0] == "D" ? (p[1], p[2]) : nil
        }
    }

    public func openDocuments() async throws -> [OpenDocument] {
        let list = Self.parse(try await run(Self.script)), app = bundlePath ?? ""
        return documents(list, bundled: cache.bundled(app))
    }

    func documents(_ list: [(name: String, path: String)], bundled: Set<String> = []) -> [OpenDocument] {
        let docs = list.map { d in
            OpenDocument(id: d.path.isEmpty ? d.name : d.path, name: d.name,
                         missing: cache.fonts(d.path).filter { !bundled.contains($0.postScriptName) && !isActive($0.postScriptName) })
        }
        cache.keep(Set(list.map(\.path)))
        return docs
    }

    /// Jede Datei nur neu lesen, wenn sie gespeichert wurde
    private final class Cache: Sendable {
        private let files = Mutex<[String: (date: Date, fonts: [MissingFont])]>([:])
        private let own = Mutex<[String: Set<String>]>([:])

        func fonts(_ path: String) -> [MissingFont] {
            // Nie gespeicherte Dokumente haben keine Datei
            guard !path.isEmpty, let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return [] }
            if let c = files.withLock({ $0[path] }), c.date == date { return c.fonts }
            // Nicht lesbar heißt auch: wird gerade gespeichert. Dann beim nächsten Mal wieder.
            guard let fonts = IllustratorFile.fonts(path) else { return [] }
            files.withLock { $0[path] = (date, fonts) }
            return fonts
        }
        func keep(_ paths: Set<String>) { files.withLock { $0 = $0.filter { paths.contains($0.key) } } }

        /// Schriften, die Illustrator selbst mitbringt. macOS kennt sie nicht, sie fehlen trotzdem nicht.
        func bundled(_ app: String) -> Set<String> {
            if let c = own.withLock({ $0[app] }) { return c }
            var names = Set<String>()
            for case let u as URL in FileManager.default.enumerator(at: URL(fileURLWithPath: app + "/Contents/Required/Fonts"), includingPropertiesForKeys: nil) ?? .init() {
                for d in CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor] ?? [] {
                    if let n = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String { names.insert(n) }
                }
            }
            own.withLock { $0[app] = names }
            return names
        }
    }
}

/// Liest, welche Schriften eine Illustrator-Datei benutzt. Eine AI-Datei ist in aller Regel zugleich ein PDF.
enum IllustratorFile {
    /// Erst die Metadaten, denn die nennen genau die Schriften der Illustrator-Texte. Sonst die im PDF-Teil benutzten.
    /// - Returns: nil, wenn die Datei kein lesbares PDF ist
    static func fonts(_ path: String) -> [MissingFont]? {
        guard let pdf = CGPDFDocument(URL(fileURLWithPath: path) as CFURL) else { return nil }
        let named = metadata(pdf).map(fromXMP) ?? []
        return named.isEmpty ? fromPages(pdf) : named
    }

    private static func metadata(_ pdf: CGPDFDocument) -> Data? {
        var s: CGPDFStreamRef?, format = CGPDFDataFormat.raw
        guard let c = pdf.catalog, CGPDFDictionaryGetStream(c, "Metadata", &s), let s else { return nil }
        return CGPDFStreamCopyData(s, &format) as Data?
    }

    static func fromXMP(_ data: Data) -> [MissingFont] {
        guard let x = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let items = try? x.nodes(forXPath: "//*[local-name()='Fonts']/*/*[local-name()='li']") else { return [] }
        var out: [MissingFont] = []
        for case let li as XMLElement in items {
            // XMP erlaubt beide Schreibweisen, als Unterelement und als Attribut
            func value(_ key: String) -> String {
                let v = (try? li.nodes(forXPath: ".//*[local-name()='\(key)'] | .//@*[local-name()='\(key)']"))?.first?.stringValue ?? ""
                return v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // Zusammengesetzte Schriften sind eine Zuordnung in Illustrator, keine Datei
            guard value("composite").lowercased() != "true" else { continue }
            let f = MissingFont(postScriptName: value("fontName"), family: value("fontFamily"), style: value("fontFace"))
            if !f.postScriptName.isEmpty, !out.contains(f) { out.append(f) }
        }
        return out
    }

    private static func fromPages(_ pdf: CGPDFDocument) -> [MissingFont] {
        var names = Set<String>()
        for i in 0..<min(pdf.numberOfPages, 1000) {
            if let d = pdf.page(at: i + 1)?.dictionary { collect(d, depth: 0, &names) }
        }
        return names.sorted().map { MissingFont(postScriptName: $0, family: "", style: "") }
    }

    /// Schriften einer Seite und der darin verschachtelten Formulare
    private static func collect(_ dict: CGPDFDictionaryRef, depth: Int, _ names: inout Set<String>) {
        var r: CGPDFDictionaryRef?
        guard depth < 5, CGPDFDictionaryGetDictionary(dict, "Resources", &r), let r else { return }
        for font in entries(r, "Font") {
            var f: CGPDFDictionaryRef?, list: CGPDFArrayRef?, inner: CGPDFDictionaryRef?, n: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(font, .dictionary, &f), let f else { continue }
            // Bei zusammengesetzten Fonts trägt der äußere Name noch die Kodierung
            if CGPDFDictionaryGetArray(f, "DescendantFonts", &list), let list, CGPDFArrayGetDictionary(list, 0, &inner), let inner { _ = CGPDFDictionaryGetName(inner, "BaseFont", &n) }
            if n == nil { _ = CGPDFDictionaryGetName(f, "BaseFont", &n) }
            if let n { names.insert(plain(String(cString: n))) }
        }
        for object in entries(r, "XObject") {
            var s: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &s), let s, let d = CGPDFStreamGetDictionary(s) { collect(d, depth: depth + 1, &names) }
        }
    }

    private static func entries(_ dict: CGPDFDictionaryRef, _ key: String) -> [CGPDFObjectRef] {
        var d: CGPDFDictionaryRef?, out: [CGPDFObjectRef] = []
        guard CGPDFDictionaryGetDictionary(dict, key, &d), let d else { return [] }
        CGPDFDictionaryApplyBlock(d, { _, o, _ in out.append(o); return true }, nil)
        return out
    }

    /// Eingebettete Teilschriften tragen sechs Großbuchstaben und ein Plus vor dem Namen
    static func plain(_ name: String) -> String {
        let p = name.split(separator: "+", maxSplits: 1)
        return p.count == 2 && p[0].count == 6 && p[0].allSatisfy { $0.isASCII && $0.isUppercase } ? String(p[1]) : name
    }
}
