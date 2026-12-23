import FontAnalysis
import FontStore
import SwiftUI

/// Ein Filter zum Anklicken. Was sich gegenseitig ausschließt (Serif oder Sans), wird mit ODER verknüpft, alles andere mit UND.
struct FilterOption: Hashable, Identifiable {
    enum Group: String, CaseIterable { case form = "Stil", style = "Klasse", weight = "Strichstärke", shape = "Form", variable = "Variable", feature = "OpenType", size = "Umfang", source = "Quelle", status = "Status" }
    var id: String { "\(group.rawValue).\(label)" }
    let group: Group, label: String, rule: Rule
    /// Optionen derselben Dimension sind Alternativen
    var dimension: String
    var help = ""

    init(_ g: Group, _ label: String, _ rule: Rule, dimension: String? = nil, help: String = "") {
        group = g; self.label = label; self.rule = rule; self.help = help
        self.dimension = dimension ?? ([.form, .style, .weight, .size, .source].contains(g) ? g.rawValue : label)
    }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static let all: [FilterOption] = [
        .init(.form, "Serif", .form(.serif)), .init(.form, "Slab Serif", .form(.slab)), .init(.form, "Sans Serif", .form(.sans)), .init(.form, "Mono", .monospaced),
        .init(.form, "Schreibschrift", .form(.script)), .init(.form, "Nicht eingeordnet", .form(.unclear), help: "Symbole, Zierschriften und alles, woran sich nichts messen lässt"),
    ] + StyleClass.allCases.filter { $0 != .monospace }.map { .init(.style, $0.label, .style($0), help: "Automatischer Vorschlag oder deine Festlegung") } + [
        .init(.style, "Unsicher", .style(nil), help: "Unter 60 % Sicherheit. Mit Rechtsklick auf die Familie legst du die Klasse selbst fest"),
        .init(.weight, "Fein", .weight(1, 249), help: "Strichstärke bis 249"), .init(.weight, "Leicht", .weight(250, 349), help: "250 bis 349"), .init(.weight, "Normal", .weight(350, 449), help: "350 bis 449"),
        .init(.weight, "Medium", .weight(450, 649), help: "450 bis 649"), .init(.weight, "Fett", .weight(650, 799), help: "650 bis 799"), .init(.weight, "Schwarz", .weight(800, 1000), help: "Ab 800"),
        .init(.shape, "Kursiv", .italic),
        .init(.shape, "Schmal", .trait(.narrow), dimension: "Breite"), .init(.shape, "Breit", .trait(.wide), dimension: "Breite"),
        .init(.shape, "Hoher Kontrast", .trait(.highContrast), dimension: "Kontrast", help: "Dicke und dünne Striche unterscheiden sich mindestens um das Dreifache"),
        .init(.shape, "Gleichmäßiger Strich", .trait(.lowContrast), dimension: "Kontrast"),
        .init(.shape, "Große x-Höhe", .trait(.tallX), dimension: "x-Höhe", help: "Kleinbuchstaben sind hoch im Verhältnis zu den Versalien"), .init(.shape, "Kleine x-Höhe", .trait(.smallX), dimension: "x-Höhe"),
        .init(.variable, "Variable", .variable), .init(.variable, "Achse Strichstärke", .axis("wght")), .init(.variable, "Achse Breite", .axis("wdth")),
        .init(.variable, "Achse Neigung", .any([.axis("slnt"), .axis("ital")])), .init(.variable, "Optische Größe", .axis("opsz")),
        .init(.feature, "Kapitälchen", .feature("smcp")), .init(.feature, "Mediävalziffern", .feature("onum")), .init(.feature, "Tabellenziffern", .feature("tnum")),
        .init(.feature, "Brüche", .feature("frac")), .init(.feature, "Stilvarianten", .any([.feature("ss01"), .feature("salt")])),
        .init(.size, "Einzelschnitt", .styles(1, 1)), .init(.size, "2 bis 7 Schnitte", .styles(2, 7)), .init(.size, "8 bis 17", .styles(8, 17)), .init(.size, "Ab 18", .styles(18, 9999)),
        .init(.source, "Eigene", .kind(.own)), .init(.source, "Google", .kind(.google)), .init(.source, "Adobe", .kind(.adobe)), .init(.source, "Installiert", .kind(.installed)),
        .init(.status, "Aktiv", .active), .init(.status, "Favoriten", .favorite),
    ]

