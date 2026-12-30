import CCurl
import CryptoKit
import Foundation
import Security

/// FTP and FTPS through the libcurl that ships with macOS.
final class FTPSession: RemoteSession {
    private let server: Server
    private let password: String
    private var curl: OpaquePointer?
    private(set) var home = "/"
    private(set) var unfinished: String?
    /// Many servers want the data connection to resume the TLS session of the control connection.
    /// The TLS library in macOS can do that with TLS 1.2, not with 1.3.
    private var needsTLS12 = false
    private var dataConnectionRefused = false
    private var useMLSD = true
    private let cancelled = Flag()

    init(server: Server, password: String) {
        self.server = server
        self.password = password
    }

    deinit { if let curl { curl_easy_cleanup(UnsafeMutableRawPointer(curl)) } }

    /// The transfer that is running stops at the next progress call. The handle goes away with the object.
    func close() { cancelled.set() }

    private var handle: UnsafeMutableRawPointer? { curl.map { UnsafeMutableRawPointer($0) } }

    // MARK: Connection

    func connect() throws -> String {
        _ = Self.globalStart
        guard let new = curl_easy_init() else { throw FTPError.connection(L("curl does not start.", "curl startet nicht.")) }
        curl = OpaquePointer(new)
        do { try run(folder: nil) { _ in } } catch FTPError.untrustedCertificate {
            throw FTPError.untrustedCertificate(try readCertificate())
        }
        var home: UnsafeMutablePointer<CChar>?
        _ = ftpc_get_string(handle, CURLINFO_FTP_ENTRY_PATH, &home)
        let path = home.map { String(cString: $0) } ?? "/"
        self.home = RemotePath.normalize(path, base: "/")
        return self.home
    }

    private static let globalStart = curl_global_init(Int(CURL_GLOBAL_DEFAULT))

