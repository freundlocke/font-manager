import CoreText
import FontManagerCore
import FontSources
import FontStore
import SwiftUI

/// Ganzer Google-Katalog, auch Familien ohne Datei (F10). Sieht aus und bedient sich wie die Liste.
struct GoogleView: View {
    enum Order { case popular, name }
    @Environment(AppModel.self) private var model
    @State private var catalog: GoogleFonts.Catalog?
    @State private var shown: [GoogleFonts.Family] = []
    @State private var states: [String: GoogleState] = [:]
    @State private var read = false
    @State private var editing = false
    @State private var category: String?
    @State private var onlyVariable = false
    @State private var order = Order.popular
    @AppStorage("probegroesse.google") private var size = 32.0

    static let categories = [("sans-serif", "Sans Serif"), ("serif", "Serif"), ("display", "Display"), ("handwriting", "Handschrift"), ("monospace", "Mono")]
    private var text: String {
        guard let c = catalog else { return "Über 1.900 freie Familien, direkt in der App laden und aktivieren" }
        let updates = states.values.filter { if case .updateAvailable = $0 { true } else { false } }.count
        return UI.count(shown.count, "Familie", "Familien") + " · Stand \(c.fetched.formatted(date: .abbreviated, time: .omitted))" + (updates > 0 ? " · " + UI.count(updates, "Update", "Updates") : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                PageTitle(title: "Google-Katalog", text: text)
                Spacer()
                if catalog != nil {
                    Button("Katalog neu laden", systemImage: "arrow.clockwise") { model.refreshGoogleCatalog() }.buttonStyle(.flatRound).disabled(model.busy).help("Katalog neu laden")
                    Button("Schlüssel ändern", systemImage: "key") { editing.toggle() }.buttonStyle(FlatButton(shape: .round, inverse: editing)).help("Schlüssel von Google ändern")
                }
            }.padding(.horizontal, UI.margin).padding(.top, 8).padding(.bottom, 16)
            if let p = model.unusedGoogleFolder { found(p) }
            if read {
                if catalog == nil || editing { GoogleSetup { editing = false }.transition(.opacity) } else { list }
            } else { Spacer() }
        }
        .animation(.snappy(duration: 0.2), value: editing)
        .task(id: model.googleVersion) {
            guard let m = model.manager else { return }
            catalog = await Task.detached { m.googleCatalog() }.value
            read = true
            filter()
            // Neue Familien und Versionen kommen von selbst, höchstens einmal in der Woche
            if let c = catalog, c.fetched < .now.addingTimeInterval(-7 * 86400), GoogleFonts.hasKey(), !model.busy, !model.demo { model.refreshGoogleCatalog() }
        }
        .task(id: "\(model.googleVersion)|\(model.catalog.faces.count)|\(read)") { if let c = catalog, let m = model.manager { states = (try? await m.googleStates(c)) ?? [:] } }
        .onChange(of: "\(model.search)|\(category ?? "")|\(onlyVariable)|\(order)") { filter() }
    }

    private func filter() {
        guard let c = catalog else { shown = []; return }
        let f = c.search(model.search).filter { (category == nil || $0.category == category) && (!onlyVariable || $0.isVariable) }
        shown = order == .popular ? f : f.sorted { $0.family.localizedStandardCompare($1.family) == .orderedAscending }
    }

    private func found(_ p: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").symbolRenderingMode(.hierarchical).font(.system(size: 18)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Auf diesem Mac liegen schon Google-Schriften").font(.system(size: 13, weight: .semibold))
                Text((p as NSString).abbreviatingWithTildeInPath).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("In die Bibliothek aufnehmen") { model.addGoogleFolder() }.buttonStyle(.flatMain).disabled(model.busy)
        }
        .padding(16).background(RoundedRectangle(cornerRadius: UI.card, style: .continuous).fill(Color.primary.opacity(0.045)))
        .padding(.horizontal, UI.margin).padding(.bottom, 16)
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button("Alle") { category = nil }.buttonStyle(.flat(on: category == nil))
                ForEach(Self.categories, id: \.0) { c in Button(c.1) { category = category == c.0 ? nil : c.0 }.buttonStyle(.flat(on: category == c.0)) }
                Button { onlyVariable.toggle() } label: { Label("Variable", systemImage: "slider.horizontal.3") }.buttonStyle(.flat(on: onlyVariable)).padding(.leading, 8)
                Spacer(minLength: 0)
                Segments(label: "Reihenfolge", options: [(Order.popular, "Beliebt", nil), (.name, "Name", nil)], value: order, quiet: true) { order = $0 }.frame(width: 150)
            }.padding(.horizontal, UI.margin).padding(.bottom, 14)
            Hairline()
            if shown.isEmpty { ContentUnavailableView.search(text: model.search).frame(maxHeight: .infinity) } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(shown, id: \.family) { GoogleLine(family: $0, state: states[$0.family] ?? .notLoaded, size: size) } }
                        .padding(.top, 6).padding(.bottom, 52)
                }.id("\(category ?? "")\(order)")
            }
        }
    }
}

struct GoogleLine: View {
    @Environment(AppModel.self) private var model
    let family: GoogleFonts.Family, state: GoogleState, size: Double
    @State private var hover = false
    @State private var font: CTFont?

    private var category: String { GoogleView.categories.first { $0.0 == family.category }?.1 ?? "" }
    private var button: String { if case .updateAvailable(_, let n) = state { "Auf \(n) aktualisieren" } else { "Laden" } }

