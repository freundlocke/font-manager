import AppKit
import FontActivation
import FontAnalysis
import FontManagerCore
import FontStore
import SwiftUI

/// Spalten der Tabelle. Kopf, Familien und Schnitte benutzen dieselben Maße, dadurch steht alles auf einer Achse.
/// Links der Schalter, der Pfeil und die Farbe, dann der Name. Rechts vom Namen trennt eine feine Linie jede Spalte.
struct Columns: Equatable {
    static let toggle: CGFloat = 38, chevron: CGFloat = 20, chip: CGFloat = 12, variable: CGFloat = 66, count: CGFloat = 58, button: CGFloat = 28, gap: CGFloat = 12
    /// Abstand zwischen Inhalt und Trennlinie
    static let pad: CGFloat = 14
    static let arrow: CGFloat = toggle + gap
    static let color: CGFloat = arrow + chevron + 6
    /// Beginn des Namens, vom linken Rand der Zeile
    static let indent: CGFloat = color + chip + 9

    /// Neben der offenen Schriftübersicht: ohne „Variable“ und ohne Knöpfe, damit die Probe Platz behält. Beides steht dann in der Übersicht und im Kontextmenü
    var narrow = false
    static let tight: CGFloat = 860

    var name: CGFloat { narrow ? 168 : 204 }
    var probe: CGFloat { Self.indent + name + Self.pad * 2 }
    /// Breite rechts der letzten Linie
    var actions: CGFloat { narrow ? 0 : Self.button * 2 + 2 + Self.pad }
    /// Beginn der Spalten, von rechts gemessen
    var counts: CGFloat { Self.count + (narrow ? 0 : actions + Self.pad) }
    var axes: CGFloat { counts + Self.pad * 2 + Self.variable }
    /// Ende der Probe, von rechts gemessen
    var rest: CGFloat { (narrow ? counts : axes) + Self.pad * 2 }

    /// Die Trennlinien bei gegebener Breite der Zeile
    func rules(_ width: CGFloat) -> [CGFloat] {
        let x = [probe - Self.pad, width - rest + Self.pad] + (narrow ? [] : [width - counts - Self.pad, width - actions])
        return x.map { $0.rounded() + 0.5 }
    }
}

/// Feine senkrechte Linien zwischen den Spalten
struct ColumnRules: View {
    let columns: Columns
    var body: some View {
        Canvas { c, area in Self.draw(c, area, columns) }.allowsHitTesting(false).accessibilityHidden(true)
    }

    static func draw(_ c: GraphicsContext, _ area: CGSize, _ columns: Columns) {
        for x in columns.rules(area.width) { c.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: area.height)), with: .color(.primary.opacity(0.09))) }
    }
}

/// Merkt sich für die ganze Liste, über welcher Zeile der Zeiger steht. Eine eigene Zeigererkennung je Zeile kostete beim Rollen
/// zwei Drittel der Rechenzeit (18 statt 6 ms je Bild), deshalb wird die Zeile hier aus der Höhe berechnet.
@MainActor @Observable final class Board {
    private(set) var hovered: String?
    /// Breite der Liste, ohne dass sich Zeilen neu zeichnen, wenn sie sich ändert
    @ObservationIgnored var width: CGFloat = 0
    /// Wie weit gerollt ist und wo der Zeiger im sichtbaren Teil steht
    @ObservationIgnored var offset: CGFloat = 0
    @ObservationIgnored var pointer: CGPoint?

    func update(_ model: AppModel, _ size: Double, top: CGFloat) {
        let n = pointer.flatMap { p in p.y < top || model.rolling || (model.demo && !model.probesPointer) ? nil : row(at: p.y + offset, model, size) }
        if n != hovered { hovered = n }
    }

