import FTPCore
import QuickLook
import SwiftUI

struct BrowserView: View {
    @Bindable var browser: Browser
    let app: AppModel
    @UIState private var picksFiles = false

    var body: some View {
        content
            .navigationTitle(browser.server.displayName)
            .task { if browser.state == .idle { await browser.connect() } }
            .quickLookPreview($browser.preview)
            .problem($browser.problem)
            .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await browser.upload(urls) } }
            }
            .modifier(Questions(browser: browser, app: app))
    }

    @ViewBuilder private var content: some View {
        switch browser.state {
        case .ready:
            HStack(spacing: 0) {
                if app.showsMac { MacPane(mac: app.mac, browser: browser).frame(maxWidth: .infinity) }
                files.frame(maxWidth: .infinity)
            }
        case .connecting: Notice(symbol: "", title: L("Connecting …", "Verbinden …"), text: browser.server.shownHost, isBusy: true) {}
        case .idle:
            Notice(symbol: "bolt.horizontal", title: L("Disconnected", "Getrennt"), text: browser.server.shownHost) {
                Button(L("Connect", "Verbinden")) { Task { await browser.connect() } }.buttonStyle(FlatButton(isMain: true))
            }
        case .failed(let why):
            Notice(symbol: "wifi.exclamationmark", title: L("No connection", "Keine Verbindung"), text: why) {
                Button(L("Try again", "Erneut versuchen")) { Task { await browser.connect() } }.buttonStyle(FlatButton(isMain: true))
                if !browser.server.user.isEmpty { Button(L("Enter password", "Passwort eingeben")) { browser.asksPassword = true }.buttonStyle(FlatButton()) }
                Button(L("Edit server", "Server bearbeiten")) { app.editing = browser.current }.buttonStyle(FlatButton())
            }
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 18) {
            header.fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ColumnTitles(order: $browser.order, showsDate: !app.showsMac)
                FileTable(browser: browser, items: browser.visible, selection: $browser.selection, showsDate: !app.showsMac)
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .overlay {
                        if browser.visible.isEmpty && !browser.isLoading {
                            Notice(symbol: browser.search.isEmpty ? "folder" : "magnifyingglass", title: browser.search.isEmpty ? L("This folder is empty", "Dieser Ordner ist leer") : L("Nothing found", "Nichts gefunden"),
                                   text: browser.search.isEmpty ? L("Drag photos or folders here.", "Ziehe Fotos oder Ordner hierher.") : L("No name matches “\(browser.search)”.", "Kein Name passt zu „\(browser.search)“.")) {}
                                .allowsHitTesting(false)
                        }
                    }
            }
            .card()
        }
        .padding(.leading, app.showsMac ? 12 : 24).padding(.trailing, 24).padding(.top, 6).padding(.bottom, 20)
        .overlay { if browser.isDropTarget { DropFrame(folder: title).transition(.opacity) } }
        .animation(.easeOut(duration: 0.12), value: browser.isDropTarget)
    }

    private var title: String { browser.path == "/" ? browser.server.displayName : RemotePath.name(browser.path) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Button(L("Back", "Zurück"), systemImage: "chevron.left") { Task { await browser.back() } }
                    .buttonStyle(IconButton(size: 26)).disabled(!browser.canGoBack).help(L("Back", "Zurück")).padding(.leading, -8)
                PathBar(steps: steps) { path in Task { await browser.go(to: path) } }
            }
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).display(32).lineLimit(1).minimumScaleFactor(0.6).truncationMode(.middle).frame(height: 40)
                    HStack(spacing: 6) {
                        Image(systemName: browser.server.proto == .ftp ? "lock.open" : "lock").font(.system(size: 11))
                            .foregroundStyle(browser.server.proto == .ftp ? Ink.alarm : Ink.greenText)
                        Text((browser.server.proto == .sftp ? "SFTP" : browser.server.proto == .ftp ? L("FTP, not encrypted", "FTP, unverschlüsselt") : "FTPS") + "  ·  "
                            + (browser.selection.isEmpty ? counts : L("\(browser.selection.count) selected, \(size(browser.selected))", "\(browser.selection.count) ausgewählt, \(size(browser.selected))"))).lineLimit(1)
                    }
                    .font(.system(size: 13)).foregroundStyle(Ink.dim)
                }
                Spacer(minLength: 12)
                if browser.isLoading { ProgressView().controlSize(.small).frame(height: 32) }
                Button(L("Refresh", "Aktualisieren"), systemImage: "arrow.clockwise") { Task { await browser.reload() } }.buttonStyle(IconButton()).help(L("Refresh", "Aktualisieren"))
                Button(L("New folder", "Neuer Ordner"), systemImage: "folder.badge.plus") { browser.asksFolderName = true }.buttonStyle(IconButton()).help(L("New folder", "Neuer Ordner"))
                Button(L("Double view", "Doppelansicht"), systemImage: "rectangle.split.2x1") { app.showsMac.toggle() }.buttonStyle(IconButton())
                    .help(app.showsMac ? L("Show only the server", "Nur den Server zeigen") : L("Show this Mac next to it", "Diesen Mac daneben zeigen"))
                if app.showsMac {
                    Button { browser.download(browser.selected, to: app.mac.folder) } label: { Label(L("Download", "Laden"), systemImage: "arrow.left") }
                        .buttonStyle(FlatButton()).fixedSize().disabled(browser.selection.isEmpty || app.mac.unreadable != nil).help(L("Download the selection to the folder on the left", "Auswahl in den Ordner links laden"))
                } else {
                    Button { browser.download(browser.selected, to: .downloadsDirectory) } label: { Label(L("Download", "Laden"), systemImage: "arrow.down") }
                        .buttonStyle(FlatButton()).disabled(browser.selection.isEmpty).help(L("Download the selection to “Downloads”", "Auswahl in „Downloads“ laden"))
                    Button { picksFiles = true } label: { Label(L("Upload", "Hochladen"), systemImage: "arrow.up") }.buttonStyle(FlatButton(isMain: true)).help(L("Upload files", "Dateien hochladen"))
                }
            }
        }
    }

    private var counts: String {
        if app.showsMac { return L(browser.items.count, ("item", "items"), ("Objekt", "Objekte")) } // Less room.
        let folders = browser.items.filter(\.opensAsFolder).count, files = browser.items.count - folders
        return (folders > 0 ? L(folders, ("folder", "folders"), ("Ordner", "Ordner")) + ", " : "") + L(files, ("file", "files"), ("Datei", "Dateien")) + (files > 0 ? ", \(size(browser.items))" : "")
    }

    private func size(_ items: [RemoteItem]) -> String {
        items.filter { !$0.opensAsFolder }.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file))
    }

    private var steps: [(name: String, path: String)] {
        var path = ""
        return [(browser.server.displayName, "/")] + browser.path.split(separator: "/").map { path += "/" + $0; return (String($0), path) }
    }
}

