import Foundation
import FTPCore

AskPass.answerIfAsked()
if CommandLine.arguments.contains("--mcp") { MCPServer().run(); exit(0) }
setvbuf(stdout, nil, _IONBF, 0)

if CommandLine.arguments.contains("--public") {
    // A public test server with published demo sign-in data and a normal certificate.
    for proto in [TransferProtocol.ftps, .ftpsImplicit] {
        var s = Server()
        s.proto = proto; s.host = "test.rebex.net"; s.port = proto.defaultPort; s.user = "demo"
        let session = try Sessions.make(for: s, password: "password")
        print(proto.title, try session.connect(), try session.list("/").map(\.name))
    }
    exit(0)
}

struct Setup: Decodable { var ports: [String: Int]; var user, password, work, key, phrase: String }
let setup = try JSONDecoder().decode(Setup.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let work = URL(fileURLWithPath: setup.work)
let fm = FileManager.default
var failures = 0, passed = 0

func check(_ what: String, _ ok: Bool) {
    if ok { passed += 1 } else { failures += 1; print("  FEHLER: \(what)") }
}
func fails(_ what: String, _ work: () throws -> Void) -> FTPError? {
    do { try work(); check("\(what) (kein Fehler gemeldet)", false); return nil } catch {
        return error as? FTPError ?? .local("\(error)")
    }
}
func server(_ name: String, _ proto: TransferProtocol) -> Server {
    var s = Server()
    s.name = name; s.proto = proto; s.host = "127.0.0.1"; s.port = setup.ports[name]!; s.user = setup.user
    return s
}

// Local files to send.
let local = work.appending(path: "local")
let tree = local.appending(path: "Ausflug Übersee")
try fm.createDirectory(at: tree.appending(path: "leer"), withIntermediateDirectories: true)
let big = Data((0..<5_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 9)) })
let bigFile = tree.appending(path: "groß.jpg".decomposedStringWithCanonicalMapping)
try big.write(to: bigFile)
try Data("eins".utf8).write(to: tree.appending(path: "a #1 100% & [x].txt"))
try Data().write(to: tree.appending(path: "null.bin"))
try Data("x".utf8).write(to: tree.appending(path: ".DS_Store"))
try fm.createSymbolicLink(at: tree.appending(path: "link"), withDestinationURL: URL(fileURLWithPath: "/etc"))
let small = local.appending(path: "klein.txt")
try Data("version 1".utf8).write(to: small)