    /// Zeile in dieser Höhe des Inhalts. Zeilen, Schnitte und Überschriften haben feste Höhen
    func row(at y: CGFloat, _ model: AppModel, _ size: Double) -> String? {
        let line = FamilyLine.height(size)
        guard y >= 0 else { return nil }
        if model.openRows.isEmpty, model.groupHeads.isEmpty {
            let i = Int(y / line)
            return i < model.rows.count ? model.rows[i].name : nil
        }
        var from: CGFloat = 0
        for r in model.rows {
            if model.groupHeads[r.name] != nil { from += GroupHead.height; if y < from { return nil } }
            from += line + (model.openRows.contains(r.name) ? CGFloat(model.styles(r.name).count) * FaceLine.height + FamilyLine.below : 0)
            if y < from { return r.name }
        }
        return nil
    }
}

struct FamilyTable: View {
    /// Höhe des Kopfs, der über der Liste schwebt
    let top: CGFloat
    @Environment(AppModel.self) private var model
    @AppStorage("probetext") private var sample = ""
    @AppStorage("probegroesse.kompakt") private var small = 20.0
    @FocusState private var focused: Bool
    private var board: Board { model.board }
    @State private var columns = Columns()
    /// Bis hier verdeckt der schwebende Kopf die Liste
    private var covered: CGFloat { top + 28 }
    @Environment(\.accessibilityReduceMotion) private var calm

    private func move(_ d: Int) -> KeyPress.Result {
        guard !model.rows.isEmpty else { return .ignored }
        let i = model.anchor.flatMap { a in model.rows.firstIndex { $0.name == a } }
        model.select(model.rows[i.map { min(max($0 + d, 0), model.rows.count - 1) } ?? 0].name)
        model.scrollTarget = model.anchor
        return .handled
    }
    private func expand(_ on: Bool) -> KeyPress.Result {
        guard !model.selection.isEmpty else { return .ignored }
        withAnimation(calm ? nil : .snappy(duration: 0.2)) { if on { model.openRows.formUnion(model.selection) } else { model.openRows.subtract(model.selection) } }
        return .handled
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("Aktiv").frame(width: Columns.indent, alignment: .leading)
            Text("Familie").frame(width: columns.name + Columns.pad * 2, alignment: .leading)
            Text("Probe")
            Spacer(minLength: 0)
            if !columns.narrow { Text("Variable").frame(width: Columns.variable + Columns.pad * 2, alignment: .leading) }
            Text("Schnitte").frame(width: Columns.count, alignment: .trailing)
            if !columns.narrow { Color.clear.frame(width: columns.actions + Columns.pad, height: 1) }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).frame(height: 28).background(ColumnRules(columns: columns)).padding(.horizontal, UI.margin).accessibilityHidden(true)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        VStack(spacing: 0) {
                            if let h = model.groupHeads[row.name] { GroupHead(title: h.title, count: h.count) }
                            FamilyLine(row: row, sample: sample, size: small, columns: columns, board: board) { focused = true }
                        }.id(row.name)
                    }
                }.padding(.bottom, model.selection.count > 1 ? 80 : 52)
            }
            // Kopf und Spaltennamen schweben als Milchglas über der Liste, wie beim Stöbern. Der weiche Kanteneffekt von macOS kostete beim Rollen dreimal so viel Zeit.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) { Color.clear.frame(height: top); head }
                    .background(Frost(material: .headerView, over: true)).overlay(alignment: .bottom) { Hairline() }.contentShape(Rectangle())
            }
            .onScrollPhaseChange { _, p in model.rolling = p != .idle; board.update(model, small, top: covered) }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { board.offset = $1 }
            .onContinuousHover { p in
                if case .active(let at) = p { board.pointer = at } else { board.pointer = nil }
                board.update(model, small, top: covered)
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.rightArrow) { expand(true) }
            .onKeyPress(.leftArrow) { expand(false) }
            .onKeyPress(.escape) { model.selection = []; return .handled }
            .onKeyPress(.space) { model.toggleSelection() ? .handled : .ignored }
            .onKeyPress(characters: ["a"]) { k in
                guard k.modifiers.contains(.command) else { return .ignored }
                model.selection = Set(model.rows.map(\.name)); return .handled
            }
            .onChange(of: model.scrollTarget) { _, n in if let n { scroll.scrollTo(n); model.scrollTarget = nil } }
            .onAppear { model.rolling = false; if let a = model.anchor { scroll.scrollTo(a, anchor: .center) } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { board.width = $0; if columns.narrow != ($0 < Columns.tight) { columns.narrow = $0 < Columns.tight } }
    }
}

