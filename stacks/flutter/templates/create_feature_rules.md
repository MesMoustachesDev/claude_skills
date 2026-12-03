# Create Feature Rules — Flutter / Clean Architecture

Ce fichier définit les conventions pour générer une feature Flutter selon une architecture modulaire en packages workspace, clean architecture, Riverpod + BLoC, et error handling avec `Either`.

Les modèles de fichiers (code à recopier à la création d'un package) sont dans `.claude/pipeline/create_feature_templates.md` : ils ne servent qu'à créer un package, Arthur et `/create_feature` les lisent, ils ne sont pas chargés d'office (ADR 0008, amendement du 2026-12-03).

## Contexte technique

- **Langage** : Dart
- **Framework** : Flutter
- **Architecture** : Clean Architecture (domain / data / presentation) en packages modulaires
- **DI** : Riverpod
- **State management** : BLoC (pour l'état complexe) + Riverpod (pour la DI et l'état simple)
- **Error handling** : `Either<ErrorEntity, T>` via `dartz` (importé depuis `package:core/rx.dart`)
- **Database locale** : Isar (si applicable)
- **HTTP** : Dio wrappé dans un `DataLoader` (disponible dans `package:core/load_from_remote.dart`)

## Structure d'un feature package

```
features/{feature_name}/
├── lib/
│   ├── {feature_name}.dart           # Barrel file
│   └── src/
│       ├── domain/
│       │   ├── model/
│       │   │   └── {feature_name}_entity.dart
│       │   ├── repository/
│       │   │   ├── {feature_name}_repository.dart
│       │   │   ├── {feature_name}_remote_data_source.dart
│       │   │   └── {feature_name}_local_data_source.dart
│       │   └── usecase/
│       │       └── get_{feature_name}_use_case.dart
│       ├── data/
│       │   ├── repository/
│       │   │   └── {feature_name}_repository_impl.dart
│       │   ├── datasource/
│       │   │   ├── {feature_name}_remote_data_source_impl.dart
│       │   │   └── {feature_name}_local_data_source_impl.dart
│       │   └── mapper/
│       │       └── {feature_name}_mapper.dart
│       ├── injection/
│       │   ├── {feature_name}_di.dart
│       │   └── {feature_name}_routes.dart  # Routes de la feature (si UI)
│       └── presentation/
│           ├── bloc/
│           │   ├── {feature_name}_bloc.dart
│           │   ├── {feature_name}_event.dart
│           │   └── {feature_name}_state.dart
│           └── ui/
│               └── {feature_name}_page.dart
├── test/
│   └── src/
│       ├── domain/usecase/
│       ├── data/repository/
│       └── presentation/bloc/
└── pubspec.yaml
```

## Questions à poser

1. **Data sources** : Remote / Local / Les deux / Aucune
2. **BLoC** : Oui / Non (Riverpod seul suffit)
3. **Lecture des données** : Stream / Future / Les deux
4. **Couche présentation** : Oui (UI) / Non (domain/data seulement)

## Conventions strictes

- **Nommage des fichiers** : snake_case
- **Nommage des classes** : PascalCase dérivé du nom de la feature
- **Imports core** : Toujours depuis `package:core/...` (pas de dépendances tierces directes)
- **Barrel file** : N'exporte que les APIs publiques (DI, interfaces domain, use cases, UI)
- **Providers Riverpod** :
  - Data sources et repositories : providers **privés** (préfixés `_`)
  - Use cases, BLoCs, mappers : providers **publics**
  - Syntaxe Riverpod 3 : `Provider<T>((ref) => …, isAutoDispose: true)` pour l'auto-dispose,
    `Provider<T>((ref) => …)` sinon. Projet encore en Riverpod 2.x : `Provider.autoDispose<T>(…)`
    (valide en 2 et 3). **Jamais la classe `AutoDisposeProvider`** : elle n'existe plus en Riverpod 3.
  - Data sources et repository : auto-dispose (ils tiennent des ressources : client, stream)
  - Use cases : `Provider` simple — sans état, sans ressource, rien à disposer
  - BLoC : auto-dispose avec `ref.onDispose(bloc.close)`
  - `ref.watch()` pour les dépendances réactives
- **Sealed classes** pour events et states des BLoCs
- **Equatable** pour entities, events, states
- **Les entités portent leurs règles** : ce qui ne dépend que de l'état d'une entité (validité, total, statut qui interdit une action) est une méthode de l'entité, testée sans mock. Le use case coordonne (repository, autres use cases), il ne relit pas les champs de l'entité pour décider à sa place.
- **Le transverse en décorateur** : cache, logs, retry, report d'erreur dans un objet qui implémente la même interface et enveloppe l'autre, nommé par un adjectif (`CachedXRepository`), assemblé dans les providers ; pas recopié dans chaque méthode.
- **Fakes de test** : une interface du domaine utilisée par plusieurs fichiers de test a un fake en mémoire dans `test/` plutôt qu'un mock reconfiguré dans chaque fichier ; mocktail reste pour vérifier un side-effect.
- **Garde après `await`** : une garde d'état testée avant un `await` est revérifiée après, avec un commentaire qui dit pourquoi. (learn 2026-11-02, guard_not_rechecked_after_await, 2 runs)
- **Pattern plutôt que cast** : lie les variables dans le pattern (`switch`, `if case`) plutôt que de refaire un `as` ou un `is` après une vérification de type. (learn 2026-11-02, cast_after_type_checked_pattern, 2 runs)
- **La décision dans la couche qui décide** : une règle métier vit dans la couche qui décide (entité, résolveur, use case de lecture), jamais seulement dans celle qui exécute l'écriture (apply, use case d'écriture) ; sinon l'écran, qui lit la décision, contredit ce que fait l'écriture. (learn 2026-11-05, decision-in-executor, 2 runs)
- **Handler relançable, transformer explicite** : un handler BLoC asynchrone que l'utilisateur peut relancer prend un transformer `restartable()` (ou `droppable()`), jamais le concurrent par défaut, qui laisse la réponse la plus lente écraser la plus récente. (learn 2026-11-05, concurrent_event_without_transformer, 2 runs)
- **`resolution: workspace`** dans le pubspec.yaml
- **Sens des dépendances** : `presentation/` n'importe que `domain/` (et sa propre couche). Le câblage vit
  dans `injection/` : le DI crée use cases et BLoCs, les routes de la feature créent la page et lui
  donnent son BLoC. Une vue n'importe jamais le DI et ne lit aucun provider de BLoC.
