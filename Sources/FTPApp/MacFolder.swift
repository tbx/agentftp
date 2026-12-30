import AppKit
import FTPCore
import QuickLook
import SwiftUI

/// A folder on this Mac, for the double view. Only shows and hands over files: renaming and deleting stay with the Finder.
@MainActor @Observable
final class MacFolder {
    private(set) var folder = home
    /// Pictures of the app must not show the folders of whoever takes them.
    static let home: URL = {
        #if DEBUG
        if let pictures = ProcessInfo.processInfo.environment["FTPTOOL_SNAP"] { return URL(fileURLWithPath: pictures + L("/Pictures", "/Bilder")) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }()
    private(set) var items: [RemoteItem] = []
    private(set) var isLoading = false
    private(set) var unreadable: String?
    private var history: [URL] = []
    var selection: Set<String> = []
    var order = SortOrder()
    var isDropTarget = false
    var preview: URL?
    var showsHidden = false { didSet { Task { await reload() } } }
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pending: Task<Void, Never>?

    var canGoBack: Bool { !history.isEmpty }
    var selected: [RemoteItem] { items.filter { selection.contains($0.id) } }
    static func name(_ url: URL) -> String { FileManager.default.displayName(atPath: url.path) }

    /// From the home folder down, or from the top of the disk for everything else.
    var steps: [(name: String, path: String)] {
        let home = Self.home.path, path = folder.path
        let isHome = path == home || path.hasPrefix(home + "/")
        var step = isHome ? home : ""
        return [(Self.name(URL(fileURLWithPath: isHome ? home : "/")), isHome ? home : "/")]
            + path.dropFirst(step.count).split(separator: "/").map { step += "/" + $0; return (Self.name(URL(fileURLWithPath: step)), step) }
    }

    func start() async { if watcher == nil { await reload() } }

    func go(to new: URL, remember: Bool = true) async {
        if remember, new.path != folder.path { history.append(folder) }
        folder = new
        selection = []
        items = []
        await reload()
        watch()
    }

    func back() async { if let last = history.popLast() { await go(to: last, remember: false) } }

    func open(_ item: RemoteItem) async {
        let url = URL(fileURLWithPath: item.path)
        if item.opensAsFolder { await go(to: url) } else { preview = url }
    }

    func reload() async {
        let folder = folder, hidden = showsHidden
        isLoading = true
        let found = await Task.detached { Result { try Self.list(folder, hidden) } }.value
        isLoading = false
        guard folder == self.folder else { return }
        switch found {
        case .success(let list): (items, unreadable) = (list, nil)
        case .failure(let error): (items, unreadable) = ([], error.localizedDescription)
        }
        selection.formIntersection(items.map(\.id))
        if watcher == nil { watch() }
    }

    nonisolated private static func list(_ folder: URL, _ hidden: Bool) throws -> [RemoteItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)).compactMap { url in
            let values = try? url.resourceValues(forKeys: keys), name = url.lastPathComponent
            // Web files with a dot matter here, everything else hidden only disturbs.
            if values?.isHidden == true, !hidden, name != ".htaccess" { return nil }
            var isFolder = values?.isDirectory == true
            if values?.isSymbolicLink == true { isFolder = (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            return RemoteItem(name: name, path: url.path, kind: isFolder ? .folder : .file,
                              size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate)
        }
    }

    /// Shows changes made in the Finder or by a download.
    private func watch() {
        watcher?.cancel()
        watcher = nil
        let file = Darwin.open(folder.path, O_EVTONLY)
        guard file >= 0 else { return }
        let new = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .delete, .rename], queue: .main)
        new.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending?.cancel()
                self.pending = Task { try? await Task.sleep(for: .seconds(0.3)); if !Task.isCancelled { await self.reload() } }
            }
        }
        new.setCancelHandler { close(file) }
        new.resume()
        watcher = new
    }
}