    /// Sets the options every request needs. No real sign-in data when we only look at the certificate.
    private func prepare(folder: String?, file: String? = nil, probe: Bool = false) {
        let h = handle
        curl_easy_reset(h)
        func component(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? text
        }
        let scheme = server.proto == .ftpsImplicit ? "ftps" : "ftp"
        let host = server.host.contains(":") ? "[\(server.host)]" : server.host
        var url = "\(scheme)://\(host):\(server.port)/"
        if let folder {
            // %2F makes the path absolute instead of relative to the start folder.
            url += "%2F" + folder.split(separator: "/").map { component(String($0)) + "/" }.joined()
        }
        if let file { url += component(file) }
        _ = ftpc_set_string(h, CURLOPT_URL, url)
        _ = ftpc_set_string(h, CURLOPT_PROTOCOLS_STR, "ftp,ftps")
        _ = ftpc_set_string(h, CURLOPT_PROXY, "")
        _ = ftpc_set_string(h, CURLOPT_USERNAME, probe || server.user.isEmpty ? "anonymous" : server.user)
        _ = ftpc_set_string(h, CURLOPT_PASSWORD, probe ? "" : password)
        _ = ftpc_set_long(h, CURLOPT_NOSIGNAL, 1)
        _ = ftpc_set_long(h, CURLOPT_CONNECTTIMEOUT, 15)
        _ = ftpc_set_long(h, CURLOPT_SERVER_RESPONSE_TIMEOUT, 60)
        _ = ftpc_set_long(h, CURLOPT_LOW_SPEED_LIMIT, 1)
        _ = ftpc_set_long(h, CURLOPT_LOW_SPEED_TIME, 60)
        _ = ftpc_set_long(h, CURLOPT_TCP_KEEPALIVE, 1)
        _ = ftpc_set_long(h, CURLOPT_FTP_FILEMETHOD, Int(CURLFTPMETHOD_SINGLECWD.rawValue))
        _ = ftpc_set_long(h, CURLOPT_FTP_SKIP_PASV_IP, 1)
        if server.proto != .ftp {
            _ = ftpc_set_long(h, CURLOPT_USE_SSL, Int(CURLUSESSL_ALL))
            _ = ftpc_set_long(h, CURLOPT_SSLVERSION, Int(CURL_SSLVERSION_TLSv1_2) | (needsTLS12 ? Int(CURL_SSLVERSION_MAX_TLSv1_2) : 0))
            let check = !probe && server.certificatePin == nil
            _ = ftpc_set_long(h, CURLOPT_SSL_VERIFYPEER, check ? 1 : 0)
            _ = ftpc_set_long(h, CURLOPT_SSL_VERIFYHOST, check ? 2 : 0)
            if !probe, let pin = server.certificatePin { _ = ftpc_set_string(h, CURLOPT_PINNEDPUBLICKEY, pin) }
            if probe { _ = ftpc_set_long(h, CURLOPT_CERTINFO, 1) }
        }
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Everything the C callbacks need while one request runs.
    private final class Context {
        var body = Data()
        var replies: [String] = []
        var source: FileHandle?
        var target: FileHandle?
        var localProblem: String?
        var progress: ProgressHandler?
        var stop: Flag?
    }

    @discardableResult
    private func run(folder: String?, file: String? = nil, commands: [String] = [],
                     _ configure: (Context) -> Void) throws -> Data {
        let context = Context()
        context.stop = cancelled
        prepare(folder: folder, file: file)
        if file == nil { _ = ftpc_set_long(handle, CURLOPT_NOBODY, 1) }
        var list: UnsafeMutablePointer<curl_slist>?
        for command in commands { list = curl_slist_append(list, command) }
        defer { curl_slist_free_all(list) }
        if list != nil { _ = ftpc_set_list(handle, CURLOPT_QUOTE, list) }
        configure(context)

        let pointer = Unmanaged.passUnretained(context).toOpaque()
        _ = ftpc_set_header(handle, { data, size, count, raw in
            let c = Unmanaged<Context>.fromOpaque(raw!).takeUnretainedValue()
            let line = String(decoding: UnsafeRawBufferPointer(start: data, count: size * count), as: UTF8.self)
            c.replies.append(line.trimmingCharacters(in: .whitespacesAndNewlines))
            return size * count
        }, pointer)
        _ = ftpc_set_write(handle, { data, size, count, raw in
            let c = Unmanaged<Context>.fromOpaque(raw!).takeUnretainedValue()
            let part = Data(bytes: data!, count: size * count)
            if let target = c.target {
                do { try target.write(contentsOf: part) } catch {
                    c.localProblem = L("Could not write on this Mac: \(error.localizedDescription)", "Schreiben auf dem Mac ging nicht: \(error.localizedDescription)")
                    return 0
                }
            } else {
                guard c.body.count < 64 * 1024 * 1024 else { return 0 }
                c.body.append(part)
            }
            return size * count
        }, pointer)
        _ = ftpc_set_read(handle, { data, size, count, raw in
            let c = Unmanaged<Context>.fromOpaque(raw!).takeUnretainedValue()
            do {
                guard let part = try c.source?.read(upToCount: size * count) else { return 0 }
                part.copyBytes(to: UnsafeMutableRawBufferPointer(start: data, count: part.count))
                return part.count
            } catch {
                c.localProblem = L("Could not read on this Mac: \(error.localizedDescription)", "Lesen auf dem Mac ging nicht: \(error.localizedDescription)")
                return Int(CURL_READFUNC_ABORT)
            }
        }, pointer)
        _ = ftpc_set_progress(handle, { raw, _, down, _, up in
            let c = Unmanaged<Context>.fromOpaque(raw!).takeUnretainedValue()
            if c.stop?.isSet == true { return 1 }
            return c.progress?(Int64(max(down, up))) == false ? 1 : 0
        }, pointer)

        let code = withExtendedLifetime(context) { curl_easy_perform(handle) }
        guard code != CURLE_OK else { return context.body }
        throw problem(code, context, folder.map { file == nil ? $0 : RemotePath.join($0, file!) } ?? commands.first ?? "")
    }

    private func problem(_ code: CURLcode, _ context: Context, _ what: String) -> FTPError {
        if let local = context.localProblem { return .local(local) }
        let reply = context.replies.last { $0.first == "4" || $0.first == "5" } ?? ""
        let text = String(reply.dropFirst(4))
        dataConnectionRefused = reply.hasPrefix("425") || reply.hasPrefix("522")
        switch code {
        case CURLE_ABORTED_BY_CALLBACK: return .cancelled
        case CURLE_LOGIN_DENIED: return .signInFailed
        case CURLE_PEER_FAILED_VERIFICATION, CURLE_SSL_CACERT_BADFILE:
            return .untrustedCertificate(CertificateInfo(subject: "", fingerprint: "", pin: ""))
        case CURLE_SSL_PINNEDPUBKEYNOTMATCH: return .changedCertificate
        case CURLE_COULDNT_RESOLVE_HOST: return .connection(L("The address \(server.host) was not found.", "Die Adresse \(server.host) wurde nicht gefunden."))
        case CURLE_COULDNT_CONNECT: return .connection(L("The server does not accept connections on port \(server.port).", "Der Server nimmt auf Port \(server.port) keine Verbindung an."))
        case CURLE_OPERATION_TIMEDOUT: return .connection(L("The server does not answer.", "Der Server antwortet nicht."))
        case CURLE_USE_SSL_FAILED: return .connection(L("The server does not offer encryption.", "Der Server bietet keine Verschlüsselung an."))
        case CURLE_REMOTE_FILE_NOT_FOUND: return .notFound(what)
        case CURLE_REMOTE_ACCESS_DENIED: return .notFound(what)
        default: break
        }
        if reply.hasPrefix("421") { return .connection(text) }
        if !reply.isEmpty { return .server("\(text) (\(what))") }
        return .connection(String(cString: curl_easy_strerror(code)))
    }

    private func readCertificate() throws -> CertificateInfo {
        curl_easy_cleanup(handle)
        curl = curl_easy_init().map { OpaquePointer($0) }
        prepare(folder: nil, probe: true)
        _ = ftpc_set_long(handle, CURLOPT_NOBODY, 1)
        _ = curl_easy_perform(handle)
        var info: UnsafeMutablePointer<curl_certinfo>?
        _ = ftpc_get_certinfo(handle, &info)
        if let info, info.pointee.num_of_certs > 0 {
            var entry = info.pointee.certinfo[0]
            while let current = entry {
                let text = String(cString: current.pointee.data)
                if text.hasPrefix("Cert:"), let result = Certificates.info(pem: String(text.dropFirst(5))) { return result }
                entry = current.pointee.next
            }
        }
        throw FTPError.connection(L("The server’s certificate is not valid and could not be read.", "Das Zertifikat des Servers ist nicht gültig und ließ sich nicht lesen."))
    }

    // MARK: Folders

    func list(_ folder: String) throws -> [RemoteItem] {
        if useMLSD {
            do {
                return FTPListing.parseMLSD(try fetchList(folder, "MLSD"), folder: folder)
            } catch FTPError.server(let text) {
                // Older servers do not know MLSD. If LIST fails too, that error is the interesting one.
                let items = FTPListing.parseLIST(try fetchList(folder, "LIST -a"), folder: folder)
                _ = text
                useMLSD = false
                return items
            }
        }
        return FTPListing.parseLIST(try fetchList(folder, "LIST -a"), folder: folder)
    }

    /// Some servers report a link to a folder as a plain folder in MLSD. LIST shows the difference.
    func listShowingLinks(_ folder: String) throws -> [RemoteItem] {
        FTPListing.parseLIST(try fetchList(folder, "LIST -a"), folder: folder)
    }

    private func fetchList(_ folder: String, _ command: String) throws -> Data {
        do { return try fetchListOnce(folder, command) } catch let error as FTPError {
            guard server.proto != .ftp, !needsTLS12, dataConnectionRefused else { throw error }
            needsTLS12 = true
            curl_easy_cleanup(handle)
            curl = curl_easy_init().map { OpaquePointer($0) }
            return try fetchListOnce(folder, command)
        }
    }

    private func fetchListOnce(_ folder: String, _ command: String) throws -> Data {
        try run(folder: folder) { _ in
            _ = ftpc_set_long(self.handle, CURLOPT_NOBODY, 0)
            _ = ftpc_set_string(self.handle, CURLOPT_CUSTOMREQUEST, command)
        }
    }

    func info(_ path: String) throws -> RemoteItem? {
        let path = RemotePath.normalize(path, base: "/")
        if path == "/" { return RemoteItem(name: "/", path: "/", kind: .folder) }
        do {
            return try list(RemotePath.parent(path)).first { $0.path == path }
        } catch FTPError.notFound { return nil }
    }

    func makeFolder(_ path: String) throws { try command("MKD \(checked(path))") }
    func deleteFile(_ path: String) throws { try command("DELE \(checked(path))") }
    func deleteEmptyFolder(_ path: String) throws { try command("RMD \(checked(path))") }

    func move(_ from: String, to: String) throws {
        // Many FTP servers silently overwrite on rename.
        if try info(to) != nil { throw FTPError.exists(to) }
        try rename(from, to)
    }

    private func rename(_ from: String, _ to: String) throws {
        try command("RNFR \(checked(from))", "RNTO \(checked(to))")
    }

    private func command(_ commands: String...) throws { try run(folder: nil, commands: commands) { _ in } }

    /// A line break in a name would let it smuggle in further FTP commands.
    private func checked(_ path: String) throws -> String {
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw FTPError.local(L("The name contains characters that are not allowed.", "Der Name enthält unzulässige Zeichen."))
        }
        return path
    }

