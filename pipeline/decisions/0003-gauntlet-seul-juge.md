# 0003 — Le gauntlet est le seul juge d'une étape

Statut : acceptée (2026-11-05, reprise du pipeline existant depuis 2026-09-25), amendée le 2026-11-10
(trous du gauntlet, plus bas), le 2026-11-17 (checks d'avertissement, plus bas), le 2026-11-19 (verrou de l'état)
et le 2026-11-19 (`fix.json` écrit par script, plus bas), le 2026-11-20 (verdict du hook par script, puis garde de l'état,
puis trous communs à `/feature` et `/fix`, puis sous-commandes typées de `pipeline.sh`), le 2026-11-23 (`advance` :
le verdict joué par le script avant `pass` ; puis le hook de Romain écrit `review_report`, plus `review`), le 2026-12-07 (`/fix` : le lint dès le gate red)
Où elle vit : `scripts/gauntlet.sh` et `scripts/gauntlet/` (profils, checks) · `hooks/pipeline-gate.sh`
(gate de fin d'agent) · `scripts/pipeline.sh` (seul à écrire `pipeline.json`, par des sous-commandes typées et un
`set` à liste fermée, et les `accepted` / `outcome` des rapports d'agent ; sous le verrou de
`scripts/statefile.py`, comme `review.py`, `fix/steps.py` et `learn.py` ; les deux gates par `hook-verdict`,
via `gate_run` de `hooks/lib.sh`) · `scripts/fix/fix.py` (seul à écrire `fix.json`, `hooks/fix-gate.sh` par
son `hook-verdict`) · `hooks/state-guard.sh` (refuse l'écriture de l'état à la main) · `pipeline/conduite.md`
(« Le script décide, pas l'agent, pas toi »)

## Contexte

Un agent qui dit « tous les tests passent » peut se tromper : il n'a pas rejoué la suite, il a lu un
vieux log, ou il a fini sur un gate rouge. L'orchestrateur, lui, a tendance à croire le rapport.
Une étape validée sur parole laisse passer ce que personne n'a vérifié.

## Décision

- Une étape est passée quand `pipeline.json → stages.<profil>` vaut `PASSED`, écrit par le gauntlet
  lancé depuis le hook de fin de l'agent. Ni le rapport de l'agent ni l'avis de l'orchestrateur ne
  comptent.
- Chaque profil (`contracts`, `red`, `green`, `clean`, `review_verdict`, `harden`, `qa`…) est un
  ensemble de checks déterministes : compilation, analyse, suite, gel, périmètre, dépendances,
  règles d'architecture (`error_handling`), hygiène des tests, mutation.
- `pipeline.json` ne s'écrit que par `pipeline.sh`, jamais à la main.
- Ce qu'un modèle juge (Camille, Gaëlle, Denis, Romain) sort en JSON, et c'est un script
  (`*_verdict`) qui en tire le verdict.

## Conséquences

- Un agent est renvoyé au travail tant que son gate est rouge, jusqu'à 5 tentatives, puis Thibault
  tranche. Une étape `FAILED` n'est jamais rejouée en silence.
- Chaque règle importante doit être un check, sinon elle n'est pas tenue. Une règle qui n'est
  qu'une consigne d'agent est une règle faible.
- Le gauntlet a ses bugs (périmètre trop large, dette existante). Ils se corrigent dans le gauntlet,
  jamais en passant outre.

## Hors champ

- Les points d'étape de Thibault (cadrage, contrats, spec, tests, suggestions, visite) : ils jugent
  ce qu'un script ne peut pas juger, et le gauntlet ne les remplace pas.
- `accept <étape> "<raison>"` : Thibault peut accepter un verdict d'agent, avec une raison qui sort
  dans l'evidence. C'est lui qui le fait, jamais l'orchestrateur.

## Amendement du 2026-11-10 : les trous du gauntlet

Des règles d'`answers.md` laissaient l'orchestrateur accepter un gate rouge sans demander (couverture,
`stub_check`, `red_check`, `metrics`), alors que cette ADR réserve l'acceptation à Thibault. Désormais :

- une telle règle porte la mention « trou du gauntlet » et nomme un cas exact. L'orchestrateur
  l'applique citée dans l'evidence ; hors de ce cas exact, c'est une question ;
- c'est une dette du gauntlet, pas une façon de faire : elle disparaît quand un check sait reconnaître
  le cas. Une nouvelle règle de ce genre ne s'ajoute qu'avec la piste du check qui la remplacera ;
- `metrics` est le premier fermé : le check mesure la fonction à la merge-base et ne laisse passer, en
  dette signalée, que celle qui était déjà hors seuil et n'a pas empiré (`metrics_ratchet`).
  `metrics_accepted` reste pour une acceptation de Thibault.

## Amendement du 2026-11-17 : les checks d'avertissement

Une faille que la revue relève plusieurs fois mais qu'un script ne reconnaît qu'à peu près (motif de code,
pas preuve) devient un check d'avertissement : il sort en `[WARN] fichier:ligne` et rend toujours vert. Il ne
change aucun verdict ; il met le cas sous les yeux du reviewer, qui tranche. Premier du genre :
`server_fetch_redirect` (`scripts/gauntlet/checks_security.sh`, `fix_gauntlet.sh`), dans les profils `green`
de `/feature` et `/fix` : `fetch()` serveur sur une URL non constante qui suit les redirections (SSRF).
Comme tout check, il sort en `[N/A]` quand il n'a rien à lire (aucun fichier JS/TS), jamais en vert.

## Amendement du 2026-11-19 : `fix.json` écrit par script

« Seul à écrire » couvrait `pipeline.json`, pas `fix.json` : `commands/fix.md` demandait à l'orchestrateur d'écrire
l'état du fix à la main, en 19 passages (gabarit de création, `phase`, `freeze_sha`, `refreezes`, `human_gates`,
`loops.review += 1` compté par le modèle, copie de `review.json` dans `history/`), et `stages.review = PASSED`
était un verdict de gate écrit par le modèle lui-même. Désormais :