/// The left side of the double view.
struct MacPane: View {
    @Bindable var mac: MacFolder
    let browser: Browser
    @UIState private var picksFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header.fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ColumnTitles(order: $mac.order, showsDate: false)
                MacTable(mac: mac, items: mac.items, selection: $mac.selection, upload: upload) { browser.download($0, to: $1) }
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .overlay {
                        if let why = mac.unreadable {
                            Notice(symbol: "lock", title: L("Cannot be read", "Nicht lesbar"), text: why) {}.allowsHitTesting(false)
                        } else if mac.items.isEmpty && !mac.isLoading {
                            Notice(symbol: "folder", title: L("This folder is empty", "Dieser Ordner ist leer"), text: L("Drag files from the server here.", "Ziehe Dateien vom Server hierher.")) {}.allowsHitTesting(false)
                        }
                    }
            }
            .card()
        }
        .padding(.leading, 24).padding(.trailing, 12).padding(.top, 6).padding(.bottom, 20)
        .overlay { if mac.isDropTarget { DropFrame(title: L("Drop to download", "Loslassen zum Laden"), folder: MacFolder.name(mac.folder)).transition(.opacity) } }
        .animation(.easeOut(duration: 0.12), value: mac.isDropTarget)
        .quickLookPreview($mac.preview)
        .fileImporter(isPresented: $picksFolder, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { Task { await mac.go(to: url) } } }
        .task { await mac.start() }
    }

    private func upload(_ items: [RemoteItem]) { Task { await browser.upload(items.map { URL(fileURLWithPath: $0.path) }) } }

    private var counts: String {
        if !mac.selection.isEmpty { return L("\(mac.selection.count) selected", "\(mac.selection.count) ausgewählt") }
        return L(mac.items.count, ("item", "items"), ("Objekt", "Objekte"))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Button(L("Back", "Zurück"), systemImage: "chevron.left") { Task { await mac.back() } }
                    .buttonStyle(IconButton(size: 26)).disabled(!mac.canGoBack).help(L("Back", "Zurück")).padding(.leading, -8)
                PathBar(steps: mac.steps) { path in Task { await mac.go(to: URL(fileURLWithPath: path)) } }
            }
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(MacFolder.name(mac.folder)).display(32).lineLimit(1).minimumScaleFactor(0.6).truncationMode(.middle).frame(height: 40)
                    HStack(spacing: 6) {
                        Image(systemName: "laptopcomputer").font(.system(size: 11)).foregroundStyle(Ink.greenText)
                        Text(L("This Mac  ·  ", "Dieser Mac  ·  ") + counts).lineLimit(1)
                    }
                    .font(.system(size: 13)).foregroundStyle(Ink.dim)
                }
                Spacer(minLength: 8)
                Menu {
                    place(L("Desktop", "Schreibtisch"), "menubar.dock.rectangle", .desktopDirectory)
                    place(L("Documents", "Dokumente"), "doc", .documentsDirectory)
                    place("Downloads", "arrow.down.circle", .downloadsDirectory)
                    place(L("Pictures", "Bilder"), "photo", .picturesDirectory)
                    place(L("Home", "Privat"), "house", .homeDirectory)
                    Divider()
                    Button(L("Other folder …", "Anderer Ordner …"), systemImage: "folder") { picksFolder = true }
                    Toggle(L("Show hidden files", "Versteckte Dateien zeigen"), isOn: $mac.showsHidden)
                } label: { Label(L("Choose place", "Ort wählen"), systemImage: "folder") }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconButton()).fixedSize().help(L("Choose a place on this Mac", "Ort auf diesem Mac wählen"))
                Button { upload(mac.selected) } label: { Label(L("Upload", "Hochladen"), systemImage: "arrow.right") }
                    .buttonStyle(FlatButton(isMain: true)).fixedSize().disabled(mac.selection.isEmpty).help(L("Upload the selection to the folder on the right", "Auswahl in den Ordner rechts hochladen"))
            }
        }
    }

    private func place(_ title: String, _ symbol: String, _ url: URL) -> some View {
        Button(title, systemImage: symbol) { Task { await mac.go(to: url) } }
    }
}

