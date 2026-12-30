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
            "description": "Dateien auf deine Server hoch- und herunterladen.",
            "long_description": "Was Claude auf einem Server darf, stellst du in \(Brand.name) bei jedem Server ein. Neue Server sind gesperrt. Passwörter bleiben im Schlüsselbund.",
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
        guard zip.terminationStatus == 0 else { throw FTPError.local("Die Datei für Claude ließ sich nicht anlegen.") }
        return file
    }

    /// Looks where the app was, then where apps usually are, then asks Spotlight. So moving the app does no harm.
    private static func script(_ program: String) -> String {
        let quoted = "'" + program.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        #!/bin/sh
        for program in \(quoted) "/Applications/\(Brand.name).app/Contents/MacOS/\(Brand.id)" "$HOME/Applications/\(Brand.name).app/Contents/MacOS/\(Brand.id)"; do
            [ -x "$program" ] && exec "$program" --mcp
        done
        app=$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == 'com.leingruberconsulting.\(Brand.id)'" | /usr/bin/head -n 1)
        [ -n "$app" ] && exec "$app/Contents/MacOS/\(Brand.id)" --mcp
        echo "\(Brand.name) was not found on this Mac." >&2
        exit 1

        """
    }
}
