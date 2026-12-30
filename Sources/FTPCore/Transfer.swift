import Foundation

public enum ConflictRule: String, CaseIterable, Sendable {
    case skip, replace, keepBoth = "keep_both"
}

public struct TransferProgress: Sendable {
    public var currentName = ""
    public var filesDone = 0
    public var filesTotal = 0
    public var bytesDone: Int64 = 0
    public var bytesTotal: Int64 = 0
    /// The connection broke and is being set up again.
    public var isReconnecting = false
    public init() {}

    public var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        return filesTotal > 0 ? Double(filesDone) / Double(filesTotal) : 0
    }
}

public struct TransferResult: Sendable {
    public var transferred: [String] = []
    public var skipped: [String] = []
    public var failed: [(name: String, reason: String)] = []
    public init() {}
}

/// Uploads and downloads files and whole folders over one session.
/// One broken file does not stop the rest; a broken connection does.
public final class Transfer {
    private let session: RemoteSession
    private let rule: ConflictRule
    private let isCancelled: () -> Bool
    private let report: (TransferProgress) -> Void
    /// Decides per local file whether it may be uploaded at all.
    private let mayUpload: (URL) -> Bool
    private var progress = TransferProgress()
    public private(set) var result = TransferResult()

    public init(session: RemoteSession, rule: ConflictRule,
                mayUpload: @escaping (URL) -> Bool = { _ in true },
                isCancelled: @escaping () -> Bool = { false },
                report: @escaping (TransferProgress) -> Void = { _ in }) {
        self.session = session
        self.rule = rule
        self.mayUpload = mayUpload
        self.isCancelled = isCancelled
        self.report = report
        if let steady = session as? SteadySession {
            steady.isCancelled = isCancelled
            steady.reconnecting = { [weak self] isAway in
                guard let self else { return }
                progress.isReconnecting = isAway
                report(progress)
            }
        }
    }

    /// macOS writes umlauts as two characters, servers expect one.
    public static func remoteName(_ local: URL) -> String {
        local.lastPathComponent.precomposedStringWithCanonicalMapping
    }

    private static func isJunk(_ name: String) -> Bool { name == ".DS_Store" || name.hasPrefix("._") }

    private func tryOne(_ name: String, _ work: () throws -> Void) throws {
        if isCancelled() { throw FTPError.cancelled }
        do { try work() } catch let error as FTPError where error.breaksSession || error == .cancelled {
            if error != .cancelled { result.failed.append((name, error.localizedDescription)) }
            throw error
        } catch {
            result.failed.append((name, error.localizedDescription))
        }
    }

    // MARK: Upload

    private struct LocalEntry { var url: URL; var isFolder: Bool; var size: Int64; var children: [LocalEntry] }

