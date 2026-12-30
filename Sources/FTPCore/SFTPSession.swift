import Foundation

/// SFTP version 3, spoken through the ssh that ships with macOS.
/// ssh does the encryption, the key check and the sign-in; this class only moves files.
final class SFTPSession: RemoteSession {
    private let server: Server
    private let password: String?
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = ErrorText()
    private(set) var home = "/"
    private(set) var unfinished: String?
    private var askPass: AskPass?
    private var nextID: UInt32 = 0
    private var earlyReplies: [UInt32: Packet] = [:]
    private var canReplaceByRename = false

    private static let chunk = 32 * 1024
    private static let window = 48

    init(server: Server, password: String?) {
        self.server = server
        self.password = password
    }

    deinit { close() }

    func close() {
        if process.isRunning { process.terminate() }
    }

    // MARK: Connection

    func connect() throws -> String {
        signal(SIGPIPE, SIG_IGN)
        var options = [
            "UserKnownHostsFile=\"\(Storage.knownHostsFile.path)\"", "GlobalKnownHostsFile=/dev/null",
            "StrictHostKeyChecking=yes", "UpdateHostKeys=no", "CheckHostIP=no",
            "ConnectTimeout=15", "ServerAliveInterval=15", "ServerAliveCountMax=3",
            "NumberOfPasswordPrompts=1", "ForwardAgent=no", "ClearAllForwardings=yes",
        ]
        var arguments = ["-F", "/dev/null", "-T", "-p", String(server.port)]
        if server.keyPath.isEmpty {
            options += ["PubkeyAuthentication=no", "PreferredAuthentications=password,keyboard-interactive"]
        } else {
            let key = (server.keyPath as NSString).expandingTildeInPath
            guard FileManager.default.isReadableFile(atPath: key) else {
                throw FTPError.local(L("The key file cannot be read: \(server.keyPath)", "Die Schlüsseldatei ist nicht lesbar: \(server.keyPath)"))
            }
            options += ["IdentitiesOnly=yes", "PreferredAuthentications=publickey"]
            arguments += ["-i", key]
        }
        for option in options { arguments += ["-o", option] }
        if !server.user.isEmpty { arguments += ["-l", server.user] }
        arguments += ["-s", "--", server.host, "sftp"]

        let askPass = try AskPass(password: password ?? "")
        self.askPass = askPass
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment
            .merging(askPass.environment) { _, new in new }
            .merging(["LC_ALL": "C"]) { _, new in new }
        process.standardInput = input
        process.standardOutput = output
        let errorPipe = Pipe()
        process.standardError = errorPipe
        do { try process.run() } catch { throw FTPError.connection(error.localizedDescription) }
        errors.collect(from: errorPipe.fileHandleForReading)

        do {
            var hello = Packet(type: 1)
            hello.put(UInt32(3))
            try send(hello)
            var reply = try receive()
            guard reply.type == 2 else { throw FTPError.connection(L("Unexpected answer from the server.", "Unerwartete Antwort des Servers.")) }
            _ = try reply.uint32()
            while !reply.atEnd {
                let name = try reply.string()
                _ = try reply.data()
                if name == "posix-rename@openssh.com" { canReplaceByRename = true }
            }
        } catch {
            throw try signInProblem()
        }
        self.askPass = nil
        home = try realPath(".")
        return home
    }

    /// ssh explains failed connections only as text on its error output.
    private func signInProblem() throws -> FTPError {
        process.waitUntilExit()
        let text = errors.finalText()
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") { return .changedHostKey }
        if text.contains("host key is known for") || text.contains("Host key verification failed") {
            return .unknownHostKey(try KnownHosts.scan(host: server.host, port: server.port))
        }
        if text.contains("Permission denied") || text.contains("Too many authentication failures") { return .signInFailed }
        if text.contains("Could not resolve hostname") { return .connection(L("The address \(server.host) was not found.", "Die Adresse \(server.host) wurde nicht gefunden.")) }
        if text.contains("Connection refused") { return .connection(L("The server does not accept connections on port \(server.port).", "Der Server nimmt auf Port \(server.port) keine Verbindung an.")) }
        if text.contains("timed out") { return .connection(L("The server does not answer.", "Der Server antwortet nicht.")) }
        if text.contains("subsystem request failed") { return .connection(L("The server does not offer SFTP.", "Der Server bietet kein SFTP an.")) }
        let line = text.split(separator: "\n").last.map(String.init) ?? L("The connection was closed.", "Die Verbindung wurde getrennt.")
        return .connection(line)
    }

    // MARK: Folders