    // MARK: Files

    func upload(_ local: URL, to path: String, replacing: RemoteItem?, progress: @escaping ProgressHandler) throws {
        let source = try FileHandle(forReadingFrom: local)
        defer { try? source.close() }
        let size = try source.seekToEnd()
        try source.seek(toOffset: 0)
        _ = try checked(path)
        // MLSD often lacks permissions and hides links, so look twice before replacing.
        let replacing = try replacing.map { old in try careful(old) }
        let throughLink = replacing?.kind == .link
        let target = throughLink ? path : temporaryPath(for: path)
        do {
            try run(folder: RemotePath.parent(target), file: RemotePath.name(target)) { context in
                context.source = source
                context.progress = progress
                _ = ftpc_set_long(self.handle, CURLOPT_UPLOAD, 1)
                _ = ftpc_set_offset(self.handle, CURLOPT_INFILESIZE_LARGE, curl_off_t(size))
            }
            if throughLink { return }
            if replacing != nil {
                if let permissions = replacing?.permissions {
                    try? command("SITE CHMOD \(String(permissions, radix: 8)) \(checked(target))")
                }
                do { try rename(target, path) } catch FTPError.server {
                    // This server does not overwrite on rename.
                    try deleteFile(path)
                    try rename(target, path)
                }
            } else {
                try move(target, to: path)
            }
        } catch {
            if !throughLink {
                if (error as? FTPError)?.breaksSession == true { unfinished = target } else if !cancelled.isSet { try? deleteFile(target) }
            }
            throw error
        }
    }

