import AppKit
import FontActivation
import FontManagerCore
import FontPreview
import FontStore
import SwiftUI

enum DetailTab: String, CaseIterable { case styles = "Schnitte", text = "Text", glyphs = "Glyphen", details = "Details" }

/// Detailspalte rechts für die gewählte Familie: oben Name und Zustand, darunter Schnitte, Mengentext oder Glyphen
struct DetailView: View {
    static let width: CGFloat = 372
    @Environment(AppModel.self) private var model
    let family: String
    @State private var faceID: Int64?
    @State private var states: [FontState] = []
    @State private var menu = false
    /// Von dieser Seite schiebt sich der nächste Reiter herein
    @State private var edge = Edge.trailing
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Aus, bis zum Abmelden oder dauerhaft; nil, wenn die Schnitte verschieden stehen
    private var mode: ActivationMode? {
        let s = Set(states.map { s -> ActivationMode in switch s { case .off, .disabled: .off; case .session: .session; case .persistent, .system: .persistent } })
        return s.count == 1 ? s.first : nil
    }

    var body: some View {
        let styles = model.styles(family), faces = styles.map(\.face)
        let face = faces.first { $0.id == faceID } ?? Specimen.regular(faces)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    Button("Schließen", systemImage: "xmark") { model.selection = [] }.buttonStyle(FlatButton(shape: .round, quiet: true)).help("Schließen (Esc oder noch einmal auf die Schrift klicken)")
                    Spacer()
                    Button("Groß ansehen", systemImage: "arrow.up.left.and.arrow.down.right") { model.open(family) }.buttonStyle(FlatButton(shape: .round, quiet: true)).help("Groß ansehen mit Übersicht und Playground (Doppelklick auf die Schrift oder ⌘↩)")
                    HeartButton(names: faces.map(\.psName), what: family, size: UI.control)
                    Button("Weitere Aktionen", systemImage: "ellipsis") { menu = true }.buttonStyle(FlatButton(shape: .round, quiet: true, inverse: menu))
                        .popover(isPresented: $menu, arrowEdge: .bottom) { ActionMenu(family: family) { menu = false } }
                }.frame(height: TopBar.height).padding(.horizontal, -6).padding(.bottom, -14)
                VStack(alignment: .leading, spacing: 5) {
                    FamilyName.text(family).font(.system(size: 19, weight: .semibold)).lineLimit(2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    Text(info(model.faces(family))).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                ActivationButtons(family: family, mode: mode, on: states.filter { $0 != .off && $0 != .disabled }.count, all: states.count)
                SetLine(family: family)
                TagLine(family: family)
            }.padding(.horizontal, 18).padding(.bottom, 18)
            PillTabs(options: DetailTab.allCases.map { ($0, $0.rawValue) }, value: model.tab, stretch: true, pick: pick)
                .padding(.horizontal, 18).padding(.bottom, 10)
            Hairline()
            ZStack(alignment: .top) {
                if model.tab == .styles {
                    ScrollView { LazyVStack(spacing: 0) { ForEach(styles) { FaceLine(style: $0, compact: true) } }.padding(10) }.softEdges(10, 24).transition(.push(from: edge))
                } else if let face, let handle = try? FontHandle(path: face.path, index: face.index) {
                    VStack(spacing: 8) {
                        Choice(name: "Schnitt", value: face.style) { ForEach(faces) { f in Button(f.style) { faceID = f.id } } }.padding(.horizontal, 18).padding(.top, 14)
                        switch model.tab {
                        case .text: TextPreview(handle: handle, psName: face.psName)
                        case .glyphs: GlyphView(handle: handle).id(face.id)
                        case .details: FontDetailsView(handle: handle, face: face, compact: true).id(face.id)
                        case .styles: EmptyView()
                        }
                    }.id(model.tab).transition(.push(from: edge))
                } else { Text("Vorschau nicht möglich").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            // Zwei Finger nach links oder rechts blättern durch die Reiter
            .swipeTabs(DetailTab.allCases, model.tab, pick)
        }
        .frame(maxHeight: .infinity, alignment: .top).background(UI.panel, ignoresSafeAreaEdges: [])
        .overlay(alignment: .leading) { Rectangle().fill(UI.line).frame(width: 1) }
        .task(id: StateKey(family: family, active: model.catalog.activePaths)) {
            var s: [FontState] = []
            if let m = model.manager { for f in faces { s.append(await m.state(of: f)) } }
            states = s
        }
        .onChange(of: family) { faceID = nil }
    }

    private func pick(_ t: DetailTab) {
        let all = DetailTab.allCases
        edge = all.firstIndex(of: t)! > all.firstIndex(of: model.tab)! ? .trailing : .leading
        withAnimation(calm ? nil : .snappy(duration: 0.28)) { model.tab = t }
    }

    private struct StateKey: Equatable { let family: String, active: Set<String> }
    private func info(_ faces: [CatalogFace]) -> String {
        let n = Set(faces.map(\.psName)).count, form = model.catalog.forms[family]?.form
        var t: [String] = []
        if let c = model.catalog.style(family)?.sure { t.append(c.label) } else if let form, form != .unclear { t.append(form.label) }
        t.append(UI.count(n, "Schnitt", "Schnitte"))
        if faces.contains(where: { !$0.axes.isEmpty }) { t.append("Variable") }
        return (t + Set(faces.map(\.kind.label)).sorted() + Set(faces.map { $0.format.rawValue.uppercased() }).sorted()).joined(separator: " · ")
    }
}

enum ActivationMode: Hashable { case off, session, persistent }

/// Aktivieren als Handlung: oben der Zustand in Worten, darunter zwei Knöpfe, die sagen, was der Klick bewirkt
struct ActivationButtons: View {
    @Environment(AppModel.self) private var model
    @Environment(\.signal) private var signal
    let family: String, mode: ActivationMode?, on: Int, all: Int
    /// In der Großansicht ohne die Zeile mit dem Zustand
    var bare = false
    private var status: String {
        switch mode {
        case .off?: "Nicht aktiv"; case .session?: "Aktiv bis zum Abmelden"; case .persistent?: "Dauerhaft aktiv"
        case nil: on == 0 ? "Nicht aktiv" : on == all ? "Aktiv, teils dauerhaft" : "\(on) von \(all) Schnitten aktiv"
        }
    }
    var body: some View {
        let keys = [FontKey.family(family)]
        let off = { model.deactivate(keys) }, session = { model.activate(keys, .session) }, always = { model.activate(keys, .persistent) }
        VStack(alignment: .leading, spacing: 10) {
            if !bare {
                HStack(spacing: 7) {
                    Circle().fill(on > 0 ? signal.fill : Color.primary.opacity(0.22)).frame(width: 8, height: 8)
                    Text(status).font(.system(size: 13, weight: .medium)).foregroundStyle(on > 0 ? .primary : .secondary)
                }.accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                switch mode {
                case .session?:
                    Button("Deaktivieren", systemImage: "power", action: off).buttonStyle(FlatButton(wide: !bare))
                    Button("Dauerhaft", systemImage: "pin", action: always).buttonStyle(FlatButton(wide: !bare)).help("Bleibt auch nach dem Abmelden aktiv")
                case .persistent?:
                    Button("Deaktivieren", systemImage: "power", action: off).buttonStyle(FlatButton(wide: !bare))
                    Button("Nur bis Abmelden", systemImage: "pin.slash", action: session).buttonStyle(FlatButton(wide: !bare)).help("Nicht mehr dauerhaft")
                default:
                    Button(on > 0 ? "Alle aktivieren" : "Aktivieren", systemImage: "power", action: session).buttonStyle(FlatButton(on: true, wide: !bare)).help("Bis zum Abmelden (⌘E)")
                    if on > 0 { Button("Deaktivieren", systemImage: "power", action: off).buttonStyle(FlatButton(wide: !bare)) }
                    else { Button("Dauerhaft", systemImage: "pin", action: always).buttonStyle(FlatButton(wide: !bare)).help("Aktivieren und auch nach dem Abmelden aktiv lassen (⇧⌘E)") }
                }
            }
        }
    }
}

/// Sets, in denen die Familie liegt, und der Weg in ein weiteres
struct SetLine: View {
    @Environment(AppModel.self) private var model
    let family: String
    var body: some View {
        let keys = [FontKey.family(family)]
        Flow {
            ForEach(model.sets(of: family)) { s in
                Button { model.edit { try $0.remove(keys, fromSet: s.id) } } label: {
                    HStack(spacing: 7) { SetMark(id: s.id, size: 15); Text(s.name); Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.6) }
                }.buttonStyle(FlatButton(size: 28)).help("Aus dem Set „\(s.name)“ nehmen").accessibilityLabel("Aus dem Set \(s.name) nehmen")
            }
            Menu { SetChoices(keys: keys) } label: { HStack(spacing: 7) { Image(nsImage: SetIcon.image); Text("Zum Set hinzufügen") } }
                .menuStyle(.button).buttonStyle(FlatButton(size: 28)).menuIndicator(.hidden).fixedSize()
        }
    }
}

