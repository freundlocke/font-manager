import FontAnalysis
import FontLibrary
import Foundation

/// Filterregel für Suche und Smart Sets.
public indirect enum Rule: Codable, Hashable, Sendable {
    case all([Rule])
    case any([Rule])
    case not(Rule)
    case text(String)
    case tag(String)
    case family(String)
    case foundry(String)
    case format(FontFormat)
    case axis(String)
    case variable
    case folder(String)
    case active
    case set(Int64)
    case kind(RootKind)
    case italic
    case monospaced
    case favorite
    case weight(Int, Int)
    /// Gemessene Form der Familie
    case form(FontForm)
    /// Stilklasse der Familie. Nil steht für unsicher oder unbekannt
    case style(StyleClass?)
    case trait(FontTrait)
    /// OpenType-Funktion, zum Beispiel smcp
    case feature(String)
    /// Anzahl der Schnitte von bis
    case styles(Int, Int)

    /// Sets, auf die sich die Regel bezieht. Damit lassen sich Kreise verhindern.
    public var referencedSets: Set<Int64> {
        switch self {
        case .all(let r), .any(let r): r.reduce(into: []) { $0.formUnion($1.referencedSets) }
        case .not(let r): r.referencedSets
        case .set(let id): [id]
        default: []
        }
    }
}

public struct RuleSyntaxError: LocalizedError { public let errorDescription: String? }

/// Liest Filter in Textform, zum Beispiel: `tag:"Kunde A" UND tag:elegant, NICHT tag:trial`
/// Felder: tag, familie, foundry, format, achse, ordner, set, quelle, gewicht (300-500), ist (variabel, aktiv, kursiv, mono, favorit),
/// stil (renaissance, barock, didone, egyptienne, grotesk, geometrisch, humanistisch, monospace, schreibschrift, handschrift, fraktur, display, symbol, unsicher),
/// form (serif, slab, sans, script, unclear), merkmal (schmal, breit, kontrastreich …), funktion (smcp), schnitte (8-99)
/// Verknüpfung: UND (auch Leerzeichen oder Komma), ODER, NICHT (auch -), Klammern
public struct RuleParser {
    private enum Token: Equatable { case word(String), open, close, and, or, not }
    private var tokens: [Token]
    private var i = 0
    private let resolveSet: (String) -> Int64?

    public static func parse(_ s: String, resolveSet: @escaping (String) -> Int64? = { Int64($0) }) throws -> Rule {
        var p = RuleParser(tokens: try tokenize(s), resolveSet: resolveSet)
        if p.tokens.isEmpty { return .all([]) }
        let r = try p.or()
        guard p.i == p.tokens.count else { throw RuleSyntaxError(errorDescription: "Unerwartete Klammer im Filter") }
        return r
    }

    private init(tokens: [Token], resolveSet: @escaping (String) -> Int64?) { self.tokens = tokens; self.resolveSet = resolveSet }

    private static func tokenize(_ s: String) throws -> [Token] {
        var out: [Token] = [], cur = "", quoted = false, hadQuote = false
        func flush() {
            guard !cur.isEmpty else { return }
            switch (hadQuote, cur.uppercased()) {
            case (false, "UND"), (false, "AND"): out.append(.and)
            case (false, "ODER"), (false, "OR"): out.append(.or)
            case (false, "NICHT"), (false, "NOT"): out.append(.not)
            default: out.append(.word(cur))
            }
            cur = ""; hadQuote = false
        }
        for c in s {
            if c == "\"" { quoted.toggle(); hadQuote = true; continue }
            if quoted { cur.append(c); continue }
            switch c {
            case "(": flush(); out.append(.open)
            case ")": flush(); out.append(.close)
            case ",", " ", "\t", "\n": flush()
            case "-" where cur.isEmpty: out.append(.not)
            default: cur.append(c)
            }
        }
        guard !quoted else { throw RuleSyntaxError(errorDescription: "Anführungszeichen nicht geschlossen") }
        flush()
        return out
    }

