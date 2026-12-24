import Foundation

/// Schrift, die ein Programm für ein offenes Dokument vermisst
public struct MissingFont: Sendable, Hashable {
    public var postScriptName: String, family: String, style: String
    public init(postScriptName: String, family: String, style: String) {
        self.postScriptName = postScriptName; self.family = family; self.style = style
    }
    /// Name für Meldungen
    public var label: String { family.isEmpty ? postScriptName : [family, style].filter { !$0.isEmpty }.joined(separator: " ") }
}

public struct OpenDocument: Sendable, Equatable {
    /// Nummer im Programm, gilt, solange das Dokument offen ist
    public var id: String, name: String, missing: [MissingFont]
    public init(id: String, name: String, missing: [MissingFont]) { self.id = id; self.name = name; self.missing = missing }
}

public enum HostError: Error, Equatable, Sendable {
    /// macOS erlaubt die Steuerung nicht (errAEEventNotPermitted, -1743)
    case notAllowed
    /// Gerade nicht ansprechbar, etwa weil ein Dialog offen ist (errAETimeout, -1712)
    case busy
    case failed(String)
}

/// Programm, das seine offenen Dokumente und deren fehlende Schriften nennt. Je Programm ein Adapter.
public protocol DocumentHost: Sendable {
    /// Kennung, steht als Grund der Aktivierung in der Datenbank
    var id: String { get }
    var name: String { get }
    /// Nennt eine Schrift nicht mehr als fehlend, sobald das Programm sie wirklich benutzt. Sonst weiß die App nur, dass sie aktiv ist.
    var confirms: Bool { get }
    func isRunning() -> Bool
    func isFrontmost() -> Bool
    /// Fragt nach der Erlaubnis zum Abfragen und wartet auf die Antwort.
    /// - Returns: nil, wenn das Programm nicht läuft oder noch startet
    func requestPermission() async -> Bool?
    /// Nur lesend
    func openDocuments() async throws -> [OpenDocument]
    /// Nimmt dem Programm kurz den Fokus und gibt ihn zurück, damit es neue Schriften übernimmt
    func refocus() async
}

extension DocumentHost { public var confirms: Bool { true } }
