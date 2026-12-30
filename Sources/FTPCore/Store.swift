import CryptoKit
import Foundation
import Security

/// Files in ~/Library/Application Support/the app. Passwords are never stored here.
public enum Storage {
    /// FTPTOOL_HOME lets the checks run without touching the real server list or keychain entries.
    static let override = ProcessInfo.processInfo.environment["FTPTOOL_HOME"]

    public static let folder: URL = {
        let url = override.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: Brand.id)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }()

    static var serversFile: URL { folder.appending(path: "servers.json") }
    static var knownHostsFile: URL { folder.appending(path: "known_hosts") }
    public static var claudeLog: URL {
        // The name before version 0.3.0. A log that has begun there goes on there.
        let old = folder.appending(path: "claude-protokoll.txt")
        return FileManager.default.fileExists(atPath: old.path) ? old : folder.appending(path: "claude-log.txt")
    }

    public static func loadServers() throws -> [Server] {
        guard FileManager.default.fileExists(atPath: serversFile.path) else { return [] }
        return try JSONDecoder().decode([Server].self, from: Data(contentsOf: serversFile))
    }

    public static func saveServers(_ servers: [Server]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(servers).write(to: serversFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: serversFile.path)
    }

    public static func logClaude(_ line: String) {
        let clean = line.replacingOccurrences(of: "\n", with: " ")
        let data = Data("\(Date().formatted(.iso8601)) \(clean)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: claudeLog) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: claudeLog)
        }
    }
}

public enum Passwords {
    private static let service = Storage.override == nil ? Brand.id : Brand.id + "-test"

    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString]
    }

    public static func load(_ id: UUID) throws -> String? {
        var q = query(id)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw failure(status) }
        return String(decoding: data, as: UTF8.self)
    }

    public static func save(_ password: String, for server: Server) throws {
        let data = Data(password.utf8)
        var status = SecItemUpdate(query(server.id) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(server.id)
            q[kSecValueData] = data
            q[kSecAttrLabel] = "\(Brand.name): \(server.displayName)"
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    public static func delete(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private static func failure(_ status: OSStatus) -> FTPError {
        .local(L("Keychain: ", "Schlüsselbund: ") + "\(SecCopyErrorMessageString(status, nil) as String? ?? L("Error \(status)", "Fehler \(status)"))")
    }
}

/// Host keys the user has confirmed, in the normal known_hosts format so that ssh itself enforces them.
public enum KnownHosts {
    static func entryName(host: String, port: Int) -> String { port == 22 ? host : "[\(host)]:\(port)" }

    public static func trust(_ key: HostKey, for server: Server) throws {
        var lines = otherLines(server)
        lines.append("\(entryName(host: server.host.lowercased(), port: server.port)) \(key.type) \(key.base64)")
        try write(lines)
    }

    public static func forget(_ server: Server) throws { try write(otherLines(server)) }

    private static func otherLines(_ server: Server) -> [String] {
        let name = entryName(host: server.host.lowercased(), port: server.port)
        let text = (try? String(contentsOf: Storage.knownHostsFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init).filter { !$0.hasPrefix(name + " ") }
    }

    private static func write(_ lines: [String]) throws {
        let text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: Storage.knownHostsFile, options: .atomic)
    }

    /// Asks the server for its key. The answer is only shown to the user; ssh checks it again on every connection.
    static func scan(host: String, port: Int) throws -> HostKey {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keyscan")
        process.arguments = ["-T", "10", "-p", String(port), "-t", "ed25519,ecdsa,rsa", "--", host]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        let keys = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { line -> HostKey? in
            let parts = line.split(separator: " ")
            guard parts.count >= 3, let raw = Data(base64Encoded: String(parts[2])) else { return nil }
            let hash = Data(SHA256.hash(data: raw)).base64EncodedString().replacingOccurrences(of: "=", with: "")
            return HostKey(type: String(parts[1]), base64: String(parts[2]), fingerprint: "SHA256:" + hash)
        }
        for prefix in ["ssh-ed25519", "ecdsa", "ssh-rsa"] {
            if let key = keys.first(where: { $0.type.hasPrefix(prefix) }) { return key }
        }
        throw FTPError.connection(L("The server did not send a key.", "Der Server hat keinen Schlüssel geschickt."))
    }
}
