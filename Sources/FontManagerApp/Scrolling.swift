import AppKit
import SwiftUI

/// Verteilt Bewegungen mit zwei Fingern, bevor die Ansichten sie sehen. Eine Stelle entscheidet einmal je Bewegung: Regler, Reiter oder gewöhnliches Rollen.
/// Früher entschied jedes Bedienelement für sich und das schon nach drei Punkten; ein schräger Anfang ging deshalb oft verloren.
@MainActor final class Fingers {
    static let shared = Fingers()
    private enum Course { case open, control, swipe, others }
    private var monitor: Any?
    private let areas = NSHashTable<SwipeCatcher.Probe>.weakObjects()
    private var course = Course.others, dx = 0.0, dy = 0.0, recentX = 0.0, recentY = 0.0
    private weak var control: ScrollCatcher.Catcher?
    private weak var area: SwipeCatcher.Probe?
    /// Der Regler liegt in einer rollenden Spalte, senkrecht gehört die Bewegung also ihr
    private var nested = false
    /// Was unter dem Zeiger selbst waagerecht rollt
    private var scrollers: [NSScrollView] = []
    private var finish: DispatchWorkItem?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in MainActor.assumeIsolated { Fingers.shared.handle(e) } ? e : nil }
    }
    func add(_ p: SwipeCatcher.Probe) { start(); areas.add(p) }

    private func look(_ e: NSEvent) {
        (control, area, nested, scrollers) = (nil, nil, false, [])
        guard let w = e.window, let root = w.contentView else { return }
        ScrollCatcher.Catcher.probing = true
        defer { ScrollCatcher.Catcher.probing = false }
        var v = root.hitTest(root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
        // Kacheln und Regler reagieren selbst auf jede Richtung
        if v is PanArea.Catcher { return }
        control = v as? ScrollCatcher.Catcher
        while let x = v {
            if let s = x as? NSScrollView, let d = s.documentView {
                // Ein nicht waagerecht wachsendes Textfeld (z. B. im Playground) darf das Wischen zwischen Reitern nicht blockieren
                let fixedText = (d as? NSTextView).map { !$0.isHorizontallyResizable } ?? false
                if !fixedText, d.frame.width > s.contentSize.width + 1 { scrollers.append(s) }
                if d.frame.height > s.contentSize.height + 1 { nested = true }
            }
            v = x.superview
        }
        area = areas.allObjects.filter { $0.window === w && $0.bounds.contains($0.convert(e.locationInWindow, from: nil)) }.max { $0.level < $1.level }
    }
    /// Kann unter dem Zeiger noch etwas in diese Richtung rollen? Dann hat es Vorrang vor den Reitern
    private func blocked(_ x: Double) -> Bool {
        scrollers.contains { s in
            let at = s.contentView.bounds.minX, end = (s.documentView?.frame.width ?? 0) - s.contentSize.width
            return x > 0 ? at > 1 : at < end - 1
        }
    }
    private func decide(_ x: Double, _ y: Double) -> Course? {
        if control != nil, !nested || abs(x) > abs(y) * 1.25 { return .control }
        if control == nil, area != nil, abs(x) > abs(y) * 1.05, !blocked(x) { return .swipe }
        return nil
    }

    /// - Returns: ob das Ereignis an die Ansichten weitergeht
    func handle(_ e: NSEvent) -> Bool {
        // Regler folgen den Fingern, unabhängig von „Natürliches Scrollen“
        let sign = e.isDirectionInvertedFromDevice ? 1.0 : -1.0
        if !e.momentumPhase.isEmpty { return course != .control && course != .swipe }
        if e.phase.isEmpty {
            // Mausrad ohne Anfang und Ende: in einer rollenden Spalte nur mit Umschalttaste (dann kommt die Bewegung waagerecht an)
            look(e)
            let x = e.scrollingDeltaX * sign, y = -e.scrollingDeltaY * sign
            guard let c = control, !nested || x != 0 else { return true }
            c.turn?((x != 0 ? x : y) * (e.hasPreciseScrollingDeltas ? 1 : 8), false)
            finish?.cancel()
            let w = DispatchWorkItem { [weak c] in MainActor.assumeIsolated { c?.turn?(0, true) } }
            finish = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
            return false
        }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
            look(e)
            area?.begin?()
            (course, dx, dy, recentX, recentY) = (control == nil && area == nil ? .others : .open, 0, 0, 0, 0)
            return true
        }
        let x = e.scrollingDeltaX, y = e.scrollingDeltaY
        dx += x; dy += y
        recentX = recentX * 0.85 + x; recentY = recentY * 0.85 + y
        var fresh = false
        if course == .open, abs(dx) + abs(dy) > 5 {
            if let c = decide(dx, dy) { course = c; fresh = true } else if abs(dx) + abs(dy) > 20 { course = .others }
        } else if course == .others, abs(recentX) > 6, abs(recentX) > abs(recentY) * 1.8, let c = decide(recentX, recentY) {
            // Schräg begonnen, dann klar waagerecht: Das war gemeint
            (course, dx, dy, fresh) = (c, recentX, recentY, true)
        }
        let over = e.phase.contains(.ended) || e.phase.contains(.cancelled)
        switch course {
        case .open, .others: return true
        case .control:
            // Der Weg bis zur Entscheidung zählt mit
            let a = fresh ? dx : x, b = fresh ? dy : y
            control?.turn?((nested || abs(dx) >= abs(dy) ? a : -b) * sign, false)
            if over { control?.turn?(0, true) }
        case .swipe:
            area?.drag?(dx, recentX)
            if over { area?.drop?(dx, recentX) }
        }
        // Das Ende muss auch die Rollfläche erfahren, sie hat den Anfang gesehen
        return over
    }
}

