# AgentFTP

An FTP program for the Mac that Claude can use too. SFTP, FTPS and FTP, one file list per server: drag files in, drag files out. Made for uploading many photos to an ordinary web host.

![AgentFTP with a folder on a server](docs/app.png)

**Website and manual:** https://leingruber.com/agentftp/ ([manual, in German](https://leingruber.com/agentftp/doku.html))

- Several servers in one list, passwords only in the macOS keychain.
- Transfers go on by themselves after a broken connection. No half photos on the server.
- Double view with this Mac next to the server (Cmd+D).
- Built-in MCP server: one click installs it in the Claude app. You set per server what Claude may do. Before uploads, replacing, moving and deleting it asks you, before replacing and deleting twice.

Needs a Mac with Apple chip and macOS 26 or newer. English and German: the app follows the language of macOS, or your choice in the menu AgentFTP > Language. The app is not notarised by Apple, so macOS asks once in System Settings, Privacy & Security.

## Build
Swift, no third-party packages, no Xcode needed (Command Line Tools are enough).

    ./scripts/build-app.sh          # builds dist/AgentFTP.app
    ./scripts/check.sh              # all checks in both languages against local throwaway servers, needs uv, about 25 seconds
    .build/debug/FTPCheck --public  # FTPS with a real certificate, against test.rebex.net

## Layout
- `Sources/FTPCore`: everything without a window. `Brand.swift` holds the name. `SFTPSession` speaks SFTP through `/usr/bin/ssh`, `FTPSession` uses the system libcurl, `Transfer` moves files and folders, `MCPServer` is the MCP part.
- `Sources/FTPApp`: the app (SwiftUI, file list in AppKit). `main.swift` also starts the MCP server (`--mcp`) and the password helper for ssh.
- `website`: the website, a copy. The original is a folder next to this repository, `scripts/website.sh` brings changes over.
- `Sources/FTPCheck`, `Tests/testserver.py`: checks and test servers.

## Things to know
- Texts stand in the code in both languages, English first: `L("Upload", "Hochladen")` (`Language.swift`). `FTPTOOL_LANG=en|de` forces one for checks and pictures. Claude’s questions follow the setting of the app; tool descriptions for the model are English only.
- `@State` is written `@UIState`: the macro plug-in for `@State` comes only with Xcode.
- Uploads go to a temporary name and are renamed at the end, so a broken connection never leaves half a photo.
- `SteadySession` connects again after a break and goes on with the current file: transfers try for about a minute, browsing once. The half file of the broken attempt is removed afterwards. Checks: `Tests/bigupload.py`, `Tests/cutftp.py`.
- `ClaudeExtension` makes the `.mcpb` file for the Claude app when the user clicks the button. It only holds a script that finds and starts the installed app. The MCP checks start the server through it.
- After an update the user has to open the app once before Claude starts it. Otherwise macOS holds back the unknown version. Start problems are logged in Claude's log and in `claude-start.txt`.
- FTP: `MLSD` can show a link as a folder. Deleting therefore uses `LIST`, which shows links.
- FTPS: if a server refuses the data connection, the session switches to TLS 1.2, because the macOS library cannot resume TLS 1.3 sessions and many servers insist on it.
- `Approval` asks the user inside the MCP client before uploads, replacing, moving and deleting: as a form (elicitation, current and older protocol) or, without form support, as a chat question with a one-time code.
- Passwords: login keychain only. Host keys and settings: `~/Library/Application Support/<id>/`. What Claude did is logged there in `claude-log.txt`.
- `FTPTOOL_HOME=<folder>` uses other settings and keychain entries. In debug builds `FTPTOOL_SNAP=<folder>` runs a tour and saves pictures.
- `Look.swift` holds colours and drawn parts. Titles use Archivo (SIL OFL, `Resources/`). Logo and icon are drawn by `icons/draw.py`. The green accent colour is set in `main.swift`, because an asset catalog needs Xcode.
- `FTPTOOL_HOSTS="Name=example.com"` shows an example address in debug builds, `FTPTOOL_LOOK=light|dark` picks the look.

## License
Copyright (C) 2026 Tobias Leingruber. AgentFTP is free software under the GNU General Public License, version 3, see [LICENSE](LICENSE). It comes without any warranty.

- The font Archivo (`Resources/`, `website/fonts/`) has its own license, the SIL Open Font License 1.1. Its text is next to the font.
- The license does not cover the name AgentFTP and the logo. Please give a changed version its own name and sign.
- AgentFTP is an independent product. Claude is a trademark of Anthropic.
