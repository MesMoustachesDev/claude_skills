#!/usr/bin/env bash
# render.sh — rend une pub Remotion (projet créé par new.sh), 1080×1920, 30 i/s, H.264.
#
#   render.sh <projet> <sortie.mp4> [--props '<json>']           la vidéo entière (8 images rendues en parallèle)
#   render.sh <projet> <préfixe> --frames 2,6.5,11 [--props …]  des captures JPEG aux temps donnés (s), pour vérifier
#   render.sh <projet> studio                                   la timeline dans le navigateur, pour relire le montage
#
# --props : une variante (ex. '{"bg":{"src":"stock/plan.mp4","from":4.7,"to":17.2,"start":3.5,"rate":0.5,"clipDur":9}}').
# Composition : Pub, sauf si COMP=<id> est donné.
set -euo pipefail
proj="${1:?usage : render.sh <projet> <sortie.mp4|préfixe|studio> [--frames t1,t2] [--props json]}"; out="${2:?}"; shift 2
comp="${COMP:-Pub}"; frames=""; props=()
while [ $# -gt 0 ]; do case "$1" in
  --frames) frames="$2"; shift 2 ;;
  --props) props=(--props="$2"); shift 2 ;;
  *) echo "option inconnue : $1"; exit 2 ;;
esac; done
abs() { case "$1" in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
out=$( [ "$out" = studio ] && echo studio || abs "$out" )
cd "$proj"
if [ "$out" = studio ]; then exec npx remotion studio; fi
if [ -n "$frames" ]; then
  for s in ${frames//,/ }; do
    fr=$(python3 -c "print(round($s*30))")
    npx remotion still "$comp" "$out-${s/./_}.jpg" --frame="$fr" --image-format=jpeg --jpeg-quality=85 ${props[@]+"${props[@]}"} --log=error
    echo "$out-${s/./_}.jpg"
  done
else
  npx remotion render "$comp" "$out" --crf=18 ${props[@]+"${props[@]}"} --log=error
  echo "ok : $out"
fi
