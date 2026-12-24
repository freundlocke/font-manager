/// Programme, für die die App fehlende Schriften von selbst aktiviert (F15)
enum DesignProgram: String, CaseIterable, Identifiable {
    case indesign, illustrator, photoshop
    var id: Self { self }
    var key: String { rawValue + ".auto" }
    var name: String { switch self { case .indesign: "InDesign"; case .illustrator: "Illustrator"; case .photoshop: "Photoshop" } }
    var bundleID: String { switch self { case .indesign: "com.adobe.InDesign"; case .illustrator: "com.adobe.illustrator"; case .photoshop: "com.adobe.Photoshop" } }
    var help: String {
        switch self {
        case .indesign: "Fragt InDesign alle paar Sekunden, welche Schriften offenen Dokumenten fehlen. Beim Beenden von InDesign gehen sie wieder aus. Beim ersten Mal bittet macOS um Erlaubnis."
        case .illustrator: "Fragt Illustrator, welche Dateien offen sind, und liest die Schriften aus der Datei. Beim Beenden von Illustrator gehen sie wieder aus. Beim ersten Mal bittet macOS um Erlaubnis."
        case .photoshop: "Photoshop fragt beim Öffnen selbst nach. Dafür muss der Font-Manager vor Photoshop laufen, am besten ab der Anmeldung. Die Schrift gilt nur in Photoshop."
        }
    }
}
