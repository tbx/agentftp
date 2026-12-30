import FTPCore
import QuickLook
import SwiftUI

struct FTPToolApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @UIState private var app = AppModel()

    var body: some Scene {
        let _ = app.language // Menus are written anew when it changes.
        Window(Brand.name, id: "main") {
            MainView(app: app).id(app.language)
                .frame(minWidth: app.showsMac && app.browser != nil ? 1080 : 860, minHeight: 520)
                .onAppear {
                    delegate.app = app
                    #if DEBUG
                    DebugSnapshot.startIfAsked(app)
                    #endif
                }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("New server …", "Neuer Server …"), systemImage: "plus") { app.editing = app.newServer() }.keyboardShortcut("n")
                Button(L("New folder …", "Neuer Ordner …"), systemImage: "folder.badge.plus") { app.browser?.asksFolderName = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(app.browser?.state != .ready)
            }
            CommandGroup(before: .toolbar) {
                Toggle(L("Double view with this Mac", "Doppelansicht mit diesem Mac"), systemImage: "rectangle.split.2x1", isOn: $app.showsMac).keyboardShortcut("d")
                Button(L("Refresh", "Aktualisieren"), systemImage: "arrow.clockwise") { act { await $0.reload() } }.keyboardShortcut("r")
                Button(L("Enclosing folder", "Übergeordneter Ordner"), systemImage: "arrow.up") { act { await $0.go(to: RemotePath.parent($0.path)) } }.keyboardShortcut(.upArrow)
                Button(L("Back", "Zurück"), systemImage: "chevron.left") { act { await $0.back() } }.keyboardShortcut("[")
                Divider()
            }
            CommandGroup(after: .appSettings) {
                Button(L("Connect to Claude …", "Mit Claude verbinden …"), systemImage: "sparkles") { app.showsClaudeHelp = true }
                Picker(L("Language", "Sprache"), selection: $app.language) {
                    ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .id(app.language)
            }
            CommandGroup(replacing: .help) {}
        }
    }

    private func act(_ work: @escaping (Browser) async -> Void) {
        guard let browser = app.browser, browser.state == .ready else { return }
        Task { await work(browser) }
    }

    @MainActor final class Delegate: NSObject, NSApplicationDelegate {
        weak var app: AppModel?

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            guard let count = app?.transfers.active.count, count > 0 else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = L("A transfer is still running.", "Es läuft noch eine Übertragung.")
            alert.informativeText = L("Quitting will cancel it.", "Beim Beenden wird sie abgebrochen.")
            alert.addButton(withTitle: L("Keep transferring", "Weiter übertragen"))
            alert.addButton(withTitle: L("Quit anyway", "Trotzdem beenden"))
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
    }
}

struct MainView: View {
    @Bindable var app: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(app: app).frame(width: 248).background(Ink.sidebar.ignoresSafeArea())
            Rectangle().fill(Ink.line).frame(width: 1).ignoresSafeArea()
            VStack(spacing: 0) {
                Group {
                    if let browser = app.browser {
                        BrowserView(browser: browser, app: app).id(browser.server)
                    } else {
                        Welcome(app: app)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !app.transfers.items.isEmpty { TransferPanel(center: app.transfers) }
            }
        }
        .background(Ink.back.ignoresSafeArea())
        .foregroundStyle(Ink.text)
        .tint(Ink.greenText)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 7) {
                    Mark().fill(Ink.green).frame(width: 20, height: 18)
                    Text(Brand.name).display(17).foregroundStyle(Ink.text).fixedSize()
                }
                .padding(.leading, 4)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                if let browser = app.browser, browser.state == .ready { SearchBar(browser: browser) }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(item: $app.editing) { ServerEditor(app: app, server: $0) }
        .sheet(isPresented: $app.showsClaudeHelp) { ClaudeHelp() }
        .confirmationDialog(L("Remove “\(app.removing?.displayName ?? "")”?", "„\(app.removing?.displayName ?? "")“ entfernen?"), isPresented: $app.removing.isPresent(), presenting: app.removing) { server in
            Button(L("Remove", "Entfernen"), role: .destructive) { app.remove(server) }
        } message: { _ in Text(L("The entry and the saved password disappear from \(Brand.name). Nothing changes on the server.", "Der Eintrag und das gespeicherte Passwort verschwinden aus \(Brand.name). Auf dem Server ändert sich nichts.")) }
        .problem($app.problem)
    }
}

/// Search, in the title bar.
private struct SearchBar: View {
    @Bindable var browser: Browser
    @FocusState private var searches: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.dim)
            TextField(L("Search this folder", "In diesem Ordner suchen"), text: $browser.search).textFieldStyle(.plain).focused($searches)
                .onExitCommand { browser.search = ""; searches = false }
            if !browser.search.isEmpty {
                Button(L("Clear search", "Suche leeren"), systemImage: "xmark") { browser.search = "" }.buttonStyle(IconButton(size: 20))
            }
        }
        .font(.system(size: 13)).foregroundStyle(Ink.text)
        .padding(.horizontal, 11).frame(width: 240, height: 32)
        .background(Ink.card, in: .rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(searches ? Ink.green : Ink.line, lineWidth: 1) }
        .background { Button(L("Search", "Suchen")) { searches = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
        .padding(.trailing, 10)
    }
}

