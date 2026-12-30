import FTPCore
import SwiftUI

@MainActor @Observable
final class TransferItem: Identifiable {
    enum State: Equatable { case waiting, running, done, cancelled, failed(String) }

    let id = UUID()
    let title: String
    let isUpload: Bool
    let serverName: String
    var state = State.waiting
    var progress = TransferProgress()
    var skipped = 0
    var failures: [String] = []
    /// Shown in the Finder when the user clicks the magnifying glass.
    var result: URL?
    let stop = StopSign()

    init(title: String, isUpload: Bool, serverName: String) {
        self.title = title
        self.isUpload = isUpload
        self.serverName = serverName
    }

    var isActive: Bool { state == .waiting || state == .running }

    var detail: String {
        switch state {
        case .waiting: return L("Waiting", "Wartet")
        case .running:
            if progress.isReconnecting { return L("Connection lost, trying again", "Verbindung unterbrochen, neuer Versuch läuft") }
            guard progress.filesTotal > 0 else { return L("Preparing", "Wird vorbereitet") }
            let size = progress.bytesTotal > 0
                ? "\(progress.bytesDone.formatted(.byteCount(style: .file))) \(L("of", "von")) \(progress.bytesTotal.formatted(.byteCount(style: .file)))" : ""
            return (progress.filesTotal > 1 ? L("\(progress.filesDone) of \(progress.filesTotal) files, ", "\(progress.filesDone) von \(progress.filesTotal) Dateien, ") : "") + size
        case .done:
            var parts = [isUpload ? L("Uploaded", "Hochgeladen") : L("Downloaded", "Geladen")]
            if skipped > 0 { parts.append(L("\(skipped) skipped", "\(skipped) übersprungen")) }
            return parts.joined(separator: ", ")
        case .cancelled: return L("Cancelled", "Abgebrochen")
        case .failed(let why): return why
        }
    }
}

final class StopSign: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// Transfers of one server run one after another, on their own connection, so browsing stays quick.
@MainActor @Observable
final class TransferCenter {
    private(set) var items: [TransferItem] = []
    private var lanes: [UUID: Lane] = [:]
    private var waiting: [UUID: Int] = [:]

    var active: [TransferItem] { items.filter(\.isActive) }

    func clearFinished() { items.removeAll { !$0.isActive } }

    func upload(_ upload: Browser.Upload, _ rule: ConflictRule, for browser: Browser) {
        let title = upload.urls.count == 1 ? upload.urls[0].lastPathComponent : L("\(upload.urls.count) items", "\(upload.urls.count) Objekte")
        let item = add(title, isUpload: true, browser)
        Task {
            await run(item, browser) { session, isCancelled, report in
                let transfer = Transfer(session: session, rule: rule, isCancelled: isCancelled, report: report)
                return try Self.outcome(transfer) { try transfer.upload(upload.urls, to: upload.folder) }
            }
            browser.discard(upload)
            if browser.path == upload.folder || browser.path.hasPrefix(RemotePath.join(upload.folder, "")) { await browser.reload() }
        }
    }

    func download(_ list: [RemoteItem], to folder: URL, for browser: Browser) {
        let item = add(list.count == 1 ? list[0].name : L("\(list.count) items", "\(list.count) Objekte"), isUpload: false, browser)
        Task {
            await run(item, browser) { session, isCancelled, report in
                let transfer = Transfer(session: session, rule: .keepBoth, isCancelled: isCancelled, report: report)
                return try Self.outcome(transfer) { try transfer.download(list, to: folder) }
            }
            item.result = list.count == 1 && item.state == .done ? folder.appending(path: list[0].name) : folder
        }
    }

    func dragOut(_ remote: RemoteItem, to target: URL, for browser: Browser) async throws {
        let item = add(remote.name, isUpload: false, browser)
        await run(item, browser) { session, isCancelled, report in
            let transfer = Transfer(session: session, rule: .replace, isCancelled: isCancelled, report: report)
            return try Self.outcome(transfer) { try transfer.download(remote, as: target) }
        }
        item.result = target
        if case .failed(let why) = item.state { throw FTPError.local(why) }
        if item.state == .cancelled { throw CocoaError(.userCancelled) }
    }

    private func add(_ title: String, isUpload: Bool, _ browser: Browser) -> TransferItem {
        let item = TransferItem(title: title, isUpload: isUpload, serverName: browser.server.displayName)
        items.insert(item, at: 0)
        // Dragging out hundreds of photos makes hundreds of rows. Keep the list short.
        let old = items.filter { !$0.isActive && $0.failures.isEmpty }.dropFirst(50).map(\.id)
        items.removeAll { old.contains($0.id) }
        return item
    }

    private struct Outcome: Sendable { var skipped: Int; var failures: [String]; var error: FTPError? }

    nonisolated private static func outcome(_ transfer: Transfer, _ work: () throws -> Void) throws -> Outcome {
        var stopped: FTPError?
        do { try work() } catch let error as FTPError { stopped = error }
        return Outcome(skipped: transfer.result.skipped.count,
                       failures: transfer.result.failed.map { "\($0.name): \($0.reason)" }, error: stopped)
    }

    private func run(_ item: TransferItem, _ browser: Browser,
                     _ work: @escaping @Sendable (RemoteSession, @escaping () -> Bool, @escaping (TransferProgress) -> Void) throws -> Outcome) async {
        let id = browser.server.id
        let lane = lanes[id] ?? Lane(waits: Sessions.patient)
        lanes[id] = lane
        waiting[id, default: 0] += 1
        let stop = item.stop
        // Without this the Mac may fall asleep or slow the app down in the middle of a long upload.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: item.title)
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let outcome = try await lane.run(browser.current, browser.password) { session -> Outcome in
                if stop.isSet { return Outcome(skipped: 0, failures: [], error: .cancelled) }
                Task { @MainActor in item.state = .running }
                return try work(session, { stop.isSet }) { progress in
                    Task { @MainActor in
                        // Late reports must not turn the bar back.
                        if progress.isReconnecting != item.progress.isReconnecting || progress.filesDone > item.progress.filesDone || progress.bytesDone >= item.progress.bytesDone { item.progress = progress }
                    }
                }
            }
            item.skipped = outcome.skipped
            item.failures = outcome.failures
            if outcome.error == .cancelled { item.state = .cancelled }
            else if let error = outcome.error { item.state = .failed(error.localizedDescription) }
            else if let first = outcome.failures.first {
                item.state = .failed(outcome.failures.count == 1 ? first : L("\(outcome.failures.count) files did not work. \(first)", "\(outcome.failures.count) Dateien gingen nicht. \(first)"))
            } else { item.state = .done }
            if outcome.error?.breaksSession == true { lane.drop() }
        } catch {
            item.state = error as? FTPError == .cancelled ? .cancelled : .failed(error.localizedDescription)
        }
        waiting[id, default: 1] -= 1
        if waiting[id] == 0 {
            // Do not keep a second connection open for nothing.
            lanes.removeValue(forKey: id)?.close()
        }
    }
}