/// Überschrift einer Gruppe, wenn die Liste nach Foundry geordnet ist
struct GroupHead: View {
    static let height: CGFloat = 48
    let title: String, count: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(UI.count(count, "Familie", "Familien")).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            Spacer(minLength: 0)
        }.lineLimit(1).padding(.leading, UI.margin + Columns.indent).padding(.trailing, UI.margin).padding(.bottom, 8).frame(height: Self.height, alignment: .bottom)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Sagt auf einen Blick: Diese Familie ist variabel. Reine Beschriftung, deshalb ohne Fläche und Rand
struct VariableLabel: View {
    var body: some View { Text("Variable").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize() }
}

/// Alles Ruhende einer Zeile, in einem Stück gezeichnet. Als einzelne Ansichten brauchte eine Zeile beim Rollen länger als ein Bild.
struct RowArt: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let row: FamilyRow, sample: String, size: Double, columns: Columns
    /// Unter dem Zeiger liegen echte Knöpfe darüber, dann fehlen ihre gezeichneten Gegenstücke
    let live: Bool, open: Bool
    /// Wird hochgezählt, sobald die Schrift im Hintergrund geöffnet ist
    @State private var loaded = 0

    var body: some View {
        let _ = loaded, tone = model.colorMode == .none ? nil : model.tone(row.name).0
        Canvas { c, area in draw(c, area, tone) }
            // An der Datei, nicht am Namen: Ein Filter kann derselben Familie einen anderen Schnitt als Probe geben
            .task(id: row.probe?.id) {
                guard let f = row.probe, FontCache.ready(f, 12) == nil, !FontCache.isBroken(f) else { return }
                await Task.detached(priority: .userInitiated) { _ = FontCache.load(f) }.value
                loaded += 1
            }
    }

    /// Name, Probe und Zahlen stehen auf einer gemeinsamen Grundlinie, Schalter und Zeichen mittig zur Schrift des Namens.
    private func draw(_ c: GraphicsContext, _ area: CGSize, _ tone: Color?) {
        let base = FamilyLine.baseline(size), mid = FamilyLine.middle(size), grey = Color.secondary, width = area.width
        ColumnRules.draw(c, area, columns)
        /// Text auf der Grundlinie, zu langer endet mit Auslassungspunkten
        func put(_ t: Text, _ x: CGFloat, _ room: CGFloat, trailing: Bool = false, fades: Bool = false) {
            var r = c.resolve(t)
            let s = r.measure(in: CGSize(width: 8000, height: 2000)), y = base - r.firstBaseline(in: s)
            guard room > 4 else { return }
            guard fades, s.width > room else {
                let w = trailing ? s.width : min(s.width, room)
                c.draw(r, in: CGRect(x: trailing ? x + room - w : x, y: y, width: w + 0.5, height: s.height + 1))
                return
            }
            // Die Probe läuft weich aus. Der Verlauf liegt in der Textfarbe, eine eigene Ebene wäre beim Rollen teurer
            r.shading = .linearGradient(Gradient(colors: [.primary, .primary.opacity(0)]), startPoint: CGPoint(x: x + max(room - 36, 0), y: 0), endPoint: CGPoint(x: x + room, y: 0))
            var d = c
            d.clip(to: Path(CGRect(x: x - 6, y: 0, width: room + 6, height: area.height)))
            d.draw(r, in: CGRect(x: x, y: y, width: s.width + 0.5, height: s.height + 1))
        }

        if !live {
            SwitchArt.draw(c, CGRect(x: 0, y: mid - 11, width: 38, height: 22), on: row.active > 0 ? 1 : 0, partial: row.active > 0 && row.active < row.styles ? 1 : 0, fill: UI.active, ink: .white)
            c.draw(Text("\(Image(systemName: open ? "chevron.down" : "chevron.right"))").font(.system(size: 10, weight: .semibold)).foregroundStyle(grey), at: CGPoint(x: Columns.arrow + Columns.chevron / 2, y: mid))
            if row.hearts > 0, !columns.narrow {
                c.draw(Text("\(Image(systemName: "heart.fill"))").font(.system(size: 14, weight: .medium)).foregroundStyle(.primary.opacity(row.hearts >= row.names.count ? 1 : 0.35)), at: CGPoint(x: width - Columns.button / 2, y: mid))
            }
        }
        if let tone { c.fill(Path(roundedRect: CGRect(x: Columns.color, y: mid - 6, width: Columns.chip, height: Columns.chip), cornerRadius: 3.5, style: .continuous), with: .color(tone)) }
        put(FamilyName.text(row.name).font(.system(size: 13, weight: .medium)), Columns.indent, columns.name)
        if row.isVariable, !columns.narrow { put(Text("Variable").font(.system(size: 12)).foregroundStyle(grey), width - columns.axes, Columns.variable) }
        let number = Font.system(size: 15, weight: .semibold).monospacedDigit(), all = Text("\(row.styles)").font(number)
        put(row.active > 0 && row.active < row.styles ? Text("\(Text("\(row.active)/").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(grey))\(all)") : all, width - columns.counts, Columns.count, trailing: true)

        let text = sample.isEmpty ? FamilyName.split(row.name).0 : sample, room = width - columns.rest - columns.probe
        if let font = row.probe.flatMap({ FontCache.ready($0, size) }) { put(Text(text).font(Font(font)), columns.probe, room, fades: true) }
        else if row.probe.map(FontCache.isBroken) ?? true { put(Text(text).font(.system(size: size * 0.6)).foregroundStyle(Color.primary.opacity(0.25)), columns.probe, room) }
    }
}

