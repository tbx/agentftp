import Foundation

/// Called with the bytes moved so far for the current file. Return false to cancel.
public typealias ProgressHandler = (Int64) -> Bool

/// One connection to one server. All calls block and must come from one thread at a time.
public protocol RemoteSession: AnyObject {
    /// Opens the connection and returns the folder the server starts in.
    func connect() throws -> String
    /// The same folder, once connected.
    var home: String { get }
    /// The temporary file a broken connection left on the server, when there is one.
    var unfinished: String? { get }
    func list(_ folder: String) throws -> [RemoteItem]
    /// Like `list`, but certain to show links as links. Deleting relies on it.
    func listShowingLinks(_ folder: String) throws -> [RemoteItem]
    /// nil when there is nothing at this path.
    func info(_ path: String) throws -> RemoteItem?
    func makeFolder(_ path: String) throws
    /// Fails when `to` exists.
    func move(_ from: String, to: String) throws
    func deleteFile(_ path: String) throws
    func deleteEmptyFolder(_ path: String) throws
    /// Writes to a temporary name first, so a broken transfer never leaves half a file at `path`.
    func upload(_ local: URL, to path: String, replacing: RemoteItem?, progress: @escaping ProgressHandler) throws
    /// Writes into an existing, empty local file.
    func download(_ path: String, into local: URL, progress: @escaping ProgressHandler) throws
    func close()
}

public enum Sessions {
    /// For transfers: patient, up to about a minute, for example while the Wi-Fi is gone.
    public static let patient: [TimeInterval] = [0, 2, 5, 10, 20, 30]
    /// For browsing: one quick new attempt, because servers hang up on idle connections.
    public static let quick: [TimeInterval] = [0]

    public static func steady(for server: Server, password: String?, waits: [TimeInterval]) throws -> RemoteSession {
        try SteadySession(waits: waits) { try make(for: server, password: password) }
    }

    public static func make(for server: Server, password: String?) throws -> RemoteSession {
        let host = server.host
        let badHost = host.isEmpty || host.hasPrefix("-")
            || host.unicodeScalars.contains { !(CharacterSet.alphanumerics.contains($0) || ".-_:".unicodeScalars.contains($0)) }
        guard !badHost else { throw FTPError.local(L("The server address is not valid.", "Die Server-Adresse ist ungültig.")) }
        guard (1...65535).contains(server.port) else { throw FTPError.local(L("The port is not valid.", "Der Port ist ungültig.")) }
        guard !server.user.unicodeScalars.contains(where: { $0.value < 32 }), !server.user.hasPrefix("-") else {
            throw FTPError.local(L("The user name is not valid.", "Der Benutzername ist ungültig."))
        }
        return server.proto == .sftp
            ? SFTPSession(server: server, password: password)
            : FTPSession(server: server, password: password ?? "")
    }
}

extension RemoteSession {
    public func listShowingLinks(_ folder: String) throws -> [RemoteItem] { try list(folder) }

    /// Deletes a file, a link or a folder with everything in it. Never follows links.
    public func deleteTree(_ item: RemoteItem, isCancelled: () -> Bool = { false }) throws {
        guard item.path != "/" else { throw FTPError.denied("/") }
        guard item.kind == .folder else { return try deleteFile(item.path) }
        guard let checked = try listShowingLinks(RemotePath.parent(item.path)).first(where: { $0.path == item.path }) else {
            throw FTPError.notFound(item.path)
        }
        try deleteChecked(checked, isCancelled: isCancelled)
    }

    private func deleteChecked(_ item: RemoteItem, isCancelled: () -> Bool) throws {
        if isCancelled() { throw FTPError.cancelled }
        guard item.kind == .folder else { return try deleteFile(item.path) }
        for child in try listShowingLinks(item.path) { try deleteChecked(child, isCancelled: isCancelled) }
        try deleteEmptyFolder(item.path)
    }

    func temporaryPath(for path: String) -> String {
        RemotePath.join(RemotePath.parent(path), ".\(Brand.id)-\(UUID().uuidString.prefix(8)).part")
    }
}
