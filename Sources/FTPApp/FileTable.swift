import AppKit
import FTPCore
import SwiftUI
import UniformTypeIdentifiers

/// The file list. AppKit, because only NSTableView gives clean drags to and from the Finder and Photos.
struct FileTable: NSViewRepresentable {
    let browser: Browser
    let items: [RemoteItem]
    @Binding var selection: Set<String>
    var showsDate = true

    static let sizeWidth = 100.0, dateWidth = 176.0

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let (scroll, table) = KeyTable.make(L("Files on the server", "Dateien auf dem Server"))
        table.dataSource = c
        table.delegate = c
        table.target = c
        table.doubleAction = #selector(Coordinator.doubleClick)
        table.menu?.delegate = c
        table.showHint = { [weak c] in c?.browser.isDropTarget = $0 }
        table.openRow = { [weak c] in c?.openRow($0) }
        table.deleteSelected = { [weak c] in c?.deleteSelection() }
        table.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        c.table = table
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let c = context.coordinator
        c.browser = browser
        c.selectionChanged = { selection = $0 }
        if let table = c.table, let date = table.tableColumns.last, date.isHidden == showsDate {
            date.isHidden = !showsDate
            table.sizeToFit()
        }
        c.show(items, selection, browser.order)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate, NSMenuDelegate {
        var browser: Browser
        weak var table: NSTableView?
        var selectionChanged: (Set<String>) -> Void = { _ in }
        private var source: [RemoteItem] = []
        private var rows: [RemoteItem] = []
        private var order = SortOrder()
        private var isUpdating = false
        nonisolated private let promiseQueue: OperationQueue = {
            let q = OperationQueue()
            q.maxConcurrentOperationCount = 8
            return q
        }()

        init(browser: Browser) { self.browser = browser }

        func show(_ items: [RemoteItem], _ selection: Set<String>, _ order: SortOrder) {
            guard let table else { return }
            isUpdating = true
            if items != source || order != self.order {
                source = items
                self.order = order
                rows = order.sorted(items)
                table.reloadData()
            }
            let wanted = IndexSet(rows.indices.filter { selection.contains(rows[$0].id) })
            if wanted != table.selectedRowIndexes { table.selectRowIndexes(wanted, byExtendingSelection: false) }
            isUpdating = false
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            column.map { KeyTable.cell(tableView, $0, rows[row]) }
        }

        private static func type(_ item: RemoteItem) -> UTType {
            item.opensAsFolder ? .folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow()
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table else { return }
            selectionChanged(Set(table.selectedRowIndexes.map { rows[$0].id }))
        }

        @objc func doubleClick() {
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            openRow(table.clickedRow)
        }

        func openRow(_ row: Int) {
            let item = rows[row], browser = browser
            Task { await browser.open(item) }
        }

        func deleteSelection() { browser.deleting = browser.selected }

        // MARK: Dragging out

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            let item = rows[row]
            let provider = NSFilePromiseProvider(fileType: (item.kind == .folder ? UTType.folder : Self.type(item)).identifier, delegate: self)
            provider.userInfo = item
            return provider
        }

