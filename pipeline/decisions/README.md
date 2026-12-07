# Décisions du pipeline

Une décision par fichier, numérotée, au format de `0000-gabarit.md`. Elles disent pourquoi le
pipeline (`/feature`, `/fix`, le gauntlet, les agents) est fait comme il est, pour qu'une session
qui le modifie ne défasse pas sans le savoir une règle dont elle ne voit pas la raison.

**Un changement qui revient sur une décision met son ADR à jour dans le même commit** : nouveau
statut (`remplacée par NNNN`, `amendée le <date>`), ou une nouvelle ADR qui la remplace. Une ADR ne
se supprime pas.

| # | Décision | Statut |
|---|---|---|
| [0001](0001-tests-geles-avant-implementation.md) | Les tests sont écrits et gelés avant l'implémentation | amendée par 0009, 0017 ; probes de debug (2026-11-19) |
| [0002](0002-revue-en-lecture-seule.md) | La revue est en lecture seule | amendée (2026-11-19 : « à vérifier ») |
| [0003](0003-gauntlet-seul-juge.md) | Le gauntlet est le seul juge d'une étape | amendée (2026-11-19 : `fix.json` écrit par script) |
| [0004](0004-evidence-par-etape.md) | Chaque étape laisse ses preuves, l'evidence les rassemble | acceptée |
| [0005](0005-pas-d-arret-sans-thibault.md) | Le pipeline ne s'arrête que pour attendre Thibault (watchdog /feature et /fix, attente bloquante) | amendée |
| [0006](0006-doctrine-injectee.md) | La doctrine d'un agent est injectée dans son contexte, pas demandée | remplacée par 0008 |
| [0007](0007-pas-d-ecriture-dans-le-checkout-partage.md) | Personne n'écrit directement dans le checkout principal de ~/.claude | acceptée |
| [0008](0008-doctrine-prechargee.md) | La doctrine est préchargée comme skill, les règles projet viennent de .claude/rules | amendée (2026-11-19 : config des scripts dans .claude/pipeline, règles d'écran sous paths: ; 2026-11-20 : le banc précharge les skills) |
| [0009](0009-liste-des-tests-avant-ecriture.md) | La liste des tests se décide avant d'en écrire un | acceptée |
| [0010](0010-question-qui-se-suffit.md) | Une question à Thibault se pose en AskUserQuestion et se suffit à elle-même | acceptée |
| [0011](0011-un-dossier-par-langage.md) | Ce qui est propre à un langage vit dans son dossier et ne se charge que pour ce langage | amendée (2026-12-04 : variantes, repo mixte, 0024) |
| [0012](0012-revue-sans-effet-sur-l-environnement-partage.md) | Une revue lit la config à la racine du repo, prépare son worktree et n'installe rien sur le simulateur partagé | amendée (2026-11-19) |
| [0013](0013-epic-lance-les-sous-sessions.md) | /epic orchestre les /feature et les /fix et lance lui-même leurs sessions | acceptée |
| [0014](0014-un-epic-a-son-plan.md) | Un epic a son plan dans `.claude/plans/`, écrit avant tout lancement | acceptée |
| [0015](0015-scenarios-avant-contrats.md) | Les scénarios Gherkin s'écrivent avant les contrats, et les contrats en sortent | acceptée, amendée |
| [0016](0016-roles-des-declarations.md) | Chaque déclaration réutilisable porte un rôle d'un vocabulaire fermé, l'index des rôles est lu avant d'écrire | acceptée |
| [0017](0017-pas-d-interpreteur-pour-les-sous-agents.md) | Les sous-agents de /feature et /fix ne lancent pas d'interpréteur avec du code inline | acceptée |
| [0018](0018-serena-en-lecture.md) | Serena donne les références exactes aux agents qui explorent et relisent ; l'implementer et le cleaner écrivent un symbole entier par lui | acceptée, amendée |
| [0019](0019-journal-des-hooks.md) | Chaque décision des hooks s'écrit dans le journal du run, que lit learn | acceptée |
| [0020](0020-orchestrateur-sans-code.md) | L'orchestrateur d'un /feature ou d'un /fix ne lit pas de code : la question part à l'agent de l'étape | acceptée |
| [0021](0021-bastien-neuf-en-boucle-de-revue.md) | Dans la boucle de revue de /fix, Bastien est relancé neuf, pas repris | annulée (2026-12-07) |
| [0022](0022-relecteur-neuf-a-chaque-passe.md) | Chaque nouvelle passe d'un relecteur (Victor, Romain, Gaëlle, Camille) est un agent neuf, qui reçoit sa revue d'avant | acceptée |
| [0023](0023-un-worktree-par-session.md) | Un /feature ou un /fix lancé dans un worktree de session le garde, au lieu d'en créer un second | acceptée |
| [0024](0024-module-kmp-et-repo-mixte.md) | Un module Kotlin Multiplatform est une variante d'Android, et la config d'un repo mixte se règle par langage | acceptée |