/// Tags der Familie mit Knopf zum Entfernen, dahinter das Feld für einen neuen
struct TagLine: View {
    @Environment(AppModel.self) private var model
    let family: String
    @State private var tag = ""
    private func add() {
        let t = tag.trimmingCharacters(in: .whitespaces), k = [FontKey.family(family)]
        guard !t.isEmpty else { return }
        model.edit { try $0.tag(k, with: [t]) }
        tag = ""
    }
    var body: some View {
        let ids = model.catalog.assignments[.family(family)] ?? [], tags = model.catalog.tags.filter { ids.contains($0.id) }
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(tags) { t in
                            Button { let k = [FontKey.family(family)]; model.edit { try $0.untag(k, t.name) } } label: {
                                HStack(spacing: 6) { Text(t.name); Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.6) }.font(.system(size: 12))
                            }.buttonStyle(FlatButton(size: 26)).help("Tag „\(t.name)“ entfernen").accessibilityLabel("Tag \(t.name) entfernen")
                        }
                    }
                }.scrollIndicators(.never)
            }
            FlatField(prompt: "Tag hinzufügen", text: $tag, icon: "tag", submit: add)
        }
    }
}

struct TextPreview: View {
    @Environment(AppModel.self) private var model
    let handle: FontHandle, psName: String
    @State private var settings = Self.start
    /// Die Spalte passt genau in die Detailspalte
    private static var start: TextSettings { var s = TextSettings(); s.columnWidth = 310; return s }
    // Vorlage und eigener Text bleiben beim Wechsel der Schrift erhalten
    @AppStorage("vorlage") private var template = "lesetext"
    @AppStorage("text") private var text = ""
    @State private var image: CGImage?
    static let standard: Set<String> = ["kern", "liga", "calt", "clig", "ccmp", "locl", "mark", "mkmk"]

