import AppKit
import FontActivation
import FontManagerCore
import FontStore
import SwiftUI

/// Spalten der Tabelle. Kopf, Familien und Schnitte benutzen dieselben Maße, dadurch steht alles auf einer Achse.
enum Columns {
    static let chevron: CGFloat = 24, name: CGFloat = 220, state: CGFloat = 96, button: CGFloat = 28, toggle: CGFloat = 44, gap: CGFloat = 12
    static let form: CGFloat = 176, weights: CGFloat = 136, variable: CGFloat = 92, count: CGFloat = 96
    /// Ab dieser Breite passen auch Stil und Strichstärken
    static let roomy: CGFloat = 980
    /// Einzug des Inhalts unter dem Namen
    static let indent: CGFloat = chevron + gap
}

/// Breite der Liste, ohne dass sich Zeilen neu zeichnen, wenn sie sich ändert
@MainActor final class Board { var width: CGFloat = 0 }

struct FamilyTable: View {
    /// Höhe des Kopfs, der über der Liste schwebt
    let top: CGFloat
    @Environment(AppModel.self) private var model
    @AppStorage("probetext") private var sample = ""
    @AppStorage("probegroesse.kompakt") private var small = 20.0
    @FocusState private var focused: Bool
    @State private var roomy = true
    @State private var board = Board()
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

    private func head(_ compact: Bool, _ full: Bool) -> some View {
        HStack(spacing: Columns.gap) {
            Color.clear.frame(width: Columns.chevron, height: 1)
            if compact { Text("Familie").frame(width: Columns.name, alignment: .leading); Text("Probe") } else { Text("Familie") }
            Spacer()
            if full {
                Text("Stil").frame(width: Columns.form, alignment: .leading)
                Text("Strichstärken").frame(width: Columns.weights, alignment: .leading)
            }
            Text("Variable").frame(width: Columns.variable, alignment: .leading)
            Text("Schnitte").frame(width: Columns.count, alignment: .leading)
            Color.clear.frame(width: Columns.button * 2 + 2, height: 1)
            Text("Aktiv").frame(width: Columns.toggle, alignment: .trailing)
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, UI.margin).frame(height: 30).accessibilityHidden(true)
    }

    var body: some View {
        let compact = model.view == .compact, full = roomy && !compact
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        VStack(spacing: 0) {
                            if let h = model.groupHeads[row.name] { GroupHead(title: h.title, count: h.count) }
                            FamilyLine(row: row, sample: sample, size: small, compact: compact, full: full, board: board) { focused = true }
                        }.id(row.name)
                    }
                }.padding(.bottom, model.selection.count > 1 ? 80 : 52)
            }
            // Kopf und Spaltennamen schweben als Milchglas über der Liste, wie beim Stöbern. Der weiche Kanteneffekt von macOS kostete beim Rollen dreimal so viel Zeit.
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) { Color.clear.frame(height: top); head(compact, full) }
                    .background(Frost(material: .headerView, over: true)).overlay(alignment: .bottom) { Hairline() }.contentShape(Rectangle())
            }
            .onScrollPhaseChange { _, p in model.rolling = p != .idle }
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { board.width = $0; roomy = $0 >= Columns.roomy }
    }
}

/// Überschrift einer Gruppe, wenn die Liste nach Foundry geordnet ist
struct GroupHead: View {
    let title: String, count: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(UI.count(count, "Familie", "Familien")).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            Spacer(minLength: 0)
        }.lineLimit(1).padding(.leading, UI.margin + Columns.indent).padding(.trailing, UI.margin).padding(.top, 22).padding(.bottom, 8)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Zeigt auf einen Blick: Diese Familie ist variabel
struct VariablePill: View {
    var body: some View {
        HStack(spacing: 5) { Image(systemName: "slider.horizontal.3").font(.system(size: 10, weight: .semibold)); Text("Variable") }
            .font(.system(size: 11.5, weight: .medium)).padding(.leading, 8).padding(.trailing, 9).frame(height: 22)
            .background(Capsule().fill(Color.primary.opacity(0.07))).overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)).fixedSize()
    }
}

