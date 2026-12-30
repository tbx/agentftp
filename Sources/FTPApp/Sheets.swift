import FTPCore
import SwiftUI

struct ServerEditor: View {
    let app: AppModel
    @UIState var server: Server
    @UIState private var password = ""
    @UIState private var picksKey = false
    @UIState private var forgetsKey = false
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { !app.servers.contains { $0.id == server.id } }

    var body: some View {
        VStack(spacing: 0) {
            Text(isNew ? L("New server", "Neuer Server") : L("Edit server", "Server bearbeiten")).display(24).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $server.name, prompt: Text(L("e.g. My Website", "z. B. Meine Website")))
                    Picker(L("Connection", "Verbindung"), selection: $server.proto) {
                        ForEach(TransferProtocol.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: server.proto) { old, new in if server.port == old.defaultPort { server.port = new.defaultPort } }
                    TextField(L("Address", "Adresse"), text: $server.host, prompt: Text(L("Server name from your web host", "Server laut Anbieter"))).onChange(of: server.host) { _, text in readAddress(text) }
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                    LabeledContent(L("Color", "Farbe")) {
                        HStack(spacing: 8) {
                            ForEach(ServerColor.allCases, id: \.self) { color in
                                Button { server.color = color } label: {
                                    Circle().fill(color.main).frame(width: 20, height: 20)
                                        .overlay { if server.shownColor == color { Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white) } }
                                }
                                .buttonStyle(.plain).accessibilityLabel(color.title)
                            }
                        }
                    }
                    if server.proto == .ftp {
                        Label(L("Password and files can be read on the way. Use SFTP or FTPS if your web host offers it.", "Passwort und Dateien sind unterwegs lesbar. Nimm SFTP oder FTPS, wenn dein Anbieter das kann."), systemImage: "lock.open")
                            .foregroundStyle(.orange).font(.callout)
                    }
                }
                Section {
                    TextField(L("User", "Benutzer"), text: $server.user)
                    SecureField(server.keyPath.isEmpty ? L("Password", "Passwort") : "Passphrase", text: $password, prompt: Text(isNew ? L("Goes into the keychain", "Kommt in den Schlüsselbund") : L("Unchanged", "Unverändert")))
                    if server.proto == .sftp {
                        LabeledContent(L("Key file", "Schlüsseldatei")) {
                            HStack {
                                Text(server.keyPath.isEmpty ? L("None", "Keine") : (server.keyPath as NSString).lastPathComponent).foregroundStyle(.secondary)
                                if !server.keyPath.isEmpty { Button(L("Remove", "Entfernen")) { server.keyPath = "" } }
                                Button(L("Choose …", "Wählen …")) { picksKey = true }
                            }
                        }
                    }
                    TextField(L("Start folder", "Startordner"), text: $server.startPath, prompt: Text(L("Set by the server", "Vom Server vorgegeben")))
                } footer: {
                    Text(L("Strato and IONOS: SFTP with port 22. Address and user are in the customer area under “SFTP & SSH”.", "Strato und IONOS: SFTP mit Port 22. Adresse und Benutzer stehen im Kundenbereich unter „SFTP & SSH“."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Picker(L("Claude may", "Claude darf"), selection: $server.claude) {
                        ForEach(ClaudeAccess.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text(L("Applies once Claude is connected to \(Brand.name). Claude never sees the password.", "Gilt, sobald Claude mit \(Brand.name) verbunden ist. Das Passwort sieht Claude nie.")).font(.caption).foregroundStyle(.secondary)
                }
                if !isNew {
                    Section {
                        Toggle(L("Forget saved key and certificate", "Gemerkten Schlüssel und Zertifikat vergessen"), isOn: $forgetsKey)
                    } footer: {
                        Text(L("Only needed if \(Brand.name) says the server has changed. \(Brand.name) asks again the next time you connect.", "Nur nötig, wenn \(Brand.name) meldet, dass sich der Server geändert hat. Beim nächsten Verbinden fragt \(Brand.name) neu.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { dismiss() }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button(isNew ? L("Create", "Anlegen") : L("Save", "Sichern"), action: save).buttonStyle(FlatButton(isMain: true)).keyboardShortcut(.defaultAction)
                    .disabled(server.host.isEmpty || !(1...65535).contains(server.port))
            }
            .padding(16)
        }
        .frame(width: 540, height: 690).sheetLook()
        .fileImporter(isPresented: $picksKey, allowedContentTypes: [.item]) { if case .success(let url) = $0 { server.keyPath = url.path } }
        .fileDialogDefaultDirectory(.homeDirectory.appending(path: ".ssh"))
    }

    /// Accepts a pasted address like sftp://user@host:22/folder.
    private func readAddress(_ text: String) {
        guard text.contains("://"), let parts = URLComponents(string: text.trimmingCharacters(in: .whitespaces)), let host = parts.host, !host.isEmpty else { return }
        switch parts.scheme?.lowercased() {
        case "sftp", "ssh": server.proto = .sftp
        case "ftps": server.proto = .ftpsImplicit
        case "ftp": server.proto = .ftp
        default: break
        }
        server.port = parts.port ?? server.proto.defaultPort
        if let user = parts.user { server.user = user }
        if parts.path.count > 1 { server.startPath = parts.path }
        server.host = host
    }

    private func save() {
        server.host = server.host.trimmingCharacters(in: .whitespaces)
        server.user = server.user.trimmingCharacters(in: .whitespaces)
        if let old = app.servers.first(where: { $0.id == server.id }), old.host != server.host || old.port != server.port { server.certificatePin = nil }
        if forgetsKey {
            server.certificatePin = nil
            do { try KnownHosts.forget(server) } catch { app.problem = error.localizedDescription }
        }
        app.save(server, password: password.isEmpty ? nil : password)
        dismiss()
    }
}

struct ClaudeHelp: View {
    @Environment(\.dismiss) private var dismiss

    private var program: String { Bundle.main.executablePath ?? "/Applications/\(Brand.name).app/Contents/MacOS/\(Brand.id)" }
    private var command: String { "claude mcp add --scope user \(Brand.id) -- '\(program)' --mcp" }
    private var claudeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") }
    @UIState private var wasSent = false
    @UIState private var showsTerminal = false
    @UIState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Connect to Claude", "Mit Claude verbinden")).display(24)
            Text(L("Then just tell Claude what to do, for example: “Upload the summer-party folder to my website.” Before every upload it asks you whether server and folder are right.", "Danach sagst du Claude einfach, was es tun soll, zum Beispiel: „Lade den Ordner Sommerfest auf meine Website.“ Vor jedem Hochladen fragt es dich, ob Server und Ordner stimmen."))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                step(1, L("Click the button. Claude opens and asks whether you want to install \(Brand.name).", "Klick auf den Knopf. Claude öffnet sich und fragt, ob du \(Brand.name) installieren willst."))
                step(2, L("Confirm the installation there.", "Bestätige dort die Installation."))
                step(3, L("Set what Claude may do on each server. New servers are locked.", "Stell bei jedem Server ein, was Claude darf. Neue Server sind gesperrt."))
                HStack(spacing: 12) {
                    Button(wasSent ? L("Open again", "Noch einmal öffnen") : L("Install in Claude", "In Claude installieren"), systemImage: "sparkles", action: install)
                        .buttonStyle(FlatButton(isMain: !wasSent)).disabled(claudeApp == nil)
                    if claudeApp == nil { Text(L("The Claude app is not installed on this Mac.", "Die Claude-App ist auf diesem Mac nicht installiert.")).font(.callout).foregroundStyle(Ink.dim) }
                    else if wasSent { Text(L("Continue in the Claude app.", "Weiter geht es in der Claude-App.")).font(.callout).foregroundStyle(Ink.dim) }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16).card()
            Button { showsTerminal.toggle() } label: {
                Label(L("For Claude Code in the terminal", "Für Claude Code im Terminal"), systemImage: showsTerminal ? "chevron.down" : "chevron.right").font(.callout).foregroundStyle(Ink.dim).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showsTerminal { Snippet(title: L("Run once in the terminal", "Einmal im Terminal ausführen"), text: command) }
            HStack {
                if FileManager.default.fileExists(atPath: Storage.claudeLog.path) {
                    Button(L("Show log", "Protokoll zeigen")) { NSWorkspace.shared.open(Storage.claudeLog) }.buttonStyle(FlatButton())
                }
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.buttonStyle(FlatButton(isMain: wasSent)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560).sheetLook()
        .problem($problem)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").display(15).foregroundStyle(Ink.greenText).frame(width: 12)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func install() {
        guard let claudeApp else { return }
        guard !ClaudeExtension.isTemporaryPlace(program) else {
            problem = L("First drag \(Brand.name) into the Applications folder and open it from there. Otherwise Claude will not find it later.", "Zieh \(Brand.name) zuerst in den Ordner „Programme“ und öffne es von dort. Sonst findet Claude es später nicht mehr.")
            return
        }
        do {
            let icon = NSApp.applicationIconImage.flatMap { image -> Data? in
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                guard let rep else { return nil }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                image.draw(in: NSRect(x: 0, y: 0, width: 512, height: 512))
                NSGraphicsContext.restoreGraphicsState()
                return rep.representation(using: .png, properties: [:])
            }
            let file = try ClaudeExtension.make(program: program, icon: icon)
            NSWorkspace.shared.open([file], withApplicationAt: claudeApp, configuration: .init()) { _, error in
                let text = error?.localizedDescription
                Task { @MainActor in if let text { problem = text } else { wasSent = true } }
            }
        } catch { problem = error.localizedDescription }
    }

    private struct Snippet: View {
        let title: String, text: String
        @UIState private var copied = false

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.callout.weight(.medium))
                    Spacer()
                    Button(copied ? L("Copied", "Kopiert") : L("Copy", "Kopieren"), systemImage: copied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                    }
                    .buttonStyle(FlatButton(isSmall: true))
                }
                Text(text).font(.callout.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .card(9)
            }
        }
    }
}
