import FTPCore
import SwiftUI

// The Command Line Tools lack the plug-in for the new @State macro. The property wrapper behind it still works.
typealias UIState = SwiftUI.State

@MainActor @Observable
final class AppModel {
    private(set) var servers: [Server] = []
    var selection: UUID?
    var editing: Server?
    var removing: Server?
    var showsClaudeHelp = false
    /// The double view: this Mac next to the server. Off until the user wants it, then remembered.
    var showsMac = UserDefaults.standard.bool(forKey: "doubleView") { didSet { UserDefaults.standard.set(showsMac, forKey: "doubleView") } }
    let mac = MacFolder()
    /// Observed here, so that everything on screen is written anew.
    var language = Language.choice { didSet { Language.choice = language } }
    var problem: String?
    private var browsers: [UUID: Browser] = [:]
    let transfers = TransferCenter()

    init() {
        do { servers = try Storage.loadServers() } catch {
            problem = L("The server list cannot be read: \(error.localizedDescription)", "Die Serverliste ist nicht lesbar: \(error.localizedDescription)")
        }
    }

    var browser: Browser? {
        guard let server = servers.first(where: { $0.id == selection }) else { return nil }
        if let existing = browsers[server.id] { return existing }
        let new = Browser(server: server, app: self)
        browsers[server.id] = new
        return new
    }

    func isConnected(_ server: Server) -> Bool { browsers[server.id]?.state == .ready }

    /// `password` nil: leave the saved one alone. Empty: remove it.
    func save(_ server: Server, password: String?) {
        perform {
            var list = servers
            if let index = list.firstIndex(where: { $0.id == server.id }) { list[index] = server } else { list.append(server) }
            list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            try Storage.saveServers(list)
            if let password {
                if password.isEmpty { try Passwords.delete(server.id) } else { try Passwords.save(password, for: server) }
            }
            servers = list
            browsers.removeValue(forKey: server.id)?.disconnect()
            selection = server.id
        }
    }

    /// Changes one detail without dropping the connection.
    func update(_ server: Server) {
        perform {
            let list = servers.map { $0.id == server.id ? server : $0 }
            try Storage.saveServers(list)
            servers = list
        }
    }

    func remove(_ server: Server) {
        perform {
            let list = servers.filter { $0.id != server.id }
            try Storage.saveServers(list)
            servers = list
            browsers.removeValue(forKey: server.id)?.disconnect()
            if selection == server.id { selection = nil }
            try Passwords.delete(server.id)
        }
    }

    func disconnect(_ server: Server) {
        browsers.removeValue(forKey: server.id)?.disconnect()
        if selection == server.id { selection = nil }
    }

    /// A new server gets a colour no other server has yet.
    func newServer() -> Server {
        var server = Server()
        let used = Set(servers.map(\.shownColor))
        server.color = ServerColor.allCases.first { !used.contains($0) } ?? ServerColor.allCases.randomElement()
        return server
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}

/// A blocking session on its own queue. The app opens one for browsing and one for transfers per server.
final class Lane: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ftp-tool.lane")
    private let lock = NSLock()
    private var session: RemoteSession?
    private var isClosed = false
    private let waits: [TimeInterval]

    init(waits: [TimeInterval] = Sessions.quick) { self.waits = waits }

    /// Runs `work` on the queue. Connects first when needed.
    func run<T: Sendable>(_ server: Server, _ password: String?,
                          _ work: @escaping @Sendable (RemoteSession) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    let current = try open(server, password)
                    continuation.resume(returning: try work(current))
                } catch {
                    if (error as? FTPError)?.breaksSession == true { drop() }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func open(_ server: Server, _ password: String?) throws -> RemoteSession {
        if lock.withLock({ isClosed }) { throw FTPError.cancelled }
        if let session = lock.withLock({ session }) { return session }
        let new = try Sessions.steady(for: server, password: password, waits: waits)
        _ = try new.connect()
        lock.withLock { session = new }
        return new
    }

    func drop() { lock.withLock { session?.close(); session = nil } }

    func close() { lock.withLock { isClosed = true; session?.close(); session = nil } }
}

struct SortOrder: Equatable {
    enum Key { case name, size, date }
    var key = Key.name
    var isAscending = true

