import AppKit
import SwiftUI

/// Gemeinsame Maße und Farben. Alles ist flach, Trennung nur über Abstand und Flächen.
/// Bedienelemente sind ganz rund: Kreise für Symbole, Kapseln für alles andere.
enum UI {
    /// Seitenrand des Hauptbereichs und der Tabelle
    static let margin: CGFloat = 24
    /// Zeilen und kleine Flächen
    static let radius: CGFloat = 12
    /// Größere Flächen wie Filter und Vorschau
    static let card: CGFloat = 20
    /// Höhe aller Felder, Regler und Knöpfe
    static let control: CGFloat = 34

    static let page = dynamic(0xFFFFFF, 0x1A1A1B)
    static let panel = dynamic(0xF7F7F6, 0x212122)
    static let line = Color.primary.opacity(0.10)
    /// Akzentfarbe: das Blau von macOS. Für alles, was an oder gewählt ist, und für den Hauptknopf.
    static let active = Color(nsColor: .systemBlue)

    static func dynamic(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let h = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1)
        })
    }
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }
}

/// Flache Farben für Set-Ordner und Stöbern
enum Palette {
    struct Tone { let back: Color, front: Color }
    /// Ohne Blau, das bleibt der Akzentfarbe vorbehalten. Hinten kräftig, vorne hell; im dunklen Modus gedeckter
    static let folders: [Tone] = [
        .init(back: UI.dynamic(0xFFBE98, 0x8A4B2C), front: UI.dynamic(0xFFE0CE, 0xA75E3A)),
        .init(back: UI.dynamic(0xD8D1C3, 0x5E594F), front: UI.dynamic(0xECE7DC, 0x777063)),
        .init(back: UI.dynamic(0xBFE3AC, 0x44703A), front: UI.dynamic(0xDCEFD3, 0x568A4A)),
        .init(back: UI.dynamic(0xF9B4CE, 0x8E3F60), front: UI.dynamic(0xFCDCE8, 0xAA5076)),
        .init(back: UI.dynamic(0xC2B2F7, 0x56479A), front: UI.dynamic(0xE0D8FB, 0x6B5BB5)),
        .init(back: UI.dynamic(0xF7DE5A, 0x857118), front: UI.dynamic(0xFBF0A6, 0xA18B27)),
    ]
    static func folder(_ id: Int64) -> Tone { folders[Int(id % Int64(folders.count))] }

    /// Grund und Schriftfarbe der Kacheln beim Stöbern
    static let tiles: [(Color, Color)] = [
        (0xFF9A8B, 0x5A1010), (0x1F4FD8, 0xFFFFFF), (0xF7DE5A, 0x1A1A1B), (0x0B7A66, 0xF4F7A8), (0xF9B4CE, 0xB3123F), (0x3A3A3C, 0xFFFFFF),
        (0xE6E4DF, 0x1A1A1B), (0x7A1A46, 0xFDBA7C), (0x9CCBFA, 0x14337F), (0xC2B2F7, 0x3A1D8A), (0xD62B2B, 0xFFFFFF), (0xBFE3AC, 0x0F4A2A),
    ].map { (UI.dynamic($0.0, $0.0), UI.dynamic($0.1, $0.1)) }
    /// Ist die Schriftfarbe hell, also der Grund dunkel oder kräftig?
    static func isLight(_ c: Color) -> Bool {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return false }
        return 0.2126 * n.redComponent + 0.7152 * n.greenComponent + 0.0722 * n.blueComponent > 0.5
    }
    /// Ohne Farbe
    static let plain = (UI.dynamic(0xF0F0F1, 0x2A2A2C), UI.dynamic(0x1A1A1B, 0xF2F2F2))
    /// Bleibt für eine Familie immer gleich
    static func tile(_ name: String) -> (Color, Color) { tiles[Int(name.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % UInt32(tiles.count))] }
}

// MARK: Rückmeldung

/// Ein Zustand, eine Antwort: Überfahren hellt die Fläche auf, Drücken vertieft sie und zieht den Knopf leicht zusammen, An ist blau.
struct Feedback {
    var hover = false, pressed = false, on = false, enabled = true
    var fill: Color {
        if on { return UI.active.opacity(pressed ? 0.7 : hover ? 0.85 : 1) }
        return Color.primary.opacity(pressed ? 0.18 : hover ? 0.11 : 0.055)
    }
    var ink: Color { on ? .white : .primary }
}

