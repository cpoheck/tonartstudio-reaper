#!/bin/sh
# Legt das öffentliche GitHub-Repository an und lädt alles hoch (einmalig).
# Aufruf im Terminal:  sh publish.sh            (Name: tonartstudio-reaper)
#                      sh publish.sh anderer-name
set -e
cd "$(dirname "$0")"
REPO="${1:-tonartstudio-reaper}"

if ! command -v gh >/dev/null 2>&1; then
  echo "GitHub CLI (gh) fehlt. Installieren mit:  brew install gh   - danach erneut starten."
  exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
  echo "Bitte einmal bei GitHub anmelden:"
  gh auth login
fi
OWNER="$(gh api user --jq .login)"
echo "GitHub-Konto: $OWNER   Repository: $REPO (öffentlich)"

sed -e "s/__OWNER__/$OWNER/g" -e "s/__REPO__/$REPO/g" index.template.xml > index.xml
sed -e "s/__OWNER__/$OWNER/g" -e "s/__REPO__/$REPO/g" README.template.md > README.md

if [ ! -d .git ]; then
  git init -q -b main
fi
git add -A
git commit -q -m "tonartstudio DDP Editor $(grep -o 'version name="[^"]*"' index.xml | head -1 | cut -d'"' -f2)" || true
gh repo create "$REPO" --public --source . --push \
  --description "tonartstudio DDP Editor für REAPER - Trackmarker, DDP-Metadaten, PQ-Sheet"

echo ""
echo "Fertig. Adresse für ReaPack (Extensions > ReaPack > Import repositories):"
echo "  https://github.com/$OWNER/$REPO/raw/main/index.xml"