/// Eine Familie: Schalter, Name, Probe und Angaben auf einer Grundlinie.
/// Was ruht, ist gezeichnet; die Knöpfe entstehen erst unter dem Zeiger. So bleibt das Rollen flüssig.
struct FamilyLine: View {
    @Environment(AppModel.self) private var model
    let row: FamilyRow
    let sample: String
    let size: Double
    let columns: Columns
    let board: Board
    let focus: () -> Void
    @State private var menu = false
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Luft unter den aufgeklappten Schnitten
    static let below: CGFloat = 8
    static func height(_ size: Double) -> CGFloat { max(40, (size * 1.35 + 12).rounded()) }
    /// Gemeinsame Grundlinie von Name und Probe. Die Versalien der Probe stehen damit mittig in der Zeile
    static func baseline(_ size: Double) -> CGFloat { (height(size) / 2 + max(4.5, size * 0.35)).rounded() }
    /// Mitte von Schalter und Zeichen: mittig zu den Versalien des Namens
    static func middle(_ size: Double) -> CGFloat { baseline(size) - 4.5 }
    private var height: CGFloat { Self.height(size) }

    private func toggleOpen() {
        withAnimation(calm ? nil : .snappy(duration: 0.2)) { _ = model.openRows.remove(row.name) ?? { model.openRows.insert(row.name); return nil }() }
    }
    private func toggle() { model.setActive([.family(row.name)], row.active == 0) }
    /// Einfach: auswählen. Doppelt oder mit ⌥: groß ansehen, die Vorschau wächst aus dieser Zeile
    private func click(_ p: CGPoint?) {
        let e = NSApp.currentEvent, m = e?.modifierFlags ?? NSEvent.modifierFlags
        let twice = e.map { [.leftMouseUp, .leftMouseDown].contains($0.type) && $0.clickCount == 2 } ?? false
        if let p {
            // Direkt nach dem Rollen liegen noch keine Knöpfe da, die gezeichneten gelten trotzdem
            if p.x < UI.margin + Columns.toggle + Columns.gap / 2 { toggle(); return }
            if p.x < UI.margin + Columns.color - 3 { toggleOpen(); return }
        }
        if m.contains(.option) || twice {
            var from: CGRect?
            if let p, let e, let h = e.window?.contentView?.bounds.height {
                from = CGRect(x: e.locationInWindow.x - p.x + 12, y: h - e.locationInWindow.y - p.y + 4, width: board.width - 24, height: height - 8)
            }
            model.open(row.name, from: from)
            return
        }
        model.click(row.name, adding: m.contains(.command), extending: m.contains(.shift))
        focus()
    }