/// Farbe für „an“. Auf farbigem Grund (Großansicht) tritt die Schriftfarbe der Kachel an die Stelle des Blaus.
struct Signal: Sendable {
    var fill = UI.active, ink = Color.white
    /// Schrift auf ruhenden Knöpfen
    var text = Color.primary
}
private struct SignalKey: EnvironmentKey { static let defaultValue = Signal() }
extension EnvironmentValues { var signal: Signal { get { self[SignalKey.self] } set { self[SignalKey.self] = newValue } } }

/// Rund für Symbole, Pille für Text. `quiet` zeigt die Fläche erst beim Überfahren.
struct FlatButton: ButtonStyle {
    enum Shape { case round, pill }
    var shape = Shape.pill
    var on = false
    var quiet = false
    var size = UI.control
    /// Geöffnetes Menü: Fläche in Schriftfarbe, Symbol in Grundfarbe
    var inverse = false
    /// Füllt die ganze Breite
    var wide = false

    func makeBody(configuration: Configuration) -> some View { Face(style: self, label: configuration.label, pressed: configuration.isPressed) }

    struct Face<L: View>: View {
        let style: FlatButton, label: L, pressed: Bool
        /// Nur für das Übersichtsblatt der Zustände
        var forced: Feedback?
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var calm
        @Environment(\.signal) private var signal
        var body: some View {
            let f = forced ?? Feedback(hover: hover && enabled, pressed: pressed, on: style.on, enabled: enabled)
            label
                .labelStyle(FlatLabel(iconOnly: style.shape == .round))
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
                .foregroundStyle(style.inverse ? UI.page : f.on ? signal.ink : signal.text)
                .padding(.horizontal, style.shape == .round ? 0 : style.size < 30 ? 11 : 15)
                .frame(maxWidth: style.wide ? .infinity : nil)
                .frame(width: style.shape == .round ? style.size : nil, height: style.size)
                .background(Capsule().fill(style.inverse ? Color.primary.opacity(f.pressed ? 0.7 : 0.9) : f.on ? signal.fill.opacity(f.pressed ? 0.7 : f.hover ? 0.85 : 1) : style.quiet && !f.hover && !f.pressed ? .clear : f.fill))
                .contentShape(Capsule())
                .scaleEffect(f.pressed && !calm ? 0.95 : 1)
                .opacity(f.enabled ? 1 : 0.35)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: f.hover).animation(.easeOut(duration: 0.12), value: f.pressed).animation(.easeOut(duration: 0.15), value: f.on)
        }
    }
}

struct FlatLabel: LabelStyle {
    var iconOnly = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 13, weight: .medium))
            if !iconOnly { configuration.title }
        }
    }
}

extension ButtonStyle where Self == FlatButton {
    static var flat: FlatButton { FlatButton() }
    static var flatMain: FlatButton { FlatButton(on: true) }
    static var flatRound: FlatButton { FlatButton(shape: .round) }
    static func flat(on: Bool) -> FlatButton { FlatButton(on: on) }
}

/// Zeile, die beim Überfahren und Drücken antwortet, für Menüs und einfache Listen
struct RowButton: ButtonStyle {
    var radius = UI.radius
    func makeBody(configuration: Configuration) -> some View { Row(radius: radius, configuration: configuration) }
    struct Row: View {
        let radius: CGFloat, configuration: Configuration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(configuration.isPressed ? 0.16 : hover && enabled ? 0.08 : 0)))
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.35)
                .onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

// MARK: Bedienelemente

/// Schalter für alles, was Schriften im System an- und ausmacht. Ist nur ein Teil an, steht der Knopf mit einem Strich in der Mitte.
struct Switch: View {
    let label: String
    let on: Bool
    var partial = false
    var small = false
    /// Für Einstellungen, die keine Schrift an- oder ausmachen: ohne Signalfarbe
    var neutral = false
    let change: @MainActor (Bool) -> Void
    @State private var hover = false

    var body: some View {
        Button { change(!on) } label: { EmptyView() }
            .buttonStyle(Knob(on: on, partial: partial, small: small, neutral: neutral, hover: hover))
            .onHover { hover = $0 }
            .accessibilityRepresentation { Toggle(partial ? "\(label), teilweise aktiv" : neutral ? label : "\(label) aktiv", isOn: Binding(get: { on }, set: { v in change(v) })) }
    }

