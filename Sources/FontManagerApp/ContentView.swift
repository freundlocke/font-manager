import FontManagerCore
import FontStore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("seitenleistenbreite") private var width = 250.0
    private var isLibrary: Bool {
        switch model.section { case .duplicates, .related, .problems, .folders, .history, .google, .sets: false; default: true }
    }
    var body: some View {
        @Bindable var model = model
        let inset = model.sidebar ? width : 0
        // Beim Stöbern füllen die Kacheln das ganze Fenster; Seitenleiste, Kopf und Schriftübersicht liegen darüber
        let bleed = isLibrary && model.view == .browse && !model.rows.isEmpty
        let detail = isLibrary && model.selection.count == 1 ? model.selection.first : nil
        ZStack(alignment: .topLeading) {
            if bleed { BrowseView(insets: EdgeInsets(top: LibraryHead.bleedHeight, leading: inset, bottom: 0, trailing: detail == nil ? 0 : DetailView.width)).blur(radius: model.deep ? 12 : 0) }
            HStack(spacing: 0) {
                if model.sidebar { Color.clear.frame(width: width).allowsHitTesting(false) }
                VStack(spacing: 0) {
                    switch model.section {
                    case .duplicates: TopBar(); DuplicatesView()
                    case .related: TopBar(); RelatedView()
                    case .problems: TopBar(); ProblemsView()
                    case .folders: TopBar(); FoldersView()
                    case .history: TopBar(); HistoryView()
                    case .google: TopBar(); GoogleView()
                    case .sets: TopBar(); SetsView()
                    default: LibraryView(bleed: bleed)
                    }
                }
                .frame(minWidth: 560, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .background { if !bleed { UI.page } }
                .overlay(alignment: .bottomTrailing) { StatusBar().padding(14).padding(.bottom, isLibrary || model.section == .sets ? 0 : 48) }
                // Feste Breite statt HSplitView: Der geriet mit diesem Inhalt in eine Layout-Schleife und stürzte ab
                if let detail { DetailView(family: detail).frame(width: DetailView.width).transition(.move(edge: .trailing)) }
            }.blur(radius: model.deep ? 12 : 0)
            if let s = model.stage { StageView(stage: s, inset: inset).id(s.family) }
            if model.sidebar { SidebarPanel(width: $width, over: bleed || model.stage != nil).transition(.move(edge: .leading)) }
        }
        .animation(.snappy(duration: 0.25), value: detail != nil)
        .background(WindowSetup())
        .ignoresSafeArea(.container, edges: .top)
        .coordinateSpace(.named("fenster"))
        .tint(UI.active)
        .sheet(item: $model.picking) { FontPicker(set: $0) }
        .onChange(of: model.message) { _, m in if !m.isEmpty, !m.hasPrefix("Lese "), !m.hasPrefix("Messe ") { AccessibilityNotification.Announcement(m).post() } }
        .alert(model.question?.title ?? "", isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.question = nil } }), presenting: model.question) { q in
            ForEach(Array(q.choices.enumerated()), id: \.offset) { _, c in Button(c.label, role: c.destructive ? .destructive : nil) { c.run() } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text($0.text) }
    }
}

/// Oberste Zeile im Hauptbereich: Ansicht links, Suche rechts
struct TopBar: View {
    @Environment(AppModel.self) private var model
    var library = false
    /// Beim Stöbern steht der Name des Bereichs hier statt als große Überschrift
    var title: String?
    static let height: CGFloat = 52
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            if !model.sidebar { SidebarToggle().padding(.leading, 66) }
            if library {
                Segments(label: "Ansicht", options: [(ViewMode.compact, "Liste (⌘1)", "list.bullet"), (.browse, "Stöbern (⌘2)", "square.grid.3x3.fill")],
                         value: model.view, quiet: true) { model.view = $0 }.frame(width: 94)
            }
            if let title { Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.leading, 8); Text(UI.count(model.rows.count, "Familie", "Familien")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            FlatField(prompt: "Schrift suchen", text: $model.search, icon: "magnifyingglass", focusCall: model.searchCall).frame(minWidth: 160, maxWidth: 280).help("Suchen (⌘F)")
        }.padding(.horizontal, UI.margin).frame(height: Self.height)
    }
}

