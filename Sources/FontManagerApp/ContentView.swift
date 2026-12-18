import FontManagerCore
import FontStore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("karten") private var cards = true
    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 300, ideal: 320, max: 520)
        } detail: {
            VStack(spacing: 0) {
                Group {
                    switch model.section {
                    case .duplicates: DuplicatesView()
                    case .related: RelatedView()
                    case .problems: ProblemsView()
                    case .folders: FoldersView()
                    case .history: HistoryView()
                    case .google: GoogleView()
                    default: LibraryView(cards: cards)
                    }
                }.frame(minWidth: 640, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.message).lineLimit(2).textSelection(.enabled).accessibilityLabel("Meldung: \(model.message)")
                    Spacer()
                }.padding(6).background(.bar)
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Ansicht", selection: $cards) {
                    Label("Karten", systemImage: "rectangle.stack").tag(true)
                    Label("Liste", systemImage: "list.bullet").tag(false)
                }.pickerStyle(.segmented).help("Karten: zum Arbeiten. Liste: mehrere Familien auf einmal wählen")
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: model.message) { _, m in if !m.isEmpty, !m.hasPrefix("Lese ") { AccessibilityNotification.Announcement(m).post() } }
        .searchable(text: $model.search, prompt: "Schrift suchen")
        .alert(model.question?.title ?? "", isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.question = nil } }), presenting: model.question) { q in
            ForEach(Array(q.choices.enumerated()), id: \.offset) { _, c in Button(c.label, role: c.destructive ? .destructive : nil) { c.run() } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text($0.text) }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var creating = false
    @State private var renaming: FontSet?
    @State private var renamingTag: Tag?

    private func tree(_ p: Int64?, _ depth: Int = 0) -> [(FontSet, Int)] {
        model.catalog.sets.filter { $0.parentId == p }.sorted { $0.position < $1.position }.flatMap { [($0, depth)] + tree($0.id, depth + 1) }
    }

    private var visibleFolders: [(FolderNode, Int)] {
        func list(_ n: FolderNode, _ depth: Int) -> [(FolderNode, Int)] {
            [(n, depth)] + (model.expandedFolders.contains(n.path) ? n.children.flatMap { list($0, depth + 1) } : [])
        }
        return model.folderTree.flatMap { list($0, 0) }
    }

    private func expand(_ on: Bool) -> KeyPress.Result {
        guard case .folder(let p) = model.section else { return .ignored }
        if on { model.expandedFolders.insert(p) } else { model.expandedFolders.remove(p) }
        return .handled
    }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            SwiftUI.Section("Bibliothek") {
                Label("Alle Schriften", systemImage: "square.stack").tag(Section.all)
                Label("Aktiv", systemImage: "power").tag(Section.active)
                Label("Favoriten", systemImage: "heart").badge(model.catalog.favorites.count).tag(Section.favorites)
                Label("Adobe Fonts", systemImage: "cloud").tag(Section.adobe)
                if model.isConnected(.installed) { Label("Installiert", systemImage: "desktopcomputer").tag(Section.installed) }
                Label("Google-Katalog", systemImage: "globe").tag(Section.google)
            }
            SwiftUI.Section("Ordner") {
                ForEach(visibleFolders, id: \.0.path) { n, depth in FolderRow(node: n, depth: depth).tag(Section.folder(n.path)) }
                Button("Ordner hinzufügen …", systemImage: "plus") { model.addFolder(.own) }.buttonStyle(.plain)
                Label("Ordner verwalten", systemImage: "folder.badge.gearshape").tag(Section.folders)
            }
            SwiftUI.Section("Sets") {
                ForEach(tree(nil), id: \.0.id) { s, depth in
                    SetRow(set: s, depth: depth) { name = s.name; renaming = s }.tag(Section.set(s.id))
                }
                Button("Neues Set …", systemImage: "plus") { creating = true }.buttonStyle(.plain)
            }
            if !model.catalog.tags.isEmpty {
                SwiftUI.Section("Tags") {
                    ForEach(model.catalog.tags) { t in
                        Label(t.name, systemImage: "tag").tag(Section.tag(t.id)).contextMenu {
                            Button("Umbenennen oder zusammenführen …") { name = t.name; renamingTag = t }
                            Button("Tag löschen") { model.edit { try $0.deleteTag(t.name) } }
                        }
                    }
                }
            }
            SwiftUI.Section("Aufräumen") {
                Label("Doppelte Dateien", systemImage: "doc.on.doc").tag(Section.duplicates)
                Label("Verschiedene Fassungen", systemImage: "clock.arrow.circlepath").tag(Section.related)
                Label("Nicht lesbar", systemImage: "exclamationmark.triangle").tag(Section.problems)
                Label("Verlauf", systemImage: "list.bullet.rectangle").tag(Section.history)
            }
        }
        // Wie im Finder: Pfeil rechts klappt auf, Pfeil links zu
        .onKeyPress(.rightArrow) { expand(true) }
        .onKeyPress(.leftArrow) { expand(false) }
        .sheet(isPresented: $creating) { NewSetSheet() }
        .alert("Set umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { s in
            TextField("Name", text: $name)
            Button("Umbenennen") { let n = name; model.edit { try $0.renameSet(s.id, to: n) } }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert("Tag umbenennen", isPresented: Binding(get: { renamingTag != nil }, set: { if !$0 { renamingTag = nil } }), presenting: renamingTag) { t in
            TextField("Name", text: $name)
            Button("Umbenennen") { let n = name; model.edit { try $0.renameTag(t.name, to: n) } }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in Text("Gibt es den Namen schon, werden beide Tags zusammengeführt.") }
    }
}

