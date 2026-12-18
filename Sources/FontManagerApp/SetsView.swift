import FontManagerCore
import FontStore
import SwiftUI

/// Alle Sets als flache Ordner. Die Blätter zeigen die ersten Schriften des Sets und schauen beim Überfahren etwas weiter heraus.
/// Neben dem letzten erscheint über leerem Raum ein zarter Ordner, aus dem ein neues Set wird.
struct SetsView: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false
    @State private var inside = false
    /// Ordner unter dem Zeiger
    @State private var over: Int64?
    var body: some View {
        let sets = model.catalog.sets.filter { $0.parentId == nil } + model.catalog.sets.filter { $0.parentId != nil }
        GeometryReader { g in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: UI.margin)], spacing: UI.margin) {
                    ForEach(sets) { s in SetFolder(set: s) { on in if on { over = s.id } else if over == s.id { over = nil } } }
                    NewSetFolder(near: sets.isEmpty || (inside && over == nil) || model.demoHover == "set:") { creating = true }
                }
                .padding(UI.margin).padding(.bottom, 40).frame(minHeight: g.size.height - 70, alignment: .top)
                .contentShape(Rectangle())
                .onContinuousHover { p in if case .active = p { if !inside, !model.demo { inside = true } } else { inside = false } }
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                PageTitle(title: "Sets", text: sets.isEmpty ? "Ein Set sammelt Schriften, etwa für ein Projekt. Ein Schalter macht alle zusammen an und aus." : "Schriften für Projekte und Anlässe, zusammen ein- und ausschaltbar")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, UI.margin).padding(.top, 8).padding(.bottom, 4)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .sheet(isPresented: $creating) { NewSetSheet() }
    }
}

/// Der zarte Ordner: unsichtbar, bis der Zeiger in der Nähe ist. Ein Klick macht ihn zum Namensfeld, Eingabe legt das Set an und öffnet es.
struct NewSetFolder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    let near: Bool
    /// Ausführliches Anlegen mit Regel und Ort
    let more: () -> Void
    @State private var hover = false
    @State private var naming = false
    @State private var name = ""
    @FocusState private var focused: Bool
    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { naming = false; return }
        model.createSet(named: n)
        (naming, name) = (false, "")
    }
    var body: some View {
        let lit = hover || naming
        ZStack {
            FolderShape().fill(Color.primary.opacity(lit ? 0.075 : 0.045))
            if naming {
                VStack(spacing: 12) {
                    TextField("Name des Sets", text: $name).textFieldStyle(.plain).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center).focused($focused).onAppear { focused = true }
                        .onSubmit(create).onKeyPress(.escape) { (naming, name) = (false, ""); return .handled }
                    HStack(spacing: 6) {
                        Button("Anlegen", action: create).buttonStyle(FlatButton(on: true, size: 28)).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Mit Regel …") { naming = false; more() }.buttonStyle(FlatButton(quiet: true, size: 28)).help("Ein Set, das sich selbst füllt")
                    }
                }.padding(.horizontal, 20).padding(.top, 12)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium))
                    Text("Neues Set").font(.system(size: 13, weight: .medium))
                }.foregroundStyle(.secondary).padding(.top, 12)
            }
        }
        .frame(height: 180).contentShape(FolderShape())
        .onTapGesture { if !naming { naming = true; focused = true } }
        .allowsWindowActivationEvents(true)
        .onHover { hover = $0 && !model.demo }
        .opacity(near || lit ? 1 : 0).scaleEffect(near || lit || calm ? 1 : 0.97)
        .animation(calm ? nil : .smooth(duration: 0.35), value: near || lit).animation(.easeOut(duration: 0.2), value: hover).animation(calm ? nil : .snappy(duration: 0.25), value: naming)
        .onChange(of: naming) { if naming { focused = true } }
        .accessibilityElement(children: .contain).accessibilityLabel("Neues Set").accessibilityAddTraits(.isButton).accessibilityAction { naming = true }
    }
}

/// Umriss eines Ordners mit Reiter links oben
struct FolderShape: Shape {
    var tab: CGFloat = 0.42, drop: CGFloat = 14, radius: CGFloat = 10
    func path(in r: CGRect) -> Path {
        var p = Path()
        let t = r.minX + r.width * tab, k = min(1, r.width / 120)
        p.move(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: t, y: r.minY), radius: radius)
        p.addLine(to: CGPoint(x: t - 8 * k, y: r.minY))
        p.addCurve(to: CGPoint(x: t + 18 * k, y: r.minY + drop), control1: CGPoint(x: t + 5 * k, y: r.minY), control2: CGPoint(x: t + 5 * k, y: r.minY + drop))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY + drop), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
        p.closeSubpath()
        return p
    }
}

/// Ordner mit drei Schriftblättern. Die Front ist Milchglas: Was dahinter steckt, schimmert nur noch weich durch.
struct FolderArt: View, Animatable {
    let tone: Palette.Tone, letters: [(Path, Path)], dark: Bool
    var lift: CGFloat
    nonisolated var animatableData: CGFloat { get { lift } set { lift = newValue } }

