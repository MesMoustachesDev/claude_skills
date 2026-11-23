#!/usr/bin/env bash
# Repro — mode create, étapes 1 et 1b, avant qu'Arthur crée le package (1c).
# Cas réel : `gauntlet.sh spec_lint <nom>` et `spec_review_verdict <nom>` s'arrêtaient sur « [ABORT] package
# introuvable », et le hook d'écriture refusait à Camille son spec_review.json (« le package n'existe pas
# encore ») : le run n'a avancé qu'après un `mkdir` du package à la main.
#   gauntlet : les profils qui ne jugent que la spec tournent sans le package ; les autres (contracts…)
#     s'arrêtent comme avant.
#   hook d'écriture : Camille écrit spec_review.* ; sa zone reste la même, les agents d'après restent refusés.
#   hook de gate : le gate de Camille se joue (plus de « contexte projet illisible »).
source "$(dirname "$0")/fixture.sh"
need_fvm

HOOKS="$TESTS_DIR/../../../hooks"
export PIPELINE_GAUNTLET_ROOT="$TESTS_DIR/.."
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R"
mk_pkg "$R/app/features/core" core   # un package voisin : le workspace existe, celui de la feature non
commit "$R" "develop" >/dev/null
git -C "$R" checkout -q -b feature/x
P=app/features/x
pipeline "$R" x "{\"mode\":\"create\",\"package\":\"$P\"}"
R="$(cd "$R" && pwd -P)"
F="$R/.claude/features/x"

echo "gauntlet — package absent, mode create"
run_g "$R" spec_lint x
expect_rc 0 "spec_lint sans spec.md : vert"
expect_no_out "package introuvable" "spec_lint ne s'arrête pas sur le package absent"
printf '# Spec — x\n\n## 4. Scénarios\n\nC1 : rien.\n\n## 7. Erreurs\n\n| Erreur | Scénario |\n|---|---|\n| réseau | C1 |\n' > "$F/spec.md"
run_g "$R" spec_lint x
expect_rc 0 "spec_lint avec spec.md (phase scénarios) : vert"
echo '{"blocking":[],"notes":[]}' > "$F/spec_review.json"
run_g "$R" spec_review_verdict x
expect_rc 0 "spec_review_verdict : vert"
expect_no_out "package introuvable" "spec_review_verdict ne s'arrête pas sur le package absent"
echo '{"blocking":[{"section":"§4","issue":"trou"}],"notes":[]}' > "$F/spec_review.json"
run_g "$R" spec_review_verdict x
expect_rc 1 "spec_review_verdict juge toujours : un bloquant le rend rouge"
run_g "$R" contracts x
expect_rc 2 "contracts sans package : arrêt, comme avant (le scaffold a échoué)"
expect_out "package introuvable" "contracts dit pourquoi"
OUT="$(cd "$R" && GAUNTLET_MODE=extend bash "$GAUNTLET" spec_lint x 2>&1)"; RC=$?
expect_rc 2 "mode extend : package absent = arrêt, même pour spec_lint"

# hook <hook> <agent> <fichier ou ""> — sortie dans $OUT, code dans $RC
hook() {
  OUT="$(jq -n --arg a "$2" --arg c "$R" --arg f "$3" \
    '{agent_type:$a, agent_id:"a1", cwd:$c, tool_name:"Write", tool_input:{file_path:$f}, stop_hook_active:false}' \
    | bash "$HOOKS/$1" 2>&1)"; RC=$?
}

echo "hook d'écriture — package absent, mode create"
hook pipeline-restrict-writes.sh feature-spec-critic "$F/spec_review.json"
expect_no_out deny "Camille écrit spec_review.json avant le scaffold"
hook pipeline-restrict-writes.sh feature-spec-critic "$F/spec_review.md"
expect_no_out deny "Camille écrit spec_review.md avant le scaffold"
hook pipeline-restrict-writes.sh feature-spec-critic "$F/spec.md"
expect_out "spec-critic : lecture seule" "Camille garde sa zone : pas la spec"
hook pipeline-restrict-writes.sh feature-specifier "$F/spec.md"
expect_no_out deny "Sophie écrit la spec avant le scaffold (inchangé)"
hook pipeline-restrict-writes.sh feature-test-planner "$F/tests_plan.json"
expect_out "n'existe pas encore" "un agent d'après les contrats reste refusé avant le scaffold"

echo "hook de gate — Camille, package absent"
echo '{"blocking":[],"notes":[]}' > "$F/spec_review.json"
hook pipeline-gate.sh feature-spec-critic ""
expect_rc 0 "spec_review.json valide : Camille rend la main"
expect_no_out "illisible" "le gate se joue (pas « contexte projet illisible »)"
OUT="$(jq -r '.stages.spec_review.status // "absent"' "$F/pipeline.json")"
expect_out "PASSED" "stages.spec_review écrit"
rm -f "$F/spec_review.json"
hook pipeline-gate.sh feature-spec-critic ""
expect_rc 2 "spec_review.json absent : Camille est retenue"

finish