func suite(_ name: String, _ s: Server, password: String, root: String = "/") throws {
    print("\(name)")
    let disk = work.appending(path: "server-\(name)")
    let session = try Sessions.make(for: s, password: password)
    let home = try session.connect()
    check("Startordner \(home)", home.hasPrefix("/"))
    let base = root == "/" ? "" : root

    // Upload a folder with awkward names.
    var last = TransferProgress()
    let up = Transfer(session: session, rule: .skip, report: { last = $0 })
    try up.upload([tree], to: root)
    check("Ordner hochgeladen \(up.result.failed)", up.result.failed.isEmpty && up.result.transferred.count == 3)
    check("Verknüpfung ausgelassen", up.result.skipped == ["link"])
    check("Fortschritt am Ende voll", last.filesDone == 3 && last.fraction == 1)
    let names = try session.list(base + "/Ausflug Übersee").map(\.name).sorted()
    check("Liste \(names)", names == ["a #1 100% & [x].txt", "groß.jpg", "leer", "null.bin"].sorted())
    check("Inhalt gleich", try Data(contentsOf: disk.appending(path: "Ausflug Übersee/groß.jpg")) == big)
    let onDisk = try fm.contentsOfDirectory(atPath: disk.appending(path: "Ausflug Übersee").path)
    check("keine Reste", !onDisk.contains { $0.hasPrefix(".agentftp-") })
    check("Umlaut als ein Zeichen", onDisk.contains { Array($0.utf8) == Array("groß.jpg".utf8) })
    let info = try session.info(base + "/Ausflug Übersee/groß.jpg")
    check("Größe", info?.size == 5_000_001 && info?.kind == .file)
    check("Datum", abs((info?.modified ?? .distantPast).timeIntervalSinceNow) < 120)
    check("fehlt = nil", try session.info(base + "/gibtsnicht") == nil && session.info(base + "/nein/nein") == nil)

    // Conflicts.
    func send(_ text: String, _ rule: ConflictRule) throws -> TransferResult {
        try Data(text.utf8).write(to: small)
        let t = Transfer(session: session, rule: rule)
        try t.upload([small], to: root)
        return t.result
    }
    func read(_ n: String) -> String? { try? String(contentsOf: disk.appending(path: n), encoding: .utf8) }
    _ = try send("version 1", .skip)
    chmod(disk.appending(path: "klein.txt").path, 0o640)
    check("überspringen", try send("version 2", .skip).skipped.count == 1 && read("klein.txt") == "version 1")
    check("beide", try send("version 3", .keepBoth).transferred == [base + "/klein 2.txt"] && read("klein 2.txt") == "version 3" && read("klein.txt") == "version 1")
    let replaced = try send("version 4", .replace)
    check("ersetzen \(replaced.failed)", replaced.failed.isEmpty && read("klein.txt") == "version 4")
    do {
        let mode = (try fm.attributesOfItem(atPath: disk.appending(path: "klein.txt").path)[.posixPermissions] as? Int) ?? 0
        check("Rechte bleiben (\(String(mode, radix: 8)))", mode == 0o640)
    }
    try session.makeFolder(base + "/Ordner")
    _ = fails("Umbenennen auf vorhandenen Namen") { try session.move(base + "/klein.txt", to: base + "/klein 2.txt") }
    check("nichts überschrieben", read("klein 2.txt") == "version 3")
    try session.move(base + "/klein 2.txt", to: base + "/Ordner/neu ü.txt")
    check("verschoben", read("Ordner/neu ü.txt") == "version 3" && read("klein 2.txt") == nil)

    // Cancel in the middle.
    var stop = false
    let cancel = Transfer(session: session, rule: .replace, isCancelled: { stop }, report: { if $0.bytesDone > 0 { stop = true } })
    let c = local.appending(path: "abbruch.bin")
    fm.createFile(atPath: c.path, contents: nil)
    truncate(c.path, 1_500_000_000)
    defer { try? fm.removeItem(at: c) }
    check("Abbruch", fails("Abbruch") { try cancel.upload([c], to: root) } == .cancelled)
    let again = try Sessions.make(for: s, password: password)
    _ = try again.connect()
    check("Abbruch lässt nichts liegen \(try again.list(root).map(\.name))", !(try again.list(root).contains { $0.name.contains("abbruch") || $0.name.hasPrefix(".agentftp-") }))

    // Download.
    let into = work.appending(path: "down-\(name)")
    try fm.createDirectory(at: into, withIntermediateDirectories: true)
    let folderItem = try again.list(root).first { $0.name == "Ausflug Übersee" }!
    let down = Transfer(session: again, rule: .skip)
    try down.download([folderItem], to: into)
    check("Ordner geladen \(down.result.failed)", down.result.failed.isEmpty && down.result.transferred.count == 3)
    check("Inhalt gleich", try Data(contentsOf: into.appending(path: "Ausflug Übersee/groß.jpg")) == big)
    check("leere Datei", try Data(contentsOf: into.appending(path: "Ausflug Übersee/null.bin")).isEmpty)
    check("leerer Ordner", fm.fileExists(atPath: into.appending(path: "Ausflug Übersee/leer").path))
    let twice = Transfer(session: again, rule: .skip)
    try twice.download([folderItem], to: into)
    check("zweites Mal übersprungen", twice.result.skipped.count == 3 && twice.result.transferred.isEmpty)

    // Deleting must not follow links.
    let outside = disk.appending(path: "wichtig")
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    try Data("bleibt".utf8).write(to: outside.appending(path: "bleibt.txt"))
    try fm.createSymbolicLink(atPath: disk.appending(path: "Ausflug Übersee/verweis").path, withDestinationPath: "../wichtig")
    let link = try again.listShowingLinks(base + "/Ausflug Übersee").first { $0.name == "verweis" }
    check("Verknüpfung erkannt \(link.map { "\($0.kind)" } ?? "-")", link?.kind == .link && link?.opensAsFolder == true)
    try again.deleteTree(try again.list(root).first { $0.name == "Ausflug Übersee" }!)
    check("Ordner gelöscht", !fm.fileExists(atPath: disk.appending(path: "Ausflug Übersee").path))
    check("Ziel der Verknüpfung lebt", fm.fileExists(atPath: outside.appending(path: "bleibt.txt").path))
    if case .notFound? = fails("Liste fehlt", { _ = try again.list(base + "/weg") }) {} else { check("notFound", false) }
    // The same, starting at the link as the normal list shows it.
    try fm.createSymbolicLink(atPath: disk.appending(path: "verweis").path, withDestinationPath: "wichtig")
    try again.deleteTree(try again.list(root).first { $0.name == "verweis" }!)
    check("nur die Verknüpfung gelöscht", fm.fileExists(atPath: outside.appending(path: "bleibt.txt").path)
        && (try? fm.destinationOfSymbolicLink(atPath: disk.appending(path: "verweis").path)) == nil)
    session.close(); again.close()
}

