import FontAnalysis
import FontManagerCore
import FontStore
import SwiftUI

/// Wonach sich die Farbe einer Familie richtet. Gilt überall: Kacheln, Liste, Vorschau.
enum ColorMode: String, CaseIterable {
    case form = "stil", foundry = "foundry", gradient = "verlauf", folder = "ordner", sets = "sets", mixed = "bunt", none = "ohne"
    var title: String {
        switch self { case .form: "Stil"; case .foundry: "Type-Foundry"; case .gradient: "Verlauf"; case .folder: "Ordner"; case .sets: "Sets"; case .mixed: "Bunt"; case .none: "Ohne Farbe" }
    }
    var text: String {
        switch self {
        case .form: "Farbton nach Stil, Helligkeit nach Breite: schmal dunkel, breit hell"
        case .foundry: "Jede Type-Foundry hat ihre eigene Farbe"
        case .gradient: "Von A bis Z einmal durch den Farbkreis"
        case .folder: "Jeder Ordner hat seine Farbe"
        case .sets: "Nur was in einem Set liegt, trägt dessen Farbe"
        case .mixed: "Jede Familie hat ihre eigene Farbe, ohne Bedeutung"
        case .none: "Alles grau, nur die Schrift zählt"
        }
    }
}

extension Palette {
    typealias Pair = (Color, Color)

    /// Farbe aus Helligkeit, Buntheit und Farbton (OKLCH), damit verschiedene Töne gleich hell wirken
    static func oklch(_ l: Double, _ c: Double, _ h: Double) -> Color {
        let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
        let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3), y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3), z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        func s(_ v: Double) -> Double { let v = min(max(v, 0), 1); return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return Color(.sRGB, red: s(4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z), green: s(-1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z), blue: s(-0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z))
    }

    /// Fünf Stufen eines Farbtons, von dunkel nach hell, mit passender Schriftfarbe
    static func ramp(_ hue: Double, _ chroma: Double) -> [Pair] {
        [(0.33, 0.75), (0.48, 1), (0.63, 1), (0.78, 0.78), (0.89, 0.42)].map { l, k in
            (oklch(l, chroma * k, hue), l < 0.6 ? oklch(0.94, min(chroma, 0.06), hue) : l < 0.7 ? oklch(0.99, 0.01, hue) : oklch(0.3, min(chroma, 0.11), hue))
        }
    }
    /// Stil mit Namen und Farbstufen, in der Reihenfolge der Legende
    static let forms: [(String, [Pair])] = [("Sans Serif", ramp(262, 0.19)), ("Serif", ramp(18, 0.18)), ("Slab Serif", ramp(62, 0.14)), ("Mono", ramp(158, 0.12)), ("Schreibschrift", ramp(312, 0.17)), ("Nicht eingeordnet", ramp(90, 0.008))]
    static func form(_ form: FaceForm?, mono: Bool) -> Pair {
        let i = switch form?.form { case .sans: mono ? 3 : 0; case .serif: mono ? 3 : 1; case .slab: mono ? 3 : 2; case .script: 4; default: 5 }
        guard let w = form?.metrics?.width else { return forms[i].1[3] }
        return forms[i].1[w < 0.8 ? 0 : w < 0.95 ? 1 : w < 1.05 ? 2 : w < 1.2 ? 3 : 4]
    }
    static func gradient(_ part: Double) -> Pair {
        let h = 18 + part * 330
        return (oklch(0.8, 0.125, h), oklch(0.31, 0.09, h))
    }
    /// Die zwölf größten Foundries bekommen die kräftigen Farben, alle weiteren zarte Töne, die sich vom Nachbarn unterscheiden
    static func foundry(_ i: Int) -> Pair {
        if i < tiles.count { return tiles[i] }
        let h = (Double(i) * 137.5).truncatingRemainder(dividingBy: 360)
        return (oklch(0.86, 0.06, h), oklch(0.3, 0.08, h))
    }
    /// Farben der Sets als Kachel
    static func set(_ id: Int64) -> Pair {
        let c = [0xFFBE98, 0xD8D1C3, 0xBFE3AC, 0xF9B4CE, 0xC2B2F7, 0xF7DE5A][Int(id % 6)]
        return (UI.dynamic(c, c), UI.dynamic(0x1A1A1B, 0x1A1A1B))
    }
}

extension AppModel {
    /// Grund- und Schriftfarbe einer Familie im gewählten System
    func tone(_ family: String) -> Palette.Pair { tones[family] ?? (colorMode == .mixed ? Palette.tile(family) : Palette.plain) }

    /// Ordner direkt unter den Wurzeln, in fester Reihenfolge, für Farben und Legende
    private var colorFolders: [FolderNode] { folderTree.flatMap { $0.children.isEmpty ? [$0] : $0.children } }