/// Leere Symbolleiste, damit die Fensterknöpfe auf der Höhe der Kopfzeile sitzen
struct WindowSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) {}
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            guard let w = window, w.toolbar == nil else { return }
            w.toolbar = NSToolbar()
            w.toolbarStyle = .unified
            w.titlebarSeparatorStyle = .none
        }
    }
}

/// Was gerade geschehen ist und der Weg zurück. Erscheint nur, wenn es etwas zu sagen gibt, und geht von selbst wieder.
struct StatusBar: View {
    @Environment(AppModel.self) private var model
    @State private var hover = false
    var body: some View {
        ZStack {
            if model.busy || !model.message.isEmpty {
                HStack(spacing: 8) {
                    if model.busy { ProgressView().controlSize(.mini) }
                    Text(model.message).lineLimit(1).truncationMode(.middle).help(model.message).accessibilityLabel("Meldung: \(model.message)").frame(maxWidth: 420).fixedSize(horizontal: true, vertical: false)
                    Button("Zurücknehmen", systemImage: "arrow.uturn.backward") { model.undo() }.buttonStyle(FlatButton(quiet: true, size: 26)).disabled(model.busy).help("Letzte Änderung zurücknehmen (⌥⌘Z)")
                }.font(.system(size: 13)).padding(.leading, 16).padding(.trailing, 4).frame(height: UI.control)
                    .milk(Capsule()).onHover { hover = $0 }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.message.isEmpty)
        .task(id: "\(model.message)\(model.busy)\(hover)") {
            guard !model.message.isEmpty, !model.busy, !hover, model.manager != nil else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { model.message = "" }
        }
    }
}

/// Schriftbereich: Überschrift, Werkzeuge, Filter, darunter die Liste. Beim Stöbern nur der Kopf, die Kacheln liegen im Fenster dahinter.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let bleed: Bool
    @State private var head: CGFloat = 174
    var body: some View {
        // Der Kopf schwebt über der Liste und bleibt immer derselbe, sonst verlöre das Suchfeld beim Tippen den Cursor
        ZStack(alignment: .top) {
            if !bleed {
                if model.rows.isEmpty { EmptyLibrary().padding(.top, head) } else { FamilyTable(top: head) }
            }
            LibraryHead(bleed: bleed).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { head = $0 }
        }.frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) { if model.selection.count > 1 { SelectionBar().transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.snappy(duration: 0.2), value: model.selection.count > 1)
    }
}

/// Kopf des Schriftbereichs. Alle Werkzeuge stehen in einer Zeile, die Filter klappen darunter auf.
struct LibraryHead: View {
    @Environment(AppModel.self) private var model
    @AppStorage("probetext") private var sample = ""
    @AppStorage("probegroesse.kompakt") private var small = 20.0
    @AppStorage("stoebern.zeichen") private var letters = 3.0
    @AppStorage("stoebern.zoom") private var zoom = TileGrid.standard
    let bleed: Bool
    /// Höhe des Kopfs beim Stöbern mit eingeklappten Filtern
    static let bleedHeight: CGFloat = TopBar.height + UI.control + 14

