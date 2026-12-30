#!/bin/bash
# Packs a finished app into a disk image. Usage: build-dmg.sh <AgentFTP.app> <new AgentFTP.dmg>. Needs uv.
# The website links to releases/latest/download/AgentFTP.dmg, so every release needs a file with that name.
# The background is a picture of scripts/dmg/window.html, 640 x 400, taken at double size.
set -euo pipefail
app=$(cd "$1" && pwd)
case $2 in /*) out=$2;; *) out=$PWD/$2;; esac
[ ! -e "$out" ] || { echo "$out exists already"; exit 1; }
codesign --verify --deep --strict "$app"
cd "$(dirname "$0")/dmg"
work=$(mktemp -d); trap 'rm -r "$work"' EXIT
sips -z 400 640 background@2x.png --out "$work/background.png" > /dev/null
cp background@2x.png "$work/"
uv run -q --no-project --python 3.12 --with dmgbuild==2.0.0 dmgbuild -s settings.py -D app="$app" -D background="$work/background.png" AgentFTP "$out"