    func list(_ folder: String) throws -> [RemoteItem] {
        let handle = try openHandle(type: 11, path: folder)
        defer { try? closeHandle(handle) }
        var items: [RemoteItem] = []
        while true {
            var request = Packet(type: 12)
            let id = request.putID(newID())
            request.put(handle)
            try send(request)
            var reply = try receive(id)
            if reply.type == 101 {
                let status = try reply.uint32()
                if status == 1 { break }
                throw problem(status, try? reply.string(), folder)
            }
            guard reply.type == 104 else { throw FTPError.connection(L("Unexpected answer from the server.", "Unerwartete Antwort des Servers.")) }
            for _ in 0..<(try reply.uint32()) {
                let name = try reply.string()
                _ = try reply.data()
                let attributes = try reply.attributes()
                guard RemotePath.isSafeName(name) else { continue }
                items.append(item(RemotePath.join(folder, name), attributes))
            }
        }
        for index in items.indices where items[index].kind == .link {
            if let target = try? attributes(17, items[index].path) {
                items[index].opensAsFolder = target.kind == .folder
                items[index].size = target.size
            }
        }
        return items
    }

    func info(_ path: String) throws -> RemoteItem? {
        do {
            var found = item(path, try attributes(7, path))
            if found.kind == .link { found.opensAsFolder = (try? attributes(17, path))?.kind == .folder }
            return found
        } catch FTPError.notFound { return nil }
    }

    private func item(_ path: String, _ a: Attributes) -> RemoteItem {
        RemoteItem(name: RemotePath.name(path), path: path, kind: a.kind, size: a.size,
                   modified: a.modified, permissions: a.permissions.map { $0 & 0o7777 })
    }

    func makeFolder(_ path: String) throws {
        try command(14, path) { $0.put(UInt32(0)) }
    }

    func move(_ from: String, to: String) throws {
        if try info(to) != nil { throw FTPError.exists(to) }
        try command(18, from) { $0.put(to) }
    }

    func deleteFile(_ path: String) throws { try command(13, path) }
    func deleteEmptyFolder(_ path: String) throws { try command(15, path) }

    // MARK: Files

    func upload(_ local: URL, to path: String, replacing: RemoteItem?, progress: @escaping ProgressHandler) throws {
        let source = try FileHandle(forReadingFrom: local)
        defer { try? source.close() }
        // A link stays a link: write through it instead of replacing it.
        let throughLink = replacing?.kind == .link
        let target = throughLink ? path : temporaryPath(for: path)
        let handle = try openHandle(type: 3, path: target) {
            $0.put(UInt32(0x02 | 0x08 | (throughLink ? 0x10 : 0x20))) // write, create, truncate or exclusive
            $0.put(UInt32(0))
        }
        do {
            var offset: UInt64 = 0
            var waiting: [(id: UInt32, size: Int)] = []
            var acknowledged: Int64 = 0
            var atEnd = false
            while !atEnd || !waiting.isEmpty {
                while !atEnd && waiting.count < Self.window {
                    guard let data = try source.read(upToCount: Self.chunk), !data.isEmpty else { atEnd = true; break }
                    var request = Packet(type: 6)
                    let id = request.putID(newID())
                    request.put(handle)
                    request.put(offset)
                    request.put(data)
                    try send(request)
                    waiting.append((id, data.count))
                    offset += UInt64(data.count)
                }
                guard let next = waiting.first else { break }
                var reply = try receive(next.id)
                waiting.removeFirst()
                let status = reply.type == 101 ? try reply.uint32() : 4
                if status != 0 {
                    let text = try? reply.string()
                    for rest in waiting { _ = try receive(rest.id) }
                    throw problem(status, text, path)
                }
                acknowledged += Int64(next.size)
                if !progress(acknowledged) {
                    for rest in waiting { _ = try receive(rest.id) }
                    throw FTPError.cancelled
                }
            }
            try closeHandle(handle)

            var attributes = Packet(type: 9)
            let id = attributes.putID(newID())
            let modified = (try? FileManager.default.attributesOfItem(atPath: local.path)[.modificationDate]) as? Date
            attributes.put(target)
            attributes.put(UInt32((replacing?.permissions != nil && !throughLink ? 4 : 0) | (modified != nil ? 8 : 0)))
            if let permissions = replacing?.permissions, !throughLink { attributes.put(permissions) }
            if let modified {
                let seconds = UInt32(clamping: Int64(modified.timeIntervalSince1970))
                attributes.put(seconds)
                attributes.put(seconds)
            }
            try send(attributes)
            _ = try receive(id) // Not every server allows this. The file itself is fine.
            if throughLink { return }

            if replacing == nil {
                try move(target, to: path)
            } else if canReplaceByRename {
                try command(200, "posix-rename@openssh.com") { $0.put(target); $0.put(path) }
            } else {
                try deleteFile(path)
                try command(18, target) { $0.put(path) }
            }
        } catch {
            if (error as? FTPError)?.breaksSession != true {
                try? closeHandle(handle)
                if !throughLink { try? deleteFile(target) }
            } else if !throughLink { unfinished = target }
            throw error
        }
    }