    struct Knob: ButtonStyle {
        var on: Bool, partial = false, small = false, neutral = false, hover = false
        @Environment(\.signal) private var signal
        @Environment(\.accessibilityReduceMotion) private var calm
        func makeBody(configuration: Configuration) -> some View { drawing(configuration.isPressed) }
        func drawing(_ pressed: Bool) -> some View {
            SwitchArt(on: on ? 1 : 0, partial: partial ? 1 : 0, press: pressed ? 1 : 0, hover: hover ? 1 : 0,
                      fill: neutral ? .primary : signal.fill, ink: neutral ? UI.page : signal.ink)
                .frame(width: small ? 28 : 38, height: small ? 16 : 22).contentShape(Rectangle().inset(by: -6))
                .animation(calm ? nil : .snappy(duration: 0.24, extraBounce: 0.12), value: on).animation(calm ? nil : .snappy(duration: 0.24), value: partial)
                .animation(calm ? nil : .easeOut(duration: 0.12), value: pressed).animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// Zeichnung des Schalters. Aus: Umriss mit kleinem Punkt. An: volle Fläche, der Punkt wächst und trägt einen Haken. Teilweise: Strich in der Mitte.
/// So ist der Zustand auch ohne Farbe zu lesen. Dieselbe Zeichnung nutzen die ruhenden Zeilen der Liste.
struct SwitchArt: View, Animatable {
    var on: Double, partial: Double, press: Double, hover: Double
    let fill: Color, ink: Color

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(on, partial), .init(press, hover)) }
        set { on = newValue.first.first; partial = newValue.first.second; press = newValue.second.first; hover = newValue.second.second }
    }

    var body: some View {
        Canvas { c, size in Self.draw(c, CGRect(origin: .zero, size: size), on: on, partial: partial, press: press, hover: hover, fill: fill, ink: ink) }
    }

    static func draw(_ c: GraphicsContext, _ r: CGRect, on: Double, partial: Double, press: Double = 0, hover: Double = 0, fill: Color, ink: Color) {
        // Beim Schwingen läuft `on` kurz über 1 hinaus. Der Weg darf das, Deckkraft und Größe nicht
        let lit = min(max(on, 0), 1), h = r.height, track = Path(roundedRect: r, cornerRadius: h / 2)
        if lit < 1 {
            c.fill(track, with: .color(.primary.opacity((0.05 + 0.05 * hover) * (1 - lit))))
            c.stroke(Path(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: h / 2 - 0.75), with: .color(.primary.opacity((0.28 + 0.17 * hover) * (1 - lit))), lineWidth: 1.5)
        }
        c.fill(track, with: .color(fill.opacity(lit * (1 - 0.4 * partial))))
        if hover > 0 { c.fill(track, with: .color(.black.opacity(0.1 * hover * lit))) }

        let full = h - 4, d = full * (0.55 + 0.45 * lit), stretch = press * h * 0.2
        let off = r.minX + h / 2, end = r.maxX - h / 2, goal = end + (r.midX - end) * partial
        let x = min(max(off + (goal - off) * on, off), end) + stretch / 2 * (1 - 2 * lit) * (1 - partial * lit)
        let knob = Path(roundedRect: CGRect(x: x - (d + stretch) / 2, y: r.midY - d / 2, width: d + stretch, height: d), cornerRadius: d / 2)
        if lit < 1 { c.fill(knob, with: .color(.primary.opacity((0.5 + 0.2 * hover) * (1 - lit)))) }
        c.fill(knob, with: .color(ink.opacity(lit)))

        let line = StrokeStyle(lineWidth: max(1.5, d * 0.115), lineCap: .round, lineJoin: .round)
        if lit * (1 - partial) > 0 {
            var p = Path()
            p.move(to: CGPoint(x: x - d * 0.2, y: r.midY + d * 0.01))
            p.addLine(to: CGPoint(x: x - d * 0.05, y: r.midY + d * 0.16))
            p.addLine(to: CGPoint(x: x + d * 0.21, y: r.midY - d * 0.15))
            c.stroke(p, with: .color(fill.opacity(lit * (1 - partial))), style: line)
        }
        if lit * partial > 0 {
            var p = Path()
            p.move(to: CGPoint(x: x - d * 0.2, y: r.midY)); p.addLine(to: CGPoint(x: x + d * 0.2, y: r.midY))
            c.stroke(p, with: .color(fill.opacity(lit * partial)), style: line)
        }
    }
}

