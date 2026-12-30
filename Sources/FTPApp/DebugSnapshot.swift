#if DEBUG
import AppKit
import FTPCore

/// Debug builds only: lets a script look at the app without screen recording rights.
/// FTPTOOL_SNAP=<folder> runs a short tour with the first server and saves a picture of every step.
@MainActor
enum DebugSnapshot {
    static func startIfAsked(_ app: AppModel) {
        guard let folder = ProcessInfo.processInfo.environment["FTPTOOL_SNAP"] else { return }
        if let look = ProcessInfo.processInfo.environment["FTPTOOL_LOOK"] { NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        NSApp.activate(ignoringOtherApps: true)
        Task {
            func snap(_ name: String) async {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(1.2))
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                      let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { print("no window"); return }
                let shown = window.attachedSheet ?? window
                guard let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(shown.windowNumber), 1)?.takeRetainedValue() else { print("no image"); return }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            }
            await snap("0-start")
            app.selection = app.servers.first { $0.user.isEmpty && !$0.host.hasSuffix(".invalid") }?.id
            await snap("1-root")
            guard let browser = app.browser else { exit(1) }
            await browser.go(to: L("/images", "/bilder"))
            browser.selection = Set(browser.items.filter { $0.kind == .file }.prefix(2).map(\.id))
            await snap("2-folder")
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let root = window.contentView?.superview {
                // Clicks in the top bar: search field and back button have to work beneath the title bar.
                func click(_ x: CGFloat, _ y: CGFloat) async {
                    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: root.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map { NSApp.postEvent($0, atStart: false) }
                    }
                    try? await Task.sleep(for: .seconds(0.8))
                }
                app.showsMac = false
                await click(862, 139)
                let double = app.showsMac
                app.showsMac = false
                try? await Task.sleep(for: .seconds(0.5))
                await click(822, 139)
                let control = browser.asksFolderName
                browser.asksFolderName = false
                try? await Task.sleep(for: .seconds(0.8))
                await click(960, 26)
                let field = window.firstResponder is NSTextView
                await click(268, 71)
                let went = browser.path == "/"
                if went { await browser.go(to: L("/images", "/bilder")); browser.selection = Set(browser.items.filter { $0.kind == .file }.prefix(2).map(\.id)) }
                try? "double view button: \(double), new folder button: \(control), search field: \(field), back button: \(went), close button: \(root.hitTest(NSPoint(x: 26, y: root.bounds.height - 26)) === window.standardWindowButton(.closeButton))\n"
                    .write(toFile: folder + "/clicks.txt", atomically: true, encoding: .utf8)
            }
            let file = FileManager.default.temporaryDirectory.appending(path: L("beach.jpg", "Strand.jpg"))
            try? Data(count: 4_000_000).write(to: file)
            await browser.upload([file])
            await snap("3-uploaded")
            await browser.upload([file])
            await snap("4-conflict")
            if let pending = browser.pendingUpload { browser.pendingUpload = nil; browser.start(pending, .keepBoth) }
            await snap("5-both")
            let film = FileManager.default.temporaryDirectory.appending(path: L("summer-party.mov", "Sommerfest.mov"))
            FileManager.default.createFile(atPath: film.path, contents: nil)
            truncate(film.path, 1_480_000_000)
            app.transfers.clearFinished()
            await browser.upload([film])
            await snap("5b-running")
            app.transfers.active.forEach { $0.stop.set() }
            try? await Task.sleep(for: .seconds(1))
            try? FileManager.default.removeItem(at: film)
            app.transfers.clearFinished()
            browser.isDropTarget = true
            await snap("6-drop")
            browser.isDropTarget = false
            // Double view: up and down between a folder on this Mac and the server.
            let here = URL(fileURLWithPath: MacFolder.home.path + L("/Summer party", "/Fotos Sommerfest"))
            try? FileManager.default.createDirectory(at: here.appending(path: L("Best of", "Auswahl")), withIntermediateDirectories: true)
            for i in 1...9 { try? Data(count: 2_000_000 + i * 310_000).write(to: here.appending(path: "Party_0\(i).jpg")) }
            for name in [".DS_Store", ".htaccess"] { try? Data("x".utf8).write(to: here.appending(path: name)) }
            browser.selection = []
            app.showsMac = true
            await app.mac.go(to: here)
            app.mac.selection = [here.path + "/Party_01.jpg", here.path + "/Party_02.jpg"]
            await snap("13-double")
            print("DOUBLE hidden files right:", app.mac.items.contains { $0.name == ".htaccess" } && !app.mac.items.contains { $0.name == ".DS_Store" })
            await browser.upload(app.mac.selected.map { URL(fileURLWithPath: $0.path) })
            try? await Task.sleep(for: .seconds(1.5))
            print("DOUBLE uploaded:", browser.items.filter { $0.name.hasPrefix("Party_0") }.count == 2)
            let lists = tables(NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.contentView?.superview)
            if lists.count == 2, let left = lists.first(where: { $0.accessibilityLabel() == L("Files on this Mac", "Dateien auf diesem Mac") }), let right = lists.first(where: { $0 !== left }) {
                right.dragged = browser.items.filter { $0.name == L("cover.jpg", "titel.jpg") || $0.name == "Party_01.jpg" }
                let drag = FakeDrag(NSPasteboard(name: .init("ftp-tool-test-\(getpid())")), from: right)
                let own = FakeDrag(NSPasteboard(name: .init("ftp-tool-test-\(getpid())")), from: left)
                print("DOUBLE drop:", left.dataSource?.tableView?(left, validateDrop: drag, proposedRow: -1, proposedDropOperation: .on) == .copy,
                      left.dataSource?.tableView?(left, acceptDrop: drag, row: -1, dropOperation: .on) == true,
                      "own files refused:", left.dataSource?.tableView?(left, validateDrop: own, proposedRow: -1, proposedDropOperation: .on) == [])
                try? await Task.sleep(for: .seconds(2))
                // The list on the left has to notice the new files by itself, and nothing gets overwritten.
                print("DOUBLE downloaded:", app.mac.items.filter { $0.name == L("cover.jpg", "titel.jpg") || $0.name.hasPrefix("Party_01") }.map { "\($0.name) \($0.size)" })
            } else { print("DOUBLE no tables", lists.count) }
            await app.mac.go(to: here.appending(path: L("Best of", "Auswahl")))
            await app.mac.back()
            print("DOUBLE back:", app.mac.folder.path == here.path, app.mac.steps.map(\.name).suffix(1))
            await snap("14-double-after")
            // The language changes while the app runs, and the connection stays.
            let asked = Language.test
            Language.test = nil
            for (language, word) in [(Language.de, "Hochladen"), (.en, "Upload")] {
                app.language = language
                await snap("15-switched-\(language.rawValue)")
                let menu = NSApp.mainMenu?.items.first?.submenu
                if let menu {
                    menu.delegate?.menuWillOpen?(menu)
                    menu.delegate?.menuNeedsUpdate?(menu)
                    menu.update()
                    try? await Task.sleep(for: .seconds(0.3))
                }
                print("MENU", menu?.delegate as Any, app.language, menu?.items.map { $0.title + ($0.submenu.map { "[" + $0.items.map { $0.title + ($0.state == .on ? "*" : "") }.joined(separator: ",") + "]" } ?? "") } ?? [])
                print("LANGUAGE \(language.rawValue):", L("Upload", "Hochladen") == word, app.browser === browser, browser.state == .ready)
            }
            app.language = .system
            Language.test = asked
            app.showsMac = false
            browser.deleting = browser.items.filter { $0.name.hasPrefix(L("beach", "Strand")) }
            
