import AppKit
import FontStore
import SwiftUI

/// Stöbern: alle Familien als Farbkacheln regelmäßig nebeneinander auf einer Wand mit festem Anfang und Ende.
/// Verschieben mit Maus oder zwei Fingern, Zoomen durch Spreizen, ⌘ und Scrollen, ⌘+ und ⌘−. Je näher, desto mehr steht auf der Kachel.
struct BrowseView: View {
    /// Was über der Wand liegt: Kopf, Seitenleiste, Schriftübersicht
    let insets: EdgeInsets
    @Environment(AppModel.self) private var model
    @AppStorage("probetext") private var sample = ""
    @AppStorage("stoebern.zeichen") private var count = 3.0
    @AppStorage("stoebern.zoom") private var zoom = TileGrid.standard
    @State private var wall = Wall()
    @State private var outlines = Outlines()
    /// Spalten der Wand. Ändern sich erst, wenn der Regler „Zeichen“ ruht, sonst sprängen die Kacheln unter der Hand
    @State private var columns = 0
    @State private var faded = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @FocusState private var focused: Bool

    static let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static func letters(_ sample: String, _ count: Double) -> String {
        let s = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((s.isEmpty ? alphabet : s).prefix(Int(count))).trimmingCharacters(in: .whitespaces)
    }
    /// Breite einer Kachel im Verhältnis zur Höhe, damit die Zeichen in einer Zeile Platz haben
    static func aspect(_ text: String) -> CGFloat {
        let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 100)]).width / 100
        return max(1, w * Tiles.type * 1.06 + 0.2)
    }

    var body: some View {
        let letters = Self.letters(sample, count), aspect = Self.aspect(letters), ideal = TileGrid.ideal(model.rows.count, aspect)
        let grid = TileGrid(count: model.rows.count, columns: columns == 0 ? ideal : columns)
        GeometryReader { g in
            let view = Viewport(size: g.size, insets: insets)
            observed(stack(grid, view, letters), grid, view)
                .onChange(of: aspect) { wall.widen(aspect, grid, view) }
                .onAppear { columns = ideal; wall.widen(aspect, grid, view, at: true) }
                .task(id: ideal) { await reflow(ideal, view) }
        }
        .background(UI.page).clipped()
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.rightArrow) { step(1) }.onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(grid.columns) }.onKeyPress(.upArrow) { step(-grid.columns) }
        .onKeyPress(.space) { model.toggleSelection() ? .handled : .ignored }
        .onKeyPress(.escape) { model.selection = []; return .handled }
        .accessibilityLabel("Stöbern, \(model.rows.count) Familien. Die Ansicht Liste zeigt dieselben Schriften als Tabelle.")
    }

    /// Breitere Kacheln brauchen weniger Spalten. Die Wand ordnet sich neu, die mittlere Kachel bleibt in der Mitte.
    private func reflow(_ ideal: Int, _ view: Viewport) async {
        guard columns != 0, columns != ideal else { return }
        try? await Task.sleep(for: .milliseconds(380))
        guard !Task.isCancelled else { return }
        withAnimation(calm ? nil : .easeOut(duration: 0.14)) { faded = true }
        try? await Task.sleep(for: .milliseconds(calm ? 0 : 150))
        // Auch wenn inzwischen weitergezogen wurde: nie ausgeblendet stehen bleiben
        let old = TileGrid(count: model.rows.count, columns: columns), new = TileGrid(count: model.rows.count, columns: ideal)
        let x = min(max(Int(wall.center.x.rounded()), 0), old.columns - 1), y = min(max(Int(wall.center.y.rounded()), 0), old.rows - 1)
        columns = ideal
        wall.set(center: new.position(min(y * old.columns + x, max(0, old.count - 1))), cell: wall.goalCell, new, view)
        withAnimation(calm ? nil : .easeOut(duration: 0.24)) { faded = false }
    }

    private func stack(_ grid: TileGrid, _ view: Viewport, _ letters: String) -> some View {
        TimelineView(.animation(paused: !wall.moving)) { t in
            let _ = wall.advance(t.date, calm: calm), look = wall.look
            Canvas { c, _ in
                Tiles(rows: model.rows, grid: grid, view: view, look: look, selected: model.selection, letters: letters, outlines: outlines, model: model, levels: wall.levels).draw(c) { wall.wake() }
            }
        }
        .opacity(faded ? 0 : 1).blur(radius: faded ? 8 : 0)
        .overlay {
            PanArea(top: insets.top) { d, done in wall.pan(d, done: done, grid, view) }
            zoom: { f, p in
                wall.zoom(wall.look.cell * f, at: p, grid, view, smooth: false)
                zoom = wall.look.cell
            }
            move: { p in wall.point(p.flatMap { grid.index(at: view.source($0, wall.look)) }) }
            click: { p, open in
                focused = true
                guard let i = grid.index(at: view.source(p, wall.look)), i < model.rows.count else { model.selection = []; return }
                if open { self.open(i, grid, view, letters) } else {
                    let m = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                    model.click(model.rows[i].name, adding: m.contains(.command), extending: m.contains(.shift))
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !view.holds(grid, wall.look) {
                MiniMap(rows: model.rows, grid: grid, view: view, wall: wall).padding(.leading, insets.leading + 14).padding(.bottom, 14)
            }
        }
        .onChange(of: model.demoOpen) { if let i = model.demoOpen { open(i, grid, view, letters); model.demoOpen = nil } }
        .onKeyPress(.return) { if let i = chosen { open(i, grid, view, letters); return .handled }; return .ignored }
    }

    private func observed(_ content: some View, _ grid: TileGrid, _ view: Viewport) -> some View {
        content
            .onAppear { wall.set(center: focus(grid) ?? CGPoint(x: -0.5, y: -0.5), cell: zoom, grid, view) }
            .onChange(of: zoom) { if abs(zoom - wall.goalCell) > 0.01 { wall.zoom(zoom, at: view.middle, grid, view, smooth: true) } }
            .onChange(of: model.zoomCall) { a, b in zoom = min(max(wall.goalCell * (b > a ? 1.35 : 1 / 1.35), TileGrid.smallest), TileGrid.largest) }
            .onChange(of: model.rows.count) { wall.glide(to: focus(grid) ?? CGPoint(x: -0.5, y: -0.5), grid, view) }
            .onChange(of: Place(view: view, anchor: model.anchor)) { a, b in
                // Geht die Schriftübersicht auf, bleibt jede Kachel, wo sie ist; nur wenn die gewählte verdeckt wäre, gleitet die Wand
                if a.view != b.view { wall.hold(b.view.middle.x - a.view.middle.x, b.view.middle.y - a.view.middle.y) }
                let p = model.selection.isEmpty ? nil : focus(grid)
                if let p, !view.shows(p, wall.goalLook) { wall.glide(to: p, grid, view) } else if a.view != b.view { wall.glide(to: wall.goal, grid, view) }
            }
            .onChange(of: model.demoTile) { wall.point(model.demoTile) }
            .onChange(of: model.stage != nil) { if model.stage != nil { wall.point(nil) } }
    }

    private struct Place: Equatable { let view: Viewport, anchor: String? }
    private var chosen: Int? { model.anchor.flatMap { a in model.rows.firstIndex { $0.name == a } } }
    private func focus(_ grid: TileGrid) -> CGPoint? { chosen.map(grid.position) }
    private func step(_ d: Int) -> KeyPress.Result {
        guard !model.rows.isEmpty else { return .ignored }
        model.select(model.rows[chosen.map { min(max($0 + d, 0), model.rows.count - 1) } ?? 0].name)
        return .handled
    }
    private func open(_ i: Int, _ grid: TileGrid, _ view: Viewport, _ letters: String) {
        guard model.rows.indices.contains(i) else { return }
        let (p, k) = view.place(grid.position(i), wall.look), s = wall.look.tile
        model.open(model.rows[i].name, from: CGRect(x: p.x - s.width * k / 2, y: p.y - s.height * k / 2, width: s.width * k, height: s.height * k), text: letters)
    }
}

/// Anordnung in geraden Zeilen, alphabetisch von links oben nach rechts unten. Einheit ist eine Kachel.
struct TileGrid {
    static let standard = 170.0, smallest = 34.0, largest = 640.0
    let count: Int, columns: Int
    var rows: Int { max(1, (count + columns - 1) / columns) }
    /// So viele Spalten, dass die Wand etwas breiter als hoch ist
    static func ideal(_ count: Int, _ aspect: CGFloat) -> Int { max(1, Int((Double(count) * 1.3 / aspect).squareRoot().rounded(.up))) }
    func position(_ i: Int) -> CGPoint { CGPoint(x: Double(i % columns), y: Double(i / columns)) }
    func index(at p: CGPoint) -> Int? {
        guard abs(p.x) < 1e6, abs(p.y) < 1e6 else { return nil }
        let x = Int(p.x.rounded()), y = Int(p.y.rounded())
        guard x >= 0, x < columns, y >= 0, y * columns + x < count, abs(p.x - Double(x)) < 0.48, abs(p.y - Double(y)) < 0.48 else { return nil }
        return y * columns + x
    }
}

/// Lage und Maß der Wand: welcher Punkt in der Mitte steht, wie hoch eine Kachel samt Abstand ist und wie breit im Verhältnis
struct Look: Equatable {
    var center: CGPoint, cell: CGFloat, aspect: CGFloat
    /// Überall gleich, auch zwischen breiten Kacheln
    var gap: CGFloat { min(cell * 0.07, 14) }
    var tile: CGSize { CGSize(width: (cell - gap) * aspect, height: cell - gap) }
    /// Kachel samt Abstand
    var unit: CGSize { CGSize(width: tile.width + gap, height: cell) }
    /// Keine Perspektive: alle Kacheln liegen regelmäßig nebeneinander
    var depth: CGFloat { 0 }
}

/// Fläche des Fensters und der Teil davon, den nichts verdeckt. Rechnet zwischen Wand und Bildschirm um.
struct Viewport: Equatable {
    let size: CGSize, insets: EdgeInsets
    static let margin: CGFloat = 24, foot: CGFloat = 96
    var free: CGSize { CGSize(width: max(1, size.width - insets.leading - insets.trailing), height: max(1, size.height - insets.top - insets.bottom)) }
    var middle: CGPoint { CGPoint(x: insets.leading + free.width / 2, y: insets.top + free.height / 2) }
    private var reach: CGFloat { max(1, hypot(free.width, free.height) / 2) }
    private static let end: CGFloat = 1.4

    /// Abstand von der Mitte nach der Verkleinerung. Die Größe folgt der Ableitung, deshalb überlappt nie etwas.
    private static func bend(_ u: CGFloat, _ k: CGFloat) -> CGFloat { u < end ? u - k * u * u * u / 3 : end - k * end * end * end / 3 + (u - end) * (1 - k * end * end) }
    private static func unbend(_ w: CGFloat, _ k: CGFloat) -> CGFloat {
        let edge = bend(end, k)
        if w >= edge { return end + (w - edge) / (1 - k * end * end) }
        var u = w
        for _ in 0..<5 { u -= (bend(u, k) - w) / (1 - k * u * u) }
        return u
    }
    /// Abstand auf der ungebogenen Wand
    func flat(_ d: CGSize, _ depth: CGFloat) -> CGSize {
        let r = hypot(d.width, d.height) / reach
        guard r > 0.0001, depth > 0 else { return d }
        let f = Self.unbend(r, depth) / r
        return CGSize(width: d.width * f, height: d.height * f)
    }
    /// Mitte einer Kachel auf dem Bildschirm und ihre Größe im Verhältnis zur Mitte
    func place(_ p: CGPoint, _ l: Look) -> (CGPoint, CGFloat) {
        let x = (p.x - l.center.x) * l.unit.width, y = (p.y - l.center.y) * l.unit.height, u = hypot(x, y) / reach, k = l.depth
        guard u > 0.0001, k > 0 else { return (CGPoint(x: middle.x + x, y: middle.y + y), 1) }
        let f = Self.bend(u, k) / u, v = min(u, Self.end)
        return (CGPoint(x: middle.x + x * f, y: middle.y + y * f), 1 - k * v * v)
    }
    func source(_ q: CGPoint, _ l: Look) -> CGPoint {
        let d = flat(CGSize(width: q.x - middle.x, height: q.y - middle.y), l.depth)
        return CGPoint(x: l.center.x + d.width / l.unit.width, y: l.center.y + d.height / l.unit.height)
    }
    func holds(_ g: TileGrid, _ l: Look) -> Bool { CGFloat(g.columns) * l.unit.width <= free.width && CGFloat(g.rows) * l.unit.height <= free.height }
    func shows(_ p: CGPoint, _ l: Look) -> Bool {
        let (q, k) = place(p, l), w = l.tile.width * k / 2, h = l.tile.height * k / 2
        // Ist eine Kachel breiter als das Fenster, genügt ihre Mitte
        let x = l.tile.width > free.width ? q.x > insets.leading && q.x < size.width - insets.trailing : q.x - w > insets.leading && q.x + w < size.width - insets.trailing
        return x && q.y - h > insets.top && q.y + h < size.height - insets.bottom
    }
    /// Hält die Wand im Bild: Am Rand bleibt etwas Luft, unten genug für den Schlusssatz
    func clamp(_ l: Look, _ g: TileGrid) -> CGPoint {
        func axis(_ v: CGFloat, _ n: Int, _ unit: CGFloat, _ room: CGFloat, _ tail: CGFloat) -> CGFloat {
            let a = flat(CGSize(width: room / 2 - Self.margin, height: 0), l.depth).width, b = flat(CGSize(width: room / 2 - tail, height: 0), l.depth).width
            let low = -0.5 + a / unit, high = CGFloat(n) - 0.5 - b / unit
            return low > high ? (low + high) / 2 : min(max(v, low), high)
        }
        return CGPoint(x: axis(l.center.x, g.columns, l.unit.width, free.width, Self.margin), y: axis(l.center.y, g.rows, l.unit.height, free.height, Self.foot))
    }
}

/// Bewegung der Wand: Lage, Zoom, Breite der Kacheln und das Anheben unter dem Zeiger. Alles nähert sich seinem Ziel Bild für Bild.
@MainActor @Observable final class Wall {
    /// Läuft gerade etwas? Sonst ruht die Zeichenuhr
    private(set) var moving = true
    private(set) var look = Look(center: .zero, cell: TileGrid.standard, aspect: 1)
    var center: CGPoint { look.center }
    @ObservationIgnored private(set) var goal = CGPoint.zero
    @ObservationIgnored private(set) var goalCell: CGFloat = TileGrid.standard
    @ObservationIgnored private var goalAspect: CGFloat = 1
    var goalLook: Look { Look(center: goal, cell: goalCell, aspect: goalAspect) }
    @ObservationIgnored private(set) var levels: [Int: CGFloat] = [:]
    @ObservationIgnored private var hover: Int?
    @ObservationIgnored private var last: Date?
    /// Punkt, der beim Zoomen unter dem Zeiger stehen bleibt: auf der Wand und im Fenster
    @ObservationIgnored private var pin: (wall: CGPoint, at: CGPoint, view: Viewport)?
    @ObservationIgnored private var settle: DispatchWorkItem?

    private func start() { if !moving { last = nil; moving = true } }
    func wake() { if !moving { Task { self.start() } } }
    func point(_ i: Int?) {
        guard i != hover else { return }
        hover = i
        if let i, levels[i] == nil { levels[i] = 0 }
        start()
    }
    func set(center c: CGPoint, cell z: CGFloat, _ g: TileGrid, _ v: Viewport) {
        goalCell = min(max(z, TileGrid.smallest), TileGrid.largest)
        goal = v.clamp(Look(center: c, cell: goalCell, aspect: goalAspect), g)
        look = Look(center: goal, cell: goalCell, aspect: goalAspect); pin = nil; levels = [:]
        start()
    }
    /// Mehr Zeichen: Die Kacheln werden von der Mitte aus breiter
    func widen(_ a: CGFloat, _ g: TileGrid, _ v: Viewport, at once: Bool = false) {
        goalAspect = a
        if once { look.aspect = a }
        goal = v.clamp(goalLook, g)
        if once { look.center = goal }
        start()
    }
    /// Die Mitte der freien Fläche ist gewandert, die Kacheln sollen stehen bleiben
    func hold(_ x: CGFloat, _ y: CGFloat) {
        look.center = CGPoint(x: look.center.x + x / look.unit.width, y: look.center.y + y / look.unit.height)
        goal = CGPoint(x: goal.x + x / goalLook.unit.width, y: goal.y + y / goalLook.unit.height)
        pin = nil
    }
    func glide(to c: CGPoint, _ g: TileGrid, _ v: Viewport) {
        pin = nil
        goal = v.clamp(Look(center: c, cell: goalCell, aspect: goalAspect), g)
        start()
    }
    /// Folgt der Hand ohne Verzögerung. Über den Rand hinaus wird es zäh, danach gleitet die Wand zurück
    func pan(_ d: CGSize, done: Bool, _ g: TileGrid, _ v: Viewport) {
        pin = nil
        let u = look.unit
        var c = CGPoint(x: center.x - d.width / u.width, y: center.y - d.height / u.height)
        let inside = v.clamp(Look(center: c, cell: look.cell, aspect: look.aspect), g), ox = abs(c.x - inside.x) * u.width, oy = abs(c.y - inside.y) * u.height
        // Mit jedem Punkt jenseits des Rands geht es schwerer
        let k = max(0, 1 - hypot(ox, oy) / 160) * 0.4
        if ox > 0.5 { c.x = center.x - d.width * k / u.width }
        if oy > 0.5 { c.y = center.y - d.height * k / u.height }
        look.center = c; goal = c
        settle?.cancel()
        let back = { [weak self] in guard let self, v.clamp(self.goalLook, g) != self.goal else { return }; self.glide(to: self.goal, g, v) }
        if done { back() } else {
            let w = DispatchWorkItem { MainActor.assumeIsolated { back() } }
            settle = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
        }
    }
    /// Lage, bei der ein Punkt der Wand an einer Stelle des Fensters steht
    private func pinned(_ w: CGPoint, _ at: CGPoint, _ v: Viewport, _ l: Look) -> CGPoint {
        let d = v.flat(CGSize(width: at.x - v.middle.x, height: at.y - v.middle.y), l.depth)
        return CGPoint(x: w.x - d.width / l.unit.width, y: w.y - d.height / l.unit.height)
    }
    func zoom(_ z: CGFloat, at p: CGPoint, _ g: TileGrid, _ v: Viewport, smooth: Bool) {
        let here = v.source(p, look)
        goalCell = min(max(z, TileGrid.smallest), TileGrid.largest)
        var l = goalLook
        l.center = pinned(here, p, v, l)
        goal = v.clamp(l, g)
        if smooth { pin = (here, p, v); start() } else { pin = nil; look = Look(center: goal, cell: goalCell, aspect: look.aspect) }
    }

    /// Ein Bild weiter. Wird beim Zeichnen aufgerufen, deshalb ändern sich beobachtete Werte nur, solange die Uhr läuft.
    func advance(_ now: Date, calm: Bool) {
        guard moving else { return }
        let dt = min(0.05, last.map { now.timeIntervalSince($0) } ?? 1 / 60)
        last = now
        func near(_ a: CGFloat, _ b: CGFloat, _ speed: Double) -> CGFloat { calm ? b : a + (b - a) * CGFloat(1 - exp(-dt * speed)) }
        var busy = false
        for (i, l) in levels {
            let t: CGFloat = i == hover ? 1 : 0, n = near(l, t, i == hover ? 15 : 9)
            if abs(n - t) < 0.004 { levels[i] = t == 0 ? nil : 1 } else { levels[i] = n; busy = true }
        }
        let old = look
        var l = look
        if abs(l.aspect - goalAspect) > 0.002 { l.aspect = near(l.aspect, goalAspect, 13); busy = true } else { l.aspect = goalAspect }
        if abs(l.cell - goalCell) > 0.05 { l.cell = exp(near(log(l.cell), log(goalCell), 14)); busy = true } else { l.cell = goalCell }
        if let p = pin, l.cell != goalCell { l.center = pinned(p.wall, p.at, p.view, l) } else if hypot((l.center.x - goal.x) * l.unit.width, (l.center.y - goal.y) * l.unit.height) > 0.2 {
            l.center = CGPoint(x: near(l.center.x, goal.x, 11), y: near(l.center.y, goal.y, 11)); busy = true
        } else { l.center = goal }
        if l.cell == goalCell { pin = nil }
        let still = !busy, new = l
        // Erst nach dem Zeichnen melden, sonst ändert sich der Zustand mitten im Aufbau der Ansicht
        if new != old || still {
            Task {
                // Hat die Hand die Wand inzwischen bewegt, gilt die Hand
                guard look == old else { return }
                if new != old { look = new }
                if still { moving = false; last = nil }
            }
        }
    }
}

/// Umrisse je Familie, einmal berechnet. Pro Bild nur so viele, dass die Bewegung flüssig bleibt.
@MainActor final class Outlines {
    private var cache: [String: Path] = [:]
    private var spent = ContinuousClock.now
    private(set) var late = false
    func start() { spent = .now; late = false }
    func path(_ family: String, _ text: String, _ model: AppModel) -> Path? {
        let key = "\(text)\u{1}\(family)"
        if let p = cache[key] { return p }
        guard ContinuousClock.now - spent < .milliseconds(10) else { late = true; return nil }
        if cache.count > 6000 { cache = [:] }
        let p = Specimen.regular(model.faces(family)).map { text.contains("\n") ? FontCache.block($0, text) : FontCache.single($0, text) } ?? Path()
        cache[key] = p
        return p
    }
}

/// Zeichnet die sichtbaren Kacheln. Je größer sie sind, desto mehr steht darauf; jede Stufe blendet weich ein.
/// Aufbau: oben Angaben in zwei Spalten, in der Mitte die Zeichen in einer Zeile, unten Alphabet, Name und Umfang. Alles auf denselben Kanten.
@MainActor struct Tiles {
    let rows: [FamilyRow], grid: TileGrid, view: Viewport, look: Look, selected: Set<String>, letters: String, outlines: Outlines, model: AppModel, levels: [Int: CGFloat]

    /// Schriftgröße der Zeichen im Verhältnis zur Höhe der Kachel
    static let type: CGFloat = 0.56
    nonisolated static func rise(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { let t = min(max((v - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
    static let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 &?!ßäöü@€"

    func draw(_ c: GraphicsContext, more: () -> Void) {
        guard !rows.isEmpty else { return }
        outlines.start()
        let corners = [CGPoint.zero, CGPoint(x: view.size.width, y: 0), CGPoint(x: 0, y: view.size.height), CGPoint(x: view.size.width, y: view.size.height)].map { view.source($0, look) }
        let x0 = max(0, Int(corners.map(\.x).min()!.rounded(.down))), x1 = min(grid.columns - 1, Int(corners.map(\.x).max()!.rounded(.up)))
        let y0 = max(0, Int(corners.map(\.y).min()!.rounded(.down))), y1 = min(grid.rows - 1, Int(corners.map(\.y).max()!.rounded(.up)))
        if x0 <= x1, y0 <= y1 {
            let raised = levels.filter { $0.value > 0 && $0.key < rows.count }
            for y in y0...y1 { for x in x0...x1 {
                let i = y * grid.columns + x
                if i < rows.count { tile(c, i, raised[i] ?? 0) }
            } }
        }
        if outlines.late { more() }
        // Der Schluss ist deutlich: Danach kommt nichts mehr
        let (end, _) = view.place(CGPoint(x: CGFloat(grid.columns - 1) / 2, y: CGFloat(grid.rows) - 0.5), look)
        if end.y < view.size.height {
            let half = CGFloat(grid.columns) * look.unit.width / 2, x = min(max(view.middle.x, end.x - half), end.x + half)
            c.draw(Text("Ende · \(UI.count(rows.count, "Familie", "Familien"))").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary), at: CGPoint(x: x, y: end.y + 40))
        }
    }

    private func tile(_ c: GraphicsContext, _ i: Int, _ l: CGFloat) {
        let row = rows[i], (p, k) = view.place(grid.position(i), look)
        let size = CGSize(width: look.tile.width * k, height: look.tile.height * k), side = size.height
        let box = CGRect(x: p.x - size.width / 2, y: p.y - side / 2, width: size.width, height: side)
        guard box.intersects(CGRect(origin: .zero, size: view.size)) else { return }
        let tone = model.tone(row.name), radius = min(side * 0.14, 30)
        let shape = Path(roundedRect: box, cornerRadius: radius, style: .continuous)
        c.fill(shape, with: .color(tone.0))
        if l > 0 {
            var d = c
            d.opacity = l * 0.06
            d.fill(shape, with: .color(tone.1))
        }
        if selected.contains(row.name) {
            c.stroke(Path(roundedRect: box.insetBy(dx: -2.5, dy: -2.5), cornerRadius: radius + 2.5, style: .continuous), with: .color(UI.active), lineWidth: 3)
        } else if l > 0 {
            var d = c
            d.opacity = l * 0.45
            let w = min(max(side * 0.01, 1.25), 2)
            d.stroke(Path(roundedRect: box.insetBy(dx: w / 2, dy: w / 2), cornerRadius: radius - w / 2, style: .continuous), with: .color(tone.1), lineWidth: w)
        }
        // Jede Stufe blendet auf einem kurzen Stück ein, damit nirgends etwas halb durchscheint
        let name = Self.rise(side, 92, 104), facts = Self.rise(side, 178, 190), details = Self.rise(side, 286, 300)
        let pad = min(max(side * 0.085, 8), 32), big = ((min(max(side * 0.058, 11), 18)) * 2).rounded() / 2, small = max(10.5, min(big - 2, 14)), wide = size.width - 2 * pad
        /// Schreibt eine Zeile. `y` ist die Oberkante, mit `up` die Unterkante. Gibt die Höhe zurück
        func line(_ s: String, _ font: Font, _ alpha: CGFloat, x: CGFloat = 0, y: CGFloat, up: Bool = false, width: CGFloat) -> CGFloat {
            var d = c
            d.opacity = alpha
            let t = d.resolve(Text(s).font(font).foregroundStyle(tone.1)), h = t.measure(in: CGSize(width: 2000, height: 100)).height
            if width > 4 { d.draw(t, in: CGRect(x: box.minX + pad + x, y: up ? y - h : y, width: width, height: h + 1)) }
            return h
        }
        var top = box.minY + pad, bottom = box.maxY - pad
        if facts > 0 {
            let s = UI.count(row.styles, "Schnitt", "Schnitte") + (row.isVariable ? " · Variable" : "")
            bottom -= (line(s, .system(size: small), facts * 0.7, y: bottom, up: true, width: wide) + 2) * facts
        }
        if name > 0 { bottom -= line(FamilyName.split(row.name).0, .system(size: big, weight: .semibold), name, y: bottom, up: true, width: wide) * name }
        if details > 0 {
            let first = model.faces(row.name).first
            var t: [(String, String)] = []
            if let f = row.form, f.form != .unclear { t.append(("Stil", ([f.form.label] + f.traits.prefix(1).map(\.label)).joined(separator: ", "))) }
            if !row.range.isEmpty { t.append(("Stärken", row.range)) }
            if row.isVariable { t.append(("Achsen", AxisName.list(row.axes))) }
            if let f = first { t.append(("Zeichen", f.glyphs.formatted())); t.append(("Datei", "\(f.format.rawValue.uppercased()) \(f.version.description)")) }
            if !row.tags.isEmpty { t.append(("Tags", row.tags)) }
            // Zweite Spalte immer an derselben Stelle
            let column = small * 5.6
            for (n, (label, value)) in t.enumerated() {
                // Die ersten zwei Zeilen stehen gleich da, jede weitere kommt erst, wenn für sie Platz ist
                let alpha = n < 2 ? details : Self.rise(side, 340 + CGFloat(n - 2) * 24, 350 + CGFloat(n - 2) * 24)
                guard alpha > 0 else { continue }
                _ = line(label, .system(size: small), alpha * 0.6, y: top, width: column - 6)
                top += (line(value, .system(size: small, weight: .medium), alpha, x: column, y: top, width: min(wide, 520) - column - (row.active > 0 ? 18 : 0)) + small * 0.42) * alpha
            }
            let all = Self.rise(side, 440, 454)
            if all > 0, let o = outlines.path(row.name, Self.alphabet, model) {
                let b = o.boundingRect
                if b.width > 0 {
                    let s = min(min(wide, side * 1.2) / b.width, side * 0.17 / b.height), h = b.height * s
                    var d = c
                    d.opacity = all
                    bottom -= pad * 0.7 * all
                    d.fill(o.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: box.minX + pad - b.minX * s, ty: bottom - b.maxY * s)), with: .color(tone.1))
                    bottom -= h * all
                }
            }
        }
        // Weit herausgezoomt genügen zwei Zeichen, mehr wäre nur Rauschen
        if let o = outlines.path(row.name, side < 60 && look.aspect < 1.7 ? String(letters.prefix(2)) : letters, model) {
            let b = o.boundingRect, air = details * pad * 0.5 + name * side * 0.03, h = max(1, bottom - top - 2 * air)
            if b.width > 0 {
                let s = min(side * Self.type / 100, wide / b.width, h / b.height), y = (top + bottom) / 2
                // Grundlinie auf gleicher Höhe, solange nichts über den freien Platz ragt
                let ty = min(max(y, top + air - b.minY * s), bottom - air - b.maxY * s)
                // Steht Text auf der Kachel, beginnen die Zeichen an derselben linken Kante
                let left = box.minX + pad - b.minX * s, middle = box.midX - b.midX * s
                c.fill(o.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: middle + (left - middle) * name, ty: ty)), with: .color(tone.1))
            }
        }
        if row.active > 0 {
            let d = min(max(5, side * 0.055), 12)
            c.fill(Path(ellipseIn: CGRect(x: box.maxX - pad - d + 2, y: box.minY + pad - 2, width: d, height: d)), with: .color(model.colorMode == .none ? UI.active : tone.1))
        }
    }
}

/// Übersicht der ganzen Wand: zeigt, wo man ist und wie viel noch kommt. Klicken oder Ziehen springt dorthin.
struct MiniMap: View {
    let rows: [FamilyRow], grid: TileGrid, view: Viewport, wall: Wall
    @Environment(AppModel.self) private var model
    var body: some View {
        let shape = wall.look.unit.width / wall.look.unit.height, h = min(132 / (CGFloat(grid.columns) * shape), 110 / CGFloat(grid.rows)), w = h * shape
        let size = CGSize(width: w * CGFloat(grid.columns), height: h * CGFloat(grid.rows))
        let a = view.source(CGPoint(x: view.insets.leading, y: view.middle.y), wall.look).x, b = view.source(CGPoint(x: view.size.width - view.insets.trailing, y: view.middle.y), wall.look).x
        let c0 = view.source(CGPoint(x: view.middle.x, y: view.insets.top), wall.look).y, c1 = view.source(CGPoint(x: view.middle.x, y: view.size.height), wall.look).y
        Canvas { c, _ in
            for i in rows.indices {
                let p = grid.position(i)
                c.fill(Path(CGRect(x: p.x * w, y: p.y * h, width: w * 0.86, height: h * 0.86)), with: .color(model.colorMode == .none ? Color.primary.opacity(0.18) : model.tone(rows[i].name).0))
            }
            let r = CGRect(x: (a + 0.5) * w, y: (c0 + 0.5) * h, width: (b - a) * w, height: (c1 - c0) * h).intersection(CGRect(origin: .zero, size: size))
            guard !r.isNull else { return }
            c.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(UI.page.opacity(0.35)))
            c.stroke(Path(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 4), with: .color(.primary), lineWidth: 1.5)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { d in wall.glide(to: CGPoint(x: d.location.x / w - 0.5, y: d.location.y / h - 0.5), grid, view) })
        .padding(10).milk(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .help("Überblick über alle Familien. Klicken springt dorthin").accessibilityHidden(true)
    }
}

/// Nimmt Ziehen, Scrollen, Spreizen, Zeigen und Klicken entgegen. SwiftUI meldet Scrollbewegungen außerhalb von Rollflächen nicht.
struct PanArea: NSViewRepresentable {
    /// Höhe des Kopfs. Dort gehört die Maus dem Fenster
    let top: CGFloat
    /// Weg und ob losgelassen wurde
    let pan: (CGSize, Bool) -> Void
    /// Faktor und Punkt unter dem Zeiger
    let zoom: (CGFloat, CGPoint) -> Void
    let move: (CGPoint?) -> Void
    /// Punkt und ob die Vorschau gemeint ist (Doppelklick oder ⌥)
    let click: (CGPoint, Bool) -> Void
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.area = self }

    final class Catcher: NSView {
        var area: PanArea?
        private var moved = false, start = CGPoint.zero
        /// Im Kopf greift die Maus das Fenster, nicht die Wand. Sonst bewegte sich beides zugleich.
        override func hitTest(_ p: NSPoint) -> NSView? { convert(p, from: superview).y < (area?.top ?? 0) ? nil : super.hitTest(p) }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with e: NSEvent) { let p = point(e); area?.move(p.y < (area?.top ?? 0) ? nil : p) }
        override func mouseExited(with e: NSEvent) { area?.move(nil) }
        override func magnify(with e: NSEvent) { area?.zoom(1 + e.magnification, point(e)) }
        override func scrollWheel(with e: NSEvent) {
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
            if e.modifierFlags.contains(.command) { area?.zoom(exp(e.scrollingDeltaY * k * 0.006), point(e)); return }
            area?.pan(CGSize(width: e.scrollingDeltaX * k, height: e.scrollingDeltaY * k), e.phase.contains(.ended) || e.momentumPhase.contains(.ended))
        }
        override func mouseDown(with e: NSEvent) { moved = false; start = point(e) }
        override func mouseDragged(with e: NSEvent) {
            // Ein Zittern beim Klicken ist noch kein Ziehen
            if !moved { guard hypot(point(e).x - start.x, point(e).y - start.y) > 3 else { return }; NSCursor.closedHand.push(); area?.move(nil) }
            moved = true
            area?.pan(CGSize(width: e.deltaX, height: e.deltaY), false)
        }
        override func mouseUp(with e: NSEvent) {
            if moved { NSCursor.pop(); area?.pan(.zero, true) } else { area?.click(point(e), e.clickCount == 2 || e.modifierFlags.contains(.option)) }
            area?.move(point(e))
        }
    }
}
