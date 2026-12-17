import FontStore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("karten") private var cards = true
    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 220)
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
                    default:
                        if cards { CardStack() } else {
                        // Feste Aufteilung: Ein HSplitView, dessen Mindestbreite vom Inhalt abhängt, gerät in eine Layout-Schleife und stürzt ab
                        GeometryReader { g in
                            HStack(spacing: 0) {
                                FamilyList().frame(width: max(380, g.size.width * 0.45))
                                Divider()
                                DetailView().frame(width: max(0, g.size.width - max(380, g.size.width * 0.45) - 1), height: g.size.height).clipped()
                            }
                        }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.message).lineLimit(2).textSelection(.enabled)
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
        .preferredColorScheme(cards ? .dark : nil)
        .searchable(text: $model.search, prompt: "Name oder Filter, z. B. tag:elegant NICHT tag:trial")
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

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            SwiftUI.Section("Bibliothek") {
                Text("Alle").tag(Section.all)
                Text("Aktiv").tag(Section.active)
                Text("Adobe Fonts").tag(Section.adobe)
                Text("Google-Katalog").tag(Section.google)
                Text("Ordner").tag(Section.folders)
            }
            SwiftUI.Section("Sets") {
                ForEach(tree(nil), id: \.0.id) { s, depth in
                    SetRow(set: s, depth: depth) { name = s.name; renaming = s }.tag(Section.set(s.id))
                }
                Button("Neues Set …") { creating = true }
            }
            SwiftUI.Section("Tags") {
                ForEach(model.catalog.tags) { t in
                    Text(t.name).tag(Section.tag(t.id)).contextMenu {
                        Button("Umbenennen oder zusammenführen …") { name = t.name; renamingTag = t }
                        Button("Tag löschen") { model.edit { try $0.deleteTag(t.name) } }
                    }
                }
            }
            SwiftUI.Section("Aufräumen") {
                Text("Bitgleiche Dateien").tag(Section.duplicates)
                Text("Verwandte Fassungen").tag(Section.related)
                Text("Nicht lesbar").tag(Section.problems)
                Text("Verlauf").tag(Section.history)
            }
        }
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

struct SetRow: View {
    @Environment(AppModel.self) private var model
    let set: FontSet
    let depth: Int
    let rename: () -> Void
    var body: some View {
        let id = set.id
        HStack {
            Text(set.name + (set.isSmart ? " (Smart)" : "")).padding(.leading, CGFloat(depth) * 12)
            Spacer()
            if model.activeSets.contains(id) { Text("an").foregroundStyle(.secondary) }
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

struct FamilyList: View {
    @Environment(AppModel.self) private var model
    @State private var tag = ""

    var body: some View {
        @Bindable var model = model
        let keys = model.selectedKeys
        VStack(spacing: 0) {
            if !model.searchError.isEmpty { Text(model.searchError).foregroundStyle(.red).padding(4) }
            Table(model.rows, selection: $model.selection) {
                TableColumn("Familie", value: \.name)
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
            if model.section == .adobe {
                HStack {
                    Text("Neue Schriften aktivierst du bei Adobe, sie erscheinen danach von selbst hier.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Adobe Fonts öffnen") { model.openAdobeFonts(model.selection.count == 1 ? model.selection.first! : "") }
                }.padding([.horizontal, .bottom], 6)
            }
        }
    }
}