        /// The double view takes the files straight from here.
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forRowIndexes indexes: IndexSet) {
            (tableView as? KeyTable)?.dragged = indexes.map { rows[$0] }
        }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            (provider.userInfo as? RemoteItem)?.name ?? L("File", "Datei")
        }

        nonisolated func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { promiseQueue }

        nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                             completionHandler: @escaping (Error?) -> Void) {
            guard let item = provider.userInfo as? RemoteItem else { return completionHandler(CocoaError(.fileWriteUnknown)) }
            nonisolated(unsafe) let done = completionHandler
            Task { @MainActor in
                do { try await browser.dragOut(item, to: url); done(nil) } catch { done(error) }
            }
        }

        // MARK: Dropping in

        private func target(_ row: Int, _ operation: NSTableView.DropOperation) -> String? {
            operation == .on && rows.indices.contains(row) && rows[row].opensAsFolder ? rows[row].path : nil
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            if info.draggingSource as? NSTableView === tableView { return [] }
            if target(row, operation) == nil { tableView.setDropRow(-1, dropOperation: .on) }
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation operation: NSTableView.DropOperation) -> Bool {
            let folder = target(row, operation), board = info.draggingPasteboard, browser = browser
            if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
                Task { await browser.upload(urls, to: folder) }
                return true
            }
            // Photos and Mail promise files instead of handing them over.
            guard let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty else { return false }
            let destination = folder ?? browser.path
            let temporary = FileManager.default.temporaryDirectory.appending(path: "ftp-tool-fotos-\(UUID().uuidString)")
            do { try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true) } catch { return false }
            let collected = Collected()
            let group = DispatchGroup()
            for promise in promises {
                for _ in 0..<max(1, promise.fileTypes.count) { group.enter() }
                promise.receivePromisedFiles(atDestination: temporary, options: [:], operationQueue: promiseQueue) { url, error in
                    collected.add(error == nil ? url : nil)
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                MainActor.assumeIsolated {
                    if collected.failed > 0 { browser.problem = L("The other app did not deliver \(collected.failed) items.", "\(collected.failed) Objekte hat die andere App nicht geliefert.") }
                    guard !collected.urls.isEmpty else { return }
                    Task { await browser.upload(collected.urls, to: destination, temporary: temporary) }
                }
            }
            return true
        }

        private final class Collected: @unchecked Sendable {
            private let lock = NSLock()
            private var found: [URL] = []
            private var missing = 0
            var urls: [URL] { lock.withLock { found } }
            var failed: Int { lock.withLock { missing } }
            func add(_ url: URL?) { lock.withLock { if let url { found.append(url) } else { missing += 1 } } }
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
                let item = ActionItem(title: title, symbol: symbol, action: action)
                menu.addItem(item)
            }
            let browser = browser
            let clicked = table.clickedRow
            guard rows.indices.contains(clicked) else {
                add(L("New folder", "Neuer Ordner"), "folder.badge.plus") { browser.asksFolderName = true }
                add(L("Refresh", "Aktualisieren"), "arrow.clockwise") { Task { await browser.reload() } }
                return
            }
            if !table.selectedRowIndexes.contains(clicked) { table.selectRowIndexes([clicked], byExtendingSelection: false) }
            let chosen = table.selectedRowIndexes.map { rows[$0] }
            if chosen.count == 1 {
                add(chosen[0].opensAsFolder ? L("Open", "Öffnen") : L("Preview", "Vorschau"), chosen[0].opensAsFolder ? "folder" : "eye") { Task { await browser.open(chosen[0]) } }
            }
            add(L("Download", "Herunterladen"), "arrow.down.circle") { browser.download(chosen, to: .downloadsDirectory) }
            menu.addItem(.separator())
            if chosen.count == 1 { add(L("Rename …", "Umbenennen …"), "pencil") { browser.renaming = chosen[0] } }
            add(L("Copy path", "Pfad kopieren"), "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(chosen.map(\.path).joined(separator: "\n"), forType: .string)
            }
            menu.addItem(.separator())
            add(L("Delete …", "Löschen …"), "trash") { browser.deleting = chosen }
        }
    }
}

