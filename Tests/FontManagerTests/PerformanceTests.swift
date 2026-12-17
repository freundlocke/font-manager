import Foundation
import Testing
@testable import FontLibrary
@testable import FontStore

@Suite(.serialized) struct PerformanceTests {
    @Test("9.1 Suche über 2.500 Familien mit 30.000 Schnitten in unter 100 ms")
    func search() throws {
        let s = try FontStore()
        let root = try s.addRoot("/x", kind: .own).id!
        var indexed: [IndexedFile] = []
        for f in 0..<2500 {
            for i in 0..<12 {
                let file = ScannedFile(path: "/x/\(f)/\(i).otf", size: 1, modified: 1, inode: Int64(f * 12 + i), isCloudOnly: false)
                indexed.append(IndexedFile(file: file, format: .otf, status: .ok, sha256: "\(f)-\(i)", error: nil, faces: [
                    FaceInfo(index: 0, postScriptName: "Familie\(f)-S\(i)", family: "Familie Größe \(f)", style: "S\(i)", fullName: "Familie \(f) S\(i)", version: "Version 1.\(i)",
                             weightClass: 100 + i * 50, isItalic: i % 2 == 0, isMonospaced: f % 10 == 0, glyphCount: 200, axes: f % 5 == 0 ? ["wght"] : [])]))
            }
        }
        _ = try s.apply(root: root, listing: indexed.map(\.file), indexed: indexed)
        try s.tag((0..<300).map { .family("Familie Größe \($0)") }, with: ["elegant"])
        let c = try s.catalog()
        #expect(c.faces.count == 30000)
        for q in ["größe 24", "tag:elegant NICHT ist:mono", "(ist:variabel ODER gewicht:300-500) familie:groesse", "ist:mono UND ist:kursiv"] {
            let rule = try RuleParser.parse(q)
            let t = ContinuousClock.now
            _ = c.families(rule)
            let d = ContinuousClock.now - t
            print("Suche", q, d)
            #expect(d < .milliseconds(100), "\(q): \(d)")
        }
    }
}