    private func sheets(_ c: GraphicsContext, _ size: CGSize) {
        let w = (size.width - 40) / 3
        for (i, l) in letters.enumerated() {
            let box = CGRect(x: 12 + CGFloat(i) * (w + 8), y: 34 - lift, width: w, height: 104)
            c.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(.white))
            for (p, y) in [(l.0, 27.0), (l.1, 71.0)] {
                let b = p.boundingRect
                guard b.width > 0 else { continue }
                let s = min(0.31, (w - 14) / b.width, 32 / b.height)
                c.fill(p.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: box.midX, ty: box.minY + y)), with: .color(.black))
            }
        }
    }

    var body: some View {
        Canvas { c, size in
            c.fill(FolderShape().path(in: CGRect(origin: .zero, size: size)), with: .color(tone.back))
            sheets(c, size)
            let box = CGRect(x: 0, y: 84, width: size.width, height: size.height - 84)
            let front = UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 8).path(in: box)
            c.drawLayer { g in
                g.clip(to: front)
                g.fill(front, with: .color(tone.back))
                g.drawLayer { b in b.addFilter(.blur(radius: 7)); sheets(b, size) }
                g.fill(front, with: .color(tone.front.opacity(dark ? 0.66 : 0.58)))
                g.stroke(front, with: .color(.white.opacity(dark ? 0.16 : 0.6)), lineWidth: 2)
            }
        }
    }
}

struct SetFolder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.colorScheme) private var scheme
    let set: FontSet
    /// Meldet, ob der Zeiger auf diesem Ordner ist
    var point: (Bool) -> Void = { _ in }
    @State private var hovering = false
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        let tone = Palette.folder(set.id), faces = model.catalog.keys(inSet: set.id).flatMap { model.catalog.faces(for: $0) }
        let families = faces.reduce(into: [String]()) { if !$0.contains($1.family) { $0.append($1.family) } }
        let hover = hovering || model.demoHover == "set:\(set.name)"
        let parent = set.parentId.flatMap { model.catalog.set($0)?.name }
        Button { model.section = .set(set.id) } label: {
            FolderArt(tone: tone, letters: families.prefix(3).map { f in
                let face = Specimen.regular(model.faces(f))
                return (face.map { FontCache.outline($0, "Aa") } ?? Path(), face.map { FontCache.outline($0, "Rg") } ?? Path())
            }, dark: scheme == .dark, lift: hover && !calm ? 4 : 0)
                .animation(calm ? nil : .snappy(duration: 0.22), value: hover).frame(height: 180)
        }
        .buttonStyle(FolderPress())
        .overlay(alignment: .bottom) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(set.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if set.isSmart { Image(systemName: "gearshape").font(.system(size: 11)).help("Smart Set, füllt sich selbst") }
                    }
                    Text([parent, UI.count(families.count, "Familie", "Familien")].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 12)).opacity(0.7).lineLimit(1)
                }.allowsHitTesting(false)
                Spacer()
                Switch(label: "Set \(set.name)", on: model.activeSets.contains(set.id)) { $0 ? model.activateSet(set.id, .session) : model.deactivateSet(set.id) }
            }.padding(.horizontal, 14).frame(height: 68)
        }
        .onHover { hovering = $0 && !model.demo; point($0) }
        .accessibilityLabel("Set \(set.name), \(UI.count(families.count, "Familie", "Familien"))")
        .contextMenu { SetMenu(set: set) { name = set.name; renaming = true } }
        .alert("Set umbenennen", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Umbenennen") { let (n, id) = (name, set.id); model.edit { try $0.renameSet(id, to: n) } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    struct FolderPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.brightness(configuration.isPressed ? -0.05 : 0).contentShape(Rectangle()).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

struct SetMenu: View {
    @Environment(AppModel.self) private var model
    let set: FontSet
    let rename: () -> Void
    var body: some View {
        let id = set.id
        Button("Bis zum Abmelden aktivieren", systemImage: "power") { model.activateSet(id, .session) }
        Button("Dauerhaft aktivieren", systemImage: "pin") { model.activateSet(id, .persistent) }
        Button("Deaktivieren", systemImage: "poweroff") { model.deactivateSet(id) }
        Divider()
        Button("Umbenennen …", systemImage: "pencil", action: rename)
        Menu("Verschieben nach", systemImage: "arrow.turn.down.right") {
            Button("Oberste Ebene") { model.edit { try $0.moveSet(id, to: nil) } }
            ForEach(model.catalog.sets.filter { $0.id != id && !$0.isSmart }) { t in Button(t.name) { model.edit { try $0.moveSet(id, to: t.id) } } }
        }
        Button("Set löschen (Schriften bleiben)", systemImage: "trash") { model.edit { try $0.deleteSet(id) } }
    }
}

struct NewSetSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rule = ""
    @State private var parent: Int64?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle(title: "Neues Set")
            FlatField(prompt: "Name", text: $name)
            FlatField(prompt: "Regel, damit sich das Set selbst füllt, z. B. tag:elegant (optional)", text: $rule)
            Choice(name: "Liegt in", value: parent.flatMap { model.catalog.set($0)?.name } ?? "Oberste Ebene") {
                Button("Oberste Ebene") { parent = nil }
                ForEach(model.catalog.sets.filter { !$0.isSmart }) { s in Button(s.name) { parent = s.id } }
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.buttonStyle(.flat).keyboardShortcut(.cancelAction)
                Button("Anlegen") { model.createSet(name, parent: parent, rule: rule); dismiss() }
                    .buttonStyle(.flatMain).disabled(name.isEmpty).keyboardShortcut(.defaultAction)
            }.padding(.top, 8)
        }.padding(24).frame(width: 520).background(UI.page)
    }
}

/// Auswahlfeld: Name links, gewählter Wert und Pfeile rechts
struct Choice<M: View>: View {
    let name: String, value: String
    @ViewBuilder let menu: M
    var body: some View {
        Menu { menu } label: {
            FieldRow(name: name) { HStack(spacing: 8) { Text(value); Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) } }
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(name).accessibilityValue(value)
    }
}
