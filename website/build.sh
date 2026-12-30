#!/bin/sh
# Makes the clean copy for the web server in dist/agentftp/.
set -e
cd "$(dirname "$0")"
mkdir -p dist/agentftp
rsync -a --delete --exclude _old --exclude source --exclude README.md --exclude build.sh --exclude dist --exclude .DS_Store ./ dist/agentftp/
# This tag is only for the preview on claude.ai.
sed -i '' '/<meta name="claude:search"/d' dist/agentftp/index.html
