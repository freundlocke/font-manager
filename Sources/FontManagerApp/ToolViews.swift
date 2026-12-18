import FontLibrary
import FontManagerCore
import FontSources
import FontStore
import SwiftUI

/// Gemeinsamer Aufbau aller Werkzeugseiten: Überschrift, ein Satz Erklärung, Inhalt, unten die Knöpfe
struct ToolPage<Content: View, Footer: View>: View {
    let title: String, text: String
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 26, design: .serif)).accessibilityAddTraits(.isHeader)
                Text(text).foregroundStyle(.secondary).lineLimit(3)
            }.padding(16)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) { footer }.padding(12)
        }
    }
}

/// Dateiname groß, Ordner klein darunter, mit Weg zum Finder
struct FileLabel: View {
    @Environment(AppModel.self) private var model
    let path: String
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text((path as NSString).lastPathComponent)
                Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.help(path)
            Spacer()
            Button("Im Finder zeigen", systemImage: "folder") { model.reveal(path) }.labelStyle(.iconOnly).help("Im Finder zeigen")
        }
    }
}

struct FoldersView: View {
    @Environment(AppModel.self) private var model
    private func name(_ r: Root) -> String {
        switch r.kind { case .adobe: "Adobe Fonts (Creative Cloud)"; case .installed: "Installiert: " + r.path; default: (r.path as NSString).lastPathComponent }
    }
    private func status(_ r: Root) -> (String, String) {
        if r.paused { return ("pause.circle", "Pausiert, Änderungen werden nicht bemerkt") }
        return r.available ? ("eye", "Wird überwacht: Änderungen erscheinen nach wenigen Sekunden") : ("exclamationmark.triangle", "Gerade nicht erreichbar")
    }
    var body: some View {
        ToolPage(title: "Ordner verwalten", text: "Jeder Ordner hier wird samt Unterordnern überwacht, solange die App läuft. Beim Start holt sie Änderungen nach. Deine Dateien bleiben, wo sie sind.") {
            List(model.roots) { r in
                let s = status(r)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name(r)).font(.title3)
                        if r.kind.isLibrary { Text((r.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                        Label(s.1, systemImage: s.0).foregroundStyle(.secondary)
                    }.help(r.path)
                    Spacer()
                    if r.kind.isLibrary { Button("Schriften zeigen", systemImage: "square.stack") { model.section = .folder(r.path) } }
                    Button(r.paused ? "Fortsetzen" : "Pausieren", systemImage: r.paused ? "play" : "pause") { model.pause(r) }
                    Button("Entfernen …", systemImage: "minus.circle") { model.removeFolder(r) }
                }.padding(.vertical, 6)
            }
        } footer: {
            Button("Ordner hinzufügen …", systemImage: "plus") { model.addFolder(.own) }.buttonStyle(.borderedProminent)
            Button("Google-Fonts-Ordner …") { model.addFolder(.google) }
            if !model.isConnected(.adobe) { Button("Adobe Fonts verbinden", systemImage: "cloud") { model.connect(.adobe) } }
            if !model.isConnected(.installed) { Button("Installierte Schriften zeigen", systemImage: "desktopcomputer") { model.connect(.installed) } }
            Spacer()
            Button("Neu einlesen", systemImage: "arrow.clockwise") { Task { await model.sync() } }.disabled(model.busy)
        }
    }
}

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [DuplicateGroup] = []
    @State private var marked: Set<String> = []
    var body: some View {
        ToolPage(title: "Doppelte Dateien", text: "Dateien mit exakt gleichem Inhalt. Hake an, was weg kann. Mindestens ein Exemplar bleibt immer.") {
            if groups.isEmpty { ContentUnavailableView("Keine doppelten Dateien", systemImage: "checkmark.circle") } else {
                List(groups) { g in
                    SwiftUI.Section("\(g.family.count > 1 ? g.family : (g.paths.first.map { ($0 as NSString).lastPathComponent } ?? "Ohne Namen")) · \(g.size.formatted(.byteCount(style: .file)))") {
                        ForEach(g.paths, id: \.self) { p in
                            HStack {
                                Toggle("\((p as NSString).lastPathComponent) entfernen", isOn: Binding(get: { marked.contains(p) }, set: { if $0 { marked.insert(p) } else { marked.remove(p) } }))
                                    .labelsHidden().disabled(!marked.contains(p) && g.paths.filter { !marked.contains($0) }.count == 1)
                                FileLabel(path: p)
                            }
                        }
                    }
                }
            }
        } footer: {
            Text("\(groups.count) Gruppen")
            Spacer()
            Button("\(marked.count) in den Papierkorb …", systemImage: "trash") { model.askRemoval(marked.sorted()) }.disabled(marked.isEmpty)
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
        ToolPage(title: "Verschiedene Fassungen", text: "Derselbe Schnitt in mehreren Versionen oder Formaten. „Bevorzugen“ legt fest, welche Datei künftig aktiviert wird.") {
            if groups.isEmpty { ContentUnavailableView("Keine verschiedenen Fassungen", systemImage: "checkmark.circle") } else {
                List(groups) { g in
                    SwiftUI.Section(g.postScriptName.count > 1 ? g.postScriptName : "Ohne Namen (Webfonts)") {
                        ForEach(g.variants, id: \.path) { v in
                            HStack {
                                Text("\(v.version) · \(v.format.rawValue) · \(v.glyphs) Glyphen").frame(width: 260, alignment: .leading)
                                FileLabel(path: v.path)
                                Button("Bevorzugen") { model.prefer(v.path) }
                            }
                        }
                    }
                }
            }
        } footer: { Text("\(groups.count) Schnitte") }
        .task(id: model.catalog.faces.count) { groups = await model.manager?.related() ?? [] }
    }
}

