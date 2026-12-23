import CoreText
import FontAnalysis
import FontLibrary
import FontPreview
import FontStore
import Foundation

extension FontManager {
    /// Misst alle noch unbekannten Schnitte im Hintergrund (F13). Jedes Paket wird sofort gespeichert, nach einem Abbruch geht es dort weiter.
    /// - Returns: Anzahl der gemessenen Schnitte
    @discardableResult
    public func measureForms(progress: (@Sendable (Progress) -> Void)? = nil) async throws -> Int {
        guard !measuring else { return 0 }
        measuring = true
        defer { measuring = false }
        let todo = try store.unmeasured()
        guard !todo.isEmpty else { return 0 }
        let pack = 200
        for start in stride(from: 0, to: todo.count, by: pack) {
            try Task.checkCancellation()
            let part = Array(todo[start..<min(start + pack, todo.count)])
            let found = await Task.detached(priority: .utility) { part.map { ($0.id, Self.form($0)) } }.value
            try store.save(found)
            progress?(Progress(text: "Formen", done: start + part.count, total: todo.count))
        }
        try reload()
        return todo.count
    }

    private static func form(_ f: FontStore.Unmeasured) -> FaceForm {
        guard let h = try? FontHandle(path: f.path, index: f.idx) else { return FaceForm(form: .unclear, note: "nicht lesbar") }
        let t = h.tables
        return Classify.form(h.font, name: "\(f.family) \(f.style)", family: f.family, os2: t.table("OS/2"), features: t.features.map(\.tag).sorted())
    }

    /// Liest die Type-Foundry für bestehende Schnitte nach, die vor Schema v6 eingelesen wurden.
    @discardableResult
    public func fillFoundries() async throws -> Int {
        // Fassung 2 liest auch das Copyright. Einmal nachholen, was bisher leer blieb
        let version = "2", again = try store.meta("foundry") != version
        let todo = try store.withoutFoundry(empty: again)
        guard !todo.isEmpty else { try store.setMeta("foundry", version); return 0 }
        let pack = 400
        for start in stride(from: 0, to: todo.count, by: pack) {
            try Task.checkCancellation()
            let part = Array(todo[start..<min(start + pack, todo.count)])
            let found = await Task.detached(priority: .utility) {
                part.map { ($0.id, (try? FontHandle(path: $0.path, index: $0.idx)).map { FaceReader.foundry(of: $0.font) } ?? "") }
            }.value
            try store.saveFoundries(found)
        }
        try store.setMeta("foundry", version)
        try reload()
        return todo.count
    }
}
