#!/usr/bin/env bash
# `pipeline.sh next` donne tout ce qu'il faut pour l'étape, `advance` la clôt (point 17 du plan de refacto, ADR 0003).
# Avant : `status`, `next`, la lecture du step, le prompt écrit à la main, `next --after`, le verdict, `pass`, `next`.
#   next : le texte utile du step (ses sections seulement), le prompt de lancement rempli (racine, prénom, chemins),
#     la commande qui clôt l'étape ; au rapport d'un agent (--after), le step n'est pas réimprimé si l'étape reste.
#   advance : étape jugée par un verdict ou un point d'étape → le vérifie, joue le gauntlet, pass si vert, puis next ;
#     rouge → exit 1, état intact. Étape jugée par le hook de l'agent → attend son verdict, n'écrit rien.
source "$(dirname "$0")/fixture.sh"
export PIPELINE_AFTER_WAIT=1

PIPELINE_SH="$TESTS_DIR/../../pipeline.sh"
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R"
mkdir -p "$R/.claude/rules"; echo "# règles" > "$R/.claude/rules/create_feature_rules.md"
mk_pkg "$R/app/features/feat" feat
commit "$R" "develop" >/dev/null
git -C "$R" checkout -q -b feature/x
D="$R/.claude/features/x"; PIPE="$D/pipeline.json"
RP="$(cd "$R" && pwd -P)"   # la racine telle que git la donne (/private/var sur macOS)
p() { OUT="$(cd "$R" && bash "$PIPELINE_SH" "$@" 2>&1)"; RC=$?; }
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ok() { printf '"%s":{"status":"PASSED","at":"2026-11-12T08:00:00Z"}' "$1"; }
P='"mode":"create","package":"app/features/feat","size":"M","contracts":{"sha":"abc123","files":["app/features/feat/lib/a.dart"]}'
HG='"human_gates":{"cadrage":{"at":"2026-11-12T07:00:00Z"},"spec":{"at":"2026-11-12T09:00:00Z"},"contracts":{"at":"2026-11-12T11:00:00Z"},"tests":{"at":"2026-11-12T13:00:00Z"}}'
UPTO_GREEN="$(ok cadrage),$(ok spec),$(ok contracts_draft),$(ok dedup),$(ok spec_contracts),\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-12T12:00:00Z\"},$(ok test_plan),$(ok test_plan_review),$(ok red),$(ok green)"
pipeline "$R" x "{$P,\"stages\":{$UPTO_GREEN},$HG}"
echo "# spec" > "$D/spec.md"; echo "# tests" > "$D/tests.md"; echo '{}' > "$D/tests_plan.json"

echo "next à l'étape 5 : section 5 seule, prompt de Nina, clôture"
p next x
expect_rc 0 "next"
expect_out "5_clean.md (§5, ci-dessous)" "le step et sa section sont nommés"
expect_out "### 5. Nettoyage" "le texte de la section 5 est imprimé"
expect_no_out "### 5b." "pas la section 5b, qui est une autre étape"
expect_out "Racine : $RP" "le prompt commence par la racine du worktree"
expect_out "Tu es Nina. Feature : x · package : app/features/feat" "prénom, feature et package remplis"
expect_out "subagent_type feature-cleaner" "le subagent_type est donné"
expect_out "clôture   : au rapport de Nina : pipeline.sh advance x clean" "la commande qui clôt l'étape"

echo "next --json : mêmes champs, pour le mod"
p next x --json
OUT="$(jq -r '[.key, .gate, (.launch[0].prompt | split("\n")[0]), .launch[0].subagent_type] | join(" | ")' <<<"$OUT")"
expect_out "clean | au rapport de Nina" "gate en JSON"
expect_out "Racine : $RP | feature-cleaner" "launch en JSON"

echo "next à l'étape 3 : les deux moitiés de Théo, section 3 seule"
pipeline "$R" x "{$P,\"stages\":{$(ok cadrage),$(ok spec),$(ok contracts_draft),$(ok dedup),$(ok spec_contracts),\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-12T12:00:00Z\"},$(ok test_plan),$(ok test_plan_review)},$HG}"
p next x
expect_out "3_tests.md (§3, ci-dessous)" "section 3"
expect_no_out "### 3a." "pas la liste (3a)"
expect_no_out "### 3b." "pas la revue (3b)"
expect_out "prompt de Théo (data/domain) (subagent_type feature-test-writer-data)" "moitié data"
expect_out "prompt de Théo (présentation) (subagent_type feature-test-writer-presentation)" "moitié présentation"
expect_out "tests_plan.json : .claude/features/x/tests_plan.json" "chemin relatif de la liste"
expect_out "pipeline.sh join x red --after data|presentation" "clôture : le join"

