import FontLibrary
import FontManagerCore
import FontStore
import SwiftUI

struct FoldersView: View {
    @Environment(AppModel.self) private var model
    private func label(_ r: Root) -> String {
        let k = switch r.kind { case .own: "Eigener Ordner"; case .google: "Google Fonts"; case .installed: "Installiert"; case .adobe: "Creative Cloud" }
        return k + (r.paused ? ", pausiert" : r.available ? "" : ", nicht verfügbar")
    }
    var body: some View {
        VStack(alignment: .leading) {
            List(model.roots) { r in
                HStack {
                    VStack(alignment: .leading) { Text(r.path); Text(label(r)).foregroundStyle(.secondary) }
                    Spacer()
                    Button(r.paused ? "Fortsetzen" : "Pausieren") { model.pause(r) }
                    Button("Entfernen …") { model.removeFolder(r) }
                }
            }
            HStack {
                Button("Ordner hinzufügen …") { model.addFolder(.own) }
                Button("Google-Fonts-Ordner …") { model.addFolder(.google) }
                Button("Installierte und Creative Cloud") { model.addSystemFolders() }
                Button("Neu einlesen") { Task { await model.sync() } }.disabled(model.busy)
            }.padding(8)
        }
    }
}

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [DuplicateGroup] = []
    @State private var marked: Set<String> = []
    var body: some View {
        VStack(alignment: .leading) {
            List(groups) { g in
                SwiftUI.Section("\(g.family) · \(g.size.formatted(.byteCount(style: .file)))") {
                    ForEach(g.paths, id: \.self) { p in
                        Toggle(p, isOn: Binding(get: { marked.contains(p) }, set: { if $0 { marked.insert(p) } else { marked.remove(p) } }))
                            .disabled(!marked.contains(p) && g.paths.filter { !marked.contains($0) }.count == 1)
                    }
                }
            }
            HStack {
                Text("\(groups.count) Gruppen. Mindestens ein Exemplar bleibt immer.")
                Spacer()
                Button("\(marked.count) in den Papierkorb …") { model.askRemoval(marked.sorted()) }.disabled(marked.isEmpty)
            }.padding(8)
        }
        .task(id: model.catalog.faces.count) {
            groups = (try? await model.manager?.duplicates()) ?? []
            marked.formIntersection(groups.flatMap(\.paths))
        }
    }
}

struct RelatedView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [RelatedGroup] = []
    var body: some View {
        List(groups) { g in
            SwiftUI.Section(g.postScriptName) {
                ForEach(g.variants, id: \.path) { v in
                    Text("\(v.version) · \(v.format.rawValue) · \(v.glyphs) Glyphen · \(v.path)")
                        .contextMenu { Button("Künftig bevorzugen") { model.prefer(v.path) } }
                }
            }
        }.task(id: model.catalog.faces.count) { groups = await model.manager?.related() ?? [] }
    }
}

struct ProblemsView: View {
    @Environment(AppModel.self) private var model
    @State private var files: [FileRow] = []
    var body: some View {
        List(files, id: \.id) { f in VStack(alignment: .leading) { Text(f.path); Text(f.error ?? "Datei liegt nur in der Cloud").foregroundStyle(.secondary) } }
            .task(id: model.catalog.faces.count) { files = (try? await model.manager?.problems()) ?? [] }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var actions: [FontStore.Action] = []
    var body: some View {
        VStack(alignment: .leading) {
            List(actions) { a in
                HStack {
                    Text(Date(timeIntervalSince1970: a.date).formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    Text(a.title).strikethrough(a.undone)
                    Spacer()
                    Text(a.actor).foregroundStyle(.secondary)
                }
            }
            Button("Letzte Änderung zurücknehmen") { model.undo() }.padding(8)
        }.task(id: model.message) { actions = (try? model.manager?.store.actions()) ?? [] }
    }
}