/// Column titles above a file list. A click sorts.
struct ColumnTitles: View {
    @Binding var order: SortOrder
    let showsDate: Bool

    var body: some View {
        HStack(spacing: 0) {
            column("Name", .name).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            column(L("Size", "Größe"), .size).padding(.trailing, 12).frame(width: FileTable.sizeWidth, alignment: .trailing)
            if showsDate { column(L("Modified", "Geändert"), .date).padding(.trailing, 12).frame(width: FileTable.dateWidth, alignment: .trailing) }
        }
        .padding(.horizontal, 6).frame(height: 36)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func column(_ title: String, _ key: SortOrder.Key) -> some View {
        let isActive = order.key == key
        return Button { order.choose(key) } label: {
            HStack(spacing: 4) {
                Text(title)
                if isActive { Image(systemName: order.isAscending ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)) }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(isActive ? Ink.text : Ink.dim).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Everything the app asks while browsing.
private struct Questions: ViewModifier {
    @Bindable var browser: Browser
    let app: AppModel
    @UIState private var name = ""

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $browser.asksPassword) { PasswordSheet(browser: browser) }
            .sheet(item: $browser.hostKey) { key in
                TrustSheet(title: L("Is this your server?", "Ist das dein Server?"),
                           text: L("\(Brand.name) is connecting to \(browser.server.host) for the first time. Many web hosts show the fingerprint in their customer area. If it matches, the connection is safe.", "\(Brand.name) verbindet sich zum ersten Mal mit \(browser.server.host). Viele Anbieter zeigen den Fingerabdruck im Kundenbereich. Stimmt er überein, ist die Verbindung sicher."),
                           rows: [(L("Type", "Art"), key.type), (L("Fingerprint", "Fingerabdruck"), key.fingerprint)]) { await browser.trust(key) }
            }
            .sheet(item: $browser.certificate) { info in
                TrustSheet(title: L("Certificate not confirmed", "Zertifikat nicht bestätigt"),
                           text: L("macOS cannot check whether \(browser.server.host) is genuine. With your own servers this is often normal. With web hosts such as Strato or IONOS, better cancel and check the address.", "macOS kann nicht prüfen, ob \(browser.server.host) echt ist. Bei eigenen Servern ist das oft normal. Bei Anbietern wie Strato oder IONOS lieber abbrechen und die Adresse prüfen."),
                           rows: [(L("Issued to", "Ausgestellt für"), info.subject), ("SHA-256", info.fingerprint)]) { await browser.trust(info) }
            }
            .alert(L("New folder", "Neuer Ordner"), isPresented: $browser.asksFolderName) {
                TextField("Name", text: $name)
                Button(L("Create", "Anlegen")) { let n = name; Task { await browser.makeFolder(n) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
            .alert(L("Rename", "Umbenennen"), isPresented: $browser.renaming.isPresent(), presenting: browser.renaming) { item in
                TextField("Name", text: $name)
                Button(L("Rename", "Umbenennen")) { let n = name; Task { await browser.rename(item, to: n) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
            .onChange(of: browser.renaming) { _, item in if let item { name = item.name } }
            .onChange(of: browser.asksFolderName) { _, asks in if asks { name = "" } }
            .confirmationDialog(browser.deleting.count == 1 ? L("Delete “\(browser.deleting[0].name)”?", "„\(browser.deleting[0].name)“ löschen?")
                                    : L("Delete \(browser.deleting.count) items?", "\(browser.deleting.count) Objekte löschen?"),
                                isPresented: Binding(get: { !browser.deleting.isEmpty }, set: { if !$0 { browser.deleting = [] } }),
                                presenting: browser.deleting) { items in
                Button(L("Delete", "Löschen"), role: .destructive) { Task { await browser.delete(items) } }
            } message: { items in
                Text(items.contains { $0.kind == .folder }
                    ? L("Everything inside the folders is deleted too. There is no trash on the server.", "Auch der ganze Inhalt der Ordner wird gelöscht. Auf dem Server gibt es keinen Papierkorb.")
                    : L("There is no trash on the server.", "Auf dem Server gibt es keinen Papierkorb."))
            }
            .confirmationDialog(L("Already there", "Gibt es dort schon"), isPresented: Binding(get: { browser.pendingUpload != nil }, set: { if !$0 { cancelUpload() } }),
                                presenting: browser.pendingUpload) { upload in
                Button(L("Keep both", "Beide behalten")) { start(upload, .keepBoth) }
                Button(L("Skip existing", "Vorhandene überspringen")) { start(upload, .skip) }
                Button(L("Replace", "Ersetzen"), role: .destructive) { start(upload, .replace) }
                Button(L("Cancel", "Abbrechen"), role: .cancel) { cancelUpload() }
            } message: { upload in
                Text(upload.conflicts.prefix(5).joined(separator: ", ") + (upload.conflicts.count > 5 ? L(" and \(upload.conflicts.count - 5) more", " und \(upload.conflicts.count - 5) weitere") : "")
                    + L(". Folders are merged; your choice applies to the files inside.", ". Ordner werden zusammengeführt; die Auswahl gilt für die Dateien darin."))
            }
    }

    private func start(_ upload: Browser.Upload, _ rule: ConflictRule) {
        browser.pendingUpload = nil
        browser.start(upload, rule)
    }

    private func cancelUpload() {
        // SwiftUI also closes the dialog this way after a choice; then nothing is pending any more.
        guard let upload = browser.pendingUpload else { return }
        Task { @MainActor in
            guard browser.pendingUpload?.id == upload.id else { return }
            browser.pendingUpload = nil
            browser.discard(upload)
        }
    }
}

extension HostKey: Identifiable { public var id: String { fingerprint } }
extension CertificateInfo: Identifiable { public var id: String { fingerprint } }

private struct TrustSheet: View {
    let title: String, text: String
    let rows: [(String, String)]
    let accept: () async -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).display(22)
            Text(text).fixedSize(horizontal: false, vertical: true)
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.0).font(.caption).foregroundStyle(.secondary)
                    Text(row.1).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { dismiss() }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button(L("Trust and connect", "Vertrauen und verbinden")) { dismiss(); Task { await accept() } }.buttonStyle(FlatButton(isMain: true))
            }
        }
        .padding(22)
        .frame(width: 500).sheetLook()
    }
}

private struct PasswordSheet: View {
    let browser: Browser
    @UIState private var password = ""
    @UIState private var saves = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(browser.server.keyPath.isEmpty ? L("Password for \(browser.server.displayName)", "Passwort für \(browser.server.displayName)") : L("Passphrase of the key", "Passphrase des Schlüssels")).display(22)
            SecureField(L("Password", "Passwort"), text: $password).textFieldStyle(.roundedBorder).onSubmit(connect)
            Toggle(L("Save in keychain", "Im Schlüsselbund sichern"), isOn: $saves)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { dismiss() }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button(L("Connect", "Verbinden"), action: connect).buttonStyle(FlatButton(isMain: true)).keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400).sheetLook()
    }

    private func connect() {
        guard !password.isEmpty else { return }
        if saves {
            do { try Passwords.save(password, for: browser.server) } catch { browser.problem = error.localizedDescription }
        }
        dismiss()
        Task { await browser.connect(password: password) }
    }
}

struct PathBar: View {
    let steps: [(name: String, path: String)]
    let go: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.dim) }
                    Button { go(step.path) } label: {
                        Text(step.name).font(.system(size: 13)).foregroundStyle(index == steps.count - 1 ? Ink.text : Ink.dim).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.never)
        .defaultScrollAnchor(.trailing, for: .sizeChanges).defaultScrollAnchor(.trailing, for: .initialOffset).id(steps.last?.path)
        .frame(height: 17)
    }
}

