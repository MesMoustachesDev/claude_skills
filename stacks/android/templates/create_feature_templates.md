# Create Feature Templates — Android natif / Clean Architecture

Modèles de fichiers d'un nouveau package. Les conventions qu'ils appliquent sont dans `.claude/rules/create_feature_rules.md` (chargé d'office) ; ce fichier-ci, dans `.claude/pipeline/`, n'est lu qu'à la création d'un package (Arthur, `/create_feature`). En cas d'écart, la règle l'emporte.

## Gabarits de fichiers

### Entité (`domain/{Name}.kt`)

```kotlin
package {paquet}.{feature_name}.domain

data class {Name}(
    val id: String,
    val title: String,
)
```

### Repository (`domain/{Name}Repository.kt`)

```kotlin
package {paquet}.{feature_name}.domain

interface {Name}Repository {
    suspend fun fetch(id: String): Result<{Name}>
}
```

### Use case (`domain/Get{Name}UseCase.kt`)

```kotlin
package {paquet}.{feature_name}.domain

import javax.inject.Inject

class Get{Name}UseCase @Inject constructor(
    private val repository: {Name}Repository,
) {
    suspend operator fun invoke(id: String): Result<{Name}> = TODO()
}
```

### Repository impl (`data/{Name}RepositoryImpl.kt`)

```kotlin
package {paquet}.{feature_name}.data

import {paquet}.{feature_name}.domain.{Name}
import {paquet}.{feature_name}.domain.{Name}Repository
import javax.inject.Inject

class {Name}RepositoryImpl @Inject constructor(
    private val remote: {Name}RemoteDataSource,
) : {Name}Repository {
    override suspend fun fetch(id: String): Result<{Name}> = TODO()
}
```

### DI (`di/{Name}Module.kt`)

```kotlin
package {paquet}.{feature_name}.di

import dagger.Binds
import dagger.Module
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent

@Module
@InstallIn(SingletonComponent::class)
internal abstract class {Name}Module {
    @Binds abstract fun repository(impl: {Name}RepositoryImpl): {Name}Repository
    @Binds abstract fun remote(impl: {Name}RemoteDataSourceImpl): {Name}RemoteDataSource
}
```

### UiState, UiEvent, TestTags (`ui/`)

```kotlin
sealed interface {Name}UiState {
    data object Loading : {Name}UiState
    data class Loaded(val item: {Name}) : {Name}UiState
    data object Empty : {Name}UiState
    data object Error : {Name}UiState
}

sealed interface {Name}UiEvent {
    data object Retry : {Name}UiEvent
}

object {Name}TestTags {
    const val SCREEN = "{feature_name}_screen"
    const val ERROR_RETRY = "{feature_name}_error_retry"
}
```

### ViewModel (`ui/{Name}ViewModel.kt`)

```kotlin
@HiltViewModel
class {Name}ViewModel @Inject constructor(
    private val get{Name}: Get{Name}UseCase,
    savedStateHandle: SavedStateHandle,
) : ViewModel() {
    private val _uiState = MutableStateFlow<{Name}UiState>({Name}UiState.Loading)
    val uiState: StateFlow<{Name}UiState> = _uiState.asStateFlow()

    fun onEvent(event: {Name}UiEvent): Unit = TODO()
}
```

### Écran (`ui/{Name}Screen.kt`)

```kotlin
@Composable
fun {Name}Route(viewModel: {Name}ViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    {Name}Screen(state, viewModel::onEvent)
}

@Composable
fun {Name}Screen(state: {Name}UiState, onEvent: ({Name}UiEvent) -> Unit) {
    TODO()
}

@Preview
@Composable
private fun {Name}ScreenErrorPreview() = AppTheme { {Name}Screen({Name}UiState.Error) {} }
```

### `build.gradle.kts` (sans plugin de convention)

```kotlin
plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.hilt)
    alias(libs.plugins.ksp)
}

android {
    namespace = "{paquet}.{feature_name}"
    testOptions { unitTests.isIncludeAndroidResources = true }
}

dependencies {
    implementation(project(":core"))
    implementation(project(":designsystem"))
    implementation(libs.hilt.android)
    ksp(libs.hilt.compiler)
    testImplementation(libs.junit)
    testImplementation(libs.mockk)
    testImplementation(libs.turbine)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.compose.ui.test.junit4)
}
```
