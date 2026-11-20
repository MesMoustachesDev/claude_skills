#!/usr/bin/env bash
# Sous-commandes typées de pipeline.sh (point 4 du plan de refacto, ADR 0003) : le modèle donne la valeur, le
# script la décode et refuse ce qui sort du schéma, état intact. `set` ne garde qu'une liste fermée de clés ; une
# clé qui a sa commande est refusée en la nommant. `split` s'écrit entrée par entrée (`set split.0.status` levait
# une AttributeError : le modèle réécrivait tout le découpage).
source "$(dirname "$0")/fixture.sh"

PIPELINE_SH="$TESTS_DIR/../../pipeline.sh"
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R"
pipeline "$R" x '{"mode":"create","package":"app/features/feat","size":"L","stages":{}}'
SHA="$(commit "$R" init)"
D="$R/.claude/features/x"
PIPE="$D/pipeline.json"
p() { OUT="$(cd "$R" && bash "$PIPELINE_SH" "$@" 2>&1)"; RC=$?; }
q() { OUT="$(jq -c "$1" "${2:-$PIPE}")"; }
# refused <fichier surveillé> <mot attendu> <libellé> -- <args de pipeline.sh…> : exit 2, message, fichier intact
refused() {
  local f="$1" word="$2" label="$3"; shift 4
  cp "$f" "$TMP_ROOT/before.json"
  p "$@"
  expect_rc 2 "$label"
  expect_out "$word" "$label : le message nomme « $word »"
  cmp -s "$f" "$TMP_ROOT/before.json" && _pass "$label : $(basename "$f") intact" || _fail "$label : $(basename "$f") modifié"
}

echo "split add — une entrée validée, statut « prévu », champs de suivi à null"
p split x add '{"name":"auth","package":"app/features/auth","mode":"create","size":"M","depends_on":[],"deliverable":"connexion","tool":"feature"}'
expect_rc 0 "première sous-feature"
q '.split[0] | [.name,.status,.ticket,.branch,.mr,.session]'
expect_out '["auth","prévu",null,null,null,null]' "statut prévu, suivi à null"
p split x add '{"name":"profil","package":"app/features/profil","mode":"extend","size":"S","depends_on":["auth"],"deliverable":"page profil","tool":"fix"}'
expect_rc 0 "seconde, qui dépend de la première"
q '[.split[].name]'; expect_out '["auth","profil"]' "ordre gardé"
refused "$PIPE" auth "nom déjà pris" -- split x add '{"name":"auth","package":"p","mode":"create","size":"S","depends_on":[],"deliverable":"d","tool":"feature"}'
refused "$PIPE" inconnue "dépendance inconnue" -- split x add '{"name":"c","package":"p","mode":"create","size":"S","depends_on":["zzz"],"deliverable":"d","tool":"feature"}'
refused "$PIPE" tool "outil hors liste" -- split x add '{"name":"c","package":"p","mode":"create","size":"S","depends_on":[],"deliverable":"d","tool":"epic"}'
refused "$PIPE" color "champ inconnu" -- split x add '{"name":"c","package":"p","mode":"create","size":"S","depends_on":[],"deliverable":"d","tool":"feature","color":"red"}'
refused "$PIPE" deliverable "champ manquant" -- split x add '{"name":"c","package":"p","mode":"create","size":"S","depends_on":[],"tool":"feature"}'
refused "$PIPE" JSON "JSON illisible" -- split x add 'pas du json'

echo "split status — par numéro ou par nom, avec session, branche, MR"
p split x status 1 "en cours" --session local_abc-123 --branch feature/auth
expect_rc 0 "statut par numéro"
q '.split[0] | [.status,.session,.branch]'; expect_out '["en cours","local_abc-123","feature/auth"]' "statut, session, branche écrits"
p split x status profil "MR ouverte" --mr https://git.example/mr/4
expect_rc 0 "statut par nom"
q '.split[1].mr'; expect_out '{"url":"https://git.example/mr/4"}' "mr = {url}, lu par next"
p split x status profil abandonné --reason "redécoupée en profil_a, profil_b"
expect_rc 0 "abandonné avec sa raison"
q '.split[1] | [.status,.reason]'; expect_out '["abandonné","redécoupée en profil_a, profil_b"]' "raison écrite"
refused "$PIPE" raison "abandonné sans raison" -- split x status auth abandonné
refused "$PIPE" prévu "statut hors liste" -- split x status 1 fini
refused "$PIPE" "3" "numéro hors découpage" -- split x status 3 mergé
refused "$PIPE" session "session mal formée" -- split x status 1 "en cours" --session "id avec espace"
refused "$PIPE" mr "MR qui n'est pas une URL" -- split x status 1 "MR ouverte" --mr "!42"
refused "$PIPE" --foo "option inconnue" -- split x status 1 "en cours" --foo bar

