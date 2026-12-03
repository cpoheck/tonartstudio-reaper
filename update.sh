#!/bin/sh
# Lädt eine neue Version hoch (nach publish.sh). Aufruf:  sh update.sh
set -e
cd "$(dirname "$0")"
OWNER="$(gh api user --jq .login)"
REPO="$(basename "$(git config --get remote.origin.url)" .git)"
sed -e "s/__OWNER__/$OWNER/g" -e "s/__REPO__/$REPO/g" index.template.xml > index.xml
sed -e "s/__OWNER__/$OWNER/g" -e "s/__REPO__/$REPO/g" README.template.md > README.md
git add -A
git commit -q -m "tonartstudio DDP Editor $(grep -o 'version name="[^"]*"' index.xml | head -1 | cut -d'"' -f2)"
git push -q
echo "Hochgeladen. Kollegen bekommen das Update über ReaPack > Synchronize packages."
