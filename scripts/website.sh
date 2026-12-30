#!/bin/sh
# Takes the website into this repository. The original is ../agentftp-website: change it there, then run this.
# Its README holds working notes and stays out.
set -e
cd "$(dirname "$0")/.."
[ -f ../agentftp-website/index.html ] || { echo "../agentftp-website is missing"; exit 1; }
rsync -a --delete --exclude _old --exclude dist --exclude .DS_Store --exclude README.md ../agentftp-website/ website/