    private var title: String {
        switch model.section {
        case .folder(let p): (p as NSString).lastPathComponent
        case .set(let id): model.catalog.set(id)?.name ?? "Set"
        case .tag(let id): model.catalog.tags.first { $0.id == id }?.name ?? "Tag"
        case .active: "Aktiv"; case .favorites: "Favoriten"; case .installed: "Installiert"; case .adobe: "Adobe Fonts"
        default: "Alle Schriften"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBar(library: true, title: bleed ? title : nil)
            if !bleed { LibraryHeader().padding(.horizontal, UI.margin).padding(.top, 8).padding(.bottom, 16) }
            HStack(spacing: 8) {
                FlatField(prompt: "Probetext", text: $sample, icon: "character.cursor.ibeam").frame(minWidth: 120, maxWidth: 260).help("Steht in jeder Zeile. Leer: Name der Familie")
                switch model.view {
                case .compact: Regler(name: "Größe", value: $small, range: 12...160, unit: " pt").frame(minWidth: 150, maxWidth: 210)
                case .browse:
                    Regler(name: "Zeichen", value: $letters, range: 1...16).frame(minWidth: 130, maxWidth: 180).help("So viele Zeichen stehen auf jeder Kachel. Mit mehr Zeichen wird sie breiter")
                    Regler(name: "Zoom", value: Binding(get: { log2(zoom) }, set: { zoom = exp2($0) }), range: log2(TileGrid.smallest)...log2(TileGrid.largest), step: 0.02) { "\(Int((exp2($0) / TileGrid.standard * 100).rounded())) %" }
                        .frame(minWidth: 130, maxWidth: 180).help("Auch mit zwei Fingern spreizen, ⌘ und Scrollen oder ⌘+ und ⌘−")
                }
                Spacer(minLength: 0)
                SearchHelp()
                OrderButton()
                ColorButton()
                FilterButton()
            }.padding(.horizontal, UI.margin).padding(.bottom, 14)
            if model.filtersOpen { FilterPanel().padding(.horizontal, UI.margin).padding(.bottom, 14).transition(.move(edge: .top).combined(with: .opacity)) }
            else if !model.filters.isEmpty { FilterChips().padding(.horizontal, UI.margin).padding(.bottom, 14) }
            if !model.searchError.isEmpty { Label(model.searchError, systemImage: "exclamationmark.triangle").font(.system(size: 13)).padding(.horizontal, UI.margin).padding(.bottom, 10) }
        }
        .background { if bleed { Frost(material: .headerView, over: true) } }
        .overlay(alignment: .bottom) { if bleed { Hairline() } }
        .clipped()
    }
}

/// Reihenfolge der Familien
struct OrderButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Menu {
            Picker("Ordnen nach", selection: Binding(get: { model.order }, set: { model.order = $0 })) { ForEach(RowOrder.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline)
        } label: { Label("Reihenfolge", systemImage: "arrow.up.arrow.down") }
            .menuStyle(.button).buttonStyle(FlatButton(shape: .round, inverse: model.order != .name)).menuIndicator(.hidden).help("Ordnen nach Name oder Foundry").accessibilityValue(model.order.title)
    }
}

struct SearchHelp: View {
    @State private var shown = false
    private let examples = [("tag:elegant NICHT tag:trial", "Tags verknüpfen mit UND, ODER, NICHT"), ("gewicht:300-500", "Strichstärke von bis"),
                            ("foundry:dinamo", "Name der Type-Foundry"), ("format:otf", "Dateiformat"), ("achse:wght", "Variable Schriften mit dieser Achse"), ("stil:grotesk", "renaissance, barock, didone, egyptienne, geometrisch, humanistisch …, unsicher"), ("form:serif", "serif, slab, sans, script"),
                            ("merkmal:kontrastreich", "schmal, breit, gleichmäßig, große-x-höhe …"), ("funktion:smcp", "Mit dieser OpenType-Funktion"), ("schnitte:8-99", "Umfang der Familie"), ("ist:favorit", "Schnitte mit Herz"),
                            ("ordner:Kunde", "Ordnername im Pfad"), ("quelle:adobe", "own, google, installed oder adobe")]
    var body: some View {
        Button("Suchhilfe", systemImage: "questionmark") { shown.toggle() }.buttonStyle(FlatButton(shape: .round, quiet: true, inverse: shown)).help("Was die Suche versteht").popover(isPresented: $shown) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                Text("Das versteht die Suche, außer Namen:").font(.headline).gridCellColumns(2)
                ForEach(examples, id: \.0) { e in GridRow { Text(e.0).monospaced().textSelection(.enabled); Text(e.1) } }
            }.padding(20)
        }
    }
}

struct LibraryHeader: View {
    @Environment(AppModel.self) private var model