    func familyFoundry(_ family: String) -> String { catalog.foundries[family] ?? "" }

    /// Foundries nach Zahl der Familien, die größten zuerst. Die Stelle bestimmt die Farbe
    private var foundriesBySize: [String] {
        catalog.foundries.values.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    func refreshTones() {
        var out: [String: Palette.Pair] = [:]
        let names = catalog.byFamily.keys
        switch colorMode {
        case .none, .mixed: break
        case .form: for n in names { out[n] = Palette.form(catalog.forms[n], mono: faces(n).contains(where: \.mono)) }
        case .foundry:
            let tone = Dictionary(uniqueKeysWithValues: foundriesBySize.enumerated().map { ($1, Palette.foundry($0)) })
            for n in names { out[n] = tone[familyFoundry(n)] ?? Palette.plain }
        case .gradient:
            let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for (i, n) in sorted.enumerated() { out[n] = Palette.gradient(Double(i) / Double(max(1, sorted.count))) }
        case .folder:
            for (i, f) in colorFolders.enumerated() { for face in catalog.faces(inFolder: f.path) where out[face.family] == nil { out[face.family] = Palette.tiles[i % Palette.tiles.count] } }
        case .sets:
            for s in catalog.sets.sorted(by: { $0.position < $1.position }) { for k in catalog.keys(inSet: s.id) { for f in catalog.faces(for: k) where out[f.family] == nil { out[f.family] = Palette.set(s.id) } } }
        }
        tones = out
    }

    var legend: [(String, [Color])] {
        switch colorMode {
        case .form: return Palette.forms.map { ($0.0, $0.1.map(\.0)) }
        case .foundry: return foundriesBySize.prefix(12).enumerated().map { ($1, [Palette.foundry($0).0]) }
        case .folder: return colorFolders.prefix(12).enumerated().map { ($1.name, [Palette.tiles[$0].0]) }
        case .sets: return catalog.sets.sorted { $0.position < $1.position }.map { ($0.name, [Palette.set($0.id).0]) }
        default: return []
        }
    }
}

/// Farbe einer Familie als kleines Feld vor dem Namen
struct ToneMark: View {
    @Environment(AppModel.self) private var model
    let family: String
    var body: some View {
        if model.colorMode != .none { RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(model.tone(family).0).frame(width: 12, height: 12).accessibilityHidden(true) }
    }
}

/// Ein Knopf für die Farben, an jeder Stelle derselbe: Liste, Kacheln und Vorschau
struct ColorButton: View {
    @Environment(AppModel.self) private var model
    @State private var shown = false
    private func swatches(_ m: ColorMode) -> [Color] {
        switch m {
        case .form: [0, 1, 2, 3].map { Palette.forms[$0].1[$0 == 2 ? 3 : 2].0 }
        case .foundry: [1, 4, 8, 10].map { Palette.tiles[$0].0 }
        case .gradient: [0.0, 0.25, 0.5, 0.75].map { Palette.gradient($0).0 }
        case .folder: [1, 3, 2, 7].map { Palette.tiles[$0].0 }
        case .sets: [Int64(0), 2, 3, 4].map { Palette.set($0).0 }
        case .mixed: [0, 8, 10, 11].map { Palette.tiles[$0].0 }
        case .none: [0.1, 0.16, 0.22, 0.28].map { Color.primary.opacity($0) }
        }
    }
    var body: some View {
        Button("Farbe", systemImage: "paintpalette") { shown.toggle() }.buttonStyle(FlatButton(shape: .round, inverse: shown)).help("Farben wählen (⇧⌘C schaltet sie an und aus)")
            .accessibilityValue(model.colorMode.title)
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ColorMode.allCases, id: \.self) { m in
                        let on = model.colorMode == m
                        Button { model.colorMode = m } label: {
                            HStack(spacing: 12) {
                                HStack(spacing: 2) { ForEach(Array(swatches(m).enumerated()), id: \.offset) { RoundedRectangle(cornerRadius: 3).fill($1).frame(width: 10, height: 24) } }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.title).font(.system(size: 13, weight: .medium))
                                    Text(m.text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(UI.active).opacity(on ? 1 : 0)
                            }.padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(RowButton()).accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if !model.legend.isEmpty {
                        Hairline().padding(.horizontal, 12).padding(.vertical, 8)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(Array(model.legend.enumerated()), id: \.offset) { _, l in
                                HStack(spacing: 7) {
                                    HStack(spacing: 0) { ForEach(Array(l.1.enumerated()), id: \.offset) { Rectangle().fill($1).frame(width: l.1.count > 1 ? 7 : 12, height: 12) } }.clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                                    Text(l.0).font(.system(size: 11.5)).lineLimit(1)
                                }
                            }
                        }.padding(.horizontal, 12).padding(.bottom, 6)
                    }
                }.padding(10).frame(width: 340)
            }
    }
}
