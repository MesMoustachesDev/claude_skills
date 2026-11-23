#!/usr/bin/env bash
# Repro — les cas red du banc de rejeu dataient d'avant l'étape 3a : pas de tests_plan.json, et Théo, qui écrit
# « exactement les tests de tests_plan.json », s'arrêtait sans rien écrire (campagne du 2026-11-23, arrêtée par
# « Deux passes de suite sans rien produire »). replay.py prend la liste de ~/.claude-local/bench/plans/<cas>/ :
#   un cas red sans liste refuse la campagne avant toute passe (même --dry) ;
#   --plans : liste absente, ou qui n'est pas la vraie suite gelée (tests ajoutés depuis red.start) → rouge ;
#   les vrais cas de ~/.claude-local passent --plans (sauté si le banc local ou son dépôt manque).
source "$(dirname "$0")/fixture.sh"

REPLAY="$TESTS_DIR/../../../pipeline/bench/replay/replay.py"
run_r() { OUT="$(python3 "$REPLAY" "$@" 2>&1)"; RC=$?; }

R="$TMP_ROOT/repo"; mk_repo "$R"
P=app/features/feat
mkdir -p "$R/$P/test/src"
printf 'name: feat\n' > "$R/$P/pubspec.yaml"
cat > "$R/$P/test/src/old_test.dart" <<'DART'
void main() {
  test('an old behaviour', () {});
}
DART
START=$(commit "$R" "start")
cat > "$R/$P/test/src/get_x_test.dart" <<'DART'
void main() {
  test(
      'GetX returns the list '
      'of x', () {});
  test('GetX propagates the error', () {});
}
DART
FROZEN=$(commit "$R" "gel des tests")
mkdir -p "$R/.claude/features/x"
cat > "$R/.claude/features/x/spec.md" <<'MD'
# Spec — x
## 5. Contrats
| Contrat | Fichier |
|---|---|
| `GetX.call` | lib/src/domain/get_x.dart |
MD
printf '{"mode":"extend","package":"%s","stages":{}}\n' "$P" > "$R/.claude/features/x/pipeline.json"
DOCS=$(commit "$R" "docs")

L="$TMP_ROOT/local"; mkdir -p "$L"
cat > "$L/cases.json" <<JSON
{"repo": "$R", "features": {"x": {"docs": "$DOCS", "package": "$P",
  "red": {"start": "$START", "impl": "$FROZEN"}, "green": {"start": "$FROZEN", "frozen": "$FROZEN"}}}}
JSON
export REPLAY_LOCAL="$L"
T="$P/test/src/get_x_test.dart"

echo "cas red sans liste"
run_r --plans
expect_rc 1 "--plans rougit"
expect_out "✗ x : pas de tests_plan.json" "nomme le cas"
run_r --stage red --dry
expect_rc 2 "la campagne red est refusée avant toute passe"
expect_out "cas red sans tests_plan.json : x" "le dit"
expect_no_out "passe 1/1" "aucune passe lancée"

echo "liste = la vraie suite gelée"
mkdir -p "$L/plans/x"
cat > "$L/plans/x/tests_plan.json" <<JSON
{"tests": [
  {"file": "$T", "name": "GetX returns the list of x", "layer": "use_case", "proves": ["K1"]},
  {"file": "$T", "name": "GetX propagates the error", "layer": "use_case", "proves": ["K1"]}
], "not_tested": []}
JSON
run_r --plans
expect_rc 0 "vert (le nom coupé en deux littéraux compte en entier, le test d'avant start ne compte pas)"
expect_out "✓ x : 2 tests (plans/)" "le dit"

echo "liste qui n'est pas la vraie suite"
cat > "$L/plans/x/tests_plan.json" <<JSON
{"tests": [
  {"file": "$T", "name": "GetX returns the list of x", "layer": "use_case", "proves": ["K1"]}
], "not_tested": []}
JSON
run_r --plans
expect_rc 1 "rouge"
expect_out "dans la vraie suite, pas prévu : $T — getx propagates the error" "nomme le test manquant"
printf '{"tests": [{"file": "%s", "name": "x", "layer": "use_case", "proves": ["K9"]}]}\n' "$T" > "$L/plans/x/tests_plan.json"
run_r --plans
expect_rc 1 "liste qui ne se décode pas contre la spec : rouge"
expect_out "liste refusée" "le dit"

echo "vrais cas du banc local"
unset REPLAY_LOCAL
REAL="$HOME/.claude-local/bench/cases.json"
REAL_REPO="$(python3 -c 'import json,os,sys; print(os.path.expanduser(json.load(open(sys.argv[1]))["repo"]))' "$REAL" 2>/dev/null)"
if [ -f "$REAL" ] && [ -d "$REAL_REPO/.git" ]; then
  run_r --plans
  expect_rc 0 "chaque cas red a sa liste, et elle est la vraie suite gelée"
else
  echo "  SKIP  pas de banc local ($REAL) ou dépôt absent"
fi

finish
