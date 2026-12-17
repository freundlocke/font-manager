import FontActivation
import FontLibrary
import FontStore
import Foundation
import GRDB

public struct Progress: Sendable { public var text: String; public var done: Int; public var total: Int }

/// Zentrale Schnittstelle. App, Kommandozeile und später der MCP-Server benutzen ausschließlich diese Klasse.
public actor FontManager {
    public nonisolated let store: FontStore
    public nonisolated let system: any FontSystem
    public private(set) var catalog = Catalog()
    private var watcher: FolderWatcher?
    private var syncing = false
    private var syncAgain = false
    private var onChange: (@Sendable () -> Void)?

    public static var defaultDatabasePath: String {
        if let p = ProcessInfo.processInfo.environment["FONTMANAGER_DB"] { return p }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Font-Manager/library.sqlite").path
    }

    public init(databasePath: String? = FontManager.defaultDatabasePath, system: any FontSystem = CoreTextFontSystem()) throws {
        store = try FontStore(path: databasePath)
        self.system = system
        catalog = try store.catalog()
        catalog.activePaths = system.activePaths()
    }

    public func setChangeHandler(_ h: (@Sendable () -> Void)?) { onChange = h }

    /// Liest Datenbank und Systemzustand neu ein.
    public func reload() throws {
        var c = try store.catalog()
        c.activePaths = system.activePaths()
        catalog = c
        onChange?()
    }

    /// Nur Tags, Sets und Aktiv-Zustand, wenn sich an den Dateien nichts geändert hat.
    func reloadState() throws {
        try store.refreshTagsAndSets(&catalog)
        catalog.activePaths = system.activePaths()
        onChange?()
    }

    // MARK: F1 Ordner

    public func addFolder(_ path: String, kind: RootKind = .own) throws {
        guard let real = FolderScanner.canonicalPath(path) else { throw StoreError.notFound(path) }
        try store.addRoot(real, kind: kind)
        restartWatcherIfNeeded()
    }

    /// Ordner mit installierten und Creative-Cloud-Schriften, soweit vorhanden.
    public func addSystemFolders() throws {
        let home = NSHomeDirectory()
        let candidates: [(String, RootKind)] = [
            (home + "/Library/Fonts", .installed), ("/Library/Fonts", .installed),
            (home + "/Library/Application Support/Adobe/CoreSync/plugins/livetype/.r", .adobe),
        ]
        for (p, k) in candidates where FileManager.default.fileExists(atPath: p) { try addFolder(p, kind: k) }
    }

    /// Nimmt einen Ordner aus der Bibliothek. Dateien, Tags und Sets bleiben erhalten; eigene Aktivierungen werden beendet.
    public func removeFolder(_ id: Int64) throws {
        let files = try store.files(root: id)
        for f in files { unregisterIfOurs(f.path) }
        try store.removeRoot(id)
        try reload()
        restartWatcherIfNeeded()
    }

    public func setPaused(_ id: Int64, _ paused: Bool) throws {
        guard var r = try store.roots().first(where: { $0.id == id }) else { throw StoreError.notFound("Ordner \(id)") }
        r.paused = paused
        try store.updateRoot(r)
        try reload()
        restartWatcherIfNeeded()
    }

    /// Gleicht alle (oder einen) Ordner mit der Festplatte ab.
    @discardableResult
    public func sync(root only: Int64? = nil, progress: (@Sendable (Progress) -> Void)? = nil) async throws -> SyncReport {
        var sum = SyncReport(), availabilityChanged = false
        for var r in try store.roots() where !r.paused && (only == nil || r.id == only) {
            guard let id = r.id else { continue }
            let exists = (try? FileManager.default.contentsOfDirectory(atPath: r.path)) != nil
            if r.available != exists { availabilityChanged = true; r.available = exists; try store.updateRoot(r) }
            // Ordner vorübergehend weg: nichts als gelöscht markieren
            guard exists else { continue }
            let (path, hidden) = (r.path, r.kind == .adobe)
            let listing = await Task.detached { FolderScanner.list(URL(fileURLWithPath: path), includeHidden: hidden) }.value
            let todo = try store.needsIndexing(listing.files, root: id)
            let indexed = await Task.detached {
                FolderScanner.index(todo) { n in progress?(Progress(text: path, done: n, total: todo.count)) }
            }.value
            let rep = try store.apply(root: id, listing: listing.files, indexed: indexed)
            sum.added += rep.added; sum.changed += rep.changed; sum.moved += rep.moved
            sum.missing += rep.missing; sum.unchanged += rep.unchanged; sum.broken += rep.broken
            sum.touched += rep.touched
        }
        if !sum.touched.isEmpty { try refreshRegistrations(sum.touched) }
        if sum.hasChanges || availabilityChanged { try reload() } else { try reloadState() }
        if sum.hasChanges { try refreshActiveSets() }
        return sum
    }

    public func startWatching() { stopWatching(); watching = true; restartWatcherIfNeeded() }
    public func stopWatching() { watching = false; watcher?.stop(); watcher = nil }
    private var watching = false

    private func restartWatcherIfNeeded() {
        guard watching else { return }
        watcher?.stop()
        let paths = ((try? store.roots()) ?? []).filter { !$0.paused }.map(\.path)
        watcher = FolderWatcher(paths: paths) { [weak self] _ in Task { await self?.folderChanged() } }
    }

    private func folderChanged() async {
        if syncing { syncAgain = true; return }
        syncing = true
        repeat { syncAgain = false; _ = try? await sync() } while syncAgain
        syncing = false
    }

    /// Nicht lesbare Dateien mit Grund.
    public func problems() throws -> [FileRow] { try store.files().filter { $0.status == .broken || $0.status == .cloudOnly } }

    // MARK: Suche, Tags, Sets

    public func parse(_ text: String) throws -> Rule {
        let sets = catalog.sets
        return try RuleParser.parse(text) { s in Int64(s) ?? sets.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }?.id }
    }

    /// Ändert Tags, Sets oder Einstellungen und bringt danach alles auf den neuen Stand, auch aktive Smart Sets.
    @discardableResult
    public func edit<T: Sendable>(_ work: @Sendable (FontStore) throws -> T) throws -> T {
        let r = try work(store)
        try reloadState()
        try refreshActiveSets()
        return r
    }

    /// Nimmt die letzten Schritte zurück und stellt danach auch den Aktiv-Zustand im System wieder her.
    @discardableResult
    public func undo(count: Int = 1, actor: String? = nil) throws -> [String] {
        let before = try disabledInstalled()
        let undone = try store.undo(count: count, actor: actor)
        let after = try disabledInstalled()
        for p in before.subtracting(after) { try? system.setEnabled(p, true) }
        for p in after.subtracting(before) { try? system.setEnabled(p, false) }
        try reconcile()
        try reloadState()
        try refreshActiveSets()
        return undone.map(\.title)
    }
}
