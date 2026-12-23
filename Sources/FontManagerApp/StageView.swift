import AppKit
import FontActivation
import FontManagerCore
import FontPreview
import FontStore
import SwiftUI

enum StageTab: String, CaseIterable { case overview = "Übersicht", playground = "Playground", glyphs = "Glyphen", details = "Details" }

/// Großansicht einer Familie: Die Kachel wächst, bis sie den ganzen Bereich füllt, dann erscheinen Übersicht, Playground, Glyphen und Details auf ihrer Farbe.
struct StageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.colorScheme) private var scheme
    let stage: Stage, inset: CGFloat
    /// 0: Kachel, 1: ganze Fläche
    @State private var grown: CGFloat = 0
    @State private var shown = false
    @State private var edge = Edge.trailing
    @State private var states: [FontState] = []
    @FocusState private var focused: Bool

    private var tone: (Color, Color) { model.tone(stage.family) }

    private func close() {
        guard !calm else { model.deep = false; model.stage = nil; return }
        withAnimation(.easeOut(duration: 0.2)) { shown = false }
        withAnimation(.smooth(duration: 0.4).delay(0.04)) { grown = 0; model.deep = false } completion: { if model.stage == stage { model.stage = nil } }
    }
    private func pick(_ t: StageTab) {
        let all = StageTab.allCases
        edge = (all.firstIndex(of: t) ?? 0) > (all.firstIndex(of: model.stageTab) ?? 0) ? .trailing : .leading
        withAnimation(calm ? nil : .snappy(duration: 0.3)) { model.stageTab = t }
    }

    var body: some View {
        let faces = model.styles(stage.family).map(\.face), face = Specimen.regular(faces), ink = tone.1
        // Helle Schrift auf kräftigem Grund: Bedienelemente rechnen dann wie im dunklen Modus
        let dark = model.colorMode == .none ? scheme == .dark : Palette.isLight(ink)
        GeometryReader { g in
            let full = CGRect(origin: .zero, size: g.size)
            let from = stage.from ?? CGRect(x: inset + (g.size.width - inset) * 0.3, y: g.size.height * 0.3, width: (g.size.width - inset) * 0.4, height: g.size.height * 0.4)
            Growth(grown: grown, from: from, full: full, tone: tone, glyphs: stage.text.isEmpty ? Path() : face.map { FontCache.single($0, stage.text) } ?? Path(), center: CGPoint(x: inset + (g.size.width - inset) / 2, y: g.size.height * 0.46), fades: stage.text.isEmpty)
            if shown {
                VStack(spacing: 0) {
                    bar(faces).zIndex(1)
                    ZStack {
                        switch model.stageTab {
                        case .overview: StageOverview(family: stage.family, faces: faces, ink: ink).transition(.push(from: edge))
                        case .playground:
                            if let face { Playground(faces: faces, start: face, ink: ink).transition(.push(from: edge)) }
                        case .glyphs:
                            if let face {
                                StageFaceTab(faces: faces, initial: face) { _, handle in GlyphView(handle: handle, large: true) }
                                    .transition(.push(from: edge))
                            }
                        case .details:
                            if let face {
                                StageFaceTab(faces: faces, initial: face) { f, handle in FontDetailsView(handle: handle, face: f, compact: false) }
                                    .transition(.push(from: edge))
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).swipeTabs(StageTab.allCases, model.stageTab, level: 1, pick)
                }
                .padding(.leading, inset)
                .foregroundStyle(ink).environment(\.signal, Signal(fill: ink, ink: tone.0, text: ink))
                .environment(\.colorScheme, dark ? .dark : .light)
                .transition(.haze)
            }
        }
        .contentShape(Rectangle())
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.escape) { close(); return .handled }
        .onAppear {
            focused = true
            withAnimation(calm ? nil : .smooth(duration: 0.5)) { grown = 1; model.deep = true }
            withAnimation(calm ? nil : .smooth(duration: 0.42).delay(0.16)) { shown = true }
        }
        .onChange(of: model.stageClose) { close() }
        .task(id: model.catalog.activePaths) {
            var s: [FontState] = []
            if let m = model.manager { for f in faces { s.append(await m.state(of: f)) } }
            states = s
        }
        .accessibilityAddTraits(.isModal)
    }

    private var mode: ActivationMode? {
        let s = Set(states.map { s -> ActivationMode in switch s { case .off, .disabled: .off; case .session: .session; case .persistent, .system: .persistent } })
        return s.count == 1 ? s.first : nil
    }

    private func bar(_ faces: [CatalogFace]) -> some View {
        HStack(spacing: 8) {
            Button("Zurück", systemImage: "chevron.left") { close() }.buttonStyle(.flatRound).help("Zurück (Esc)")
            FamilyName.text(stage.family).font(.system(size: 15, weight: .semibold)).lineLimit(1).frame(maxWidth: 210, alignment: .leading).padding(.leading, 6)
            Spacer(minLength: 8)
            PillTabs(options: StageTab.allCases.map { ($0, $0.rawValue) }, value: model.stageTab, pick: pick).fixedSize()
            Spacer(minLength: 8)
            ColorButton()
            HeartButton(names: faces.map(\.psName), what: stage.family, size: UI.control)
            Menu { SetChoices(keys: [.family(stage.family)]) } label: { Label { Text("Zum Set hinzufügen") } icon: { Image(nsImage: SetIcon.image) } }
                .menuStyle(.button).buttonStyle(FlatButton(shape: .round, quiet: true)).menuIndicator(.hidden).help("Zum Set hinzufügen")
            ActivationButtons(family: stage.family, mode: mode, on: states.filter { $0 != .off && $0 != .disabled }.count, all: states.count, bare: true)
        }
        .padding(.leading, model.sidebar ? UI.margin : 86).padding(.trailing, UI.margin).frame(height: TopBar.height + 8)
    }
}

