import FontActivation
import FontLibrary
import FontStore
import Foundation
@testable import FontManagerCore

let fixtures = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FONT_FIXTURES"] ?? ".build/fixtures")

/// Eigene Kopie der Testbibliothek in einem Wegwerf-Ordner.
final class Sandbox {
    let dir: URL
    var lib: String { dir.appending(path: "lib").path }
    init(copy: String? = "lib") throws {
        dir = URL(fileURLWithPath: FolderScanner.canonicalPath(NSTemporaryDirectory())!).appending(path: "fm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let copy { try FileManager.default.copyItem(at: fixtures.appending(path: copy), to: dir.appending(path: "lib")) }
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
    func path(_ s: String) -> String { lib + "/" + s }
    func manager(_ system: any FontSystem = FakeFontSystem(), db: String? = nil) async throws -> FontManager {
        let m = try FontManager(databasePath: db, system: system)
        try await m.addFolder(lib)
        try await m.sync()
        return m
    }
}

/// Nachbau der macOS-Regeln aus Phase 0: höchste Version gewinnt, ausgeschaltete Schriften sind unsichtbar.
final class FakeFontSystem: FontSystem, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var registered: [String: ActivationScope] = [:]
    var installed: Set<String> = []
    var disabled: Set<String> = []
    var session = "1"
    var failing: Set<String> = []
    private var names: [String: [FaceInfo]] = [:]

    private func faces(_ p: String) -> [FaceInfo] {
        if let n = names[p] { return n }
        let n = (try? FaceReader.read(URL(fileURLWithPath: p))) ?? []
        names[p] = n
        return n
    }
    func scope(of path: String) -> ActivationScope? { lock.withLock { registered[path] } }
    func register(_ path: String, _ scope: ActivationScope) throws {
        try lock.withLock {
            if failing.contains(path) { throw FontSystemError(code: 104, "Testfehler") }
            registered[path] = scope
        }
    }
    func unregister(_ path: String, _ scope: ActivationScope) throws { lock.withLock { registered[path] = nil } }
    func setEnabled(_ path: String, _ enabled: Bool) throws { lock.withLock { if enabled { disabled.remove(path) } else { disabled.insert(path) } } }
    private var active: Set<String> { Set(registered.keys).union(installed).subtracting(disabled) }
    func activePaths() -> Set<String> { lock.withLock { active } }
    func activePath(for name: String) -> String? {
        lock.withLock {
            active.compactMap { p in faces(p).first { $0.postScriptName == name }.map { (p, FontVersion($0.version)) } }.max { $0.1 < $1.1 }?.0
        }
    }
    func loginSession() -> String { session }
    func logout() { lock.withLock { registered = registered.filter { $0.value == .persistent }; session += "x" } }
}

extension ActivationResult {
    var summary: ActivationSummary? { if case .done(let s) = self { s } else { nil } }
}
extension FontManager {
    func names(_ rule: String) throws -> [String] { Set(catalog.match(try parse(rule)).map(\.family)).sorted() }
    func path(_ ps: String) -> String { catalog.faces.first { $0.psName == ps && !$0.format.isWebFont }!.path }
}
