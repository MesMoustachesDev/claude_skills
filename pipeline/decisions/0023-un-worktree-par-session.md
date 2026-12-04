# 0023 — Un /feature ou un /fix lancé dans un worktree de session le garde, au lieu d'en créer un second

Statut : acceptée (2026-12-02), amendée (2026-12-04 : les mods reconnaissent aussi un run à sa branche)
Où elle vit : `scripts/run_worktree.sh`, `pipeline/feature/steps/00_preconditions.md`,
`pipeline/fix/steps/0_preconditions.md`, `scripts/gauntlet/lib.sh` (`hook_worktree_root`),
`hooks/worktree-name.py`, `mods/worktree-diff`, `mods/pipeline-view` (`runWorktree`)

## Contexte

L'app ouvre chaque session dans son propre worktree (`.claude/worktrees/<nom>`, branche `claude/<nom>`).
`/feature` et `/fix` créaient ensuite le leur (`.claude/worktrees/fix-<nom>`, branche `fix/<nom>`) : deux
worktrees par run, dont un vide qui reste après l'archivage. Cas réel (2026-12) : dans un projet, trois fix sur
quatre avaient leur paire `fix-<sujet>-<hex>` (session, vide) et `fix-<nom>` (le fix).
Les noms tirés au hasard (`claude/eloquent-dubinsky-2e9526`) ne disaient pas non plus de quoi parlait la session.

## Décision

`run_worktree.sh <kind> <nom> <base>` décide du worktree du run, sans question :
- la branche `<kind>/<nom>` a un worktree → reprise ;
- la session est dans un worktree de session (branche `claude/*`) → il est adopté : sa branche est renommée
  `<kind>/<nom>`, repartie de `<base>` si elle était vide, son travail gardé sinon ;
- sinon (checkout principal, worktree d'un autre run ou d'une autre branche) → `.claude/worktrees/<kind>-<nom>`
  depuis le checkout principal, comme avant.

Les hooks reconnaissent le worktree d'un run à sa branche (`feature/`, `fix/`), plus au nom de son dossier.

Au premier message d'une session, `hooks/worktree-name.py` renomme la branche `claude/*` d'après ce message
(le suffixe hexadécimal reste). Le dossier garde son nom : c'est le cwd de la session, et l'app en garde le chemin.

## Conséquences

Un seul worktree par run lancé depuis l'app ; l'archivage de la session le supprime. Le dossier d'un run adopté
ne s'appelle pas `<kind>-<nom>` : on lit son chemin dans `git worktree list` (ou `Racine :`), jamais en dur.

Les mods aussi (2026-12-04) : `worktree-diff` liste les runs d'après `git worktree list --porcelain`, toute
branche `feature/*` ou `fix/*` quel que soit le dossier (nom du run `feature-<nom>` / `fix-<nom>`, comme ses
fichiers de suivi) ; `pipeline-view` cherche le worktree d'un `/feature` ou `/fix` repris par sa branche avant
le dossier `.claude/worktrees/<kind>-<nom>`, pour arrêter la reprise d'un run adopté qu'une autre session fait
tourner. `worktree-list` et `pipeline-band` ne filtraient pas par nom de dossier.

## Hors champ

Une session sur une branche qui n'est pas `claude/*` (renommée à la main, autre run) n'est jamais adoptée :
le run part dans son propre worktree. Le hook de nommage ne touche pas une branche qui a des commits ou un upstream.
