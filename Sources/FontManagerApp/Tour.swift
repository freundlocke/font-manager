import AppKit
import FontActivation
import FontManagerCore
import FontStore
import SwiftUI

/// Merkt sich Aktivierungen nur im Speicher. Damit lassen sich echte Zustände zeigen, ohne macOS zu verändern.
final class DemoFontSystem: FontSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var on: [String: ActivationScope] = [:]
    func scope(of path: String) -> ActivationScope? { lock.withLock { on[path] } }
    func register(_ path: String, _ scope: ActivationScope) throws { lock.withLock { on[path] = scope } }
    func unregister(_ path: String, _ scope: ActivationScope) throws { lock.withLock { on[path] = nil } }
    func setEnabled(_ path: String, _ enabled: Bool) throws {}
    func activePaths() -> Set<String> { lock.withLock { Set(on.keys) } }
    func activePath(for postScriptName: String) -> String? { nil }
    func loginSession() -> String { "demo" }
}

/// Nachgemachte Scrollbewegung für die Klickprobe
private final class FakeScroll: NSEvent {
    private let w: NSWindow, at: NSPoint, way: CGVector, step: NSEvent.Phase, flags: NSEvent.ModifierFlags
    init(_ w: NSWindow, _ at: NSPoint, _ way: CGVector, _ step: NSEvent.Phase, _ flags: NSEvent.ModifierFlags) {
        (self.w, self.at, self.way, self.step, self.flags) = (w, at, way, step, flags)
        super.init()
    }
    required init?(coder: NSCoder) { nil }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { w }
    override var locationInWindow: NSPoint { at }
    override var scrollingDeltaX: CGFloat { way.dx }
    override var scrollingDeltaY: CGFloat { way.dy }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var isDirectionInvertedFromDevice: Bool { true }
    override var phase: NSEvent.Phase { step }
    override var momentumPhase: NSEvent.Phase { [] }
    override var modifierFlags: NSEvent.ModifierFlags { flags }
}

extension AppModel {
    private var window: NSWindow? { NSApp.windows.first { $0.title == "Font-Manager" && $0.contentView != nil } }