let unlock = setup.password
try suite("ftp", server("ftp", .ftp), password: unlock)
try suite("ftp-old", server("ftp-old", .ftp), password: unlock)

// Certificates: refused first, accepted after confirmation, refused again when they change.
var tls = server("ftps", .ftps)
if case .untrustedCertificate(let c)? = fails("Zertifikat", { _ = try Sessions.make(for: tls, password: unlock).connect() }) {
    check("Zertifikat lesbar \(c)", c.subject == "ftp-tool-test" && c.pin.hasPrefix("sha256//"))
    tls.certificatePin = c.pin
} else { check("ungültiges Zertifikat erkannt", false) }
try suite("ftps", tls, password: unlock)
var swapped = tls
swapped.port = setup.ports["ftps-other"]!
check("anderes Zertifikat", fails("anderes Zertifikat") { _ = try Sessions.make(for: swapped, password: unlock).connect() } == .changedCertificate)
var plain = server("ftp", .ftps)
if case .connection? = fails("FTPS ohne Verschlüsselung", { _ = try Sessions.make(for: plain, password: unlock).connect() }) {} else { check("kein Rückfall auf unverschlüsselt", false) }

// Host keys: the same three steps.
let sftp = server("sftp", .sftp)
var rightKey: HostKey?
if case .unknownHostKey(let key)? = fails("Schlüssel", { _ = try Sessions.make(for: sftp, password: unlock).connect() }) {
    check("Fingerabdruck", key.fingerprint.hasPrefix("SHA256:"))
    rightKey = key
    try KnownHosts.trust(key, for: sftp)
} else { check("unbekannter Schlüssel erkannt", false) }
check("falsches Passwort", fails("falsches Passwort") { _ = try Sessions.make(for: sftp, password: "falsch").connect() } == .signInFailed)
check("falsches Passwort FTP", fails("falsches Passwort FTP") { _ = try Sessions.make(for: server("ftp", .ftp), password: "falsch").connect() } == .signInFailed)
try suite("sftp", sftp, password: unlock)
let other = server("sftp-other", .sftp)
if case .unknownHostKey(let key)? = fails("Schlüssel 2", { _ = try Sessions.make(for: other, password: unlock).connect() }) {
    try KnownHosts.trust(key, for: sftp) // wrong key for this server on purpose
    check("geänderter Schlüssel", fails("geänderter Schlüssel") { _ = try Sessions.make(for: sftp, password: unlock).connect() } == .changedHostKey)
    try KnownHosts.trust(rightKey!, for: sftp)
}

var withKey = server("sshd", .sftp)
withKey.user = NSUserName(); withKey.keyPath = setup.key
if case .unknownHostKey(let key)? = fails("sshd", { _ = try Sessions.make(for: withKey, password: setup.phrase).connect() }) {
    try KnownHosts.trust(key, for: withKey)
}
check("falsche Passphrase", fails("falsche Passphrase") { _ = try Sessions.make(for: withKey, password: "nein").connect() } == .signInFailed)
try suite("sshd", withKey, password: setup.phrase, root: work.appending(path: "server-sshd").path)

plain.host = "gibt-es-nicht.invalid"
if case .connection? = fails("Adresse", { _ = try Sessions.make(for: plain, password: "").connect() }) {} else { check("Adresse", false) }

