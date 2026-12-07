# 0004 — Chaque étape laisse ses preuves, l'evidence les rassemble

Statut : acceptée (2026-11-05, reprise du pipeline existant depuis 2026-09-25), amendée le 2026-11-19 (cockpit retiré), le 2026-12-07 (config du projet gardée sur la branche)
Où elle vit : `.claude/features/<nom>/` (artefacts par étape, `.gauntlet/last_<profil>.log`,
`history/`) · `scripts/gauntlet.sh report` · `pipeline/feature/steps/9_evidence.md` · `scripts/mr.py` · `mods/pipeline-view`, `mods/pipeline-band`

## Contexte

Thibault suit le pipeline par intermittence et ne relit pas tout le code. Sans traces, il ne peut
pas savoir ce qui a été vérifié, par qui, ni ce qui a été tranché sans lui. Une session qui reprend
une feature n'a pas non plus l'historique de la précédente.

## Décision

- Chaque étape écrit ses artefacts dans `.claude/features/<nom>/` : `cadrage.md`, `spec.md`,
  `archi.json`, `tests.md`, les `*_review.json`, `dedup.json`, `review.json`, `mutants.md`, `qa.md`,
  le log de chaque gate. `pipeline.sh loop` archive chaque verdict de boucle dans `history/`.
- Chaque point d'étape commence par un rapport régénéré (`gauntlet.sh report`), cité par un lien
  vers `report.html` dans la session.
- Amendement (2026-11-19) : **le cockpit de /feature et /fix est retiré** (page Artifact par feature et
  par fix, leurs cartes dans l'accueil, envois `ArtifactData`). Celui de /reviewPR reste
  (`pipeline/review/cockpit.md`). Thibault ne s'en servait plus pour /feature et /fix : il les suit dans les
  mods pipeline-view et pipeline-band, qui lisent l'étape (`pipeline.sh next --json`,
  `fix/steps.py next --json`), ce qui l'attend (`waiting`, posé par `ask`) et les documents à lire.
  Les appels qui tenaient la page à jour coûtaient environ 1 600 tours d'orchestrateur par mois.
  Le point d'étape se pose dans la session ; `SendUserFile` ne sert plus qu'aux captures.
- À la fin, `evidence.md` rassemble tout : contrats, arbre du changement, visite guidée, étapes
  sautées, re-gels et leur cause, suggestions non appliquées, dette existante, acceptations,
  mutants, captures QA, impact graphify. C'est la page que Thibault lit à la place du code.
  La MR a sa propre description (`mr.md`).
- Amendement (2026-12-07) : **les fichiers du run quittent la branche, pas la config du projet.**
  `mr.py untrack` retire en un commit le dossier du run (`.claude/features/<nom>/`, `.claude/fixes/<nom>/`,
  dont `repro.json` et `diagnosis.md` commités au gel) et ramène `.claude/rules/` à la base (`archive` les
  recopie dans le checkout principal). La config du projet, `.claude/pipeline/**`, changée par un commit du
  run, reste sur la branche et la sortie la liste (« gardés : … ») ; `mr.py check` l'accepte dans le diff.
  Avant, `untrack` ramenait tout `.claude/` à la base : des clés ajoutées exprès au
  `feature_pipeline.md` pendant un /feature ont disparu à la fusion et ont dû être remises à la main.
  Repro : `scripts/gauntlet/tests/test_mr_untrack.sh`.

## Conséquences

- Une feature se reprend depuis `pipeline.json` et ses artefacts, sans le contexte de la session.
- `learn.py` (9b) lit les verdicts archivés pour proposer des règles quand un problème revient.
- Le dossier de feature grossit, et il fait partie de ce qui se commite avec la feature.

## Hors champ

- Les transcripts des sessions et des agents : ils restent dans `~/.claude/projects/`, l'evidence
  ne les cite pas.
- En L (epic), la feature mère s'arrête après le cadrage et n'a pas d'evidence ; chaque
  sous-feature a la sienne.