- `fix.json` ne s'écrit que par `scripts/fix/fix.py` (l'orchestrateur) et `hooks/fix-gate.sh` (`stages`,
  `attempts`), sous le verrou de `statefile.py`. Jamais d'`Edit` ni de `Write`.
- `fix.py` réutilise les commandes de `pipeline.py` (`gate`, `loop` et son archive `history/`, `debt`, `accept`,
  `ask`, `recap`, `set`, le re-gel, l'attente des hooks) par la classe `Fix` de `fix/steps.py`, une
  `pipeline.Ctx` sur `fix.json`. Il ajoute ce qui est propre au fix : `init`, `agent`, `phase`, `freeze`,
  `refreeze` (causes du fix), `arbitrate`, `deviation`, `review-pass`.
- Un verdict de gate ne s'écrit que par un script : `red` et `green` par le hook, `review` par
  `fix.py review-pass`, qui joue `fix_gauntlet.sh review_verdict`. `fix.py pass` et `skip` refusent ces clés.
- `set` n'accepte qu'une liste fermée (`suggestions.<id>` avec une décision bornée, `issue`, `watchdog_cron`) :
  le modèle donne la valeur, le script la décode et refuse ce qui sort du schéma.

## Amendement du 2026-11-20 : le verdict du hook passe par le script

Les gates de fin d'agent écrivaient `stages.<profil>` et `attempts.<profil>` par un filtre jq passé à
`statefile.py jq` : la forme de l'état et les valeurs permises vivaient dans deux hooks shell, hors des scripts
« seuls à écrire ». Désormais `pipeline-gate.sh` appelle `pipeline.sh hook-verdict <nom> <profil>
PASSED|RED|FAILED <tentatives>` et `fix-gate.sh` `fix.py hook-verdict` (même code, `pipeline.hook_verdict`) :
profil dans la liste des gates de fin d'agent, statut et tentatives bornés, écriture sous le verrou de
`statefile.py`. La commande refuse de tourner hors d'un hook (`PIPELINE_GATE_HOOK=1`, posé par `gate_run` de
`hooks/lib.sh`) : un gate rejoué à la main s'écrit par `pipeline.sh replay` (feature) ou `fix.py review-pass`.
`state_set` de `fix/lib.sh` est retiré.


