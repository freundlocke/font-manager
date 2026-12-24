import AppKit
import CoreText
import Foundation
import Synchronization

/// Beantwortet Schriftanfragen von macOS (F15, Weg 1). Photoshop fragt so beim Öffnen eines Dokuments nach fehlenden Schriften [getestet in P0-3].
/// Die Schrift gilt dann nur für das fragende Programm und nur, solange der Font-Manager läuft [getestet, S7].
///
/// Apple hat die Schnittstelle seit macOS 11 als veraltet markiert, einen Ersatz gibt es nicht. Deshalb steckt sie allein hier.
public final class FontRequests: Sendable {
    /// Verzeichnis der Bibliothek, fertig im Speicher: Das fragende Programm wartet auf die Antwort
    public struct Index: Sendable {
        /// Pfad je PostScript-Name, dazu Pfade je Familie
        var files: [String: String], families: [String: [String]]
        public init(files: [String: String] = [:], families: [String: [String]] = [:]) { self.files = files; self.families = families }

        func paths(_ attributes: [String: Any]) -> [String] {
            if let n = attributes[kCTFontNameAttribute as String] as? String, let p = files[n] { return [p] }
            if let f = attributes[kCTFontFamilyNameAttribute as String] as? String { return families[f] ?? [] }
            return []
        }
    }

    private struct State { var index = Index(), on = false, started = false, told: Set<String> = [] }
    private let state = Mutex(State())
    private let serves: @Sendable (pid_t) -> Bool, report: @Sendable ([String]) -> Void

    /// - Parameters:
    ///   - serves: ob dieses Programm eine Antwort bekommt. Alle anderen, etwa Browser, erfahren nichts über die Bibliothek.
    ///   - report: bereitgestellte Dateien, je Programmlauf und Datei einmal
    public init(serves: @escaping @Sendable (pid_t) -> Bool, report: @escaping @Sendable ([String]) -> Void) { self.serves = serves; self.report = report }

    public func update(_ index: Index) { state.withLock { $0.index = index } }

    /// Eigener Thread mit eigener Run Loop: So wartet kein Programm, wenn die Oberfläche beschäftigt ist. Er läuft bis zum Programmende.
    public func setOn(_ on: Bool) {
        let start = state.withLock { s in
            s.on = on
            defer { s.started = s.started || on }
            return on && !s.started
        }
        guard start else { return }
        let t = Thread { [self] in
            guard let source = CTFontManagerCreateFontRequestRunLoopSource(0, { attributes, pid in
                // Datei-Adressen, denn Schrift-Beschreibungen lassen den Empfänger abstürzen [getestet, S7]
                Unmanaged.passRetained(self.answer(attributes as? [String: Any] ?? [:], pid).map { URL(fileURLWithPath: $0) } as CFArray)
            }) else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            CFRunLoopRun()
        }
        t.name = "Schriftanfragen"
        t.qualityOfService = QualityOfService.userInteractive
        t.start()
    }

    func answer(_ attributes: [String: Any], _ pid: pid_t) -> [String] {
        let paths = state.withLock { $0.on ? $0.index.paths(attributes) : [] }
        guard !paths.isEmpty, serves(pid) else { return [] }
        let new = state.withLock { s in paths.filter { s.told.insert("\(pid) \($0)").inserted } }
        if !new.isEmpty { report(new) }
        return paths
    }

    /// Kennung des Programms zu einer Prozessnummer. Hilfsprozesse zählen zum äußeren Programm.
    public static func bundleID(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        guard let end = path.range(of: ".app/") else { return nil }
        return Bundle(path: String(path[..<end.lowerBound]) + ".app")?.bundleIdentifier
    }
}
