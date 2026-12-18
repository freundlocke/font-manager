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
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Letzte Änderung zurücknehmen") { model.undo() }.keyboardShortcut("z", modifiers: [.command, .option])
            }
            CommandMenu("Schrift") {
                let none = model.selection.isEmpty
                Button("Temporär aktivieren") { model.activate(model.selectedKeys, .session) }.keyboardShortcut("e").disabled(none)
                Button("Dauerhaft aktivieren") { model.activate(model.selectedKeys, .persistent) }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(none)
                Button("Deaktivieren") { model.deactivate(model.selectedKeys) }.keyboardShortcut("d").disabled(none)
                Button("Favorit an oder aus") { model.toggleFavorite(model.faceNames(model.selection)) }.keyboardShortcut("l").disabled(none)
                Divider()
                Menu("Zu Set hinzufügen") {
                    ForEach(model.catalog.sets.filter { !$0.isSmart }) { s in
                        Button(s.name) { let k = model.selectedKeys; model.edit { try $0.add(k, toSet: s.id) } }
                    }
                }.disabled(none)
            }
            CommandMenu("Set") {
                if case .set(let id) = model.section {
                    Button("Temporär aktivieren") { model.activateSet(id, .session) }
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
                    Button("Ordner temporär einschalten") { model.activateFolder(p, .session) }
                    Button("Ordner dauerhaft einschalten") { model.activateFolder(p, .persistent) }
                    Button("Ordner ausschalten") { model.deactivateFolder(p) }.disabled(!model.isFolderOn(p))
                    Button("Im Finder zeigen") { model.reveal(p) }
                } else { Text("Kein Ordner gewählt") }
            }
        }
        MenuBarExtra("Font-Manager", systemImage: "textformat") { MenuContent().environment(model) }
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
        Button("Letzte Änderung zurücknehmen") { model.undo() }
        Button("Notausgang …") { openWindow(id: "main"); NSApp.activate(); model.reset() }
        Divider()
        Button("Beenden") { NSApp.terminate(nil) }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var error = ""
    var body: some View {
        Form {
            Toggle("Beim Anmelden starten", isOn: $atLogin).onChange(of: atLogin) { _, on in
                guard on != (SMAppService.mainApp.status == .enabled) else { return }
                do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister(); error = "" }
                catch { self.error = error.localizedDescription; atLogin = SMAppService.mainApp.status == .enabled }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Button("Notausgang: alles zurücksetzen …") { model.reset() }
        }.padding().frame(width: 420)
    }
}
