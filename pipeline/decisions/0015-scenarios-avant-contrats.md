# 0015 — Les scénarios Gherkin s'écrivent avant les contrats, et les contrats en sortent

Statut : acceptée (2026-11-12), amendée le 2026-11-16 (tests cassés par le brouillon, plus bas) et le
2026-11-23 (étapes 1 et 1b sans le package, mode create)
Où elle vit : `scripts/pipeline/pipeline.py` (`ORDER`, `state_of`, `after-architect`, `reached`, `replay`,
`compute_contract_files`) ·
`scripts/gauntlet.sh` et `tests_to_realign` (`scripts/gauntlet/lib.sh`) · `PRE_SCAFFOLD_TARGETS` (`scripts/gauntlet/lib.sh`) ·
`hooks/pipeline-gate.sh` · `hooks/pipeline-restrict-writes.sh` (zones avant le scaffold) · `pipeline/feature/steps/1_spec.md`,
`1c_contracts_draft.md`, `1d_dedup.md`, `1e_contracts.md`, `1f_spec_contracts.md` · `commands/feature.md`
(tableau des étapes) · `agents/feature-specifier.md` · `agents/feature-architect.md` ·
`agents/feature-spec-critic.md` · `scripts/gauntlet/spec_lint.py` et `checks_review.sh` (phase
`scenarios`) · `mods/pipeline-view` (scénarios montrés avant le premier `.feature`)

## Contexte

Jusqu'ici : cadrage (C<n> + séquences) → 0c brouillon de contrats (Arthur) → 0d roue réinventée → 0e
contrats de Thibault → 1 spec (Sophie, écrite **à partir des contrats**) → 1b critique → 2 complétion.
Aucune ADR ne justifiait cet ordre ; il venait de l'idée que la spec décrit des contrats déjà écrits.

C'est l'inverse du BDD outside-in, où les scénarios Given/When/Then viennent d'abord et où les interfaces
en sortent. Le coût est réel : sur une sous-feature d'écriture d'un plan d'entraînement, on a débattu de
la forme d'un objet de mise à jour, d'un identifiant de séance et d'une erreur « introuvable » sur des
signatures, là où un scénario aurait posé la question directement (« que doit renvoyer le modèle pour
garder les séances déjà cochées ? »). Une signature répond à une question que personne n'a encore posée ;
un scénario la pose.

## Décision

Nouvel ordre :

| Étape | Qui | Ce qui en sort |
|---|---|---|
| 0b cadrage | Sophie + Thibault | C<n>, séquences, décisions techniques |
| 1 scénarios | Sophie | `spec.md` : §4 Gherkin, §6 données, §7 erreurs, §8, §9 ; **§5 vide** (« après les contrats ») |
| 1b critique + point d'étape « scénarios » | Camille, puis Thibault | `hg.spec` |
| 1c brouillon de contrats | Arthur | stubs **tirés des scénarios** : chaque When devient un appel, chaque Then un état ou un retour, chaque erreur de §7 une valeur d'erreur, chaque clé citée par §4 une entrée du fichier de clés |
| 1d roue réinventée | Denis | inchangé (ex-0d) |
| 1e contrats de Thibault | Thibault | `hg.contracts` (ex-0e) |
| 1f §5 de la spec | Sophie | §5 renvoie aux symboles des contrats ; `spec_lint` complet |
| 1g ticket | toi | ex-1c |
| 2 complétion | Arthur | inchangé |

