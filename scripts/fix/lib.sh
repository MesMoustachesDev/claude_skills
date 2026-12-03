#!/usr/bin/env bash
# fix/lib.sh — contexte partagé par fix_gauntlet.sh et les hooks fix-*. Sourcé, pas exécuté. Le fix courant
# d'un hook : hook_run_root fix (hooks/lib.sh).
#
# Un fix = une branche fix/<nom> = un dossier .claude/fixes/<nom>/ :
#   fix.json    état, écrit par fix.py seul (l'orchestrateur, et fix-gate.sh par hook-verdict) (phase, base_sha, freeze_sha, stages…)
#   repro.json  écrit par le reproducer, GELÉ avec les tests : commandes et preuve du bug
#   diagnosis.md, review.json, review.md, shots/, .gauntlet/

# fix_context <nom> — PROJECT_ROOT FIX_NAME FIX_DIR FIX_OUT REPRO STATE
fix_context() {
  PROJECT_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
  PROJECT_ROOT="$(cd "$PROJECT_ROOT" && pwd -P)"
  FIX_NAME="$1"
  [ -n "$FIX_NAME" ] || return 1
  FIX_DIR="${FIX_ROOT:-$PROJECT_ROOT/.claude/fixes}/$FIX_NAME"
  FIX_OUT="$FIX_DIR/.gauntlet"
  REPRO="$FIX_DIR/repro.json"
  STATE="$FIX_DIR/fix.json"
}

state_get() { [ -f "$STATE" ] && jq -r "$1 // empty" "$STATE"; }
repro_get() { [ -f "$REPRO" ] && jq -r "$1 // empty" "$REPRO"; }

# --- Langage du package (scripts/stack.sh, ADR 0011) ----------------------------------------------------
# Les globs de test et les manifestes du langage complètent les génériques ci-dessous. Le package qui décide :
# celui de repro.json (.package), sinon celui qui contient le chemin jugé (le reproducer écrit ses tests et
# branche son runner avant d'écrire repro.json). Langages de ce checkout, comme le gauntlet.
FIX_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Les helpers git (diff_names, untracked) et PROBE_ERE sont ceux du gauntlet. fix_gauntlet.sh et les hooks l'ont
# déjà sourcé ; fix.py, qui ne source que ce fichier, le reçoit ici.
# shellcheck source=../gauntlet/lib.sh
declare -F diff_names >/dev/null || source "$FIX_SCRIPTS/gauntlet/lib.sh"
export CLAUDE_STACKS_DIR="${CLAUDE_STACKS_DIR:-$(cd "$FIX_SCRIPTS/../stacks" 2>/dev/null && pwd)}"
FIX_STACK_PKG="-"; FIX_STACK=""; FIX_STACK_TEST_GLOBS=""; FIX_STACK_MANIFESTS=""; FIX_STACK_EXTS=""
# fix_stack_load <chemin relatif> — FIX_STACK (langage), FIX_STACK_TEST_GLOBS (relatifs à la racine),
# FIX_STACK_MANIFESTS, FIX_STACK_EXTS pour le package qui décide ; rien à refaire si c'est le même package.
fix_stack_load() {
  local pkg rel vals g
  pkg="$(repro_get .package 2>/dev/null)"
  if [ -n "$pkg" ]; then pkg="${pkg%/}"; [ "$pkg" = . ] && pkg=""; pkg="$PROJECT_ROOT${pkg:+/$pkg}"
  else pkg="$(bash "$FIX_SCRIPTS/stack.sh" package "$PROJECT_ROOT/$1" 2>/dev/null)"; fi
  [ "$pkg" = "$FIX_STACK_PKG" ] && return 0
  FIX_STACK_PKG="$pkg"; FIX_STACK=""; FIX_STACK_TEST_GLOBS=""; FIX_STACK_MANIFESTS=""; FIX_STACK_EXTS=""
  [ -n "$pkg" ] || return 0
  FIX_STACK="$(bash "$FIX_SCRIPTS/stack.sh" detect "$pkg" 2>/dev/null)" || { FIX_STACK=""; return 0; }
  vals="$(bash "$FIX_SCRIPTS/stack.sh" vals "$pkg" test_globs manifests extensions 2>/dev/null)"
  rel="${pkg#"$PROJECT_ROOT"}"; rel="${rel#/}"
  set -f
  # Globs du langage relatifs au package : tels quels, et préfixés du package.
  for g in $(printf '%s\n' "$vals" | sed -n 1p | tr ',' ' '); do
    FIX_STACK_TEST_GLOBS="$FIX_STACK_TEST_GLOBS $g${rel:+ $rel/$g}"
  done
  set +f
  FIX_STACK_MANIFESTS="$(printf '%s\n' "$vals" | sed -n 2p | tr ',' ' ' | xargs)"
  FIX_STACK_EXTS="$(printf '%s\n' "$vals" | sed -n 3p | tr ',' ' ' | xargs)"
}