## Amendement du 2026-11-20 : un hook refuse l'écriture de l'état à la main

« Jamais à la main » n'était qu'une consigne : rien ne refusait à l'orchestrateur un `Edit` de `pipeline.json` ou
un `jq … > fix.json`, et le specifier comme le reproducer avaient le fichier dans leur zone. Désormais
`hooks/state-guard.sh`, PreToolUse de `settings.json` pour toutes les sessions, refuse `Edit`, `Write`,
`MultiEdit` et une écriture par Bash (ce que voit `bash_write_targets.py`) de `.claude/features/<nom>/pipeline.json`
et `.claude/fixes/<nom>/fix.json`, en nommant le script à utiliser ; le refus va au journal du run (ADR 0019).
Les zones du specifier et du reproducer excluent ces fichiers. Les scripts écrivent sans passer par un outil :
le hook ne les voit pas. Une écriture qu'aucune commande ne sait faire se dit à Thibault : on ajoute la commande.

## Amendement du 2026-11-20 : les trous communs à `/feature` et `/fix`

Le gauntlet de `/feature` et celui de `/fix` avaient chacun leur copie de ce qui juge pareil, et chaque copie
avait ses trous :

- la feature ne cherchait pas les logs `[DEBUG_ISSUE]` (seul `no_debug_markers` du fix le faisait) :
  `no_temp_markers` (Flutter et Android) les refuse désormais, comme les marqueurs `TEMP` et les `print` ;
- la boucle de `fix_gauntlet.sh` recopiait `run_checks` sans le temps par check ni le saut des checks coûteux
  après un rapide en échec : `fix_gauntlet.sh` appelle `run_checks` de `scripts/gauntlet/lib.sh`, qui prend son
  en-tête de l'appelant (`RUN_OUT`, `RUN_HEAD`, `RUN_KIND`, `RUN_NAME`) ; le JSON du fix gagne `seconds` et
  `skipped`, ses non applicables `check@package` passent par `RUN_NA`. Aucun check du fix n'est dans
  `EXPENSIVE_CHECKS` aujourd'hui : le saut ne jouera que pour celui qu'on y mettra ;
- « fichiers changés depuis un SHA » avait deux versions qui ne descendaient pas pareil dans les sous-modules :
  `changed_since` de `fix/lib.sh` s'appuie sur `diff_names` et `untracked` du gauntlet. Un sous-module ajouté
  après le SHA donne désormais ses fichiers, et non plus le seul chemin opaque du gitlink ;
- `server_fetch_redirect` était écrit deux fois autour de `fetch_redirect.py` : `fetch_redirect_on <fichiers>`
  (`scripts/gauntlet/lib.sh`), chaque gauntlet ne choisissant que ses fichiers.

Un check qui juge la même chose pour `/feature` et `/fix` vit une fois, dans `scripts/gauntlet/` ; chaque
pipeline ne garde que ce qui lui est propre (son périmètre, ses fichiers, son en-tête).

## Amendement du 2026-11-20 : des sous-commandes typées à la place de `pipeline.sh set`

Côté `/feature` et `/epic`, `pipeline.sh set` écrivait n'importe quelle clé pointée avec n'importe quelle valeur
(325 appels en un mois), et ne savait pas indexer une liste : `set split.0.status …` levait une erreur, si bien que
le modèle réécrivait tout le découpage de l'epic. Les `accepted` et les `outcome` des rapports d'agent
(`review.json`, `dedup.json`, `spec_review.json`, `tests_review.json`) s'éditaient à la main. Désormais, comme pour
`fix.json` :