echo "next --after : étape inchangée → le step n'est pas réimprimé ; --full le force"
pipeline "$R" x "{$P,\"stages\":{$UPTO_GREEN},$HG}"
p next x --after clean
expect_rc 0 "next --after clean"
expect_out "déjà affiché plus haut" "le step est dit déjà affiché"
expect_no_out "### 5. Nettoyage" "pas de second texte du step"
expect_out "Tu es Nina" "le prompt reste donné"
p next x --after clean --full
expect_out "### 5. Nettoyage" "--full réimprime le step"

echo "advance : refus sans rien écrire"
cp "$PIPE" "$TMP_ROOT/before.json"
p advance x red
expect_rc 2 "red se clôt par join"
expect_out "join" "le message nomme join"
p advance x harden
expect_rc 2 "étape pas encore atteinte"
expect_out "pas encore à harden" "le message dit où en est la feature"
cmp -s "$PIPE" "$TMP_ROOT/before.json" && _pass "pipeline.json intact" || _fail "pipeline.json modifié"

echo "advance d'une étape jugée par le hook : attend le verdict, n'écrit rien, enchaîne"
pipeline "$R" x "{$P,\"stages\":{$UPTO_GREEN,\"clean\":{\"status\":\"PASSED\",\"at\":\"$NOW\"}},$HG}"
cp "$PIPE" "$TMP_ROOT/before.json"
p advance x clean
expect_rc 0 "advance clean"
expect_out "hook      : clean = PASSED" "le verdict du hook est dit"
expect_out "étape     : 5b" "puis l'étape suivante"
expect_out "### 5b." "avec son step"
cmp -s "$PIPE" "$TMP_ROOT/before.json" && _pass "advance n'écrit pas un stage jugé par le hook" || _fail "pipeline.json modifié"

echo "advance d'un point d'étape : spec"
pipeline "$R" x "{$P,\"stages\":{$(ok cadrage)}}"
cp "$PIPE" "$TMP_ROOT/before.json"
p advance x spec
expect_rc 1 "scénarios pas encore validés"
expect_out "point d'étape « spec » pas posé" "le message dit le point d'étape manquant"
cmp -s "$PIPE" "$TMP_ROOT/before.json" && _pass "pipeline.json intact" || _fail "pipeline.json modifié"
p gate x spec
p advance x spec
expect_rc 0 "advance spec après le gate"
OUT="$(jq -r .stages.spec.status "$PIPE")"; expect_out PASSED "stages.spec = PASSED"
p next x --json; OUT="$(jq -r .key <<<"$OUT")"; expect_out contracts_draft "la suite : le brouillon de contrats"

echo "modèles de fichiers hors de rules/ (ADR 0008, 2026-12-03) : Arthur reçoit leur chemin"
mkdir -p "$R/.claude/pipeline"; echo "# modèles" > "$R/.claude/pipeline/create_feature_templates.md"
p next x --json; OUT="$(jq -r .launch[0].prompt <<<"$OUT")"
expect_out "create_feature_templates.md : " "le prompt d'Arthur cite les modèles de .claude/pipeline/"
expect_out "create_feature_rules.md : " "et toujours les règles"

