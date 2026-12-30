#!/bin/bash
# Everything for a release: builds the app and packs AgentFTP.zip and AgentFTP.dmg with their SHA-256. Usage: release.sh <new folder>
# The website links to exactly these file names. Uploads nothing. Needs uv.
set -euo pipefail
mkdir "$1"; out=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
./scripts/build-app.sh "$work" > /dev/null; app=$(ls -d "$work"/*.app)
name=$(basename "$app" .app)
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$out/$name.zip"
./scripts/build-dmg.sh "$app" "$out/$name.dmg" > /dev/null
cd "$out"
for file in "$name.zip" "$name.dmg"; do shasum -a 256 "$file" | tee "$file.sha256"; done