private struct Sidebar: View {
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { app.editing = app.newServer() } label: {
                SidebarRow(title: L("New server", "Neuer Server")) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22).background(Ink.green, in: .circle)
                }
            }
            .buttonStyle(.plain).padding(.horizontal, 8).padding(.top, 8)

            Text(L("Servers", "Server")).font(.system(size: 12)).foregroundStyle(Ink.dim).padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 1) {
                    ForEach(Array(app.servers.enumerated()), id: \.element.id) { index, server in
                        row(server, index + 1)
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.never)

            Rectangle().fill(Ink.line).frame(height: 1)
            claude.padding(8)
        }
    }

    @ViewBuilder private func row(_ server: Server, _ number: Int) -> some View {
        let isConnected = app.isConnected(server), isSelected = app.selection == server.id
        let button = Button { app.selection = server.id } label: {
            SidebarRow(title: server.displayName, isSelected: isSelected) { ServerTile(server: server) }
                .overlay(alignment: .trailing) {
                    Group {
                        if isConnected { Circle().fill(Ink.green).frame(width: 7, height: 7).help(L("Connected", "Verbunden")).accessibilityLabel(L("Connected", "Verbunden")) }
                        else if server.proto == .ftp {
                            Image(systemName: "lock.open").font(.system(size: 11)).foregroundStyle(Ink.alarm).help(L("Not encrypted: password and files can be read on the way.", "Unverschlüsselt: Passwort und Dateien sind unterwegs lesbar."))
                        }
                    }
                    .padding(.trailing, 11)
                }
        }
        .buttonStyle(.plain)
        .help(server.shownHost)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button(L("Edit …", "Bearbeiten …"), systemImage: "pencil") { app.editing = server }
            if isConnected { Button(L("Disconnect", "Trennen"), systemImage: "eject") { app.disconnect(server) } }
            Divider()
            Button(L("Remove …", "Entfernen …"), systemImage: "trash", role: .destructive) { app.removing = server }
        }
        if number < 10 { button.keyboardShortcut(KeyEquivalent(Character("\(number)"))) } else { button }
    }

    private var claude: some View {
        let open = app.servers.filter { $0.claude > .off }.count
        return Button { app.showsClaudeHelp = true } label: {
            SidebarRow(title: L("Connect to Claude", "Mit Claude verbinden"), text: open == 0 ? L("No access to servers", "Kein Zugriff auf Server") : L("Access to \(open) of \(app.servers.count) servers", "Zugriff auf \(open) von \(app.servers.count) Servern")) {
                Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(Ink.dim).frame(width: 22)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SidebarRow<Icon: View>: View {
    let title: String
    var text: String?
    var isSelected = false
    @ViewBuilder let icon: Icon
    @UIState private var hovers = false

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5)).lineLimit(1)
                if let text { Text(text).font(.system(size: 11.5)).foregroundStyle(Ink.dim).lineLimit(1) }
            }
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 8).frame(height: text == nil ? 34 : 46)
        .background(isSelected ? Ink.chosen : hovers ? Ink.hover : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovers = $0 }
    }
}

private struct Welcome: View {
    let app: AppModel

    var body: some View {
        VStack(spacing: 26) {
            HStack(spacing: 14) {
                Mark().fill(Ink.green).frame(width: 40, height: 36)
                Text(app.servers.isEmpty ? L("Welcome to \(Brand.name)", "Willkommen bei \(Brand.name)") : L("Where should the files go?", "Wohin sollen die Dateien?")).display(34)
            }
            if app.servers.isEmpty {
                Text(L("Add your first server. Then just drag files into it.", "Lege deinen ersten Server an. Danach ziehst du Dateien einfach hinein.")).font(.system(size: 14)).foregroundStyle(Ink.dim)
                Button(L("Add server", "Server anlegen")) { app.editing = app.newServer() }.buttonStyle(FlatButton(isMain: true))
            } else {
                VStack(spacing: 0) {
                    ForEach(app.servers.prefix(6)) { server in
                        if server.id != app.servers.first?.id { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 56) }
                        ServerLine(server: server) { app.selection = server.id }
                    }
                }
                .card(16).frame(width: 460)
                .shadow(color: .black.opacity(0.05), radius: 14, y: 4)
            }
        }
        .padding(.bottom, 52)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct ServerLine: View {
        let server: Server
        let open: () -> Void
        @UIState private var hovers = false

        var body: some View {
            Button(action: open) {
                HStack(spacing: 13) {
                    ServerTile(server: server, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(server.displayName).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Text(server.shownHost).font(.system(size: 12)).foregroundStyle(Ink.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(Ink.dim).opacity(hovers ? 1 : 0)
                }
                .padding(.horizontal, 15).frame(height: 56)
                .background(hovers ? Ink.hover : .clear)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovers = $0 }
        }
    }
}

extension Binding where Value: Sendable {
    /// true while there is a value; setting false clears it.
    func isPresent<T: Sendable>() -> Binding<Bool> where Value == T? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

extension View {
    func problem(_ text: Binding<String?>) -> some View {
        alert(L("That did not work", "Das ging nicht"), isPresented: text.isPresent()) {
            Button("OK") {}
        } message: { Text(text.wrappedValue ?? "") }
    }
}
