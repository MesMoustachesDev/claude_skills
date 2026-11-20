# 0021 — Dans la boucle de revue de /fix, Bastien est relancé neuf, pas repris

Statut : acceptée (2026-11-20)
Où elle vit : `commands/fix.md` (« Contexte vierge, passé par fichiers »), `pipeline/fix/steps/3_revue.md`

## Contexte

`/fix` reprenait Bastien par `SendMessage` pour l'arbitrage et toutes les boucles : son contexte
« vaut cher ». Mesuré par la retro du vendredi (`scripts/retro/retro.py`, semaine 2026-W47, 15 runs
contre 27 les deux semaines d'avant) :
- coût médian d'un /fix : 15,1 M d'unités (W45), 21,5 M (W46), 36,5 M (W47), réparti sur les runs
  (le plus lourd pèse 27 % du total) ;
- Bastien passe de 8,3 M à 19,0 M par run, à nombre de lancements égal ; son contexte moyen par message
  passe de 231k à 350k tokens ;
- 41 boucles de revue sur 15 runs : chaque reprise relit tout l'historique de la reproduction pour écrire
  un test de plus.

Ce qui sert dans ce contexte (le diagnostic) est déjà dans `repro.json` et `diagnosis.md`.

## Décision

Pendant la reproduction (réponse du dev, plan à revoir) et l'arbitrage d'un test contesté, Bastien
reste repris par `SendMessage`. Dans la boucle de revue (`to_verify` à sa charge, second passage pour
`missing_tests`, renvoi après la correction), l'orchestrateur lance un `fix-reproducer` neuf avec
`Racine : <worktree>`, le dossier du fix, `repro.json`, `diagnosis.md`, les tests gelés concernés et la
seule demande. Fanny reste reprise.

## Conséquences

Un Bastien neuf relit les fichiers du fix (quelques dizaines de k tokens) au lieu de traîner 300k+ à
chaque message. Le risque : un détail du diagnostic absent de `diagnosis.md`. S'il manque, c'est
`diagnosis.md` qu'il faut compléter à l'étape 1. À vérifier par la retro : `units_per_run` de /fix et la
part de `fix-reproducer`, sans hausse de `refreezes_per_run` ni de `retries_per_run`.

## Hors champ

L'arbitrage (étape 2) garde le Bastien d'origine. /feature n'est pas concerné.
