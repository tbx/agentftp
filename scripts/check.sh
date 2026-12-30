#!/bin/bash
# Builds the app and runs all checks against throwaway servers on this Mac. Needs uv.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build 2>&1 | grep -E "error|Build" || true
work=$(mktemp -d "${TMPDIR:-/tmp}/ftp-tool-check.XXXXXX")
uv run --no-project --python 3.12 --with pyftpdlib --with pyopenssl --with asyncssh \
    python Tests/testserver.py "$work" > "$work/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null; wait $server 2>/dev/null || true; rm -rf "$work"' EXIT
for _ in $(seq 300); do [ -f "$work/ready.json" ] && break; sleep 0.2; done
[ -f "$work/ready.json" ] || { cat "$work/server.log"; exit 1; }
FTPTOOL_HOME="$work/home" .build/debug/FTPCheck "$work/ready.json"
