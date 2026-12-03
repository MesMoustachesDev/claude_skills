#!/usr/bin/env bash
# setup-mac.sh — sur un nouveau Mac, après le clone de ~/.claude : installe les outils compagnons.
#
#   bash ~/.claude/scripts/setup-mac.sh
#
# worktree-board : le tableau des worktrees, sessions et pipelines de chaque projet, servi en local par un
# service de fond. Cloné depuis le repo privé du compte GitHub connecté à `gh` (gh repo clone <nom> le
# résout vers ce compte), dans ~/work/worktree-board, puis installé et lancé.
# Relancé sur une machine déjà installée, il met à jour (pull en avance rapide) et relance le service.
set -euo pipefail
msg() { printf 'setup-mac: %s\n' "$*"; }
die() { printf 'setup-mac: %s\n' "$*" >&2; exit 1; }

for tool in git gh node npm; do command -v "$tool" >/dev/null || die "$tool introuvable : installe-le d'abord (brew install $tool)"; done
gh auth status >/dev/null 2>&1 || die "gh n'est pas connecté : gh auth login"

WORK="${WORK_DIR:-$HOME/work}"
BOARD="$WORK/worktree-board"
mkdir -p "$WORK"
if [ -d "$BOARD/.git" ]; then
  msg "worktree-board déjà là : mise à jour"
  git -C "$BOARD" pull --ff-only
else
  msg "clone de worktree-board dans $BOARD"
  gh repo clone worktree-board "$BOARD"
fi

cd "$BOARD"
npm ci --silent
npm run build --silent >/dev/null
sh scripts/service.sh install
msg "fait : http://127.0.0.1:${WORKTREE_BOARD_PORT:-4317}"