    mutating func choose(_ new: Key) {
        if key == new { isAscending.toggle() } else { key = new; isAscending = new == .name }
    }

    /// Folders first.
    func sorted(_ items: [RemoteItem]) -> [RemoteItem] {
        let up = isAscending
        func names(_ a: RemoteItem, _ b: RemoteItem) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return items.sorted { a, b in
            if a.opensAsFolder != b.opensAsFolder { return a.opensAsFolder }
            switch key {
            case .size where a.size != b.size: return up ? a.size < b.size : a.size > b.size
            case .date where a.modified != b.modified:
                let x = a.modified ?? .distantPast, y = b.modified ?? .distantPast
                return up ? x < y : x > y
            case .name: return up ? names(a, b) : names(b, a)
            default: return names(a, b)
            }
        }
    }
}

@MainActor @Observable
final class Browser {
    enum State: Equatable { case idle, connecting, ready, failed(String) }

    struct Upload: Identifiable {
        let id = UUID()
        var urls: [URL]
        var folder: String
        var conflicts: [String]
        /// Folder with files Photos handed over; removed after the upload.
        var temporary: URL?
    }

    let server: Server
    private(set) var state = State.idle
    private(set) var path = "/"
    private(set) var items: [RemoteItem] = []
    private(set) var isLoading = false
    private var history: [String] = []
    var selection: Set<String> = []
    var search = ""
    var order = SortOrder()

    // Questions for the user.
    var isDropTarget = false
    var asksPassword = false
    var hostKey: HostKey?
    var certificate: CertificateInfo?
    var pendingUpload: Upload?
    var deleting: [RemoteItem] = []
    var renaming: RemoteItem?
    var asksFolderName = false
    var problem: String?
    var preview: URL?

    private unowned let app: AppModel
    private let lane = Lane()
    private(set) var password: String?
    private var pin: String?

    init(server: Server, app: AppModel) {
        self.server = server
        self.app = app
        pin = server.certificatePin
    }

    /// The server with the certificate the user may have accepted since.
    var current: Server { var s = server; s.certificatePin = pin; return s }

