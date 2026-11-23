#!/usr/bin/env bash
# Repro — test_plan_match comptait comme « écrits, pas prévus » tous les tests d'un sous-module couvert par
# writes.extra : `git show <base>:<chemin>` ne voit pas dans un sous-module, donc chaque test y semblait nouveau.
# Un test du sous-module ne compte comme écrit que s'il est nouveau par rapport au commit du sous-module à la base.
source "$(dirname "$0")/fixture.sh"
G="git -c user.email=t@t -c user.name=t -c protocol.file.allow=always"
S="$TMP_ROOT/ds"; R="$TMP_ROOT/app"
mkdir -p "$S/lib/test" && cd "$S" && git init -q && mkdir -p test \
  && printf "void main() {\n  test('bouton existant', () {});\n}\n" > test/button_test.dart \
  && $G add -A && $G commit -qm ds
mkdir -p "$R" && cd "$R" && git init -q && echo app > README && $G add -A && $G commit -qm init \
  && $G submodule add -q "$S" design_system && $G commit -qm "sous-module"
BASE="$(git -C "$R" rev-parse HEAD)"
written() { (cd "$R" && python3 -c "import sys; sys.path.insert(0, '$TESTS_DIR/..'); import test_plan; from pathlib import Path; print(sorted(n for _, n in test_plan.written(Path('.'), 'design_system', '$BASE')))"); }

echo "sous-module inchangé"
OUT="$(written)"
[ "$OUT" = "[]" ] && _pass "aucun test du sous-module compté comme écrit" || _fail "écrits : $OUT"

echo "un test ajouté dans le sous-module"
printf "void main() {\n  test('bouton existant', () {});\n  test('bouton neuf', () {});\n}\n" > "$R/design_system/test/button_test.dart"
OUT="$(written)"
case "$OUT" in *"bouton neuf"*) _pass "le test neuf compte" ;; *) _fail "test neuf absent : $OUT" ;; esac
case "$OUT" in *"bouton existant"*) _fail "le test existant compte aussi : $OUT" ;; *) _pass "le test existant ne compte pas" ;; esac
finish
