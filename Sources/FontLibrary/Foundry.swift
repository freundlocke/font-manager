import Foundation

/// Macht die Herstellerangaben der Schriftdateien vergleichbar. Dieselbe Foundry schreibt sich oft in jeder Datei anders:
/// „Pangram Pangram®“, „PangramPangram®Foundry“, „The Pangram Pangram Foundry“.
public enum Foundry {
    /// Rechtsformen, sie fehlen auch im angezeigten Namen
    private static let legal: Set = ["gmbh", "ag", "inc", "ltd", "llc", "gbr", "corp", "corporation", "incorporated", "limited", "co"]
    /// Beiwerk, das beim Vergleichen nicht zählt
    private static let filler: Set = legal.union(["the", "studio", "type", "types", "typeface", "typefaces", "foundry", "fonts", "font", "systems", "imaging", "typography", "design", "company"])

    /// Bekannte Häuser mit mehreren Namen. FSI und FontShop International haben die FontFont-Bibliothek herausgegeben
    private static let known = ["adobe": "Adobe", "monotype": "Monotype", "linotype": "Linotype", "fsi": "FontFont", "fontshop": "FontFont", "fontshopinternational": "FontFont", "fontfont": "FontFont"]

    private static func words(_ s: String) -> [String] {
        let marks = CharacterSet(charactersIn: "®©™"), plain = s.unicodeScalars.map { marks.contains($0) ? " " : String($0) }.joined()
        return plain.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    private static func bare(_ w: String) -> String { w.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Name zum Anzeigen: ohne Zeichen wie ®, Jahreszahlen und Rechtsform
    public static func clean(_ raw: String) -> String {
        let all = words(raw)
        let kept = all.filter { w in let b = bare(w); return !b.isEmpty && !legal.contains(b) && !(b.count == 4 && Int(b).map { (1900...2100).contains($0) } ?? false) }
        return (kept.isEmpty ? all : kept).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;.-"))
    }

    /// Schlüssel zum Vergleichen. Gleich bei allen Schreibweisen derselben Foundry
    public static func key(_ raw: String) -> String {
        let all = words(clean(raw)).map(bare).filter { !$0.isEmpty }, core = all.filter { !filler.contains($0) }
        let k = (core.isEmpty ? all : core).joined()
        return known[k]?.lowercased() ?? k
    }

    /// Einheitlicher Name je Familie. Angezeigt wird die häufigste Schreibweise.
    public static func unify(_ raw: [String: String]) -> [String: String] {
        var spellings: [String: [String: Int]] = [:]
        for r in raw.values where !key(r).isEmpty { spellings[key(r), default: [:]][clean(r), default: 0] += 1 }
        func best(_ k: String) -> String? { known[k] ?? spellings[k]?.max { ($0.value, -$0.key.count, $1.key) < ($1.value, -$1.key.count, $0.key) }?.key }
        return raw.compactMapValues { r in
            let k = key(r)
            guard !k.isEmpty else { return nil }
            // „Entwerfer, Entwerfer, Grilli Type“: gehört zur Foundry, wenn es sie auch allein gibt
            let part = r.contains(",") ? r.split(separator: ",").map { key(String($0)) }.last { $0 != k && spellings[$0] != nil } : nil
            return best(part ?? k)
        }
    }

    /// Nur für Dateien ohne Herstellerangabe: der Rechteinhaber aus dem Copyright, wenn er eindeutig dasteht
    public static func fromCopyright(_ text: String) -> String {
        for (find, name) in [("Adobe", "Adobe"), ("Linotype", "Linotype"), ("Monotype", "Monotype"), ("FontShop", "FontFont"), ("SoftMaker", "SoftMaker"), ("Google", "Google")] where text.contains(find) { return name }
        guard let m = text.range(of: #"(?:©|\([cC]\)|[Cc]opyright)[\s\d,\-–©()cC]*(?:[Bb]y\s+)?"#, options: [.regularExpression, .anchored]) else { return "" }
        let owner = clean(String(text[m.upperBound...].prefix { !".;:\n\r".contains($0) }.split(separator: ",").first ?? ""))
        return owner.count >= 3 && words(owner).count <= 4 && owner.first?.isUppercase == true ? owner : ""
    }
}