    /// Echte Knöpfe, genau über ihren gezeichneten Gegenstücken
    private func controls(_ open: Bool) -> some View {
        HStack(spacing: 0) {
            Switch(label: row.name, on: row.active > 0, partial: row.active > 0 && row.active < row.styles) { model.setActive([.family(row.name)], $0) }
                .help(row.active > 0 ? "Deaktivieren" : "Aktivieren, bis zum Abmelden")
            Button(action: toggleOpen) { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)) }
                .buttonStyle(FlatButton(shape: .round, quiet: true, size: Columns.chevron)).foregroundStyle(.secondary).help(open ? "Schnitte zuklappen" : "Schnitte aufklappen").padding(.leading, Columns.gap)
            Spacer(minLength: 0)
            if !columns.narrow { HStack(spacing: 2) {
                Button { menu = true } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)) }
                    .buttonStyle(FlatButton(shape: .round, quiet: true, size: Columns.button, inverse: menu)).help("Weitere Aktionen")
                    .popover(isPresented: $menu, arrowEdge: .bottom) { ActionMenu(family: row.name) { menu = false } }
                HeartButton(names: row.names, what: row.name, size: Columns.button)
            } }
        }.frame(height: 30)
    }

    /// Für VoiceOver ist die Zeile ein Knopf mit benannten Aktionen
    private func spoken(_ open: Bool, _ selected: Bool, _ content: some View) -> some View {
        let label = "\(row.name), \(UI.count(row.styles, "Schnitt", "Schnitte")), " + (row.isVariable ? "Variable, " : "") + "\(row.active) aktiv"
        return content.accessibilityElement(children: .ignore).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { click(nil) }
            .accessibilityActions {
                Button(row.active > 0 ? "Deaktivieren" : "Aktivieren", action: toggle)
                Button(open ? "Schnitte zuklappen" : "Schnitte aufklappen", action: toggleOpen)
                Button("Groß ansehen") { model.open(row.name) }
                Button("Favorit an oder aus") { model.toggleFavorite(row.names) }
            }
    }

    var body: some View {
        let open = model.openRows.contains(row.name), selected = model.selection.contains(row.name), hover = board.hovered == row.name || menu || model.demoHover == row.name
        VStack(spacing: 0) {
            spoken(open, selected, RowArt(row: row, sample: sample, size: size, columns: columns, live: hover, open: open)
                .overlay(alignment: .top) { if hover { controls(open).padding(.top, Self.middle(size) - 15) } }
                .frame(height: height).padding(.horizontal, UI.margin)
                .contentShape(Rectangle()).onTapGesture { p in click(p) }
                // Wie in macOS-Listen: Der Klick, der das Fenster nach vorne holt, wählt auch gleich aus
                .allowsWindowActivationEvents(true)
                .background {
                    if selected || hover {
                        RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(selected ? UI.active.opacity(hover ? 0.18 : 0.14) : Color.primary.opacity(0.05))
                            .padding(.horizontal, 12).padding(.vertical, 1)
                    }
                })
            if open {
                VStack(spacing: 0) { ForEach(model.styles(row.name)) { FaceLine(style: $0, sample: sample, columns: columns) } }.padding(.bottom, Self.below).background(ColumnRules(columns: columns).padding(.horizontal, UI.margin))
            }
        }
        .animation(.easeOut(duration: 0.1), value: [hover, selected])
        .contextMenu { FamilyMenu(family: row.name) }
    }
}

/// Ein Schnitt im selben Raster. `compact` ist die schmale Fassung für die Detailspalte.
struct FaceLine: View {
    static let height: CGFloat = 34
    @Environment(AppModel.self) private var model
    let style: StyleGroup
    var sample = ""
    var compact = false
    var columns = Columns()
    @State private var state = FontState.off
    @State private var hover = false

