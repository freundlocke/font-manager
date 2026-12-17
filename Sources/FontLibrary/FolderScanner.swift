import CryptoKit
import Foundation

public enum FolderScanner {
    public struct Listing: Sendable {
        public var files: [ScannedFile] = []
        public var errors: [String: String] = [:]
    }

    /// Alle Schriftdateien unterhalb eines Ordners. Links werden aufgelöst, jede Datei und jeder Ordner zählt nur einmal.
    public static func list(_ root: URL, includeHidden: Bool = false) -> Listing {
        var out = Listing()
        var seenFolders = Set<String>(), seenFiles = Set<String>()
        var stack = [root.path]
        let fm = FileManager.default
        while let dir = stack.popLast() {
            var info = stat()
            guard stat(dir, &info) == 0 else { out.errors[dir] = String(cString: strerror(errno)); continue }
            guard seenFolders.insert("\(info.st_dev):\(info.st_ino)").inserted else { continue }
            let names: [String]
            do { names = try fm.contentsOfDirectory(atPath: dir) } catch {
                out.errors[dir] = error.localizedDescription
                continue
            }
            for name in names where includeHidden || !name.hasPrefix(".") {
                let path = dir + "/" + name
                var link = stat()
                guard lstat(path, &link) == 0 else { continue }
                let isLink = link.st_mode & S_IFMT == S_IFLNK
                var target = link
                if isLink, stat(path, &target) != 0 { continue }
                if target.st_mode & S_IFMT == S_IFDIR { stack.append(path); continue }
                guard target.st_mode & S_IFMT == S_IFREG,
                      FontFormat(pathExtension: (name as NSString).pathExtension) != nil,
                      let real = canonicalPath(path), seenFiles.insert(real).inserted else { continue }
                out.files.append(ScannedFile(
                    path: real, size: target.st_size,
                    modified: Int64(target.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(target.st_mtimespec.tv_nsec),
                    inode: Int64(bitPattern: target.st_ino),
                    isCloudOnly: target.st_flags & UInt32(SF_DATALESS) != 0))
            }
        }
        out.files.sort { $0.path < $1.path }
        return out
    }

    public static func canonicalPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    public static func sha256(_ path: String) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Liest Prüfsumme und Schnitte. Fehler bei einer Datei werden vermerkt und brechen nichts ab (Regel R4).
    public static func index(_ files: [ScannedFile], progress: (@Sendable (Int) -> Void)? = nil) -> [IndexedFile] {
        let box = ResultBox(count: files.count)
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            autoreleasepool {
                let done = box.set(i, indexOne(files[i]))
                if done % 250 == 0 { progress?(done) }
            }
        }
        return box.values
    }

    public static func indexOne(_ f: ScannedFile) -> IndexedFile {
        let url = URL(fileURLWithPath: f.path)
        let format = FontFormat(pathExtension: url.pathExtension) ?? .ttf
        if f.isCloudOnly {
            return IndexedFile(file: f, format: format, status: .cloudOnly, sha256: nil, error: "nur in der Cloud", faces: [])
        }
        var hash: String?
        do {
            hash = try sha256(f.path)
            let faces = try FaceReader.read(url)
            return IndexedFile(file: f, format: format, status: .ok, sha256: hash, error: nil, faces: faces)
        } catch let e as FaceReader.Unreadable {
            return IndexedFile(file: f, format: format, status: .broken, sha256: hash, error: e.reason, faces: [])
        } catch {
            return IndexedFile(file: f, format: format, status: .broken, sha256: hash, error: error.localizedDescription, faces: [])
        }
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [IndexedFile?]
        private var done = 0
        init(count: Int) { items = Array(repeating: nil, count: count) }
        func set(_ i: Int, _ v: IndexedFile) -> Int { lock.withLock { items[i] = v; done += 1; return done } }
        var values: [IndexedFile] { items.compactMap { $0 } }
    }
}