    private func scan(_ url: URL, top: Bool = false) -> LocalEntry? {
        let url = top ? url.resolvingSymlinksInPath() : url
        if Self.isJunk(url.lastPathComponent) { return nil }
        guard mayUpload(url), let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]),
              values.isDirectory == true || values.isRegularFile == true else {
            result.skipped.append(url.lastPathComponent)
            return nil
        }
        guard values.isDirectory == true else {
            progress.filesTotal += 1
            progress.bytesTotal += Int64(values.fileSize ?? 0)
            return LocalEntry(url: url, isFolder: false, size: Int64(values.fileSize ?? 0), children: [])
        }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])
        } catch {
            result.failed.append((url.lastPathComponent, error.localizedDescription))
            return nil
        }
        return LocalEntry(url: url, isFolder: true, size: 0, children: children
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { scan($0) })
    }

    public func upload(_ urls: [URL], to folder: String) throws {
        let entries = urls.compactMap { scan($0, top: true) }
        report(progress)
        try upload(entries, to: folder, existing: try session.list(folder))
    }

    private func upload(_ entries: [LocalEntry], to folder: String, existing: [RemoteItem]) throws {
        var taken = Dictionary(existing.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for entry in entries {
            let name = Self.remoteName(entry.url)
            let path = RemotePath.join(folder, name)
            try tryOne(path) {
                guard RemotePath.isSafeName(name) else { throw FTPError.local(L("The name contains characters that are not allowed.", "Der Name enthält unzulässige Zeichen.")) }
                if entry.isFolder {
                    var inside: [RemoteItem] = []
                    if let old = taken[name] {
                        guard old.opensAsFolder else { throw FTPError.exists(L("a file with the name of the folder", "eine Datei mit dem Namen des Ordners")) }
                        inside = try session.list(path)
                    } else {
                        try session.makeFolder(path)
                    }
                    try upload(entry.children, to: path, existing: inside)
                    return
                }
                var target = name
                var replacing = taken[name]
                if let old = replacing {
                    switch rule {
                    case .skip:
                        result.skipped.append(path)
                        finish(entry.size, from: progress.bytesDone)
                        return
                    case .replace:
                        guard old.kind != .folder else { throw FTPError.exists(L("a folder with the name of the file", "ein Ordner mit dem Namen der Datei")) }
                    case .keepBoth:
                        target = Self.freeName(name) { taken[$0] != nil }
                        replacing = nil
                    }
                }
                let targetPath = RemotePath.join(folder, target)
                try move(name, entry.size) { try session.upload(entry.url, to: targetPath, replacing: replacing, progress: $0) }
                taken[target] = RemoteItem(name: target, path: targetPath, kind: .file, size: entry.size)
                result.transferred.append(targetPath)
            }
        }
    }

    // MARK: Download

    public func download(_ items: [RemoteItem], to folder: URL) throws {
        var plan: [(RemoteItem, [Planned])] = []
        for item in items {
            try tryOne(item.path) { plan.append((item, item.kind == .folder ? try self.plan(item.path, depth: 0) : [])) }
        }
        for (item, _) in plan where item.kind != .folder { count(item) }
        report(progress)
        for (item, children) in plan { try download(Planned(item: item, children: children), to: folder) }
    }

    /// Downloads to exactly this location (used for drags into the Finder, which picks the name).
    public func download(_ item: RemoteItem, as target: URL) throws {
        if item.kind == .folder {
            let children = try plan(item.path, depth: 0)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for child in children { try download(child, to: target) }
        } else {
            count(item)
            try tryOne(item.path) { try fetch(item, to: target) }
        }
    }

    private struct Planned { var item: RemoteItem; var children: [Planned] }

    private func count(_ item: RemoteItem) {
        progress.filesTotal += 1
        progress.bytesTotal += item.size
    }

    private func plan(_ folder: String, depth: Int) throws -> [Planned] {
        if isCancelled() { throw FTPError.cancelled }
        guard depth < 64 else { throw FTPError.local(L("The folders are nested too deeply.", "Die Ordner sind zu tief verschachtelt.")) }
        return try session.list(folder).map { item in
            if item.kind == .folder { return Planned(item: item, children: try plan(item.path, depth: depth + 1)) }
            count(item)
            return Planned(item: item, children: [])
        }
    }

    private func download(_ planned: Planned, to folder: URL) throws {
        let item = planned.item
        try tryOne(item.path) {
            guard RemotePath.isSafeName(item.name) else { throw FTPError.local(L("This name is not allowed on the Mac.", "Der Name ist auf dem Mac nicht erlaubt.")) }
            var target = folder.appending(path: item.name)
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isFolder)
                || (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) != nil
            if item.kind == .folder {
                if exists, !isFolder.boolValue { throw FTPError.exists(L("a file with the name of the folder", "eine Datei mit dem Namen des Ordners")) }
                if exists, (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) != nil {
                    throw FTPError.exists(L("a link with the name of the folder", "eine Verknüpfung mit dem Namen des Ordners"))
                }
                if !exists { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false) }
                for child in planned.children { try download(child, to: target) }
                return
            }
            if exists {
                switch rule {
                case .skip:
                    result.skipped.append(item.path)
                    finish(item.size, from: progress.bytesDone)
                    return
                case .replace:
                    if isFolder.boolValue { throw FTPError.exists(L("a folder with the name of the file", "ein Ordner mit dem Namen der Datei")) }
                case .keepBoth:
                    target = folder.appending(path: Self.freeName(item.name) {
                        FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
                    })
                }
            }
            try fetch(item, to: target)
        }
    }

    private func fetch(_ item: RemoteItem, to target: URL) throws {
        let files = FileManager.default
        let part = target.deletingLastPathComponent().appending(path: ".\(Brand.id)-\(UUID().uuidString.prefix(8)).part")
        guard files.createFile(atPath: part.path, contents: nil) else {
            throw FTPError.local(L("\(Brand.name) may not write to this folder.", "In diesen Ordner darf \(Brand.name) nicht schreiben."))
        }
        do {
            try move(item.name, item.size) { try session.download(item.path, into: part, progress: $0) }
            if let date = item.modified { try? files.setAttributes([.modificationDate: date], ofItemAtPath: part.path) }
            // Same mark a browser sets, so macOS checks downloaded programs before they run.
            var marked = part
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineAgentNameKey as String: Brand.name,
                                           kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
            try? marked.setResourceValues(values)
            if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
            try files.moveItem(at: part, to: target)
        } catch {
            try? files.removeItem(at: part)
            throw error
        }
        result.transferred.append(target.path)
    }

    // MARK: Progress

    private func move(_ name: String, _ size: Int64, _ work: (@escaping ProgressHandler) throws -> Void) throws {
        progress.currentName = name
        report(progress)
        let start = progress.bytesDone
        var last = Date.distantPast
        defer { finish(size, from: start) }
        try work { [self] bytes in
            if isCancelled() { return false }
            if Date().timeIntervalSince(last) > 0.1 {
                last = Date()
                progress.bytesDone = start + bytes
                report(progress)
            }
            return true
        }
    }

    private func finish(_ size: Int64, from start: Int64) {
        progress.bytesDone = start + size
        progress.filesDone += 1
        report(progress)
    }

    static func freeName(_ name: String, taken: (String) -> Bool) -> String {
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for number in 2... {
            let candidate = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            if !taken(candidate) { return candidate }
        }
        return name
    }
}
