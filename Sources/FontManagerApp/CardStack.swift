import FontActivation
import FontManagerCore
import FontPreview
import FontStore
import SwiftUI

/// Vorläufige Arbeitsansicht bis zur fertigen Oberfläche (Phase 4): jede Familie als Karteikarte mit Reiter,
/// in ihrer eigenen Schrift gesetzt und mit einem Schalter zum Aktivieren. Ein Klick klappt die Karte auf und zeigt die Schnitte.
struct CardStack: View {
    @Environment(AppModel.self) private var model
    @AppStorage("probetext") private var sample = ""
    @AppStorage("probegroesse") private var size = 34.0
    @State private var open: String?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Pfeiltasten gehen von Karte zu Karte
    private func move(_ d: Int) -> KeyPress.Result {
        guard !model.rows.isEmpty else { return .ignored }
        let i = open.flatMap { o in model.rows.firstIndex { $0.name == o } }
        let n = i.map { min(max($0 + d, 0), model.rows.count - 1) } ?? 0
        model.selection = [model.rows[n].name]
        return .handled
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Probetext eingeben", text: $sample).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    .help("Steht auf allen Karten. Leer: Name der Familie")
                Image(systemName: "textformat.size").accessibilityHidden(true)
                Slider(value: $size, in: 18...72) { Text("Schriftgröße") }.labelsHidden().frame(width: 140)
                Text("\(Int(size)) pt").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Text("\(model.rows.count) \(model.rows.count == 1 ? "Familie" : "Familien") · \(model.rows.filter { $0.active > 0 }.count) aktiv").foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.bottom, 10)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: -10) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, row in
                            Card(row: row, color: Palette.color(i), sample: sample, size: size, open: open == row.name) {
                                withAnimation(calm ? nil : .snappy(duration: 0.25)) { open = open == row.name ? nil : row.name }
                                model.selection = open.map { [$0] } ?? []
                                focused = true
                            }.id(row.name)
                        }
                    }.padding(.horizontal, 16).padding(.bottom, 24)
                }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) { model.selection = []; return .handled }
                .onKeyPress(.space) {
                    guard let r = model.rows.first(where: { $0.name == open }) else { return .ignored }
                    if r.active > 0 { model.deactivate([.family(r.name)]) } else { model.activate([.family(r.name)], .session) }
                    return .handled
                }
                .onChange(of: open) { _, n in if let n { withAnimation(calm ? nil : .default) { scroll.scrollTo(n, anchor: .top) } } }
            }
        }
        .background(Color(white: 0.09))
        .onChange(of: model.selection) { _, s in if s.count != 1 || !s.contains(open ?? "") { open = s.count == 1 ? s.first : nil } }
    }
}

enum Palette {
    // Gedeckte, kräftige Farben wie im Vorbild; Gelb und Orange tragen dunkle Schrift
    static let colors: [(Color, Bool)] = [
        (Color(red: 0.47, green: 0.07, blue: 0.27), false), (Color(red: 0.91, green: 0.38, blue: 0.13), true),
        (Color(red: 0.05, green: 0.47, blue: 0.40), false), (Color(red: 0.84, green: 0.16, blue: 0.16), false),
        (Color(red: 0.42, green: 0.15, blue: 0.55), false), (Color(red: 0.12, green: 0.31, blue: 0.82), false),
        (Color(red: 0.75, green: 0.24, blue: 0.47), false), (Color(red: 0.98, green: 0.86, blue: 0.20), true),
    ]
    static func color(_ i: Int) -> (Color, Bool) { colors[i % colors.count] }
}

