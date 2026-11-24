#!/usr/bin/env bash
# pipeline.sh — état et comptabilité du feature pipeline (.claude/features/<nom>/pipeline.json).
#
# L'orchestrateur ne calcule plus l'étape suivante ni ne réécrit pipeline.json à la main : il appelle
# ce script, qui décide de façon déterministe. À lancer depuis le worktree de la feature.
#
#   pipeline.sh next <nom> [--json] [--after <profil>] [--full]  tout pour l'étape suivante en un appel : l'étape,
#                                                le texte utile de son step, le prompt de lancement rempli de chaque
#                                                agent (racine, chemins, prénom), la commande qui la clôt (« clôture »),
#                                                les entrées ; --after : au rapport d'un agent, attend que le hook de son
#                                                gate ait joué, et, gate rouge, que l'agent renvoyé au travail ait un
#                                                verdict (exit 4 : budget de 540 s épuisé, relance la même commande) ;
#                                                le step n'est réimprimé que si l'étape a changé (--full : toujours)
#   pipeline.sh advance <nom> <étape>            au rapport de l'agent : clôt l'étape puis imprime la suivante comme next.
#                                                Jugée par le hook (contracts_draft, dedup, contracts, test_plan, clean,
#                                                harden, qa) : attend son verdict (+ after-architect en 1c). Jugée par un
#                                                verdict (spec_contracts, test_plan_review, dedup_clean, review) ou un
#                                                point d'étape (cadrage, spec) : le vérifie, joue le gauntlet, pass si
#                                                vert ; rouge : exit 1, rien d'écrit
#   pipeline.sh status <nom>                     tableau d'état (commande /feature <nom> status)
#   pipeline.sh init <nom> --mode M --package P --base B
#   pipeline.sh size <nom> S|M|L "<raison>"      gabarit (reclassement tracé dans size_changes)
#   pipeline.sh pass <nom> <étape>               stages.<étape> = PASSED
#   pipeline.sh join <nom> red|green [--after <moitié>]  étapes 3 et 4 : les deux moitiés vertes → gate complet → stages.<étape>
#                                                --after : attend aussi l'autre moitié et les gates rouges (exit 4 : relance)
#   pipeline.sh skip <nom> <étape> "<raison>"    stages.<étape> = SKIPPED (gabarit)
#   pipeline.sh gate <nom> <point> [k=v ...]     human_gates.<point> = {at, by: user, k: v…}
#   pipeline.sh loop <nom> <boucle>              loops.<boucle> += 1 ; exit 3 au-delà du plafond
#   pipeline.sh debt <nom> <source> <fichier> "<problème>" [--line N]
#   pipeline.sh accept <nom> <étape> "<raison>"  trace une acceptation du dev (evidence)
#   pipeline.sh extra <nom> [glob…]               zones d'écriture hors package pour cette feature (pipeline.json →
#                                                writes_extra) ; glob entre guillemets ; sans glob, liste projet + feature
#   pipeline.sh set <nom> <clé> <json>           liste fermée, valeur validée : package, mode (create|extend),
#                                                graphify_graph, polish {retained:[P<n>], notes}, pending_writes,
#                                                red_accept_error / red_accept_green [{file, reason}],
#                                                hardening {tests_added} / hardening.tests_added (gauntlet) ;
#                                                toute autre clé est refusée
#   pipeline.sh split <nom> add '<json>'         sous-feature d'un epic {name, package, mode, size, depends_on,
#                                                deliverable, tool} → status prévu, ticket/branch/mr/session null
#   pipeline.sh split <nom> status <n|sous> <prévu|en cours|MR ouverte|mergé|abandonné> [--session local_…]
#                                                [--branch <b>] [--mr <url>] [--reason "…" (obligatoire si abandonné)]
#   pipeline.sh split <nom> ticket <n|sous> '<json>'   référence stockée (tracker.md) de la sous-feature
#   pipeline.sh split <nom> depends <n|sous> '<json>'  ses dépendances (noms du découpage, sans cycle)
#   pipeline.sh suggestion <nom> <id> applied|skipped|debt ["<nuance du dev>"]
#   pipeline.sh suspect <nom> <fichier> <ligne> "<pourquoi>" --by data|presentation|ivan|hugo
#   pipeline.sh issue <nom> '<json>'             référence stockée du ticket (tracker.md)
#   pipeline.sh outcome <nom> review|tests_review <id> proved|dismissed "<note>"   to_verify tranché
#   pipeline.sh accept-entry <nom> review|dedup|spec_review|tests_review <n>|all "<raison>"
#                                                Thibault accepte une entrée bloquante (n à partir de 1 ; all = toutes
#                                                les ouvertes) : accepted + accepted_reason, tracé dans accepted
#   pipeline.sh watchdog-cron <nom> <id>|none    id du cron du watchdog (CronCreate) ; none : supprimé
#   pipeline.sh pass-base <nom> <SHA>|clear      base de la passe d'un rejeu (stub_check, red_check)
#   pipeline.sh after-architect <nom>            après chaque retour d'Arthur avant l'étape 2 (1c, 1e)
#   pipeline.sh replay <nom> <profil>            gate d'un agent rejoué à la main : réécrit stages.<profil> (PASSED|RED)
#   pipeline.sh hook-verdict <nom> <profil> PASSED|RED|FAILED <n>   verdict du hook de fin d'agent (pipeline-gate.sh
#                                                seulement : PIPELINE_GATE_HOOK=1) ; à la main, c'est replay
#   pipeline.sh reached <nom> <clé>              exit 0 si la feature est à l'étape <clé> ou au-delà (hook de fin)
#   pipeline.sh contracts-files <nom>            recalcule contracts.files (arbre de travail)
#   pipeline.sh commit-contracts <nom> draft|thibault|reedit ["<quoi>"] [fichiers…]
#   pipeline.sh freeze <nom>                     gel des tests (3b)
#   pipeline.sh refreeze <nom> <cause> <étape>   re-gel (cause : hygiene|technique|contrat|spec|interne)
#   pipeline.sh devices <nom> [ios|android fresh|prepared|reuse [--state "…"] [--device X] | ios|android prepared-done]
#                                                preflight QA : appareil de Quentin (pipeline.json → qa_devices)
#                                                reuse --device : serial en ligne, ou nom d'AVD (son instance déjà
#                                                démarrée est reprise, sinon le gate la démarre)
#   pipeline.sh qa-app <nom> [android [--build "…"] [--apk P] [--app-id ID] [--app-dir D] [--avd AVD] [--flows D] | clear]
#                                                app jouée par le gate qa quand le package n'est pas dans l'app de la
#                                                config (projet à deux apps) : pipeline.json → qa_app, lu avant
#                                                android.* et app_dir ; --flows remplace <package>/maestro
#   pipeline.sh watchdog <nom> [--json] [--notify|--session]  feature bloquée ? done|working|waiting_thibault|stalled|idle
#   pipeline.sh ask <nom> "<question>"          ce qu'on attend de Thibault, posé avant la question ("" efface ; gate efface)
#   pipeline.sh recap <nom> <fichier.json>       résumé « Reprendre le fil » du panneau (goal, decided ≤5, open ≤3,
#                                                aside ≤3, une ligne de 80 caractères au plus) ; refusé hors schéma
exec python3 "$(dirname "${BASH_SOURCE[0]}")/pipeline/pipeline.py" "$@"
