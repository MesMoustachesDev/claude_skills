# 0008 — La doctrine d'un agent est préchargée comme skill, les règles projet viennent de .claude/rules

Statut : acceptée (2026-11-05), remplace 0006 ; amendée le 2026-11-06 par 0011 (doctrine d'un langage) ; amendée le
2026-11-19 (config des scripts hors de `.claude/rules/`, règles d'écran sous `paths:`) ; amendée le 2026-11-20
(le banc précharge les skills comme pour un sous-agent ; doctrine commune des agents qui écrivent, moitiés en
« noyau + delta ») ; amendée le 2026-12-03 (modèles de fichiers de `create_feature_rules.md` hors de `rules/`)
Où elle vit : le champ `skills:` des fichiers d'agent · `skills/doctrine-*` (liens vers les fichiers de
`pipeline/` et des templates) · `.claude/rules/` des projets · `scripts/gauntlet/doctor.sh` et
`steps/00_preconditions.md` (règle projet absente) · `pipeline/bench/skills.py` (le banc) · `.claude/pipeline/` des projets et ses lecteurs (`stack.sh`,
`gauntlet/lib.sh`, `pr_gauntlet.sh`, `review.py`, `pipeline.py`…, `commands/deploy_app.md`, `create_mr.md`) ·
frontmatter `paths:` de `stacks/*/templates/create_screen_rules.md` · `stacks/*/templates/create_feature_templates.md`,
`.claude/pipeline/create_feature_templates.md` des projets et ses lecteurs (`pipeline.py`, Arthur, `/create_feature`,
`/feature init` étapes 3 et 4)

## Contexte

L'ADR 0006 injectait la doctrine par un hook `SubagentStart`. Au-delà d'environ 10 Ko, Claude Code range la
sortie d'un hook dans un fichier et n'en met qu'un aperçu dans le contexte : sur 16 types d'agents, 14 ne
recevaient que le début de leurs fichiers (vérifié dans leurs transcripts). Deux mécanismes, eux, chargent
le texte en entier : le champ `skills:` de l'en-tête d'un agent (vérifié sur 26 Ko, dernière ligne citée,
pour un skill comme pour une commande, et pour un skill qui n'est qu'un lien vers un fichier), et les
fichiers de `.claude/rules/` du projet, chargés d'office.

## Décision

- La doctrine du pipeline est préchargée par `skills:` : `create_test` et `debug_issue` (des commandes),
  `doctrine-review-grid`, `doctrine-suggestions`, `doctrine-answers`, `doctrine-spec-template`,
  `doctrine-ecrivain`, `doctrine-implementer`, `doctrine-test-writer` (des liens vers `pipeline/*.md` et le
  template de spec : une seule source).
- Les règles d'un projet (`create_screen_rules.md`, `pr_rules.md`) vivent dans son `.claude/rules/`. Absente,
  le doctor la signale et le preflight demande à Thibault : la créer depuis le template, prendre le template
  tel quel (même copie), ou s'en passer (`rules.none`).
- Une doctrine nouvelle pour un agent s'ajoute à son `skills:`, jamais en « lis X ».
- Sauf la doctrine d'un langage (ADR 0011) : elle vit dans `~/.claude/rules/stacks/<langage>*.md`, chargée
  au premier fichier du langage lu. Les skills d'un langage (`dart-flutter:*`) ne sont plus dans `skills:`
  (un projet Kotlin les recevrait) : la règle du langage les nomme et l'agent les invoque avec `Skill`.
  Le gabarit de spec (`doctrine-spec-template`) reste préchargé, lien vers `stacks/flutter/templates/`.

- **Amendement du 2026-11-19 (décision de Thibault, après mesure).** `.claude/rules/` ne garde que ce que les
  agents doivent avoir en tête. Mesure sur les transcripts du jour : les règles du projet pesaient 8,6 k tokens
  par agent au premier tour dans un projet, 16,8 k dans un autre, dont environ 6 k de fichiers qu'aucun agent
  n'applique :
  - `feature_pipeline.md` (config des scripts), `deploy_app.md` (lu par `/deploy_app`) et `create_mr_rules.md`
    (lu par `/create_mr`, `/fix_mr_comments` et l'evidence) sortent de `.claude/rules/` vers **`.claude/pipeline/`**
    du projet. Pourquoi ce dossier : Claude Code ne le charge pas (il ne lit d'office que `CLAUDE.md`,
    `rules/`, `settings*`, `agents/`, `commands/`, `skills/`) ; il ne croise ni `features/`, ni `fixes/`, ni
    `worktrees/`, ni `plans/` ; il porte le nom de ce qui le lit, le pipeline de `~/.claude`. Un projet qui
    exclut `.claude/*` avec une liste blanche ajoute `!.claude/pipeline/` (`/feature init`, étape 5).
  - Tous les lecteurs regardent `.claude/pipeline/` d'abord, puis **l'ancien `.claude/rules/`** : un projet non
    migré marche comme avant. `/feature init` propose le `git mv`. Les neuf lecteurs du bloc `ini` restent des
    copies séparées (les réunir est un autre changement).
  - `create_screen_rules.md` reste dans `.claude/rules/` mais porte un frontmatter **`paths:`** sur les fichiers
    de présentation (écrans, widgets, vues, thème) : Claude Code ne la charge qu'au premier de ces fichiers
    lu ou écrit, comme la doctrine d'un langage (ADR 0011). Les agents qui en ont besoin la lisent de toute
    façon par leur prompt (Arthur, Ivan, Romain, Quentin, Pauline). Les globs du gabarit sont génériques,
    chaque projet les ajuste à son arbre.
  - Rien d'autre ne bouge : `pr_rules.md`, `create_feature_rules.md`, `build_rules.md`, `roles.md` restent
    chargés d'office ; l'absence de règles projet dans un `/fix` en worktree est une autre question.
    (`create_feature_rules.md` : coupé en deux le 2026-12-03, voir plus bas.)

- **Amendement du 2026-11-20 (décision de Thibault) : le banc reçoit ce que reçoit l'agent.** `claude -p --agent`,
  par lequel le banc lançait l'agent, ne précharge pas `skills:` : absent des 17 passes `green` du 2026-11-19,
  présent dans les vrais sous-agents. Tout avant / après du banc sur une doctrine ne mesurait que le corps du
  prompt.
  - `pipeline/bench/skills.py` construit ce que Claude Code donne à un sous-agent, relevé dans ses transcripts :
    le prompt, puis par skill un bloc `<command-message>…<skill-format>true</skill-format>` et un bloc de corps
    (`Base directory for this skill: <dossier>` puis `SKILL.md` sans frontmatter ; une commande, son corps
    seul ; `$ARGUMENTS` vidé). Comparé octet pour octet aux sous-agents du jour : identique.
  - `replay.py` et `run.py` envoient ces blocs à la suite du prompt dans le même message utilisateur
    (`--input-format stream-json`). Un sous-agent les reçoit en messages séparés, que l'API fusionne avec le
    prompt : mêmes blocs, même ordre. Écarté : passer par l'outil Agent d'une session intermédiaire, qui
    ajoute un modèle qui peut reformuler le prompt et mêle ses tours et ses tokens à ceux de l'agent.
  - Contrôle à chaque passe : la phrase propre de chaque skill (première ligne d'au moins 40 caractères qu'on
    ne trouve ni dans le prompt de l'agent, ni dans celui de la tâche, ni dans les autres skills) doit figurer
    une fois dans le texte des messages utilisateur du transcript. Absente, ou deux fois (un Claude Code qui
    se mettrait à précharger lui aussi) : passe cassée, sans juge. `--dry` fait le même contrôle sur le
    message construit et l'écrit à côté des résultats.
  - Un skill de `skills:` sans fichier (skill intégré à Claude Code, plugin absent) : le banc refuse la passe.

- **Amendement du 2026-11-20 (décision de Thibault, « lance le 11 ») : doctrine commune des agents qui écrivent,
  moitiés en « noyau + delta ».** Le probe était copié dans sept agents, « à vérifier » côté propriétaire dans
  quatre, la gestion d'erreur mot pour mot dans Ivan ; les moitiés d'Ivan et de Théo lisaient le fichier de
  l'agent complet par « lis X » (contraire à la règle ci-dessus), ce qui mettait le probe deux fois dans le
  contexte d'une moitié d'Ivan.
  - `doctrine-ecrivain` (`pipeline/ecrivain.md`) : le probe (0001), pas d'interpréteur (0017), « à vérifier »
    côté propriétaire (0002), la gestion d'erreur. Préchargé par Ivan et ses moitiés, Nina, Hugo, Fanny,
    Bastien. Chaque agent ne garde que son écart : le check de son gate, ce qu'il fait d'une critique prouvée.
  - `doctrine-implementer` (`pipeline/implementer.md`) et `doctrine-test-writer` (`pipeline/test_writer.md`) :
    la méthode d'Ivan et celle de Théo. L'agent complet et chaque moitié les préchargent et ne gardent que
    leur zone, leur gate et leur rapport.
  - Restent dans le corps des agents : « Serena (symboles entiers) » (0018, environ 200 tokens en ligne contre
    1 300 pour précharger `serena.md`), « Éditer un fichier » (porté aussi par des agents qui n'écrivent pas de
    code) et « Le dev, c'est Thibault » (même raison ; il passe dans le noyau pour Ivan et Théo, que leurs
    moitiés lisaient chez l'agent complet).

- **Amendement du 2026-12-03 (décision de Thibault, « couper en deux ») : les modèles de fichiers de
  `create_feature_rules.md` sortent de `rules/`.** Dans un projet, ce fichier pesait 27 Ko (821 lignes), dont
  environ les trois quarts de code à recopier à la création d'un package (« Templates de fichiers », DAO,
  squelettes de tests, « Post-génération »), chargés dans chaque session et chaque agent du projet. Seuls
  Arthur et `/create_feature` s'en servent, et ils lisent déjà le fichier par leur prompt.
  - Écarté : sortir le fichier entier. Théo et ses moitiés, Hugo, le test-planner et Quentin n'ont les
    conventions du projet (couches, type résultat, l10n, imports) que par le chargement d'office ; leur prompt
    ne cite pas le fichier. Les leur rendre par « lis X » irait contre la règle ci-dessus et contre la mesure de
    l'ADR 0006 (lectures sautées). Écarté aussi : un skill de projet préchargé par `skills:`, non vérifié (un
    agent global qui vise un skill propre à un projet ; le banc refuse un skill sans fichier).
  - `.claude/rules/create_feature_rules.md` garde ce que tout agent qui écrit ou relit doit avoir en tête :
    contexte technique, structure du package, questions à poser, conventions, gestion d'erreur, emplacement,
    conventions tranchées, leçons des runs. Il renvoie en une ligne vers les modèles.
  - `.claude/pipeline/create_feature_templates.md` reçoit les modèles de fichiers. Même dossier que la config,
    pour la même raison (Claude Code ne le charge pas). Gabarit : `stacks/<langage>/templates/create_feature_templates.md`.
    En cas d'écart entre un modèle et une règle, la règle l'emporte.
  - Lecteurs : `pipeline.py` donne le chemin à Arthur (brouillon et complétion) quand le fichier existe ;
    Arthur et `/create_feature` le lisent avec `Read`, et à défaut prennent les modèles restés dans
    `create_feature_rules.md` (projet pas encore coupé : il marche comme avant). `/feature init` (étape 3)
    propose la coupe à un projet dont les règles contiennent encore leurs modèles, sur une branche du projet.

## Conséquences

- L'agent a ses règles en entier dès son premier tour, relances comprises, sans dépendre de lui.
- Les skills `doctrine-*` apparaissent aussi dans la liste des skills des autres sessions.
- (2026-11-19) Un agent qui veut la config du projet la lit dans `.claude/pipeline/` ; elle n'est plus dans
  son contexte d'office. Un agent qui conclut sur l'écran sans avoir ouvert de fichier de présentation n'a pas
  `create_screen_rules.md` : son prompt le lui fait lire. Le gain attendu (environ 4 k tokens par agent et par
  étape) reste à mesurer sur un vrai `/feature` après migration des projets.

- (2026-11-20) Un avant / après du banc sur un skill ou une doctrine mesure le texte que l'agent reçoit. Les
  passes d'avant cette date ne se comparent pas à celles d'après : leur agent n'avait pas ses skills.

- (2026-12-03) Le contexte de départ de chaque session et de chaque agent d'un projet coupé perd ses modèles de
  fichiers (environ 20 Ko dans le projet mesuré, soit de l'ordre de 5 k tokens). Le gain reste à mesurer sur un
  vrai `/feature` après la coupe. Un agent autre qu'Arthur qui aurait besoin d'un modèle (un `/fix` qui crée un
  package) ne l'a plus d'office : il le lit dans `.claude/pipeline/`.

## Hors champ

- Les skills intégrés à Claude Code (`simplify`) ne se préchargent pas : la méthode de Nina est dans son prompt.