/// Schnitt-Auswahl für Glyphen und Details in der Großansicht.
private struct StageFaceTab<Content: View>: View {
    let faces: [CatalogFace]
    let initial: CatalogFace
    @ViewBuilder let content: (CatalogFace, FontHandle) -> Content
    @State private var faceID: Int64?

    var body: some View {
        let face = faces.first { $0.id == faceID } ?? initial
        if let handle = try? FontHandle(path: face.path, index: face.index) {
            VStack(spacing: 12) {
                HStack {
                    Choice(name: "Schnitt", value: face.style) {
                        ForEach(faces) { f in Button(f.style) { faceID = f.id } }
                    }.frame(maxWidth: 320)
                    Spacer()
                }.padding(.horizontal, 40).padding(.top, 8)
                content(face, handle).id(face.id)
            }
        } else {
            Text("Vorschau nicht möglich").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Scharf werden beim Erscheinen, verschwimmen beim Gehen. Dadurch löst sich die Kachel in den Inhalt auf, statt überblendet zu werden.
struct Haze: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.blur(radius: on ? 22 : 0).opacity(on ? 0 : 1).scaleEffect(on ? 0.97 : 1) }
}
extension AnyTransition { static var haze: AnyTransition { .modifier(active: Haze(on: true), identity: Haze(on: false)) } }

/// Die wachsende Kachel. Ihre Zeichen wachsen mit und verschwimmen, während der Inhalt scharf wird.
struct Growth: View, Animatable {
    var grown: CGFloat
    let from: CGRect, full: CGRect, tone: (Color, Color), glyphs: Path, center: CGPoint
    /// Aus der Liste heraus gibt es keine Kachel, dann färbt sich die Zeile, während sie wächst
    let fades: Bool
    nonisolated var animatableData: CGFloat { get { grown } set { grown = newValue } }
    var body: some View {
        Canvas { c, _ in
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * grown }
            let r = CGRect(x: mix(from.minX, full.minX), y: mix(from.minY, full.minY), width: mix(from.width, full.width), height: mix(from.height, full.height))
            c.opacity = fades ? Tiles.rise(grown, 0, 0.3) : 1
            c.fill(Path(roundedRect: r, cornerRadius: mix(min(from.width * 0.14, 30), 0), style: .continuous), with: .color(tone.0))
            let b = glyphs.boundingRect, alpha = 1 - Tiles.rise(grown, 0.3, 0.85)
            guard b.width > 0, alpha > 0 else { return }
            let s = mix(min(from.height * Tiles.type / 100, from.width * 0.83 / b.width), min(full.height * 0.6 / b.height, full.width * 0.6 / b.width))
            c.opacity *= alpha
            // Unter der Zeile mit dem Namen sitzen die Zeichen auf der Kachel etwas höher
            let y = from.midY - from.height * 0.045 * Tiles.rise(from.height, 84, 112)
            c.drawLayer { g in
                let blur = 30 * Tiles.rise(grown, 0.15, 0.8)
                if blur > 0.5 { g.addFilter(.blur(radius: blur)) }
                let s0 = min(from.height * Tiles.type / 100, from.width * 0.83 / b.width), x = from.height > 100 ? from.minX + max(8, from.height * 0.085) + b.width * s0 / 2 : from.midX
                g.fill(glyphs.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: mix(x, center.x) - b.midX * s, ty: mix(y, center.y))), with: .color(tone.1))
            }
        }
    }
}

