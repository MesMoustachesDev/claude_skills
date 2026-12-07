# 0022 — Chaque nouvelle passe d'un relecteur est un agent neuf, qui reçoit sa revue d'avant

Statut : acceptée (2026-11-24)
Où elle vit : `pipeline/conduite.md` (« Chaque nouvelle passe d'un relecteur est un agent neuf »),
`commands/fix.md` et `commands/feature.md` (« Contexte vierge »), `pipeline/fix/steps/3_revue.md`,
`pipeline/feature/steps/1_spec.md`, `1c_contracts_draft.md`, `1f_spec_contracts.md`, `3_tests.md`,
`6_review.md`, `agents/fix-reviewer.md`, `agents/feature-reviewer.md`, `agents/feature-test-reviewer.md`,
`agents/feature-spec-critic.md` ; `scripts/pipeline/pipeline.py` (`previous_review` : `pipeline.sh next` met la
revue d'avant dans le prompt), testé par `scripts/gauntlet/tests/test_pipeline_next.sh` ; `scripts/fix/fix.py`
(`agent` n'enregistre plus l'id de Victor), testé par `test_fix_state.sh`.

## Contexte

Les consignes disaient « contexte vierge », mais rien n'interdisait de reprendre un relecteur. Sur les
transcripts des 30 derniers jours (appels `SendMessage` par type d'agent), les passes 2 et suivantes
reprenaient le même relecteur en lui racontant ce qui avait été corrigé : Victor 91 fois sur 31 /fix,
Gaëlle 17 fois sur 8 /feature, Camille 12 fois sur 7, Romain 6 fois sur 3. Un relecteur repris relit avec
le récit de l'implémenteur en tête, et juge la correction à travers ce récit plutôt que sur les fichiers.

Décision de Thibault (2026-11-24) : « C'était pour les relecteur, que chaque nouvelle relecture soit faite
avec un context neuf » ; à la passe suivante, le relecteur neuf reçoit « sa revue d'avant ».

## Décision

Victor (`fix-reviewer`), Romain (`feature-reviewer`), Gaëlle (`feature-test-reviewer`) et Camille
(`feature-spec-critic`) ne sont jamais repris par `SendMessage`. Toute passe après la première lance un
agent neuf, sans la conversation ni le récit de ce qui a été corrigé. Son prompt est celui de la première
passe, plus les chemins : le code ou la spec d'aujourd'hui, et sa revue d'avant (`review.json`,
`tests_review.json` ; pour Camille, son `spec_review.json` d'avant, `spec.diff` et « mode ciblé »). Il
vérifie lui-même chaque critique sur l'état d'aujourd'hui, puis relit le reste (Camille : ce que le diff
touche, son mode ciblé gardé).

La revue d'avant est le verdict tel qu'il est à la relance, pas la copie de `history/` faite par `loop` :
les `outcome` des `to_verify` et les acceptations de Thibault y sont notés après la copie, et le relecteur
neuf en a besoin pour ne pas rouvrir ce qui est tranché. Il le lit avant d'écrire le sien, qui le remplace ;
la copie de `history/` reste celle que lit learn.

Tenu par : la consigne commune de `conduite.md` et celle de chaque step ; dans /feature, `pipeline.sh next`
ajoute la ligne `revue d'avant : <chemin>` au prompt du relecteur dès que la boucle qui compte ses passes
(`loops.spec`, `test_plan`, `tests`, `review`) dépasse 0 ; dans /fix, `fix.py agent` refuse le rôle `reviewer` (son id ne servait
qu'à reprendre Victor) ; dans chaque fichier d'agent, la marche à suivre
avec une revue d'avant.

## Conséquences

Chaque passe relit les fichiers depuis zéro (quelques dizaines de k tokens) au lieu de traîner
l'historique d'une passe à l'autre. Le risque : une nuance de la passe d'avant qui n'est pas dans le
verdict. Si elle manque, c'est le verdict qu'il faut compléter, pas un récit à joindre. À suivre par la
retro : nombre de boucles par run (`loops`) et critiques qui reviennent d'une passe à l'autre.

## Hors champ

Les autres agents. Fanny et Bastien gardent leurs reprises par `SendMessage`, déjà décidées
(`commands/fix.md` ; l'ADR 0021, qui relançait Bastien neuf en revue, est annulée depuis 2026-12-07). Les reviewers propres à un projet, lancés en parallèle de Victor, ne sont
pas concernés.
