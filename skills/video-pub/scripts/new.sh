#!/usr/bin/env bash
# new.sh <dossier> — une nouvelle pub : copie le projet Remotion du template dans <dossier>
# (src/, public/, package.json) et branche les node_modules partagés de ~/.cache/video-pub/remotion.
# Ensuite : les médias dans <dossier>/public/ (icon.png, contenu.jpg, clips/), la composition dans src/Pub.tsx.
set -euo pipefail
out="${1:?usage : new.sh <dossier>}"; SKILL="$(cd "$(dirname "$0")/.." && pwd)"; NM="$HOME/.cache/video-pub/remotion/node_modules"
[ -d "$NM/remotion" ] || { echo "lance d'abord scripts/setup.sh"; exit 1; }
[ -e "$out/src" ] && { echo "refusé : $out/src existe déjà"; exit 1; }
mkdir -p "$out/public/clips"
cp -R "$SKILL/template/src" "$SKILL/template/package.json" "$out/"
ln -sfn "$NM" "$out/node_modules"
echo "$out : src/Pub.tsx à adapter, médias dans public/. Aperçu : scripts/render.sh $out studio"
