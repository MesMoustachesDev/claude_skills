# Create Feature Templates — Flutter / Clean Architecture

Modèles de fichiers d'un nouveau package. Les conventions qu'ils appliquent sont dans `.claude/rules/create_feature_rules.md` (chargé d'office) ; ce fichier-ci, dans `.claude/pipeline/`, n'est lu qu'à la création d'un package (Arthur, `/create_feature`). En cas d'écart, la règle l'emporte.

## Templates de fichiers

### pubspec.yaml

```yaml
name: '{feature_name}'
description: '{Feature Name} feature module'

environment:
  sdk: ^3.7.1

dependencies:
  flutter:
    sdk: flutter
  core:
    path: ../core
  # Ajouter d'autres features si nécessaire

resolution: workspace
```

Si **local data source** → ajouter `database: path: ../database` si le projet utilise Isar.

### Barrel file (`lib/{feature_name}.dart`)

```dart
library;

export 'src/injection/{feature_name}_di.dart';
export 'src/injection/{feature_name}_routes.dart'; // si UI
// Exporter domain entities et use cases si un autre package les consomme
```

N'exporte **jamais** les implémentations data layer.

### Entity (`lib/src/domain/model/{feature_name}_entity.dart`)

```dart
import 'package:core/equatable.dart';

class {FeatureName}Entity extends Equatable {
  const {FeatureName}Entity({
    // TODO: Add fields
  });

  @override
  List<Object?> get props => [/* TODO */];
}
```

### Repository interface (`lib/src/domain/repository/{feature_name}_repository.dart`)

```dart
import 'package:core/rx.dart';
import 'package:core/error/domain/model/error.dart';

abstract class {FeatureName}Repository {
  // TODO: Define repository contract
  //
  // Opérations remote (faillibles) → Either :
  // Future<Either<ErrorEntity, {FeatureName}Entity>> fetch{FeatureName}(int id);
  //
  // Lectures locales réactives → Stream (pas de Either) :
  // Stream<List<{FeatureName}Entity>> watch{FeatureName}s();
  // Stream<{FeatureName}Entity?> watch{FeatureName}ById(int id);
  //
  // Écritures locales → Future<void> :
  // Future<void> save{FeatureName}({FeatureName}Entity entity);
}
```

### Remote data source interface (`lib/src/domain/repository/{feature_name}_remote_data_source.dart`)

```dart
import 'package:core/rx.dart';
import 'package:core/error/domain/model/error.dart';

abstract class {FeatureName}RemoteDataSource {
  // TODO: Define remote data source contract
  // Les appels réseau retournent toujours Either<ErrorEntity, T>.
  // Exemple :
  // Future<Either<ErrorEntity, {FeatureName}DataModel>> fetch{FeatureName}(int id);
}
```

### Local data source interface (`lib/src/domain/repository/{feature_name}_local_data_source.dart`)

```dart
abstract class {FeatureName}LocalDataSource {
  // TODO: Define local data source contract
  //
  // Lectures réactives (watch) → Stream<T> :
  // Stream<List<{FeatureName}Entity>> watch{FeatureName}s();
  // Stream<{FeatureName}Entity?> watch{FeatureName}ById(int id);
  //
  // Écritures → Future<void> :
  // Future<void> save{FeatureName}({FeatureName}Entity entity);
  // Future<void> delete{FeatureName}(int id);
  //
  // Les lectures locales (Isar, SQLite) ne retournent PAS Either —
  // elles ne peuvent pas échouer de façon récupérable.
}
```

### Use case

**Si Future (remote)** (`lib/src/domain/usecase/get_{feature_name}_use_case.dart`) :
```dart
import 'package:core/rx.dart';
import 'package:core/error/domain/model/error.dart';

class Get{FeatureName}UseCase {
  const Get{FeatureName}UseCase({
    required this.{featureName}Repository,
  });

  final {FeatureName}Repository {featureName}Repository;

  // TODO: Define call method
  // Future<Either<ErrorEntity, {FeatureName}Entity>> call(int id) async {
  //   return {featureName}Repository.get{FeatureName}(id);
  // }
}
```

**Si Stream (local/watch)** (`lib/src/domain/usecase/watch_{feature_name}_use_case.dart`) :
```dart
class Watch{FeatureName}UseCase {
  const Watch{FeatureName}UseCase({
    required this.{featureName}Repository,
  });

  final {FeatureName}Repository {featureName}Repository;

  // TODO: Define call method
  // Stream<List<{FeatureName}Entity>> call() {
  //   return {featureName}Repository.watch{FeatureName}s();
  // }
}
```

**Si les deux** → générer un use case par type d'opération (ex: `Watch{FeatureName}UseCase` + `Fetch{FeatureName}UseCase`).

### Repository implementation (`lib/src/data/repository/{feature_name}_repository_impl.dart`)

```dart
class {FeatureName}RepositoryImpl implements {FeatureName}Repository {
  const {FeatureName}RepositoryImpl({
    // Injecter les data sources nécessaires
  });

  // TODO: Implement repository methods
}
```

Injecte `{FeatureName}RemoteDataSource` et/ou `{FeatureName}LocalDataSource` selon les choix.

### Remote data source impl (`lib/src/data/datasource/{feature_name}_remote_data_source_impl.dart`)

```dart
import 'package:core/rx.dart';
import 'package:core/error/domain/model/error.dart';
import 'package:core/load_from_remote.dart';

class {FeatureName}RemoteDataSourceImpl implements {FeatureName}RemoteDataSource {
  const {FeatureName}RemoteDataSourceImpl({
    required this.dataLoader,
    required this.client, // Dio client authentifié
  });

  final DataLoader dataLoader;
  final Dio client;

  // TODO: Implement remote calls
  // Utilise dataLoader.invoke() qui retourne Either<ErrorEntity, T> :
  //
  // @override
  // Future<Either<ErrorEntity, {FeatureName}DataModel>> fetch{FeatureName}(int id) {
  //   return dataLoader.invoke(
  //     defaultErrorMessage: 'Failed to fetch {feature_name}',
  //     request: () => client.get('/v1/endpoint/$id'),
  //     fromJson: {FeatureName}DataModel.fromJson,
  //     requestKey: 'fetch_{feature_name}_$id',
  //   );
  // }
}
```

### Local data source impl (`lib/src/data/datasource/{feature_name}_local_data_source_impl.dart`)

```dart
class {FeatureName}LocalDataSourceImpl implements {FeatureName}LocalDataSource {
  const {FeatureName}LocalDataSourceImpl();

  // TODO: Implement local storage operations
}
```

### Mapper (`lib/src/data/mapper/{feature_name}_mapper.dart`)

```dart
// Extensions pour convertir entre data models et domain entities
// TODO: Add mapper extensions
```

### DI (`lib/src/injection/{feature_name}_di.dart`)

```dart
import 'package:core/flutter_riverpod.dart';
```

Ordre des providers : data sources → repository → use cases → BLoC.

```dart
// Riverpod 3. En 2.x : Provider.autoDispose<T>((ref) => …) à la place de isAutoDispose: true.
final _remoteDataSourceProvider = Provider<{FeatureName}RemoteDataSource>(
  (ref) => {FeatureName}RemoteDataSourceImpl(dataLoader: ref.watch(dataLoaderProvider)),
  isAutoDispose: true,
);

final _repositoryProvider = Provider<{FeatureName}Repository>(
  (ref) => {FeatureName}RepositoryImpl(remoteDataSource: ref.watch(_remoteDataSourceProvider)),
  isAutoDispose: true,
);

final get{FeatureName}UseCaseProvider = Provider<Get{FeatureName}UseCase>(
  (ref) => Get{FeatureName}UseCase({featureName}Repository: ref.watch(_repositoryProvider)),
);

final {featureName}BlocProvider = Provider<{FeatureName}Bloc>(
  (ref) {
    final bloc = {FeatureName}Bloc(get{FeatureName}UseCase: ref.watch(get{FeatureName}UseCaseProvider));
    ref.onDispose(bloc.close);
    return bloc;
  },
  isAutoDispose: true,
);
```

- Data sources et repository : privés, auto-dispose
- Use cases : publics, `Provider`
- BLoC : public, auto-dispose + `ref.onDispose(bloc.close)`, avec `.family` si paramétré. Lu
  seulement par les routes de la feature (et ses tests), jamais par une vue

### Routes (`lib/src/injection/{feature_name}_routes.dart`)

La route est le point de composition de l'écran : elle lit le provider du BLoC et le pose au-dessus de
la page. Chemins exportés en constantes : une autre feature navigue par le chemin, sans importer la page.

```dart
import 'package:core/flutter_bloc.dart';
import 'package:core/flutter_riverpod.dart';
import 'package:core/go_router.dart';

abstract final class {FeatureName}Paths {
  static const root = '/{feature_name}';
}

final {featureName}Routes = <RouteBase>[
  GoRoute(
    path: {FeatureName}Paths.root,
    builder: (context, state) => Consumer(
      builder: (context, ref, _) => BlocProvider.value(
        value: ref.watch({featureName}BlocProvider),
        child: const {FeatureName}Page(),
      ),
    ),
  ),
];
```

- Paramètre de route → provider `.family`, lu avec `state.pathParameters` / `state.extra` ici, jamais
  dans la page.
- Une sheet ou un dialogue ouvert depuis une autre feature : la feature exporte, dans ce même fichier,
  une fonction `show{FeatureName}Sheet(BuildContext context, WidgetRef ref)` qui lit le provider et
  passe le BLoC à la vue. L'appelant ne connaît ni le BLoC ni le provider.
- Le router de l'app assemble : `GoRouter(routes: [...homeRoutes, ...{featureName}Routes])`.
- Adapter l'import de go_router à ce que `core` exporte ; avec `go_router_builder`, les
  `@TypedGoRoute` se déclarent ici de la même façon, avec leur `part`.

### BLoC Event (`lib/src/presentation/bloc/{feature_name}_event.dart`)

```dart
import 'package:core/equatable.dart';

sealed class {FeatureName}Event extends Equatable {
  const {FeatureName}Event();

  @override
  List<Object?> get props => [];
}
```

### BLoC State (`lib/src/presentation/bloc/{feature_name}_state.dart`)

```dart
import 'package:core/equatable.dart';

sealed class {FeatureName}State extends Equatable {
  const {FeatureName}State();
}

final class {FeatureName}Initial extends {FeatureName}State {
  const {FeatureName}Initial();

  @override
  List<Object?> get props => [];
}
```

### BLoC (`lib/src/presentation/bloc/{feature_name}_bloc.dart`)

```dart
import 'package:core/flutter_bloc.dart';

class {FeatureName}Bloc extends Bloc<{FeatureName}Event, {FeatureName}State> {
  {FeatureName}Bloc() : super(const {FeatureName}Initial()) {
    on<{FeatureName}Event>((event, emit) async {
      // TODO: Handle events with switch expression
    });
  }
}
```

### Page (`lib/src/presentation/ui/{feature_name}_page.dart`)

```dart
import 'package:flutter/material.dart';

class {FeatureName}Page extends StatelessWidget {
  const {FeatureName}Page({super.key});

  @override
  Widget build(BuildContext context) {
    // TODO: Implement page
    return const Placeholder();
  }
}
```

- Si BLoC → la page lit le BLoC posé par sa route (`BlocBuilder<{FeatureName}Bloc, {FeatureName}State>`,
  `context.read<{FeatureName}Bloc>()`) ; elle n'importe pas le DI. En test de widget, on l'enveloppe
  dans un `BlocProvider.value` avec un BLoC réel sur use cases mockés, sans `ProviderScope`.
- Si pas de BLoC → la page utilise `ConsumerWidget` avec Riverpod

## Infrastructure de test

Générer un fichier de test de base avec les mocks et le `setUp`, **sans tests fonctionnels** (le dev utilisera `/create_test` une fois la logique implémentée).

### Test du use case (`test/src/domain/usecase/get_{feature_name}_use_case_test.dart`)

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:{feature_name}/src/domain/repository/{feature_name}_repository.dart';
import 'package:{feature_name}/src/domain/usecase/get_{feature_name}_use_case.dart';

class _Mock{FeatureName}Repository extends Mock
    implements {FeatureName}Repository {}

void main() {
  late Get{FeatureName}UseCase sut;
  late _Mock{FeatureName}Repository mockRepository;

  setUp(() {
    mockRepository = _Mock{FeatureName}Repository();
    sut = Get{FeatureName}UseCase(
      {featureName}Repository: mockRepository,
    );
  });

  // TODO: Implement tests when use case logic is written.
  // Use /create_test to generate intent-driven tests.
}
```

### Test du BLoC (`test/src/presentation/bloc/{feature_name}_bloc_test.dart`)

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:{feature_name}/src/presentation/bloc/{feature_name}_bloc.dart';
import 'package:{feature_name}/src/presentation/bloc/{feature_name}_event.dart';
import 'package:{feature_name}/src/presentation/bloc/{feature_name}_state.dart';

// TODO: Add mock classes for BLoC dependencies

void main() {
  late {FeatureName}Bloc sut;

  setUp(() {
    sut = {FeatureName}Bloc();
  });

  tearDown(() {
    sut.close();
  });

  test('initial state is {FeatureName}Initial', () {
    expect(sut.state, isA<{FeatureName}Initial>());
  });

  // TODO: Implement tests when BLoC logic is written.
  // Use /create_test to generate intent-driven tests.
}
```

### Test du repository impl (`test/src/data/repository/{feature_name}_repository_impl_test.dart`)

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:{feature_name}/src/data/repository/{feature_name}_repository_impl.dart';
// TODO: Import data source interfaces

// TODO: Add mock classes for data sources

void main() {
  late {FeatureName}RepositoryImpl sut;

  setUp(() {
    // TODO: Initialize mocks and SUT
  });

  // TODO: Implement tests when repository logic is written.
  // Use /create_test to generate intent-driven tests.
}
```

## Post-génération

Avertir l'utilisateur qu'il doit ajouter la feature au `pubspec.yaml` racine :

```yaml
workspace:
  - features/{feature_name}
```

Et si l'app principale doit l'importer :

```yaml
dependencies:
  {feature_name}:
    path: features/{feature_name}
```

Si la feature a une UI : ajouter `...{featureName}Routes` à la liste des routes du router de l'app.