echo "relecteur neuf à chaque passe (ADR 0022) : la revue d'avant dans le prompt, dès la deuxième passe"
UPTO_CLEAN="$UPTO_GREEN,$(ok clean),$(ok dedup_clean)"
echo '{"critical":[],"suggestions":[],"missing_tests":[]}' > "$D/review.json"
pipeline "$R" x "{$P,\"stages\":{$UPTO_CLEAN},$HG}"
p next x
expect_out "Tu es Romain" "étape 6 : le prompt de Romain"
expect_no_out "revue d'avant : " "première passe : pas de revue d'avant"
pipeline "$R" x "{$P,\"stages\":{$UPTO_CLEAN},$HG,\"loops\":{\"review\":1}}"
p next x
expect_out "revue d'avant : .claude/features/x/review.json — tu es un agent neuf : vérifie toi-même chaque critique" "passe 2 de Romain : sa revue d'avant, à vérifier lui-même"
expect_out "puis relis le reste" "puis il relit le reste"
expect_no_out "mode ciblé" "le mode ciblé n'est que pour Camille"
echo '{"blocking":[]}' > "$D/tests_review.json"
pipeline "$R" x "{$P,\"stages\":{$(ok cadrage),$(ok spec),$(ok contracts_draft),$(ok dedup),$(ok spec_contracts),\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-12T12:00:00Z\"},$(ok test_plan),$(ok test_plan_review),$(ok red)},\"human_gates\":{\"cadrage\":{\"at\":\"2026-11-12T07:00:00Z\"},\"spec\":{\"at\":\"2026-11-12T09:00:00Z\"},\"contracts\":{\"at\":\"2026-11-12T11:00:00Z\"}},\"loops\":{\"test_plan\":1}}"
p next x
expect_out "Tu es Gaëlle" "étape 3b : le prompt de Gaëlle"
expect_no_out "revue d'avant : " "3b, première passe : la boucle de la liste (3a) ne compte pas"
pipeline "$R" x "{$P,\"stages\":{$(ok cadrage),$(ok spec),$(ok contracts_draft),$(ok dedup),$(ok spec_contracts),\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-12T12:00:00Z\"},$(ok test_plan),$(ok test_plan_review),$(ok red)},\"human_gates\":{\"cadrage\":{\"at\":\"2026-11-12T07:00:00Z\"},\"spec\":{\"at\":\"2026-11-12T09:00:00Z\"},\"contracts\":{\"at\":\"2026-11-12T11:00:00Z\"}},\"loops\":{\"tests\":1}}"
p next x
expect_out "revue d'avant : .claude/features/x/tests_review.json" "3b, passe 2 : la revue d'avant de Gaëlle"
echo '{"blocking":[]}' > "$D/spec_review.json"; echo "--- a" > "$D/spec.diff"
pipeline "$R" x "{$P,\"stages\":{$(ok cadrage)},\"human_gates\":{\"cadrage\":{\"at\":\"2026-11-12T07:00:00Z\"}},\"loops\":{\"spec\":1}}"
p next x
CAM="$(sed -n '/prompt de Camille/,$p' <<<"$OUT")"; SOPH="$(sed -n '/prompt de Sophie/,/prompt de Camille/p' <<<"$OUT")"
OUT="$CAM"
expect_out "mode ciblé" "passe 2 de Camille : mode ciblé"
expect_out "spec.diff : .claude/features/x/spec.diff" "avec spec.diff"
expect_out "revue d'avant : .claude/features/x/spec_review.json" "et son spec_review.json d'avant"
expect_out "puis relis ce que spec.diff touche" "elle relit ce que le diff touche"
OUT="$SOPH"
expect_no_out "revue d'avant : " "Sophie n'est pas une relectrice"
rm -f "$D/spec_review.json" "$D/spec.diff" "$D/tests_review.json"

need_fvm
echo "advance d'une étape jugée par un verdict : review"
TOUR='"tour":[{"layer":"vue","file":"lib/a","what":"a"},{"layer":"state","file":"lib/b","what":"b"}]'
pipeline "$R" x "{$P,\"stages\":{$UPTO_GREEN,$(ok clean),$(ok dedup_clean),\"review_report\":{\"status\":\"PASSED\",\"at\":\"$NOW\"}},$HG}"
printf '{"critical":[{"id":"C1","file":"lib/a.dart","line":1,"problem":"p","fix":"f"}],"suggestions":[],"missing_tests":[],%s}\n' "$TOUR" > "$D/review.json"
cp "$PIPE" "$TMP_ROOT/before.json"
p advance x review
expect_rc 1 "critique ouverte : rouge"
expect_out "critique(s) → retour à l'implementer" "le verdict dit pourquoi"
expect_out "review_verdict rouge — stages.review inchangé" "rien n'est passé"
cmp -s "$PIPE" "$TMP_ROOT/before.json" && _pass "pipeline.json intact" || _fail "pipeline.json modifié"
printf '{"critical":[],"suggestions":[],"missing_tests":[],%s}\n' "$TOUR" > "$D/review.json"
p advance x review
expect_rc 0 "revue verte"
expect_out "review_verdict vert" "le verdict est joué"
expect_out "stages.review = PASSED" "pass écrit par advance"
expect_out "étape     : 6 — Suggestions de revue à trancher" "puis l'étape suivante"
expect_out "point d'étape : pipeline.sh gate x suggestions" "sa clôture est le point d'étape"
expect_out "6_review.md (§6, déjà affiché plus haut" "même section que la revue : pas réimprimée"

finish
