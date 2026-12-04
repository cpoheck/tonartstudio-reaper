#!/bin/sh
# Verlinkt den Skriptordner des Repos nach REAPER, damit Änderungen sofort in REAPER landen.
# In REAPER danach einmalig die Actions aus .../Scripts/tonartstudio_DDP_dev laden (Editor + Einzelactions).
# Eine Installation über ReaPack bleibt davon unberührt; zum Testen die _dev-Actions benutzen.
set -e
cd "$(dirname "$0")/.."
TARGET="${1:-$HOME/Library/Application Support/REAPER/Scripts/tonartstudio_DDP_dev}"
if [ -e "$TARGET" ] && [ ! -L "$TARGET" ]; then
  echo "$TARGET existiert und ist kein Link - bitte prüfen."; exit 1
fi
ln -sfn "$(pwd)/Mastering/tonartstudio_DDP" "$TARGET"
echo "Verlinkt: $TARGET -> $(pwd)/Mastering/tonartstudio_DDP"