    var visible: [RemoteItem] {
        search.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    var selected: [RemoteItem] { items.filter { selection.contains($0.id) } }
    var canGoBack: Bool { !history.isEmpty }

    // MARK: Connection

    func connect(password typed: String? = nil) async {
        guard state != .connecting else { return }
        state = .connecting
        do {
            if let typed { password = typed } else if password == nil { password = try Passwords.load(server.id) }
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        if password == nil, server.keyPath.isEmpty, !server.user.isEmpty {
            state = .idle
            asksPassword = true
            return
        }
        do {
            let start = server.startPath, secret = password
            let (folder, list) = try await lane.run(current, secret) { session -> (String, [RemoteItem]) in
                let base = session.home
                let folder = start.isEmpty ? base : RemotePath.normalize(start, base: base)
                return (folder, try session.list(folder))
            }
            path = folder
            show(list)
            state = .ready
        } catch FTPError.unknownHostKey(let key) {
            state = .idle
            hostKey = key
        } catch FTPError.untrustedCertificate(let info) {
            state = .idle
            certificate = info
        } catch FTPError.signInFailed {
            password = nil
            state = .failed(FTPError.signInFailed.localizedDescription)
        } catch FTPError.connection(let why) {
            state = .failed(why)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func trust(_ key: HostKey) async {
        do { try KnownHosts.trust(key, for: server) } catch { problem = error.localizedDescription; return }
        await connect()
    }

    func trust(_ info: CertificateInfo) async {
        pin = info.pin
        app.update(current)
        await connect()
    }

    func disconnect() { lane.close() }

    // MARK: Folders

    private func show(_ list: [RemoteItem]) {
        items = list
        selection.formIntersection(list.map(\.id))
    }

    func go(to folder: String, remember: Bool = true) async {
        let old = path
        guard await load(folder), remember, old != folder else { return }
        history.append(old)
    }

    func back() async {
        guard let last = history.popLast() else { return }
        await go(to: last, remember: false)
    }

    func reload() async { _ = await load(path) }

    private func load(_ folder: String) async -> Bool {
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await reading { try $0.list(folder) }
            if folder != path { search = ""; selection = [] }
            path = folder
            show(list)
            return true
        } catch {
            if error as? FTPError != .cancelled { problem = error.localizedDescription }
            return false
        }
    }

    /// Servers hang up on idle clients. Reading again on a new connection is harmless, so do it once without asking.
    private func reading<T: Sendable>(_ work: @escaping @Sendable (RemoteSession) throws -> T) async throws -> T {
        do { return try await lane.run(current, password, work) } catch let error as FTPError where error.breaksSession {
            return try await lane.run(current, password, work)
        }
    }

    private func changing(_ work: @escaping @Sendable (RemoteSession) throws -> Void) async {
        let folder = path
        do {
            // Find a dead connection before the change, not in the middle of it.
            _ = try await reading { try $0.info(folder) }
            try await lane.run(current, password, work)
        } catch { problem = error.localizedDescription }
        await reload()
    }

    func open(_ item: RemoteItem) async {
        if item.opensAsFolder { await go(to: item.path) } else { await showPreview(item) }
    }

    func makeFolder(_ name: String) async {
        let name = name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
        guard RemotePath.isSafeName(name) else { problem = L("This name does not work.", "Dieser Name geht nicht."); return }
        let target = RemotePath.join(path, name)
        await changing { session in
            if try session.info(target) != nil { throw FTPError.exists(name) }
            try session.makeFolder(target)
        }
    }

    func rename(_ item: RemoteItem, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
        guard name != item.name else { return }
        guard RemotePath.isSafeName(name) else { problem = L("This name does not work.", "Dieser Name geht nicht."); return }
        let target = RemotePath.join(RemotePath.parent(item.path), name)
        await changing { try $0.move(item.path, to: target) }
    }

    func delete(_ list: [RemoteItem]) async {
        isLoading = true
        await changing { session in for item in list { try session.deleteTree(item) } }
    }

    func showPreview(_ item: RemoteItem) async {
        guard item.kind != .folder else { return }
        guard item.size < 200_000_000 else { problem = L("The file is too big for a preview. Please download it.", "Die Datei ist zu groß für eine Vorschau. Bitte herunterladen."); return }
        isLoading = true
        defer { isLoading = false }
        let folder = FileManager.default.temporaryDirectory.appending(path: "ftp-tool-vorschau-\(UUID().uuidString)")
        let target = folder.appending(path: item.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: target.path, contents: nil)
            try await reading { try $0.download(item.path, into: target) { _ in true } }
            preview = target
        } catch { problem = error.localizedDescription }
    }

    // MARK: Transfers

    func upload(_ urls: [URL], to folder: String? = nil, temporary: URL? = nil) async {
        let folder = folder ?? path
        do {
            let existing = Set(try await reading { try $0.list(folder) }.map(\.name))
            let upload = Upload(urls: urls, folder: folder,
                                conflicts: urls.map(Transfer.remoteName).filter(existing.contains), temporary: temporary)
            if upload.conflicts.isEmpty { start(upload, .skip) } else { pendingUpload = upload }
        } catch { problem = error.localizedDescription }
    }

    func start(_ upload: Upload, _ rule: ConflictRule) {
        app.transfers.upload(upload, rule, for: self)
    }

    func discard(_ upload: Upload) {
        if let folder = upload.temporary { try? FileManager.default.removeItem(at: folder) }
    }

    func download(_ list: [RemoteItem], to folder: URL) {
        app.transfers.download(list, to: folder, for: self)
    }

    func dragOut(_ item: RemoteItem, to target: URL) async throws {
        try await app.transfers.dragOut(item, to: target, for: self)
    }
}
