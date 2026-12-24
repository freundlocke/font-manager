import Foundation

/// Fragt InDesign per Apple Event nach fehlenden Schriften (F15, Weg 2). In InDesign wird nichts installiert, das Skript liest nur.
public struct InDesignHost: ScriptedHost {
    public let id = "com.adobe.InDesign", name = "InDesign"
    public static let command = "do script (item 1 of argv) language javascript"
    public init() {}

    /// ExtendScript kennt kein JSON. Deshalb je Zeile ein Eintrag, Felder durch Tabulator getrennt und einzeln kodiert.
    /// Fehlende Schriften nennt InDesign SUBSTITUTED [getestet in P0-4], NOT_AVAILABLE steht nur in der Doku.
    static let script = """
    (function () {
      function get(o, key) { try { return encodeURIComponent(String(o[key])); } catch (e) { return ""; } }
      var out = [];
      for (var i = 0; i < app.documents.length; i++) {
        var d = app.documents[i], n = d.fonts.length, states = n ? [].concat(d.fonts.everyItem().status) : [];
        out.push(["D", d.id, get(d, "name")].join("\\t"));
        for (var j = 0; j < n; j++) {
          if (states[j] != FontStatus.SUBSTITUTED && states[j] != FontStatus.NOT_AVAILABLE) continue;
          var f = d.fonts[j];
          out.push(["F", get(f, "postscriptName"), get(f, "fontFamily"), get(f, "fontStyleName")].join("\\t"));
        }
      }
      return out.join("\\n");
    }())
    """

    static func parse(_ text: String) -> [OpenDocument] {
        var docs: [OpenDocument] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let p = line.split(separator: "\t", omittingEmptySubsequences: false).map { String($0).removingPercentEncoding ?? "" }
            if p.count == 3, p[0] == "D" { docs.append(OpenDocument(id: p[1], name: p[2], missing: [])) }
            if p.count == 4, p[0] == "F", !docs.isEmpty, !(p[1].isEmpty && p[2].isEmpty) {
                docs[docs.count - 1].missing.append(MissingFont(postScriptName: p[1], family: p[2], style: p[3]))
            }
        }
        return docs
    }

    public func openDocuments() async throws -> [OpenDocument] { Self.parse(try await run(Self.script)) }

    /// Version des laufenden InDesign, zur Probe der Verbindung
    public func version() async throws -> String {
        guard isRunning() else { throw HostError.failed("InDesign läuft nicht") }
        return try await run("app.version")
    }
}
