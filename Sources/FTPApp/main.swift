import Foundation
import FTPCore

// One program, three jobs: password helper for ssh, MCP server for Claude, and the app.
AskPass.answerIfAsked()
if CommandLine.arguments.contains("--mcp") {
    MCPServer().run()
} else {
    // Green selections and buttons, in this app only. Without Xcode there is no asset catalog to set the accent colour.
    UserDefaults.standard.set(3, forKey: "AppleAccentColor")
    FTPToolApp.main()
}
