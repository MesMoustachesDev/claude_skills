#!/usr/bin/env bash
# review_lib.sh — contrôles de review.json communs à /feature (checks_review.sh) et /fix (fix_gauntlet.sh).
# Sourcé, jamais lancé. Utilise ko (gauntlet/lib.sh).
#
# Ce qui reste propre à chaque gauntlet : les clés en plus du schéma commun (/fix : root_cause_addressed,
# plan_respected ; /feature : tour), les owners de to_verify, et ce qui bloque ou non le verdict (/feature : les
# to_verify du hardener partent à l'étape 7 sans bloquer).

# _review_schema_ok <fichier> [jq en plus] [libellé en plus] — review.json existe ; critical, suggestions et
# missing_tests sont des listes.
_review_schema_ok() {
  local f="$1" extra="${2:-true}" label="${3:-}"
  [ -f "$f" ] || { ko "review.json absent — le reviewer doit produire ${f#"${PROJECT_ROOT:-}"/}"; return 1; }
  jq -e "(.critical|type==\"array\") and (.suggestions|type==\"array\") and (.missing_tests|type==\"array\") and ($extra)" "$f" >/dev/null 2>&1 \
    || { ko "review.json invalide : critical[], suggestions[], missing_tests[]${label:+, $label}"; return 1; }
}

# _suggestions_ok <fichier> — chaque suggestion a les champs de pipeline/suggestions.md.
_suggestions_ok() {
  local incomplete
  incomplete="$(jq -r '[.suggestions | to_entries[] | select(([.value | .id,.summary,.problem,.why,.cause,.consequences,.fix,.pros,.cons] | map(type=="string" and length>0) | all | not) or ((.value.effort|IN("S","M","L"))|not)) | (.value.id // "#\(.key+1)")] | join(", ")' "$1")"
  [ -z "$incomplete" ] || { ko "suggestions incomplètes ($incomplete) : id, summary, problem, why, cause, consequences, fix, pros, cons, effort (S|M|L) — voir ~/.claude/pipeline/suggestions.md"; return 1; }
}

# _to_verify_ok <fichier> <owners jq, ex. '"implementer","hardener"'> — `to_verify` (optionnel) : critiques que le
# relecteur n'a pas prouvées en lisant le code ou en rejouant un test existant (ADR 0002). Chacune dit ce qu'il
# faudrait lancer (`how`) et à qui elle va (`owner`) ; `outcome` est écrit par l'orchestrateur, jamais par le relecteur.
_to_verify_ok() {
  local bad
  jq -e '(.to_verify // []) | type=="array"' "$1" >/dev/null 2>&1 || { ko "${1##*/} : to_verify doit être une liste"; return 1; }
  bad="$(jq -r --argjson owners "[$2]" '[(.to_verify // []) | to_entries[] | select(
      ([.value | .id, .claim, .how] | map(type=="string" and length>0) | all | not)
      or ((.value.owner // "") as $o | $owners | index($o) | not)
      or (.value.outcome != null and (.value.outcome | IN("proved","dismissed") | not))
    ) | (.value.id // "#\(.key+1)")] | join(", ")' "$1" 2>/dev/null)"
  [ -z "$bad" ] || { ko "${1##*/} : to_verify incomplet ($bad) : id, claim, how (la commande ou le test qui la prouverait), owner ∈ $2 ; outcome, s'il est là, ∈ proved|dismissed"; return 1; }
}

# _to_verify_pending <fichier> [owner] — combien d'entrées de to_verify sans outcome (de cet owner, ou toutes)
_to_verify_pending() {
  jq --arg o "${2:-}" '[(.to_verify // [])[] | select(($o == "" or .owner == $o) and .outcome == null)] | length' "$1"
}

# _to_verify_open <fichier> [owner] — les entrées de to_verify sans outcome (de cet owner, ou toutes), une ligne chacune
_to_verify_open() {
  jq -r --arg o "${2:-}" '(.to_verify // [])[] | select(($o == "" or .owner == $o) and .outcome == null) | "   ? \(.id) \(.file // "-"):\(.line // "?") \(.claim) — à lancer : \(.how)"' "$1"
}

# _critical_open <fichier> — rouge s'il reste une critique non acceptée, listée ; le verdict repart à l'implementer.
_critical_open() {
  local n
  n="$(jq '[.critical[] | select(.accepted != true)] | length' "$1")"
  [ "$n" = 0 ] && return 0
  jq -r '.critical[] | select(.accepted != true) | "   ✗ \(.file):\(.line // "?") [\(.rule // "-")] \(.summary)"' "$1"
  ko "$n finding(s) critique(s) → retour à l'implementer"
  return 1
}
