#!/usr/bin/env bash
# Repro — le watchdog de session dérangeait Thibault pendant qu'il ne répondait pas (ADR 0005, amendement 10).
# Cas réel : une question posée, le cron réveillait la session toutes les 30 min, l'orchestrateur répondait à
# chaque réveil par un message (notification de l'app) et un PushNotification décidé seul. Attendu : `ask` dit
# de supprimer le cron, la réponse de le recréer ; `--session` décide lui-même du rappel (un par
# watchdog.renotify_minutes, partagé avec watchdog.sh) et dit « rien, sans texte » pour tout sauf stalled.
source "$(dirname "$0")/fixture.sh"
PIPE="$TESTS_DIR/../../pipeline.sh"; FG="$TESTS_DIR/../../fix_gauntlet.sh"; FX="$TESTS_DIR/../../fix/fix.py"
export HOME="$TMP_ROOT/home" NOTIFY_DRY=1; mkdir -p "$HOME/.claude/activity" "$HOME/.claude/state"
AGENT="$HOME/Library/LaunchAgents/com.claude.feature-watchdog.plist"
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R" "watchdog.minutes = 20" "watchdog.renotify_minutes = 120"
commit "$R" init >/dev/null
F="$R/.claude/features/demo"
run_p() { OUT="$(cd "$R" && bash "$PIPE" "$@" 2>&1)"; RC=$?; }
old() { touch -t "$(date -v-"$1"M '+%Y%m%d%H%M.%S')" "${@:2}"; }   # mtime à -N minutes
set_at() { python3 - "$1" "$2" "$3" <<'PY'
import json, sys; p = json.load(open(sys.argv[1])); p[sys.argv[2]] = sys.argv[3]; json.dump(p, open(sys.argv[1], "w"))
PY
}
AT90="$(date -u -v-90M '+%Y-%m-%dT%H:%M:%SZ')"

pipeline "$R" demo '{"feature":"demo","mode":"create","size":"M",
  "stages":{"cadrage":{"status":"PASSED"},"contracts_draft":{"status":"PASSED"},"dedup":{"status":"PASSED"},
            "spec":{"status":"PASSED"},"contracts":{"status":"PASSED"},"red":{"status":"PASSED"}},
  "human_gates":{"contracts":{"at":"2026-11-04T17:00:00Z"},"spec":{"at":"2026-11-04T18:21:47Z"}},
  "waiting":null,"waiting_at":null}'
run_p watchdog-cron demo cron-42

echo "question posée, LaunchAgent installé : ask dit de supprimer le cron"
mkdir -p "$(dirname "$AGENT")"; touch "$AGENT"
run_p ask demo "Valide les tests (3b)"
expect_out "CronDelete cron-42" "ask nomme le cron à supprimer"
expect_out "watchdog-cron demo none" "et la commande qui note sa suppression"
run_p watchdog-cron demo none
expect_out "supprimé" "watchdog-cron none"
expect_file_has "$F/pipeline.json" '"watchdog_cron": null' "watchdog_cron vidé"

echo "il répond : effacer l'attente dit de recréer le cron"
run_p gate demo tests
expect_out "recrée le cron" "gate rappelle de recréer le cron"
run_p watchdog-cron demo cron-43
run_p ask demo ""
expect_no_out "recrée le cron" "pas d'attente avant, cron présent : rien à dire"

echo "contrôle — sans LaunchAgent, le cron reste : c'est le seul rappel"
rm -f "$AGENT"
run_p ask demo "Valide la revue"
expect_out "garde le cron" "sans LaunchAgent : garder le cron"
expect_no_out "CronDelete" "et ne pas le supprimer"
touch "$AGENT"

echo "réveil pendant l'attente (cron oublié) : le script notifie une fois, l'orchestrateur ne dit rien"
set_at "$F/pipeline.json" waiting_at "$AT90"; old 90 "$F/pipeline.json"
run_p watchdog demo --session
expect_out "verdict   : waiting_thibault" "question en attente depuis 90 min"
expect_out "notifié   : oui" "premier réveil : le script rappelle Thibault"
expect_out "fin du tour sans aucun texte ni PushNotification" "à faire : rien, sans texte"
expect_out "CronDelete cron-43" "et le cron oublié est nommé"
run_p watchdog demo --session
expect_out "notifié   : déjà à" "second réveil : déjà notifié"
expect_out "rien à faire" "le script le dit explicitement"
expect_no_out "notifié   : oui" "pas de second rappel"
run_p watchdog demo --notify
expect_no_out "notifié   : oui" "watchdog.sh scan : même état d'envoi, pas de doublon"
OUT="count=$(grep -c NEEDS_YOU "$HOME/.claude/state/notifications.log")"
expect_out "count=1" "une seule notification en tout"

echo "rappel suivant : après watchdog.renotify_minutes"
python3 - "$F/.watchdog.json" <<'PY'
import json, sys, time; json.dump({"verdict": "waiting_thibault", "ts": time.time() - 121 * 60}, open(sys.argv[1], "w"))
PY
run_p watchdog demo --session
expect_out "notifié   : oui" "121 min plus tard : un nouveau rappel"

echo "idle et stalled sous --session"
run_p ask demo ""
run_p watchdog demo --session
expect_out "verdict   : idle" "attente effacée à l'instant : idle"
expect_out "à faire   : rien — fin du tour sans aucun texte" "idle : rien, sans texte"
old 90 "$F/pipeline.json" "$F/.watchdog.json"
run_p watchdog demo --session --json
expect_out '"verdict": "stalled"' "90 min sans rien, aucune question : stalled"
expect_out "pipeline.sh next demo" "stalled : l'action reste de relancer la boucle"
expect_no_out '"notified": true' "stalled : pas de notification depuis la session, elle reprend"

echo "/fix : mêmes consignes, avec fix.py"
mkdir -p "$R/.claude/fixes/crash/.gauntlet"; S="$R/.claude/fixes/crash/fix.json"
echo '{"fix":"crash","stages":{"red":{"status":"PASSED"}},"waiting":null}' > "$S"
(cd "$R" && python3 "$FX" set crash watchdog_cron 12345 >/dev/null)
expect_file_has "$S" '"watchdog_cron": "12345"' "un id numérique reste une chaîne"
OUT="$(cd "$R" && python3 "$FX" ask crash "Valide le diagnostic" 2>&1)"
expect_out "fix.py set crash watchdog_cron none" "ask du fix : la commande du fix"
(cd "$R" && python3 "$FX" set crash watchdog_cron none >/dev/null)
expect_file_has "$S" '"watchdog_cron": null' "fix : watchdog_cron vidé"
OUT="$(cd "$R" && python3 "$FX" ask crash "" 2>&1)"
expect_out "recrée le cron" "fix : la réponse rappelle de recréer le cron"
OUT="$(cd "$R" && bash "$FG" watchdog crash --session 2>&1)"
expect_out "à faire   :" "fix_gauntlet.sh watchdog --session donne la ligne à faire"

finish