/// Meldet Scrollbewegungen an ein einzelnes Bedienelement, ohne Klicks abzufangen. Positiv heißt: Finger nach rechts oder oben.
struct ScrollCatcher: NSViewRepresentable {
    /// Weg in Punkten und ob die Bewegung zu Ende ist
    let turn: (Double, Bool) -> Void
    func makeNSView(context: Context) -> Catcher { Fingers.shared.start(); return Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.turn = turn }

    final class Catcher: NSView {
        var turn: ((Double, Bool) -> Void)?
        /// Wahr, während `Fingers` nachsieht, was unter dem Zeiger liegt
        static var probing = false
        override func hitTest(_ p: NSPoint) -> NSView? { Self.probing ? super.hitTest(p) : nil }
    }
}

/// Fläche, auf der waagerechtes Wischen zwischen Reitern wechselt
struct SwipeCatcher: NSViewRepresentable {
    /// Liegen Flächen übereinander, gilt die höchste
    let level: Int
    var begin: () -> Void = {}
    /// Weg seit Beginn und jüngste Geschwindigkeit
    let drag: (Double, Double) -> Void, drop: (Double, Double) -> Void
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { (v.level, v.begin, v.drag, v.drop) = (level, begin, drag, drop) }

    final class Probe: NSView {
        var level = 0, begin: (() -> Void)?, drag: ((Double, Double) -> Void)?, drop: ((Double, Double) -> Void)?
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { if window != nil { Fingers.shared.add(self) } }
    }
}

/// Reiter, die den Fingern folgen: Der Inhalt läuft mit, ab einem kurzen Weg wechselt er. Am ersten und letzten gibt er nur wenig nach.
struct SwipeTabs<T: Hashable>: ViewModifier {
    let all: [T], value: T, level: Int, pick: (T) -> Void
    @State private var shift: CGFloat = 0
    @State private var fired = false
    @Environment(\.accessibilityReduceMotion) private var calm

    private func next(_ dx: Double) -> T? {
        guard let i = all.firstIndex(of: value) else { return nil }
        let j = i + (dx < 0 ? 1 : -1)
        return all.indices.contains(j) ? all[j] : nil
    }
    private func go(_ t: T) {
        fired = true
        pick(t)
        withAnimation(calm ? nil : .snappy(duration: 0.28)) { shift = 0 }
    }
    func body(content: Content) -> some View {
        content.offset(x: shift).clipped().background(SwipeCatcher(level: level, begin: { fired = false }) { dx, _ in
            guard !fired else { return }
            let t = next(dx)
            if let t, abs(dx) > 120 { go(t) } else if !calm { shift = t == nil ? dx * 0.18 : dx * 0.9 }
        } drop: { dx, speed in
            defer { fired = false }
            guard !fired else { return }
            if let t = next(dx), (abs(dx) > 64 || (abs(dx) > 36 && dx * speed >= -1)) { go(t) } else { withAnimation(.snappy(duration: 0.25)) { shift = 0 } }
        })
    }
}

extension View {
    /// Wischen wechselt zwischen den Reitern in ihrer Reihenfolge
    func swipeTabs<T: Hashable>(_ all: [T], _ value: T, level: Int = 0, _ pick: @escaping (T) -> Void) -> some View { modifier(SwipeTabs(all: all, value: value, level: level, pick: pick)) }
    /// Inhalt läuft oben und unten weich aus, statt an einer Kante abzureißen
    func softEdges(_ top: CGFloat = 16, _ bottom: CGFloat = 22) -> some View {
        mask { VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
        } }
    }
}