/// Ordner in der Seitenleiste: aufklappen, auswählen, ganz ein- und ausschalten
struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let node: FolderNode
    let depth: Int
    var body: some View {
        let open = model.expandedFolders.contains(node.path), p = node.path
        HStack(spacing: 4) {
            Button {
                if open { model.expandedFolders.remove(p) } else { model.expandedFolders.insert(p) }
            } label: {
                Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).frame(width: 16, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(node.children.isEmpty ? 0 : 1).disabled(node.children.isEmpty)
            .accessibilityLabel(open ? "\(node.name) zuklappen" : "\(node.name) aufklappen").accessibilityHidden(node.children.isEmpty)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text("\(node.families)").font(.callout).monospacedDigit().foregroundStyle(.secondary).accessibilityLabel("\(node.families) Familien")
            Switch(label: "Ordner \(node.name)", on: model.isFolderOn(p), partial: false, ink: .white, small: true) { on in
                on ? model.activateFolder(p, .session) : model.deactivateFolder(p)
            }.help("Alle Schriften in diesem Ordner ein- oder ausschalten")
        }
        .padding(.leading, CGFloat(depth) * 12)
        .help(p)
        .contextMenu {
            Button("Temporär einschalten, bis zum Abmelden") { model.activateFolder(p, .session) }
            Button("Dauerhaft einschalten") { model.activateFolder(p, .persistent) }
            Button("Ausschalten") { model.deactivateFolder(p) }.disabled(!model.isFolderOn(p))
            Divider()
            Button("Im Finder zeigen") { model.reveal(p) }
        }
    }
}

struct SetRow: View {
    @Environment(AppModel.self) private var model
    let set: FontSet
    let depth: Int
    let rename: () -> Void
    var body: some View {
        let id = set.id
        HStack {
            Label(set.name, systemImage: set.isSmart ? "gearshape" : "rectangle.stack").lineLimit(1).padding(.leading, CGFloat(depth) * 12)
                .help(set.isSmart ? "Smart Set, füllt sich selbst" : set.name)
            Spacer()
            Switch(label: "Set \(set.name)", on: model.activeSets.contains(id), partial: false, ink: .white, small: true) { on in
                on ? model.activateSet(id, .session) : model.deactivateSet(id)
            }
        }
        .contextMenu {
            Button("Temporär aktivieren") { model.activateSet(id, .session) }
            Button("Dauerhaft aktivieren") { model.activateSet(id, .persistent) }
            Button("Deaktivieren") { model.deactivateSet(id) }
            Divider()
            Button("Umbenennen …", action: rename)
            Menu("Verschieben nach") {
                Button("Oberste Ebene") { model.edit { try $0.moveSet(id, to: nil) } }
                ForEach(model.catalog.sets.filter { $0.id != id && !$0.isSmart }) { t in
                    Button(t.name) { model.edit { try $0.moveSet(id, to: t.id) } }
                }
            }
            Button("Set löschen (Schriften bleiben)") { model.edit { try $0.deleteSet(id) } }
        }
    }
}

