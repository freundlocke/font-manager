import AppKit
import FontManagerCore
import FontStore
import SwiftUI

/// Seitenleiste wie im Finder: bündig am Fensterrand, durchscheinend, die Ecken gibt das Fenster vor. Beim Stöbern liegt sie über den Kacheln.
struct SidebarPanel: View {
    @Environment(AppModel.self) private var model
    @Binding var width: Double
    /// Liegt Inhalt des Fensters darunter?
    let over: Bool
    @State private var start: Double?
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); SidebarToggle() }.padding(.trailing, 10).frame(height: TopBar.height)
                // Die Rollfläche darunter reicht unter die Titelleiste und finge sonst die Klicks ab
                .contentShape(Rectangle()).zIndex(1)
            Sidebar()
        }
        .frame(width: width).frame(maxHeight: .infinity)
        .background(Frost(material: .sidebar, over: over))
        .overlay(alignment: .trailing) { Rectangle().fill(UI.line).frame(width: 1) }
        .overlay(alignment: .trailing) {
            Color.clear.frame(width: 8).contentShape(Rectangle()).pointerStyle(.columnResize).offset(x: 4)
                .gesture(DragGesture(coordinateSpace: .global).onChanged { d in
                    let s = start ?? width
                    start = s; width = min(max(s + d.translation.width, 220), 420)
                }.onEnded { _ in start = nil })
                .accessibilityHidden(true)
        }
    }
}

/// Milchige Fläche von macOS. `over` zeigt den Fensterinhalt dahinter unscharf, sonst scheint der Schreibtisch durch wie im Finder.
struct Frost: NSViewRepresentable {
    let material: NSVisualEffectView.Material, over: Bool
    func makeNSView(context: Context) -> NSVisualEffectView { Pane() }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = over ? .withinWindow : .behindWindow
        v.state = .followsWindowActiveState
    }
    /// Ohne das verschiebt ein Klick auf die Knöpfe oben das Fenster, statt sie auszulösen
    private final class Pane: NSVisualEffectView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
}

struct SidebarToggle: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Seitenleiste", systemImage: "sidebar.left") { withAnimation(.snappy(duration: 0.25)) { model.sidebar.toggle() } }
            .buttonStyle(FlatButton(shape: .round, quiet: true)).help(model.sidebar ? "Seitenleiste ausblenden (⌃⌘S)" : "Seitenleiste einblenden (⌃⌘S)")
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var creating = false
    @State private var renaming: FontSet?
    @State private var renamingTag: Tag?
    @AppStorage("seitenleiste.zu") private var closed = ""
    @FocusState private var focused: Bool

    private func tree(_ p: Int64?, _ depth: Int = 0) -> [(FontSet, Int)] {
        model.catalog.sets.filter { $0.parentId == p }.sorted { $0.position < $1.position }.flatMap { [($0, depth)] + tree($0.id, depth + 1) }
    }
    private var visibleFolders: [(FolderNode, Int)] {
        func list(_ n: FolderNode, _ depth: Int) -> [(FolderNode, Int)] {
            [(n, depth)] + (model.expandedFolders.contains(n.path) ? n.children.flatMap { list($0, depth + 1) } : [])
        }
        return model.folderTree.flatMap { list($0, 0) }
    }
    private static let cleanup: [(String, String, Section)] = [("Doppelte Dateien", "doc.on.doc.fill", .duplicates), ("Verschiedene Fassungen", "clock.fill", .related),
                                                              ("Nicht lesbar", "exclamationmark.triangle.fill", .problems), ("Verlauf", "list.bullet.rectangle.fill", .history)]
    private var library: [(String, String, Section)] {
        [("Alle Schriften", "square.stack.fill", Section.all), ("Aktiv", "power.circle.fill", .active), ("Favoriten", "heart.fill", .favorites), ("Adobe Fonts", "cloud.fill", .adobe)]
            + (model.isConnected(.installed) ? [("Installiert", "macbook", .installed)] : []) + [("Google-Katalog", "globe", .google)]
    }

    private func isOpen(_ title: String) -> Bool { !closed.split(separator: "|").contains(Substring(title)) }
    private func toggle(_ title: String) {
        var c = closed.split(separator: "|").map(String.init)
        if let i = c.firstIndex(of: title) { c.remove(at: i) } else { c.append(title) }
        withAnimation(.snappy(duration: 0.2)) { closed = c.joined(separator: "|") }
    }

    /// Alle sichtbaren Ziele von oben nach unten, für die Pfeiltasten
    private var order: [Section] {
        var o: [Section] = []
        if isOpen("Bibliothek") { o += library.map(\.2) }
        if isOpen("Sets") { o.append(.sets); o += tree(nil).map { Section.set($0.0.id) } }
        if isOpen("Ordner") { o += visibleFolders.map { Section.folder($0.0.path) }; o.append(.folders) }
        if isOpen("Tags") { o += model.catalog.tags.map { Section.tag($0.id) } }
        if isOpen("Aufräumen") { o += Self.cleanup.map(\.2) }
        return o
    }
    private func move(_ d: Int) -> KeyPress.Result {
        let o = order
        guard !o.isEmpty else { return .ignored }
        let i = model.section.flatMap { s in o.firstIndex(of: s) }
        model.section = o[i.map { min(max($0 + d, 0), o.count - 1) } ?? 0]
        return .handled
    }
    private func expand(_ on: Bool) -> KeyPress.Result {
        guard case .folder(let p) = model.section else { return .ignored }
        if on { model.expandedFolders.insert(p) } else { model.expandedFolders.remove(p) }
        return .handled
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            SidebarHeading(title: title, open: isOpen(title)) { toggle(title) }
            if isOpen(title) { content() }
        }.padding(.bottom, 14)
    }
    private func simple(_ rows: [(String, String, Section)]) -> some View {
        ForEach(rows, id: \.2) { r in SideRow(title: r.0, section: r.2) { SideIcon(name: r.1) } extra: { _ in EmptyView() } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                group("Bibliothek") { simple(library) }
                group("Sets") {
                    SideRow(title: "Alle Sets", section: .sets) { SideIcon(name: "square.grid.2x2.fill") } extra: { _ in EmptyView() }
                    ForEach(tree(nil), id: \.0.id) { s, depth in SetRow(set: s, depth: depth) { name = s.name; renaming = s } }
                    SidebarAdd(title: "Neues Set …") { creating = true }
                }
                group("Ordner") {
                    ForEach(visibleFolders, id: \.0.path) { n, depth in FolderRow(node: n, depth: depth) }
                    SideRow(title: "Ordner verwalten", section: .folders) { SideIcon(name: "gearshape.fill") } extra: { _ in EmptyView() }
                    SidebarAdd(title: "Ordner hinzufügen …") { model.addFolder(.own) }
                }
                if !model.catalog.tags.isEmpty {
                    group("Tags") {
                        ForEach(model.catalog.tags) { t in
                            SideRow(title: t.name, section: .tag(t.id)) { SideIcon(name: "tag.fill") } extra: { _ in EmptyView() }.contextMenu {
                                Button("Umbenennen oder zusammenführen …") { name = t.name; renamingTag = t }
                                Button("Tag löschen") { model.edit { try $0.deleteTag(t.name) } }
                            }
                        }
                    }
                }
                group("Aufräumen") { simple(Self.cleanup) }
            }.padding(.horizontal, 10).padding(.top, 4)
        }
        .focusable().focused($focused).focusEffectDisabled()
        .simultaneousGesture(TapGesture().onEnded { focused = true })
        .onKeyPress(.upArrow) { move(-1) }.onKeyPress(.downArrow) { move(1) }
        // Wie im Finder: Pfeil rechts klappt auf, Pfeil links zu
        .onKeyPress(.rightArrow) { expand(true) }.onKeyPress(.leftArrow) { expand(false) }
        .accessibilityLabel("Seitenleiste")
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