    private var face: CatalogFace { style.face }
    private var meta: String { "\(face.version.description) · \(face.format.rawValue.uppercased())" + (style.files.count > 1 ? " · \(style.files.count) Dateien" : "") }
    private var label: String {
        switch state { case .off: ""; case .session: "bis Abmelden"; case .persistent: "dauerhaft"; case .system: "an"; case .disabled: "ausgeschaltet" }
    }

    var body: some View {
        HStack(spacing: 0) {
            if compact {
                VStack(alignment: .leading, spacing: 2) {
                    Specimen(face: face, text: face.style, size: 18).frame(maxWidth: .infinity, alignment: .leading)
                    Text(label.isEmpty ? meta : "\(meta) · \(label)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                HeartButton(names: [face.psName], what: face.fullName, size: Columns.button, visible: hover).padding(.horizontal, Columns.gap)
                toggle
            } else {
                toggle.frame(width: Columns.indent, alignment: .leading)
                Text(face.style).font(.system(size: 12)).lineLimit(1).frame(width: columns.name, alignment: .leading).padding(.trailing, Columns.pad * 2).help(meta)
                Specimen(face: face, text: sample.isEmpty ? FamilyName.split(face.family).0 : sample, size: 18).frame(maxWidth: .infinity, alignment: .leading).clipped().accessibilityHidden(true)
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).frame(width: columns.rest - columns.actions - Columns.pad * (columns.narrow ? 2 : 3), alignment: .leading).padding(.leading, Columns.pad * 2)
                if !columns.narrow { HeartButton(names: [face.psName], what: face.fullName, size: Columns.button, visible: hover).frame(width: columns.actions + Columns.pad, alignment: .trailing) }
            }
        }
        .frame(height: compact ? 50 : Self.height).padding(.horizontal, compact ? 8 : UI.margin)
        .background(RoundedRectangle(cornerRadius: UI.radius).fill(Color.primary.opacity(hover ? 0.045 : 0)).padding(.horizontal, compact ? 0 : 12))
        .contentShape(Rectangle()).onHover { hover = $0 && !model.demo }.animation(.easeOut(duration: 0.1), value: hover)
        .help(style.files.map(\.path).joined(separator: "\n"))
        .task(id: StateKey(path: face.path, active: model.catalog.activePaths)) { if let m = model.manager { state = await m.state(of: face) } }
        .contextMenu {
            Button("Bis zum Abmelden aktivieren", systemImage: "power") { model.activate([.face(face.psName)], .session) }
            Button("Dauerhaft aktivieren", systemImage: "pin") { model.activate([.face(face.psName)], .persistent) }
            Button("Deaktivieren", systemImage: "poweroff") { model.deactivate([.face(face.psName)]) }
            Divider()
            Button("Favorit an oder aus", systemImage: "heart") { model.toggleFavorite([face.psName]) }
            Divider()
            if style.files.count == 1 { fileActions(face) } else {
                ForEach(style.files) { f in
                    Menu("\(f.version.description) \(f.format.rawValue.uppercased()), \(((f.path as NSString).deletingLastPathComponent as NSString).lastPathComponent)") { fileActions(f) }
                }
            }
        }
    }
    private var toggle: some View { Switch(label: face.fullName, on: state != .off && state != .disabled, small: true) { model.setActive([.face(face.psName)], $0) } }
    private struct StateKey: Equatable { let path: String, active: Set<String> }
    @ViewBuilder private func fileActions(_ f: CatalogFace) -> some View {
        Button("Genau diese Datei aktivieren", systemImage: "doc") { model.activate(file: f.path, .session) }
        Button("Diese Datei künftig bevorzugen", systemImage: "star") { model.prefer(f.path) }
        Button("Im Finder zeigen", systemImage: "folder") { model.reveal(f.path) }
    }
}

/// Alle Stilklassen zur Wahl. Deine Festlegung gewinnt immer, „Automatisch“ nimmt sie zurück
struct StyleChoices: View {
    @Environment(AppModel.self) private var model
    let families: [String]
    var body: some View {
        let now = families.count == 1 ? model.catalog.style(families[0]) : nil, list = families
        Button { model.edit { try $0.setStyle(list, nil) } } label: { if now?.manual == false { Label("Automatisch", systemImage: "checkmark") } else { Text("Automatisch") } }
        Divider()
        ForEach(StyleClass.allCases, id: \.self) { s in
            Button { model.edit { try $0.setStyle(list, s) } } label: { if now?.manual == true, now?.style == s { Label(s.label, systemImage: "checkmark") } else { Text(s.label) } }
        }
    }
}

/// Zeigt die Klasse samt Herkunft und lässt sie ändern
struct StyleMenu: View {
    @Environment(AppModel.self) private var model
    let family: String
    var size: CGFloat = 14
    var body: some View {
        let s = model.catalog.style(family)
        Menu { StyleChoices(families: [family]) } label: {
            HStack(spacing: 5) {
                Text(s.map { $0.sure == nil ? "Unsicher" : $0.style.label } ?? "Unbekannt").font(.system(size: size, weight: .medium))
                if let s { Text(s.manual ? "von dir" : s.sure == nil ? "eher \(s.style.label), \(s.percent) %" : "automatisch, \(s.percent) %").font(.system(size: 11.5)).opacity(0.55).monospacedDigit() }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.45)
            }.lineLimit(1).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Klasse selbst festlegen").accessibilityLabel("Klasse, \(s?.label ?? "unbekannt")")
    }
}

/// Rechtsklick auf eine Familie. Gehört sie zur Auswahl, gilt alles für die ganze Auswahl.
struct FamilyMenu: View {
    @Environment(AppModel.self) private var model
    let family: String
    var body: some View {
        let names = model.selection.contains(family) ? model.selection : [family], keys = names.sorted().map { FontKey.family($0) }
        Button("Bis zum Abmelden aktivieren", systemImage: "power") { model.activate(keys, .session) }
        Button("Dauerhaft aktivieren", systemImage: "pin") { model.activate(keys, .persistent) }
        Button("Deaktivieren", systemImage: "poweroff") { model.deactivate(keys) }
        Divider()
        if names.count == 1 { Button("Groß ansehen (Doppelklick)", systemImage: "arrow.up.left.and.arrow.down.right") { model.open(family) } }
        Button("Favorit an oder aus", systemImage: "heart") { model.toggleFavorite(model.faceNames(names)) }
        Menu { SetChoices(keys: keys) } label: { Label { Text("Zum Set hinzufügen") } icon: { Image(nsImage: SetIcon.image) } }
        Menu("Klasse festlegen", systemImage: "character.magnify") { StyleChoices(families: names.sorted()) }
        if case .set(let id) = model.section, model.catalog.set(id)?.isSmart == false {
            Button("Aus diesem Set nehmen", systemImage: "rectangle.stack.badge.minus") { model.edit { try $0.remove(keys, fromSet: id) } }
        }
        if names.count == 1, let f = model.faces(family).first {
            Divider()
            Button("Im Finder zeigen", systemImage: "folder") { model.reveal(f.path) }
            if f.kind == .adobe { Button("Bei Adobe Fonts zeigen", systemImage: "arrow.up.right.square") { model.openAdobeFonts(family) } }
        }
    }
}

struct SetChoices: View {
    @Environment(AppModel.self) private var model
    let keys: [FontKey]
    var body: some View {
        let sets = model.catalog.sets.filter { !$0.isSmart }
        if sets.isEmpty { Text("Noch kein Set. Links unter „Sets“ anlegen.") }
        ForEach(sets) { s in Button(s.name) { model.edit { try $0.add(keys, toSet: s.id) } } }
    }
}

/// Menü hinter den drei Punkten: oben die schnellen Symbole, darunter Text links und Symbol rechts
struct ActionMenu: View {
    @Environment(AppModel.self) private var model
    let family: String
    let close: () -> Void
    @State private var sets = false

