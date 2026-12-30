import Foundation

/// ssh does not read passwords from a pipe. It starts a helper program and reads the helper's output.
/// The helper is this same program. The password waits in a private FIFO, so it is never written
/// to disk and never shows up in arguments or environment variables.
public final class AskPass {
    private static let variable = "FTPTOOL_ASKPASS_FIFO"
    private let folder: URL
    private let descriptor: Int32

    /// Call first in main(). Does not return when ssh started us as the helper.
    public static func answerIfAsked() {
        guard let path = getenv(variable).map({ String(cString: $0) }) else { return }
        let fd = open(path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { exit(1) }
        var line: [UInt8] = []
        var byte: UInt8 = 0
        while read(fd, &byte, 1) == 1 {
            line.append(byte)
            if byte == 10 {
                FileHandle.standardOutput.write(Data(line))
                exit(0)
            }
        }
        exit(1)
    }

    init(password: String) throws {
        guard !password.contains("\n") else { throw FTPError.local(L("The password contains a line break.", "Das Passwort enthält einen Zeilenumbruch.")) }
        folder = FileManager.default.temporaryDirectory.appending(path: "ftp-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let path = folder.appending(path: "p").path
        guard mkfifo(path, 0o600) == 0 else { throw FTPError.local(L("Could not pass the password to ssh.", "Die Passwort-Übergabe an ssh ging nicht.")) }
        descriptor = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        // ssh may ask twice, once per sign-in method.
        let bytes = Array((password + "\n" + password + "\n").utf8)
        guard descriptor >= 0, write(descriptor, bytes, bytes.count) == bytes.count else {
            throw FTPError.local(L("Could not pass the password to ssh.", "Die Passwort-Übergabe an ssh ging nicht."))
        }
    }

    var environment: [String: String] {
        ["SSH_ASKPASS": Bundle.main.executablePath ?? CommandLine.arguments[0],
         "SSH_ASKPASS_REQUIRE": "force",
         Self.variable: folder.appending(path: "p").path]
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
        try? FileManager.default.removeItem(at: folder)
    }
}
