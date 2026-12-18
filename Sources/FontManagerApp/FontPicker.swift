import FontStore
import SwiftUI

/// Schriften für ein Set aussuchen: suchen, anklicken, alle auf einmal hinzufügen
struct FontPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let set: FontSet
    @State private var query = ""
    @State private var filters: Set<FilterOption> = []
    @State private var chosen: [String] = []
    @State private var names: [String] = []
    @State private var here: Set<String> = []
    @State private var focusCall = 0

    private static let quick = FilterOption.all.filter { $0.group == .form || $0.label == "Variable" || $0.label == "Favoriten" }
    private func toggle(_ n: String) { if let i = chosen.firstIndex(of: n) { chosen.remove(at: i) } else { chosen.append(n) } }
    private func add() {
        let keys = chosen.map { FontKey.family($0) }, id = set.id
        model.edit { try $0.add(keys, toSet: id) }
        dismiss()
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(names, id: \.self) { n in PickLine(family: n, on: chosen.contains(n), here: here.contains(n)) { toggle(n) } }
            }.padding(.horizontal, 12).padding(.bottom, 12)
            if names.isEmpty { ContentUnavailableView("Nichts gefunden", systemImage: "magnifyingglass").padding(.top, 60) }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                PageTitle(title: "Schriften für „\(set.name)“")
                FlatField(prompt: "Schrift suchen", text: $query, icon: "magnifyingglass", focusCall: focusCall)
                Flow {
                    ForEach(Self.quick.filter { (model.filterCounts[$0] ?? 0) > 0 }) { o in
                        let on = filters.contains(o)
                        Button(o.label) { if on { filters.remove(o) } else { filters.insert(o) } }.buttonStyle(FlatButton(on: on, size: 28)).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                Text(chosen.isEmpty ? UI.count(names.count, "Familie", "Familien") : "\(chosen.count) gewählt").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                if !chosen.isEmpty { Button("Auswahl leeren") { chosen = [] }.buttonStyle(FlatButton(quiet: true)) }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.buttonStyle(.flat).keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "Hinzufügen" : "\(chosen.count) hinzufügen", action: add).buttonStyle(.flatMain).disabled(chosen.isEmpty).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .frame(width: 680, height: 620).background(UI.page)
        .onAppear { here = Set(model.catalog.keys(inSet: set.id).flatMap { model.catalog.faces(for: $0) }.map(\.family)); focusCall += 1 }
        .task(id: "\(query)|\(filters.map(\.id).sorted())") {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(80)); if Task.isCancelled { return } }
            names = model.names(matching: query, filters)
        }
    }
}

/// Zeile der Auswahl: Haken, Probe in der Schrift, Name
private struct PickLine: View {
    @Environment(AppModel.self) private var model
    let family: String, on: Bool, here: Bool
    let run: () -> Void
    @State private var face: CatalogFace?
    var body: some View {
        Button(action: run) {
            HStack(spacing: 14) {
                Image(systemName: on || here ? "checkmark.circle.fill" : "circle").font(.system(size: 18)).foregroundStyle(on ? AnyShapeStyle(UI.active) : AnyShapeStyle(.tertiary))
                Specimen(face: face, text: FamilyName.split(family).0, size: 24).frame(maxWidth: .infinity, alignment: .leading)
                FamilyName.text(family).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 190, alignment: .trailing)
                if here { Text("Im Set").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
            }.padding(.horizontal, 12).frame(height: 50).background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(on ? UI.active.opacity(0.12) : .clear))
        }
        .buttonStyle(RowButton()).disabled(here).onAppear { face = Specimen.regular(model.faces(family)) }
        .accessibilityLabel(family).accessibilityValue(here ? "schon im Set" : "").accessibilityAddTraits(on ? .isSelected : [])
    }
}
