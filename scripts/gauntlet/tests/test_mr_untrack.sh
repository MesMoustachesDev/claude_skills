#!/usr/bin/env bash
# Repro — mr.py untrack ramenait tout .claude/ à son état de la base : une clé de config ajoutée par un commit
# du run dans .claude/pipeline/feature_pipeline.md disparaissait de la branche à la fusion, et il fallait la
# remettre à la main.
#   untrack retire les fichiers du run (.claude/features/<nom>/) et une règle .claude/rules/ changée,
#   garde la config du projet (.claude/pipeline/**) et la liste (« gardés : … ») ;
#   check accepte cette config dans le diff, refuse toujours un fichier du run.
source "$(dirname "$0")/fixture.sh"

MR="$TESTS_DIR/../../mr.py"
R="$TMP_ROOT/repo"; mk_repo "$R"
mkdir -p "$R/.claude/pipeline" "$R/.claude/rules" "$R/src"
printf '```ini\nbase_branch = develop\n```\n' > "$R/.claude/pipeline/feature_pipeline.md"
echo "- règle de base" > "$R/.claude/rules/pr_rules.md"
echo "code" > "$R/src/a.txt"
commit "$R" base >/dev/null
git -C "$R" checkout -q -b feature/x

mkdir -p "$R/.claude/features/x"
echo '{}' > "$R/.claude/features/x/pipeline.json"
echo "spec" > "$R/.claude/features/x/spec.md"
commit "$R" "run files" >/dev/null
printf '```ini\nbase_branch = develop\nreadme.sections@lang = a, b\n```\n' > "$R/.claude/pipeline/feature_pipeline.md"
commit "$R" "config: new key" >/dev/null
echo "- règle du run" >> "$R/.claude/rules/pr_rules.md"
echo "code changé" > "$R/src/a.txt"
commit "$R" "code and rule" >/dev/null

echo "untrack"
OUT="$(cd "$R" && python3 "$MR" untrack feature x develop 2>&1)"; RC=$?
expect_rc 0 "untrack"
expect_out "gardés : .claude/pipeline/feature_pipeline.md" "la config gardée est listée"
OUT="$(git -C "$R" diff --name-only develop...HEAD)"
expect_out ".claude/pipeline/feature_pipeline.md" "la config changée reste sur la branche"
expect_out "src/a.txt" "le code reste sur la branche"
expect_no_out ".claude/features/x" "les fichiers du run quittent la branche"
expect_no_out ".claude/rules/pr_rules.md" "la règle changée revient à la base"
OUT="$(git -C "$R" show HEAD:.claude/pipeline/feature_pipeline.md)"
expect_out "readme.sections@lang" "la clé ajoutée est dans le contenu commité"
[ -f "$R/.claude/features/x/spec.md" ] && _pass "les fichiers du run restent sur disque" || _fail "spec.md effacé du disque"

echo "check"
printf '## Summary\n- a\n## Changes\n- b\n## Test plan\n- c\n' > "$TMP_ROOT/mr.md"
OUT="$(cd "$R" && python3 "$MR" check "$TMP_ROOT/mr.md" develop 2>&1)"; RC=$?
expect_rc 0 "check accepte la config du projet dans le diff"
git -C "$R" checkout -q HEAD~1 -- .claude/features/x/spec.md && git -C "$R" commit -q -m "run file back"
OUT="$(cd "$R" && python3 "$MR" check "$TMP_ROOT/mr.md" develop 2>&1)"; RC=$?
expect_rc 1 "check refuse un fichier du run"
expect_out "branche : .claude/features/x/spec.md" "le refus nomme le fichier du run"
finish
