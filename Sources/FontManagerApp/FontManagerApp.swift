import FontStore
import ServiceManagement
import SwiftUI

@main
struct FontManagerMain: App {
    @State private var model = AppModel()
    var body: some Scene {
        Window("Font-Manager", id: "main") {
            ContentView().environment(model).frame(minWidth: 1180, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.disabled)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Letzte Änderung zurücknehmen") { model.undo() }.keyboardShortcut("z", modifiers: [.command, .option])
            }
            CommandGroup(before: .toolbar) {
                Button("Liste") { model.view = .compact }.keyboardShortcut("1")
                Button("Stöbern") { model.view = .browse }.keyboardShortcut("2")
                Divider()
                Button(model.sidebar ? "Seitenleiste ausblenden" : "Seitenleiste einblenden") { withAnimation(.snappy(duration: 0.25)) { model.sidebar.toggle() } }.keyboardShortcut("s", modifiers: [.command, .control])
                Button("Suchen") { model.searchCall += 1 }.keyboardShortcut("f")
                Button(model.filtersOpen ? "Filter einklappen" : "Filter ausklappen") { withAnimation(.snappy(duration: 0.25)) { model.filtersOpen.toggle() } }.keyboardShortcut("f", modifiers: [.command, .shift])
                Picker("Ordnen nach", selection: Binding(get: { model.order }, set: { model.order = $0 })) { ForEach(RowOrder.allCases, id: \.self) { Text($0.title).tag($0) } }
                Menu("Farbe") {
                    ForEach(ColorMode.allCases, id: \.self) { m in Toggle(m.title, isOn: Binding(get: { model.colorMode == m }, set: { if $0 { model.colorMode = m } })) }
                    Divider()
                    Button(model.colorMode == .none ? "Farbe einschalten" : "Farbe ausschalten") { model.colorMode = model.colorMode == .none ? model.lastColor : .none }.keyboardShortcut("c", modifiers: [.command, .shift])
                }
                Button("Groß ansehen") { if let f = model.selection.first { model.open(f) } }.keyboardShortcut(.return, modifiers: .command).disabled(model.selection.count != 1)
                Divider()
                Button("Vergrößern") { model.zoomCall += 1 }.keyboardShortcut("+").disabled(model.view != .browse)
                Button("Verkleinern") { model.zoomCall -= 1 }.keyboardShortcut("-").disabled(model.view != .browse)
                Divider()
            }
            CommandMenu("Schrift") {
                let none = model.selection.isEmpty
                Button("Bis zum Abmelden aktivieren") { model.activate(model.selectedKeys, .session) }.keyboardShortcut("e").disabled(none)
                Button("Dauerhaft aktivieren") { model.activate(model.selectedKeys, .persistent) }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(none)
                Button("Deaktivieren") { model.deactivate(model.selectedKeys) }.keyboardShortcut("d").disabled(none)
                Button("Favorit an oder aus") { model.toggleFavorite(model.faceNames(model.selection)) }.keyboardShortcut("l").disabled(none)
                Divider()
                Menu("Zum Set hinzufügen") {
                    ForEach(model.catalog.sets.filter { !$0.isSmart }) { s in
                        Button(s.name) { let k = model.selectedKeys; model.edit { try $0.add(k, toSet: s.id) } }
                    }
                }.disabled(none)
            }
            CommandMenu("Set") {
                if case .set(let id) = model.section {
                    Button("Bis zum Abmelden aktivieren") { model.activateSet(id, .session) }
                    Button("Dauerhaft aktivieren") { model.activateSet(id, .persistent) }
                    Button("Deaktivieren") { model.deactivateSet(id) }
                    Button("Gewählte Schriften herausnehmen") { let k = model.selectedKeys; model.edit { try $0.remove(k, fromSet: id) } }.disabled(model.selection.isEmpty)
                } else { Text("Kein Set gewählt") }
            }
            CommandMenu("Ordner") {
                Button("Ordner hinzufügen …") { model.addFolder(.own) }.keyboardShortcut("o")
                Button("Neu einlesen") { Task { await model.sync() } }.keyboardShortcut("r").disabled(model.busy)
                Divider()
                if case .folder(let p) = model.section {
                    Button("Ordner bis zum Abmelden aktivieren") { model.activateFolder(p, .session) }
                    Button("Ordner dauerhaft aktivieren") { model.activateFolder(p, .persistent) }
                    Button("Ordner deaktivieren") { model.deactivateFolder(p) }.disabled(!model.isFolderOn(p))
                    Button("Im Finder zeigen") { model.reveal(p) }
                } else { Text("Kein Ordner gewählt") }
            }
        }
        // Testläufe bekommen kein zweites Symbol neben dem der laufenden App
        MenuBarExtra("Font-Manager", systemImage: "textformat", isInserted: .constant(ProcessInfo.processInfo.environment["FONTMANAGER_PROBELAUF"] == nil)) { MenuContent().environment(model) }
        Settings { SettingsView().environment(model) }
    }
}

struct MenuContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Fenster öffnen") { openWindow(id: "main"); NSApp.activate() }
        Divider()
        ForEach(model.catalog.sets) { s in
            Toggle(s.name, isOn: Binding(get: { model.activeSets.contains(s.id) },
                                         set: { $0 ? model.activateSet(s.id, .session) : model.deactivateSet(s.id) }))
        }
        Divider()
        SwiftUI.Section("Fehlende Schriften aktivieren in") {
            ForEach(DesignProgram.allCases) { p in Toggle(p.name, isOn: Binding(get: { model.automatic.contains(p) }, set: { model.setAutomatic(p, $0) })) }
        }
        ForEach(DesignProgram.allCases.filter { model.programNotes[$0] != nil }) { Text(model.programNotes[$0] ?? "") }
        Divider()
        Button("Letzte Änderung zurücknehmen") { model.undo() }
        Button("Notausgang …") { openWindow(id: "main"); NSApp.activate(); model.reset() }
        Divider()
        Button("Beenden") { NSApp.terminate(nil) }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    // Erst beim Öffnen fragen: SwiftUI legt diese Ansicht bei jeder Auswahl neu an, die Abfrage ans System kostete jedes Mal rund 10 ms
    @State private var atLogin = false
    @State private var error = ""
    var body: some View {
        Form {
            Toggle("Beim Anmelden starten", isOn: $atLogin).onChange(of: atLogin) { _, on in
                guard on != (SMAppService.mainApp.status == .enabled) else { return }
                do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister(); error = "" }
                catch { self.error = error.localizedDescription; atLogin = SMAppService.mainApp.status == .enabled }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            SwiftUI.Section {
                ForEach(DesignProgram.allCases) { p in
                    Toggle(isOn: Binding(get: { model.automatic.contains(p) }, set: { model.setAutomatic(p, $0) })) {
                        Text("Fehlende Schriften in \(p.name) aktivieren")
                        Text(p.help)
                        if let n = model.programNotes[p] { Text(n) }
                    }
                }
            }
            Button("Notausgang: alles zurücksetzen …") { model.reset() }
        }.padding().frame(width: 420).onAppear { atLogin = SMAppService.mainApp.status == .enabled }
    }
}