/// Alles Ruhende einer Zeile, in einem Stück gezeichnet. Als einzelne Ansichten brauchte eine Zeile beim Rollen länger als ein Bild.
struct RowArt: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let row: FamilyRow, sample: String, size: Double, compact: Bool, full: Bool
    /// Unter dem Zeiger liegen echte Knöpfe darüber, dann fehlen ihre gezeichneten Gegenstücke
    let live: Bool, open: Bool
    /// Wird hochgezählt, sobald die Schriften im Hintergrund geöffnet sind
    @State private var loaded = 0
    private static let pill = Text("\(Text(Image(systemName: "slider.horizontal.3")).font(.system(size: 10, weight: .semibold)))  Variable").font(.system(size: 11.5, weight: .medium))

    var body: some View {
        let _ = loaded, tone = model.colorMode == .none ? nil : model.tone(row.name).0
        Canvas { c, area in draw(c, area, tone) }
            .task(id: row.name) {
                let faces = ([row.probe].compactMap { $0 } + (compact ? [] : row.steps)).filter { FontCache.ready($0, 12) == nil && !FontCache.isBroken($0) }
                guard !faces.isEmpty else { return }
                await Task.detached(priority: .userInitiated) { for f in faces { _ = FontCache.load(f) } }.value
                loaded += 1
            }
    }

    private func draw(_ c: GraphicsContext, _ area: CGSize, _ tone: Color?) {
        let line = FamilyLine.line, mid = compact ? 19 : line / 2, grey = Color.secondary
        /// Eine Textzeile, senkrecht mittig auf der Linie. Gibt das rechte Ende zurück
        @discardableResult func put(_ t: Text, _ x: CGFloat, _ width: CGFloat) -> CGFloat {
            let r = c.resolve(t), s = r.measure(in: CGSize(width: 4000, height: 100)), w = min(s.width, width)
            if w > 4 { c.draw(r, in: CGRect(x: x, y: mid - s.height / 2, width: w + 0.5, height: s.height + 1)) }
            return x + w
        }
        func pillShape(_ r: CGRect, _ edge: Bool) {
            c.fill(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(.primary.opacity(edge ? 0.07 : 0.06)))
            if edge { c.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r.height / 2), with: .color(.primary.opacity(0.12)), lineWidth: 1) }
        }
        func folder(_ id: Int64, _ x: CGFloat) {
            let t = Palette.folder(id), r = CGRect(x: x, y: mid - 6, width: 15, height: 11.7)
            c.fill(FolderShape(tab: 0.45, drop: 2.1, radius: 2.2).path(in: r), with: .color(t.back))
            c.fill(Path(roundedRect: CGRect(x: r.minX, y: r.maxY - 7.2, width: r.width, height: 7.2), cornerRadius: 2), with: .color(t.front))
        }

        // Von rechts nach links: Schalter, Herz, Schnitte, Variable, Stärken, Stil
        var right = area.width
        if !live {
            SwitchArt.draw(c, CGRect(x: right - 38, y: mid - 11, width: 38, height: 22), on: row.active > 0 ? 1 : 0, partial: row.active > 0 && row.active < row.styles ? 1 : 0, fill: UI.active, ink: .white)
            c.draw(Text("\(Image(systemName: "chevron.right"))").font(.system(size: 11, weight: .semibold)).foregroundStyle(open ? .clear : grey), at: CGPoint(x: Columns.chevron / 2, y: mid))
            if open { c.draw(Text("\(Image(systemName: "chevron.down"))").font(.system(size: 11, weight: .semibold)).foregroundStyle(grey), at: CGPoint(x: Columns.chevron / 2, y: mid)) }
            if row.hearts > 0 {
                let x = right - Columns.toggle - Columns.gap - Columns.button / 2
                c.draw(Text("\(Image(systemName: "heart.fill"))").font(.system(size: 14, weight: .medium)).foregroundStyle(.primary.opacity(row.hearts >= row.names.count ? 1 : 0.35)), at: CGPoint(x: x, y: mid))
            }
        }
        right -= Columns.toggle + Columns.gap + Columns.button * 2 + 2 + Columns.gap + Columns.count
        let part = row.active > 0 && row.active < row.styles, main = Font.system(size: 13, weight: .medium), side = Font.system(size: 12)
        if compact { put(Text(part ? "\(row.active)/\(row.styles)" : "\(row.styles)").font(.system(size: 13)).monospacedDigit().foregroundStyle(grey), right, Columns.count) } else {
            let x = put(Text("\(row.styles)").font(main).monospacedDigit(), right, Columns.count), more = part ? "\(row.active) aktiv" : row.italics > 0 ? "\(row.italics) kursiv" : ""
            if !more.isEmpty { put(Text(more).font(side).monospacedDigit().foregroundStyle(grey), x + 7, right + Columns.count - x - 7) }
        }
        right -= Columns.gap + Columns.variable
        if row.isVariable {
            let r = c.resolve(Self.pill), s = r.measure(in: CGSize(width: 400, height: 50))
            pillShape(CGRect(x: right, y: mid - 11, width: s.width + 17, height: 22), true)
            c.draw(r, at: CGPoint(x: right + 8 + s.width / 2, y: mid))
        } else if !compact { put(Text("–").font(main).foregroundStyle(Color.primary.opacity(0.25)), right, 20) }
        if full {
            right -= Columns.gap + Columns.weights
            let base = mid + 5
            var x = right
            for f in row.steps { if let font = FontCache.ready(f, 18) {
                let r = c.resolve(Text("a").font(Font(font))), s = r.measure(in: CGSize(width: 200, height: 200))
                c.draw(r, at: CGPoint(x: x, y: base - r.firstBaseline(in: s)), anchor: .topLeading)
                x += s.width + 7
            } }
            right -= Columns.gap + Columns.form
            let form = row.form.flatMap { $0.form == .unclear ? nil : $0.form.label } ?? "–", end = put(Text(form).font(main), right, Columns.form)
            if let t = row.form?.traits.first?.label { put(Text(t).font(side).foregroundStyle(grey), end + 7, right + Columns.form - end - 7) }
        }

        // Von links: Farbe, Name, Herkunft, Tags, Sets
        var x = Columns.indent
        let room = compact ? x + Columns.name : right - Columns.gap
        if let tone { c.fill(Path(roundedRect: CGRect(x: x, y: mid - 6, width: 12, height: 12), cornerRadius: 3.5, style: .continuous), with: .color(tone)); x += 20 }
        x = put(FamilyName.text(row.name).font(.system(size: compact ? 13 : 13.5, weight: compact ? .medium : .semibold)), x, room - x)
        if !compact {
            if row.source != RootKind.own.label, x + 30 < room { x = put(Text(row.source).font(side).foregroundStyle(grey), x + 8, room - x - 8) }
            for t in row.tags.split(separator: ", ").prefix(3) {
                let r = c.resolve(Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(grey)), w = r.measure(in: CGSize(width: 400, height: 50)).width
                guard x + w + 24 < room else { break }
                pillShape(CGRect(x: x + 8, y: mid - 9, width: w + 16, height: 18), false)
                c.draw(r, at: CGPoint(x: x + 16 + w / 2, y: mid))
                x += w + 24
            }
            for id in row.sets.prefix(3) where x + 23 < room { folder(id, x + 8); x += 23 }
        }

        // Die Probe: in der normalen Liste unter der Zeile über die ganze Breite, in der kompakten zwischen Name und Angaben
        let text = sample.isEmpty ? FamilyName.split(row.name).0 : sample
        let box = compact ? CGRect(x: Columns.indent + Columns.name + Columns.gap, y: 0, width: right - Columns.gap * 2 - Columns.indent - Columns.name, height: area.height)
            : CGRect(x: Columns.indent, y: line + 2, width: area.width - Columns.indent - Columns.toggle - Columns.gap, height: area.height - line - 2)
        guard box.width > 20 else { return }
        let font = row.probe.flatMap { FontCache.ready($0, size) }
        if font == nil, let p = row.probe, !FontCache.isBroken(p) { return }
        let r = c.resolve(font.map { Text(text).font(Font($0)) } ?? Text(text).font(.system(size: size * 0.6)).foregroundStyle(Color.primary.opacity(0.25))), s = r.measure(in: CGSize(width: 8000, height: 2000))
        var d = c
        d.clip(to: Path(box.insetBy(dx: -6, dy: 0)))
        d.draw(r, in: CGRect(x: box.minX, y: compact ? 4 : box.midY - s.height / 2, width: min(s.width + 0.5, box.width), height: s.height + 1))
    }
}

