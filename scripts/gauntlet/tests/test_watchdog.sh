#!/usr/bin/env bash
# Repro — pipeline.sh watchdog et devices.
# Cas réel : import_cancel_sync, nuit du 4 au 5 novembre 2026. stages.red PASSED à 21:54 (join), aucune
# question posée, rien lancé ensuite : 11 h sans rien jusqu'à 9 h. Le watchdog doit dire « stalled » avec
# l'étape suivante (3b), et ne pas crier quand un sous-agent tourne ou quand c'est Thibault qu'on attend.
source "$(dirname "$0")/fixture.sh"
PIPE="$TESTS_DIR/../../pipeline.sh"
export HOME="$TMP_ROOT/home" NOTIFY_DRY=1; mkdir -p "$HOME/.claude/activity"
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R" "watchdog.minutes = 20" "qa.platforms = ios" "ios.simulator = iPhone 16 Pro" "ios.simulator_base = QA base"
commit "$R" init >/dev/null
F="$R/.claude/features/demo"
run_p() { OUT="$(cd "$R" && bash "$PIPE" "$@" 2>&1)"; RC=$?; }
old() { touch -t "$(date -v-"$1"M '+%Y%m%d%H%M.%S')" "${@:2}"; }   # mtime à -N minutes
AT11H="$(date -u -v-660M '+%Y-%m-%dT%H:%M:%SZ')"

pipeline "$R" demo "{\"feature\":\"demo\",\"mode\":\"create\",\"size\":\"M\",
  \"stages\":{\"cadrage\":{\"status\":\"PASSED\"},\"contracts_draft\":{\"status\":\"PASSED\"},\"dedup\":{\"status\":\"PASSED\"},
             \"spec\":{\"status\":\"PASSED\"},\"contracts\":{\"status\":\"PASSED\",\"at\":\"2026-11-04T18:34:06Z\"},
             \"red\":{\"status\":\"PASSED\",\"at\":\"$AT11H\"}},
  \"human_gates\":{\"contracts\":{\"at\":\"2026-11-04T17:00:00Z\"},\"spec\":{\"at\":\"2026-11-04T18:21:47Z\"}},
  \"waiting\":null,\"waiting_at\":null}"
mkdir -p "$F/.gauntlet"; echo '{"ok":true}' > "$F/.gauntlet/last_red.json"
old 660 "$F/pipeline.json" "$F/.gauntlet/last_red.json"

echo "nuit du 4 au 5 : red joint à 21:54, rien ensuite"
run_p watchdog demo
expect_out "verdict   : stalled" "11 h sans rien : stalled"
expect_out "étape suivante 3b" "l'étape à relancer est nommée"
expect_out "dernier gate joué : red (vert)" "le gate que personne n'a lu est nommé"
run_p watchdog demo --json --notify
expect_out '"notified": true' "--notify : notification envoyée"
run_p watchdog demo --notify
expect_no_out "notifié   : oui" "pas de seconde notification pour le même verdict"
expect_out "notifié   : déjà à" "le script dit quand il a déjà notifié"

echo "contrôle — activité récente : pas d'alerte"
touch "$F/.gauntlet/last_red.json"
run_p watchdog demo
expect_out "verdict   : idle" "moins de 20 min : idle"

echo "contrôle — un sous-agent écrit : working"
old 660 "$F/.gauntlet/last_red.json"
SID=s-test; printf '{"session":"%s","cwd":"%s","state":"working","at":0}\n' "$SID" "$R" > "$HOME/.claude/activity/$SID.json"
mkdir -p "$HOME/.claude/projects/x/$SID/subagents"; echo '{}' > "$HOME/.claude/projects/x/$SID/subagents/agent-a.jsonl"
run_p watchdog demo
expect_out "verdict   : working" "sous-agent actif : working"
rm -rf "$HOME/.claude/projects/x" "$HOME/.claude/activity/$SID.json"

echo "question à Thibault : waiting_thibault, alerte après le délai"
run_p ask demo "Valide les tests (3b)"
old 660 "$F/pipeline.json"
python3 - "$F/pipeline.json" "$AT11H" <<'PY'
import json, sys; p = json.load(open(sys.argv[1])); p["waiting_at"] = sys.argv[2]; json.dump(p, open(sys.argv[1], "w"))
PY
old 660 "$F/pipeline.json"
run_p watchdog demo --json
expect_out '"verdict": "waiting_thibault"' "question en attente : waiting_thibault"
expect_out '"alert": true' "attente de plus de 20 min : alerte"
expect_out "Valide les tests" "ce qu'on attend de lui est repris"
echo "contrôle — waiting_at illisible : l'attente compte depuis la dernière activité, pas depuis 1970"
jq '.waiting_at = "pas une date"' "$F/pipeline.json" > "$F/p.tmp" && mv "$F/p.tmp" "$F/pipeline.json"
old 660 "$F/pipeline.json"
run_p watchdog demo --json
expect_out '"waiting_minutes": 66' "attente comptée depuis pipeline.json écrit (11 h)"
run_p gate demo tests
run_p watchdog demo --json
expect_no_out "waiting_thibault" "gate posé : la question n'attend plus"