    func download(_ path: String, into local: URL, progress: @escaping ProgressHandler) throws {
        let handle = try openHandle(type: 3, path: path) { $0.put(UInt32(1)); $0.put(UInt32(0)) }
        defer { try? closeHandle(handle) }
        let target = try FileHandle(forWritingTo: local)
        defer { try? target.close() }

        var waiting: [(id: UInt32, offset: UInt64, size: Int)] = []
        var offset: UInt64 = 0
        var received: Int64 = 0
        var atEnd = false

        func request(_ start: UInt64, _ size: Int, first: Bool = false) throws {
            var packet = Packet(type: 5)
            let id = packet.putID(newID())
            packet.put(handle)
            packet.put(start)
            packet.put(UInt32(size))
            try send(packet)
            waiting.insert((id, start, size), at: first ? 0 : waiting.count)
        }
        func drain() throws { for rest in waiting { _ = try receive(rest.id) } }

        while true {
            while !atEnd && waiting.count < Self.window {
                try request(offset, Self.chunk)
                offset += UInt64(Self.chunk)
            }
            guard let next = waiting.first else { break }
            var reply = try receive(next.id)
            waiting.removeFirst()
            if reply.type == 101 {
                let status = try reply.uint32()
                if status == 1 { atEnd = true; continue }
                let text = try? reply.string()
                try drain()
                throw problem(status, text, path)
            }
            let data = try reply.data()
            guard !data.isEmpty, data.count <= next.size else { throw FTPError.connection(L("Unexpected answer from the server.", "Unerwartete Antwort des Servers.")) }
            do {
                try target.seek(toOffset: next.offset)
                try target.write(contentsOf: data)
            } catch {
                try drain()
                throw FTPError.local(L("Could not write on this Mac: \(error.localizedDescription)", "Schreiben auf dem Mac ging nicht: \(error.localizedDescription)"))
            }
            received += Int64(data.count)
            // A server may send less than asked for. Fetch the rest of this piece.
            if data.count < next.size { try request(next.offset + UInt64(data.count), next.size - data.count, first: true) }
            if !progress(received) {
                try drain()
                throw FTPError.cancelled
            }
        }
    }

    // MARK: Requests

    private func newID() -> UInt32 { nextID &+= 1; return nextID }

    private func realPath(_ path: String) throws -> String {
        var request = Packet(type: 16)
        let id = request.putID(newID())
        request.put(path)
        try send(request)
        var reply = try receive(id)
        guard reply.type == 104, try reply.uint32() > 0 else { return "/" }
        return try reply.string()
    }

    private func attributes(_ type: UInt8, _ path: String) throws -> Attributes {
        var request = Packet(type: type)
        let id = request.putID(newID())
        request.put(path)
        try send(request)
        var reply = try receive(id)
        guard reply.type == 105 else { throw problem(try reply.uint32(), try? reply.string(), path) }
        return try reply.attributes()
    }

    private func openHandle(type: UInt8, path: String, _ more: (inout Packet) -> Void = { _ in }) throws -> Data {
        var request = Packet(type: type)
        let id = request.putID(newID())
        request.put(path)
        more(&request)
        try send(request)
        var reply = try receive(id)
        guard reply.type == 102 else { throw problem(try reply.uint32(), try? reply.string(), path) }
        return try reply.data()
    }

    private func closeHandle(_ handle: Data) throws {
        var request = Packet(type: 4)
        let id = request.putID(newID())
        request.put(handle)
        try send(request)
        var reply = try receive(id)
        let status = try reply.uint32()
        if status != 0 { throw problem(status, try? reply.string(), L("finish the file", "Datei abschließen")) }
    }

    private func command(_ type: UInt8, _ path: String, _ more: (inout Packet) -> Void = { _ in }) throws {
        var request = Packet(type: type)
        let id = request.putID(newID())
        request.put(path)
        more(&request)
        try send(request)
        var reply = try receive(id)
        let status = try reply.uint32()
        if status != 0 { throw problem(status, try? reply.string(), path) }
    }