/// Eine Familie. In der normalen Liste oben alle Angaben auf einer Linie, darunter die Probe über die ganze Breite; feine Linien trennen die Familien.
/// Was ruht, ist gezeichnet; die Knöpfe entstehen erst unter dem Zeiger. So bleibt das Rollen flüssig.
struct FamilyLine: View {
    @Environment(AppModel.self) private var model
    let row: FamilyRow
    let sample: String
    let size: Double
    let compact: Bool
    /// Mit Stil und Strichstärken
    let full: Bool
    let board: Board
    let focus: () -> Void
    @State private var hovering = false
    @State private var menu = false
    @Environment(\.accessibilityReduceMotion) private var calm

    static let line: CGFloat = 30
    private var height: CGFloat { compact ? max(38, size * 1.35 + 10) : Self.line + CGFloat(size * 1.35) + 30 }

    private func toggleOpen() {
        withAnimation(calm ? nil : .snappy(duration: 0.2)) { _ = model.openRows.remove(row.name) ?? { model.openRows.insert(row.name); return nil }() }
    }
    private func toggle() { model.setActive([.family(row.name)], row.active == 0) }
    /// Einfach: auswählen. Doppelt oder mit ⌥: groß ansehen, die Vorschau wächst aus dieser Zeile
    private func click(_ p: CGPoint?) {
        let e = NSApp.currentEvent, m = e?.modifierFlags ?? NSEvent.modifierFlags
        let twice = e.map { [.leftMouseUp, .leftMouseDown].contains($0.type) && $0.clickCount == 2 } ?? false
        if let p, compact || p.y < Self.line + 16 {
            // Direkt nach dem Rollen liegen noch keine Knöpfe da, die gezeichneten gelten trotzdem
            if p.x > board.width - UI.margin - Columns.toggle { toggle(); return }
            if p.x < UI.margin + Columns.chevron { toggleOpen(); return }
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
        HStack(spacing: Columns.gap) {
            Button(action: toggleOpen) { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)) }
                .buttonStyle(FlatButton(shape: .round, quiet: true, size: Columns.chevron)).foregroundStyle(.secondary).help(open ? "Schnitte zuklappen" : "Schnitte aufklappen")
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Button { menu = true } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)) }
                    .buttonStyle(FlatButton(shape: .round, quiet: true, size: Columns.button, inverse: menu)).help("Weitere Aktionen")
                    .popover(isPresented: $menu, arrowEdge: .bottom) { ActionMenu(family: row.name) { menu = false } }
                HeartButton(names: row.names, what: row.name, size: Columns.button)
            }
            Switch(label: row.name, on: row.active > 0, partial: row.active > 0 && row.active < row.styles) { model.setActive([.family(row.name)], $0) }
                .frame(width: Columns.toggle, alignment: .trailing).help(row.active > 0 ? "Deaktivieren" : "Aktivieren, bis zum Abmelden")
        }.frame(height: Self.line)
    }

    /// Für VoiceOver ist die Zeile ein Knopf mit benannten Aktionen
    private func spoken(_ open: Bool, _ selected: Bool, _ content: some View) -> some View {
        let label = "\(row.name), \(UI.count(row.styles, "Schnitt", "Schnitte")), " + (row.isVariable ? "Variable, " : "") + "\(row.active) aktiv"
        return content.accessibilityElement(children: .ignore).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { click(nil) }
            .accessibilityAction(named: row.active > 0 ? "Deaktivieren" : "Aktivieren", toggle)
            .accessibilityAction(named: open ? "Schnitte zuklappen" : "Schnitte aufklappen", toggleOpen)
            .accessibilityAction(named: "Groß ansehen") { model.open(row.name) }
            .accessibilityAction(named: "Favorit an oder aus") { model.toggleFavorite(row.names) }
    }

    var body: some View {
        let open = model.openRows.contains(row.name), selected = model.selection.contains(row.name), hover = hovering || menu || model.demoHover == row.name
        VStack(spacing: 0) {
            spoken(open, selected, RowArt(row: row, sample: sample, size: size, compact: compact, full: full, live: hover, open: open)
                .frame(height: compact ? height : height - 28)
                .overlay(alignment: .top) { if hover { controls(open).padding(.top, compact ? 4 : 0) } }
                .frame(height: height).padding(.horizontal, UI.margin)
                .contentShape(Rectangle()).onTapGesture { p in click(p) }
                // Wie in macOS-Listen: Der Klick, der das Fenster nach vorne holt, wählt auch gleich aus
                .allowsWindowActivationEvents(true)
                .background {
                    RoundedRectangle(cornerRadius: compact ? UI.radius : 16, style: .continuous).fill(selected ? UI.active.opacity(hover ? 0.18 : 0.14) : Color.primary.opacity(hover ? 0.05 : 0))
                        .padding(.horizontal, 12).padding(.vertical, compact ? 1 : 4)
                })
            if open {
                VStack(spacing: 0) { ForEach(model.styles(row.name)) { FaceLine(style: $0, sample: sample, stacked: !compact) } }.padding(.top, 2).padding(.bottom, 10)
            }
            if !compact { Rectangle().fill(Color.primary.opacity(0.075)).frame(height: 1).padding(.leading, UI.margin + Columns.indent).padding(.trailing, UI.margin) }
        }
        .onContinuousHover { p in
            switch p {
            case .active: if !hovering, !model.rolling, !model.demo { hovering = true }
            case .ended: if hovering { hovering = false }
            }
        }
        .animation(.easeOut(duration: 0.1), value: hover).animation(.easeOut(duration: 0.1), value: selected)
        .contextMenu { FamilyMenu(family: row.name) }
    }
}