/// Regler als ganze Zeile: Name links, Wert rechts, die Füllung zeigt die Stellung.
/// Ziehen, Klicken, Pfeiltasten oder zwei Finger auf dem Trackpad. In einer rollenden Spalte gilt nur die waagerechte Bewegung, senkrecht rollt die Spalte weiter.
struct Regler: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    var unit = ""
    /// Eigene Schreibweise des Werts
    var format: ((Double) -> String)?
    @State private var hover = false
    @State private var dragging = false
    @State private var labelWidth: CGFloat = 0
    @State private var valueWidth: CGFloat = 0
    /// Bruchteile beim Scrollen, die noch keinen ganzen Schritt ergeben
    @State private var rest: Double?
    @FocusState private var focused: Bool

    private var part: Double { min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1) }
    private var shown: String { format?(value) ?? value.formatted(.number.precision(.fractionLength(step < 0.1 ? 2 : step < 1 ? 1 : 0))) + unit }
    private func set(_ v: Double) {
        let n = min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
        if n != value { value = n }
    }

    var body: some View {
        GeometryReader { g in
            // Die Füllung beginnt hinter dem Namen, so läuft der Griff nie durch die Schrift
            let start = min(labelWidth + 30, g.size.width * 0.6), x = start + part * (g.size.width - start)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(hover || dragging ? 0.08 : 0.055))
                Capsule().fill(Color.primary.opacity(dragging ? 0.17 : hover ? 0.13 : 0.10)).frame(width: max(x, g.size.height))
                Capsule().fill(Color.primary.opacity(dragging ? 0.9 : hover ? 0.6 : 0.3)).frame(width: 2.5, height: dragging ? 18 : 14).offset(x: x - 12)
                    // Unter dem Wert würde der Griff durch die Ziffern laufen; die Kante der Füllung zeigt die Stellung weiter
                    .opacity(x - 12 > g.size.width - valueWidth - 28 ? 0 : 1)
                HStack { Text(name).foregroundStyle(.secondary).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = $0 }; Spacer(); Text(shown).monospacedDigit().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { valueWidth = $0 } }
                    .font(.system(size: 13)).lineLimit(1).padding(.horizontal, 14).allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                dragging = true; focused = true
                set(range.lowerBound + (d.location.x - start) / max(1, g.size.width - start) * (range.upperBound - range.lowerBound))
            }.onEnded { _ in dragging = false })
            // Etwas größer als der Regler, damit auch knapp daneben noch gilt. Ruhiger bei zwei Fingern.
            .overlay(ScrollCatcher { d, ended in
                if ended { rest = nil; dragging = false; return }
                let v = min(max((rest ?? value) + d / max(520, (g.size.width - start) * 2.5) * (range.upperBound - range.lowerBound), range.lowerBound), range.upperBound)
                rest = v; dragging = true
                set(v)
            }.padding(-4))
        }
        .frame(height: UI.control)
        .onHover { hover = $0 }
        .focusable().focused($focused).focusEffectDisabled()
        .overlay { if focused && !dragging { Capsule().strokeBorder(UI.active, lineWidth: 1.5) } }
        .onKeyPress(.leftArrow) { set(value - step); return .handled }
        .onKeyPress(.rightArrow) { set(value + step); return .handled }
        .animation(.easeOut(duration: 0.12), value: hover).animation(.easeOut(duration: 0.12), value: dragging)
        .accessibilityRepresentation { Slider(value: $value, in: range) { Text(name) } }
    }
}