/// Reiter mit schrägen, gerundeten Flanken
struct TabShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let s = min(r.height * 0.9, 26.0)
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX + s, y: r.minY), control1: CGPoint(x: r.minX + s * 0.5, y: r.maxY), control2: CGPoint(x: r.minX + s * 0.45, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY), control1: CGPoint(x: r.maxX - s * 0.45, y: r.minY), control2: CGPoint(x: r.maxX - s * 0.5, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct Card: View {
    @Environment(AppModel.self) private var model
    let row: FamilyRow
    let color: (Color, Bool)
    let sample: String
    let size: Double
    let open: Bool
    let toggleOpen: () -> Void
    @State private var details = false

    private var ink: Color { color.1 ? .black : .white }
    private var faces: [CatalogFace] { model.catalog.faces(for: .family(row.name)).filter { !$0.format.isWebFont } }

    var body: some View {
        let faces = faces
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(row.name).font(.system(size: 15, weight: .medium, design: .serif)).foregroundStyle(ink).lineLimit(1)
                    .padding(.horizontal, 34).padding(.top, 7).padding(.bottom, 5)
                    .background(TabShape().fill(color.0))
                    .contentShape(Rectangle()).onTapGesture(perform: toggleOpen)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.name), \(row.styles) \(row.styles == 1 ? "Schnitt" : "Schnitte"), \(row.active) aktiv")
                    .accessibilityHint(open ? "Klappt die Karte zu" : "Klappt die Karte auf")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, toggleOpen)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 14) {
                    Specimen(face: Specimen.regular(faces), text: sample.isEmpty ? row.name : sample, size: size, ink: ink).accessibilityHidden(true)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(row.styles) \(row.styles == 1 ? "Schnitt" : "Schnitte") · \(row.source)").font(.system(size: 12, design: .monospaced))
                        if !row.tags.isEmpty { Text(row.tags).font(.system(size: 12, design: .monospaced)).lineLimit(1) }
                    }.foregroundStyle(ink.opacity(0.9))
                    HeartButton(names: faces.map(\.psName), what: row.name, ink: ink, size: 20)
                    Switch(label: row.name, on: row.active > 0, partial: row.active > 0 && row.active < row.styles, ink: ink) { on in
                        on ? model.activate([.family(row.name)], .session) : model.deactivate([.family(row.name)])
                    }.help("Temporär aktivieren, bis zum Abmelden. Rechtsklick: dauerhaft")
                    Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 180 : 0)).foregroundStyle(ink.opacity(0.9)).accessibilityHidden(true)
                }
                .contentShape(Rectangle()).onTapGesture(perform: toggleOpen)
                if open {
                    Rectangle().fill(ink.opacity(0.25)).frame(height: 1)
                    let names = Dictionary(grouping: faces, by: \.psName)
                    ForEach(faces) { f in FaceLine(face: f, ink: ink, folder: (names[f.psName]?.count ?? 1) > 1) }
                    TagChips(family: row.name, ink: ink)
                    HStack {
                        Button("Vorschau und Glyphen …", systemImage: "character.magnify") { details = true }
                        Menu("Zu Set", systemImage: "rectangle.stack.badge.plus") {
                            if !model.catalog.sets.contains(where: { !$0.isSmart }) { Text("Noch kein Set. Links unter „Sets“ anlegen.") }
                            ForEach(model.catalog.sets.filter { !$0.isSmart }) { s in
                                Button(s.name) { let k = [FontKey.family(row.name)]; model.edit { try $0.add(k, toSet: s.id) } }
                            }
                        }.fixedSize()
                        TagField(family: row.name)
                        Spacer()
                        if faces.contains(where: { $0.kind == .adobe }) { Button("Bei Adobe Fonts zeigen") { model.openAdobeFonts(row.name) } }
                    }.padding(.top, 4)
                }
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 6).fill(color.0))
        }
        .contextMenu {
            Button("Temporär aktivieren") { model.activate([.family(row.name)], .session) }
            Button("Dauerhaft aktivieren") { model.activate([.family(row.name)], .persistent) }
            Button("Deaktivieren") { model.deactivate([.family(row.name)]) }
            Divider()
            Button("Favorit an oder aus") { model.toggleFavorite(faces.map(\.psName)) }
            if let f = faces.first { Button("Im Finder zeigen") { model.reveal(f.path) } }
        }
        .sheet(isPresented: $details) { DetailSheet(family: row.name) }
    }
}

/// Die Familie in ihrer eigenen Schrift, direkt aus der Datei, ohne sie zu aktivieren
struct Specimen: View {
    let face: CatalogFace?
    let text: String
    let size: Double
    let ink: Color

    static func regular(_ faces: [CatalogFace]) -> CatalogFace? {
        faces.filter(\.usable).min { a, b in (a.italic ? 1000 : 0) + abs(a.weight - 400) < (b.italic ? 1000 : 0) + abs(b.weight - 400) }
    }

    var body: some View {
        if let face, let font = FontCache.font(face, size) {
            Text(text).font(Font(font)).foregroundStyle(ink).lineLimit(1).truncationMode(.tail)
        } else {
            Text(text).font(.system(size: size * 0.6)).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
        }
    }
}

/// Schriften aus Dateien sind teuer zu öffnen; einmal geöffnet bleiben sie im Speicher, bis er knapp wird
enum FontCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, CTFont>()
    static func font(_ face: CatalogFace, _ size: Double) -> CTFont? {
        let key = "\(face.path)#\(face.index)" as NSString
        let base: CTFont
        if let c = cache.object(forKey: key) { base = c } else {
            guard let h = try? FontHandle(path: face.path, index: face.index, size: 48) else { return nil }
            cache.setObject(h.font, forKey: key)
            base = h.font
        }
        return CTFontCreateCopyWithAttributes(base, size, nil, nil)
    }
}

struct FaceLine: View {
    @Environment(AppModel.self) private var model
    let face: CatalogFace
    let ink: Color
    /// Denselben Schnitt gibt es mehrfach: dann den Ordner dazuschreiben
    var folder = false
    @State private var state = FontState.off

