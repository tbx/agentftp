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
            Text(isNew ? "Neuer Server" : "Server bearbeiten").display(24).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $server.name, prompt: Text("z. B. Meine Website"))
                    Picker("Verbindung", selection: $server.proto) {
                        ForEach(TransferProtocol.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: server.proto) { old, new in if server.port == old.defaultPort { server.port = new.defaultPort } }
                    TextField("Adresse", text: $server.host, prompt: Text("Server laut Anbieter")).onChange(of: server.host) { _, text in readAddress(text) }
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                    LabeledContent("Farbe") {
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
                        Label("Passwort und Dateien sind unterwegs lesbar. Nimm SFTP oder FTPS, wenn dein Anbieter das kann.", systemImage: "lock.open")
                            .foregroundStyle(.orange).font(.callout)
                    }
                }
                Section {
                    TextField("Benutzer", text: $server.user)
                    SecureField(server.keyPath.isEmpty ? "Passwort" : "Passphrase", text: $password, prompt: Text(isNew ? "Kommt in den Schlüsselbund" : "Unverändert"))
                    if server.proto == .sftp {
                        LabeledContent("Schlüsseldatei") {
                            HStack {
                                Text(server.keyPath.isEmpty ? "Keine" : (server.keyPath as NSString).lastPathComponent).foregroundStyle(.secondary)
                                if !server.keyPath.isEmpty { Button("Entfernen") { server.keyPath = "" } }
                                Button("Wählen …") { picksKey = true }
                            }
                        }
                    }
                    TextField("Startordner", text: $server.startPath, prompt: Text("Vom Server vorgegeben"))
                } footer: {
                    Text("Strato und IONOS: SFTP mit Port 22. Adresse und Benutzer stehen im Kundenbereich unter „SFTP & SSH“.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Picker("Claude darf", selection: $server.claude) {
                        ForEach(ClaudeAccess.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("Gilt, sobald Claude mit \(Brand.name) verbunden ist. Das Passwort sieht Claude nie.").font(.caption).foregroundStyle(.secondary)
                }
                if !isNew {
                    Section {
                        Toggle("Gemerkten Schlüssel und Zertifikat vergessen", isOn: $forgetsKey)
                    } footer: {
                        Text("Nur nötig, wenn \(Brand.name) meldet, dass sich der Server geändert hat. Beim nächsten Verbinden fragt \(Brand.name) neu.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
                Button(isNew ? "Anlegen" : "Sichern", action: save).buttonStyle(FlatButton(isMain: true)).keyboardShortcut(.defaultAction)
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
            Text("Mit Claude verbinden").display(24)
            Text("Danach sagst du Claude einfach, was es tun soll, zum Beispiel: „Lade den Ordner Sommerfest auf meine Website.“ Vor jedem Hochladen fragt es dich, ob Server und Ordner stimmen.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                step(1, "Klick auf den Knopf. Claude öffnet sich und fragt, ob du \(Brand.name) installieren willst.")
                step(2, "Bestätige dort die Installation.")
                step(3, "Stell bei jedem Server ein, was Claude darf. Neue Server sind gesperrt.")
                HStack(spacing: 12) {
                    Button(wasSent ? "Noch einmal öffnen" : "In Claude installieren", systemImage: "sparkles", action: install)
                        .buttonStyle(FlatButton(isMain: !wasSent)).disabled(claudeApp == nil)
                    if claudeApp == nil { Text("Die Claude-App ist auf diesem Mac nicht installiert.").font(.callout).foregroundStyle(Ink.dim) }
                    else if wasSent { Text("Weiter geht es in der Claude-App.").font(.callout).foregroundStyle(Ink.dim) }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16).card()
            Button { showsTerminal.toggle() } label: {
                Label("Für Claude Code im Terminal", systemImage: showsTerminal ? "chevron.down" : "chevron.right").font(.callout).foregroundStyle(Ink.dim).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showsTerminal { Snippet(title: "Einmal im Terminal ausführen", text: command) }
            HStack {
                if FileManager.default.fileExists(atPath: Storage.claudeLog.path) {
                    Button("Protokoll zeigen") { NSWorkspace.shared.open(Storage.claudeLog) }.buttonStyle(FlatButton())
                }
                Spacer()
                Button("Fertig") { dismiss() }.buttonStyle(FlatButton(isMain: wasSent)).keyboardShortcut(.cancelAction)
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
            problem = "Zieh \(Brand.name) zuerst in den Ordner „Programme“ und öffne es von dort. Sonst findet Claude es später nicht mehr."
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
                    Button(copied ? "Kopiert" : "Kopieren", systemImage: copied ? "checkmark" : "doc.on.doc") {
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
