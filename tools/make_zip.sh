#!/bin/sh
# Baut das Zip zur manuellen Installation (ohne ReaPack): dist/tonartstudio_DDP_Editor.zip
set -e
cd "$(dirname "$0")/.."
rm -rf dist/tonartstudio_DDP && mkdir -p dist/tonartstudio_DDP
cp Mastering/tonartstudio_DDP/*.lua Mastering/tonartstudio_DDP/*.py docs/LIESMICH.md dist/tonartstudio_DDP/
rm -f dist/tonartstudio_DDP_Editor.zip
(cd dist && zip -qr tonartstudio_DDP_Editor.zip tonartstudio_DDP)
rm -rf dist/tonartstudio_DDP
echo "dist/tonartstudio_DDP_Editor.zip"
