#!/usr/bin/env bash
# stack.sh — le langage d'un package, et ce que ce langage veut dire pour les scripts du pipeline.
#
#   stack.sh detect [chemin]       nom du langage du package qui contient <chemin> (défaut : le dossier courant)
#   stack.sh dir [chemin]          ~/.claude/stacks/<langage>
#   stack.sh get <clé> [chemin]    valeur de la clé : config du projet (bloc ini de .claude/pipeline/feature_pipeline.md)
#                                  si elle la donne, sinon stacks/<langage>/stack.ini ; vide si aucun ne la donne
#   stack.sh vals <chemin> <clé>…  une valeur par ligne, dans l'ordre des clés (un seul processus, pour les hooks) ;
#                                  la clé `@variant` rend la variante du package
#   stack.sh package <chemin>      le dossier du package qui contient <chemin> : le plus proche, en remontant
#                                  jusqu'à la racine du repo, qui porte un marqueur d'un langage connu ; exit 1 sinon
#   stack.sh markers               marqueurs de tous les langages, un par ligne
#   stack.sh list                  langages connus, leur priorité et leurs marqueurs
#   stack.sh variant [chemin]      la variante du package qui contient <chemin> (kmp pour un module Kotlin
#                                  Multiplatform), vide s'il n'en a pas
#   stack.sh cfg-lang [chemin]     le langage que visent les clés génériques de la config du projet
#   stack.sh lang-keys             les clés de chemin (voir plus bas), une par ligne
#
# Variantes : un langage peut déclarer des sortes de packages (stack.ini → variants = kmp, kmp.when = chemins dont
# la présence dans le package la désigne). Pour un package de la variante V, `V.<clé>` de stack.ini passe avant
# `<clé>` : un module KMP a ses sources sous src/commonMain…, pas sous src/main.
#
# Config du projet et langages (repo mixte, ADR 0024) : `<clé>@<variante>` puis `<clé>@<langage>` passent avant
# `<clé>`. Les clés de chemin (LANG_KEYS : dossiers, globs, paquets, motifs de code) sans suffixe ne valent que pour
# le langage que vise la config (`stack` s'il force, sinon celui de app_dir, défaut la racine), hors variante : un
# repo Flutter qui a des modules KMP garde ses globs lib/src/… pour Flutter, et ses modules KMP prennent
# `stub.include@kmp` ou, à défaut, les valeurs de stack.ini. Les autres clés (commandes, seuils) valent partout.
#
# Détection : on remonte de <chemin> vers la racine du repo ; le premier dossier qui contient un marqueur d'un
# langage (stack.ini → markers) décide. Deux langages marqués dans le même dossier : le plus petit `priority`
# gagne. Ainsi android/app/… d'une app Flutter est du Kotlin (build.gradle le plus proche), lib/ est du Flutter.
# `stack = <langage>` dans la config du projet force le langage de tout le repo. Rien trouvé : exit 1.
#
# La prose propre à un langage (règles, conseils aux agents) n'est pas ici : elle vit dans
# ~/.claude/rules/stacks/<langage>*.md, chargée par Claude Code seulement quand un fichier de ce langage est lu
# (frontmatter `paths:`). Voir ~/.claude/stacks/README.md et l'ADR 0011.
#
# STACK_CFG=<fichier> : la config du projet à lire à la place de <racine>/.claude/pipeline/feature_pipeline.md
# (à défaut, l'ancien emplacement <racine>/.claude/rules/feature_pipeline.md)
# (GAUNTLET_CFG du gauntlet, template de pr_gauntlet.sh). Une valeur qui commence par `~/` est rendue absolue.
set -u
# Les langages de ce checkout (un worktree de ~/.claude se teste avec les siens), sauf CLAUDE_STACKS_DIR.
STACKS="${CLAUDE_STACKS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../stacks" 2>/dev/null && pwd)}"

