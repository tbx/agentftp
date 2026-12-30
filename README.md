# AgentFTP

An FTP program for the Mac that Claude can use too. SFTP, FTPS and FTP, one file list per server: drag files in, drag files out. Made for uploading many photos to an ordinary web host.

![AgentFTP with a folder on a server](docs/app.png)

**Website:** https://leingruber.com/agentftp/ · **Manual:** https://leingruber.com/agentftp/docs.html

- Several servers in one list, passwords only in the macOS keychain.
- Transfers go on by themselves after a broken connection. No half photos on the server.
- Double view with this Mac next to the server (Cmd+D).
- Built-in MCP server: one click installs it in the Claude app. You set per server what Claude may do. Before uploads, replacing, moving and deleting it asks you, before replacing and deleting twice.

The app speaks English and German. It follows the language of macOS, or your choice in the menu AgentFTP > Language.

## Install
You need a Mac with an Apple chip (M1 or newer) and macOS 26 or newer.

1. Download [AgentFTP.dmg](https://github.com/tbx/agentftp/releases/latest/download/AgentFTP.dmg) and open it. [AgentFTP.zip](https://github.com/tbx/agentftp/releases/latest/download/AgentFTP.zip) holds the same app.
2. Drag AgentFTP into the Applications folder and open it from there. macOS says that it could not check the app. Click **Done**, not “Move to Trash”.
3. Open **System Settings > Privacy & Security**, scroll down to **Security** and click **Open Anyway** next to the message about AgentFTP. Confirm with your login password.

The button is only there for about an hour after you tried to open the app. macOS warns because AgentFTP is not notarized by Apple, which is a paid check for developers. Only continue if you trust the source: read the code, compare the SHA-256 in the release, or build the app yourself.

**New version:** quit Claude and AgentFTP, replace the app, open AgentFTP once yourself, then open Claude. Your servers and passwords stay.

**Early version:** keep a backup of your website and start with a folder that is not important.

## Use it with Claude
1. Add a server in AgentFTP. Under “Claude may”, set what Claude is allowed to do there. New servers are locked.
2. Click “Connect to Claude” at the bottom left, then “Install in Claude”, and confirm in the Claude app. For Claude Code the same window shows the command.
3. Tell Claude what to do: “Upload the summer-party folder from my desktop to My Website.”

Claude never gets your password. It does see the names, addresses and file lists of the servers you open up, and the text files it reads there.

## Build
Swift, no third-party packages, no Xcode needed (Command Line Tools are enough).

    ./scripts/build-app.sh          # builds dist/AgentFTP.app
    ./scripts/release.sh <folder>   # app as AgentFTP.dmg and AgentFTP.zip with SHA-256, needs uv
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
