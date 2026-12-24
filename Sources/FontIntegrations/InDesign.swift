import AppKit
import Foundation

/// Fragt InDesign per Apple Event nach fehlenden Schriften (F15, Weg 2). In InDesign wird nichts installiert, das Skript liest nur.
///
/// `osascript` läuft als eigener Prozess: `NSAppleScript` gehört laut Apple auf den Hauptthread und würde dort die Oberfläche anhalten.
public struct InDesignHost: DocumentHost {
    public let id = "com.adobe.InDesign", name = "InDesign"
    public init() {}

    private var running: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated } }
    public func isRunning() -> Bool { running != nil }
    public func isFrontmost() -> Bool { running?.isActive ?? false }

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

    /// Ansprache über den Pfad, weil mehrere Jahrgänge dieselbe Kennung haben können. `is running` startet das Programm nicht.
    static func appleScript(app path: String, seconds: Int) -> String {
        let p = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        on run argv
        if application "\(p)" is not running then return ""
        with timeout of \(seconds) seconds
        tell application "\(p)" to return (do script (item 1 of argv) language javascript)
        end timeout
        end run
        """
    }

    public func openDocuments() async throws -> [OpenDocument] {
        guard let path = running?.bundleURL?.path else { return [] }
        let source = Self.appleScript(app: path, seconds: 5)
        return Self.parse(try await Task.detached(priority: .utility) { try OSAScript.run(source, [Self.script], timeout: 8) }.value)
    }

    /// Lässt macOS nach der Erlaubnis fragen und wartet auf die Antwort. Schickt InDesign selbst nichts. Verfahren aus P0-6.
    /// - Returns: nil, wenn InDesign nicht läuft oder noch startet, denn dann kann macOS nicht fragen
    public func requestPermission() async -> Bool? {
        guard let pid = running?.processIdentifier else { return nil }
        return await Task.detached {
            // Über die Prozessnummer, nicht über die Kennung: Die kann noch zu einem längst beendeten älteren Jahrgang führen, dann hängt die Abfrage ohne Fenster [getestet]
            let address = NSAppleEventDescriptor(processIdentifier: pid)
            guard var target = address.aeDesc?.pointee else { return false }
            let status = AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, true)
            return status == OSStatus(procNotFound) ? nil : status == noErr
        }.value
    }

    /// Version des laufenden InDesign, zur Probe der Verbindung
    public func version() async throws -> String {
        guard let path = running?.bundleURL?.path else { throw HostError.failed("InDesign läuft nicht") }
        let source = Self.appleScript(app: path, seconds: 5)
        return try await Task.detached { try OSAScript.run(source, ["app.version"], timeout: 8) }.value
    }

    @MainActor public func refocus() async {
        guard let app = running, app.isActive else { return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        // Der Weg über NSWorkspace, weil macOS eine Aktivierung aus dem Hintergrund sonst ablehnen darf
        _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c)
        try? await Task.sleep(for: .milliseconds(400))
        if let u = app.bundleURL, !app.isTerminated { _ = try? await NSWorkspace.shared.openApplication(at: u, configuration: c) }
    }
}

enum OSAScript {
    static func run(_ source: String, _ arguments: [String], timeout: Double) throws -> String {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source] + arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // Letzte Sicherung, falls die Zeitgrenze im Skript nicht greift
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        defer { stop.cancel() }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        if p.terminationReason == .uncaughtSignal { throw HostError.busy }
        guard p.terminationStatus == 0 else { throw error(problem) }
        return text.trimmingCharacters(in: .newlines)
    }

    /// `osascript` nennt die Fehlernummer in Klammern am Ende. Nummern aus AppleEvents.h und MacErrors.h
    static func error(_ text: String) -> HostError {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix("(-1743)") { return .notAllowed }
        if t.hasSuffix("(-1712)") { return .busy }
        return .failed(t)
    }
}
