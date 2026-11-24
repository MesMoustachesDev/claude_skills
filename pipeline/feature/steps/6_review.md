### 6. Revue — Romain (`feature-reviewer`)

D'abord les scripts : `~/.claude/scripts/gauntlet.sh maintain <nom>` (dépendances inter-features
justifiées, santé des paquets tiers, design system, l10n, code mort, périmètre, secrets…). Son
verdict n'arrête rien ici : le log est une **entrée** de Romain, qui transforme chaque échec en finding.

Prompt : nom, `spec.md`, package, **deux bases** — la merge-base avec `base_branch` (le périmètre :
tout ce que la feature a écrit, contrats, scaffold et code ; c'est contre elle que se décide
suggestion ou dette) et `tests_freeze_sha` (ce qu'Ivan et Nina ont écrit depuis le gel) — `tests.md`,
`.claude/features/<nom>/.gauntlet/last_maintain.log`, `.claude/features/<nom>/dedup.md`,
`.claude/rules/pr_rules.md` si présent, `.claude/rules/create_feature_rules.md`,
`.claude/rules/create_screen_rules.md` si présent,
`~/.claude/commands/reviewPR.md`, `contracts.sha` et `contracts.files` (les contrats de Thibault : la référence), `archi.json`
(les C<n> pour la visite guidée). Romain écrit aussi `review.json → tour`, la visite guidée (8b).
Au retour, `pipeline.sh advance <nom> review` : il joue `review_verdict` (le hook de l'agent n'a vérifié que le
format — un reviewer qui trouve des critiques doit pouvoir rendre la main) :
- vert → il fait `pass` et imprime l'étape suivante (les suggestions). Montre **tout de suite** au dev chaque entrée de
  `review.json → suggestions` au format de `~/.claude/pipeline/suggestions.md` (problème, pourquoi,
  cause, si on ne fait rien, correctif, pour / contre, effort), puis le choix en `AskUserQuestion`
  multiSelect décrit dans ce fichier. Note chaque choix : `pipeline.sh suggestion <nom> <id> applied|skipped
  "<nuance du dev>"` (→ `suggestions.<id>`), puis
  `pipeline.sh gate <nom> suggestions` (aussi quand il n'y avait aucune suggestion à montrer). Les retenues repartent à
  Ivan (bloc complet + nuance) puis à Nina, avant Hugo ; les autres vont, avec leur bloc, en
  « Suggestions non appliquées » dans l'evidence. Une suggestion déjà tranchée (même fichier, même
  problème) qui revient dans une revue suivante ne se repose pas.
- rouge (exit 1, rien d'écrit) → **boucle** : `pipeline.sh loop <nom> review`. Code 0 : relance **Ivan** (prompt : la liste
  `critical` avec `fix`, plus le contexte habituel), puis le **cleaner**, puis un **Romain neuf** (ADR 0022),
  jamais un `SendMessage` : même prompt, plus sa revue d'avant `review.json`, `outcome` compris (`pipeline.sh next`
  l'ajoute) ; aucun récit de ce qu'Ivan ou Nina ont corrigé.
  Code 3 (plafond dépassé) : point imprévu avec la liste des critiques persistantes.
- `review.json → debt` (problèmes du code préexistant, hors des lignes de la feature) : ajoute
  chaque entrée par `pipeline.sh debt <nom> review <fichier> "<problème>" [--line <n>]`, **sans la montrer
  au dev** ni la poser en question ; elle sort dans l'evidence sous « Dette existante ». Une
  suggestion qui porte sur du code préexistant (hors du diff depuis la merge-base) est traitée de
  même : pas présentée, ajoutée à `debt`, et notée `pipeline.sh suggestion <nom> <id> debt` (la visite et l'evidence ne la montrent pas comme « à trancher » ni « non appliquée »).
- `review.json → missing_tests` ne déclenche jamais de boucle ni de re-gel : la liste va à Hugo (7),
  qui ajoute ces tests en fichiers nouveaux.
- `review.json → to_verify` (ADR 0002) : ce que Romain soupçonne sans l'avoir prouvé en lisant le code ou
  en rejouant un test existant ; il n'écrit pas de probe. `owner: "implementer"` : bloque le verdict comme
  une critique et part à **Ivan** dans la même relance (`claim`, `how`) ; il la prouve par un probe
  `zz_probe_*` ou l'écarte, et la corrige si elle est prouvée. `owner: "hardener"` : ne bloque pas, part à
  **Hugo** (7) avec `missing_tests`. Au rapport de l'agent, note l'entrée : `pipeline.sh outcome <nom> review <id>
  proved|dismissed "<sa preuve en une ligne>"` : le Romain neuf de la passe suivante la lit dans sa revue
  d'avant, et une entrée écartée ne revient pas sans fait nouveau. Tout écarté et aucune
  critique → `pipeline.sh advance <nom> review` (rejoue `review_verdict`), vert, sans relancer Nina ni Romain. Les
  `outcome` sortent dans l'evidence avec les critiques résolues.

**Gabarit S :** identique (critiques, suggestions, boucle vers Ivan). Les `missing_tests` vont à
Hugo, et c'est ce qui le fait lancer même sans logique à muter (voir 7). **En L :** n'a pas lieu.