    var body: some View {
        let layout = LayoutTemplate.all.first { $0.id == template } ?? LayoutTemplate.all[0]
        let used = text.isEmpty ? layout.blocks.map(\.text).joined() : text
        let missing = Set(TextLayout(handle, settings).missing(in: used).map { String(used[$0]) }).sorted()
        let axes = handle.axes().filter { !$0.hidden }, instances = handle.instances(), features = handle.features()
        VStack(spacing: 0) {
            // Die Probe steht oben und immer auf Weiß, so wie sie gedruckt wirkt
            ScrollView([.horizontal, .vertical]) { if let image { Image(image, scale: 2, label: Text("Vorschau")).padding(12) } }
                .defaultScrollAnchor(.topLeading)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity).background(.white).clipShape(RoundedRectangle(cornerRadius: UI.radius))
                .overlay(RoundedRectangle(cornerRadius: UI.radius).strokeBorder(UI.line, lineWidth: 1)).padding(.horizontal, 18)
            if !missing.isEmpty {
                Label("Fehlt in dieser Schrift: \(missing.joined(separator: " "))", systemImage: "exclamationmark.triangle").font(.system(size: 12)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 8)
            }
            ScrollView {
                VStack(spacing: 6) {
                    Choice(name: "Vorlage", value: layout.name) { ForEach(LayoutTemplate.all) { t in Button(t.name) { template = t.id } } }
                    FlatField(prompt: "Eigener Text", text: $text)
                    Regler(name: "Größe", value: $settings.size, range: 6...300, unit: " pt")
                    Regler(name: "Zeilenabstand", value: $settings.lineHeight, range: 0.8...2.5, step: 0.05)
                    Regler(name: "Laufweite", value: $settings.tracking, range: -100...300)
                    Regler(name: "Spalte", value: $settings.columnWidth, range: 120...900, step: 10, unit: " pt")
                    ForEach(axes) { a in
                        Regler(name: a.name, value: Binding(get: { settings.axes[a.tag] ?? a.standard }, set: { settings.axes[a.tag] = $0 }),
                               range: a.min...max(a.max, a.min + 0.001), step: a.max - a.min > 20 ? 1 : 0.01)
                    }
                    if !instances.isEmpty {
                        Choice(name: "Instanz", value: instances.first { $0.axes == settings.axes }?.name ?? "Eigene") { ForEach(instances, id: \.self) { i in Button(i.name) { settings.axes = i.axes } } }
                    }
                    Segments(label: "Satz", options: [(.left, "Linksbündig", "text.alignleft"), (.center, "Mittig", "text.aligncenter"), (.right, "Rechtsbündig", "text.alignright"), (.justified, "Blocksatz", "text.justify")],
                             value: settings.alignment, quiet: true) { settings.alignment = $0 }
                    FieldRow(name: "Silbentrennung") { Switch(label: "Silbentrennung", on: settings.hyphenation, small: true) { settings.hyphenation = $0 } }
                    if !features.isEmpty {
                        LazyVGrid(columns: [GridItem](repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                            ForEach(features) { f in
                                let on = (settings.features[f.tag] ?? (Self.standard.contains(f.tag) ? 1 : 0)) == 1
                                Button { settings.features[f.tag] = on ? 0 : 1 } label: { Text(f.tag).font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity) }
                                    .buttonStyle(FeatureButton(on: on)).help(f.name).accessibilityLabel(f.name).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }.padding(.top, 4)
                    }
                    HStack(spacing: 6) {
                        Button("Für diese Schrift merken") {
                            let name = psName, json = (try? JSONEncoder().encode(settings)).map { String(decoding: $0, as: UTF8.self) }
                            model.edit { try $0.saveSetting(name, json) }
                        }.buttonStyle(.flat)
                        Button("Zurücksetzen") { settings = Self.start }.buttonStyle(FlatButton(quiet: true))
                        Spacer()
                    }.padding(.top, 4)
                }.padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            }.softEdges(14, 26).frame(maxHeight: 400)
        }
        .task(id: psName) {
            // Gemerkte Einstellung laden, sonst die bisherige behalten; Achsen und Funktionen gehören zur Schrift
            if let j = try? model.manager?.store.setting(psName), let s = try? JSONDecoder().decode(TextSettings.self, from: Data(j.utf8)) { settings = s }
            else { settings.axes = [:]; settings.features = [:] }
        }
        .task(id: "\(handle.path)|\(psName)|\(template)|\(text)|\(settings)") {
            image = TextLayout(handle, settings).render(layout, customText: text)
        }
    }
}

