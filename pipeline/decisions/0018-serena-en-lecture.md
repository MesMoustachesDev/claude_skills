# 0018 — Serena donne les références exactes aux agents qui explorent et relisent, en lecture seule

Statut : acceptée (2026-11-19), amendée le 2026-11-19 (écriture) et le 2026-12-03 (Kotlin), plus bas
Où elle vit : `scripts/serena.sh` (prepare, serve, which) · `serena/contexts/pipeline-lecture.yml` ·
`scripts/gauntlet/serena_guard.sh` et les hooks `pipeline-restrict-writes.sh`, `fix-restrict-writes.sh`,
`review-restrict-writes.sh` · `mcpServers` du frontmatter de fix-reproducer, feature-specifier,
feature-architect, feature-dedup, feature-reviewer, fix-reviewer, review-architect, review-code ·
`pipeline/serena.md` (contrat) · `serena/contexts/pipeline-ecriture.yml`, `mcpServers` de feature-implementer, ses deux moitiés et feature-cleaner (écriture) · le paragraphe « Serena (symboles entiers) » reste dans le corps de ces quatre agents, hors du skill `doctrine-ecrivain` qu'ils préchargent : précharger `serena.md` coûterait 1 300 tokens à chacun · `pipeline/graphify.md` · `scripts/gauntlet/tests/test_serena.sh` · refus et écritures Serena au journal des hooks
(`.gauntlet/hooks.jsonl`, 0019)

## Contexte

Les agents cherchaient les usages d'un symbole par grep (règle de `pipeline/graphify.md` : le graphe exclut
les tests et le code généré). Sur un essai du 2026-11-19 (projet Flutter, 46 packages, Serena 2.1.0, 4
symboles réels), grep ramenait 12 lignes de bruit sur 14 pour une méthode au nom courant (homonymes,
overrides, commentaires), et `impact.json` manquait tous les tests et un appel de méthode depuis un autre
package. Serena, adossé au serveur de langage Dart, a rendu 0 référence manquée et 0 faux positif, tests et
code généré compris. Coût mesuré : ≈ 1,3 Go par serveur (≈ 2,1 Go pour deux), premier appel de 4 à 20 s.

L'essai a aussi trouvé des pièges, qui fondent la plupart des choix ci-dessous :

1. `serena init` écrit `agent_interface: REPL` : le serveur n'expose alors que `serena_repl` (du python) et
   ignore les listes d'outils. Il faut l'interface `tools`.
2. `.serena/project.yml` l'emporte sur la ligne de commande, même pour un projet non « trusted », et
   `.serena/project.local.yml` l'emporte sur `project.yml`. Un agent qui écrit l'un des deux rouvre python
   au prochain démarrage. `project.yml` porte aussi `activation_command`, une commande shell lancée à
   l'activation.
3. Le contexte `claude-code` livré par Serena impose sa doctrine (« Read → FORBIDDEN », Edit remplacé par
   ses outils) : contraire au pipeline.
4. Serena télécharge son propre SDK Dart (3.7.1, sans vérification), plus vieux que celui que fvm épingle ;
   il n'a pas d'option de chemin, seulement `dart_sdk_version`, appliqué seulement à un projet « trusted ».
5. L'auto-détection des langages rend `[]` sur un monorepo ; sans `flutter pub get`, pas de résolution
   entre packages. Le tableau de bord web s'ouvre par défaut.
6. Le serveur MCP d'un sous-agent ne voit ni son prompt ni son transcript : il ne connaît que son cwd, et un
   sous-agent hérite parfois du cwd du checkout principal (reprise, et toujours pour /reviewPR, dont le
   worktree est temporaire).

## Décision

- **Lecture seulement**, six outils : `find_symbol`, `get_symbols_overview`, `find_referencing_symbols`,
  `find_implementations`, `find_declaration`, `get_diagnostics_for_file`. Donnés à fix-reproducer,
  feature-specifier, feature-architect, feature-dedup, feature-reviewer, fix-reviewer, review-architect et
  review-code. L'écriture (point 9 du plan) n'est donnée à personne.
- **Branchement** : un serveur `serena` inline dans le frontmatter de ces huit agents (`mcpServers`), qui
  lance `scripts/serena.sh serve`. Claude Code le démarre avec le sous-agent et l'arrête avec lui ; la
  session principale n'en a pas les outils. Un serveur par agent actif : deux en parallèle à la revue.
- **Trouver le worktree** (piège 6) : `serena.sh which` prend la racine git du cwd si elle est sur une
  branche `feature/*` ou `fix/*`, sinon le dernier `serena.sh prepare` lancé dans le même repo, que
  l'orchestrateur lance à l'étape 0 de /feature et /fix et avant les agents de /reviewPR. Les hooks
  vérifient à chaque appel que le worktree servi est celui de l'agent (`hook_feature_root` pour /feature,
  la racine du fix, le worktree cité dans le prompt pour /reviewPR), sinon ils refusent Serena et l'agent
  fait avec grep.