/// Kleine graue Überschrift. Ein Klick klappt den Abschnitt zu.
struct SidebarHeading: View {
    let title: String, open: Bool
    let run: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: run) {
            HStack { Text(title); Spacer(); Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).opacity(hover || !open ? 1 : 0) }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(.isHeader).accessibilityHint(open ? "Zuklappen" : "Aufklappen")
    }
}

/// Gefülltes, zweitoniges Symbol in Grau
struct SideIcon: View {
    let name: String
    var body: some View { Image(systemName: name).symbolRenderingMode(.hierarchical).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary) }
}

/// Zeile der Seitenleiste. Gewählt ist sie eine hellere Glasfläche mit feiner Kante.
struct SideRow<Icon: View, Extra: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let title: String, section: Section
    var depth = 0
    @ViewBuilder let icon: Icon
    /// Rechts; bekommt gesagt, ob der Zeiger in der Zeile ist
    @ViewBuilder let extra: (Bool) -> Extra
    @State private var hover = false
    var body: some View {
        let on = model.section == section, dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 8) {
            icon.frame(width: 24)
            Text(title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Spacer(minLength: 4)
            extra(hover)
        }
        .padding(.leading, 8 + CGFloat(depth) * 14).padding(.trailing, 10).frame(height: 34)
        .background {
            if on { shape.fill(.white.opacity(dark ? 0.14 : 0.7)).overlay(shape.strokeBorder(dark ? Color.white.opacity(0.16) : .black.opacity(0.07), lineWidth: 1)) }
            else { shape.fill(Color.primary.opacity(hover ? 0.06 : 0)) }
        }
        .contentShape(Rectangle()).onTapGesture { model.stage = nil; model.section = section }.onHover { hover = $0 && !model.demo }
        .animation(.easeOut(duration: 0.12), value: hover)
        .accessibilityElement(children: .contain).accessibilityLabel(title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.stage = nil; model.section = section }
    }
}