/// OpenType-Funktion als kleiner Umschalter
struct FeatureButton: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { Pad(on: on, configuration: configuration) }
    struct Pad: View {
        let on: Bool, configuration: Configuration
        @State private var hover = false
        var body: some View {
            let f = Feedback(hover: hover, pressed: configuration.isPressed, on: on)
            configuration.label.foregroundStyle(f.ink).frame(height: 26).background(Capsule().fill(f.fill)).contentShape(Capsule())
                .onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover).animation(.easeOut(duration: 0.12), value: on)
        }
    }
}

/// Glyphen als Raster, nach Art filterbar. Ein Klick wählt ein Zeichen, unten stehen Vorschau und Kopierknöpfe.
struct GlyphView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.signal) private var signal
    let handle: FontHandle
    var large = false
    @State private var glyphs: [Glyph] = []
    @State private var shown: [Glyph] = []
    @State private var loading = true
    @State private var query = ""
    @State private var category = GlyphCategory.all
    @State private var selected: UInt16?

    private var pad: CGFloat { large ? 40 : 18 }
    private var categories: [GlyphCategory] {
        let present = Set(glyphs.map(\.category))
        return GlyphCategory.allCases.filter { $0 == .all || present.contains($0) }
    }
    private func refilter() {
        let base = category == .all ? glyphs : glyphs.filter { $0.category == category }
        shown = FontHandle.search(query, in: base)
    }

    var body: some View {
        let columns = large
            ? [GridItem(.adaptive(minimum: 72, maximum: 92), spacing: 8)]
            : Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                FlatField(prompt: "Zeichen, U+00DF oder Name", text: $query, icon: "magnifyingglass")
                    .frame(maxWidth: large ? 340 : .infinity)
                if large {
                    Text(loading ? "Lese Glyphen …" : UI.count(shown.count, "Glyphe", "Glyphen"))
                        .font(.system(size: 13)).opacity(0.65)
                }
            }.padding(.horizontal, pad)
            if !loading, categories.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(categories, id: \.self) { c in
                            Button(c.rawValue) { category = c }
                                .buttonStyle(FlatButton(on: category == c, size: 26))
                        }
                    }.padding(.horizontal, pad)
                }.scrollIndicators(.never)
            }
            if !large {
                Text(loading ? "Lese Glyphen …" : UI.count(shown.count, "Glyphe", "Glyphen")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, pad)
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: large ? 8 : 4) {
                    ForEach(shown) { g in
                        let on = selected == g.id
                        Button { selected = g.id } label: {
                            GlyphShape(handle: handle, glyph: g.id, color: on ? signal.ink : signal.text)
                                .frame(maxWidth: .infinity).frame(height: large ? 72 : 52)
                        }
                        .buttonStyle(GlyphCell(on: on)).help("\(g.name)  \(g.unicodeText ?? "ohne Unicode")").accessibilityLabel(g.name)
                    }
                }.padding(.horizontal, pad).padding(.bottom, 12)
            }.softEdges(8, 16)
            if let g = glyphs.first(where: { $0.id == selected }) {
                Hairline()
                HStack(spacing: 14) {
                    GlyphShape(handle: handle, glyph: g.id, color: signal.text)
                        .frame(width: large ? 92 : 76, height: large ? 92 : 76)
                        .background(RoundedRectangle(cornerRadius: UI.radius).fill(signal.text.opacity(0.06)))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(g.name) · \(g.unicodeText ?? "ohne Unicode")").font(.system(size: large ? 14 : 12, weight: .medium)).lineLimit(1).textSelection(.enabled)
                        HStack(spacing: 6) {
                            Button("Zeichen") { model.copy(g.character ?? "") }.disabled(g.character == nil).help("Zeichen kopieren")
                            Button("Unicode") { model.copy(g.unicodeText ?? "") }.disabled(g.unicodeText == nil).help("Unicode kopieren")
                            Button("SVG") { model.copy(handle.svg(g.id) ?? "") }.disabled(handle.svg(g.id) == nil).help("Umriss als SVG kopieren")
                        }.buttonStyle(FlatButton(size: 28)).fixedSize()
                        Text(g.character == nil ? "Nur als Umriss kopierbar" : "Klick kopiert").font(.system(size: 11)).opacity(0.65)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, pad).padding(.vertical, 10)
            }
        }
        .task {
            let h = handle
            glyphs = await Task.detached { h.glyphs() }.value
            loading = false
            refilter()
            if selected == nil { selected = shown.first { $0.character == "a" }?.id ?? shown.first?.id }
        }
        .onChange(of: query) { refilter() }
        .onChange(of: category) { refilter() }
    }

    private struct GlyphCell: ButtonStyle {
        let on: Bool
        func makeBody(configuration: Configuration) -> some View { Cell(on: on, configuration: configuration) }
        struct Cell: View {
            let on: Bool, configuration: Configuration
            @State private var hover = false
            @Environment(\.signal) private var signal
            var body: some View {
                let fill = on ? signal.fill.opacity(configuration.isPressed ? 0.75 : 1) : signal.text.opacity(configuration.isPressed ? 0.16 : hover ? 0.10 : 0.045)
                configuration.label.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
                    .contentShape(Rectangle()).onHover { hover = $0 }.animation(.easeOut(duration: 0.1), value: hover)
            }
        }
    }
}