echo "split ticket et depends"
p split x ticket auth '{"status":"created","backend":"gitlab","id":"12","ref":"#12","url":"https://git.example/i/12","title":"Auth"}'
expect_rc 0 "ticket d'une sous-feature"
q '.split[0].ticket.ref'; expect_out '"#12"' "ticket écrit"
refused "$PIPE" status "ticket sans status" -- split x ticket auth '{"ref":"#12"}'
p split x depends profil '[]'
expect_rc 0 "dépendance qui tombe"
q '.split[1].depends_on'; expect_out '[]' "depends_on vidé"
refused "$PIPE" elle-même "dépend d'elle-même" -- split x depends auth '["auth"]'
p split x add '{"name":"c","package":"p","mode":"create","size":"S","depends_on":["auth"],"deliverable":"d","tool":"feature"}'
refused "$PIPE" cycle "cycle" -- split x depends auth '["c"]'

echo "suggestion — décision bornée"
p suggestion x S1 applied "seulement sur l'écran liste"
expect_rc 0 "suggestion appliquée avec nuance"
q '.suggestions.S1'; expect_out '{"decision":"applied","note":"seulement sur l'"'"'écran liste"}' "décision et note"
p suggestion x S2 debt
expect_rc 0 "suggestion en dette, sans note"
q '.suggestions.S2'; expect_out '{"decision":"debt"}' "décision seule"
refused "$PIPE" applied "décision hors liste" -- suggestion x S3 maybe
refused "$PIPE" identifiant "identifiant mal formé" -- suggestion x "S 3" skipped

echo "suspect — un test suspect, ajouté une fois"
p suspect x test/a_test.dart 12 "assertion toujours vraie" --by data
expect_rc 0 "test suspect d'Ivan (data)"
q '.suspect_tests'; expect_out '[{"file":"test/a_test.dart","line":12,"why":"assertion toujours vraie","by":"Ivan (data)"}]' "entrée au format de 4_impl"
p suspect x test/a_test.dart 12 "assertion toujours vraie" --by data
q '.suspect_tests | length'; expect_out '1' "doublon ignoré"
p suspect x test/b_test.dart 3 "mock jamais vérifié" --by hugo
q '.suspect_tests[1].by'; expect_out '"Hugo"' "signalé par Hugo"
refused "$PIPE" ligne "ligne pas un nombre" -- suspect x test/a_test.dart douze "x" --by data
refused "$PIPE" by "auteur hors liste" -- suspect x test/a_test.dart 1 "x" --by nina

echo "issue — la référence stockée de tracker.md"
p issue x '{"status":"to_create"}'
expect_rc 0 "ticket à créer"
p issue x '{"status":"existing","backend":"notion","id":"abc","ref":"https://notion.so/abc","url":"https://notion.so/abc","title":"T"}'
expect_rc 0 "ticket existant"
q '.issue.backend'; expect_out '"notion"' "référence écrite"
refused "$PIPE" status "statut hors liste" -- issue x '{"status":"open"}'
refused "$PIPE" ref "existant sans ref" -- issue x '{"status":"existing","backend":"gitlab"}'
refused "$PIPE" labels "champ inconnu" -- issue x '{"status":"none","labels":["x"]}'

echo "outcome — to_verify d'un rapport de revue"
printf '%s\n' '{"critical":[],"suggestions":[],"missing_tests":[],"to_verify":[{"id":"V1","claim":"c","how":"h","owner":"implementer"}]}' > "$D/review.json"
p outcome x review V1 proved "probe zz_probe_a rouge avant correctif"
expect_rc 0 "outcome noté"
q '.to_verify[0] | [.outcome,.note]' "$D/review.json"; expect_out '["proved","probe zz_probe_a rouge avant correctif"]' "outcome et note dans review.json"
refused "$D/review.json" V9 "identifiant inconnu" -- outcome x review V9 dismissed "x"
refused "$D/review.json" dismissed "verdict hors liste" -- outcome x review V1 maybe "x"
refused "$D/review.json" note "note vide" -- outcome x review V1 dismissed ""
refused "$D/review.json" dedup "rapport sans to_verify" -- outcome x dedup V1 dismissed "x"

