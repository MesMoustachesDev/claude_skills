#!/usr/bin/env bash
# gauntlet.sh — gates déterministes du feature pipeline.
#
# Usage :
#   gauntlet.sh <profil|check> <feature> [options]
#   gauntlet.sh doctor
#   gauntlet.sh list
#   gauntlet.sh report <feature> [étape]   rapport HTML pour le dev (.claude/features/<feature>/report.html) ;
#                                          étapes : cadrage | contracts | spec | tests | tour | evidence
#
# Profils : contracts | red | green | clean | harden | qa   (voir gauntlet/profiles.sh)
#           red_data | red_presentation | green_data | green_presentation : une couche (étapes 3 et 4 en parallèle)
# Checks  : n'importe quel check individuel (gauntlet.sh list)
#
# À lancer depuis n'importe où dans le repo du projet. Lit .claude/pipeline/feature_pipeline.md et, s'il
# existe, .claude/features/<feature>/pipeline.json (mode create|extend, package cible).
#   create : tout le package est dans le périmètre des gates.
#   extend : le périmètre = fichiers et lignes ajoutés depuis base_branch (GAUNTLET_BASE le remplace : la cible
#            d'une MR, pr_gauntlet.sh) ; les gates d'intégrité
#            (compilation, tests, gel, deps, footprint, barrel, README) restent sur le package entier.
# Hors pipeline : GAUNTLET_MODE=extend GAUNTLET_PACKAGE=features/x gauntlet.sh <check> <nom>
# Exit 0 si tout est vert, 1 sinon. Écrit .claude/features/<feature>/.gauntlet/last_<profil>.{log,json}.
set -u
set -o pipefail

GAUNTLET_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/gauntlet" && pwd)"
# shellcheck source=gauntlet/lib.sh
source "$GAUNTLET_ROOT/lib.sh"
source "$GAUNTLET_ROOT/profiles.sh"
for f in "$GAUNTLET_ROOT"/checks_*.sh "$GAUNTLET_ROOT/doctor.sh"; do source "$f"; done

target="${1:-}"
feature="${2:-}"
shift 2 2>/dev/null || true

case "$target" in
  ""|-h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
  list)  profiles_list; exit 0 ;;
  doctor) init_project_context ""; stack_load_checks; run_doctor; exit $? ;;
  report) exec python3 "$(dirname "${BASH_SOURCE[0]}")/report/report.py" feature "$feature" "$@" ;;
esac

[ -n "$feature" ] || die "usage: gauntlet.sh <profil|check> <feature>"
# Profil d'une moitié (red_data, green_presentation…) : la couche vient du suffixe.
case "$target" in *_data|*_presentation) export GAUNTLET_LAYER="${target##*_}" ;; esac
init_project_context "$feature" "$target"
# Les checks du langage du package (stacks/<langage>/checks.sh), après les communs.
stack_load_checks
# Un hook de fin d'agent joue peut-être déjà ce gate : on attend qu'il ait fini plutôt que de lancer
# un second gauntlet dans le même worktree.
bash "$(dirname "${BASH_SOURCE[0]}")/hook_wait.sh" "$FEATURE_DIR/.gauntlet" || exit 1

# 1c/1e, avant le point d'étape « contrats » : les tests sont à Théo. Une erreur de compilation qui n'est que dans
# des fichiers de test (un fake qui n'implémente plus l'interface élargie) ne retient pas Arthur : analyze la
# liste dans .gauntlet/tests_to_realign.txt, l'orchestrateur lance Théo (ADR 0015, amendement du 2026-11-16).
if [ "$target" = contracts ]; then
  rm -f "$GAUNTLET_OUT/tests_to_realign.txt"
  [ -f "$FEATURE_DIR/pipeline.json" ] && ! jq -e '.human_gates.contracts' "$FEATURE_DIR/pipeline.json" >/dev/null 2>&1 \
    && export TESTS_TO_REALIGN=1
fi

checks="$(profile_checks "$target")"
if [ -z "$checks" ]; then
  # Un check d'un autre langage reste connu : run_checks le dit non applicable à celui du package.
  if declare -F "check_${target%%:*}" >/dev/null || stack_check_known "${target%%:*}"; then checks="$target"
  else die "profil ou check inconnu : $target"; fi
fi

run_checks "$target" $checks
