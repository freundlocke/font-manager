import FontLibrary
import FontManagerCore
import FontStore
import SwiftUI

/// Gemeinsamer Aufbau aller Werkzeugseiten: Überschrift, ein Satz Erklärung, Inhalt, unten die Knöpfe
struct ToolPage<Content: View, Footer: View>: View {
    let title: String, text: String
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: title, text: text).padding(.horizontal, UI.margin).padding(.top, 8).padding(.bottom, 20)
            Hairline()
            content.frame(maxWidth: .infinity, maxHeight: .infinity).scrollContentBackground(.hidden).listStyle(.inset).padding(.horizontal, 6)
            Hairline()
            HStack(spacing: 8) { footer }.font(.system(size: 13)).padding(.horizontal, UI.margin).frame(height: 56)
        }.buttonStyle(.flat)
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
            Button("Im Finder zeigen", systemImage: "folder") { model.reveal(path) }.buttonStyle(FlatButton(shape: .round, quiet: true, size: 28)).help("Im Finder zeigen")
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
                        Text(name(r)).font(.system(size: 15, weight: .medium))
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
            Button("Ordner hinzufügen …", systemImage: "plus") { model.addFolder(.own) }.buttonStyle(.flatMain)
            Button("Google-Fonts-Ordner …") { model.addFolder(.google) }
            if !model.isConnected(.adobe) { Button("Adobe Fonts verbinden", systemImage: "cloud") { model.connect(.adobe) } }
            if !model.isConnected(.installed) { Button("Installierte Schriften zeigen", systemImage: "desktopcomputer") { model.connect(.installed) } }
            Spacer()
            Button("Neu einlesen", systemImage: "arrow.clockwise") { Task { await model.sync() } }.disabled(model.busy)
        }
    }
}

/// Gruppen mit Überschrift und feinen Linien, im Raster der übrigen Seiten. Als `List` meldete AppKit beim Füllen verschachtelte Zugriffe auf die Tabelle.
struct Grouped<G: Identifiable, Head: View, Rows: View>: View {
    let groups: [G]
    @ViewBuilder let head: (G) -> Head
    @ViewBuilder let rows: (G) -> Rows
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { head(g) }.frame(height: 44).accessibilityElement(children: .contain)
                        rows(g)
                    }.padding(.bottom, 20)
                }
            }.padding(.horizontal, UI.margin - 6).padding(.vertical, 12)
        }
    }
}

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [DuplicateGroup] = []
    /// Eigene Wahl je Gruppe, sonst gilt der Vorschlag
    @State private var chosen: [String: Set<String>] = [:]

    private func staying(_ g: DuplicateGroup) -> Set<String> { chosen[g.id] ?? [g.keep] }
    private func leaving(_ g: DuplicateGroup) -> [String] { let s = staying(g); return g.paths.filter { !s.contains($0) } }

    var body: some View {
        let out = groups.flatMap(leaving), bytes = groups.reduce(Int64(0)) { $0 + $1.size * Int64(leaving($1).count) }
        ToolPage(title: "Doppelte Dateien", text: "Dateien mit exakt gleichem Inhalt. Je Gruppe ist schon ein Exemplar zum Behalten gewählt: das aktive, sonst das im kürzesten Ordnerweg. Mit dem Haken änderst du die Wahl.") {
            if groups.isEmpty { ContentUnavailableView("Keine doppelten Dateien", systemImage: "checkmark.circle") } else {
                Grouped(groups: groups) { g in
                    let rest = leaving(g)
                    Text(g.family.count > 1 ? g.family : (g.paths.first.map { ($0 as NSString).lastPathComponent } ?? "Ohne Namen")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(g.size.formatted(.byteCount(style: .file))).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button("Aufräumen …") { model.askRemoval(rest) }.buttonStyle(FlatButton(size: 28)).disabled(rest.isEmpty).help("Nur diese Gruppe aufräumen")
                } rows: { g in
                    let stay = staying(g)
                    ForEach(g.paths, id: \.self) { p in
                        Hairline()
                        HStack(spacing: 12) {
                            Toggle("\((p as NSString).lastPathComponent) behalten", isOn: Binding(get: { stay.contains(p) }, set: { chosen[g.id] = $0 ? stay.union([p]) : stay.subtracting([p]) }))
                                .labelsHidden().disabled(stay == [p]).help(stay == [p] ? "Mindestens ein Exemplar bleibt" : "Behalten")
                            FileLabel(path: p).opacity(stay.contains(p) ? 1 : 0.55)
                            Text(stay.contains(p) ? "Bleibt" : "Papierkorb").font(.system(size: 12, weight: .medium)).foregroundStyle(stay.contains(p) ? .primary : .secondary).frame(width: 76, alignment: .leading)
                        }.padding(.vertical, 8)
                    }
                }
            }
        } footer: {
            Text("\(UI.count(groups.count, "Gruppe", "Gruppen")), \(UI.count(out.count, "überzählige Datei", "überzählige Dateien")), \(bytes.formatted(.byteCount(style: .file)))").monospacedDigit()
            Spacer()
            if !chosen.isEmpty { Button("Vorschlag wiederherstellen") { chosen = [:] } }
            Button("Alle aufräumen …", systemImage: "trash") { model.askRemoval(out) }.buttonStyle(.flatMain).disabled(out.isEmpty)
                .help("Legt nach deiner Bestätigung alle überzähligen Dateien in den Papierkorb")
        }
        .task(id: model.catalog.faces.count) {
            groups = (try? await model.manager?.duplicates()) ?? []
            // Eine Wahl, die nicht mehr zu den Dateien passt, fällt weg
            let now = Dictionary(groups.map { ($0.id, Set($0.paths)) }, uniquingKeysWith: { a, _ in a })
            chosen = chosen.filter { id, set in now[id].map { !set.isDisjoint(with: $0) } ?? false }
        }
    }
}

struct RelatedView: View {
    @Environment(AppModel.self) private var model
    @State private var groups: [RelatedGroup] = []
    var body: some View {
        ToolPage(title: "Verschiedene Fassungen", text: "Derselbe Schnitt in mehreren Versionen oder Formaten. „Bevorzugen“ legt fest, welche Datei künftig aktiviert wird.") {
            if groups.isEmpty { ContentUnavailableView("Keine verschiedenen Fassungen", systemImage: "checkmark.circle") } else {
                Grouped(groups: groups) { g in
                    Text(g.postScriptName.count > 1 ? g.postScriptName : "Ohne Namen (Webfonts)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                } rows: { g in
                    ForEach(g.variants, id: \.path) { v in
                        Hairline()
                        HStack(spacing: 12) {
                            Text("\(v.version) · \(v.format.rawValue.uppercased()) · \(v.glyphs) Glyphen").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).frame(width: 240, alignment: .leading)
                            FileLabel(path: v.path)
                            Button("Bevorzugen") { model.prefer(v.path) }.buttonStyle(FlatButton(size: 28))
                        }.padding(.vertical, 8)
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
            Text(UI.count(actions.count, "Änderung", "Änderungen"))
        }.task(id: model.message) { actions = (try? model.manager?.store.actions()) ?? [] }
    }
}