echo "accept-entry — accepted et sa raison, tracés dans pipeline.json"
printf '%s\n' '{"critical":[{"file":"a","line":1,"rule":"r","summary":"s1","fix":"f"},{"file":"b","line":2,"rule":"r","summary":"s2","fix":"f"}],"suggestions":[],"missing_tests":[]}' > "$D/review.json"
p accept-entry x review 2 "voulu : le contrat de Thibault l'impose"
expect_rc 0 "critique n°2 acceptée"
q '[.critical[] | .accepted]' "$D/review.json"; expect_out '[null,true]' "seule la n°2"
q '.critical[1].accepted_reason' "$D/review.json"; expect_out '"voulu : le contrat de Thibault l'"'"'impose"' "raison posée sans toucher aux champs de l'agent"
q '.accepted[-1] | [.stage,.entry,.reason]'; expect_out '["review","2","voulu : le contrat de Thibault l'"'"'impose"]' "trace pour l'evidence"
printf '%s\n' '{"verdicts":[{"target":{"name":"A"},"verdict":"duplicate","reason":"r1"},{"target":{"name":"B"},"verdict":"distinct","reason":"r2"},{"target":{"name":"C"},"verdict":"extend","reason":"r3"}]}' > "$D/dedup.json"
p accept-entry x dedup all "gardées par Thibault"
expect_rc 0 "toutes les entrées ouvertes de dedup.json"
q '[.verdicts[] | .accepted]' "$D/dedup.json"; expect_out '[true,null,true]' "seules les bloquantes (duplicate, extend)"
q '.verdicts[0].reason' "$D/dedup.json"; expect_out '"r1"' "reason de Denis intacte"
printf '%s\n' '{"blocking":[{"section":"2","issue":"i","fix":"f","owner":"thibault"}],"notes":[]}' > "$D/spec_review.json"
p accept-entry x spec_review 1 "tranché au point d'étape"
expect_rc 0 "bloquant de Camille tranché"
refused "$D/review.json" 3 "numéro hors liste" -- accept-entry x review 3 "x"
refused "$D/review.json" raison "raison vide" -- accept-entry x review 1 ""
refused "$PIPE" review "rapport hors liste" -- accept-entry x qa 1 "x"
refused "$PIPE" absent "rapport absent" -- accept-entry x tests_review 1 "x"

echo "watchdog-cron et pass-base"
p watchdog-cron x cron_42
expect_rc 0 "id du cron"
q '.watchdog_cron'; expect_out '"cron_42"' "watchdog_cron écrit"
refused "$PIPE" espace "id avec espace" -- watchdog-cron x "a b"
p pass-base x "$SHA"
expect_rc 0 "pass_base sur un commit"
q '.pass_base'; expect_out "\"$SHA\"" "pass_base écrit"
refused "$PIPE" commit "pas un commit" -- pass-base x deadbeefdeadbeef
p pass-base x clear
expect_rc 0 "rejeu vert : pass_base effacé"
q '.pass_base'; expect_out 'null' "pass_base = null"

echo "set — liste fermée"
p set x package '"app/features/other"'
expect_rc 0 "package dans la liste"
p set x polish '{"retained":["P1","P3"],"notes":"n"}'
expect_rc 0 "polish dans la liste"
refused "$PIPE" extend "mode hors liste" -- set x mode '"fusion"'
refused "$PIPE" retained "polish hors schéma" -- set x polish '{"retained":"P1"}'
refused "$PIPE" foo "clé hors liste" -- set x foo '1'
refused "$PIPE" "pipeline.sh suggestion" "suggestions.<id> a sa commande" -- set x suggestions.S1 '{"decision":"applied"}'
refused "$PIPE" "pipeline.sh split" "split a ses commandes" -- set x split.0.status '"mergé"'
refused "$PIPE" "pipeline.sh issue" "issue a sa commande" -- set x issue '{"status":"none"}'
refused "$PIPE" "pipeline.sh pass-base" "pass_base a sa commande" -- set x pass_base null
refused "$PIPE" stages "un verdict de gate ne s'écrit pas par set" -- set x stages.red '"PASSED"'

finish