/// Ein Schnitt im selben Raster. `compact` ist die schmale Fassung für die Detailspalte.
struct FaceLine: View {
    @Environment(AppModel.self) private var model
    let style: StyleGroup
    var sample = ""
    var compact = false
    /// Name über der Probe wie in der normalen Liste
    var stacked = false
    @State private var state = FontState.off
    @State private var hover = false

    private var face: CatalogFace { style.face }
    private var meta: String { "\(face.version.description) · \(face.format.rawValue.uppercased())" + (style.files.count > 1 ? " · \(style.files.count) Dateien" : "") }
    private var label: String {
        switch state { case .off: ""; case .session: "bis Abmelden"; case .persistent: "dauerhaft"; case .system: "an"; case .disabled: "ausgeschaltet" }
    }

    var body: some View {
        HStack(spacing: Columns.gap) {
            if compact {
                VStack(alignment: .leading, spacing: 2) {
                    Specimen(face: face, text: face.style, size: 18).frame(maxWidth: .infinity, alignment: .leading)
                    Text(label.isEmpty ? meta : "\(meta) · \(label)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            } else {
                Color.clear.frame(width: Columns.chevron, height: 1)
                let probe = Specimen(face: face, text: sample.isEmpty ? FamilyName.split(face.family).0 : sample, size: stacked ? 24 : 18).frame(maxWidth: .infinity, alignment: .leading).clipped().accessibilityHidden(true)
                if stacked {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { Text(face.style).font(.system(size: 12)).layoutPriority(1); Text(meta).font(.system(size: 11)).foregroundStyle(.secondary) }.lineLimit(1)
                        probe
                    }
                } else {
                    Text(face.style).font(.system(size: 12)).lineLimit(1).frame(width: Columns.name, alignment: .leading).help(meta)
                    probe
                }
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: Columns.state, alignment: .trailing)
            }
            HeartButton(names: [face.psName], what: face.fullName, size: Columns.button, visible: hover)
            Switch(label: face.fullName, on: state != .off && state != .disabled, small: true) { model.setActive([.face(face.psName)], $0) }
                .frame(width: compact ? 28 : Columns.toggle, alignment: .trailing)
        }
        .frame(height: compact ? 50 : stacked ? 60 : 34).padding(.horizontal, compact ? 8 : UI.margin)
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
    private struct StateKey: Equatable { let path: String, active: Set<String> }
    @ViewBuilder private func fileActions(_ f: CatalogFace) -> some View {
        Button("Genau diese Datei aktivieren", systemImage: "doc") { model.activate(file: f.path, .session) }
        Button("Diese Datei künftig bevorzugen", systemImage: "star") { model.prefer(f.path) }
        Button("Im Finder zeigen", systemImage: "folder") { model.reveal(f.path) }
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