private struct MacTable: NSViewRepresentable {
    let mac: MacFolder
    let items: [RemoteItem]
    @Binding var selection: Set<String>
    let upload: ([RemoteItem]) -> Void
    let receive: ([RemoteItem], URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(mac) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let (scroll, table) = KeyTable.make(L("Files on this Mac", "Dateien auf diesem Mac"))
        table.dataSource = c
        table.delegate = c
        table.target = c
        table.doubleAction = #selector(Coordinator.doubleClick)
        table.menu?.delegate = c
        table.showHint = { [mac] in mac.isDropTarget = $0 }
        table.openRow = { [weak c] in c?.open($0) }
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.registerForDraggedTypes(NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        c.table = table
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let c = context.coordinator
        c.selectionChanged = { selection = $0 }
        c.upload = upload
        c.receive = receive
        c.show(items, selection, mac.order)
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        let mac: MacFolder
        weak var table: KeyTable?
        var selectionChanged: (Set<String>) -> Void = { _ in }
        var upload: ([RemoteItem]) -> Void = { _ in }
        var receive: ([RemoteItem], URL) -> Void = { _, _ in }
        private var source: [RemoteItem] = [], rows: [RemoteItem] = [], order = SortOrder(), isUpdating = false

        init(_ mac: MacFolder) { self.mac = mac }

        func show(_ items: [RemoteItem], _ selection: Set<String>, _ order: SortOrder) {
            guard let table else { return }
            isUpdating = true
            if items != source || order != self.order {
                (source, self.order, rows) = (items, order, order.sorted(items))
                table.reloadData()
            }
            let wanted = IndexSet(rows.indices.filter { selection.contains(rows[$0].id) })
            if wanted != table.selectedRowIndexes { table.selectRowIndexes(wanted, byExtendingSelection: false) }
            isUpdating = false
        }

        func open(_ row: Int) { let item = rows[row], mac = mac; Task { await mac.open(item) } }
        @objc func doubleClick() { if let row = table?.clickedRow, rows.indices.contains(row) { open(row) } }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? { column.map { KeyTable.cell(tableView, $0, rows[row]) } }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { QuietRow() }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table else { return }
            selectionChanged(Set(table.selectedRowIndexes.map { rows[$0].id }))
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { URL(fileURLWithPath: rows[row].path) as NSURL }

        private func folder(_ row: Int, _ operation: NSTableView.DropOperation) -> URL? {
            operation == .on && rows.indices.contains(row) && rows[row].opensAsFolder ? URL(fileURLWithPath: rows[row].path) : nil
        }

        /// Takes files from the server list only. Moving files around on the Mac is for the Finder.
        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            guard mac.unreadable == nil, let from = info.draggingSource as? KeyTable, from !== tableView, !from.dragged.isEmpty else { return [] }
            if folder(row, operation) == nil { tableView.setDropRow(-1, dropOperation: .on) }
            return .copy
        }
        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation operation: NSTableView.DropOperation) -> Bool {
            guard let from = info.draggingSource as? KeyTable, !from.dragged.isEmpty else { return false }
            receive(from.dragged, folder(row, operation) ?? mac.folder)
            return true
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            if !table.selectedRowIndexes.contains(table.clickedRow) { table.selectRowIndexes([table.clickedRow], byExtendingSelection: false) }
            let chosen = table.selectedRowIndexes.map { rows[$0] }, mac = mac, upload = upload
            if chosen.count == 1 {
                menu.addItem(ActionItem(title: chosen[0].opensAsFolder ? L("Open", "Öffnen") : L("Preview", "Vorschau"), symbol: chosen[0].opensAsFolder ? "folder" : "eye") { Task { await mac.open(chosen[0]) } })
            }
            menu.addItem(ActionItem(title: L("Upload", "Hochladen"), symbol: "arrow.right.circle") { upload(chosen) })
            menu.addItem(ActionItem(title: L("Show in Finder", "Im Finder zeigen"), symbol: "magnifyingglass") {
                NSWorkspace.shared.activateFileViewerSelecting(chosen.map { URL(fileURLWithPath: $0.path) })
            })
        }
    }
}