    private var counts: String {
        let on = model.rows.filter { $0.active > 0 }.count
        return UI.count(model.rows.count, "Familie", "Familien") + (on > 0 ? " · \(on.formatted()) aktiv" : "")
    }
    private func head(_ title: String, _ text: String = "") -> some View { PageTitle(title: title, text: text.isEmpty ? counts : "\(counts) · \(text)") }
    /// Schalter mit Beschriftung für alles, was als Ganzes an- und ausgeht
    private func whole(_ label: String, _ on: Bool, _ change: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(spacing: 10) { Text(label).font(.system(size: 13, weight: .medium)); Switch(label: label, on: on, change: change) }.padding(.leading, 6)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            switch model.section {
            case .folder(let p):
                let on = model.isFolderOn(p)
                head((p as NSString).lastPathComponent, on ? "Neue Schriften gehen von selbst an" : "Wird überwacht")
                Spacer()
                Button("Im Finder zeigen", systemImage: "folder") { model.reveal(p) }.buttonStyle(.flatRound).help("Im Finder zeigen")
                Menu {
                    Button("Bis zum Abmelden aktivieren", systemImage: "power") { model.activateFolder(p, .session) }
                    Button("Dauerhaft aktivieren", systemImage: "pin") { model.activateFolder(p, .persistent) }
                    Button("Deaktivieren", systemImage: "poweroff") { model.deactivateFolder(p) }.disabled(!on)
                } label: { Label("Weitere Aktionen", systemImage: "ellipsis") }.menuStyle(.button).buttonStyle(.flatRound).menuIndicator(.hidden)
                whole("Ganzer Ordner", on) { $0 ? model.activateFolder(p, .session) : model.deactivateFolder(p) }
            case .set(let id):
                let on = model.activeSets.contains(id)
                Button("Alle Sets", systemImage: "chevron.left") { model.section = .sets }.buttonStyle(.flatRound).help("Alle Sets").padding(.trailing, 6)
                head(model.catalog.set(id)?.name ?? "Set")
                Spacer()
                if let s = model.catalog.set(id), !s.isSmart { Button("Schriften hinzufügen", systemImage: "plus") { model.picking = s }.buttonStyle(.flatMain).help("Suchen, auswählen, zum Set hinzufügen") }
                whole("Ganzes Set", on) { $0 ? model.activateSet(id, .session) : model.deactivateSet(id) }
            case .tag(let id): head(model.catalog.tags.first { $0.id == id }?.name ?? "Tag", "Tag"); Spacer()
            case .active: head("Aktiv"); Spacer()
            case .favorites: head("Favoriten"); Spacer()
            case .installed: head("Installiert", "Aus den Schriftordnern von macOS"); Spacer()
            case .adobe:
                head("Adobe Fonts", "Neu aktivierte erscheinen von selbst")
                Spacer()
                Button("Adobe Fonts öffnen", systemImage: "arrow.up.right") { model.openAdobeFonts(model.selection.count == 1 ? model.selection.first! : "") }.buttonStyle(.flat)
            default: head("Alle Schriften"); Spacer()
            }
        }.frame(minHeight: 50)
    }
}

/// Leerer Bereich: sagt warum und bietet den nächsten Schritt an
struct EmptyLibrary: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.section == .adobe, !model.isConnected(.adobe) {
                ContentUnavailableView {
                    Label("Adobe Fonts verbinden", systemImage: "cloud")
                } description: {
                    Text("Zeigt die Schriften, die du in der Creative Cloud aktiviert hast. Eine Anmeldung ist hier nicht nötig, die App liest nur den Ordner der Creative Cloud.")
                } actions: { Button("Verbinden") { model.connect(.adobe) }.buttonStyle(.flatMain) }
            } else if !model.search.isEmpty || !model.filters.isEmpty {
                ContentUnavailableView {
                    Label("Nichts gefunden", systemImage: "magnifyingglass")
                } actions: { Button("Suche und Filter löschen") { model.search = ""; model.filters = [] }.buttonStyle(.flat) }
            } else if model.roots.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Schriften", systemImage: "folder.badge.plus")
                } description: { Text("Wähle einen Ordner mit Schriften. Die Dateien bleiben, wo sie sind.") }
                actions: { Button("Ordner hinzufügen …") { model.addFolder(.own) }.buttonStyle(.flatMain) }
            } else if case .set(let id) = model.section, let s = model.catalog.set(id), !s.isSmart {
                ContentUnavailableView {
                    Label("Noch keine Schriften", systemImage: "textformat")
                } description: { Text("Such dir die Schriften für dieses Set aus. Sie bleiben, wo sie sind.") }
                actions: { Button("Schriften hinzufügen") { model.picking = s }.buttonStyle(.flatMain) }
            } else if model.section == .favorites {
                ContentUnavailableView("Noch keine Favoriten", systemImage: "heart", description: Text("Klick auf das Herz einer Schrift oder drück ⌘L."))
            } else { ContentUnavailableView("Hier ist noch nichts", systemImage: "tray") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