    private var lastLook: (folder: String, items: [String: RemoteItem])?

    private func careful(_ item: RemoteItem) throws -> RemoteItem {
        let folder = RemotePath.parent(item.path)
        if lastLook?.folder != folder {
            let items = try listShowingLinks(folder).map { ($0.path, $0) }
            lastLook = (folder, Dictionary(items, uniquingKeysWith: { a, _ in a }))
        }
        return lastLook?.items[item.path] ?? item
    }

    func download(_ path: String, into local: URL, progress: @escaping ProgressHandler) throws {
        let target = try FileHandle(forWritingTo: local)
        defer { try? target.close() }
        try run(folder: RemotePath.parent(path), file: RemotePath.name(path)) { context in
            context.target = target
            context.progress = progress
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

enum FTPListing {
    static func parseMLSD(_ data: Data, folder: String) -> [RemoteItem] {
        lines(data).compactMap { line in
            guard let space = line.firstIndex(of: " ") else { return nil }
            let name = String(line[line.index(after: space)...])
            guard RemotePath.isSafeName(name) else { return nil }
            var facts: [String: String] = [:]
            for fact in line[..<space].split(separator: ";") {
                let pair = fact.split(separator: "=", maxSplits: 1)
                if pair.count == 2 { facts[pair[0].lowercased()] = String(pair[1]) }
            }
            let type = facts["type"]?.lowercased() ?? "file"
            if type == "cdir" || type == "pdir" { return nil }
            let kind: RemoteItem.Kind = type == "dir" ? .folder : type == "file" ? .file
                : type.hasPrefix("os.unix=slink") || type.hasPrefix("os.unix=symlink") ? .link : .other
            // MLSD does not say where a link leads. Treat it as a folder so that it can be opened.
            return RemoteItem(name: name, path: RemotePath.join(folder, name), kind: kind,
                              opensAsFolder: kind == .folder || kind == .link,
                              size: facts["size"].flatMap(Int64.init) ?? 0,
                              modified: facts["modify"].flatMap { utc("yyyyMMddHHmmss").date(from: String($0.prefix(14))) },
                              permissions: facts["unix.mode"].flatMap { UInt32($0, radix: 8) }.map { $0 & 0o7777 })
        }
    }

    static func parseLIST(_ data: Data, folder: String, now: Date = Date()) -> [RemoteItem] {
        lines(data).compactMap { unix($0, folder, now) ?? windows($0, folder) }
    }

    private static func lines(_ data: Data) -> [String] {
        data.split(separator: 10).map {
            String(decoding: $0.last == 13 ? $0.dropLast() : $0, as: UTF8.self)
        }
    }

    private static func utc(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f
    }

    // drwxr-xr-x  2 user group  4096 Dec 30 14:05 name
    private static func unix(_ line: String, _ folder: String, _ now: Date) -> RemoteItem? {
        let pattern = #/^([-dlbcps])([-rwxsStT]{9})[+@.]?\s+\d+\s+(?:\S+\s+){1,2}?(\d+)\s+(\S+\s+\S+\s+(?:\d{4}|\d{1,2}:\d{2})|\d{4}-\d\d-\d\d\s+\d\d:\d\d)\s(.+)$/#
        guard let m = line.wholeMatch(of: pattern) else { return nil }
        let kind: RemoteItem.Kind = switch m.1 { case "d": .folder; case "l": .link; case "-": .file; default: .other }
        var name = String(m.5)
        if kind == .link, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
        guard RemotePath.isSafeName(name) else { return nil }
        var mode: UInt32 = 0
        for (index, character) in m.2.enumerated() where character != "-" && character != "S" && character != "T" {
            mode |= 1 << UInt32(8 - index)
        }
        return RemoteItem(name: name, path: RemotePath.join(folder, name), kind: kind,
                          opensAsFolder: kind == .folder || kind == .link,
                          size: Int64(m.3) ?? 0, modified: date(String(m.4), now), permissions: mode)
    }

    private static func date(_ text: String, _ now: Date) -> Date? {
        let clean = text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        if let d = utc("yyyy-MM-dd HH:mm").date(from: clean) ?? utc("MMM d yyyy").date(from: clean) { return d }
        // Without a year the date is from the last twelve months.
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        guard let d = utc("yyyy MMM d HH:mm").date(from: "\(year) \(clean)") else { return nil }
        return d > now.addingTimeInterval(86400) ? utc("yyyy MMM d HH:mm").date(from: "\(year - 1) \(clean)") : d
    }

    // 12-30-26  02:05PM       <DIR>          name
    private static func windows(_ line: String, _ folder: String) -> RemoteItem? {
        let pattern = #/^(\d\d-\d\d-\d{2,4}\s+\d\d:\d\d(?:[AP]M)?)\s+(<DIR>|\d+)\s+(.+)$/#
        guard let m = line.wholeMatch(of: pattern), RemotePath.isSafeName(String(m.3)) else { return nil }
        let clean = m.1.split(separator: " ").joined(separator: " ")
        let date = ["MM-dd-yy hh:mma", "MM-dd-yyyy hh:mma", "MM-dd-yy HH:mm", "MM-dd-yyyy HH:mm"]
            .lazy.compactMap { utc($0).date(from: clean) }.first
        return RemoteItem(name: String(m.3), path: RemotePath.join(folder, String(m.3)),
                          kind: m.2 == "<DIR>" ? .folder : .file, size: Int64(m.2) ?? 0, modified: date)
    }
}

enum Certificates {
    static func info(pem: String) -> CertificateInfo? {
        let base64 = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: base64), let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let spki = publicKeyInfo(der) else { return nil }
        let fingerprint = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
        return CertificateInfo(subject: SecCertificateCopySubjectSummary(certificate) as String? ?? L("no name", "ohne Namen"),
                               fingerprint: fingerprint,
                               pin: "sha256//" + Data(SHA256.hash(data: spki)).base64EncodedString())
    }

    /// Cuts the SubjectPublicKeyInfo out of a certificate. curl compares the hash of exactly these bytes.
    static func publicKeyInfo(_ der: Data) -> Data? {
        let bytes = [UInt8](der)
        func element(_ at: Int) -> (content: Int, end: Int)? {
            guard at + 1 < bytes.count else { return nil }
            var length = Int(bytes[at + 1]), start = at + 2
            if length >= 0x80 {
                let count = length & 0x7f
                guard (1...4).contains(count), start + count <= bytes.count else { return nil }
                length = bytes[start..<(start + count)].reduce(0) { $0 << 8 | Int($1) }
                start += count
            }
            guard start + length <= bytes.count else { return nil }
            return (start, start + length)
        }
        guard let outer = element(0), let body = element(outer.content) else { return nil }
        var at = body.content
        if at < bytes.count, bytes[at] == 0xA0 { guard let version = element(at) else { return nil }; at = version.end }
        for _ in 0..<5 { guard let skip = element(at) else { return nil }; at = skip.end } // serial … subject
        guard let key = element(at) else { return nil }
        return Data(bytes[at..<key.end])
    }
}