struct ProblemsView: View {
    @Environment(AppModel.self) private var model
    @State private var files: [FileRow] = []
    var body: some View {
        ToolPage(title: "Nicht lesbar", text: "Diese Dateien kann macOS nicht als Schrift öffnen, oder sie liegen nur in der Cloud.") {
            if files.isEmpty { ContentUnavailableView("Alle Dateien sind lesbar", systemImage: "checkmark.circle") } else {
                List(files, id: \.id) { f in
                    VStack(alignment: .leading) { FileLabel(path: f.path); Text(f.error ?? "Datei liegt nur in der Cloud") }.padding(.vertical, 4)
                }
            }
        } footer: { Text("\(files.count) Dateien") }
        .task(id: model.catalog.faces.count) { files = (try? await model.manager?.problems()) ?? [] }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var actions: [FontStore.Action] = []
    var body: some View {
        ToolPage(title: "Verlauf", text: "Was du und Claude geändert habt. Rückgängig geht Schritt für Schritt, der neueste zuerst.") {
            if actions.isEmpty { ContentUnavailableView("Noch keine Änderungen", systemImage: "list.bullet.rectangle") } else {
                List(actions) { a in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).strikethrough(a.undone)
                            Text(Date(timeIntervalSince1970: a.date).formatted(date: .abbreviated, time: .shortened) + " · " + a.actor).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if a.undone { Text("zurückgenommen").foregroundStyle(.secondary) }
                    }.padding(.vertical, 2).accessibilityElement(children: .combine)
                }
            }
        } footer: {
            Button("Letzte Änderung zurücknehmen", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!actions.contains { !$0.undone })
        }.task(id: model.message) { actions = (try? model.manager?.store.actions()) ?? [] }
    }
}

/// Ganzer Google-Katalog, auch Familien ohne Datei (F10). Schlicht, die Gestaltung folgt in Phase 4.
struct GoogleView: View {
    @Environment(AppModel.self) private var model
    @State private var families: [GoogleFonts.Family] = []
    @State private var states: [String: String] = [:]
    @State private var fetched: Date?
    var body: some View {
        ToolPage(title: "Google-Katalog", text: "Alle Familien von Google Fonts. Geladene Schriften liegen im Ordner der App und werden gleich temporär aktiviert.") {
            if fetched == nil {
                ContentUnavailableView("Noch kein Katalog geladen", systemImage: "globe", description: Text("Dafür braucht es einmalig den API-Schlüssel von Google im Schlüsselbund. Die Schritte stehen im Phasenplan unter 2.2."))
            } else if families.isEmpty { ContentUnavailableView.search(text: model.search) } else { List(families.prefix(500), id: \.family) { f in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.family).font(.title3)
                        Text("\(f.category ?? "") · \((f.axes ?? []).isEmpty ? "statisch" : "variabel") · \(f.version)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(states[f.family] ?? "").foregroundStyle(.secondary)
                    Button("Laden und aktivieren") { model.loadGoogle(f.family) }
                    if !(f.axes ?? []).isEmpty { Button("Statisch laden") { model.loadGoogle(f.family, preferStatic: true) } }
                }.padding(.vertical, 3)
            } }
        } footer: {
                Text(fetched.map { "\(families.count) Familien, Katalog vom \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
                Spacer()
                Button("Katalog neu laden", systemImage: "arrow.clockwise") { model.refreshGoogleCatalog() }.disabled(model.busy)
        }
        .task(id: "\(model.search)|\(model.message)") {
            guard let m = model.manager, let c = m.googleCatalog() else { return }
            fetched = c.fetched
            families = c.search(model.search)
            var s: [String: String] = [:]
            for f in families.prefix(500) {
                s[f.family] = switch (try? await m.googleState(f)) ?? .notLoaded {
                case .notLoaded: ""
                case .present(let v): v.map { "vorhanden, \($0)" } ?? "vorhanden"
                case .updateAvailable(let a, let b): "Update \(a) → \(b)"
                }
            }
            states = s
        }
    }
}