/// Detailansicht: OpenType-Funktionen mit Symbolen und vollständige Schriftdatei-Informationen.
struct FontDetailsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.signal) private var signal
    let handle: FontHandle
    let face: CatalogFace
    var compact = false
    @State private var copied = false

    private var pad: CGFloat { compact ? 18 : 40 }

    private var rows: [(label: String, value: String, isURL: Bool)] {
        var out = handle.metadata().map { ($0.label, $0.value, $0.isURL) }
        out.append(("Format", "\(face.format.rawValue.uppercased()), \(UI.count(face.glyphs, "Glyphe", "Glyphen"))", false))
        return out
    }
    private var fileName: String { (face.path as NSString).lastPathComponent }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
    }

    var body: some View {
        let features = handle.features()
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 20 : 28) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(fileName).font(.system(size: compact ? 14 : 18, weight: .semibold)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Button(copied ? "Kopiert" : "Dateiname kopieren", systemImage: copied ? "checkmark" : "doc.on.doc") { copy(fileName) }
                            .buttonStyle(FlatButton(shape: .round, quiet: true, size: 26)).help("Dateinamen kopieren")
                    }
                    HStack(spacing: 6) {
                        Text(face.path).font(.system(size: 11.5)).opacity(0.55).lineLimit(1).truncationMode(.middle)
                        Button("Im Finder zeigen", systemImage: "folder") { model.reveal(face.path) }
                            .buttonStyle(FlatButton(shape: .round, quiet: true, size: 22)).help("Im Finder zeigen")
                    }
                }
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("Klasse").font(.system(size: 12)).opacity(0.55).frame(width: compact ? 96 : 150, alignment: .leading)
                        StyleMenu(family: face.family, size: 12.5)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 8)
                    Rectangle().fill(signal.text.opacity(0.1)).frame(height: 1)
                    ForEach(Array(rows.enumerated()), id: \.offset) { idx, item in
                        VStack(alignment: .leading, spacing: 0) {
                            if idx > 0 { Rectangle().fill(signal.text.opacity(0.1)).frame(height: 1) }
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text(item.label).font(.system(size: 12)).opacity(0.55).frame(width: compact ? 96 : 150, alignment: .leading)
                                if item.isURL, let url = URL(string: item.value), url.scheme?.hasPrefix("http") == true {
                                    Link(item.value, destination: url).font(.system(size: 12.5)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    Text(item.value).font(.system(size: 12.5)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }.padding(.vertical, 8)
                        }
                    }
                }
                if !features.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("OpenType-Funktionen").font(.system(size: 12)).opacity(0.55).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 130 : 180), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(features) { f in
                                HStack(spacing: 8) {
                                    FeatureSymbol(tag: f.tag)
                                    Text(f.name).font(.system(size: 12)).lineLimit(1)
                                }.help("\(f.name) (\(f.tag))")
                            }
                        }
                    }
                }
            }.padding(.horizontal, pad).padding(.top, compact ? 8 : 12).padding(.bottom, 36)
        }.softEdges(10, 24)
    }
}