    /// Wählt jede Familie einmal in allen Reitern der Detailspalte und beiden Ansichten aus und beendet das Programm. Findet Abstürze der Oberfläche.
    func walkThrough() async {
        // Sonst bremst macOS den Lauf im Hintergrund auf ein Vielfaches der Zeit
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Probelauf")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        var times: [(Duration, String)] = []
        let old = (view, tab)
        // FONTMANAGER_NUR=text nimmt nur diesen Teil, so laufen mehrere Instanzen nebeneinander
        let only = ProcessInfo.processInfo.environment["FONTMANAGER_NUR"].map { $0.split(separator: ",").map(String.init) } ?? []
        for (v, t) in [(ViewMode.compact, DetailTab.styles), (.compact, .text), (.compact, .glyphs), (.compact, .details), (.browse, .styles)] where only.isEmpty || only.contains(v == .browse ? "browse" : "\(t)") {
            (view, tab) = (v, t)
            for row in rows {
                let t = ContinuousClock.now
                select(row.name)
                for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(5)) }
                let d = ContinuousClock.now - t
                times.append((d, row.name))
            }
            print("✓ \(v) \(t)"); fflush(stdout)
        }
        (view, tab) = old
        times.sort { $0.0 > $1.0 }
        func ms(_ d: Duration) -> String { "\(Int(d / .milliseconds(1))) ms" }
        print("Probelauf bestanden: \(rows.count) Familien, Mitte \(ms(times[times.count / 2].0)), langsamste \(times.prefix(5).map { "\($0.1) \(ms($0.0))" }.joined(separator: ", "))")
        NSApp.terminate(nil)
    }

    /// Schickt dem eigenen Fenster echte Mausklicks und prüft, was sie bewirken. Aktiviert wird nur im Speicher.
    func clickTest() async {
        let old = (view, tab)
        (view, tab, section) = (.compact, .styles, .all)
        window?.setContentSize(NSSize(width: 1440, height: 900))
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        func click(_ x: CGFloat, _ y: CGFloat, _ m: NSEvent.ModifierFlags = [], twice: Bool = false) async {
            guard let w = window else { return }
            for (t, n) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1)] + (twice ? [(.leftMouseDown, 2), (.leftMouseUp, 2)] : []) {
                if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: w.frame.height - y), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                try? await Task.sleep(for: .milliseconds(twice ? 40 : 60))
            }
            try? await Task.sleep(for: .milliseconds(900))
        }
        /// Zwei Finger auf dem Trackpad: Anfang, Weg in Schritten, Ende. macOS stellt nachgemachte Scrollbewegungen ohne Freigabe nicht zu,
        /// deshalb gehen sie hier in derselben Reihenfolge von Hand an die Empfänger: erst an `Fingers`, dann an die Kacheln unter dem Zeiger.
        func scroll(_ x: CGFloat, _ y: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0, flags: NSEvent.ModifierFlags = []) async {
            guard let w = window, let root = w.contentView else { return }
            for phase in [NSEvent.Phase.began] + Array(repeating: .changed, count: 10) + [.ended] {
                let go = phase == .changed
                let e = FakeScroll(w, NSPoint(x: x, y: w.frame.height - y), CGVector(dx: go ? dx / 10 : 0, dy: go ? dy / 10 : 0), phase, flags)
                if Fingers.shared.handle(e) {
                    ScrollCatcher.Catcher.probing = true
                    let v = root.hitTest(root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
                    ScrollCatcher.Catcher.probing = false
                    if v is PanArea.Catcher { v?.scrollWheel(with: e) }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        func key(_ c: String, _ code: UInt16, _ m: NSEvent.ModifierFlags = []) async {
            if let w = window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
            try? await Task.sleep(for: .milliseconds(120))
        }
        var failed = 0
        func check(_ what: String, _ ok: Bool, _ note: Any = "") { print(ok ? "✓" : "✗", what, ok ? "" : note); if !ok { failed += 1 } }
        let defaults = UserDefaults.standard, kept = ["probegroesse.kompakt", "stoebern.zoom", "stoebern.zeichen"].map { ($0, defaults.object(forKey: $0)) }
        defaults.set(20.0, forKey: "probegroesse.kompakt"); defaults.set(TileGrid.standard, forKey: "stoebern.zoom"); defaults.set(2.0, forKey: "stoebern.zeichen")
        try? await Task.sleep(for: .milliseconds(500))
        let first = rows[0].name, row: CGFloat = 225
        func active() -> Int { rows[0].active }
        let a = active()
        await click(293, row); check("Schalter in der Zeile", (active() > 0) != (a > 0))
        await click(293, row); check("Schalter zurück", (active() > 0) == (a > 0))
        check("Schalter wählt nicht aus", selection.isEmpty)
        let h = rows[0].hearts
        demoHover = first
        await click(1402, row); check("Herz", rows[0].hearts != h)
        await click(1402, row); check("Herz zurück", rows[0].hearts == h)
        demoHover = nil
        await click(336, row); check("Pfeil klappt auf", openRows == [first])
        await click(336, row); check("Pfeil klappt zu", openRows.isEmpty)
        await click(640, row); check("Klick wählt aus", selection == [first])
        await scroll(1250, 700, dx: -200); check("Wischen wechselt den Reiter der Schriftübersicht", tab == .text, tab)
        await scroll(1250, 700, dx: 60, dy: -200); check("Schräg rollen wechselt ihn nicht", tab == .text, tab)
        await scroll(1250, 420, dy: -200); check("Senkrecht rollen wechselt ihn nicht", tab == .text, tab)
        await scroll(1250, 420, dx: 200); check("Zurück wischen", tab == .styles, tab)
        await click(640, row); check("Erneuter Klick schließt", selection.isEmpty)
        await click(640, row); await click(1097, 26); check("Schließen in der Detailspalte", selection.isEmpty)
        func size() -> Double { defaults.double(forKey: "probegroesse.kompakt") }
        await scroll(640, 143, dx: 120); check("Regler folgt dem Trackpad nach rechts", size() > 45, size())
        let big = size()
        await scroll(640, 143, dx: -80); check("Regler folgt dem Trackpad nach links", size() < big - 20, size())
        defaults.set(20.0, forKey: "probegroesse.kompakt")
        await click(1373, 143); check("Filter klappen auf", filtersOpen)
        let all = rows.count
        await click(423, 202); check("Filter Serif", filters.count == 1 && rows.count < all && rows.count > 0, filters.map(\.label))
        await click(1373, 143); check("Filter klappen zu", !filtersOpen); filters = []
        view = .compact; check("Liste ist die Ansicht", view == .compact)
        await click(293, row); check("Schalter in der kompakten Liste", (active() > 0) != (a > 0))
        await click(293, row); check("Schalter in der kompakten Liste zurück", (active() > 0) == (a > 0))
        await click(1275, 26)
        await key("P", 35); await key("P", 35)
        try? await Task.sleep(for: .milliseconds(500)); check("Suchfeld nimmt Text", search == "PP", search); search = ""
        await click(223, 26); check("Seitenleiste ausblenden", !sidebar)
        await click(107, 26); check("Seitenleiste einblenden", sidebar)
        view = .browse; check("Umschalter: Stöbern", view == .browse)
        try? await Task.sleep(for: .seconds(1))
        await click(683, 379); check("Kachel beim Stöbern", selection.count == 1)
        await click(683, 379); check("Erneuter Klick auf die Kachel schließt", selection.isEmpty)
        func zoom() -> Double { defaults.double(forKey: "stoebern.zoom") }
        await scroll(800, 500, dy: 150, flags: .command); check("⌘ und Scrollen zoomt heran", zoom() > TileGrid.standard * 1.2, zoom())
        await scroll(800, 500, dy: -400, flags: .command); check("⌘ und Scrollen zoomt heraus", zoom() < TileGrid.standard, zoom())
        defaults.set(TileGrid.standard, forKey: "stoebern.zoom"); try? await Task.sleep(for: .seconds(1))
        // Das Fenster wandert, die Kacheln bleiben im Fenster an derselben Stelle
        await scroll(800, 500, dx: -300, dy: -300)
        // Der erste Punkt kann in die Lücke zwischen zwei Kacheln fallen
        var tile = CGPoint(x: 800, y: 500)
        for d in [0.0, 30, 60] { tile = CGPoint(x: 800 + d, y: 500 + d); await click(tile.x, tile.y); if !selection.isEmpty { break } }
        let before = selection, spot = window?.frame.origin ?? .zero
        selection = []; try? await Task.sleep(for: .milliseconds(500))
        for i in 1...10 { window?.setFrameOrigin(NSPoint(x: spot.x - CGFloat(i) * 6, y: spot.y - CGFloat(i) * 4)); try? await Task.sleep(for: .milliseconds(16)) }
        try? await Task.sleep(for: .milliseconds(500))
        await click(tile.x, tile.y); check("Kacheln bleiben beim Verschieben am Fenster", !before.isEmpty && selection == before, (before, selection))
        selection = []; window?.setFrameOrigin(spot); try? await Task.sleep(for: .milliseconds(500))
        let z = zoom()
        await scroll(800, 69, dx: 60); check("Regler Zoom folgt dem Trackpad", zoom() > z, zoom())
        defaults.set(TileGrid.standard, forKey: "stoebern.zoom"); try? await Task.sleep(for: .seconds(1))
        await click(683, 379, .option); try? await Task.sleep(for: .milliseconds(500)); check("⌥-Klick öffnet die Kachel groß", stage != nil && selection.isEmpty)
        await key("\u{1b}", 53); try? await Task.sleep(for: .seconds(1))
        await click(683, 379, twice: true); check("Doppelklick öffnet die Kachel groß", stage != nil)
        stageTab = .overview
        await scroll(800, 500, dx: -200); check("Wischen zum Playground", stageTab == .playground, stageTab)
        await scroll(800, 500, dx: 200); check("Wischen vom Playground zurück zur Übersicht", stageTab == .overview, stageTab)
        await key("\u{1b}", 53); try? await Task.sleep(for: .seconds(1)); check("Esc schließt die Großansicht", stage == nil)
        selection = []; view = .compact
        try? await Task.sleep(for: .milliseconds(500))
        await click(640, row, .option); try? await Task.sleep(for: .milliseconds(500)); check("⌥-Klick in der Liste", stage?.family == first)
        await click(290, 31); try? await Task.sleep(for: .seconds(1)); check("Zurück-Knopf", stage == nil)
        selection = []; await click(640, row, twice: true); check("Doppelklick in der Liste", stage?.family == first)
        await click(290, 31); try? await Task.sleep(for: .seconds(1))
        selection = []; section = .sets
        let count = catalog.sets.count
        demoHover = "set:"
        try? await Task.sleep(for: .seconds(1))
        let s = catalog.sets[0].id, on = activeSets.contains(s)
        await click(508, 284); check("Schalter am Set", activeSets.contains(s) != on)
        await click(400, 180); check("Ordner öffnet das Set", section == .set(s))
        // Tippen braucht das vordere Fenster
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
        // Platz hinter dem letzten Set: Spalten und Zeilen ausgerechnet wie im Raster
        section = .sets; try? await Task.sleep(for: .seconds(1))
        let wide = 1440 - (defaults.object(forKey: "seitenleistenbreite") as? Double ?? 250) - 48, n = Int((wide + 24) / 244), cell = min(320, (wide - Double(n - 1) * 24) / Double(n))
        let left = 1440 - 24 - wide + (wide - Double(n) * cell - Double(n - 1) * 24) / 2
        await click(left + (Double(count % n) + 0.5) * cell + Double(count % n) * 24, 120 + 24 + Double(count / n) * 204 + 100)
        try? await Task.sleep(for: .milliseconds(500)); check("Namensfeld hat den Cursor", window?.firstResponder is NSTextView, "Fenster vorne: \(window?.isKeyWindow == true)")
        for c in "Probe" { await key(String(c), 0) }
        await key("\r", 36); try? await Task.sleep(for: .seconds(2))
        let made = catalog.sets.first { $0.name == "Probe" }
        check("Zarter Ordner legt ein Set an und öffnet es", made != nil && section == .set(made!.id), catalog.sets.map(\.name))
        if let made {
            picking = made; try? await Task.sleep(for: .seconds(1)); check("Auswahl der Schriften öffnet sich", window?.attachedSheet != nil)
            picking = nil; try? await Task.sleep(for: .milliseconds(700)); section = .all
            edit { try $0.deleteSet(made.id) }; try? await Task.sleep(for: .milliseconds(700))
        }
        demoHover = nil
        for (k, v) in kept { defaults.set(v, forKey: k) }
        _ = try? await manager?.reset()
        (view, tab) = old
        print(failed == 0 ? "Klickprobe bestanden" : "Klickprobe: \(failed) Fehler")
        NSApp.terminate(nil)
    }

    /// Die Zeile unter dem Zeiger wird aus der Höhe berechnet. Sie muss dieselbe sein, die ein Klick an dieser Stelle trifft.
    /// Der echte Zeiger bleibt liegen, dafür wandert das Fenster unter ihm.
    func pointerTest() async {
        window?.setContentSize(NSSize(width: 1440, height: 900))
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
        (view, section, selection) = (.compact, .all, [])
        let old = order; order = .name
        try? await Task.sleep(for: .seconds(1))
        var failed = 0
        func send(_ t: NSEvent.EventType, _ y: CGFloat, _ clicks: Int) {
            guard let w = window, let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: 640, y: w.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: clicks > 0 ? 1 : 0) else { return }
            NSApp.postEvent(e, atStart: false)
        }
        func run(_ what: String) async {
            try? await Task.sleep(for: .milliseconds(700))
            var wrong: [String] = []
            for y in stride(from: CGFloat(215), through: 875, by: 110) {
                let mouse = NSEvent.mouseLocation
                if let w = window { w.setFrameOrigin(NSPoint(x: mouse.x - 640, y: mouse.y - w.frame.height + y)) }
                probesPointer = true
                for _ in 0..<3 { send(.mouseMoved, y, 0); try? await Task.sleep(for: .milliseconds(60)) }
                let over = board.hovered; probesPointer = false
                send(.leftMouseDown, y, 1); try? await Task.sleep(for: .milliseconds(40)); send(.leftMouseUp, y, 1)
                try? await Task.sleep(for: .milliseconds(450))
                if selection != (over.map { [$0] } ?? []) { wrong.append("\(Int(y)): \(over ?? "–") statt \(selection.first ?? "–")") }
                selection = []; try? await Task.sleep(for: .milliseconds(450))
            }
            print(wrong.isEmpty ? "✓" : "✗", what, wrong.isEmpty ? "" : wrong); if !wrong.isEmpty { failed += 1 }
        }
        await run("Zeile unter dem Zeiger")
        scrollTarget = rows[min(300, rows.count - 1)].name; await run("gerollt")
        order = .foundry; scrollTarget = rows[0].name; await run("nach Foundry"); order = old
        print("Zeigerprobe: \(failed) Fehler")
        NSApp.terminate(nil)
    }

    /// Rollt beide Listen einmal durch und misst, wie lange ein Bild höchstens braucht
    func scrollTest() async {
        // Im Hintergrund drosselt macOS die Rechenkerne, das verfälscht die Messung
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Messung")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let old = view
        window?.setContentSize(NSSize(width: 1440, height: 900))
        section = .all; selection = []
        for v in [ViewMode.compact] {
            view = v
            try? await Task.sleep(for: .seconds(2))
            func views(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(views) }
            guard let s = views(window!.contentView!).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { continue }
            var times: [Double] = []
            for _ in 0..<500 {
                // Rechenzeit der Oberfläche, nicht Uhrzeit: Sonst mischt sich das Warten auf den Bildschirm und auf andere Programme hinein
                let t = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                s.contentView.scroll(to: NSPoint(x: 0, y: s.contentView.bounds.minY + 45)); s.reflectScrolledClipView(s.contentView)
                window?.layoutIfNeeded(); CATransaction.flush()
                await Task.yield()
                times.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t) / 1e6)
                try? await Task.sleep(for: .milliseconds(6))
            }
            times.sort()
            print("\(v.rawValue): Mitte \(times[250].formatted(.number.precision(.fractionLength(1)))) ms, 99 % unter \(times[494].formatted(.number.precision(.fractionLength(1)))) ms, längstes \(times[499].formatted(.number.precision(.fractionLength(1)))) ms, über 16 ms: \(times.filter { $0 > 16 }.count) von 500")
        }
        view = old
        NSApp.terminate(nil)
    }

    /// Geht durch alle Bereiche und legt je ein Bild des eigenen Fensters in den Ordner FONTMANAGER_BILD, hell und dunkel.
    func windowTour() async {
        let dir = ProcessInfo.processInfo.environment["FONTMANAGER_BILD"] ?? NSTemporaryDirectory()
        func shot(_ name: String, after pause: Int = 1300) async {
            if let only = ProcessInfo.processInfo.environment["FONTMANAGER_NUR"], !only.split(separator: ",").contains(where: { name.hasSuffix($0) }) { return }
            try? await Task.sleep(for: .milliseconds(pause))
            guard let main = window else { return print("kein Fenster") }
            let w = main.attachedSheet ?? main
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(dir)/\(name).png"]
            try? p.run()
            while p.isRunning { try? await Task.sleep(for: .milliseconds(30)) }
            if p.terminationStatus != 0 { selfPortrait(w, to: "\(dir)/\(name).png") }
        }
        func on(_ name: String, _ scope: ActivationScope) async { _ = try? await manager?.activate([.family(name)], scope: scope, conflicts: .skip, confirmed: true) }
        let old = (view, tab)
        window?.setContentSize(NSSize(width: 1440, height: 900))
        window?.makeFirstResponder(nil)
        // Der echte Zeiger soll auf den Bildern nichts hervorheben; aktiv sein muss das Fenster für die richtigen Farben
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Beispielzustände aus Dateien in FONTMANAGER_DEMO: je Zeile „Familie“ oder „Familie<Tab>dauerhaft“
        for l in (ProcessInfo.processInfo.environment["FONTMANAGER_DEMO"] ?? "").split(separator: "\n") {
            let p = l.split(separator: "\t").map(String.init)
            await on(p[0], p.count > 1 ? .persistent : .session)
        }
        if let s = catalog.sets.first { _ = try? await manager?.activateSet(s.id, scope: .session, conflicts: .skip, confirmed: true) }
        await refresh()
        message = ""
        print("Fenster aktiv: \(window?.isKeyWindow == true)")
        let chosen = ProcessInfo.processInfo.environment["FONTMANAGER_FAMILIE"] ?? rows.first?.name ?? ""
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let d = dark ? "dunkel-" : "hell-"
            (view, tab, section, selection, openRows, search, filters, filtersOpen) = (.compact, .styles, .all, [], [], "", [], false)
            colorMode = .form
            let filter = ProcessInfo.processInfo.environment["FONTMANAGER_FILTER"] ?? "", zoom = UserDefaults.standard.double(forKey: "stoebern.zoom")
            search = filter
            demoHover = rows.dropFirst(3).first?.name
            await shot(d + "liste")
            demoHover = nil
            await shot(d + "kompakt")
            search = ""; filtersOpen = true; filters = Set(FilterOption.all.filter { ["Serif", "Fein"].contains($0.label) }); await shot(d + "filter")
            filtersOpen = false; await shot(d + "filter-zu"); filters = []; search = filter
            select(chosen); try? await Task.sleep(for: .milliseconds(500)); scrollTarget = chosen; await shot(d + "schnitte")
            search = "familie:\"\(chosen)\""; openRows = [chosen]; selection = []; await shot(d + "aufgeklappt"); search = filter; openRows = []; select(chosen)
            tab = .text; await shot(d + "text")
            tab = .glyphs; await shot(d + "glyphen")
            selection = Set(rows.prefix(6).dropFirst(2).map(\.name)); scrollTarget = rows.first?.name; await shot(d + "auswahl")
            let defaults = UserDefaults.standard
            (selection, search, view) = ([], "", .browse); defaults.set(TileGrid.standard, forKey: "stoebern.zoom"); defaults.set(3.0, forKey: "stoebern.zeichen")
            demoTile = 30; await shot(d + "stoebern"); demoTile = nil
            for m in ColorMode.allCases { colorMode = m; await shot(d + "farbe-" + m.rawValue) }
            colorMode = .form
            defaults.set(8.0, forKey: "stoebern.zeichen"); try? await Task.sleep(for: .seconds(1)); await shot(d + "stoebern-zeichen"); defaults.set(3.0, forKey: "stoebern.zeichen"); try? await Task.sleep(for: .seconds(1))
            defaults.set(TileGrid.smallest, forKey: "stoebern.zoom"); await shot(d + "stoebern-weit")
            select(chosen); tab = .styles; defaults.set(250.0, forKey: "stoebern.zoom"); try? await Task.sleep(for: .seconds(1)); await shot(d + "stoebern-auswahl")
            selection = []; defaults.set(420.0, forKey: "stoebern.zoom"); demoTile = 1; await shot(d + "stoebern-nah"); demoTile = nil
            defaults.set(TileGrid.standard, forKey: "stoebern.zoom"); try? await Task.sleep(for: .seconds(1)); select(rows.last!.name); try? await Task.sleep(for: .seconds(1)); selection = []; await shot(d + "stoebern-ende")
            select(chosen); try? await Task.sleep(for: .seconds(1)); demoOpen = rows.firstIndex { $0.name == chosen }
            if !dark { for i in 1...6 { try? await Task.sleep(for: .milliseconds(20)); await shot(d + "oeffnen\(i)", after: 0) } }
            await shot(d + "gross"); stageTab = .playground; await shot(d + "playground")
            // Im verkürzten Rundgang (FONTMANAGER_NUR) geht die Großansicht erst jetzt auf
            try? await Task.sleep(for: .milliseconds(500)); (demoOpen, stage) = (nil, nil)
            defaults.set(zoom == 0 ? TileGrid.standard : zoom, forKey: "stoebern.zoom"); defaults.set(3.0, forKey: "stoebern.zeichen")
            (selection, view, section) = ([], .compact, .sets)
            demoHover = catalog.sets.dropFirst().first.map { "set:\($0.name)" }; await shot(d + "sets")
            demoHover = "set:"; await shot(d + "sets-neu"); demoHover = nil
            if let s = catalog.sets.first { picking = s; await shot(d + "aussuchen", after: 2000); picking = nil; try? await Task.sleep(for: .milliseconds(600)) }
            if let s = catalog.sets.first { section = .set(s.id); await shot(d + "set") }
            for (n, s) in [("adobe", Section.adobe), ("google", .google), ("verwalten", .folders), ("duplikate", .duplicates), ("verlauf", .history)] { stage = nil; section = s; await shot(d + n, after: n == "google" ? 4000 : 1300) }
            if let f = folderTree.first?.children.first { section = .folder(f.path); await shot(d + "ordner") }
            let r = ImageRenderer(content: StateSheet(family: chosen).environment(self).environment(\.colorScheme, dark ? .dark : .light))
            r.scale = 3
            var img: CGImage?
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { img = r.cgImage }
            if let img { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(d)rueckmeldung.png")) }
        }
        (view, tab) = old
        // Sonst würde der nächste gewöhnliche Start mit dieser Datenbank die Beispiele wirklich bei macOS anmelden
        _ = try? await manager?.reset()
        print("Rundgang fertig")
        NSApp.terminate(nil)
    }
}

