#!/usr/bin/env bash
# assemble.sh <sortie.mp4> <fichier:début:fin[:premium]> ...  — colle des morceaux, image exacte, 30 i/s
set -euo pipefail
F=~/.cache/video-pub/node_modules/ffmpeg-static/ffmpeg; FONT=/System/Library/Fonts/Helvetica.ttc
out="$1"; shift; ins=(); fc=""; cat=""; i=0
for seg in "$@"; do IFS=: read -r f a b opt <<<"$seg"; ins+=(-i "$f")
  extra=""; [ "${opt:-}" = premium ] && extra=",drawtext=fontfile=$FONT:text='Fonction Premium · 14 jours offerts':fontsize=44:fontcolor=0x2D3436:box=1:boxcolor=0xD4A574:boxborderw=22:x=(w-text_w)/2:y=400"
  fc+="[$i:v]trim=start=$a:end=$b,setpts=PTS-STARTPTS,fps=30,scale=1080:1920,setsar=1$extra[v$i];"; cat+="[v$i]"; i=$((i+1)); done
"$F" -y -v error "${ins[@]}" -filter_complex "${fc}${cat}concat=n=$i:v=1:a=0[o]" -map "[o]" -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart "$out"
echo "$out $("$F" -i "$out" 2>&1 | grep -oE 'Duration: [0-9:.]+')"
