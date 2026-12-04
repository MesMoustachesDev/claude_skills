# 0024 — Un module Kotlin Multiplatform est une variante d'Android, et la config d'un repo mixte se règle par langage

Statut : acceptée (2026-12-04)
Où elle vit : `scripts/stack.sh` (`variant`, `cfg_lang`, `LANG_KEYS`, ordre de `value`) · `stacks/android/stack.ini`
(`variants`, `kmp.*`, `kmp_*_task`, défauts des clés de chemin) · `stacks/android/gradle_run.sh` (type `kmp`) ·
`stacks/android/checks*.sh` (`src_dirs` / `test_dirs` à la place de `src/main` / `src/test`, mutation N/A en KMP) ·
`scripts/gauntlet/lib.sh` (`cfg`, `stack_init` → `STACK_VARIANT`, `with_package`) · `scripts/gauntlet/test_plan.py`
(source sets de test KMP) · `scripts/gauntlet/tests/test_kmp.sh`

## Contexte

Première feature `/feature` sur un module KMP (le module partagé d'une app Flutter qui migre vers KMP, mode extend,
langage détecté `android`). Trois gates étaient faux, pas sur le code :

- `analyze` lançait `:shared:compileDebugUnitTestKotlin`, tâche d'un module `com.android.library` qui n'existe pas
  dans un module KMP (plugin Android-KMP d'AGP) : « task not found », rouge sans avoir compilé une ligne ;
- `stub_check` lisait `stub.include` de la config du projet, qui ne donne que les globs Flutter (`lib/src/…`) :
  aucun fichier jugé, « l'architect n'a posé aucun contrat ». Un repo Flutter + KMP n'avait aucun moyen d'avoir les
  deux ; `mutation.include`, `ds.*`, `deps.exempt`… avaient le même défaut ;
- la zone d'écriture des agents valait `<module>/src/main/**`, alors que le code KMP vit dans `src/commonMain`,
  `src/iosMain`, `src/androidMain` et ses tests dans `src/commonTest`, `src/androidHostTest` : l'orchestrateur a dû
  ouvrir `src/**` à la main (`pipeline.sh extra`), tests compris, et le gel ne les voyait pas.

## Décision

- **Un module KMP n'est pas un langage, c'est une variante d'`android`** : même extension, mêmes outils (Gradle,
  compilateur Kotlin, JUnit XML), même doctrine (`rules/stacks/android*.md`). Un langage peut déclarer des variantes
  dans son `stack.ini` (`variants = kmp`, `kmp.when = src/commonMain, src/commonTest` : un chemin présent dans le
  package la désigne). Pour un package de la variante, `kmp.<clé>` passe avant `<clé>` : `src_dirs`, `test_dirs`,
  `test_globs`, `layer.data`, `presentation_dirs`, `probe_dir`, `stub.include`, `mutation.*`. Tout ce qui lit ces
  clés (hooks d'écriture, gel, périmètre, checks, `pipeline.py`, `report.py`, `/fix`) suit sans rien savoir de KMP.
- **`gradle_run.sh` a un troisième type de module, `kmp`** (variante kmp), avec ses tâches : `kmp_compile_task`
  (`compileAndroidHostTest` : commonMain, androidMain, commonTest, androidHostTest ; `compileTestKotlinIosSimulatorArm64` :
  iosMain, iosTest, klib Kotlin/Native sans édition de liens), `kmp_unit_test_task` (`testAndroidHostTest` : commonTest
  sur la JVM ; les tests du simulateur iOS ne tournent pas au gauntlet), `kmp_lint_task` (vide : le plugin KMP d'AGP
  n'expose pas de lint, analyze le dit). Un alias peut valoir plusieurs tâches. Ancien plugin (`androidTarget()`) :
  le projet pose ses tâches dans sa config.
- **La config d'un repo mixte se règle par langage** : `<clé>@<variante>` puis `<clé>@<langage>` passent avant
  `<clé>` (`stub.include@kmp = …`). Les **clés de chemin** (`LANG_KEYS` de `stack.sh` : dossiers, globs, paquets,
  motifs de code) sans suffixe ne valent que pour le langage que vise la config (`stack`, sinon celui de `app_dir`,
  défaut la racine), hors variante ; ailleurs, le défaut du langage (`stack.ini`). Les autres clés (commandes,
  seuils, QA) valent partout. Le gauntlet (`cfg`) et `stack.sh` appliquent le même ordre.
- **Android a désormais des défauts pour ses clés de chemin** (ceux de son gabarit) : un module Gradle d'un repo
  Flutter n'hérite plus des globs `lib/src/…`.
- **Mutation : non applicable à un module KMP**, avec sa raison : pitest ne mute que du bytecode JVM d'un module
  Android ou Kotlin/JVM, et aucun outil de mutation Kotlin Multiplatform n'existe. Couverture : Kover s'il est
  appliqué (il sait lire un module KMP), sinon non applicable, comme avant.

## Conséquences

- Une feature KMP passe ses gates sur son vrai code : la compilation iOS (`iosMain`) est jugée, pas seulement l'hôte
  Android. Elle coûte une compilation Kotlin/Native au premier run (klib, mise en cache par Gradle ensuite).
- Un repo Flutter + KMP garde une seule config : ses clés Flutter restent sans suffixe, ses modules KMP prennent les
  défauts `kmp.*` ou des clés `@kmp`.
- Le revers, accepté : un module KMP sans `src/commonMain` ni `src/commonTest` (vide, avant le scaffold) est lu comme
  un module Android jusqu'à ce que l'architect crée ses dossiers.
- `package_readme` reste dû en extend (consigne d'Arthur : un package legacy sans README le reçoit à l'étape 1c). Un
  projet qui documente ses modules ailleurs le dit dans sa config : `readme.sections@kmp = none` rend le check non
  applicable à ses modules KMP (Android), avec la raison ; le gauntlet ne le décide pas à sa place.

## Hors champ

- Les tests du simulateur iOS (`iosSimulatorArm64Test`) et les tests instrumentés (`androidDeviceTest`) : la QA
  Maestro joue le parcours, le gauntlet ne les lance pas.
- La QA d'une app native : `pipeline.sh qa-app` choisit déjà build, APK et flows par feature (checks_qa.sh).
- Swift (`iosApp/`) : sans pile Swift, comme pour `/fix` (ADR 0011, amendement du 2026-12-03).