- **`spec_lint` a deux phases**, choisies par le gauntlet d'après `pipeline.json` : sans
  `human_gates.contracts`, phase `scenarios` (pas de vérification des symboles de §5, des `Classe.membre`
  ni des clés : ils n'existent pas encore, et les clés citées par §4 sont l'entrée d'Arthur) ; avec, phase
  complète, comme avant.
- **Un contrat qui ne permet pas un scénario validé** est signalé par Arthur (brouillon) ou par Sophie
  (1f) ; Thibault tranche : il change son contrat, ou le scénario change (relance de Sophie, puis 1b en
  mode ciblé).
- **Reprise des features en cours** (`ORDER` et `state_of`) : une feature dont la spec a été validée
  **après** ses contrats (ordre d'avant) saute 1f, sa §5 est déjà écrite ; une feature arrêtée entre 0c et
  1 de l'ancien ordre passe d'abord par 1 (les scénarios), le brouillon déjà commité restant en place.
- Le panneau Pipeline montre les C<n> du cadrage, puis la §4 de la spec, tant qu'aucun `.feature` n'est
  dans le code.

## Conséquences

- Les questions produit se posent sur des scénarios, en français, avant toute signature ; Arthur part
  d'une liste d'appels et d'états au lieu d'une page blanche.
- Un aller-retour de plus de Sophie (1f), court : §5 seule, contre la spec déjà validée.
- Un point d'étape « scénarios » sans code à côté : Thibault juge le comportement, pas encore la forme.

## Hors champ

- Le gabarit L (découpé au cadrage) : chaque sous-feature suit le nouvel ordre.
- `/fix` : pas de contrats ni de spec, inchangé.

## Amendement du 2026-11-16 : un test cassé par le brouillon est à Théo

Vécu sur une sous-feature Android : Arthur ajoute une méthode à une interface qu'un fake de test implémente.
Le fake ne compile plus, Arthur ne peut pas y toucher (les tests sont à Théo), le gate `contracts` reste rouge
sur `analyze` et `pipeline.sh next --after contracts` attend 540 s un agent qui ne s'en sortira pas. Théo,
lancé en 1e pour réaligner le fake, jouait à son arrêt le gate `red` et écrivait `stages.red` avant l'étape 3.

- **Avant `hg.contracts`** (1c, 1e), le gate `contracts` ne retient pas Arthur pour des erreurs de compilation
  qui sont **toutes** dans les dossiers de test du langage : `analyze` les liste dans
  `.gauntlet/tests_to_realign.txt` et passe ; `after-architect` les nomme, l'orchestrateur lance Théo en
  background. Une erreur dans le code, ou n'importe laquelle après `hg.contracts`, bloque comme avant.
- **Théo avant l'étape 3** (`pipeline.sh reached <nom> red` faux) : son hook joue `analyze` (tout compile,
  tests compris), le renvoie au travail tant que c'est rouge, et n'écrit rien dans `pipeline.json`.
- **Un gate rejoué à la main** après le dernier arrêt d'un agent réécrit son stage par
  `pipeline.sh replay <nom> <profil>` (le gauntlet juge toujours, ADR 0003) ; sans lui, le RED du hook
  restait jusqu'au tour suivant de l'agent.

## Amendement du 2026-11-23 : les étapes 1 et 1b tournent sans le package

Scénarios d'abord veut dire qu'en mode create le package n'existe pas encore quand Sophie et Camille travaillent :
Arthur le crée en 1c. Vécu sur un run : `gauntlet.sh spec_lint` et `spec_review_verdict` s'arrêtaient sur
« [ABORT] package introuvable », le gate de fin de Camille mourait dans `init_project_context`, et le hook
d'écriture lui refusait `spec_review.json` (seuls Sophie et Arthur passaient avant le scaffold). Le run n'a avancé
qu'après un `mkdir` du package à la main.

- **Profils sans package** : `init_project_context <nom> <profil>` laisse passer un package absent en mode create
  pour les profils et checks de `PRE_SCAFFOLD_TARGETS` (`spec_lint`, `spec_review`, `spec_review_report`,
  `spec_review_verdict`), qui ne lisent que `.claude/features/<nom>/` ; `PKG_MISSING=1`. Tout autre profil, et
  tout profil en mode extend, s'arrête comme avant : après 1c, un package absent est une vraie erreur.
  `contracts` n'en est pas : son gate tourne après le scaffold d'Arthur.
- **Écritures avant le scaffold** : Sophie, Camille et Arthur, chacun dans sa zone (ADR 0002 pour Camille :
  `spec_review.md` et `spec_review.json`, rien d'autre). Les agents d'après les contrats restent refusés.
- Test : `scripts/gauntlet/tests/test_create_before_scaffold.sh`. On ne crée jamais le dossier du package à la
  main pour débloquer ces étapes : il fausserait le scaffold d'Arthur.

## Amendement du 2026-11-23 : les contrats posés hors du package sont des contrats

Vécu sur un run en mode create : Arthur pose en 1c une interface de repository, une entité et un use case dans le
`domain/` d'un package partagé, ouvert par `pipeline.sh extra`. `contracts.files` ne les listait pas : seul le
package de la feature était parcouru, et les autres fichiers n'y entraient qu'en mode extend (`contracts.edited`).
Le panneau ne les montrait pas en 1e, et ils n'étaient pas protégés comme contrats de Thibault.

- **`contracts.files`** (`compute_contract_files`) = les fichiers modifiés depuis la merge-base qui suivent les
  `contract_globs` du langage, sous le code du package **et sous celui de chaque package de `writes_extra`**
  (`pipeline.json` et `writes.extra` du projet), pourvu que le fichier soit dans la zone ouverte ; en create comme
  en extend. Plus `contracts.edited` en extend, comme avant.
- Un package d'un autre repo (submodule) sans branche de base : diff depuis `HEAD` (le travail non commité).
- Une feature en cours se recalcule par `pipeline.sh contracts-files <nom>`.
- Test : `scripts/gauntlet/tests/test_contracts_outside_package.sh`.
