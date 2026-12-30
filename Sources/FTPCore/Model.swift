import Foundation

public enum TransferProtocol: String, Codable, CaseIterable, Sendable {
    case sftp, ftps, ftpsImplicit, ftp

    public var title: String {
        switch self {
        case .sftp: "SFTP"
        case .ftps: "FTPS"
        case .ftpsImplicit: L("FTPS (implicit)", "FTPS (implizit)")
        case .ftp: L("FTP (not encrypted)", "FTP (unverschlüsselt)")
        }
    }

    public var defaultPort: Int {
        switch self {
        case .sftp: 22
        case .ftps, .ftp: 21
        case .ftpsImplicit: 990
        }
    }
}

/// What Claude may do on a server through MCP. Every level includes the ones before it.
public enum ClaudeAccess: Int, Codable, CaseIterable, Comparable, Sendable {
    case off = 0, read = 1, upload = 2, full = 3

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var title: String {
        switch self {
        case .off: L("No access", "Kein Zugriff")
        case .read: L("Read only", "Nur lesen")
        case .upload: L("Read and upload", "Lesen und hochladen")
        case .full: L("Everything, including move and delete", "Alles, auch verschieben und löschen")
        }
    }
}

public struct Server: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name = ""
    public var proto = TransferProtocol.sftp
    public var host = ""
    public var port = 22
    public var user = ""
    /// Private key file for SFTP. Empty means: sign in with the password.
    public var keyPath = ""
    /// Folder to open first. Empty means: whatever the server opens.
    public var startPath = ""
    public var claude = ClaudeAccess.off
    /// Colour in the app. Missing in the file means: derived from the id.
    public var color: ServerColor?
    /// Set once the user accepted a certificate that macOS does not trust ("sha256//…").
    public var certificatePin: String?

    public init() {}

    public var shownColor: ServerColor {
        color ?? ServerColor.allCases[Int(id.uuid.15) % ServerColor.allCases.count]
    }

    public var displayName: String { name.isEmpty ? host : name }
}

public enum ServerColor: String, Codable, CaseIterable, Sendable {
    case green, teal, pink, violet, orange, blue
}

public struct RemoteItem: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case file, folder, link, other }

    public var name: String
    public var path: String
    public var kind: Kind
    /// A link that points to a folder can be opened, but is deleted like a file.
    public var opensAsFolder: Bool
    public var size: Int64
    public var modified: Date?
    public var permissions: UInt32?

    public var id: String { path }

    public init(name: String, path: String, kind: Kind, opensAsFolder: Bool? = nil,
                size: Int64 = 0, modified: Date? = nil, permissions: UInt32? = nil) {
        self.name = name
        self.path = path
        self.kind = kind
        self.opensAsFolder = opensAsFolder ?? (kind == .folder)
        self.size = size
        self.modified = modified
        self.permissions = permissions
    }
}

public struct HostKey: Equatable, Sendable {
    public var type: String
    public var base64: String
    public var fingerprint: String
}

public struct CertificateInfo: Equatable, Sendable {
    public var subject: String
    public var fingerprint: String
    public var pin: String
}

public enum FTPError: Error, Equatable, LocalizedError {
    case unknownHostKey(HostKey)
    case changedHostKey
    case untrustedCertificate(CertificateInfo)
    case changedCertificate
    case signInFailed
    case notFound(String)
    case exists(String)
    case denied(String)
    case connection(String)
    case server(String)
    case local(String)
    case cancelled

    /// The connection is gone, a new attempt needs a new session.
    public var breaksSession: Bool {
        if case .connection = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .unknownHostKey: L("This server is not confirmed yet. Open it in \(Brand.name) first and check its key.", "Dieser Server ist noch nicht bestätigt. Bitte zuerst in \(Brand.name) öffnen und den Schlüssel prüfen.")
        case .changedHostKey: L("The server’s key has changed. This can be normal after a server move, but it can also be an attack. Please ask your web host. You can forget the old key in the server settings.", "Der Schlüssel des Servers hat sich geändert. Das kann nach einem Serverumzug normal sein, kann aber auch ein Angriff sein. Bitte beim Anbieter nachfragen. In den Server-Einstellungen lässt sich der alte Schlüssel vergessen.")
        case .untrustedCertificate: L("The server’s certificate is not valid. Open the server in \(Brand.name) first and check it.", "Das Zertifikat des Servers ist nicht gültig. Bitte zuerst in \(Brand.name) öffnen und prüfen.")
        case .changedCertificate: L("The server’s confirmed certificate has changed. You can forget the old one in the server settings.", "Das bestätigte Zertifikat des Servers hat sich geändert. In den Server-Einstellungen lässt sich das alte Zertifikat vergessen.")
        case .signInFailed: L("Login refused. Please check user and password.", "Anmeldung abgelehnt. Bitte Benutzername und Passwort prüfen.")
        case .notFound(let what): L("Not found: \(what)", "Nicht gefunden: \(what)")
        case .exists(let what): L("Already exists: \(what)", "Gibt es schon: \(what)")
        case .denied(let what): L("No permission: \(what)", "Keine Berechtigung: \(what)")
        case .connection(let why): L("No connection: \(why)", "Keine Verbindung: \(why)")
        case .server(let why): L("The server says: \(why)", "Der Server meldet: \(why)")
        case .local(let why): why
        case .cancelled: L("Cancelled.", "Abgebrochen.")
        }
    }
}

public enum RemotePath {
    public static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    public static func parent(_ path: String) -> String {
        let parts = path.split(separator: "/").dropLast()
        return "/" + parts.joined(separator: "/")
    }

    public static func name(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }

    /// Absolute, without "." and "..". Relative paths start at `base`.
    public static func normalize(_ path: String, base: String) -> String {
        let full = path.hasPrefix("/") ? path : join(base, path)
        var out: [Substring] = []
        for part in full.split(separator: "/") where part != "." {
            if part == ".." { _ = out.popLast() } else { out.append(part) }
        }
        return "/" + out.joined(separator: "/")
    }

    /// Names come from the server. A hostile server must not be able to write outside the chosen folder.
    public static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
            && !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}