    var body: some View {
        let faces = model.faces(family.family), on = faces.contains { model.catalog.activePaths.contains($0.path) }
        HStack(spacing: Columns.gap) {
            VStack(alignment: .leading, spacing: 6) {
                Text(family.family).font(.system(size: 13, weight: .medium))
                if let f = Specimen.regular(faces) { Specimen(face: f, text: family.family, size: size) }
                else { Text(family.family).font(font.map { Font(CTFontCreateCopyWithAttributes($0, size, nil, nil)) } ?? .system(size: size * 0.7)).foregroundStyle(font == nil ? .tertiary : .primary) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(category).font(.system(size: 13, weight: .medium)).frame(height: 22)
                Text(UI.count(family.variants.count, "Schnitt", "Schnitte")).font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(width: 130, alignment: .leading)
            ZStack(alignment: .leading) { Color.clear.frame(height: 1); if family.isVariable { VariableLabel() } }.frame(width: Columns.variable, alignment: .leading)
            HStack(spacing: 8) {
                if case .present = state { Switch(label: family.family, on: on) { model.setActive([.family(family.family)], $0) } } else {
                    Button(button, systemImage: "arrow.down") { model.loadGoogle(family.family) }.buttonStyle(FlatButton(size: 30)).disabled(model.busy).help("Laden und bis zum Abmelden aktivieren")
                        .contextMenu { if family.isVariable { Button("Statische Schnitte laden") { model.loadGoogle(family.family, preferStatic: true) } } }
                }
            }.frame(width: 190, alignment: .trailing)
        }
        .frame(height: max(84, size * 1.35 + 44)).padding(.horizontal, UI.margin)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(Color.primary.opacity(hover ? 0.05 : 0)).padding(.horizontal, 12))
        .contentShape(Rectangle()).onHover { hover = $0 && !model.demo }.animation(.easeOut(duration: 0.12), value: hover)
        .task(id: family.menu) { if faces.isEmpty, let u = family.menuURL { font = await MenuFonts.font(u) } }
        .accessibilityElement(children: .contain).accessibilityLabel("\(family.family), \(category)")
    }
}

/// Winzige Schriftdateien von Google, die nur den Namen der Familie enthalten. Bleiben im Speicher, nicht auf der Platte der Bibliothek.
@MainActor enum MenuFonts {
    private static var known: [URL: CTFont] = [:]
    static func font(_ url: URL) async -> CTFont? {
        if let f = known[url] { return f }
        // Wer schnell rollt, soll nicht hunderte Dateien anfordern
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, let d = try? await GoogleFonts.liveFetch(url), let x = CTFontManagerCreateFontDescriptorFromData(d as CFData) else { return nil }
        let f = CTFontCreateWithFontDescriptor(x, 32, nil)
        known[url] = f
        return f
    }
}

/// Einmalige Einrichtung: drei Schritte, der Schlüssel landet im Schlüsselbund
struct GoogleSetup: View {
    @Environment(AppModel.self) private var model
    let done: () -> Void
    @State private var key = ""
    @State private var problem = ""
    @State private var checking = false
    static let enable = URL(string: "https://console.cloud.google.com/apis/library/webfonts.googleapis.com")!
    static let credentials = URL(string: "https://console.cloud.google.com/apis/credentials")!

    private func step<C: View>(_ n: Int, _ title: String, _ text: String, @ViewBuilder _ action: () -> C) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text("\(n)").font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 28).background(Circle().fill(Color.primary.opacity(0.07)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold)).frame(height: 28)
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                action().padding(.top, 8)
            }
        }
    }
    private func check() {
        guard !key.isEmpty, !checking else { return }
        checking = true; problem = ""
        Task {
            if let p = await model.connectGoogle(key) { problem = p } else { key = ""; done() }
            checking = false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                step(1, "Schnittstelle einschalten", "Melde dich mit deinem Google-Konto an, lege ein Projekt an, falls noch keins da ist, und klicke bei „Web Fonts Developer API“ auf Aktivieren.") {
                    Link(destination: Self.enable) { Label("Bei Google öffnen", systemImage: "arrow.up.right") }.buttonStyle(.flat)
                }
                step(2, "Schlüssel erstellen", "Unter „Anmeldedaten“ auf „Anmeldedaten erstellen“ und „API-Schlüssel“. Beschränke ihn dort am besten auf die Web Fonts Developer API, dann taugt er für nichts anderes.") {
                    Link(destination: Self.credentials) { Label("Anmeldedaten öffnen", systemImage: "arrow.up.right") }.buttonStyle(.flat)
                }
                step(3, "Schlüssel eintragen", "Die App prüft ihn und legt ihn in den Schlüsselbund von macOS. Er steht in keiner Datei.") {
                    HStack(spacing: 8) {
                        SecureField("API-Schlüssel", text: $key).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 14).frame(width: 340, height: UI.control)
                            .background(Capsule().fill(Color.primary.opacity(0.055))).onSubmit(check)
                        Button(checking ? "Prüfe …" : "Prüfen und sichern", action: check).buttonStyle(.flatMain).disabled(key.isEmpty || checking)
                    }
                    if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
                }
            }
            .frame(maxWidth: 620, alignment: .leading).padding(28)
            .background(RoundedRectangle(cornerRadius: UI.card, style: .continuous).fill(Color.primary.opacity(0.035)))
            .padding(.horizontal, UI.margin).padding(.bottom, 52).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
