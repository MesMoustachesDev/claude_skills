#!/usr/bin/env bash
# Repro — le hook de fin de Romain (feature-reviewer, étape 6) écrivait stages.review = PASSED dès que review.json
# avait le bon format, même avec une critique ouverte : `pipeline.sh next` passait aux suggestions alors que
# review_verdict était rouge (constat du point 17, 2026-11-23). Seul `advance review` jouait le verdict.
#   Le hook juge le format sous son propre nom, review_report (comme fix-gate.sh pour Victor) : l'agent rend la
#   main, stages.review reste vide. stages.review ne s'écrit que par advance, verdict vert.
source "$(dirname "$0")/fixture.sh"
export PIPELINE_AFTER_WAIT=1

HOOKS="$TESTS_DIR/../../../hooks"
SCRIPTS="$TESTS_DIR/../.."
export PIPELINE_GAUNTLET_ROOT="$TESTS_DIR/.."
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R"
P=app/features/feat
mk_pkg "$R/$P" feat
commit "$R" "develop" >/dev/null
git -C "$R" checkout -q -b feature/x
R="$(cd "$R" && pwd -P)"
D="$R/.claude/features/x"; PIPE="$D/pipeline.json"
ok() { printf '"%s":{"status":"PASSED","at":"2026-11-12T08:00:00Z"}' "$1"; }
STAGES="$(ok cadrage),$(ok spec),$(ok contracts_draft),$(ok dedup),$(ok spec_contracts),\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-12T12:00:00Z\"},$(ok test_plan),$(ok test_plan_review),$(ok red),$(ok green),$(ok clean),$(ok dedup_clean)"
HG='"human_gates":{"cadrage":{"at":"2026-11-12T07:00:00Z"},"spec":{"at":"2026-11-12T09:00:00Z"},"contracts":{"at":"2026-11-12T11:00:00Z"},"tests":{"at":"2026-11-12T13:00:00Z"}}'
pipeline "$R" x "{\"mode\":\"create\",\"package\":\"$P\",\"size\":\"M\",\"stages\":{$STAGES},$HG}"
TOUR='"tour":[{"layer":"vue","file":"lib/a","what":"a"},{"layer":"state","file":"lib/b","what":"b"}]'

gate() { OUT="$(jq -n --arg c "$R" '{agent_type:"feature-reviewer", cwd:$c, stop_hook_active:false}' \
  | bash "$HOOKS/pipeline-gate.sh" 2>&1)"; RC=$?; }
st() { jq -r "$1 // \"absent\"" "$PIPE"; }

echo "rapport bien formé, critique ouverte : Romain rend la main, la revue n'est pas passée"
printf '{"critical":[{"id":"C1","file":"lib/a.dart","line":1,"problem":"p","fix":"f"}],"suggestions":[],"missing_tests":[]}\n' > "$D/review.json"
gate
expect_rc 0 "format valide : l'agent peut s'arrêter"
OUT="$(st .stages.review_report.status)"; expect_out PASSED "le hook écrit stages.review_report"
OUT="$(st .stages.review.status)"; expect_out absent "stages.review n'est pas écrit par le hook"
OUT="$(cd "$R" && bash "$SCRIPTS/pipeline.sh" next x --json | jq -r .key)"
expect_out review "next reste à la revue (pas aux suggestions)"

echo "advance review : rouge, rien n'est écrit"
OUT="$(cd "$R" && bash "$SCRIPTS/pipeline.sh" advance x review 2>&1)"; RC=$?
expect_rc 1 "critique ouverte : advance rouge"
expect_out "review_verdict rouge" "advance joue le verdict"
OUT="$(st .stages.review.status)"; expect_out absent "stages.review toujours vide"

echo "rapport mal formé : le hook retient Romain"
echo '{"critical":"x"}' > "$D/review.json"
gate
expect_rc 2 "format invalide : rouge"
expect_out "GATE 'review_report' ROUGE" "le message nomme le profil du hook"
OUT="$(st .stages.review_report.status)"; expect_out RED "stages.review_report = RED"
OUT="$(st .stages.review.status)"; expect_out absent "stages.review toujours vide"

echo "critique corrigée : le hook passe, advance écrit stages.review"
printf '{"critical":[],"suggestions":[],"missing_tests":[],%s}\n' "$TOUR" > "$D/review.json"
gate
expect_rc 0 "format valide"
OUT="$(st .stages.review.status)"; expect_out absent "le hook n'écrit toujours pas stages.review"
OUT="$(cd "$R" && bash "$SCRIPTS/pipeline.sh" advance x review 2>&1)"; RC=$?
expect_rc 0 "advance vert"
OUT="$(st .stages.review.status)"; expect_out PASSED "stages.review = PASSED, écrit par advance"
OUT="$(cd "$R" && bash "$SCRIPTS/pipeline.sh" next x --json | jq -r .key)"
expect_out hg.suggestions "puis les suggestions"

finish