            let doomed = browser.deleting
            browser.deleting = []
            await browser.delete(doomed)
            app.editing = app.newServer()
            await snap("7-editor")
            app.editing = nil
            try? await Task.sleep(for: .seconds(0.6))
            app.showsClaudeHelp = true
            await snap("8-claude")
            app.showsClaudeHelp = false
            await dragTest(browser, folder)
            app.selection = app.servers.first { $0.host.hasSuffix(".invalid") }?.id
            try? await Task.sleep(for: .seconds(2))
            await snap("9-failed")

            // SFTP with password and unknown key, through the real password helper.
            app.selection = app.servers.first { $0.name == "SFTP" }?.id
            await snap("10-password")
            if let sftp = app.browser, let password = ProcessInfo.processInfo.environment["FTPTOOL_SNAP_PASSWORD"] {
                sftp.asksPassword = false
                try? await Task.sleep(for: .seconds(0.6))
                await sftp.connect(password: password)
                await snap("11-hostkey")
                if let key = sftp.hostKey { sftp.hostKey = nil; await sftp.trust(key) }
                await dragTest(sftp, folder)
                await snap("12-sftp")
                sftp.disconnect()
            }
            browser.disconnect()
            exit(0)
        }
    }

    private static func tables(_ view: NSView?) -> [KeyTable] {
        guard let view else { return [] }
        return (view as? KeyTable).map { [$0] } ?? view.subviews.flatMap(tables)
    }

    /// Runs the drop and drag code with a pasteboard instead of a mouse.
    private static func dragTest(_ browser: Browser, _ folder: String) async {
        try? await Task.sleep(for: .seconds(1))
        func find(_ view: NSView?) -> NSTableView? {
            guard let view else { return nil }
            if let table = view as? NSTableView, table.tableColumns.count == 3 { return table }
            return view.subviews.lazy.compactMap(find).first
        }
        guard let table = find(NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.contentView?.superview),
              let files = table.dataSource as? FileTable.Coordinator else { return print("DRAG no table") }
        let source = URL(fileURLWithPath: folder + "/gezogen ü.txt")
        try? Data("gezogen".utf8).write(to: source)
        let board = NSPasteboard(name: .init("ftp-tool-test-\(getpid())"))
        board.clearContents()
        board.writeObjects([source as NSURL])
        let drag = FakeDrag(board)
        print("DRAG in accepted:", files.tableView(table, validateDrop: drag, proposedRow: -1, proposedDropOperation: .on) == .copy,
              files.tableView(table, acceptDrop: drag, row: -1, dropOperation: .on))
        // The hint over the list has to go away, whatever macOS reports about the end of the drag.
        if let table = table as? KeyTable {
            table.hint(true)
            let shown = browser.isDropTarget
            try? await Task.sleep(for: .seconds(0.6))
            print("DRAG hint without an end: shown \(shown), gone \(!browser.isDropTarget)")
        }
        try? await Task.sleep(for: .seconds(2))
        guard let row = (0..<table.numberOfRows).first(where: { ((table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "").hasPrefix("gezogen") }),
              let promise = files.tableView(table, pasteboardWriterForRow: row) as? NSFilePromiseProvider else { return print("DRAG not on server") }
        let target = URL(fileURLWithPath: folder + "/zurück.txt")
        try? FileManager.default.removeItem(at: target)
        let error: Error? = await withCheckedContinuation { c in files.filePromiseProvider(promise, writePromiseTo: target) { c.resume(returning: $0) } }
        print("DRAG out:", error?.localizedDescription ?? "ok", (try? String(contentsOf: target, encoding: .utf8)) ?? "-")
    }
}

private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let source: Any?
    init(_ board: NSPasteboard, from source: Any? = nil) { draggingPasteboard = board; self.source = source }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { source }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
#endif
