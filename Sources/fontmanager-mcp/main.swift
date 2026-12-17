import FontBridge
import Foundation
import MCP

// Hilfsprogramm, das Claude startet. Es hat keinen eigenen Zugriff auf Datenbank oder Schriften,
// sondern reicht jeden Aufruf über den lokalen Socket an die App weiter (F12).
// Standardausgabe gehört dem MCP-Protokoll, Meldungen gehen nur nach stderr.

func log(_ s: String) { FileHandle.standardError.write(Data(("fontmanager-mcp: " + s + "\n").utf8)) }

let session = String(UUID().uuidString.prefix(8)).lowercased()
let client = BridgeClient()

/// Startet die App im Hintergrund, wenn sie nicht läuft, und wartet bis zu 20 Sekunden auf den Socket.
func ensureApp() -> Bool {
    if client.isReachable { return true }
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard bundle.pathExtension == "app" else { log("App nicht gefunden neben \(exe.path)"); return false }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    var args = ["-g", "-a", bundle.path]
    // Eine Test-Datenbank gilt auch für die gestartete App, sonst spräche Claude mit der falschen Bibliothek.
    // Dafür braucht es eine eigene Instanz (-n); ohne -n holt macOS nur die laufende App nach vorn.
    for k in ["FONTMANAGER_DB", "FONTMANAGER_SOCKET"] { if let v = ProcessInfo.processInfo.environment[k] { args += ["-n", "--env", "\(k)=\(v)"] } }
    p.arguments = args
    do { try p.run(); p.waitUntilExit() } catch { log("Start fehlgeschlagen: \(error)"); return false }
    for _ in 0..<80 {
        if client.isReachable { return true }
        Thread.sleep(forTimeInterval: 0.25)
    }
    return false
}

func value<T: Codable, U: Codable>(_ x: T, as: U.Type) throws -> U { try JSONDecoder().decode(U.self, from: JSONEncoder().encode(x)) }

let server = Server(name: "fontmanager", version: "0.2.0", instructions: FontBridge.instructions, capabilities: .init(tools: .init(listChanged: false)))

await server.withMethodHandler(ListTools.self) { _ in
    .init(tools: try FontBridge.tools.map { t in
        Tool(name: t.name, description: t.description, inputSchema: try value(t.schema, as: Value.self),
             annotations: .init(readOnlyHint: t.readOnly, destructiveHint: false, openWorldHint: false))
    })
}

await server.withMethodHandler(CallTool.self) { params in
    let args = try value(params.arguments ?? [:], as: JSONValue.self)
    let req = FontBridge.Request(session: session, tool: params.name, arguments: args)
    let r: FontBridge.Response
    do {
        // Der Socket blockiert; eine Bestätigung in der App kann dauern
        r = try await Task.detached { () throws -> FontBridge.Response in
            guard ensureApp() else { throw BridgeError("Der Font-Manager läuft nicht und ließ sich nicht starten.") }
            return try client.send(req)
        }.value
    } catch {
        return .init(content: [.text(text: error.localizedDescription, annotations: nil, _meta: nil)], isError: true)
    }
    return .init(content: [.text(text: r.text, annotations: nil, _meta: nil)], isError: !r.ok)
}

try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
