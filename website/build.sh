#!/bin/sh
# Makes the clean copy for the web server in dist/agentftp/.
set -e
cd "$(dirname "$0")"
mkdir -p dist/agentftp
rsync -a --delete --exclude _old --exclude source --exclude README.md --exclude build.sh --exclude dist --exclude .DS_Store ./ dist/agentftp/
# This tag is only for the preview on claude.ai.
sed -i '' '/<meta name="claude:search"/d' dist/agentftp/index.html
# New files get a new address, so browsers do not keep an old style or script.
for file in style.css site.js lang.js; do
  mark=$(shasum "$file" | cut -c1-8)
  sed -i '' -E "s#(\"(\.\./)?$file)\"#\1?v=$mark\"#" dist/agentftp/*.html dist/agentftp/de/*.html
done
