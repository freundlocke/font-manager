import AppKit
import FontManagerCore
import FontPreview
import FontStore
import SwiftUI

struct DetailView: View {
    @Environment(AppModel.self) private var model
    @State private var faceID: Int64?
    @AppStorage("ansicht") private var tab = 0

    var body: some View {
        if model.selection.count == 1, let family = model.selection.first {
            let faces = model.catalog.faces(for: .family(family))
            let face = faces.first { $0.id == faceID } ?? faces.first { $0.usable }
            VStack(alignment: .leading) {
                List(selection: $faceID) {
                    ForEach(faces) { f in FaceRow(face: f).tag(f.id) }
                }.frame(height: min(220, CGFloat(faces.count) * 26 + 20))
                Picker("", selection: $tab) { Text("Text").tag(0); Text("Glyphen").tag(1) }.pickerStyle(.segmented).labelsHidden()
                if let face, let handle = try? FontHandle(path: face.path, index: face.index) {
                    if tab == 0 { TextPreview(handle: handle, psName: face.psName) } else { GlyphView(handle: handle).id(face.id) }
                } else { Text("Vorschau nicht möglich").frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.padding(8)
        } else {
            Text(model.selection.isEmpty ? "Familie wählen" : "\(model.selection.count) Familien gewählt").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct FaceRow: View {
    @Environment(AppModel.self) private var model
    let face: CatalogFace
    @State private var state = FontState.off
    private var label: String {
        switch state { case .off: "aus"; case .session: "temporär"; case .persistent: "dauerhaft"; case .system: "an"; case .disabled: "ausgeschaltet" }
    }
    var body: some View {
        HStack {
            Text(face.style)
            Text("\(face.version.description) · \(face.format.rawValue) · \(face.kind.label)").foregroundStyle(.secondary)
            Spacer()
            Text(label).foregroundStyle(.secondary)
            HeartButton(names: [face.psName], what: face.fullName, size: 13)
        }
        .help(face.path)
        .task(id: model.catalog.activePaths) { if let m = model.manager { state = await m.state(of: face) } }
        .contextMenu {
            Button("Favorit an oder aus") { model.toggleFavorite([face.psName]) }
            Button("Schnitt temporär aktivieren") { model.activate([.face(face.psName)], .session) }
            Button("Schnitt dauerhaft aktivieren") { model.activate([.face(face.psName)], .persistent) }
            Button("Schnitt deaktivieren") { model.deactivate([.face(face.psName)]) }
            Divider()
            Button("Genau diese Datei aktivieren") { model.activate(file: face.path, .session) }
            Button("Diese Datei künftig bevorzugen") { model.prefer(face.path) }
            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: face.path)]) }
        }
    }
}

struct TextPreview: View {
    @Environment(AppModel.self) private var model
    let handle: FontHandle, psName: String
    @State private var settings = TextSettings()
    // Vorlage und eigener Text bleiben beim Wechsel der Schrift erhalten
    @AppStorage("vorlage") private var template = "lesetext"
    @AppStorage("text") private var text = ""
    @State private var image: CGImage?