    private mutating func or() throws -> Rule {
        var parts = [try and()]
        while i < tokens.count, tokens[i] == .or { i += 1; parts.append(try and()) }
        return parts.count == 1 ? parts[0] : .any(parts)
    }

    private mutating func and() throws -> Rule {
        var parts = [try factor()]
        while i < tokens.count, tokens[i] != .or, tokens[i] != .close {
            if tokens[i] == .and { i += 1 }
            parts.append(try factor())
        }
        return parts.count == 1 ? parts[0] : .all(parts)
    }

    private mutating func factor() throws -> Rule {
        guard i < tokens.count else { throw RuleSyntaxError(errorDescription: "Der Filter ist unvollständig") }
        let t = tokens[i]
        i += 1
        switch t {
        case .not: return .not(try factor())
        case .open:
            let r = try or()
            guard i < tokens.count, tokens[i] == .close else { throw RuleSyntaxError(errorDescription: "Klammer nicht geschlossen") }
            i += 1
            return r
        case .word(let w): return try field(w)
        case .close, .and, .or: throw RuleSyntaxError(errorDescription: "Der Filter ist unvollständig")
        }
    }

    private func field(_ w: String) throws -> Rule {
        guard let colon = w.firstIndex(of: ":") else { return .text(w) }
        let value = String(w[w.index(after: colon)...])
        switch w[..<colon].lowercased() {
        case "tag": return .tag(value)
        case "familie", "family": return .family(value)
        case "foundry": return .foundry(value)
        case "achse", "axis": return .axis(value)
        case "ordner", "folder": return .folder(value)
        case "format":
            guard let f = FontFormat(rawValue: value.lowercased()) else { throw RuleSyntaxError(errorDescription: "Unbekanntes Format: \(value)") }
            return .format(f)
        case "quelle", "source":
            guard let k = RootKind(rawValue: value.lowercased()) else { throw RuleSyntaxError(errorDescription: "Unbekannte Quelle: \(value) (own, google, installed, adobe)") }
            return .kind(k)
        case "set":
            guard let id = resolveSet(value) else { throw RuleSyntaxError(errorDescription: "Set nicht gefunden: \(value)") }
            return .set(id)
        case "gewicht", "weight":
            let n = value.split(separator: "-").compactMap { Int($0) }
            guard let a = n.first else { throw RuleSyntaxError(errorDescription: "Gewicht als Zahl oder Bereich angeben, zum Beispiel 300-500") }
            return .weight(a, n.count > 1 ? n[1] : a)
        case "form":
            guard let f = FontForm(rawValue: value.lowercased()) else { throw RuleSyntaxError(errorDescription: "Unbekannte Form: \(value) (\(FontForm.allCases.map(\.rawValue).joined(separator: ", ")))") }
            return .form(f)
        case "stil", "style":
            if value.lowercased() == "unsicher" { return .style(nil) }
            guard let s = StyleClass(rawValue: value.lowercased()) else { throw RuleSyntaxError(errorDescription: "Unbekannter Stil: \(value) (\(StyleClass.allCases.map(\.rawValue).joined(separator: ", ")), unsicher)") }
            return .style(s)
        case "merkmal":
            guard let t = FontTrait(rawValue: value.lowercased()) else { throw RuleSyntaxError(errorDescription: "Unbekanntes Merkmal: \(value) (\(FontTrait.allCases.map(\.rawValue).joined(separator: ", ")))") }
            return .trait(t)
        case "funktion", "feature": return .feature(value.lowercased())
        case "schnitte":
            let n = value.split(separator: "-").compactMap { Int($0) }
            guard let a = n.first else { throw RuleSyntaxError(errorDescription: "Schnitte als Zahl oder Bereich angeben, zum Beispiel 8-99") }
            return .styles(a, n.count > 1 ? n[1] : a)
        case "ist", "is":
            switch value.lowercased() {
            case "variabel", "variable": return .variable
            case "aktiv", "active": return .active
            case "kursiv", "italic": return .italic
            case "mono": return .monospaced
            case "favorit", "favorite": return .favorite
            default: throw RuleSyntaxError(errorDescription: "Unbekannt: ist:\(value)")
            }
        default: return .text(w)
        }
    }
}