    private func item(_ title: String, _ icon: String, stay: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button { run(); if !stay { close() } } label: {
            HStack { Text(title); Spacer(); if icon.isEmpty { Image(nsImage: SetIcon.image) } else { Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 20) } }.font(.system(size: 13.5)).padding(.horizontal, 12).frame(height: 38)
        }.buttonStyle(RowButton())
    }
    private func quick(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button { run(); close() } label: { Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(maxWidth: .infinity).frame(height: 44) }
            .buttonStyle(RowButton()).help(title).accessibilityLabel(title)
    }

    var body: some View {
        let keys = [FontKey.family(family)], faces = model.faces(family), hearts = Set(faces.map(\.psName)).isSubset(of: model.catalog.favorites)
        VStack(spacing: 0) {
            if sets {
                item("Zurück", "chevron.left", stay: true) { sets = false }
                Hairline().padding(.vertical, 6).padding(.horizontal, 12)
                let all = model.catalog.sets.filter { !$0.isSmart }
                if all.isEmpty { Text("Noch kein Set").font(.system(size: 13)).foregroundStyle(.secondary).frame(height: UI.control) }
                ForEach(all) { s in item(s.name, "plus") { model.edit { try $0.add(keys, toSet: s.id) } } }
            } else {
                HStack(spacing: 2) {
                    quick(hearts ? "Aus den Favoriten nehmen" : "Zu den Favoriten", hearts ? "heart.fill" : "heart") { model.toggleFavorite(faces.map(\.psName)) }
                    quick("Im Finder zeigen", "folder") { if let f = faces.first { model.reveal(f.path) } }
                    quick("Name kopieren", "doc.on.doc") { model.copy(family) }
                }
                Hairline().padding(.vertical, 6).padding(.horizontal, 12)
                item("Bis zum Abmelden aktivieren", "power") { model.activate(keys, .session) }
                item("Dauerhaft aktivieren", "pin") { model.activate(keys, .persistent) }
                item("Deaktivieren", "poweroff") { model.deactivate(keys) }
                item("Groß ansehen", "arrow.up.left.and.arrow.down.right") { model.open(family) }
                item("Zum Set hinzufügen", "", stay: true) { sets = true }
                if faces.contains(where: { $0.kind == .adobe }) { item("Bei Adobe Fonts zeigen", "arrow.up.right") { model.openAdobeFonts(family) } }
            }
        }.padding(10).frame(width: 270)
    }
}