struct NewSetSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rule = ""
    @State private var parent: Int64?
    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Regel für Smart Set (leer = normales Set)", text: $rule)
            Picker("In", selection: $parent) {
                Text("Oberste Ebene").tag(Int64?.none)
                ForEach(model.catalog.sets.filter { !$0.isSmart }) { Text($0.name).tag(Int64?.some($0.id)) }
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("Anlegen") { model.createSet(name, parent: parent, rule: rule); dismiss() }
                    .disabled(name.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 620)
    }
}

/// Schriftbereich: Überschrift mit den passenden Schaltern, darunter Karten oder Liste
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let cards: Bool

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            LibraryHeader().padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            HStack(spacing: 8) {
                ForEach(QuickFilter.allCases) { f in
                    Toggle(f.rawValue, isOn: Binding(get: { model.quick.contains(f) }, set: { if $0 { model.quick.insert(f) } else { model.quick.remove(f) } }))
                        .toggleStyle(.button).accessibilityHint("Filter")
                }
                SearchHelp()
            }.padding(.horizontal, 16).padding(.bottom, 10)
            if !model.searchError.isEmpty { Label(model.searchError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal, 16).padding(.bottom, 8) }
            if model.rows.isEmpty { EmptyLibrary() }
            else if cards { CardStack() }
            else {
                // Feste Aufteilung: Ein HSplitView, dessen Mindestbreite vom Inhalt abhängt, gerät in eine Layout-Schleife und stürzt ab
                GeometryReader { g in
                    HStack(spacing: 0) {
                        FamilyList().frame(width: max(380, g.size.width * 0.45))
                        Divider()
                        DetailView().frame(width: max(0, g.size.width - max(380, g.size.width * 0.45) - 1), height: g.size.height).clipped()
                    }
                }
            }
        }.background(Color(white: 0.09))
    }
}

struct SearchHelp: View {
    @State private var shown = false
    private let examples = [("tag:elegant NICHT tag:trial", "Tags verknüpfen mit UND, ODER, NICHT"), ("gewicht:300-500", "Strichstärke von bis"),
                            ("format:otf", "Dateiformat"), ("achse:wght", "Variable Schriften mit dieser Achse"), ("ist:favorit", "Schnitte mit Herz"),
                            ("ordner:Kunde", "Ordnername im Pfad"), ("quelle:adobe", "own, google, installed oder adobe")]
    var body: some View {
        Button("Suchhilfe", systemImage: "questionmark.circle") { shown.toggle() }.popover(isPresented: $shown) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                Text("Das versteht die Suche, außer Namen:").font(.headline).gridCellColumns(2)
                ForEach(examples, id: \.0) { e in GridRow { Text(e.0).monospaced().textSelection(.enabled); Text(e.1) } }
            }.padding(20)
        }
    }
}

struct LibraryHeader: View {
    @Environment(AppModel.self) private var model