/// Umschalter mit zwei bis vier Möglichkeiten
struct Segments<V: Hashable>: View {
    let label: String
    let options: [(V, String, String?)]
    let value: V?
    /// Für reine Darstellungsfragen: gewählt ist grau statt blau
    var quiet = false
    let pick: @MainActor (V) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { o in
                Button { pick(o.0) } label: {
                    Group { if let s = o.2 { Image(systemName: s) } else { Text(o.1) } }
                        .font(.system(size: 12.5, weight: .medium)).lineLimit(1).foregroundStyle(value == o.0 && !quiet ? .white : .primary)
                        .frame(maxWidth: .infinity).frame(height: UI.control - 6)
                        .background { if value == o.0 { Capsule().fill(quiet ? Color.primary.opacity(0.14) : UI.active).matchedGeometryEffect(id: "an", in: space) } }
                }.buttonStyle(RowButton(radius: UI.control / 2)).help(o.1).accessibilityLabel(o.1).accessibilityAddTraits(value == o.0 ? .isSelected : [])
            }
        }
        .padding(3).background(Capsule().fill(Color.primary.opacity(0.055)))
        .animation(calm ? nil : .snappy(duration: 0.18), value: value)
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// Reiter als Kapseln, passend zu den restlichen Bedienelementen (auch auf farbigem Grund).
struct PillTabs<T: Hashable>: View {
    let options: [(T, String)]
    let value: T
    var stretch = false
    let pick: @MainActor (T) -> Void
    @Namespace private var space
    @Environment(\.signal) private var signal
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { item in
                let on = value == item.0
                Button { pick(item.0) } label: {
                    Text(item.1)
                        .font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(signal.text.opacity(on ? 1 : 0.65))
                        .padding(.horizontal, stretch ? 8 : 13)
                        .frame(maxWidth: stretch ? .infinity : nil)
                        .frame(height: UI.control - 6)
                        .background {
                            if on {
                                Capsule().fill(signal.text.opacity(0.14)).matchedGeometryEffect(id: "tab", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(RowButton(radius: UI.control / 2))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(signal.text.opacity(0.06)))
        .animation(calm ? nil : .snappy(duration: 0.2), value: value)
    }
}

/// Zeile wie ein Regler, aber mit eigenem Inhalt rechts
struct FieldRow<C: View>: View {
    let name: String
    @ViewBuilder let content: C
    @State private var hover = false
    var body: some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(); content }
            .font(.system(size: 13)).lineLimit(1).padding(.leading, 14).padding(.trailing, 12).frame(height: UI.control)
            .background(Capsule().fill(Color.primary.opacity(hover ? 0.09 : 0.055)))
            .contentShape(Rectangle()).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Textfeld in derselben Form
struct FlatField: View {
    let prompt: String
    @Binding var text: String
    var icon: String?
    var submit: (() -> Void)?
    /// Jede Änderung setzt den Cursor ins Feld (⌘F)
    var focusCall = 0
    @State private var hover = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true) }
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused).onSubmit { submit?() }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20) }
                    .buttonStyle(RowButton(radius: 10)).accessibilityLabel("Leeren")
            }
        }
        .font(.system(size: 13)).padding(.leading, 14).padding(.trailing, 7).frame(height: UI.control)
        .background(Capsule().fill(Color.primary.opacity(hover && !focused ? 0.09 : 0.055)))
        .overlay(Capsule().strokeBorder(UI.active.opacity(focused ? 1 : 0), lineWidth: 1.5))
        .contentShape(Rectangle()).onTapGesture { focused = true }.onChange(of: focusCall) { focused = true }
        .onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover).animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// Herz für einen Schnitt oder eine ganze Familie. Blass gefüllt, wenn nur ein Teil der Familie Favorit ist.
struct HeartButton: View {
    @Environment(AppModel.self) private var model
    let names: [String]
    let what: String
    var size: CGFloat = 28
    /// Leere Herzen bleiben unsichtbar, bis der Zeiger in der Zeile ist
    var visible = true
    var body: some View {
        let n = Set(names), have = n.intersection(model.catalog.favorites).count, all = have == n.count && have > 0
        Button { model.toggleFavorite(names) } label: {
            ZStack {
                if have > 0 { Image(systemName: "heart.fill").opacity(all ? 1 : 0.3) }
                if !all { Image(systemName: "heart") }
            }.font(.system(size: size * 0.5, weight: .medium))
        }
        .buttonStyle(FlatButton(shape: .round, quiet: true, size: size))
        .opacity(visible || have > 0 ? 1 : 0.001)
        .help(all ? "Aus den Favoriten nehmen" : have > 0 ? "\(have) von \(n.count) Schnitten sind Favoriten. Klick nimmt alle dazu" : "Zu den Favoriten")
        .accessibilityLabel("Favorit: \(what)")
        .accessibilityValue(all ? "ja" : have > 0 ? "\(have) von \(n.count) Schnitten" : "nein")
    }
}

/// Überschrift jeder Seite
struct PageTitle: View {
    let title: String
    var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.4).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { Text(text).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2) }
        }
    }
}

/// Milchglas für alles, was über dem Inhalt schwebt: Statuszeile, Auswahlleiste, Überblick. Dieselbe Anmutung wie die Front der Set-Ordner.
struct Milk<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.background(.regularMaterial, in: shape)
            .overlay(shape.inset(by: 1).strokeBorder(.white.opacity(scheme == .dark ? 0.07 : 0.55), lineWidth: 1))
            .overlay(shape.strokeBorder(UI.line, lineWidth: 1))
    }
}
extension View { func milk(_ s: some InsettableShape) -> some View { modifier(Milk(shape: s)) } }

struct Hairline: View { var body: some View { Rectangle().fill(UI.line).frame(height: 1) } }

/// Setzt Elemente nebeneinander und bricht um, wenn die Zeile voll ist
struct Flow: Layout {
    var spacing: CGFloat = 6
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (places: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0, out: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            out.append(CGPoint(x: x, y: y))
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (out, CGSize(width: widest, height: y + line))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, rows(b.width, subviews).places) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