    private func problem(_ status: UInt32, _ text: String?, _ path: String) -> FTPError {
        switch status {
        case 2: .notFound(path)
        case 3: .denied(path)
        case 6, 7: .connection(L("The connection was closed.", "Die Verbindung wurde getrennt."))
        default: .server("\(text.flatMap { $0.isEmpty ? nil : $0 } ?? L("Error \(status)", "Fehler \(status)")) (\(path))")
        }
    }

    // MARK: Wire

    private func send(_ packet: Packet) throws {
        do { try input.fileHandleForWriting.write(contentsOf: packet.framed()) } catch {
            throw FTPError.connection(L("The connection was closed.", "Die Verbindung wurde getrennt."))
        }
    }

    /// Without an id: the next packet. With an id: the answer to that request, however the server orders them.
    private func receive(_ expected: UInt32? = nil) throws -> Packet {
        if let expected, let early = earlyReplies.removeValue(forKey: expected) { return early }
        while true {
            let head = try readExactly(4)
            let length = head.reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length <= 4 * 1024 * 1024 else { throw FTPError.connection(L("Unexpected answer from the server.", "Unerwartete Antwort des Servers.")) }
            var packet = Packet(received: try readExactly(length))
            guard let expected else { return packet }
            let id = try packet.uint32()
            if id == expected { return packet }
            guard earlyReplies.count < Self.window * 2 else {
                close()
                throw FTPError.connection(L("Unexpected answers from the server.", "Unerwartete Antworten des Servers."))
            }
            earlyReplies[id] = packet
        }
    }

    private func readExactly(_ count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let part = try? output.fileHandleForReading.read(upToCount: count - data.count), !part.isEmpty else {
                throw FTPError.connection(L("The connection was closed.", "Die Verbindung wurde getrennt."))
            }
            data.append(part)
        }
        return data
    }
}

/// Collects what ssh writes to its error output while the connection runs.
private final class ErrorText {
    private var data = Data()
    private let lock = NSLock()
    private let done = DispatchGroup()

    func collect(from handle: FileHandle) {
        done.enter()
        Thread.detachNewThread { [self] in
            while let part = try? handle.read(upToCount: 4096), !part.isEmpty {
                lock.withLock { if data.count < 64 * 1024 { data.append(part) } }
            }
            done.leave()
        }
    }

    func finalText() -> String {
        _ = done.wait(timeout: .now() + 2)
        return lock.withLock { String(decoding: data, as: UTF8.self) }
    }
}

private struct Attributes {
    var size: Int64 = 0
    var permissions: UInt32?
    var modified: Date?

    var kind: RemoteItem.Kind {
        switch (permissions ?? 0o100000) & 0o170000 {
        case 0o040000: .folder
        case 0o120000: .link
        case 0o100000, 0: .file
        default: .other
        }
    }
}

private struct Packet {
    let type: UInt8
    private var body = Data()
    private var position = 0

    init(type: UInt8) { self.type = type }

    init(received: Data) {
        type = received.first ?? 0
        body = Data(received.dropFirst())
    }

    var atEnd: Bool { position >= body.count }

    mutating func put(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
    mutating func put(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
    mutating func put(_ value: Data) { put(UInt32(value.count)); body.append(value) }
    mutating func put(_ value: String) { put(Data(value.utf8)) }
    mutating func putID(_ id: UInt32) -> UInt32 { put(id); return id }

    func framed() -> Data {
        var out = Data(capacity: body.count + 5)
        withUnsafeBytes(of: UInt32(body.count + 1).bigEndian) { out.append(contentsOf: $0) }
        out.append(type)
        out.append(body)
        return out
    }

    private mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, position + count <= body.count else { throw FTPError.connection(L("Incomplete answer from the server.", "Unvollständige Antwort des Servers.")) }
        defer { position += count }
        return body.subdata(in: position..<(position + count))
    }

    mutating func uint32() throws -> UInt32 { try take(4).reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func uint64() throws -> UInt64 { try take(8).reduce(0) { $0 << 8 | UInt64($1) } }
    mutating func data() throws -> Data { try take(Int(try uint32())) }
    mutating func string() throws -> String { String(decoding: try data(), as: UTF8.self) }

    mutating func attributes() throws -> Attributes {
        var result = Attributes()
        let flags = try uint32()
        if flags & 1 != 0 { result.size = Int64(clamping: try uint64()) }
        if flags & 2 != 0 { _ = try uint64() }
        if flags & 4 != 0 { result.permissions = try uint32() }
        if flags & 8 != 0 {
            _ = try uint32()
            result.modified = Date(timeIntervalSince1970: TimeInterval(try uint32()))
        }
        if flags & 0x8000_0000 != 0 {
            for _ in 0..<(try uint32()) { _ = try data(); _ = try data() }
        }
        return result
    }
}