    static func rule(_ chosen: Set<FilterOption>) -> Rule {
        .all(Dictionary(grouping: chosen.sorted { $0.id < $1.id }, by: \.dimension).values.map { $0.count == 1 ? $0[0].rule : .any($0.map(\.rule)) })
    }
    static func counts(_ c: Catalog) -> [FilterOption: Int] {
        Dictionary(uniqueKeysWithValues: all.map { o in (o, Set(c.match(o.rule).map(\.family)).count) })
    }
}

/// Knopf in der Werkzeugzeile: klappt die Filter auf und zeigt, wie viele gesetzt sind
struct FilterButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Button { withAnimation(calm ? nil : .snappy(duration: 0.25)) { model.filtersOpen.toggle() } } label: {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal.decrease")
                Text("Filter")
                if !model.filters.isEmpty { Text("\(model.filters.count)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.white).frame(minWidth: 18, minHeight: 18).background(Circle().fill(UI.active)).padding(.trailing, -5) }
            }
        }.buttonStyle(FlatButton(inverse: model.filtersOpen)).help(model.filtersOpen ? "Filter einklappen (⇧⌘F)" : "Filter ausklappen (⇧⌘F)")
            .accessibilityValue(model.filters.isEmpty ? "keiner gesetzt" : "\(model.filters.count) gesetzt")
    }
}

/// Gesetzte Filter als Kapseln, solange die Auswahl eingeklappt ist
struct FilterChips: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Flow {
            ForEach(FilterOption.all.filter(model.filters.contains)) { o in
                Button { model.filters.remove(o) } label: { HStack(spacing: 6) { Text(o.label); Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.7) } }
                    .buttonStyle(FlatButton(on: true, size: 26)).help("Filter „\(o.label)“ entfernen").accessibilityLabel("Filter \(o.label) entfernen")
            }
            Button("Alle löschen") { model.filters = [] }.buttonStyle(FlatButton(quiet: true, size: 26))
        }
    }
}

struct FilterPanel: View {
    @Environment(AppModel.self) private var model

    /// Die Beschriftung zeigt, was der Filter meint
    private func font(_ o: FilterOption) -> Font {
        switch o.label {
        case "Serif": .system(size: 13, weight: .medium, design: .serif)
        case "Mono": .system(size: 12, weight: .medium, design: .monospaced)
        case "Fein": .system(size: 13, weight: .thin)
        case "Leicht": .system(size: 13, weight: .light)
        case "Normal": .system(size: 13, weight: .regular)
        case "Fett": .system(size: 13, weight: .bold)
        case "Schwarz": .system(size: 13, weight: .black)
        case "Kursiv": .system(size: 13, weight: .medium).italic()
        default: .system(size: 13, weight: .medium)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Eine Zeile je Gruppe: links wofür, rechts die Wahl. So bleibt darunter Platz für die Liste
            VStack(alignment: .leading, spacing: 0) {
                ForEach(FilterOption.Group.allCases, id: \.self) { g in
                    // Was es in der Bibliothek nicht gibt, steht auch nicht zur Wahl
                    let options = FilterOption.all.filter { $0.group == g && ((model.filterCounts[$0] ?? 0) > 0 || model.filters.contains($0) || g == .status) }
                    if options.count > 1 {
                        if g != .form { Hairline() }
                        HStack(alignment: .top, spacing: 12) {
                            Text(g.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 84, height: 24, alignment: .leading).accessibilityAddTraits(.isHeader)
                            Flow(spacing: 4) {
                                ForEach(options) { o in
                                    let on = model.filters.contains(o), n = model.filterCounts[o] ?? 0
                                    Button { if on { model.filters.remove(o) } else { model.filters.insert(o) } } label: {
                                        HStack(spacing: 6) { Text(o.label).font(font(o)); Text(n.formatted()).font(.system(size: 11)).monospacedDigit().opacity(0.5) }
                                    }.buttonStyle(FlatButton(on: on, size: 24)).help(o.help.isEmpty ? UI.count(n, "Familie", "Familien") : "\(o.help). \(UI.count(n, "Familie", "Familien"))")
                                        .accessibilityLabel("\(o.label), \(UI.count(n, "Familie", "Familien"))").accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 6)
                    }
                }
            }
            if !model.filters.isEmpty { Button("Alle löschen") { model.filters = [] }.buttonStyle(FlatButton(quiet: true, size: 28)).padding(.top, 12).padding(.leading, -11) }
        }
        .padding(.horizontal, 18).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: UI.card, style: .continuous).fill(Color.primary.opacity(0.035)))
    }
}