    private func head(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 26, design: .serif)).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { Text(text).foregroundStyle(.secondary).lineLimit(2) }
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            switch model.section {
            case .folder(let p):
                let on = model.isFolderOn(p)
                head((p as NSString).lastPathComponent, on ? "Eingeschaltet. Neue Schriften in diesem Ordner gehen von selbst an." : "Wird überwacht. Neue Dateien erscheinen von selbst, bleiben aber aus.")
                Spacer()
                Button("Im Finder zeigen", systemImage: "folder") { model.reveal(p) }
                Menu("Ganzer Ordner") {
                    Button("Temporär einschalten, bis zum Abmelden") { model.activateFolder(p, .session) }
                    Button("Dauerhaft einschalten") { model.activateFolder(p, .persistent) }
                    Button("Ausschalten") { model.deactivateFolder(p) }.disabled(!on)
                }.fixedSize()
                Switch(label: "Ganzer Ordner", on: on, partial: false, ink: .white) { $0 ? model.activateFolder(p, .session) : model.deactivateFolder(p) }
            case .set(let id):
                let on = model.activeSets.contains(id)
                head(model.catalog.set(id)?.name ?? "Set", on ? "Set ist eingeschaltet." : "Set ist aus.")
                Spacer()
                Switch(label: "Ganzes Set", on: on, partial: false, ink: .white) { $0 ? model.activateSet(id, .session) : model.deactivateSet(id) }
            case .tag(let id): head(model.catalog.tags.first { $0.id == id }?.name ?? "Tag", "Schriften mit diesem Tag"); Spacer()
            case .active: head("Aktiv", "Eigene und Google-Schriften, die gerade an sind"); Spacer()
            case .favorites: head("Favoriten", "Familien, in denen mindestens ein Schnitt ein Herz hat"); Spacer()
            case .installed: head("Installiert", "Schriften aus den Schriftordnern von macOS"); Spacer()
            case .adobe:
                head("Adobe Fonts", "Neue Schriften aktivierst du bei Adobe. Sie erscheinen danach von selbst hier.")
                Spacer()
                Button("Adobe Fonts öffnen", systemImage: "arrow.up.right.square") { model.openAdobeFonts(model.selection.count == 1 ? model.selection.first! : "") }
            default: head("Alle Schriften", ""); Spacer()
            }
        }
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
                } actions: { Button("Verbinden") { model.connect(.adobe) }.buttonStyle(.borderedProminent) }
            } else if !model.search.isEmpty || !model.quick.isEmpty {
                ContentUnavailableView {
                    Label("Nichts gefunden", systemImage: "magnifyingglass")
                } actions: { Button("Suche und Filter löschen") { model.search = ""; model.quick = [] } }
            } else if model.roots.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Schriften", systemImage: "folder.badge.plus")
                } description: { Text("Wähle einen Ordner mit Schriften. Die Dateien bleiben, wo sie sind.") }
                actions: { Button("Ordner hinzufügen …") { model.addFolder(.own) }.buttonStyle(.borderedProminent) }
            } else if model.section == .favorites {
                ContentUnavailableView("Noch keine Favoriten", systemImage: "heart", description: Text("Klick auf das Herz einer Schrift oder drück ⌘L."))
            } else { ContentUnavailableView("Hier ist noch nichts", systemImage: "tray") }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FamilyList: View {
    @Environment(AppModel.self) private var model
    @State private var tag = ""

    var body: some View {
        @Bindable var model = model
        let keys = model.selectedKeys
        VStack(spacing: 0) {
            Table(model.rows, selection: $model.selection) {
                TableColumn("") { r in HeartButton(names: model.faceNames([r.name]), what: r.name, size: 13) }.width(24)
                TableColumn("Familie", value: \.name).width(min: 140, ideal: 220)
                TableColumn("Schnitte") { Text("\($0.styles)") }.width(60)
                TableColumn("Aktiv") { Text($0.active == 0 ? "" : "\($0.active)") }.width(50)
                TableColumn("Quelle", value: \.source).width(min: 60, ideal: 90)
                TableColumn("Tags", value: \.tags)
            }
            HStack {
                Text("\(model.rows.count) Familien, \(keys.count) gewählt")
                Spacer()
                Menu("Aktivieren") {
                    Button("Temporär, bis zum Abmelden") { model.activate(keys, .session) }
                    Button("Dauerhaft") { model.activate(keys, .persistent) }
                }.fixedSize()
                Button("Deaktivieren") { model.deactivate(keys) }
                Menu("Set") {
                    ForEach(model.catalog.sets.filter { !$0.isSmart }) { s in Button("Zu „\(s.name)“") { model.edit { try $0.add(keys, toSet: s.id) } } }
                    if case .set(let id) = model.section, model.catalog.set(id)?.isSmart == false {
                        Divider()
                        Button("Aus diesem Set nehmen") { model.edit { try $0.remove(keys, fromSet: id) } }
                    }
                }.fixedSize()
            }.padding(6).disabled(keys.isEmpty)
            HStack {
                TextField("Tag", text: $tag)
                Button("Taggen") { let t = tag; model.edit { try $0.tag(keys, with: [t]) } }
                Button("Tag entfernen") { let t = tag; model.edit { try $0.untag(keys, t) } }
            }.padding([.horizontal, .bottom], 6).disabled(keys.isEmpty)
        }
    }
}