/// Typografisches Zeichen passend zur jeweiligen OpenType-Funktion.
private struct FeatureSymbol: View {
    let tag: String
    @Environment(\.signal) private var signal
    private var glyph: String {
        switch tag {
        case "aalt", "salt": "Aa"
        case "case": "[S]"
        case "ccmp": "ă"
        case "dnom": "/₄"
        case "numr": "³/"
        case "frac": "¼"
        case "liga", "clig", "dlig", "hlig": "fi"
        case "calt": "ct"
        case "lnum": "36"
        case "onum": "36"
        case "pnum", "tnum": "21"
        case "locl": "Ş"
        case "ordn": "1ˢᵗ"
        case "sinf": "O₂"
        case "subs": "n₂"
        case "sups": "m³"
        case "zero": "0̸"
        case "kern", "cpsp": "AV"
        case "mark", "mkmk": "ă"
        case "smcp", "c2sc": "ᴀʙ"
        case "swsh": "𝒬"
        case "titl": "TT"
        case "ornm": "❦"
        case "hist": "ſ"
        case "unic": "aA"
        default: tag
        }
    }
    var body: some View {
        Text(glyph)
            .font(.system(size: glyph.count > 2 ? 10.5 : 12.5, weight: .semibold, design: tag == "onum" ? .serif : .default))
            .frame(width: 28, height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(signal.text.opacity(0.08)))
    }
}

struct GlyphShape: View {
    let handle: FontHandle, glyph: UInt16
    var color = Color.primary
    var body: some View {
        Canvas { c, size in
            let f = handle.with(size: size.height * 0.6).font
            guard let p = CTFontCreatePathForGlyph(f, glyph, nil) else { return }
            let b = p.boundingBoxOfPath
            c.translateBy(x: (size.width - b.width) / 2 - b.minX, y: size.height * 0.75)
            c.scaleBy(x: 1, y: -1)
            c.fill(Path(p), with: .color(color))
        }
    }
}