/// Anlegen-Zeile am Ende eines Abschnitts
struct SidebarAdd: View {
    let title: String
    let run: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: run) {
            HStack(spacing: 8) { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(width: 24); Text(title).font(.system(size: 13.5)); Spacer() }
                .padding(.leading, 8).frame(height: 34).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(hover ? .primary : .secondary).onHover { hover = $0 }.animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// Ordner: aufklappen, auswählen, ganz ein- und ausschalten.
/// Rechts steht die Anzahl; beim Überfahren oder wenn der Ordner an ist, steht dort der Schalter.
struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let node: FolderNode
    let depth: Int
    var body: some View {
        let open = model.expandedFolders.contains(node.path), p = node.path, on = model.isFolderOn(p)
        SideRow(title: node.name, section: .folder(p), depth: depth) {
            SideIcon(name: "folder.fill")
        } extra: { hover in
            if !node.children.isEmpty {
                Button { withAnimation(.snappy(duration: 0.2)) { if open { model.expandedFolders.remove(p) } else { model.expandedFolders.insert(p) } } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 22, height: 22)
                }.buttonStyle(RowButton(radius: 11)).accessibilityLabel(open ? "\(node.name) zuklappen" : "\(node.name) aufklappen")
            }
            SidebarSwitch(label: "Ordner \(node.name)", count: node.families, on: on, hover: hover) { $0 ? model.activateFolder(p, .session) : model.deactivateFolder(p) }
                .help("Alle Schriften in diesem Ordner aktivieren oder deaktivieren")
        }
        .help(p)
        .contextMenu {
            Button("Bis zum Abmelden aktivieren", systemImage: "power") { model.activateFolder(p, .session) }
            Button("Dauerhaft aktivieren", systemImage: "pin") { model.activateFolder(p, .persistent) }
            Button("Deaktivieren", systemImage: "poweroff") { model.deactivateFolder(p) }.disabled(!on)
            Divider()
            Button("Im Finder zeigen", systemImage: "folder") { model.reveal(p) }
        }
    }
}

/// Anzahl und Schalter teilen sich denselben Platz, damit die Leiste ruhig bleibt
struct SidebarSwitch: View {
    let label: String, count: Int, on: Bool, hover: Bool
    let change: @MainActor (Bool) -> Void
    var body: some View {
        ZStack(alignment: .trailing) {
            Text(count.formatted()).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).opacity(on || hover ? 0 : 1).accessibilityHidden(true)
            Switch(label: "\(label), \(count) Familien,", on: on, small: true, change: change).opacity(on || hover ? 1 : 0.001)
        }.frame(minWidth: 28, alignment: .trailing).animation(.easeOut(duration: 0.12), value: hover)
    }
}

struct SetRow: View {
    @Environment(AppModel.self) private var model
    let set: FontSet
    let depth: Int
    let rename: () -> Void
    var body: some View {
        let id = set.id
        SideRow(title: set.name, section: .set(id), depth: depth) { SetMark(id: id) } extra: { hover in
            SidebarSwitch(label: "Set \(set.name)", count: Set(model.catalog.keys(inSet: id).flatMap { model.catalog.faces(for: $0) }.map(\.family)).count, on: model.activeSets.contains(id), hover: hover) { on in
                on ? model.activateSet(id, .session) : model.deactivateSet(id)
            }
        }
        .help(set.isSmart ? "Smart Set, füllt sich selbst" : set.name)
        .contextMenu { SetMenu(set: set, rename: rename) }
    }
}

/// Kleiner Ordner in der Farbe des Sets
struct SetMark: View {
    let id: Int64
    var size: CGFloat = 18
    var body: some View {
        let t = Palette.folder(id)
        ZStack(alignment: .bottom) {
            FolderShape(tab: 0.45, drop: size * 0.14, radius: size * 0.15).fill(t.back)
            UnevenRoundedRectangle(topLeadingRadius: size * 0.08, bottomLeadingRadius: size * 0.15, bottomTrailingRadius: size * 0.15, topTrailingRadius: size * 0.08).fill(t.front).frame(height: size * 0.48)
        }.frame(width: size, height: size * 0.78)
    }
}

/// Eigenes Symbol für „Zum Set hinzufügen“: derselbe Ordner wie bei den Sets, mit Plus. Als Bild, damit es auch in Menüs von macOS steht.
enum SetIcon {
    @MainActor static let image: NSImage = {
        let i = NSImage(size: NSSize(width: 19, height: 15), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(FolderShape(tab: 0.45, drop: 2.6, radius: 2.8).path(in: CGRect(x: 0.5, y: 0.5, width: 18, height: 14)).cgPath)
            c.fillPath()
            c.setBlendMode(.clear); c.setLineWidth(1.7); c.setLineCap(.round)
            c.move(to: CGPoint(x: 6.5, y: 8.6)); c.addLine(to: CGPoint(x: 12.5, y: 8.6)); c.move(to: CGPoint(x: 9.5, y: 5.6)); c.addLine(to: CGPoint(x: 9.5, y: 11.6))
            c.strokePath()
            return true
        }
        i.isTemplate = true
        i.accessibilityDescription = "Set"
        return i
    }()
}