echo "next --after : au rapport d'un agent, attend son hook (cas réel : import_cancel_sync, tours finis sur « j'attends la notification »)"
# Le hook démarre 3 s après le rapport, joue 2 s, écrit stages.clean = PASSED.
( sleep 3; echo "$$ $(date +%s) feature-cleaner" > "$F/.gauntlet/hook_clean.running"; sleep 2
  python3 - "$F/pipeline.json" <<'PY'
import json, sys, datetime
p = json.load(open(sys.argv[1])); now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
p["stages"]["clean"] = {"status": "PASSED", "at": now}; json.dump(p, open(sys.argv[1], "w"))
PY
  rm -f "$F/.gauntlet/hook_clean.running" ) &
run_p next demo --after clean
wait
expect_out "hook      : clean = PASSED" "le hook démarré après le rapport est attendu, son verdict lu"
python3 - "$F/pipeline.json" <<'PY'
import json, sys, datetime
p = json.load(open(sys.argv[1])); now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
p["stages"]["clean"] = {"status": "RED", "at": now}; p.setdefault("attempts", {})["clean"] = 1; json.dump(p, open(sys.argv[1], "w"))
PY
# Gate rouge : l'agent renvoyé au travail s'arrête à nouveau 4 s plus tard, son hook écrit PASSED.
( sleep 4; echo "$$ $(date +%s) feature-cleaner" > "$F/.gauntlet/hook_clean.running"; sleep 1
  python3 -c 'import json, sys, datetime
p = json.load(open(sys.argv[1])); now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
p["stages"]["clean"] = {"status": "PASSED", "at": now}; json.dump(p, open(sys.argv[1], "w"))' "$F/pipeline.json"
  rm -f "$F/.gauntlet/hook_clean.running" ) &
run_p next demo --after clean
wait
expect_out "agent au travail : clean" "gate rouge : on attend l'agent renvoyé au travail, dans le même appel"
expect_out "hook      : clean = PASSED" "puis on lit son nouveau verdict (cas réel : /fix, Victor jamais lancé)"
expect_rc 0 "verdict vert : la suite peut être lancée"
python3 -c 'import json, sys, datetime
p = json.load(open(sys.argv[1])); now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
p["stages"]["clean"] = {"status": "RED", "at": now}; json.dump(p, open(sys.argv[1], "w"))' "$F/pipeline.json"
SECONDS=0; OUT="$(cd "$R" && PIPELINE_WAIT_MAX=8 bash "$PIPE" next demo --after clean 2>&1)"; RC=$?
expect_rc 4 "agent toujours au travail au bout du budget : exit 4"
expect_out "relance la même commande, dans ce tour" "la consigne est de relancer, pas de rendre la main"
[ "$SECONDS" -le 20 ] && _pass "budget tenu ($SECONDS s)" || _fail "budget tenu ($SECONDS s)"
python3 - "$F/pipeline.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1])); p["stages"]["clean"] = {"status": "RED", "at": "2026-11-04T21:54:47Z"}; json.dump(p, open(sys.argv[1], "w"))
PY
SECONDS=0; run_p next demo --after clean
expect_out "aucun hook de fin vu pour clean" "pas de hook en 30 s : le dire, rejouer le gate"
expect_out "rouge et aucun hook de fin vu" "un rouge ancien n'est pas pris pour un agent au travail"
[ "$SECONDS" -le 40 ] && _pass "attente bornée ($SECONDS s)" || _fail "attente bornée ($SECONDS s)"

echo "devices — preflight QA"
run_p devices demo ios reuse --device "iPhone 16 Pro"
expect_rc 2 "réutiliser le simulateur partagé est refusé"
run_p devices demo ios reuse --device "QA base"
expect_rc 2 "réutiliser le modèle est refusé"
run_p devices demo ios prepared
expect_rc 2 "prepared sans --state refusé"
run_p devices demo ios prepared --state "connecté au compte de test, rapport 1234 téléchargé"
expect_rc 0 "prepared avec état"
run_p devices demo ios prepared-done
expect_out "état préparé" "prepared-done tracé"
expect_file_has "$F/pipeline.json" '"prepared_at"' "qa_devices.ios.prepared_at écrit"
run_p devices demo
expect_out "ios : {" "devices liste le choix"

finish