- **Chaque feature déclare ses routes** dans `injection/{feature_name}_routes.dart` et les exporte ;
  l'app ne fait que les assembler.

## Error handling avec `Either`

- **`try/catch` uniquement dans la couche data** (`lib/src/data/`), autour de l'I/O (réseau, fichiers, stockage, galerie, canal plateforme, plugin natif), converti en `Either<ErrorEntity, T>`. Aucun `try/catch` dans domain, presentation ou injection : on y compose des `Either`. Attraper `on Object` quand un plugin lève une `Error`. Règle non négociable, vérifiée par le gauntlet (`error_handling`).
- Utiliser `Either<ErrorEntity, T>` pour **toute opération qui peut échouer** : appels API, opérations I/O
- Un repli sur une valeur par défaut dans un `catch` (ou un `handleError` de Stream) journalise l'erreur avant de rendre le repli : un repli silencieux cache la panne. (learn 2026-11-09, swallowed_error_without_log, 2 runs)
- `Left` = erreur (`ErrorEntity`), `Right` = succès
- Les **data sources remote** retournent `Future<Either<ErrorEntity, T>>` — ils catchent et wrappent les erreurs
- Les **repositories** propagent les `Either` des data sources (pas de try/catch dans le repo)
- Les **use cases** propagent les `Either` et peuvent les combiner via `flatMap` / `flatMapAsync` (extensions dans `package:core/either_extensions.dart`)
- Pour les appels API, utiliser `DataLoader.invoke()` (`ref.watch(dataLoaderProvider)`) qui wrappe Dio et retourne `Either<ErrorEntity, T>` automatiquement
- Dans le **BLoC**, `fold()` le `Either` pour émettre le bon state : `result.fold((error) => ErrorState(error), (data) => LoadedState(data))`

## Patterns Stream vs Future

- **Remote data sources** → `Future<Either<ErrorEntity, T>>` pour les appels API, parfois `Stream<Either<...>>` pour les opérations longues (download/upload progress)
- **Local data sources** → `Stream<T>` pour les lectures réactives (watch), `Future<void>` pour les écritures — **pas de Either** (la lecture locale ne fail pas de façon récupérable)
- **Repositories** → propagent le type du data source sous-jacent

---

## Emplacement cible

Le feature package est créé dans `features/{feature_name}/` (relatif à la racine du projet).

## Conventions tranchées par Thibault

Tirées de ses réponses aux pipelines (`~/.claude/pipeline/answers.md`). Elles ne se reposent pas en question.

- Couches strictes : BLoC → use case → repository → data sources. Le repository combine les data sources ; pas de parsing JSON ni de persistance dans un use case ; on ne supprime jamais un use case appelé par un BLoC.
- Jamais `.first` ni `take(1)` sur un Stream de watch : ajouter une méthode `Future` au repository ou à la data source.
- Une écriture locale qui peut échouer (Isar, stockage, préférences, plugin) rend `Either<ErrorEntity, void>` depuis la data source, comme toute I/O.
- Un package tiers déjà exposé par `core` s'importe via `core`, pas en dépendance directe.
- Une nouvelle I/O transverse (détection ou ouverture d'app, plugin natif…) vit dans son propre package.
- Avant de créer un mécanisme, chercher comment c'est déjà fait ailleurs dans le code et le réutiliser.

## Leçons des runs

Tirées des revues de `/feature` et `/fix` par learn (`~/.claude/pipeline/learn.md`) : chacune a coûté une boucle dans plusieurs runs.

- Quand tu changes le comportement d'un symbole, mets à jour dans le même diff son commentaire, sa KDoc/dartdoc, le README du package et la doc projet qui le décrit : un commentaire qui décrit l'ancien comportement est un défaut. (learn 2026-10-27, stale_doc_after_change, 9 runs)
- Une règle métier, une borne, une formule ou un mapping n'existe qu'à un endroit : cherche l'existant (grep du nombre, du nom) avant d'en écrire un ; deux mappings qui doivent rester synchrones deviennent une seule fonction. (learn 2026-10-27, duplicated_rule_constant, 7 runs)
- Retire dans le même diff ce que ton changement rend inutile (variante, branche, paramètre, dépendance du pubspec, export) ; le barrel n'exporte que ce qu'un autre package consomme, jamais un état mutable ni une API dépréciée. (learn 2026-10-27, dead_code_after_change + barrel_overexport, 8 runs)
- Un invariant non évident (deux codes à garder synchrones, une borne imposée par une API, un choix qui déroge à l'archi) est écrit en une ligne de commentaire là où on pourrait le casser. (learn 2026-10-27, invariant_not_documented, 2 runs)
- Avant d'écrire un rendu ou un mécanisme (pose de clé, painter, wrapper), cherche s'il existe déjà dans la feature ou le design system et réutilise-le : deux façons de faire la même chose dans une feature sont un défaut. (learn 2026-11-02, same_render_logic_duplicated_in_feature, 2 runs)
