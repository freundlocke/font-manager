import Darwin
import Foundation

public struct BridgeError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ s: String) { errorDescription = s }
}

private func address(_ path: String) throws -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { throw BridgeError("Pfad für den Socket zu lang: \(path)") }
    withUnsafeMutableBytes(of: &a.sun_path) { p in for (i, b) in bytes.enumerated() { p[i] = b } }
    return a
}

private func withAddress<T>(_ path: String, _ f: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
    var a = try address(path)
    return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
}

/// Liest bis zum Zeilenende. Gibt nil zurück, wenn die Gegenseite geschlossen hat.
private func readLine(_ fd: Int32, _ buffer: inout [UInt8]) -> Data? {
    while true {
        if let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<nl])
            buffer.removeSubrange(...nl)
            return line
        }
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &chunk, chunk.count)
        if n <= 0 { return nil }
        buffer += chunk[..<n]
    }
}

private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    var d = data
    d.append(10)
    return d.withUnsafeBytes { p in
        var off = 0
        while off < p.count {
            let n = write(fd, p.baseAddress! + off, p.count - off)
            if n <= 0 { return false }
            off += n
        }
        return true
    }
}

private func isSocket(_ p: String) -> Bool {
    var st = stat()
    return lstat(p, &st) == 0 && st.st_mode & S_IFMT == S_IFSOCK
}

/// Socket in der App. Nimmt nur Verbindungen desselben Benutzers an.
public final class BridgeServer: @unchecked Sendable {
    public typealias Handler = @Sendable (FontBridge.Request) async -> FontBridge.Response
    private let fd: Int32
    public let path: String
    private let handler: Handler

    public init(path: String = FontBridge.socketPath, handler: @escaping Handler) throws {
        self.path = path
        self.handler = handler
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: path) {
            // Läuft schon eine Instanz, bleibt ihr Socket unangetastet
            if (try? BridgeClient.connect(path)).map({ close($0); return true }) ?? false { throw BridgeError("Eine andere Instanz bedient bereits \(path)") }
            if isSocket(path) { unlink(path) } else { throw BridgeError("\(path) ist keine Socket-Datei, bleibt unangetastet") }
        }
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw BridgeError("Socket nicht möglich") }
        let old = umask(0o077)
        defer { umask(old) }
        guard try withAddress(path, { bind(fd, $0, $1) }) == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw BridgeError("Socket nicht möglich: \(String(cString: strerror(errno)))")
        }
        chmod(path, 0o600)
        let t = Thread { [self] in acceptLoop() }
        t.name = "fontmanager.bridge"
        t.start()
    }

    public func stop() { shutdown(fd, SHUT_RDWR); close(fd); if isSocket(path) { unlink(path) } }

    private func acceptLoop() {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { if errno == EINTR { continue } else { return } }
            var uid = uid_t(), gid = gid_t()
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); continue }
            let t = Thread { [self] in serve(c) }
            t.start()
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        var buffer: [UInt8] = []
        while let line = readLine(c, &buffer) {
            let response: FontBridge.Response
            if let req = try? JSONDecoder().decode(FontBridge.Request.self, from: line) {
                let box = Box(), done = DispatchSemaphore(value: 0), h = handler
                Task.detached { box.value = await h(req); done.signal() }
                done.wait()
                response = box.value ?? .init(ok: false, text: "Keine Antwort")
            } else {
                response = .init(ok: false, text: "Anfrage nicht lesbar")
            }
            guard let data = try? JSONEncoder().encode(response), writeAll(c, data) else { return }
        }
    }

    private final class Box: @unchecked Sendable { var value: FontBridge.Response? }
}

/// Gegenstück im Hilfsprogramm und in den Tests.
public final class BridgeClient: @unchecked Sendable {
    private var fd: Int32 = -1
    private var buffer: [UInt8] = []
    private let lock = NSLock()
    public let path: String

    public init(path: String = FontBridge.socketPath) { self.path = path }
    deinit { if fd >= 0 { close(fd) } }

    static func connect(_ path: String) throws -> Int32 {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw BridgeError("Socket nicht möglich") }
        guard try withAddress(path, { Darwin.connect(s, $0, $1) }) == 0 else {
            close(s)
            throw BridgeError("Font-Manager antwortet nicht (\(path))")
        }
        return s
    }

    public var isReachable: Bool { (try? Self.connect(path)).map { close($0); return true } ?? false }

    /// Schickt eine Anfrage. Bricht die Verbindung ab, wird einmal neu verbunden.
    public func send(_ req: FontBridge.Request) throws -> FontBridge.Response {
        try lock.withLock {
            let data = try JSONEncoder().encode(req)
            for attempt in 0..<2 {
                if fd < 0 { fd = try Self.connect(path); buffer = [] }
                if writeAll(fd, data), let line = readLine(fd, &buffer) {
                    return try JSONDecoder().decode(FontBridge.Response.self, from: line)
                }
                close(fd); fd = -1
                if attempt == 1 { break }
            }
            throw BridgeError("Verbindung zum Font-Manager unterbrochen")
        }
    }
}