/// Running and finished transfers, in a card below the files.
struct TransferPanel: View {
    let center: TransferCenter
    @UIState private var isOpen = false

    private var shown: [TransferItem] {
        isOpen ? Array(center.items.prefix(30)) : center.active.last.map { [$0] } ?? Array(center.items.prefix(1))
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            if isOpen && shown.count > 3 {
                ScrollView { VStack(spacing: 14) { rows } }.frame(height: 210)
            } else { VStack(spacing: 14) { rows } }
            HStack(spacing: 2) {
                if center.items.count > 1 {
                    Button(isOpen ? L("Show less", "Weniger zeigen") : L("Show all", "Alle zeigen"), systemImage: isOpen ? "chevron.down" : "list.bullet") { isOpen.toggle() }
                        .help(isOpen ? L("Show less", "Weniger zeigen") : L("Show all \(center.items.count)", "Alle \(center.items.count) zeigen"))
                }
                if center.active.count < center.items.count {
                    Button(L("Hide finished", "Fertige ausblenden"), systemImage: "checkmark.circle") { center.clearFinished() }.help(L("Hide finished", "Fertige ausblenden"))
                }
            }
            .buttonStyle(IconButton()).frame(height: 40)
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 12)
        .card(16)
        .shadow(color: .black.opacity(0.06), radius: 12, y: 3)
        .padding(.horizontal, 24).padding(.bottom, 20)
    }

    private var rows: some View { ForEach(shown) { TransferRow(item: $0) } }
}

