# 0011 — Ce qui est propre à un langage vit dans son dossier, et ne se charge que pour ce langage

Statut : acceptée (2026-11-06), amendée le 2026-11-06 (check non applicable ; outil absent du projet, rapport et evidence),
amendée le 2026-11-24 (Android : mise fournit le JDK, gabarit `mise.toml` à l'init),
amendée le 2026-12-03 (/fix : les tests Swift reconnus sans pile Swift),
amendée le 2026-12-04 (variantes d'un langage : module KMP ; config par langage dans un repo mixte, ADR 0024)
Où elle vit : `scripts/stack.sh` (détection, valeurs) · `stacks/<langage>/` (`stack.ini`, `checks.sh`,
`templates/`) · `rules/stacks/<langage>*.md` (doctrine, frontmatter `paths:`) · `stacks/README.md` ·
`scripts/gauntlet/tests/test_stack.sh`

## Contexte

Le pipeline ne connaissait que Flutter, en dur : `flutter analyze` et la mutation Dart dans le gauntlet,
`pubspec.yaml` comme marque de package dans sept scripts, `lib/` et `test/` dans les hooks d'écriture, BLoC
et mocktail dans les prompts d'agents, les gabarits `commands/templates/flutter/` exposés en skills dans
toutes les sessions. Rien ne choisissait le langage. Thibault veut que **toutes** les commandes choisissent
le bon langage (Kotlin / Android natif en premier), sans que chaque langage ajoute sa doctrine au contexte
des projets qui ne l'utilisent pas.

## Décision

- **Le langage se déduit du chemin**, par `stack.sh detect` : le marqueur le plus proche en remontant
  (`pubspec.yaml` → flutter, `build.gradle*` / `settings.gradle*` → android). Une app Flutter est donc du
  Flutter dans `lib/` et du Kotlin dans `android/app/`. `stack = <langage>` dans la config du projet force.
- **Les valeurs pour les scripts** (commandes, marqueurs, globs, fichiers de dépendances) vivent dans
  `stacks/<langage>/stack.ini` ; la config du projet prime clé par clé (`stack.sh get`).
- **La doctrine pour Claude** vit dans `~/.claude/rules/stacks/<langage>*.md`, avec `paths:` sur les
  extensions du langage. Claude Code ne la charge qu'au premier Read / Write / Edit d'un fichier qui
  correspond, dans la session comme dans un sous-agent (vérifié le 2026-11-06 sur un projet jetable : rien au
  démarrage, rien à la lecture d'un `.dart`, la règle Kotlin à la lecture d'un `.kt`, dans la session et dans
  un sous-agent `general-purpose`). Toutes les commandes en profitent sans choisir quoi que ce soit.
- Commandes, prompts d'agents et `pipeline/*.md` restent **sans langage** : « la commande de test du
  langage », « les conventions de test du langage ». Aucune règle sans `paths:` dans `~/.claude/rules/`.
- Les gabarits sortent de `commands/` vers `stacks/<langage>/templates/` : sous `commands/`, chacun était un
  skill listé dans toutes les sessions.
- **Un check sans version pour le langage du package est signalé, pas bloquant** (choix de Thibault,
  2026-11-06) : `[N/A] <check> : non applicable à <langage>` dans le journal, `not_applicable` dans
  `last_<profil>.json`, jamais compté dans `passed`, et le profil peut passer. Sans ça, tout `/feature`
  d'un langage neuf serait rouge tant que ses checks ne sont pas écrits. Le revers, accepté : un check
  oublié pour un langage ne bloque rien.
- **Un check du langage dont l'outil manque au projet est non applicable aussi** (point 6, Android) : pas de
  formateur (ni ktlint ni Spotless), pas de couverture (ni Kover ni JaCoCo), pas de pitest. Le check rend
  `NA_RC` (4, `not_applicable "<raison>"` dans `lib.sh`) : `[N/A]` avec la raison, `not_applicable` dans le JSON,
  jamais vert. Un check ne rend jamais 0 pour « je n'ai rien pu vérifier ».
- **Le rapport HTML et l'evidence listent les `[N/A]`** : colonne « non applicables » et liste « Non vérifiés »
  dans la section Gauntlet de `report.py` (/feature et /fix) ; section « Non vérifiés » de l'evidence
  (`pipeline/feature/steps/9_evidence.md`, `pipeline/fix/steps/5_evidence.md`), jamais omise. `fix_gauntlet.sh` écrit aussi
  `not_applicable` (conventions sans version pour le langage, ou outil absent).

- **Android sous mise** (amendement du 2026-11-24, d'après « Welcome mise en place » de Renaud Mathieu) : quand
  la racine Gradle a un `mise.toml`, `gradle_run.sh` lance Gradle sous `mise x --`. Le JDK et l'environnement
  viennent alors du projet, pas du shell de l'agent (non interactif, sans activation de mise). Gradle reste le
  seul à compiler et à tester, et le gauntlet garde ses tâches qualifiées : on ne passe pas par `mise run`,
  dont les tâches appartiennent au projet. `/feature init` propose le gabarit `stacks/android/templates/mise.toml`
  quand le projet n'en a pas (choix de Thibault : intégrer mise **et** le poser à l'init). `mise = off` dans la
  config du projet le désactive ; `mise.toml` sans mise installé : Gradle tourne sans, le doctor échoue.

- **Les tests Swift dans /fix** (amendement du 2026-12-03) : un test Swift d'un projet KMP vit sous la pile
  android, dont les globs ne connaissent que Kotlin ; il n'était un test qu'une fois déclaré dans `repro.json →
  test_paths`. Le reproducer qui l'écrivait avant `repro.json` voyait son Write refusé, puis le même fichier passer
  par Edit après coup (deux runs, learn `write_refused_then_other_tool`) : Write et Edit suivent la même zone, seul
  l'ordre changeait. Sans pile Swift, les conventions XCTest (`<App>Tests/*.swift`, `*Tests.swift`, `Tests/` de
  SwiftPM) rejoignent les globs génériques de `scripts/fix/lib.sh` ; le refus du reproducer dit de déclarer un
  autre motif dans `test_paths` avant d'écrire. Test : `scripts/gauntlet/tests/test_hook_fix_swift_tests.sh`.

- **Variantes et repo mixte** (amendement du 2026-12-04, ADR 0024) : un langage peut déclarer des variantes de
  package (`variants`, `<v>.when`, `<v>.<clé>` dans `stack.ini`) ; un module Kotlin Multiplatform est la variante
  `kmp` d'`android`, pas un langage. « La config du projet prime clé par clé » devient : `<clé>@<variante>`,
  `<clé>@<langage>`, puis `<clé>` ; une clé de chemin sans suffixe (`LANG_KEYS` de `stack.sh`) ne vaut que pour le
  langage que vise la config, et les autres langages du repo prennent leur `stack.ini`.

## Conséquences

- Ajouter un langage = un dossier `stacks/<langage>/`, une règle `rules/stacks/<langage>.md`, un test.
  Android (point 6) : `stacks/android/` (checks Gradle, `gradle_run.sh`, `reports.py`, `android_cli.sh`,
  gabarits), `rules/stacks/android*.md`, `test_android.sh` (Gradle simulé) et `test_android_gradle.sh` (vrai
  Gradle hors ligne).
- Le déroulé de la suite, du rouge et des noms de tests est commun (`run_suite_check`, `run_red_check`,
  `run_test_names` dans `scripts/gauntlet/checks_test.sh`) ; un langage fournit `run_tests_json`,
  `test_results` et `feature_tests_here`.
- La doctrine d'un langage n'arrive qu'au premier fichier lu de ce langage : un agent qui conclut sans
  avoir lu de code du package ne l'a pas. Les agents du pipeline lisent le code avant d'écrire ; un agent
  qui écrit d'abord (test-writer sur un package vide) doit lire un fichier existant du langage avant.
- `~/.claude/rules/` est public comme le reste du repo : aucun nom de client ou de projet.
- La migration se fait point par point (plan `langages.md`) : tant qu'un consommateur n'est pas migré, il
  garde ses valeurs Flutter en dur, que `stacks/flutter/stack.ini` reprend à l'identique.

## Hors champ

- Les règles d'un projet (`.claude/rules/` du projet) gardent la priorité : elles disent comment **ce**
  projet applique le langage. Elles peuvent aussi porter `paths:` (`create_screen_rules.md`, ADR 0008 amendée
  le 2026-11-19).
- Un fichier sans extension de langage (YAML de CI, Markdown) ne charge aucune doctrine : c'est voulu.
