# Feature Pipeline — configuration projet

Ce fichier est lu par `/feature`, par les sept agents `feature-*` et par `~/.claude/scripts/gauntlet.sh`.
Il contient **uniquement des faits du projet** : le process, les rôles et les scripts sont globaux
(`~/.claude`) et ne se dupliquent pas ici.
Il vit dans `.claude/pipeline/` du projet, pas dans `.claude/rules/` : Claude Code charge ce dossier-là dans
chaque agent, et seuls les scripts et `/feature` en ont besoin (ADR 0008). Les scripts lisent encore l'ancien
`.claude/rules/feature_pipeline.md` tant que le projet ne l'a pas déplacé.

Le bloc `ini` ci-dessous est la partie machine. Le gauntlet le parse ligne à ligne (`clé = valeur`,
`#` pour les commentaires, listes séparées par des virgules). Tout ce qui est en dehors du bloc
est de la documentation pour les devs et les agents.

```ini
# ---------------------------------------------------------------------------
# Commandes
# ---------------------------------------------------------------------------
flutter = fvm flutter
dart = fvm dart

# ---------------------------------------------------------------------------
# Structure
# ---------------------------------------------------------------------------
# Chemin d'un package feature, {name} remplacé par le nom de la feature.
package_path = features/{name}
# Branche depuis laquelle on crée feature/{name} et contre laquelle on mesure le diff.
base_branch = develop
# Brick Mason utilisé par l'architect. "project" = ./bricks/feature, "global" = ~/.claude/bricks/flutter_feature.
brick = global
# Majeure de Riverpod réellement résolue (pubspec.lock, détectée par /feature init). Le brick génère
# Provider(isAutoDispose: true) en 3, Provider.autoDispose en 2.
riverpod_major = 3
# Zones d'écriture supplémentaires pour architect/implementer/cleaner, hors du package feature, ouvertes
# à TOUTES les features (enregistrer une route, ajouter des clés l10n…). Globs relatifs à la racine du repo.
# Une zone dont une seule feature a besoin va dans son pipeline.json : `pipeline.sh extra <nom> <glob>`.
writes.extra = features/router/**, features/l10n/lib/**

# ---------------------------------------------------------------------------
# Tracker : où vivent les tickets d'epic, de feature et de fix (~/.claude/pipeline/tracker.md).
# gitlab | notion | none. Absent : gitlab si `glab repo view` réussit, sinon none.
# ---------------------------------------------------------------------------
tracker =
# Projet GitLab des tickets s'il diffère de celui du code (ex. groupe/projet-client). Vide = projet du remote.
tracker.gitlab.project =
# URL de la base Notion (backend notion). Vide : /feature init ou le premier /epic propose de la créer.
tracker.notion.database =

# Labels et assignation des tickets créés (issue.md). Vides = aucun label, personne.
issue.labels.epic = epic
issue.labels.feature =
issue.labels.fix = bug
issue.assignee = @me

# ---------------------------------------------------------------------------
# Seuils (surcharger ici pour dévier des défauts globaux)
# ---------------------------------------------------------------------------
threshold.cyclomatic = 10
threshold.function_lines = 30
threshold.nesting = 3
threshold.parameters = 4
# Couverture des lignes MODIFIÉES par la feature (pas du package entier), en %.
threshold.coverage_changed = 90
# Score de mutation minimal, en %.
threshold.mutation = 85
# Tentatives d'un agent sur un gate rouge avant d'appeler le dev.
pipeline.max_attempts = 5

# ---------------------------------------------------------------------------
# Fichiers générés : aucun check ne les juge (analyze, format, métriques, stubs, couverture, design system,
# mutation…) ; seules la compilation et generated_fresh les regardent. Globs, * traverse les /, un glob sans /
# vise le nom du fichier. Vide = le défaut ci-dessous ; none = aucun.
# ---------------------------------------------------------------------------
generated.exclude = *.g.dart, *.freezed.dart, *.mocks.dart, *.gr.dart, *.gen.dart, *.config.dart, app_localizations*.dart, **/l10n/generated/**, **/generated_l10n/**

# ---------------------------------------------------------------------------
# Worktree de feature (/feature, étape 0) : fichiers gitignorés copiés du checkout principal s'ils manquent
# (globs git). Jamais d'écrasement, jamais un keystore ni un secret de signature (refusés même listés).
# Vide = le défaut de worktree_untracked.sh ; none = rien.
# ---------------------------------------------------------------------------
worktree.copy_untracked = **/.env, **/.env.*, **/*.env, **/.ci.env, **/local.properties, **/google-services.json, **/GoogleService-Info.plist, **/firebase_options*.dart, **/firebase_app_id_file.json, **/.fvmrc

# ---------------------------------------------------------------------------
# Watchdog : au-delà de N minutes sans activité (ni gate, ni sous-agent) et sans question posée à Thibault,
# la session relance la suite ; une question sans réponse depuis N minutes le notifie, au plus une fois
# toutes les renotify_minutes. (pipeline.sh watchdog, watchdog.sh)
# ---------------------------------------------------------------------------
watchdog.minutes = 20
watchdog.renotify_minutes = 120

# ---------------------------------------------------------------------------
# Mutation testing (globs relatifs au package)
# ---------------------------------------------------------------------------
mutation.include = lib/src/domain/**.dart, lib/src/data/**.dart, lib/src/presentation/**/bloc/*.dart
mutation.exclude = **/*.g.dart, **/*.freezed.dart, **/keys.dart, **/*_event.dart, **/*_state.dart

# ---------------------------------------------------------------------------
# Fichiers qui doivent être des stubs après l'étape ARCHITECT (globs relatifs au package)
# Repo mixte (ADR 0024) : ces globs ne valent que pour le langage de la config ; un autre langage du repo (un
# module KMP : variante kmp d'android) prend les défauts de son stack.ini, ou `<clé>@kmp` / `<clé>@android` ici.
# Pareil pour mutation.*, deps.exempt, deps.domain_forbidden_packages et ds.*.
# ---------------------------------------------------------------------------
stub.include = lib/src/data/**/*_impl.dart, lib/src/data/mapper/*.dart, lib/src/domain/usecase/*.dart, lib/src/presentation/**/bloc/*_bloc.dart, lib/src/presentation/**/view/*.dart

# ---------------------------------------------------------------------------
# Direction des dépendances entre couches (imports package:<self>/src/<couche>/...)
# Clé = couche qui importe, valeur = couches qu'elle a le droit d'importer.
# ---------------------------------------------------------------------------
deps.domain =
deps.data = domain
# Views get their BLoC from their route (injection/<feature>_routes.dart), never from the DI.
deps.presentation = domain
deps.injection = domain, data, presentation
# Packages interdits dans domain/ (pureté du domaine).
deps.domain_forbidden_packages = flutter, flutter_bloc, flutter_riverpod, dio, appwrite, isar

# ---------------------------------------------------------------------------
# Maintenabilité (checks_maintain.sh)
# ---------------------------------------------------------------------------
# Packages du workspace que toute feature peut utiliser sans justification. Toute autre dépendance
# inter-features doit être nommée dans la spec §8 (gate deps_features).
deps.shared_packages = core, design, l10n, router, error, env, analytics
# Une dépendance hébergée sans release depuis plus de N mois est signalée (bloquant si ajoutée par la feature).
pub.max_age_months = 24
# Design system : préfixes d'import acceptés (une vue doit en importer un) et motifs interdits en présentation.
# Les motifs sont des regex grep -E, séparés par des virgules (donc sans virgule dedans).
ds.imports = package:design/, package:core/design.dart
# Package du design system (dossier sous features_root) : son catalogue de widgets est extrait pour
# que l'agent feature-dedup compare chaque widget de la feature aux composants existants.
ds.package = design
ds.forbidden = Colors\.[a-z], TextStyle\(, Color\(0x, fontSize:, EdgeInsets\.(all|symmetric|only)\([0-9], SizedBox\((height|width): [0-9], BorderRadius\.circular\([0-9]
# Globs (relatifs au package) exemptés des checks design_system / l10n_strings.
ds.exempt =
# Fichiers ARB (glob relatif à la racine) : les clés ajoutées par la feature doivent exister dans chacun.
l10n.arb_glob = features/l10n/lib/**/*.arb
# Un TODO/FIXME doit référencer un ticket : regex après le mot-clé.
todo.pattern = \((#[0-9]+|[A-Z]+-[0-9]+)\)
# Roue réinventée (dup_check) : taille minimale d'un corps pour compter comme clone, et noms à ignorer
# en plus des conventions (build, copyWith, call, show, of…).
dup.min_tokens = 40
dup.ignore_names =
# Rôles (ADR 0016) : vocabulaire fermé, une ligne « - `<mot>` : description » par rôle. Chaque déclaration
# réutilisable porte `/// role: <word>` (mot anglais) dans sa doc ; sans ce fichier, le check roles est non applicable.
roles.file = .claude/rules/roles.md
# README.md de chaque package feature : sections obligatoires (regex grep -E), et chaque export du
# barrel doit y être nommé.
readme.sections = ^## (But|Purpose), ^## (API publique|Public API)

