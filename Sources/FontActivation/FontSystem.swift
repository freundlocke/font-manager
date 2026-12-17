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