/// Ersatz für die Aufnahme bei gesperrtem Bildschirm: Das Fenster zeichnet sich selbst, dann ohne Glas.
@MainActor private func selfPortrait(_ w: NSWindow, to path: String) {
    guard let v = w.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
    v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

/// Übersicht aller Zustände der Bedienelemente auf einem Blatt
struct StateSheet: View {
    let family: String
    private let states: [(String, Feedback)] = [("Ruhe", .init()), ("Überfahren", .init(hover: true)), ("Gedrückt", .init(hover: true, pressed: true)), ("An", .init(on: true)), ("Gesperrt", .init(enabled: false))]
    private func line<C: View>(_ name: String, @ViewBuilder _ cell: @escaping (Feedback) -> C) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            ForEach(states, id: \.0) { s in cell(s.1).frame(width: 118, height: 44) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle(title: "Rückmeldung")
            Grid(horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow { Text(""); ForEach(states, id: \.0) { Text($0.0).foregroundStyle(.secondary) } }
                line("Symbol") { f in FlatButton.Face(style: FlatButton(shape: .round), label: Image(systemName: "ellipsis"), pressed: false, forced: f) }
                line("Text") { f in FlatButton.Face(style: FlatButton(), label: Text("Aktivieren"), pressed: false, forced: f) }
                line("Schalter") { f in
                    Switch.Knob(on: f.on, hover: f.hover).drawing(f.pressed).opacity(f.enabled ? 1 : 0.35)
                }
            }.font(.system(size: 13))
            Text("Menü hinter den drei Punkten").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 8)
            ActionMenu(family: family) {}.background(RoundedRectangle(cornerRadius: UI.card).fill(UI.panel)).overlay(RoundedRectangle(cornerRadius: UI.card).strokeBorder(UI.line, lineWidth: 1))
        }.padding(28).background(UI.page)
    }
}