# Chemins de test, relatifs à la racine. `*` traverse les `/` (motifs case).
# Génériques, puis ceux du langage (stack.ini → test_globs) ; repro.json → test_paths complète la liste si le
# projet a une convention à lui. Les tests Swift (XCTest) n'ont pas de pile à eux : une cible de test Xcode
# `<App>Tests/` ou `<App>UITests/` (un test Swift d'un projet KMP, sous la pile android), `*Tests.swift`, et le
# `Tests/` d'un paquet SwiftPM sont des tests sans attendre repro.json → test_paths.
FIX_TEST_GLOBS_DEFAULT='test/* */test/* tests/* */tests/* */__tests__/* integration_test/* */integration_test/* maestro/* */maestro/* *.test.* *.spec.* *_test.* *.feature Tests/* */Tests/* *Tests/*.swift *Tests.swift'

is_test_path() { # is_test_path <chemin relatif>
  local p="$1" g extra=""
  [ -f "${REPRO:-}" ] && extra="$(jq -r '(.test_paths // [])[]' "$REPRO" 2>/dev/null | tr '\n' ' ')"
  fix_stack_load "$p"
  set -f
  for g in $FIX_TEST_GLOBS_DEFAULT $extra $FIX_STACK_TEST_GLOBS; do
    # shellcheck disable=SC2254
    case "$p" in $g) set +f; return 0 ;; esac
  done
  set +f
  return 1
}

# Probe (ADR 0001) : copie temporaire d'un test pour débugger, `zz_probe_*` dans un chemin de test. Ouvert à
# l'implementer, jamais gelé ; le check no_probes de fix_gauntlet.sh rougit s'il en reste un.
is_probe_path() { # is_probe_path <chemin relatif>
  [[ "$1" =~ $PROBE_ERE ]] && is_test_path "$1"
}

# Manifestes que le reproducer peut toucher pour brancher un runner de test absent : package.json et
# pubspec.yaml partout, plus ceux du langage (stack.ini → manifests : build.gradle.kts, libs.versions.toml…).
is_manifest_path() {
  local m
  case "$1" in package.json|*/package.json|pubspec.yaml|*/pubspec.yaml) return 0 ;; esac
  fix_stack_load "$1"
  for m in $FIX_STACK_MANIFESTS; do case "$1" in "$m"|*/"$m") return 0 ;; esac; done
  return 1
}
# manifest_label — les manifestes permis, pour un message
manifest_label() {
  local m out="package.json, pubspec.yaml"
  for m in $FIX_STACK_MANIFESTS; do case "$m" in package.json|pubspec.yaml) ;; *) out="$out, $m" ;; esac; done
  printf '%s' "$out"
}

# changed_since <sha> — fichiers modifiés, ajoutés, supprimés ou non suivis depuis <sha>, relatifs à la racine.
# Les helpers du gauntlet (diff_names, untracked) : un sous-module donne ses fichiers, préfixés de son chemin,
# jamais le chemin opaque du gitlink, que is_test_path ne saurait pas classer.
changed_since() {
  { diff_names "$1" . 2>/dev/null; untracked . 2>/dev/null; } | sed '/^$/d' | sort -u
}

DEBUG_MARKER='[DEBUG_ISSUE]'