    var body: some View {
        let layout = LayoutTemplate.all.first { $0.id == template } ?? LayoutTemplate.all[0]
        let used = text.isEmpty ? layout.blocks.map(\.text).joined() : text
        let missing = Set(TextLayout(handle, settings).missing(in: used).map { String(used[$0]) }).sorted()
        VStack(alignment: .leading) {
            HStack {
                Picker("Vorlage", selection: $template) { ForEach(LayoutTemplate.all) { Text($0.name).tag($0.id) } }.fixedSize()
                Picker("Satz", selection: $settings.alignment) {
                    Text("links").tag(TextSettings.Alignment.left); Text("mittig").tag(TextSettings.Alignment.center)
                    Text("rechts").tag(TextSettings.Alignment.right); Text("Block").tag(TextSettings.Alignment.justified)
                }.fixedSize()
            }
            Toggle("Silbentrennung", isOn: $settings.hyphenation)
            TextField("Eigener Text", text: $text, axis: .vertical).lineLimit(1...4)
            Grid(alignment: .leading) {
                slider("Größe", $settings.size, 6...96)
                slider("Zeile", $settings.lineHeight, 0.8...2.5)
                slider("Laufweite", $settings.tracking, -100...300)
                slider("Spalte", $settings.columnWidth, 120...900)
                ForEach(handle.axes().filter { !$0.hidden }) { a in
                    slider(a.name, Binding(get: { settings.axes[a.tag] ?? a.standard }, set: { settings.axes[a.tag] = $0 }), a.min...max(a.max, a.min + 0.001))
                }
            }
            let instances = handle.instances()
            if !instances.isEmpty { Menu("Instanz") { ForEach(instances, id: \.self) { i in Button(i.name) { settings.axes = i.axes } } }.fixedSize() }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(handle.features()) { f in
                        Toggle(f.tag, isOn: Binding(get: { settings.features[f.tag] ?? (["kern", "liga", "calt", "clig", "ccmp", "locl", "mark", "mkmk"].contains(f.tag) ? 1 : 0) == 1 },
                                                    set: { settings.features[f.tag] = $0 ? 1 : 0 })).help(f.name)
                    }
                }
            }
            if !missing.isEmpty { Text("Fehlt in dieser Schrift: \(missing.joined(separator: " "))").foregroundStyle(.red) }
            ScrollView([.horizontal, .vertical]) {
                if let image { Image(image, scale: 2, label: Text("Vorschau")) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
            HStack {
                Button("Einstellungen zu dieser Schrift merken") {
                    let name = psName, json = (try? JSONEncoder().encode(settings)).map { String(decoding: $0, as: UTF8.self) }
                    model.edit { try $0.saveSetting(name, json) }
                }
                Button("Zurücksetzen") { settings = TextSettings() }
            }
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

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(name)
            Slider(value: value, in: range)
            Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2)))).monospacedDigit().frame(width: 50, alignment: .trailing)
        }
    }
}

struct GlyphView: View {
    @Environment(AppModel.self) private var model
    let handle: FontHandle
    @State private var glyphs: [Glyph] = []
    @State private var shown: [Glyph] = []
    @State private var loading = true
    @State private var query = ""
    @State private var selected: UInt16?

    var body: some View {
        VStack(alignment: .leading) {
            TextField("Zeichen, U+00DF oder Name", text: $query)
            Text(loading ? "Lese Glyphen …" : "\(shown.count) Glyphen").foregroundStyle(.secondary)
            Table(shown, selection: $selected) {
                TableColumn("Form") { g in GlyphShape(handle: handle, glyph: g.id).frame(width: 40, height: 26) }.width(60)
                TableColumn("Unicode") { g in Text(g.unicodeText ?? "ohne") }.width(80)
                TableColumn("Name", value: \.name)
            }
            if let g = glyphs.first(where: { $0.id == selected }) {
                HStack {
                    GlyphShape(handle: handle, glyph: g.id, color: .black).frame(width: 120, height: 120).background(.white)
                    VStack(alignment: .leading) {
                        Button("Zeichen kopieren") { copy(g.character ?? "") }.disabled(g.character == nil)
                        Button("Unicode kopieren") { copy(g.unicodeText ?? "") }.disabled(g.unicodeText == nil)
                        Button("Umriss als SVG kopieren") { copy(handle.svg(g.id) ?? "") }.disabled(handle.svg(g.id) == nil)
                        if g.character == nil { Text("Ohne Unicode: nur als Umriss kopierbar").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .task {
            let h = handle
            glyphs = await Task.detached { h.glyphs() }.value
            loading = false
            shown = FontHandle.search(query, in: glyphs)
        }
        .onChange(of: query) { shown = FontHandle.search(query, in: glyphs) }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        model.message = "Kopiert"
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
