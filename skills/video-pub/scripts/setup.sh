#!/usr/bin/env bash
# setup.sh — installe une fois les outils, hors de tout repo, dans ~/.cache/video-pub :
#   ffmpeg-static (découpe des plans, clips.sh) et Remotion (composition et rendu, dans remotion/).
# Remotion est gratuit pour une personne seule ou une entreprise de 3 salariés au plus : ni compte ni clé.
# Sans effet si c'est déjà installé. Affiche le chemin de ffmpeg.
set -euo pipefail
DIR="$HOME/.cache/video-pub"; RV=4.0.546
command -v node >/dev/null || { echo "node introuvable"; exit 1; }
mkdir -p "$DIR/remotion"
if [ ! -d "$DIR/node_modules/ffmpeg-static" ]; then
  (cd "$DIR" && { [ -f package.json ] || npm init -y >/dev/null; } && npm i --silent --no-audit --no-fund ffmpeg-static@5.2.0)
fi
if [ "$(node -p "try{require('$DIR/remotion/node_modules/remotion/package.json').version}catch{''}")" != "$RV" ]; then
  cp "$(dirname "$0")/../template/package.json" "$DIR/remotion/package.json"
  (cd "$DIR/remotion" && npm i --silent --no-audit --no-fund)
  # Chrome sans fenêtre de Remotion, téléchargé une fois ici plutôt qu'au premier rendu
  (cd "$DIR/remotion" && npx remotion browser ensure >/dev/null)
fi
node -e "console.log(require('$DIR/node_modules/ffmpeg-static'))"