/// Alles über die Familie auf einer Seite: bearbeitbare Probe, Eckdaten mit Symbolen, Sets, Zeichen, Wasserfall und Schnitte.
struct StageOverview: View {
    @Environment(AppModel.self) private var model
    let family: String, faces: [CatalogFace], ink: Color
    private static let reading = "Über die Straße führt ein schmaler Weg zum Fluss. Dort saß an Frühlingstagen häufig ein älterer Schriftsetzer, der von Größen, Zurichtung und Grauwert erzählte. „Man sieht es nicht“, sagte er, „aber man spürt es beim Lesen.“"
    private static let waterfallSamples = [
        "Schweizerdeutsch (Eigenbezeichnung Schwyzerdütsch, Schwiizertütsch, Schwyzerdüütsch) ist eine Sammelbezeichnung für die in der Deutschschweiz von allen Gesellschaftsschichten gesprochenen alemannischen Dialekte.",
        "Über die Straße führt ein schmaler Weg zum Fluss. Dort saß an Frühlingstagen häufig ein älterer Schriftsetzer, der von Größen, Zurichtung und Grauwert erzählte.",
        "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich – 1.234.567,89 € für 50 % Übermaß? Außergewöhnliche Maßstäbe gelten für Überschriften und Mengentext.",
        "Gutenberg setzte die ersten Zeilen noch mit beweglichen Lettern aus Blei. Heute entscheidet oft ein Augenblick über Lesbarkeit, Rhythmus und Ausdruck auf dem Bildschirm."
    ]


