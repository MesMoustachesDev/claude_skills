# 0021 — Dans la boucle de revue de /fix, Bastien est relancé neuf, pas repris

Statut : annulée (2026-12-07), acceptée le 2026-11-20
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

## Annulation du 2026-12-07

Rétro 2026-W49, suivi de ce changement : sur 32 /fix depuis, le coût moyen par run passe de 21,8 M à 29,9 M
d'unités au lieu de baisser. Bastien pèse 16,4 M par run la semaine 49 contre 12,0 M avant, avec 2,5 lancements
par run contre 1,5 : chaque Bastien neuf relit le code qu'il connaissait déjà. Décision de Thibault : on revient à
la reprise par `SendMessage` dans la boucle de revue. Victor reste neuf à chaque passe (ADR 0022, inchangée).
Métrique suivie : `units_per_run` de /fix.