# ini_get <fichier> <clé> — `clé = valeur` d'un fichier ini simple (commentaires #, pas de sections)
ini_get() {
  [ -f "$1" ] || return 0
  awk -v k="$2" '
    /^[[:space:]]*#/ { next }
    { line = $0; i = index(line, "=") }
    i > 0 {
      key = substr(line, 1, i - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
      if (key == k) { v = substr(line, i + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); print v; exit }
    }' "$1"
}

# project_cfg <racine> <clé> — même lecture que cfg() du gauntlet : blocs ```ini de feature_pipeline.md
project_cfg() {
  local f="${STACK_CFG:-$1/.claude/pipeline/feature_pipeline.md}"
  [ -n "${STACK_CFG:-}" ] || [ -f "$f" ] || f="$1/.claude/rules/feature_pipeline.md"   # ancien emplacement, projet pas encore migré (ADR 0008)
  [ -f "$f" ] || return 0
  awk '/^```ini/{f=1;next} /^```/{f=0} f' "$f" \
    | grep -E "^[[:space:]]*${2//./\\.}[[:space:]]*=" | head -1 | sed 's/^[^=]*=[[:space:]]*//; s/[[:space:]]*$//'
}

# known — « priorité<TAB>nom » de chaque langage, triés
known() {
  local d p
  for d in "$STACKS"/*/; do
    [ -f "$d/stack.ini" ] || continue
    p="$(ini_get "$d/stack.ini" priority)"
    printf '%s\t%s\n' "${p:-50}" "$(basename "$d")"
  done | sort -n
}

root_of() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || echo /; }

# start_dir <chemin> — le dossier d'où partir (un fichier : son dossier ; absent : le parent existant)
start_dir() {
  local p="${1:-$PWD}"
  while [ ! -e "$p" ] && [ "$p" != / ]; do p="$(dirname "$p")"; done
  [ -d "$p" ] || p="$(dirname "$p")"
  (cd "$p" && pwd -P)
}

detect() {
  local dir root forced name m
  dir="$(start_dir "${1:-}")"
  root="$(root_of "$dir")"
  forced="$(project_cfg "$root" stack)"
  if [ -n "$forced" ]; then
    [ -f "$STACKS/$forced/stack.ini" ] || { echo "stack.sh : langage inconnu dans la config : $forced" >&2; return 2; }
    echo "$forced"; return 0
  fi
  while :; do
    while IFS=$'\t' read -r _ name; do
      for m in $(ini_get "$STACKS/$name/stack.ini" markers | tr ',' ' '); do
        [ -e "$dir/$m" ] && { echo "$name"; return 0; }
      done
    done < <(known)
    [ "$dir" = "$root" ] || [ "$dir" = / ] && break
    dir="$(dirname "$dir")"
  done
  return 1
}

# Clés de chemin : leur valeur ne vaut que pour un langage (et une variante). Seule liste : le gauntlet la lit par
# `stack.sh lang-keys` (cfg de scripts/gauntlet/lib.sh).
LANG_KEYS="src_dirs test_dirs test_globs layer.data presentation_dirs contract_globs probe_dir generated.exclude
stub.include mutation.include mutation.exclude deps.exempt deps.domain_forbidden_packages ds.imports ds.forbidden ds.exempt"
LANG_KEYS_LINE=" ${LANG_KEYS//$'\n'/ } "
is_lang_key() { case "$LANG_KEYS_LINE" in *" $1 "*) return 0 ;; esac; return 1; }

# variant <langage> <chemin> — la variante (stack.ini → variants, <v>.when) du package qui contient <chemin> : le
# premier dossier, en remontant, qui porte un marqueur de ce langage
variant() {
  local ini="$STACKS/$1/stack.ini" pkg vs v w m root
  [ -f "$ini" ] || return 0
  vs="$(ini_get "$ini" variants)"; [ -n "$vs" ] || return 0
  pkg="$(start_dir "$2")"; root="$(root_of "$pkg")"
  while :; do
    for m in $(ini_get "$ini" markers | tr ',' ' '); do [ -e "$pkg/$m" ] && break 2; done
    [ "$pkg" = "$root" ] || [ "$pkg" = / ] && return 0
    pkg="$(dirname "$pkg")"
  done
  for v in $(printf '%s' "$vs" | tr ',' ' '); do
    for w in $(ini_get "$ini" "$v.when" | tr ',' ' '); do
      [ -e "$pkg/$w" ] && { printf '%s' "$v"; return 0; }
    done
  done
}

# cfg_lang <racine> — le langage que visent les clés génériques de la config : `stack` s'il force, sinon celui de
# app_dir (défaut : la racine) ; vide si rien n'y est reconnu (les clés génériques valent alors partout).
CFG_LANG_MEMO=""; CFG_LANG_DONE=""
cfg_lang() {
  [ "$CFG_LANG_DONE" = "$1" ] && { printf '%s' "$CFG_LANG_MEMO"; return; }
  local app; app="$(project_cfg "$1" app_dir)"
  CFG_LANG_MEMO="$(detect "$1/${app:-.}" 2>/dev/null)"; CFG_LANG_DONE="$1"
  printf '%s' "$CFG_LANG_MEMO"
}

# value <langage> <racine> <clé> [variante] — config du projet, sinon stack.ini ; `{clé}` remplacé par la valeur
# de cette clé (`test_cmd = {flutter} test` avec `flutter = fvm flutter` dans la config → `fvm flutter test`).
# Ordre : `<clé>@<variante>`, `<clé>@<langage>`, `<clé>` (clé de chemin : seulement pour le langage de la config,
# hors variante), puis stack.ini `<variante>.<clé>`, `<clé>`.
value() {
  local v ref depth=0 var="${4:-}" cl
  [ -n "$var" ] && v="$(project_cfg "$2" "$3@$var")"
  [ -n "${v:-}" ] || v="$(project_cfg "$2" "$3@$1")"
  if [ -z "$v" ]; then
    if is_lang_key "$3"; then
      [ -z "$var" ] && v="$(project_cfg "$2" "$3")"
      if [ -n "$v" ]; then cl="$(cfg_lang "$2")"; [ -z "$cl" ] || [ "$cl" = "$1" ] || v=""; fi
    else
      v="$(project_cfg "$2" "$3")"
    fi
  fi
  [ -n "$v" ] || [ -z "$var" ] || v="$(ini_get "$STACKS/$1/stack.ini" "$var.$3")"
  [ -n "$v" ] || v="$(ini_get "$STACKS/$1/stack.ini" "$3")"
  while [[ "$v" =~ \{([a-z_.]+)\} ]] && [ $depth -lt 5 ]; do
    ref="${BASH_REMATCH[1]}"
    v="${v//\{$ref\}/$(value "$1" "$2" "$ref" "$var")}"
    depth=$((depth + 1))
  done
  case "$v" in "~/"*) v="$HOME/${v#\~/}" ;; esac
  printf '%s' "$v"
}

# package <chemin> — le dossier le plus proche, de <chemin> à la racine du repo, qui porte un marqueur
package() {
  local dir root m
  dir="$(start_dir "${1:-}")"; root="$(root_of "$dir")"
  while :; do
    for m in $(all_markers); do [ -e "$dir/$m" ] && { echo "$dir"; return 0; }; done
    [ "$dir" = "$root" ] || [ "$dir" = / ] && return 1
    dir="$(dirname "$dir")"
  done
}
all_markers() {
  local name
  while IFS=$'\t' read -r _ name; do ini_get "$STACKS/$name/stack.ini" markers | tr ',' '\n'; done < <(known) \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | awk '!seen[$0]++'
}

case "${1:-}" in
  detect) detect "${2:-}" ;;
  dir) s="$(detect "${2:-}")" || exit $?; echo "$STACKS/$s" ;;
  get)
    [ -n "${2:-}" ] || { echo "usage : stack.sh get <clé> [chemin]" >&2; exit 2; }
    s="$(detect "${3:-}")" || exit $?
    printf '%s\n' "$(value "$s" "$(root_of "$(start_dir "${3:-}")")" "$2" "$(variant "$s" "${3:-}")")" ;;
  vals)
    s="$(detect "${2:-}")" || exit $?
    r="$(root_of "$(start_dir "${2:-}")")"; var="$(variant "$s" "${2:-}")"
    shift 2
    # Le langage de la config, une fois, dans ce shell (value tourne dans un sous-shell, qui perdrait le mémo).
    for k in "$@"; do is_lang_key "$k" && { cfg_lang "$r" >/dev/null; break; }; done
    # `@variant` : la variante elle-même (stack_init du gauntlet la lit dans le même appel).
    for k in "$@"; do if [ "$k" = @variant ]; then printf '%s\n' "$var"; else printf '%s\n' "$(value "$s" "$r" "$k" "$var")"; fi; done ;;
  variant) s="$(detect "${2:-}")" || exit $?; v="$(variant "$s" "${2:-}")"; [ -n "$v" ] && printf '%s\n' "$v"; exit 0 ;;
  cfg-lang) printf '%s\n' "$(cfg_lang "$(root_of "$(start_dir "${2:-}")")")" ;;
  lang-keys) printf '%s\n' $LANG_KEYS ;;
  package) package "${2:-}" ;;
  markers) all_markers ;;
  list)
    while IFS=$'\t' read -r p name; do
      printf '%-10s priorité %-3s marqueurs : %s\n' "$name" "$p" "$(ini_get "$STACKS/$name/stack.ini" markers)"
    done < <(known) ;;
  *) sed -n '2,38p' "${BASH_SOURCE[0]}"; [ "${1:-}" = -h ] || [ "${1:-}" = --help ] ;;
esac