/// Erscheint unten, sobald mehrere Familien gewählt sind, und enthält alles, was für alle zugleich geht
struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    @State private var tag = ""
    @State private var tagging = false
    var body: some View {
        let keys = model.selectedKeys
        HStack(spacing: 8) {
            Text("\(keys.count) gewählt").font(.system(size: 13, weight: .medium)).monospacedDigit().padding(.horizontal, 8)
            Button("Aktivieren") { model.activate(keys, .session) }.buttonStyle(.flatMain).help("Bis zum Abmelden. Dauerhaft: ⇧⌘E")
            Button("Deaktivieren") { model.deactivate(keys) }.buttonStyle(.flat)
            Button("Favorit", systemImage: "heart") { model.toggleFavorite(model.faceNames(model.selection)) }.buttonStyle(.flatRound).help("Favorit an oder aus")
            Menu { SetChoices(keys: keys) } label: { Label { Text("Zum Set hinzufügen") } icon: { Image(nsImage: SetIcon.image) } }
                .menuStyle(.button).buttonStyle(.flatRound).menuIndicator(.hidden).help("Zum Set hinzufügen")
            Button("Tag", systemImage: "tag") { tagging = true }.buttonStyle(.flatRound).help("Tag vergeben oder entfernen")
                .popover(isPresented: $tagging, arrowEdge: .top) {
                    HStack {
                        FlatField(prompt: "Tag", text: $tag)
                        Button("Vergeben") { let t = tag; model.edit { try $0.tag(keys, with: [t]) }; tagging = false }.buttonStyle(.flatMain)
                        Button("Entfernen") { let t = tag; model.edit { try $0.untag(keys, t) }; tagging = false }.buttonStyle(.flat)
                    }.disabled(false).padding(12).frame(width: 380)
                }
            Button("Auswahl aufheben", systemImage: "xmark") { model.selection = [] }.buttonStyle(FlatButton(shape: .round, quiet: true)).help("Auswahl aufheben (Esc)")
        }
        .padding(6).milk(Capsule())
        .padding(.bottom, 16)
    }
}
