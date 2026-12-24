import AppKit
import Foundation

/// Adobe-Programm, das JavaScript per Apple Event annimmt. Gemeinsamer Teil von InDesign und Illustrator.
///
/// `osascript` läuft als eigener Prozess: `NSAppleScript` gehört laut Apple auf den Hauptthread und würde dort die Oberfläche anhalten.
public protocol ScriptedHost: DocumentHost {
    /// Befehl aus dem Skript-Wörterbuch des Programms, der das JavaScript in der Variable `js` ausführt
    static var command: String { get }
}

extension ScriptedHost {
    /// Laufen zwei Jahrgänge zugleich, zählt der vordere
    private var running: NSRunningApplication? {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
        return all.first(where: \.isActive) ?? all.first
    }
    public func isRunning() -> Bool { running != nil }
    public func isFrontmost() -> Bool { running?.isActive ?? false }
    var bundlePath: String? { running?.bundleURL?.path }

    /// Ansprache über den Pfad, weil mehrere Jahrgänge dieselbe Kennung haben, etwa Illustrator 2026 und 2027. `is running` startet das Programm nicht.
    /// Der Text wird vorher aus `argv` geholt: Als Verweis übergeben, lehnt Illustrator ihn mit „File/Folder expected“ ab [getestet, 31.0.1].
    static func appleScript(app path: String, seconds: Int) -> String {
        let p = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        on run argv
        if application "\(p)" is not running then return ""
        set js to (item 1 of argv) as text
        with timeout of \(seconds) seconds
        tell application "\(p)" to return (\(command))
        end timeout
        end run
        """
    }

    /// Leer, wenn das Programm nicht läuft
    func run(_ javaScript: String) async throws -> String {
        guard let path = bundlePath else { return "" }
        let source = Self.appleScript(app: path, seconds: 5)
        return try await Task.detached(priority: .utility) { try OSAScript.run(source, [javaScript], timeout: 8) }.value
    }

    /// Lässt macOS nach der Erlaubnis fragen und wartet auf die Antwort. Schickt dem Programm selbst nichts. Verfahren aus P0-6.
    /// - Returns: nil, wenn das Programm nicht läuft oder noch startet, denn dann kann macOS nicht fragen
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