final class ActionItem: NSMenuItem {
    private var run: () -> Void = {}
    convenience init(title: String, symbol: String, action: @escaping () -> Void) {
        self.init(title: title, action: #selector(runAction), keyEquivalent: "")
        run = action
        target = self
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    @objc private func runAction() { run() }
}

/// Selected rows are filled with the server's colour, the text on them turns dark.
final class QuietRow: NSTableRowView {
    private var hovers = false { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        hovers = false
    }
    override func mouseEntered(with event: NSEvent) { hovers = true }
    override func mouseExited(with event: NSEvent) { hovers = false }

    private func fill(_ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) { fill(isEmphasized ? NSColor(Ink.green).withAlphaComponent(0.20) : NSColor(Ink.chosen)) }
    override func drawBackground(in dirtyRect: NSRect) { if hovers && !isSelected { fill(NSColor(Ink.hover)) } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

final class FileCell: NSTableCellView {
    private let symbol = NSImageView()

    func build(_ column: String) {
        let isName = column == "name"
        let text = NSTextField(labelWithString: "")
        text.font = isName ? .systemFont(ofSize: 13.5, weight: .regular) : .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        text.textColor = NSColor(isName ? Ink.text : Ink.dim)
        text.lineBreakMode = isName ? .byTruncatingMiddle : .byTruncatingTail
        text.alignment = isName ? .left : .right
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        textField = text
        var limits = [text.centerYAnchor.constraint(equalTo: centerYAnchor), text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: isName ? -8 : -12)]
        if isName {
            symbol.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            symbol.translatesAutoresizingMaskIntoConstraints = false
            addSubview(symbol)
            limits += [
                symbol.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 24), symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
                text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 48),
            ]
        } else { limits.append(text.leadingAnchor.constraint(equalTo: leadingAnchor)) }
        NSLayoutConstraint.activate(limits)
    }

    func show(_ name: String, isFolder: Bool) {
        symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: isFolder ? L("Folder", "Ordner") : L("File", "Datei"))
        symbol.contentTintColor = NSColor(isFolder ? Ink.greenText : Ink.dim)
    }
}

/// The list on both sides of the double view.
final class KeyTable: NSTableView {
    var showHint: (Bool) -> Void = { _ in }
    var openRow: (Int) -> Void = { _ in }
    var deleteSelected: () -> Void = {}
    /// Files of the server that are being dragged right now.
    var dragged: [RemoteItem] = []
    private var isHinting = false

    static func make(_ label: String) -> (NSScrollView, KeyTable) {
        let table = KeyTable()
        for (id, title, width) in [("name", "Name", 120.0), ("size", L("Size", "Größe"), FileTable.sizeWidth), ("date", L("Modified", "Geändert"), FileTable.dateWidth)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = id == "name" ? 120 : 70
            column.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            if id == "date" { column.isHidden = true }
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.style = .plain
        table.headerView = nil // The titles above the table are drawn by ColumnTitles.
        table.rowHeight = 34
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.gridStyleMask = []
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setAccessibilityLabel(label)
        table.menu = NSMenu()
        table.backgroundColor = .clear
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        return (scroll, table)
    }

    static func cell(_ table: NSTableView, _ column: NSTableColumn, _ item: RemoteItem) -> NSView {
        let cell = table.makeView(withIdentifier: column.identifier, owner: nil) as? FileCell ?? {
            let new = FileCell()
            new.identifier = column.identifier
            new.build(column.identifier.rawValue)
            return new
        }()
        switch column.identifier.rawValue {
        case "name":
            cell.textField?.stringValue = item.name
            cell.show(FileKind.symbol(item), isFolder: item.opensAsFolder)
        case "size":
            cell.textField?.stringValue = item.opensAsFolder ? "" : item.size.formatted(.byteCount(style: .file))
        default:
            cell.textField?.stringValue = item.modified?.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().hour(.defaultDigits(amPM: .abbreviated)).minute()) ?? ""
        }
        return cell
    }

    private var watch: Timer?

    /// The hint over the list. macOS does not reliably report the end of every drag,
    /// so the hint also goes away by itself as soon as the mouse button is up.
    func hint(_ isOn: Bool) {
        watch?.invalidate()
        watch = nil
        if isHinting != isOn { isHinting = isOn; showHint(isOn) }
        guard isOn else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
                self?.hint(false)
            }
        }
        // Also while a drag or a dialog runs its own loop.
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        hint(operation != [])
        return operation
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        hint(false)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hint(false)
        return super.performDragOperation(sender)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        super.concludeDragOperation(sender)
        hint(false)
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        hint(false)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hint(false) }
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " " where selectedRow >= 0: openRow(selectedRow)
        case "\r" where selectedRowIndexes.count == 1: openRow(selectedRow)
        case "\u{7F}" where event.modifierFlags.contains(.command) && !selectedRowIndexes.isEmpty: deleteSelected()
        default: super.keyDown(with: event)
        }
    }
}