    private struct Fact: Identifiable {
        var id: String { label }
        let icon: String, label: String, value: String
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    private var facts: [Fact] {
        let form = model.catalog.forms[family], m = form?.metrics
        let weights = faces.filter { !$0.italic }.map(\.weight), axes = Set(faces.flatMap(\.axes))
        var out: [Fact] = []
        if let f = form, f.form != .unclear { out.append(Fact(icon: "paintbrush", label: "Stil", value: f.form.label)) }
        out.append(Fact(icon: "character.magnify", label: "Klasse", value: ""))
        let foundry = model.familyFoundry(family)
        if !foundry.isEmpty { out.append(Fact(icon: "building.2", label: "Foundry", value: foundry)) }
        let italics = faces.filter(\.italic).count
        out.append(Fact(icon: "square.stack.3d.up", label: "Schnitte", value: "\(faces.count)" + (italics > 0 ? ", davon \(italics) kursiv" : "")))
        if let a = weights.min(), let b = weights.max() {
            out.append(Fact(icon: "lineweight", label: "Strichstärken", value: WeightName.label(a) == WeightName.label(b) ? WeightName.label(a) : "\(WeightName.label(a)) bis \(WeightName.label(b))"))
        }
        out.append(Fact(icon: "slider.horizontal.3", label: "Variable", value: axes.isEmpty ? "Nein" : AxisName.list(axes)))
        if let m {
            out.append(Fact(icon: "circle.lefthalf.filled", label: "Kontrast", value: "1 : " + m.contrast.formatted(.number.precision(.fractionLength(1)))))
            out.append(Fact(icon: "textformat.size", label: "x-Höhe", value: percent(m.xHeight) + " der Versalhöhe"))
        }
        if let f = faces.first {
            out.append(Fact(icon: "number", label: "Zeichen", value: f.glyphs.formatted()))
            out.append(Fact(icon: "doc", label: "Datei", value: "\(f.format.rawValue.uppercased()), Version \(f.version.description)"))
        }
        return out
    }
    private func heading(_ s: String, icon: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12)) }
            Text(s).font(.system(size: 13, weight: .medium))
        }.opacity(0.65).accessibilityAddTraits(.isHeader)
    }

    /// Wählt bis zu `count` repräsentative Schnitte über die verfügbaren Strichstärken (wie im Wasserfall-Muster).
    private func waterfallFaces(from styles: [StyleGroup], count: Int) -> [CatalogFace] {
        let regular = styles.map(\.face).filter { !$0.italic }.sorted { $0.weight < $1.weight }
        let pool = regular.isEmpty ? styles.map(\.face) : regular
        guard pool.count > count, count > 1 else { return Array(pool.prefix(count)) }
        return (0..<count).map { pool[$0 * (pool.count - 1) / (count - 1)] }
    }

    var body: some View {
        let face = Specimen.regular(faces)
        let styles = model.styles(family)
        let sets = model.sets(of: family)
        let baseHero = FamilyName.split(family).0
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                if let face, let f = FontCache.font(face, 128) {
                    Text(baseHero).font(Font(f)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 16) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 24, alignment: .topLeading)], alignment: .leading, spacing: 16) {
                        ForEach(facts) { f in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.label).font(.system(size: 11.5)).opacity(0.55)
                                if f.label == "Klasse" { StyleMenu(family: family) } else { Text(f.value).font(.system(size: 14, weight: .medium)).lineLimit(2) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: f.label == "Klasse" ? .contain : .combine)
                        }
                    }
                    if !sets.isEmpty {
                        Flow(spacing: 8) {
                            ForEach(sets) { s in
                                Button {
                                    model.stageClose += 1
                                    model.section = .set(s.id)
                                } label: {
                                    HStack(spacing: 7) {
                                        SetMark(id: s.id, size: 15)
                                        Text(s.name).font(.system(size: 13, weight: .medium))
                                    }
                                }.buttonStyle(FlatButton(size: 28))
                            }
                        }
                    }
                }
                if let face, let big = FontCache.font(face, 44), let mid = FontCache.font(face, 24), let small = FontCache.font(face, 14.5) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            heading("Zeichen")
                            Spacer()
                            Button("Alle Glyphen ansehen", systemImage: "square.grid.3x3") {
                                withAnimation(model.demo ? nil : .snappy(duration: 0.3)) { model.stageTab = .glyphs }
                            }.buttonStyle(FlatButton(quiet: true, size: 26))
                        }
                        Text("ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 ÄÖÜäöüß &@€%§ .,:;!? „“»« ()[]")
                            .font(Font(big)).lineSpacing(8)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        heading("Im Text")
                        HStack(alignment: .top, spacing: 36) {
                            Text(Self.reading).font(Font(mid)).lineSpacing(7).frame(maxWidth: .infinity, alignment: .leading)
                            Text(Self.reading).font(Font(small)).lineSpacing(5).frame(width: 280, alignment: .leading)
                        }
                    }
                }
                if !styles.isEmpty {
                    VStack(alignment: .leading, spacing: 24) {
                        heading("Wasserfall")
                        waterfallTier(faces: waterfallFaces(from: styles, count: 4), size: 12, lineHeight: 1.32, lineLimit: 14)
                        waterfallTier(faces: waterfallFaces(from: styles, count: 3), size: 20, lineHeight: 1.24, lineLimit: 9)
                        waterfallTier(faces: waterfallFaces(from: styles, count: 2), size: 30, lineHeight: 1.18, lineLimit: 6)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading("Schnitte")
                    LazyVStack(spacing: 0) { ForEach(styles) { StageStyle(style: $0) } }.padding(.horizontal, -12)
                }
            }.padding(.horizontal, 40).padding(.top, 16).padding(.bottom, 60)
        }.softEdges(14, 30)
    }

    @ViewBuilder
    private func waterfallTier(faces tierFaces: [CatalogFace], size: CGFloat, lineHeight: CGFloat, lineLimit: Int) -> some View {
        HStack(alignment: .top, spacing: 22) {
            ForEach(Array(tierFaces.enumerated()), id: \.offset) { idx, f in
                if let ct = FontCache.font(f, size) {
                    let copy = Self.waterfallSamples[idx % Self.waterfallSamples.count] + " " + Self.waterfallSamples[(idx + 1) % Self.waterfallSamples.count]
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(f.style) \(Int(size)) pt")
                            .font(.system(size: 11, weight: .medium)).opacity(0.55).lineLimit(1)
                        Text(copy)
                            .font(Font(ct))
                            .lineSpacing(max(2, size * (lineHeight - 1)))
                            .lineLimit(lineLimit)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

struct StageStyle: View {
    @Environment(AppModel.self) private var model
    let style: StyleGroup
    @State private var hover = false
    var body: some View {
        let f = style.face, on = model.catalog.activePaths.contains(f.path)
        HStack(spacing: 16) {
            Specimen(face: f, text: f.style, size: 34).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(WeightName.label(f.weight)) · \(f.weight)").font(.system(size: 12)).monospacedDigit().opacity(0.65)
            Switch(label: f.fullName, on: on, small: true) { model.setActive([.face(f.psName)], $0) }
        }
        .padding(.horizontal, 12).frame(height: 58)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(Color.primary.opacity(hover ? 0.07 : 0)))
        .onHover { hover = $0 && !model.demo }.animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Freies Ausprobieren: Text direkt in der Schrift schreiben, rechts alle Regler
struct Playground: View {
    @Environment(AppModel.self) private var model
    let faces: [CatalogFace], start: CatalogFace, ink: Color
    @AppStorage("playground.text") private var text = "Größte Überraschung: spätes, süßes Öl"
    @State private var faceID: Int64?
    @State private var sampleIndex = 0
    @State private var settings: TextSettings = { var s = TextSettings(); s.size = 96; s.lineHeight = 1.1; s.hyphenation = false; return s }()

    private static let placeholders = [
        "Größte Überraschung: spätes, süßes Öl",
        "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich",
        "Über die Straße führt ein schmaler Weg zum Fluss. Dort saß an Frühlingstagen häufig ein älterer Schriftsetzer, der von Größen, Zurichtung und Grauwert erzählte.",
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 &?!ßäöü@€"
    ]

    var body: some View {
        let face = faces.first { $0.id == faceID } ?? start
        if let handle = try? FontHandle(path: face.path, index: face.index) {
            let axes = handle.axes().filter { !$0.hidden }, base = handle.variation(), features = handle.features()
            HStack(spacing: 0) {
                TypeArea(text: $text, handle: handle, settings: shown(base), ink: NSColor(ink)).padding(.leading, 34).padding(.trailing, 20).padding(.vertical, 12)
                ScrollView {
                    VStack(spacing: 8) {
                        Choice(name: "Schnitt", value: face.style) { ForEach(faces) { f in Button(f.style) { faceID = f.id; settings.axes = [:] } } }
                        Button("Platzhaltertext", systemImage: "text.quote") {
                            let next = (sampleIndex + 1) % Self.placeholders.count
                            sampleIndex = next
                            text = Self.placeholders[next]
                        }.buttonStyle(FlatButton(wide: true)).help("Setzt einen Beispieltext ein (Klick wechselt zwischen kurz, Pangramm, Lesetext und Zeichen)")
                        Regler(name: "Größe", value: $settings.size, range: 10...480, unit: " pt")
                        Regler(name: "Zeilenabstand", value: $settings.lineHeight, range: 0.6...2.5, step: 0.05)
                        Regler(name: "Laufweite", value: $settings.tracking, range: -120...400)
                        Segments(label: "Satz", options: [(.left, "Linksbündig", "text.alignleft"), (.center, "Mittig", "text.aligncenter"), (.right, "Rechtsbündig", "text.alignright"), (.justified, "Blocksatz", "text.justify")],
                                 value: settings.alignment, quiet: true) { settings.alignment = $0 }
                        if !axes.isEmpty {
                            title("Achsen")
                            ForEach(axes) { a in
                                Regler(name: AxisName.label(a.tag), value: Binding(get: { settings.axes[a.tag] ?? base[a.tag] ?? a.standard }, set: { settings.axes[a.tag] = $0 }),
                                       range: a.min...max(a.max, a.min + 0.001), step: a.max - a.min > 20 ? 1 : 0.01)
                            }
                        }
                        if !features.isEmpty {
                            title("OpenType")
                            Flow {
                                ForEach(features) { f in
                                    let on = (settings.features[f.tag] ?? (TextPreview.standard.contains(f.tag) ? 1 : 0)) == 1
                                    Button(f.tag) { settings.features[f.tag] = on ? 0 : 1 }.buttonStyle(FlatButton(on: on, size: 26)).help(f.name).accessibilityLabel(f.name).accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(16)
                }.softEdges()
                .frame(width: 300).fixedSize(horizontal: false, vertical: false)
                .background(RoundedRectangle(cornerRadius: UI.card, style: .continuous).fill(Color.primary.opacity(0.06)))
                .padding(.trailing, UI.margin).padding(.bottom, UI.margin).padding(.top, 4)
            }
        } else { Text("Vorschau nicht möglich").frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 12, weight: .medium)).opacity(0.65).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.leading, 4) }
    /// Immer alle Achsen setzen, sonst fällt eine benannte Instanz auf den Grundwert zurück
    private func shown(_ base: [String: Double]) -> TextSettings {
        var s = settings
        s.axes = base.isEmpty ? [:] : base.merging(settings.axes) { $1 }
        return s
    }
}

/// Textfläche von AppKit, weil sich dort Laufweite, Achsen und OpenType-Funktionen an einer Schrift aus der Datei setzen lassen
struct TypeArea: NSViewRepresentable {
    @Binding var text: String
    let handle: FontHandle, settings: TextSettings, ink: NSColor
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), v = s.documentView as! NSTextView
        s.drawsBackground = false; s.hasVerticalScroller = true; s.hasHorizontalScroller = false; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        v.drawsBackground = false; v.isRichText = false; v.importsGraphics = false; v.allowsUndo = true
        v.isHorizontallyResizable = false; v.textContainer?.widthTracksTextView = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.isAutomaticTextReplacementEnabled = false; v.isContinuousSpellCheckingEnabled = false
        v.textContainerInset = NSSize(width: 0, height: 10)
        v.string = text
        v.delegate = context.coordinator
        v.setAccessibilityLabel("Text zum Ausprobieren")
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        guard let v = s.documentView as? NSTextView else { return }
        context.coordinator.area = self
        if v.string != text { v.string = text }
        context.coordinator.style(v)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var area: TypeArea
        private var drawn: (String, TextSettings, NSColor, String)?
        init(_ a: TypeArea) { area = a }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            area.text = v.string
            drawn = nil
            style(v)
        }
        func style(_ v: NSTextView) {
            let key = (area.handle.path + (CTFontCopyPostScriptName(area.handle.font) as String), area.settings, area.ink, v.string)
            if let d = drawn, d.0 == key.0, d.1 == key.1, d.2 == key.2, d.3 == key.3 { return }
            drawn = key
            var block = LayoutTemplate.all[0].blocks[0]
            block.text = v.string.isEmpty ? " " : v.string
            let a = TextLayout(area.handle, area.settings).attributed(block, color: area.ink)
            v.typingAttributes = a.attributes(at: 0, effectiveRange: nil)
            v.insertionPointColor = area.ink
            guard !v.string.isEmpty, let store = v.textStorage else { return }
            store.beginEditing()
            a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attributes, range, _ in store.setAttributes(attributes, range: range) }
            store.endEditing()
        }
    }
}