// MARK: MCP, through a real child process like Claude starts it.
print("mcp")
final class Client {
    let process = Process(), input = Pipe(), output = Pipe()
    var id = 0, buffer = Data()
    /// What the user does in the form, and the form they saw last.
    var say: [String: Any] = ["action": "accept", "content": [:]], question: [String: Any] = [:]
    var plan: [[String: Any]] = [], count = 0 // Answers in order, then `say`.
    var asked: String { question["message"] as? String ?? "" }
    init() throws {
        // The way Claude does it: unpack the extension, start what its manifest says.
        let place = work.appending(path: "Claude Extensions/agentftp")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", try ClaudeExtension.make(program: Bundle.main.executablePath!, icon: Data("x".utf8)).path, "-d", place.path]
        try unzip.run(); unzip.waitUntilExit()
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: place.appending(path: "manifest.json"))) as! [String: Any]
        let start = (manifest["server"] as! [String: Any])["mcp_config"] as! [String: Any]
        process.executableURL = URL(fileURLWithPath: start["command"] as! String)
        process.arguments = (start["args"] as! [String]).map { $0.replacingOccurrences(of: "${__dirname}", with: place.path) }
        process.standardInput = input; process.standardOutput = output
        try process.run()
    }
    func ask(_ method: String, _ params: [String: Any]) -> [String: Any] {
        id += 1
        var data = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        data.append(10)
        input.fileHandleForWriting.write(data)
        while true {
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer = Data(buffer[buffer.index(after: end)...])
                let message = try! JSONSerialization.jsonObject(with: line) as! [String: Any]
                if message["method"] as? String == "elicitation/create" {
                    question = message["params"] as! [String: Any]; count += 1
                    let say = plan.isEmpty ? say : plan.removeFirst()
                    var reply = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": message["id"]!, "result": say])
                    reply.append(10)
                    input.fileHandleForWriting.write(reply)
                }
                if message["id"] as? Int == id { return message }
            }
            let part = output.fileHandleForReading.availableData
            if part.isEmpty { return [:] }
            buffer.append(part)
        }
    }
    func tool(_ name: String, _ arguments: [String: Any], _ more: [String: Any] = [:]) -> (error: Bool, text: String) {
        let result = ask("tools/call", ["name": name, "arguments": arguments].merging(more) { a, _ in a })["result"] as? [String: Any] ?? [:]
        let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "?"
        return (result["isError"] as? Bool ?? true, text)
    }
}
/// Runs the start script of the extension with a stand-in for the app.
func startScript(_ program: String, home: URL) throws -> (status: Int32, out: String, err: String) {
    let place = home.appending(path: "ext"), run = Process(), out = Pipe(), err = Pipe(), unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    unzip.arguments = ["-q", try ClaudeExtension.make(program: program, icon: nil).path, "-d", place.path]
    try unzip.run(); unzip.waitUntilExit()
    run.executableURL = URL(fileURLWithPath: "/bin/sh")
    run.arguments = [place.appending(path: "server/start.sh").path]
    run.environment = ["FTPTOOL_HOME": home.path, "HOME": home.path, "PATH": "/usr/bin:/bin"]
    run.standardInput = FileHandle.nullDevice; run.standardOutput = out; run.standardError = err
    try run.run(); run.waitUntilExit()
    return (run.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}
let standIn = work.appending(path: "stand in's"), startHome = work.appending(path: "start1"), startHome2 = work.appending(path: "start2")
try "#!/bin/sh\nif [ -e \"$HOME/second\" ]; then echo runs $1; exit 0; fi\ntouch \"$HOME/second\"; kill -9 $$\n".write(to: standIn, atomically: true, encoding: .utf8)
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: standIn.path)
for folder in [startHome, startHome2] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
let killed = try startScript(standIn.path, home: startHome)
check("beim Start gestoppt: noch einmal \(killed)", killed.status == 0 && killed.out == "runs --mcp\n" && killed.err.contains("137") && fm.fileExists(atPath: startHome.appending(path: "claude-start.txt").path))
try "#!/bin/sh\nexit 7\n".write(to: standIn, atomically: true, encoding: .utf8)
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: standIn.path)
let failed = try startScript(standIn.path, home: startHome2)
check("Fehler beim Start wird gemeldet \(failed)", failed.status == 7 && failed.err.contains("status 7"))
let startHome3 = work.appending(path: "start3"), mark = Process()
try fm.createDirectory(at: startHome3, withIntermediateDirectories: true)
mark.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
mark.arguments = ["-w", "com.apple.quarantine", "0081;00000000;Safari;", standIn.path]
try mark.run(); mark.waitUntilExit()
let blocked = try startScript(standIn.path, home: startHome3)
check("nicht freigegebene Fassung wird gemeldet \(blocked)", blocked.err.contains("not cleared") && !failed.err.contains("not cleared"))
check("vorläufige Orte", ClaudeExtension.isTemporaryPlace("/private/var/folders/x/AppTranslocation/1/d/AgentFTP.app/x") && !ClaudeExtension.isTemporaryPlace("/Applications/AgentFTP.app/x"))
var one = sftp, two = server("ftp", .ftp), three = tls
one.id = UUID(); one.claude = .full
two.id = UUID(); two.claude = .upload
three.id = UUID(); three.claude = .off
try Storage.saveServers([one, two, three])
for s in [one, two, three] { try Passwords.save(unlock, for: s) }
let client = try Client()
let hello = client.ask("initialize", ["protocolVersion": "2025-06-18", "capabilities": ["elicitation": [String: Any]()], "clientInfo": ["name": "t", "version": "1"]])
check("initialize", (hello["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18")
let meta = ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [String: Any]()] as [String: Any]
check("discover", (client.ask("server/discover", ["_meta": meta])["result"] as? [String: Any])?["resultType"] as? String == "complete")
let wrong = client.ask("tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "1900-01-01"]])
check("fremde Version", (wrong["error"] as? [String: Any])?["code"] as? Int == -32022)
check("10 Werkzeuge", ((client.ask("tools/list", [:])["result"] as? [String: Any])?["tools"] as? [Any])?.count == 10)
let listed = client.tool("list_servers", [:])
check("nur freigegebene Server \(listed)", !listed.error && listed.text.contains("sftp") && !listed.text.contains("\"ftps\"") && !listed.text.contains(unlock))
try Data("hallo".utf8).write(to: local.appending(path: "mcp.txt"))
try fm.createDirectory(at: local.appending(path: ".geheim"), withIntermediateDirectories: true)
try Data("geheim".utf8).write(to: local.appending(path: ".geheim/key"))
try Data("geheim".utf8).write(to: local.appending(path: ".env"))
try Data("ok".utf8).write(to: local.appending(path: ".htaccess"))
let onSFTP = work.appending(path: "server-sftp")
func there(_ path: String) -> Bool { fm.fileExists(atPath: onSFTP.appending(path: path).path) }
let all: [String: Any] = ["server": "sftp", "local_paths": [local.path]]
let one1: [String: Any] = ["server": "sftp", "local_paths": [small.path], "remote_folder": "neu/2026"]
client.say = ["action": "decline"]
check("Nein heißt nein", client.tool("upload", all).error && !there("local"))
check("Frage nennt Server und Ordner \(client.asked)", client.asked.contains("„sftp“") && client.asked.contains("Ordner /") && client.asked.contains("„local“"))
client.say = ["action": "cancel"]
check("geschlossen: im Chat fragen", client.tool("upload", all).text.contains("needs_user_confirmation") && !there("local"))
client.say = ["action": "accept", "content": ["ordner": "anders/hier"]]
let moved = client.tool("upload", one1)
check("Ordner im Formular geändert \(moved)", !moved.error && there("anders/hier/klein.txt") && !there("neu") && client.asked.contains("anders/hier") && client.asked.contains("angelegt"))
// The current version: the call ends with the question and comes back with the answer.
let current: [String: Any] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": ["elicitation": ["form": [String: Any]()]]]
func start(_ name: String, _ arguments: [String: Any]) -> [String: Any] { client.ask("tools/call", ["name": name, "arguments": arguments, "_meta": current])["result"] as? [String: Any] ?? [:] }
func back(_ asked: [String: Any], _ name: String, _ arguments: [String: Any], _ answer: [String: Any]) -> [String: Any] {
    client.ask("tools/call", ["name": name, "arguments": arguments, "_meta": current, "requestState": asked["requestState"] ?? "", "inputResponses": ["ok": answer]])["result"] as? [String: Any] ?? [:]
}
let first = start("upload", one1)
let form = ((first["inputRequests"] as? [String: Any])?["ok"] as? [String: Any])?["params"] as? [String: Any]
check("Formular \(first)", first["resultType"] as? String == "input_required" && (form?["message"] as? String)?.contains("neu/2026") == true && !there("neu"))
check("Antwort gilt nur dafür", back(first, "upload", all, ["action": "accept"])["isError"] as? Bool == true && !there("local"))
check("Antwort ist verbraucht", back(first, "upload", one1, ["action": "accept"])["isError"] as? Bool == true && !there("neu"))
check("erfundene Antwort", back(["requestState": "x"], "upload", one1, ["action": "accept"])["isError"] as? Bool == true && !there("neu"))
check("Formular: Nein", back(start("upload", one1), "upload", one1, ["action": "decline"])["isError"] as? Bool == true && !there("neu"))
let second = back(start("upload", one1), "upload", one1, ["action": "accept", "content": ["ordner": "/drei"]])
check("neuer Ordner: noch einmal fragen", second["resultType"] as? String == "input_required" && !there("drei") && !there("neu"))
check("Formular: Ja", back(second, "upload", one1, ["action": "accept", "content": ["ordner": "/drei"]])["isError"] as? Bool == false && there("drei/klein.txt") && !there("neu"))
// A client without forms: Claude asks in the chat.
let chat = client.tool("upload", one1, ["_meta": meta])
let code = ((try? JSONSerialization.jsonObject(with: Data(chat.text.utf8))) as? [String: Any])?["confirmation"] as? String ?? "?"
let yes = one1.merging(["confirmation": code]) { a, _ in a }
check("ohne Formular: im Chat fragen", !chat.error && chat.text.contains("needs_user_confirmation") && !there("neu"))
check("zu schnelles Ja", client.tool("upload", yes, ["_meta": meta]).error && !there("neu"))
Thread.sleep(forTimeInterval: 3.1)
check("Ja für anderen Ordner", client.tool("upload", yes.merging(["on_conflict": "replace"]) { a, _ in a }, ["_meta": meta]).error && !there("neu"))
check("Ja im Chat", !client.tool("upload", yes, ["_meta": meta]).error && there("neu/2026/klein.txt"))
check("Ja nur einmal", client.tool("upload", yes, ["_meta": meta]).error)
client.say = ["action": "accept"]
let sent = client.tool("upload", all)
check("hochladen \(sent)", !sent.error && sent.text.contains("\"finished\"") && sent.text.contains("/local/mcp.txt"))
let mcpFolder = work.appending(path: "server-sftp/local")
check("versteckte Dateien ausgelassen", !fm.fileExists(atPath: mcpFolder.appending(path: ".env").path) && !fm.fileExists(atPath: mcpFolder.appending(path: ".geheim").path) && fm.fileExists(atPath: mcpFolder.appending(path: ".htaccess").path))
check("lesen", client.tool("read_text_file", ["server": "sftp", "path": "local/mcp.txt"]).text.contains("hallo"))
check("auflisten", client.tool("list_files", ["server": "sftp", "path": "local"]).text.contains("mcp.txt"))
for path in ["~/.ssh", "~/Library/Keychains", local.path + "/.env", local.path + "/x/../.geheim/key"] {
    check("gesperrt: \(path)", client.tool("upload", ["server": "sftp", "local_paths": [path]]).error)
}
check("Ziel gesperrt", client.tool("download", ["server": "sftp", "remote_paths": ["local/mcp.txt"], "local_folder": "~/Library/LaunchAgents"]).error)
check("nicht freigegeben", client.tool("list_files", ["server": "ftps"]).error)
check("Stufe hochladen: kein Löschen", client.tool("delete", ["server": "ftp", "path": "klein.txt"]).error && fm.fileExists(atPath: work.appending(path: "server-ftp/klein.txt").path))
client.say = ["action": "decline"]; let page = work.appending(path: "server-ftp/klein.txt"); let before = try Data(contentsOf: page); try Data("version neu".utf8).write(to: small)
let swap: [String: Any] = ["server": "ftp", "local_paths": [small.path], "on_conflict": "replace"]
check("Ersetzen nur mit Ja", client.tool("upload", swap).error && (try? Data(contentsOf: page)) == before && client.asked.contains("Schon auf dem Server"))
client.plan = [["action": "accept"]]
check("Ersetzen: Nein bei der zweiten Frage \(client.asked)", client.tool("upload", swap).error && (try? Data(contentsOf: page)) == before && client.asked.contains("Wirklich ersetzen"))
client.count = 0; client.say = ["action": "accept"]; check("Ersetzen nach dem Ja", !client.tool("upload", swap).error && (try? Data(contentsOf: page)) == Data("version neu".utf8))
check("Ersetzen fragt zweimal", client.count == 2)
check("Stufe hochladen: kein Verschieben", client.tool("move", ["server": "ftp", "from": "klein.txt", "to": "x.txt"]).error)
check("Ordner anlegen", !client.tool("create_folder", ["server": "ftp", "path": "neu"]).error)
let got = work.appending(path: "geladen")
try fm.createDirectory(at: got, withIntermediateDirectories: true)
let loaded = client.tool("download", ["server": "sftp", "remote_paths": ["local/mcp.txt"], "local_folder": got.path])
check("herunterladen \(loaded)", !loaded.error && fm.fileExists(atPath: got.appending(path: "mcp.txt").path))
check("voller Ordner bleibt", client.tool("delete", ["server": "sftp", "path": "local"]).error && fm.fileExists(atPath: mcpFolder.path))
check("Startordner bleibt", client.tool("delete", ["server": "sftp", "path": "/", "recursive": true]).error)
client.say = ["action": "decline"]
check("Löschen nur mit Ja", client.tool("delete", ["server": "sftp", "path": "local", "recursive": true]).error && fm.fileExists(atPath: mcpFolder.path) && client.asked.contains("löschen"))
client.plan = [["action": "accept"]]; client.count = 0
check("Löschen: Nein bei der zweiten Frage", client.tool("delete", ["server": "sftp", "path": "local", "recursive": true]).error && fm.fileExists(atPath: mcpFolder.path) && client.count == 2 && client.asked.contains("Wirklich endgültig") && client.asked.contains("mcp.txt"))
check("Verschieben nur mit Ja", client.tool("move", ["server": "sftp", "from": "drei", "to": "vier"]).error && there("drei"))
client.say = ["action": "accept"]
check("Verschieben", !client.tool("move", ["server": "sftp", "from": "drei", "to": "vier"]).error && there("vier") && !there("drei"))
let gone: [String: Any] = ["server": "sftp", "path": "vier", "recursive": true]
let once = start("delete", gone), twice = back(once, "delete", gone, ["action": "accept"])
check("Formular: zweite Frage", twice["resultType"] as? String == "input_required" && there("vier"))
check("erste Antwort zählt nicht doppelt", back(once, "delete", gone, ["action": "accept"])["isError"] as? Bool == true && there("vier"))
check("Formular: zweimal Ja löscht", back(twice, "delete", gone, ["action": "accept"])["isError"] as? Bool == false && !there("vier"))
let old: [String: Any] = ["server": "sftp", "path": "neu", "recursive": true]
func chatCode(_ more: [String: Any]) -> [String: Any] {
    let text = client.tool("delete", old.merging(more) { a, _ in a }, ["_meta": meta]).text
    return ["confirmation": ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])?["confirmation"] as? String ?? "?"]
}
let codeOne = chatCode([:]); Thread.sleep(forTimeInterval: 3.1)
let codeTwo = chatCode(codeOne)
check("Chat: zweite Frage, nichts gelöscht", codeTwo["confirmation"] as? String != "?" && there("neu"))
check("Chat: zweites Ja zu schnell", client.tool("delete", old.merging(codeTwo) { a, _ in a }, ["_meta": meta]).error && there("neu"))
Thread.sleep(forTimeInterval: 3.1)
check("Chat: zweimal Ja löscht", !client.tool("delete", old.merging(codeTwo) { a, _ in a }, ["_meta": meta]).error && !there("neu"))
check("löschen", !client.tool("delete", ["server": "sftp", "path": "local", "recursive": true]).error && !fm.fileExists(atPath: mcpFolder.path))
client.input.fileHandleForWriting.closeFile()
client.process.waitUntilExit()
check("endet mit dem Client", client.process.terminationStatus == 0)
for s in [one, two, three] { try Passwords.delete(s.id) }

print(failures == 0 ? "Alles in Ordnung (\(passed) Prüfungen)." : "\(failures) Fehler, \(passed) in Ordnung.")
exit(failures == 0 ? 0 : 1)