    var body: some View {
        HStack(spacing: 12) {
            Specimen(face: face, text: face.style, size: 22, ink: ink).frame(minWidth: 200, alignment: .leading)
            Text("\(face.version.description) · \(face.format.rawValue) · \(face.kind.label)" + (folder ? " · " + ((face.path as NSString).deletingLastPathComponent as NSString).lastPathComponent : ""))
                .lineLimit(1).truncationMode(.middle)
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(ink.opacity(0.9))
            Spacer()
            Text(label).font(.system(size: 12, design: .monospaced)).foregroundStyle(ink.opacity(0.9))
            HeartButton(names: [face.psName], what: face.fullName, ink: ink, size: 16)
            Switch(label: face.fullName, on: state != .off && state != .disabled, partial: false, ink: ink, small: true) { on in
                on ? model.activate([.face(face.psName)], .session) : model.deactivate([.face(face.psName)])
            }
        }
        .help(face.path)
        .task(id: model.catalog.activePaths) { if let m = model.manager { state = await m.state(of: face) } }
        .contextMenu {
            Button("Dauerhaft aktivieren") { model.activate([.face(face.psName)], .persistent) }
            Button("Genau diese Datei aktivieren") { model.activate(file: face.path, .session) }
            Button("Diese Datei künftig bevorzugen") { model.prefer(face.path) }
            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: face.path)]) }
        }
    }

    private var label: String {
        switch state { case .off: "aus"; case .session: "temporär"; case .persistent: "dauerhaft"; case .system: "an"; case .disabled: "ausgeschaltet" }
    }
}

/// Großer Schalter in der Farbe der Karte. Halb gefüllt, wenn nur ein Teil der Familie aktiv ist.
struct Switch: View {
    /// Wofür der Schalter steht, für VoiceOver
    let label: String
    let on: Bool
    let partial: Bool
    let ink: Color
    var small = false
    let change: @MainActor (Bool) -> Void

    var body: some View {
        let w: CGFloat = small ? 34 : 46, h: CGFloat = small ? 18 : 24
        Button { change(!on) } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? ink : Color.clear).overlay(Capsule().strokeBorder(ink.opacity(on ? 1 : 0.85), lineWidth: 1.5))
                Circle().fill(on ? (ink == .white ? Color.black : Color.white) : ink.opacity(0.85)).padding(on ? 3 : 4)
                    .overlay { if partial { Circle().fill(ink.opacity(0.5)).padding(7) } }
            }.frame(width: w, height: h).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(partial ? "\(label), teilweise aktiv" : "\(label) aktiv", isOn: Binding(get: { on }, set: { v in change(v) }))
        }
    }
}

/// Herz für einen Schnitt oder eine ganze Familie. Blass gefüllt, wenn nur ein Teil der Familie Favorit ist.
struct HeartButton: View {
    @Environment(AppModel.self) private var model
    let names: [String]
    let what: String
    var ink = Color.primary
    var size = 16.0
    var body: some View {
        let n = Set(names), have = n.intersection(model.catalog.favorites).count, all = have == n.count && have > 0
        Button { model.toggleFavorite(names) } label: {
            Image(systemName: have > 0 ? "heart.fill" : "heart").font(.system(size: size)).foregroundStyle(ink.opacity(have > 0 && !all ? 0.55 : 1))
                .frame(width: size + 10, height: size + 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(all ? "Aus den Favoriten nehmen" : have > 0 ? "\(have) von \(n.count) Schnitten sind Favoriten. Klick nimmt alle dazu" : "Zu den Favoriten")
        .accessibilityLabel("Favorit: \(what)")
        .accessibilityValue(all ? "ja" : have > 0 ? "\(have) von \(n.count) Schnitten" : "nein")
    }
}

/// Tags der Familie, jeweils mit Knopf zum Entfernen
struct TagChips: View {
    @Environment(AppModel.self) private var model
    let family: String, ink: Color
    var body: some View {
        let ids = model.catalog.assignments[.family(family)] ?? []
        let tags = model.catalog.tags.filter { ids.contains($0.id) }
        if !tags.isEmpty {
            HStack(spacing: 6) {
                ForEach(tags) { t in
                    Button { let k = [FontKey.family(family)]; model.edit { try $0.untag(k, t.name) } } label: {
                        Label(t.name, systemImage: "xmark").labelStyle(.titleAndIcon).font(.system(size: 12)).foregroundStyle(ink)
                            .padding(.horizontal, 10).padding(.vertical, 4).overlay(Capsule().stroke(ink.opacity(0.85)))
                    }.buttonStyle(.plain).help("Tag „\(t.name)“ entfernen").accessibilityLabel("Tag \(t.name) entfernen")
                }
            }
        }
    }
}

struct TagField: View {
    @Environment(AppModel.self) private var model
    let family: String
    @State private var tag = ""
    var body: some View {
        HStack(spacing: 4) {
            TextField("Neuer Tag", text: $tag).textFieldStyle(.roundedBorder).frame(width: 120)
                .onSubmit { add() }
            Button("Taggen", action: add).disabled(tag.isEmpty)
        }
    }
    private func add() {
        let t = tag, k = [FontKey.family(family)]
        model.edit { try $0.tag(k, with: [t]) }
        tag = ""
    }
}

struct DetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let family: String
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(family).font(.title2)
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            DetailView()
        }.frame(width: 900, height: 720)
    }
}