# ---------------------------------------------------------------------------
# Revue de PR (pr_gauntlet.sh, /reviewPR)
# ---------------------------------------------------------------------------
# Au-delà de N lignes modifiées, la PR est signalée comme à découper.
pr.max_lines = 600
# Format des messages de commit (regex grep -E) ; les commits wip/fixup/squash sont toujours signalés.
commits.pattern = ^(feat|fix|chore|refactor|test|docs|perf|ci|build|style)(\([a-z0-9_/-]+\))?!?: .+
# Le worktree de revue reçoit du checkout principal les fichiers ignorés de worktree.copy_untracked
# (worktree_untracked.sh : jamais un secret de signature). pr.copy_untracked : en plus, des chemins que
# cette liste ne couvre pas, relatifs à la racine.
pr.copy_untracked =
# Fichiers ignorés dont l'app de QA a besoin et que le préflight de /reviewPR doit trouver au checkout principal
# (chemins relatifs à la racine). Il trouve déjà seul ceux qu'un .gitignore nomme et qui portent le flavor des
# builds QA (<app>/assets/.env.staging pour --flavor staging) ; ajoute ici ceux qu'il ne peut pas deviner.
untracked.required =

# ---------------------------------------------------------------------------
# QA — Maestro (flows dans <package>/maestro/, captures dans .claude/features/<name>/qa/<platform>/)
# ---------------------------------------------------------------------------
# Dossier de l'app Flutter, relatif à la racine du repo : les builds QA y sont lancés.
app_dir = .
qa.platforms = android, ios
# Gabarit S (petite feature, pipeline.json → size) : QA sur une seule plateforme. Vide = la première de qa.platforms.
qa.platform_s =
android.avd = Pixel_6
android.serial = emulator-5554
android.app_id = com.example.app
android.build = fvm flutter build apk --debug
android.apk = build/app/outputs/flutter-apk/app-debug.apk
ios.simulator = iPhone 16 Pro
# Simulateur modèle (éteint, compte de test connecté, données de QA en place) : chaque run /fix et /feature
# en clone le sien (~/.claude/scripts/sim.sh). Vide : /feature et /fix partagent ios.simulator ; /reviewPR,
# jamais : il crée un simulateur neuf du même modèle, « <ios.simulator> · review-<slug> », supprimé au cleanup.
ios.simulator_base =
ios.app_id = com.example.app
ios.build = fvm flutter build ios --debug --simulator
ios.app = build/ios/iphonesimulator/Runner.app

# ---------------------------------------------------------------------------
# Règles du projet chargées dans chaque agent depuis .claude/rules/ (doctor, preflight)
# ---------------------------------------------------------------------------
# Une règle absente de .claude/rules/ (create_screen_rules.md, pr_rules.md) : le preflight demande à Thibault
# de la copier depuis le template ou de s'en passer. rules.none : celles dont le projet n'a pas besoin.
rules.none =
```

## Notes pour les agents

<!-- Tout ce qui est spécifique au projet et que les agents doivent savoir en plus de
     .claude/rules/create_feature_rules.md. Exemples : comment lancer l'app en staging,
     quel compte de test utiliser (référence à un secret, jamais la valeur), quelles
     features servent de modèle. -->

- Feature de référence (structure exemplaire à imiter) : `features/{exemple}`
- Compte de test QA : voir `{où}` — ne jamais écrire d'identifiants dans un flow Maestro ; utiliser `-e` avec des variables d'environnement.