- **Config tenue par le lanceur**, à chaque démarrage : home Serena à part (`~/.claude-local/serena`, par
  `SERENA_HOME`, jamais `~/.serena`) avec interface `tools`, sans tableau de bord, liste fermée, projets
  trusted ; contexte maison `serena/contexts/pipeline-lecture.yml` (`fixed_tools`, `prompt: null`) ;
  `.serena/project.yml` réécrit (dart, version du SDK, `read_only`, liste fermée, pas
  d'`activation_command`), `project.local.yml` vidé ; le SDK de fvm servi par un lien sous
  `language_servers/static/DartLanguageServer/dart-sdk-<version>/dart-sdk` ; `.serena/` exclu par
  `.git/info/exclude`.
- **Les hooks sont la barrière**, pas la config (piège 2) : liste fermée des outils `mcp__serena__*` dans
  les trois hooks de zone ; les quatre outils d'écriture (`replace_symbol_body`, `insert_after_symbol`,
  `insert_before_symbol`, `safe_delete_symbol`) passent par la zone de Edit (`relative_path` joint au
  worktree et normalisé), refusés à la revue ; tout autre outil refusé ; toute écriture sous `.serena/`
  refusée, par Edit, Write ou Bash.
- **Serena ne bloque jamais**, comme graphify : `prepare` rend `ok`, `absent` (pas installé, projet non
  Dart, `flutter pub get` pas fait) ou `échec` ; `serve` sans worktree sort en 0 et l'agent fait sans.
- Les usages d'un symbole modifié : `find_referencing_symbols` quand Serena est là, grep sinon
  (`pipeline/graphify.md`). Les lignes de Serena sont 0-based : la consigne des agents le dit.

## Conséquences

- Des références exactes là où grep et le graphe se trompaient, au prix d'≈ 1,3 Go et de quelques secondes
  par agent qui l'utilise.
- `serena.sh prepare` écrit dans le worktree (`.serena/`, ignoré par git) et dans `.git/info/exclude`.
- Le pointeur « dernier prepare du repo » est partagé : deux revues en parallèle dans le même repo se le
  disputent. Le hook refuse alors Serena à l'agent dont ce n'est pas le worktree ; il fait avec grep.
- À mesurer : le nombre de refus « Serena sert … pas ton worktree » sur une semaine, et si les relecteurs
  citent encore des usages faux.

## Hors champ

- ~~Kotlin : son serveur de langage ne rend que les références du fichier même. Serena n'est pas proposé.~~
  Remplacé par l'amendement du 2026-12-03.
- L'écriture par Serena : voir l'amendement ci-dessous.
- L'installation de Serena (`uv tool install -p 3.13 serena-agent`) reste une décision de Thibault par
  machine ; sans elle, rien ne change.

## Amendement du 2026-11-19 : l'écriture

Un essai d'écriture sur le même projet (contexte d'écriture, tout annulé ensuite) : `replace_symbol_body` est
exact, les insertions sont justes, et le LSP voit le nouveau contenu sans relance ; seul défaut,
`insert_after_symbol` après une méthode perd l'indentation. Mais `safe_delete_symbol` casse le code sur une
variable ou un champ (il reste `const ;`, `final int ;` : la plage LSP ne couvre pas le mot-clé) et refuse
de supprimer une classe inutilisée qui a un constructeur (le sien compte comme une référence). Et Serena
écrit sans broncher dans un `*.g.dart` ou un test gelé : seul le hook l'arrête.

- feature-implementer, ses deux moitiés et feature-cleaner ont Serena en écriture : `serena.sh serve
  --ecriture`, contexte `serena/contexts/pipeline-ecriture.yml`, home Serena à part
  (`~/.claude-local/serena-ecriture`), `project.yml` avec `read_only: false`. Liste fermée : les six outils
  de lecture plus `replace_symbol_body`, `insert_after_symbol`, `insert_before_symbol`. Les relecteurs et
  les explorateurs restent en lecture.
- `safe_delete_symbol` et `rename_symbol` sont refusés par les hooks comme tout outil inconnu ; les
  suppressions passent par Edit.
- Les hooks jugent `relative_path` comme un Edit de ce fichier (zone de l'agent, tests gelés) et refusent
  en plus les fichiers générés aux outils d'écriture Serena (motifs `generated.exclude`).
- Consigne : ces outils pour remplacer ou ajouter un symbole entier, Edit pour le reste ; `fvm dart format
  <fichier>` après chaque écriture Serena.
- Serena lit sa config au démarrage : un relecteur lancé après un implementer réécrit `project.yml` en
  lecture sans changer le serveur déjà lancé, et inversement. Si deux démarrages se croisent, un serveur
  peut prendre la liste de l'autre mode : le hook reste la barrière (zone de Edit de l'agent).