- chaque écriture courante a sa commande, qui décode la valeur et refuse ce qui sort du schéma, état intact :
  `split add|status|ticket|depends` (ADR 0013, 0014), `suggestion <id> applied|skipped|debt`, `suspect`,
  `issue` (la référence stockée de `tracker.md`), `outcome <rapport> <id> proved|dismissed`, `accept-entry
  <rapport> <n>|all "<raison>"`, `watchdog-cron`, `pass-base <SHA>|clear` ;
- `accept-entry` écrit `accepted` et `accepted_reason` sur l'entrée, sous le verrou, sans toucher aux champs de
  l'agent (le `reason` de Denis reste), et trace l'acceptation dans `pipeline.json → accepted` pour l'evidence.
  Elle reste une décision de Thibault (« Hors champ ») ;
- `set` ne garde qu'une liste fermée de clés rares, chacune avec son schéma (`package`, `mode`, `graphify_graph`,
  `polish`, `pending_writes`, `red_accept_error`, `red_accept_green`, `hardening` / `hardening.tests_added` du gauntlet). Une
  clé qui a sa commande est refusée en la nommant ; toute autre aussi. `fix.py set` garde sa propre liste.

## Amendement du 2026-11-23 : `advance` joue le verdict avant `pass`

Au rapport d'un agent, l'orchestrateur enchaînait `next --after`, le verdict (`gauntlet.sh review_verdict`…), `pass` et
`next` : quatre appels, et `pass` ne vérifiait rien, c'est le modèle qui le posait après avoir lu le verdict. Désormais
`pipeline.sh advance <nom> <étape>` fait les quatre : il attend le hook de l'agent, joue le verdict de l'étape
(`spec_contracts` : `spec_lint` ; `test_plan_review` : `tests_review_verdict` ; `dedup_clean` : `dedup_verdict` ;
`review` : `review_verdict`) ou vérifie le point d'étape (`cadrage`, `spec` : `human_gates` posé par `gate`), et n'écrit
`PASSED` que si tout est vert ; rouge, il sort en 1 sans rien écrire. Une étape que le hook de l'agent juge lui-même
(`contracts`, `test_plan`, `clean`, `harden`, `qa`, `dedup`, le brouillon de 1c) : `advance` attend ce verdict et
n'écrit rien. Il refuse une étape que la feature n'a pas atteinte. `pass` reste pour les cas que l'étape décrit sans
verdict (1d sans candidat, evidence). `next` donne aussi, en un appel, le texte de l'étape, le prompt de lancement
rempli et cette commande de clôture (point 17 du plan de refacto).

## Amendement du 2026-11-23 : le hook de Romain n'écrit plus `stages.review`

Le hook de fin de Romain (`feature-reviewer`) jouait le profil `review`, qui ne vérifie que le format de
`review.json`, et écrivait donc `stages.review = PASSED` même avec une critique ouverte : `next` passait aux
suggestions alors que `review_verdict` était rouge. Seul `advance review` jouait le verdict, sur la même clé. Désormais
le hook joue `review_report` et écrit `stages.review_report`, comme `fix-gate.sh` pour Victor ; `stages.review` ne
s'écrit que par `advance <nom> review`, qui attend `review_report = PASSED`, joue `review_verdict` et ne passe que
vert. L'orchestrateur ne change rien : au rapport de Romain, `advance review`, rouge → la boucle de l'étape 6.
Test : `scripts/gauntlet/tests/test_hook_review_verdict.sh`.

## Amendement du 2026-12-07 : `/fix`, le lint joue dès le gate red

Le profil `red` de `fix_gauntlet.sh` joue aussi `lint`. Jusque-là le gate green était le premier à lancer
`lint_cmd` : une commande vide ou fausse (tâche Gradle absente d'un projet KMP) se corrigeait après le gel, par un
regel qui ne touchait que `repro.json`. Rétro 2026-W49 : 5 des 29 regels des /fix de la semaine, sur 5 runs. Le
lint tourne sur le code pas encore corrigé : une dette de lint préexistante se règle aussi avant le gel.