private struct TransferRow: View {
    let item: TransferItem

    var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9).fill(Ink.hover).frame(width: 40, height: 40)
                    .overlay { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(isFailed ? Ink.alarm : item.state == .cancelled ? Ink.dim : Ink.greenText) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text((item.isUpload ? L("to ", "nach ") : L("from ", "von ")) + item.serverName).font(.system(size: 12)).foregroundStyle(Ink.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 210)
            VStack(spacing: 8) {
                HStack {
                    Text(item.detail).foregroundStyle(isFailed ? Ink.alarm : Ink.dim).lineLimit(2).help(item.failures.prefix(20).joined(separator: "\n"))
                    Spacer()
                    if item.state == .running { Text(item.progress.fraction, format: .percent.precision(.fractionLength(0))).foregroundStyle(Ink.text) }
                }
                .font(.system(size: 12).monospacedDigit())
                if item.isActive { ProgressLine(value: item.progress.fraction) }
            }
            if item.isActive {
                Button(L("Cancel transfer", "Übertragung abbrechen"), systemImage: "xmark") { item.stop.set() }.buttonStyle(IconButton()).help(L("Cancel transfer", "Übertragung abbrechen"))
            } else if let url = item.result, item.state == .done {
                Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(FlatButton(isSmall: true))
            }
        }
    }

    private var isFailed: Bool { if case .failed = item.state { true } else { false } }

    private var symbol: String {
        switch item.state {
        case .waiting: "clock"
        case .running: item.isUpload ? "arrow.up" : "arrow.down"
        case .done: "checkmark"
        case .cancelled: "xmark"
        case .failed: "exclamationmark"
        }
    }
}
