#!/bin/bash
# Pictures of the app with a local demo server. Usage: pictures.sh <new folder> [light|dark] [en|de]. Needs uv, takes about 30 seconds.
set -euo pipefail
out=$1; mkdir "$out" "$out/home" "$out/root"; out=$(cd "$out" && pwd)
cd "$(dirname "$0")/.."
swift build 2>&1 | grep "error:" || true
app="$out/Debug.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/debug/FTPApp "$app/Contents/MacOS/debug"
cp Resources/* "$app/Contents/Resources/"
swift scripts/icon.swift "$out/icon.iconset"; iconutil -c icns "$out/icon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
plutil -create xml1 "$app/Contents/Info.plist"
for pair in CFBundleExecutable=debug "CFBundleIdentifier=test.ftp-tool.pictures-${2:-light}-${3:-en}" CFBundlePackageType=APPL CFBundleIconFile=AppIcon CFBundleDevelopmentRegion=en; do
    plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Contents/Info.plist"
done
plutil -insert NSHighResolutionCapable -bool true "$app/Contents/Info.plist"
codesign -f -s - "$app" 2>/dev/null
uv run -q --no-project --python 3.12 --with asyncssh python Tests/demoserver.py "$out/root" "$out/home" "${3:-en}" > "$out/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do [ -f "$out/home/servers.json" ] && break; sleep 0.1; done
perl -e 'alarm 80; exec @ARGV' open -W -n -o "$out/out.txt" --env "FTPTOOL_HOSTS=My Website=sftp.example.com;Photo Archive=photos.example.net;Club Site=club.example.org;Meine Website=sftp.example.com;Fotoarchiv=fotos.example.net;Vereinsseite=verein.example.org;Portfolio=portfolio.example.com" \
    --env "FTPTOOL_HOME=$out/home" --env "FTPTOOL_SNAP=$out" --env "FTPTOOL_LOOK=${2:-light}" --env "FTPTOOL_LANG=${3:-en}" "$app" --args -AppleLocale "$([ "${3:-en}" = de ] && echo de_DE || echo en_US)"