- Correction du même jour : `serena/` manquait à la liste blanche de `.gitignore` de `~/.claude`, et le
  contexte de lecture n'avait pas été versionné ; `test_serena.sh` vérifie maintenant que les deux contextes
  sont suivis par git.
- À mesurer sur le banc de rejeu : tours et tokens par étape (implementer, cleaner), avant et après.

## Amendement du 2026-12-03 : Kotlin

Un essai sur un projet Kotlin Multiplatform (41 modules Gradle, ≈ 120 000 lignes, `expect`/`actual`,
`kotlin-lsp 263.6379.0` téléchargé par Serena 2.1.0) contredit la ligne « Hors champ » d'origine : sur 5
symboles réels (un `expect fun`, une `fun interface` de `commonMain` instanciée côté Android et côté iOS, un
use case utilisé par trois modules, deux méthodes homonymes), **0 référence manquée, 0 fausse** (40 lignes sur
40, puis 18 sur 18 après des commits), là où grep ramenait jusqu'à 16 fausses lignes sur 18. Coût : ≈ 10 s au
premier appel, pic de 1,0 à 1,55 Go (JVM `-Xmx2G`), sans IDE. Écriture : `replace_symbol_body` et les deux
insertions marchent ; même défaut que Dart, indentation perdue après une méthode. Note d'essai :
`plans/serena-kotlin-essai.md` (ignorée par git).

Le piège qui fonde la décision : le LSP Kotlin essaie ses importeurs dans l'ordre JSON (`workspace.json`),
Gradle, JPS, puis « léger » (l'arbre des sources, sans bibliothèques). Seul le léger donne ces résultats.
Quand l'import Gradle réussit (racine Gradle servie, `.env` et `local.properties` présents), il rattache les
fichiers aux mauvais modules (source sets KMP non compris) : **0 référence**, sans erreur visible. L'ordre est
figé dans le serveur (aucune option). L'importeur Gradle ne regarde que la racine du dossier servi.

- `serena.sh prepare` sert Kotlin quand le worktree a un `settings.gradle(.kts)` à sa racine ou un niveau
  dessous, et **aucun** `build.gradle(.kts)`, `settings.gradle(.kts)` ni `workspace.json` à sa racine ;
  sinon Kotlin est `absent`, avec la raison. Le projet Serena reste la racine du worktree (ce que les hooks
  supposent pour `relative_path`) : avec le projet KMP dans `kmp/`, le LSP tombe en import léger même avec
  `.env` présent (vérifié). Un projet Android ou KMP dont le build Gradle est à la racine n'a pas Serena.
- Dart et Kotlin se cumulent : un worktree où les deux sont prêts a `language_servers: [dart, kotlin]`, deux
  serveurs de langage par agent (≈ 2,5 Go). La ligne `ok` liste les langages servis.
- Mêmes outils, même liste fermée, mêmes hooks. Mais pour Kotlin, `get_diagnostics_for_file` est faux
  (bibliothèques non résolues) et `find_implementations` n'existe pas (le serveur ne répond pas à
  `textDocument/implementation`) : la consigne (`pipeline/serena.md`) le dit ; pas de liste par langage,
  qui ne tiendrait pas pour un worktree où les deux langages sont servis.
- Fichiers générés refusés aux outils d'écriture : sans contexte du gauntlet, `serena_generated` réunit les
  `generated.exclude` des stacks Flutter et Android (`**/build/**`, Hilt…).
- Pas de contrôle de santé au démarrage (un appel de références sur un symbole connu) : la cause est
  structurelle et le lanceur l'écarte ; à ajouter si un refus « 0 référence » réapparaît.
- Écarté : le plugin JetBrains de Serena (payant, essai de 7 jours ; il faut un IDE graphique ouvert sur
  chaque worktree, ≈ 4 min de sync Gradle pour un worktree neuf alors que Serena n'attend l'IDE que 60 s,
  une licence à activer à la main) : inutilisable sans surveillance pour le pipeline et le banc de rejeu.

### Correction du 2026-12-03 : Serena après les dépendances

Les transcripts depuis le 2026-11-19 montrent `serena: absent package_config.json absent` dans une
trentaine de sessions et un seul sous-agent qui a appelé Serena. À l'étape 0 de /fix, le `pub get` était
laissé à Bastien, dont le serveur Serena démarre avant qu'il le lance : il n'avait jamais Serena. L'étape 0
de /fix lance maintenant la commande d'installation de l'app Dart (`prepare_cmd`) avant `serena.sh
prepare` ; celle de /feature place `prepare` après les dépendances (elles y étaient déjà installées avant
le premier agent, et `serve` refait `prepare` : c'est l'ordre du texte qui est corrigé).
