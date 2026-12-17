import CoreText
import Foundation

public enum ActivationScope: String, Codable, Sendable, Comparable {
    /// bis zum Abmelden
    case session
    /// dauerhaft
    case persistent
    public static func < (a: Self, b: Self) -> Bool { a == .session && b == .persistent }
    var ct: CTFontManagerScope { self == .session ? .session : .persistent }
}

public struct FontSystemError: LocalizedError, Sendable {
    public let code: Int
    public let errorDescription: String?
    public init(code: Int = 0, _ text: String) { self.code = code; errorDescription = text }
}

/// Alles, was die App an der macOS-Schriftverwaltung verändert, läuft über diese Schnittstelle.
public protocol FontSystem: Sendable {
    func scope(of path: String) -> ActivationScope?
    func register(_ path: String, _ scope: ActivationScope) throws
    func unregister(_ path: String, _ scope: ActivationScope) throws
    /// Schaltet installierte und Creative-Cloud-Schriften aus und ein. Die Datei bleibt, wo sie ist.
    func setEnabled(_ path: String, _ enabled: Bool) throws
    /// Pfade aller gerade sichtbaren Schriftdateien
    func activePaths() -> Set<String>
    /// Datei, die macOS für einen PostScript-Namen gerade benutzt
    func activePath(for postScriptName: String) -> String?
    /// Wechselt mit jeder Anmeldung. Damit erkennt die App, dass temporäre Schriften abgelaufen sind.
    func loginSession() -> String
    /// Mehrere Dateien auf einmal. Laufende Programme wie InDesign bekommen dann eine einzige Änderungsmeldung statt einer je Datei.
    /// Ergebnis: Fehler je Pfad, leer wenn alles geklappt hat.
    func register(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError]
    func unregister(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError]
    func setEnabled(_ paths: [String], _ enabled: Bool) -> [String: FontSystemError]
}

extension FontSystem {
    private func each(_ paths: [String], _ work: (String) throws -> Void) -> [String: FontSystemError] {
        var out: [String: FontSystemError] = [:]
        for p in paths {
            do { try work(p) } catch let e as FontSystemError { out[p] = e } catch { out[p] = FontSystemError(error.localizedDescription) }
        }
        return out
    }
    public func register(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] { each(paths) { try register($0, scope) } }
    public func unregister(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] { each(paths) { try unregister($0, scope) } }
    public func setEnabled(_ paths: [String], _ enabled: Bool) -> [String: FontSystemError] { each(paths) { try setEnabled($0, enabled) } }
}

public struct CoreTextFontSystem: FontSystem {
    public init() {}

    private func url(_ p: String) -> CFURL { URL(fileURLWithPath: p) as CFURL }

    private func canonical(_ u: URL) -> String {
        guard let p = realpath(u.path, nil) else { return u.path }
        defer { free(p) }
        return String(cString: p)
    }

    public func scope(of path: String) -> ActivationScope? {
        switch CTFontManagerGetScopeForURL(url(path)) {
        case .session: .session
        case .persistent: .persistent
        default: nil
        }
    }

    private func check(_ ok: Bool, _ e: Unmanaged<CFError>?, ignoring: Set<Int>) throws {
        guard !ok, let err = e?.takeRetainedValue() else { return }
        let code = CFErrorGetCode(err)
        if ignoring.contains(code) { return }
        throw FontSystemError(code: code, CFErrorCopyDescription(err) as String)
    }

    public func register(_ path: String, _ scope: ActivationScope) throws {
        var e: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(url(path), scope.ct, &e)
        try check(ok, e, ignoring: [CTFontManagerError.alreadyRegistered.rawValue])
    }

    public func unregister(_ path: String, _ scope: ActivationScope) throws {
        var e: Unmanaged<CFError>?
        let ok = CTFontManagerUnregisterFontsForURL(url(path), scope.ct, &e)
        try check(ok, e, ignoring: [CTFontManagerError.notRegistered.rawValue])
    }

    /// Ein Aufruf für alle Dateien. Danach je Datei prüfen; was fehlt, wird einzeln wiederholt, damit der Fehlergrund bekannt ist.
    public func register(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] {
        guard paths.count > 1 else { return paths.isEmpty ? [:] : defaultRegister(paths, scope) }
        CTFontManagerRegisterFontURLs(paths.map { URL(fileURLWithPath: $0) } as CFArray, scope.ct, true, nil)
        return defaultRegister(paths.filter { self.scope(of: $0) != scope }, scope)
    }

    public func unregister(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] {
        guard paths.count > 1 else { return paths.isEmpty ? [:] : defaultUnregister(paths, scope) }
        CTFontManagerUnregisterFontURLs(paths.map { URL(fileURLWithPath: $0) } as CFArray, scope.ct, nil)
        return defaultUnregister(paths.filter { self.scope(of: $0) == scope }, scope)
    }

    public func setEnabled(_ paths: [String], _ enabled: Bool) -> [String: FontSystemError] {
        var out: [String: FontSystemError] = [:], all: [CTFontDescriptor] = []
        for p in paths {
            if let d = CTFontManagerCreateFontDescriptorsFromURL(url(p)) as? [CTFontDescriptor], !d.isEmpty { all += d } else { out[p] = FontSystemError("Schrift nicht lesbar") }
        }
        if !all.isEmpty { CTFontManagerEnableFontDescriptors(all as CFArray, enabled) }
        return out
    }

    private func defaultRegister(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] {
        paths.reduce(into: [:]) { out, p in do { try register(p, scope) } catch { out[p] = error as? FontSystemError ?? FontSystemError(error.localizedDescription) } }
    }
    private func defaultUnregister(_ paths: [String], _ scope: ActivationScope) -> [String: FontSystemError] {
        paths.reduce(into: [:]) { out, p in do { try unregister(p, scope) } catch { out[p] = error as? FontSystemError ?? FontSystemError(error.localizedDescription) } }
    }

    public func setEnabled(_ path: String, _ enabled: Bool) throws {
        guard let d = CTFontManagerCreateFontDescriptorsFromURL(url(path)) as? [CTFontDescriptor], !d.isEmpty else {
            throw FontSystemError("Schrift nicht lesbar")
        }
        CTFontManagerEnableFontDescriptors(d as CFArray, enabled)
    }

    public func activePaths() -> Set<String> {
        Set((CTFontManagerCopyAvailableFontURLs() as? [URL] ?? []).map(canonical))
    }

    public func activePath(for name: String) -> String? {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        guard let m = CTFontDescriptorCreateMatchingFontDescriptor(d, [kCTFontNameAttribute] as NSSet as CFSet),
              CTFontDescriptorCopyAttribute(m, kCTFontNameAttribute) as? String == name,
              let u = CTFontDescriptorCopyAttribute(m, kCTFontURLAttribute) as? URL else { return nil }
        return canonical(u)
    }

    public func loginSession() -> String {
        var id = SecuritySessionId(), attr = SessionAttributeBits()
        SessionGetInfo(callerSecuritySession, &id, &attr)
        var boot = timeval(), size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        return "\(boot.tv_sec)-\(id)"
    }
}
