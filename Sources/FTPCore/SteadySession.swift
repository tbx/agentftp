import Foundation

/// A session that connects again when the connection breaks, and goes on with the file it was working on.
/// Only steps that are safe to repeat are repeated: looking, uploading, downloading, making a folder.
final class SteadySession: RemoteSession {
    private let make: () throws -> RemoteSession
    /// Seconds before each new attempt.
    private let waits: [TimeInterval]
    private let lock = NSLock()
    private var current: RemoteSession
    private var isClosed = false
    /// Asked while waiting for the next attempt.
    var isCancelled: () -> Bool = { false }
    /// true when the connection broke, false when it is back.
    var reconnecting: (Bool) -> Void = { _ in }

    init(waits: [TimeInterval], make: @escaping () throws -> RemoteSession) throws {
        self.waits = waits
        self.make = make
        current = try make()
    }

    deinit { current.close() }

    private var inner: RemoteSession { lock.withLock { current } }
    var home: String { inner.home }
    var unfinished: String? { inner.unfinished }
    func connect() throws -> String { try inner.connect() }
    func close() { lock.withLock { isClosed = true; current.close() } }

    private func stopIfAsked() throws { if isCancelled() || lock.withLock({ isClosed }) { throw FTPError.cancelled } }

    /// `work` learns whether it runs again after a break.
    private func steady<T>(_ work: (RemoteSession, _ again: Bool) throws -> T) throws -> T {
        var leftovers: [String] = []
        var problem: Error
        do { return try work(inner, false) } catch let error as FTPError where error.breaksSession {
            problem = error
            leftovers += [inner.unfinished].compactMap { $0 }
        }
        reconnecting(true)
        defer { reconnecting(false) }
        for wait in waits {
            let end = Date().addingTimeInterval(wait)
            while Date() < end { try stopIfAsked(); Thread.sleep(forTimeInterval: 0.1) }
            try stopIfAsked()
            let new = try make()
            do {
                _ = try new.connect()
                let isLate = lock.withLock { () -> Bool in
                    if !isClosed { current.close(); current = new }
                    return isClosed
                }
                if isLate { new.close(); throw FTPError.cancelled }
                reconnecting(false)
                let value = try work(new, true)
                // Remove the half file of the broken attempt only now that the whole one is there.
                for path in leftovers { try? new.deleteFile(path) }
                return value
            } catch let error as FTPError where error.breaksSession {
                problem = error
                leftovers += [new.unfinished].compactMap { $0 }
                reconnecting(true)
            }
        }
        throw problem
    }

    // MARK: Repeated after a break

    func list(_ folder: String) throws -> [RemoteItem] { try steady { s, _ in try s.list(folder) } }
    func listShowingLinks(_ folder: String) throws -> [RemoteItem] { try steady { s, _ in try s.listShowingLinks(folder) } }
    func info(_ path: String) throws -> RemoteItem? { try steady { s, _ in try s.info(path) } }

    func makeFolder(_ path: String) throws {
        try steady { s, again in
            if again, try s.info(path)?.kind == .folder { return }
            try s.makeFolder(path)
        }
    }

    func upload(_ local: URL, to path: String, replacing: RemoteItem?, progress: @escaping ProgressHandler) throws {
        try steady { s, again in
            var old = replacing
            if again {
                let now = try s.info(path)
                if replacing == nil, let now {
                    // The file was complete, only the answer got lost.
                    let size = try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1
                    if now.kind == .file, now.size == Int64(size) { return }
                }
                if replacing != nil { old = now }
            }
            try s.upload(local, to: path, replacing: old, progress: progress)
        }
    }

    func download(_ path: String, into local: URL, progress: @escaping ProgressHandler) throws {
        try steady { s, again in
            if again { let file = try FileHandle(forWritingTo: local); try file.truncate(atOffset: 0); try file.close() }
            try s.download(path, into: local, progress: progress)
        }
    }

    // MARK: Done once

    func move(_ from: String, to: String) throws { try inner.move(from, to: to) }
    func deleteFile(_ path: String) throws { try inner.deleteFile(path) }
    func deleteEmptyFolder(_ path: String) throws { try inner.deleteEmptyFolder(path) }
}
