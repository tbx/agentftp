import Foundation

/// The file that connects Claude with one click: a desktop extension (.mcpb, a zip with a manifest).
/// It holds no copy of the program, only a short script that starts the installed app as MCP server.
public enum ClaudeExtension {
    public static func make(program: String, icon: Data?) throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: "\(Brand.id)-\(UUID().uuidString)")
        let content = work.appending(path: "content"), file = work.appending(path: "\(Brand.name).mcpb")
        try files.createDirectory(at: content.appending(path: "server"), withIntermediateDirectories: true)
        try Data(script(program).utf8).write(to: content.appending(path: "server/start.sh"))
        try icon?.write(to: content.appending(path: "icon.png"))
        var manifest: [String: Any] = [
            "manifest_version": "0.3", "name": Brand.id, "display_name": Brand.name, "version": Brand.version,
            "description": L("Upload files to your servers and download them.", "Dateien auf deine Server hoch- und herunterladen."),
            "long_description": L("You set what Claude may do on each server in \(Brand.name). New servers are locked. Passwords stay in the keychain.", "Was Claude auf einem Server darf, stellst du in \(Brand.name) bei jedem Server ein. Neue Server sind gesperrt. Passwörter bleiben im Schlüsselbund."),
            "author": ["name": "Leingruber Consulting", "url": "https://leingruberconsulting.com"],
            // Started through sh, so it does not matter whether unpacking keeps the executable mark.
            "server": ["type": "binary", "entry_point": "server/start.sh",
                       "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/start.sh"], "env": [String: String]()] as [String: Any]] as [String: Any],
            "tools": MCPServer.toolTitles.map { ["name": $0.name, "description": $0.title] },
            "compatibility": ["platforms": ["darwin"]],
        ]
        if icon != nil { manifest["icon"] = "icon.png" }
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]).write(to: content.appending(path: "manifest.json"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-X", "-r", file.path, "."]
        zip.currentDirectoryURL = content
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw FTPError.local(L("Could not create the file for Claude.", "Die Datei für Claude ließ sich nicht anlegen.")) }
        return file
    }

    /// From these places the app may vanish or be locked by macOS, so Claude could not start it later.
    public static func isTemporaryPlace(_ program: String) -> Bool {
        ["/AppTranslocation/", "/Downloads/", "/.Trash/"].contains { program.contains($0) } || program.hasPrefix("/Volumes/")
    }

    /// Looks where the app was, then where apps usually are, then asks Spotlight. So moving the app does no harm.
    /// Everything that goes wrong ends up in Claude's log (stderr) and in claude-start.txt.
    private static func script(_ program: String) -> String {
        let quoted = "'" + program.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        #!/bin/sh
        folder="${FTPTOOL_HOME:-$HOME/Library/Application Support/\(Brand.id)}"
        say() {
            echo "\(Brand.name): $1" >&2
            mkdir -p "$folder" 2>/dev/null && echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$folder/claude-start.txt"
        }
        start() {
            # A new version from the internet waits for the user's yes. macOS asks when the user opens it, not reliably when Claude does.
            mark=$(/usr/bin/xattr -p com.apple.quarantine "$1" 2>/dev/null | cut -d';' -f1)
            [ -n "$mark" ] && [ $((0x$mark & 0x40)) -eq 0 ] && say "macOS has not cleared this version yet. Open \(Brand.name) once yourself, then restart Claude."
            for try in 1 2; do
                begin=$(date +%s)
                "$1" --mcp
                status=$?
                [ $status -eq 0 ] && exit 0
                say "Ended with status $status: $1"
                [ $status -eq 137 ] && say "macOS stopped the app. Open \(Brand.name) once yourself, then restart Claude."
                # Only a program that was stopped right at the start has not read anything yet and can be started again.
                [ $status -ge 128 ] && [ $(($(date +%s) - begin)) -le 2 ] || exit $status
                sleep 1
            done
            exit $status
        }
        for program in \(quoted) "/Applications/\(Brand.name).app/Contents/MacOS/\(Brand.id)" "$HOME/Applications/\(Brand.name).app/Contents/MacOS/\(Brand.id)"; do
            [ -x "$program" ] && start "$program"
        done
        app=$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == 'com.leingruberconsulting.\(Brand.id)'" | /usr/bin/head -n 1)
        [ -n "$app" ] && start "$app/Contents/MacOS/\(Brand.id)"
        say "The app was not found on this Mac. Put it into Applications and click \\"\(L("Install in Claude", "In Claude installieren"))\\" there again."
        exit 1

        """
    }
}
