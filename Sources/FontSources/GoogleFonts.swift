import Foundation
import Security

/// Google Fonts Developer API (F10). Felder laut https://developers.google.com/fonts/docs/developer_api [dokumentiert].
public enum GoogleFonts {
    public struct Axis: Codable, Sendable, Hashable { public var tag: String, start: Double, end: Double }
    public struct FamilyTag: Codable, Sendable, Hashable { public var name: String?, weight: Double? }

    public struct Family: Codable, Sendable, Hashable {
        public var family: String
        public var variants: [String]
        public var subsets: [String]?
        /// Googles Stand der Familie, zum Beispiel „v21“. Nicht die Version in der Schriftdatei.
        public var version: String
        public var lastModified: String?
        public var category: String?
        /// Variante → Datei. In der Antwort mit capability=VF die variable Datei.
        public var files: [String: String]
        public var axes: [Axis]?
        public var tags: [FamilyTag]?
        /// Kleine Schriftdatei, die nur die Zeichen des Familiennamens enthält. Für die Vorschau im Katalog
        public var menu: String?
        public var menuURL: URL? { menu.flatMap(GoogleFonts.fileURL) }
        public var isVariable: Bool { !(axes ?? []).isEmpty }
    }

    struct List: Codable { var items: [Family] }

    /// Der gespeicherte Katalog: variable und statische Dateien zusammen. Bleibt offline durchsuchbar (10.3).
    public struct Catalog: Codable, Sendable {
        public var fetched: Date
        public var families: [Family]
        /// Statische Dateien je Familie, falls es eine variable Fassung gibt
        public var staticFiles: [String: [String: String]]

        public func family(_ name: String) -> Family? {
            families.first { $0.family == name } ?? families.first { $0.family.caseInsensitiveCompare(name) == .orderedSame }
        }

        public func search(_ text: String) -> [Family] {
            let t = text.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return families }
            return families.filter { $0.family.localizedCaseInsensitiveContains(t) || ($0.category ?? "").localizedCaseInsensitiveContains(t) }
        }
    }

    public struct MissingKey: LocalizedError {
        public init() {}
        public var errorDescription: String? {
            "Kein API-Schlüssel für Google Fonts im Schlüsselbund. In der App unter „Google-Katalog“ eintragen oder anlegen mit: security add-generic-password -s \"\(keychainService)\" -a \"\(keychainAccount)\" -w"
        }
    }

    public static let keychainService = "Font-Manager Google Fonts"
    public static let keychainAccount = "api-key"

    /// Liest den Schlüssel aus dem Schlüsselbund. Er steht nie im Code oder in einer Datei (10.5).
    public static func apiKey() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                kSecAttrAccount as String: keychainAccount, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        let k = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }

    public struct KeychainError: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? { "Der Schlüsselbund nimmt den Schlüssel nicht an: \(SecCopyErrorMessageString(status, nil) as String? ?? "Fehler \(status)")" }
    }

    private static var keychainItem: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: keychainAccount] }

    /// Ist ein Schlüssel hinterlegt? Liest ihn nicht, deshalb fragt macOS dafür nicht nach.
    public static func hasKey() -> Bool { SecItemCopyMatching(keychainItem as CFDictionary, nil) == errSecSuccess }

    /// Legt den Schlüssel in den Schlüsselbund oder ersetzt ihn
    public static func saveKey(_ key: String) throws {
        let data = [kSecValueData as String: Data(key.utf8)]
        var s = SecItemUpdate(keychainItem as CFDictionary, data as CFDictionary)
        if s == errSecItemNotFound { s = SecItemAdd(keychainItem.merging(data) { $1 } as CFDictionary, nil) }
        guard s == errSecSuccess else { throw KeychainError(status: s) }
    }
    public static func removeKey() { SecItemDelete(keychainItem as CFDictionary) }

    /// Schriftdateien kommen ausschließlich verschlüsselt und von Googles Schriftserver. Die API nennt http-Adressen, gstatic liefert dieselben Dateien per https.
    public static func fileURL(_ s: String) -> URL? {
        guard var c = URLComponents(string: s), c.host == "fonts.gstatic.com" else { return nil }
        c.scheme = "https"
        return c.url
    }

    public struct ServerError: LocalizedError, Sendable {
        public let status: Int, reason: String?
        public var errorDescription: String? {
            switch (reason, status) {
            case ("API_KEY_INVALID", _): "Google kennt diesen Schlüssel nicht. Ist er vollständig kopiert?"
            case ("SERVICE_DISABLED", _): "Der Schlüssel stimmt, aber die Schnittstelle ist in deinem Google-Projekt noch nicht eingeschaltet. Hole Schritt 1 nach und warte ein paar Minuten."
            case ("API_KEY_SERVICE_BLOCKED", _): "Der Schlüssel ist auf eine andere Schnittstelle beschränkt. Erlaube ihm bei Google die Web Fonts Developer API."
            case (_, 403): "Google lehnt den Schlüssel ab (403). Prüfe seine Beschränkungen."
            case (_, 429): "Zu viele Anfragen an Google. Versuche es später noch einmal."
            default: "Google antwortet mit Status \(status)"
            }
        }
        init(status: Int, body: Data) {
            struct Reply: Decodable { struct E: Decodable { struct D: Decodable { var reason: String? }; var details: [D]? }; var error: E }
            self.status = status
            reason = (try? JSONDecoder().decode(Reply.self, from: body))?.error.details?.lazy.compactMap(\.reason).first
        }
    }

    public typealias Fetch = @Sendable (URL) async throws -> Data

    public static let liveFetch: Fetch = { url in
        let (d, r) = try await URLSession.shared.data(from: url)
        // Die Adresse enthält den Schlüssel, deshalb nie mit ausgeben
        let status = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ServerError(status: status, body: d) }
        return d
    }

    static func url(key: String, capabilities: [String]) -> URL {
        var c = URLComponents(string: "https://www.googleapis.com/webfonts/v1/webfonts")!
        c.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "sort", value: "popularity")]
            + capabilities.map { URLQueryItem(name: "capability", value: $0) }
        return c.url!
    }

    /// Holt den ganzen Katalog, die beliebtesten Familien zuerst: einmal mit variablen Dateien, Achsen und Tags, einmal mit statischen Dateien.
    public static func fetchCatalog(key: String, fetch: Fetch = liveFetch) async throws -> Catalog {
        async let vf = fetch(url(key: key, capabilities: ["VF", "FAMILY_TAGS"]))
        async let st = fetch(url(key: key, capabilities: []))
        let variable = try JSONDecoder().decode(List.self, from: try await vf).items
        let fixed = try JSONDecoder().decode(List.self, from: try await st).items
        var staticFiles: [String: [String: String]] = [:]
        for f in fixed { staticFiles[f.family] = f.files }
        return Catalog(fetched: Date(), families: variable, staticFiles: staticFiles)
    }

    /// Dateien einer Familie: variabel, wenn vorhanden und nicht anders gewünscht.
    public static func files(_ f: Family, in c: Catalog, preferStatic: Bool) -> [(variant: String, url: URL)] {
        let isVariable = !(f.axes ?? []).isEmpty
        let map = (preferStatic || !isVariable) ? (c.staticFiles[f.family] ?? f.files) : f.files
        return map.sorted { $0.key < $1.key }.compactMap { v, u in
            fileURL(u).map { (v, $0) }
        }
    }

    /// Ordnername ohne Zeichen, die im Dateisystem stören
    public static func folderName(_ s: String) -> String {
        String(s.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
    }
}
