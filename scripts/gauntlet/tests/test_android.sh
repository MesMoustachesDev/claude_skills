#!/usr/bin/env bash
# Repro — les checks du gauntlet pour un module Android (stacks/android/, plan langages point 6).
#   Gradle est simulé (fake_gradle.sh : rapports JUnit, lint, ktlint, detekt, Kover, pitest d'après des marqueurs
#   FAKE_* dans les sources) ; test_android_gradle.sh rejoue une partie avec le vrai Gradle, hors ligne.
#   - chaque check Android juge ce qu'il doit (compilation, lint, format, tests, rouge, couverture, mutation,
#     stubs, couches, design system, chaînes, strings.xml, hygiène, README) ;
#   - un outil absent du projet (ni ktlint ni Spotless, ni Kover ni JaCoCo, pas de pitest) : [N/A], jamais vert ;
#   - un check que seul Flutter a (build_runner) : [N/A] ;
#   - test_plan, test_plan_match : test_plan.py lit les chemins et les noms de test Kotlin (JUnit, Cucumber), et un
#     .feature nommé dans le build.gradle.kts du module (générateur Gherkin) compte sans méthode du même nom ;
#   - qa : une feature sans @Composable dans son périmètre passe par les verdicts de qa.md, pas par Maestro ;
#   - qa : l'app d'une autre feature (qa_app : build, APK, appId, AVD, flows), reuse par nom d'AVD ou serial,
#     seed.sh avant chaque flow, sélection includeTags / flowsOrder de config.yaml (qa_flows.py) ;
#   - dedup_candidates : kotlin_dedup.py rapproche les ajouts du module des déclarations du repo ;
#   - gradle_run.sh qualifie les tâches par le module et traduit un fichier de test en --tests ;
#   - gradle_run.sh lance Gradle sous `mise x --` quand la racine Gradle a un mise.toml (mise = off : jamais).
source "$(dirname "$0")/fixture.sh"
FAKE_GRADLE="$TESTS_DIR/fake_gradle.sh"
RUNNER="$TESTS_DIR/../../../stacks/android/gradle_run.sh"

R="$TMP_ROOT/repo"; mk_repo "$R"
M=feature/login; P="$R/$M"; K="src/main/kotlin/com/x/login"; T="src/test/kotlin/com/x/login"
mkdir -p "$R/.claude/rules" "$R/.claude/pipeline" "$P/$K/domain" "$P/$K/data" "$P/$K/ui" "$P/$T/ui" "$P/src/main/res/values" "$P/src/main/res/values-en"
cat > "$R/.claude/pipeline/feature_pipeline.md" <<EOF
# test
\`\`\`ini
gradle = $FAKE_GRADLE
package_path = feature/{name}
features_root = feature
base_branch = develop
qa.platforms =
stub.include = src/main/**/data/*Impl.kt
deps.domain =
deps.data = domain
deps.presentation = domain
deps.injection = domain, data, presentation
ds.forbidden = Color\(0x, [0-9]+\.dp
ds.imports = com.x.design.
mutation.include = src/main/**.kt
readme.sections = ^## But
threshold.coverage_changed = 90
threshold.mutation = 80
\`\`\`
EOF
echo 'include(":feature:login")' > "$R/settings.gradle.kts"
plugins_all='plugins {
  id("com.android.library")
  id("org.jlleitschuh.gradle.ktlint")
  id("org.jetbrains.kotlinx.kover")
  id("io.gitlab.arturbosch.detekt")
  id("info.solidsoft.pitest")
}'
printf '%s\n' "$plugins_all" > "$P/build.gradle.kts"
printf 'package com.x.login.domain\n\ninterface LoginRepository {\n    suspend fun login(user: String): Result<Unit>\n}\n' > "$P/$K/domain/LoginRepository.kt"
printf 'package com.x.login.data\n\nimport com.x.login.domain.LoginRepository\n\nclass LoginRepositoryImpl : LoginRepository {\n    override suspend fun login(user: String): Result<Unit> = TODO()\n}\n' > "$P/$K/data/LoginRepositoryImpl.kt"
printf 'package com.x.login.ui\n\nimport com.x.design.AppTheme\n\nfun LoginScreen() {\n    val title = 1\n}\n' > "$P/$K/ui/LoginScreen.kt"
printf 'package com.x.login.ui\n\nclass LoginScreenTest {\n    fun works() = Unit\n}\n' > "$P/$T/ui/LoginScreenTest.kt"
printf '<resources>\n    <string name="login_title">Connexion</string>\n</resources>\n' > "$P/src/main/res/values/strings.xml"
printf '<resources>\n    <string name="login_title">Sign in</string>\n</resources>\n' > "$P/src/main/res/values-en/strings.xml"
printf '# login\n\n## But\nSe connecter.\n' > "$P/README.md"
commit "$R" base >/dev/null
git -C "$R" checkout -q -b feature/login

run_c() { OUT="$(cd "$R" && GAUNTLET_MODE=create GAUNTLET_PACKAGE="$M" bash "$GAUNTLET" "$@" 2>&1)"; RC=$?; }
run_x() { OUT="$(cd "$R" && GAUNTLET_MODE=extend GAUNTLET_PACKAGE="$M" bash "$GAUNTLET" "$@" 2>&1)"; RC=$?; }
json() { OUT="$(jq -c "$1" "$R/.claude/features/login/.gauntlet/last_$2.json")"; }
reset() { git -C "$R" checkout -q -- . && git -C "$R" clean -qfd -e .claude; }

echo "gradle_run.sh — tâches du module, type, fichiers de test"
OUT="$(cd "$P" && bash "$RUNNER" --where)"; expect_out "$(printf ':feature:login\tandroid')" "--where : chemin Gradle du module, android"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 STACK_CFG="$R/.claude/pipeline/feature_pipeline.md" bash "$RUNNER" :@unitTest --continue "$T/ui/LoginScreenTest.kt")"
expect_out ":feature:login:testDebugUnitTest --continue --tests com.x.login.ui.LoginScreenTest" ":@unitTest et --tests <classe>"
expect_out "$FAKE_GRADLE" "la commande gradle de la config du projet"
expect_out "test_logging.gradle" "init script : le message d'assertion d'un test rouge sur la console"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 bash "$RUNNER" :@unitTest -x :feature:login:processDebugGoogleServices)"
expect_out " -x :feature:login:processDebugGoogleServices" "une tâche déjà qualifiée par le module n'est pas préfixée deux fois"
echo "gradle_run.sh — mise.toml à la racine Gradle : Gradle sous mise x"
FAKE_MISE="$TMP_ROOT/bin/mise"; mkdir -p "$TMP_ROOT/bin"
printf '#!/usr/bin/env bash\n[ "$1 $2 $3" = "x -- java" ] && { echo "openjdk 21"; exit 0; }\n[ "$1" = x ] && [ "$2" = -- ] && { shift 2; echo "FAKE_MISE_X"; exec "$@"; }\necho "mise 2026.11.0"\n' > "$FAKE_MISE"; chmod +x "$FAKE_MISE"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 MISE="$FAKE_MISE" bash "$RUNNER" :@unitTest)"
expect_no_out " x -- " "sans mise.toml : Gradle tel quel"
printf '[tools]\njava = "temurin-21"\n' > "$R/mise.toml"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 MISE="$FAKE_MISE" bash "$RUNNER" :@unitTest)"
expect_out "$FAKE_MISE x -- $FAKE_GRADLE :feature:login:testDebugUnitTest" "mise.toml : Gradle sous mise x --"
OUT="$(cd "$P" && GRADLE="echo GRADLE_RAN" MISE="$FAKE_MISE" bash "$RUNNER" :@unitTest)"
expect_out "FAKE_MISE_X" "le vrai lancement passe par mise x"; expect_out "GRADLE_RAN :feature:login:testDebugUnitTest" "puis Gradle"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 MISE="$TMP_ROOT/bin/absent" bash "$RUNNER" :@unitTest 2>&1)"
expect_out "introuvable (brew install mise)" "mise.toml sans mise : avertissement"; expect_no_out " x -- " "et Gradle tel quel"
printf '```ini\nmise = off\n```\n' > "$TMP_ROOT/cfg_off.md"
OUT="$(cd "$P" && PATH="$TMP_ROOT/bin:$PATH" GRADLE_RUN_DRY=1 STACK_CFG="$TMP_ROOT/cfg_off.md" bash "$RUNNER" :@unitTest)"
expect_no_out " x -- " "mise = off dans la config du projet : jamais mise"
OUT="$(cd "$P" && PATH="$TMP_ROOT/bin:$PATH" GRADLE_RUN_DRY=1 bash "$RUNNER" :@unitTest)"
expect_out "mise x -- $FAKE_GRADLE" "défaut du langage : mise trouvé dans le PATH"
rm -f "$R/mise.toml"

printf 'plugins { kotlin("jvm") }\n' > "$P/build.gradle.kts"
OUT="$(cd "$P/$K" && GRADLE_RUN_DRY=1 bash "$RUNNER" :@unitTest :@compile)"
expect_out ":feature:login:test :feature:login:compileTestKotlin" "module Kotlin/JVM : test et compileTestKotlin, depuis un sous-dossier"
reset

echo "analyze — compilation, lint, detekt, au périmètre"
run_c analyze login; expect_rc 0 "module propre"; expect_no_out "[N/A]" "analyze a une version Android"
printf '\nval broken = FAKE_COMPILE_ERROR\n' >> "$P/$K/ui/LoginScreen.kt"
run_c analyze login; expect_rc 1 "une erreur de compilation bloque"; expect_out "$K/ui/LoginScreen.kt:9: Unresolved reference" "l'erreur est nommée, chemin du module"
reset; printf '\n// FAKE_LINT\n' >> "$P/$K/ui/LoginScreen.kt"
run_c analyze login; expect_rc 1 "une issue lint dans le périmètre bloque"; expect_out "FakeLint" "l'issue est nommée"
commit "$R" "lint existant" >/dev/null; git -C "$R" checkout -q develop; git -C "$R" merge -q --ff-only feature/login; git -C "$R" checkout -q feature/login
printf 'fun other() = 2\n' >> "$P/$K/domain/LoginRepository.kt"
run_x analyze login; expect_rc 0 "extend : l'issue lint d'une ligne non touchée ne bloque pas"; expect_out "hors périmètre (préexistantes)" "elle est dite préexistante"
reset; printf '\n// FAKE_DETEKT\n' >> "$P/$K/domain/LoginRepository.kt"
run_x analyze login; expect_rc 1 "detekt appliqué : une issue sur une ligne ajoutée bloque"; expect_out "LongMethod" "la règle detekt est nommée"
reset; printf '\nfun call() = FAKE_DEPRECATED\n' >> "$P/$K/ui/LoginScreen.kt"
run_x deprecated_api login; expect_rc 1 "deprecated_api : une API dépréciée sur une ligne ajoutée"; expect_out "is deprecated" "le message du compilateur"
reset

echo "format — ktlint du projet, sinon non applicable"
printf '\n// FAKE_FORMAT\n' >> "$P/$K/ui/LoginScreen.kt"
run_x format login; expect_rc 1 "ktlint : un fichier du périmètre à formater"; expect_out "$K/ui/LoginScreen.kt" "le fichier est nommé"
run_x format:test login; expect_rc 0 "format:test ne juge que les tests"
reset; sed -i.bak '/ktlint/d' "$P/build.gradle.kts"; rm -f "$P/build.gradle.kts.bak"
printf '\n// FAKE_FORMAT\n' >> "$P/$K/ui/LoginScreen.kt"
run_x format login; expect_rc 0 "sans formateur : ne bloque pas"; expect_out "[N/A]  format : non applicable à ce package" "format dit non applicable"
json '[.not_applicable, .passed]' format; expect_out '[["format"],[]]' "last_format.json : non applicable, pas passé"
reset

echo "test, red_check, test_names — rapports JUnit"
run_c test login; expect_rc 0 "suite verte"; expect_out "1 test(s), 0 échec(s)" "le test JUnit est compté"
run_c red_check login; expect_rc 1 "red_check : un fichier tout vert bloque"; expect_out "tout vert : $T/ui/LoginScreenTest.kt" "le fichier est nommé"
PJ="$R/.claude/features/login/pipeline.json"; mkdir -p "${PJ%/*}"; [ -f "$PJ" ] && cp "$PJ" "$PJ.bak" || echo '{}' > "$PJ.bak"
jq --arg f "$T/ui/LoginScreenTest.kt" '.red_accept_green = [{file: $f, reason: "ressources posées au scaffold"}]' "$PJ.bak" > "$PJ"
run_c red_check login; expect_rc 0 "red_check : un fichier tout vert accepté par Thibault ne bloque plus"
expect_out "tout vert, accepté par Thibault : $T/ui/LoginScreenTest.kt (ressources posées au scaffold)" "il reste signalé, avec sa raison"
mv "$PJ.bak" "$PJ"
printf '// FAKE_FAIL\n' >> "$P/$T/ui/LoginScreenTest.kt"
run_c red_check login; expect_rc 0 "red_check : rouge dans chaque fichier"
sed -i.bak 's#// FAKE_FAIL#// FAKE_SETUP_FAIL#' "$P/$T/ui/LoginScreenTest.kt"; rm -f "$P/$T/ui/LoginScreenTest.kt.bak"
run_c red_check login; expect_rc 1 "red_check : un échec du montage (MockKException) bloque"
expect_out "no answer found for: Repo(#1).load()" "le message de l'exception est nommé"
sed -i.bak 's#// FAKE_SETUP_FAIL#// FAKE_FAIL#' "$P/$T/ui/LoginScreenTest.kt"; rm -f "$P/$T/ui/LoginScreenTest.kt.bak"
run_c test login; expect_rc 1 "test : l'échec bloque"; expect_out "✗ $T/ui/LoginScreenTest.kt" "le fichier rouge est nommé"
PJ="$R/.claude/features/login/pipeline.json"; mkdir -p "${PJ%/*}"; [ -f "$PJ" ] && cp "$PJ" "$PJ.bak2" || echo '{}' > "$PJ.bak2"
jq --arg f "$T/ui/LoginScreenTest.kt" '.known_failures = [{file: $f, reason: "rouge sur la base"}]' "$PJ.bak2" > "$PJ"
run_c test login; expect_rc 0 "test : un fichier rouge sur la base (known_failures) ne bloque pas"
expect_out "~ $T/ui/LoginScreenTest.kt" "il reste signalé comme dette"
mv "$PJ.bak2" "$PJ"
run_c test_names login; expect_file_has "$R/.claude/features/login/tests.md" "## $T/ui/LoginScreenTest.kt" "tests.md liste le fichier de test"
reset

echo "coverage — Kover, lignes ajoutées"
printf 'fun covered() = 1\n' >> "$P/$K/domain/LoginRepository.kt"
run_x coverage login; expect_rc 0 "ligne ajoutée couverte"; expect_out "1/1 (100.0%)" "le compte est fait sur les lignes ajoutées"
printf 'fun notCovered() = 2 // FAKE_UNCOVERED\n' >> "$P/$K/domain/LoginRepository.kt"
run_x coverage login; expect_rc 1 "une ligne ajoutée non couverte sous le seuil bloque"; expect_out "✗ $M/$K/domain/LoginRepository.kt:" "la ligne est nommée"
sed -i.bak '/kover/d' "$P/build.gradle.kts"; rm -f "$P/build.gradle.kts.bak"
run_x coverage login; expect_rc 0 "sans Kover ni JaCoCo : ne bloque pas"; expect_out "[N/A]  coverage" "coverage dit non applicable"
reset

echo "mutation — pitest"
printf 'fun isAdult(age: Int) = age >= 18 // FAKE_SURVIVOR\n' >> "$P/$K/domain/LoginRepository.kt"
run_x mutation login; expect_rc 1 "un survivant sous le seuil bloque"; expect_out "SURVIVED" "le survivant est listé"
expect_file_has "$R/.claude/features/login/.gauntlet/mutation_survivors.txt" "ConditionalsBoundary" "mutation_survivors.txt"
sed -i.bak '/pitest/d' "$P/build.gradle.kts"; rm -f "$P/build.gradle.kts.bak"
run_x mutation login; expect_rc 0 "sans pitest : ne bloque pas"; expect_out "[N/A]  mutation" "mutation dit non applicable"
reset

echo "stubs — TODO(), NotImplementedError"
run_c stub_check login; expect_rc 0 "stub_check : l'impl est un TODO()"
run_c no_stubs login; expect_rc 1 "no_stubs : le TODO() reste"; expect_out "LoginRepositoryImpl.kt:6" "la ligne est nommée"
printf 'package com.x.login.data\n\nimport com.x.login.domain.LoginRepository\n\nclass LoginRepositoryImpl : LoginRepository {\n    // TODO(#12) cache\n    override suspend fun login(user: String): Result<Unit> {\n        return Result.success(Unit)\n    }\n}\n' > "$P/$K/data/LoginRepositoryImpl.kt"
run_c no_stubs login; expect_rc 0 "no_stubs : un commentaire // TODO n'est pas un stub"
run_c stub_check login; expect_rc 1 "stub_check : une fonction implémentée avant les tests bloque"; expect_out "fun login" "la fonction est nommée"
reset
echo "no_temp_markers — un log [DEBUG_ISSUE] oublié (le /fix le cherche, la feature aussi)"
run_c no_temp_markers login; expect_rc 0 "no_temp_markers : rien à retirer"
printf 'package com.x.login.ui\n\nimport android.util.Log\n\nfun LoginScreen() {\n    Log.d("x", "[DEBUG_ISSUE] title")\n}\n' > "$P/$K/ui/LoginScreen.kt"
run_c no_temp_markers login; expect_rc 1 "no_temp_markers : un log [DEBUG_ISSUE] bloque"; expect_out "LoginScreen.kt:6" "la ligne est nommée"
reset
echo "spec_lint — symboles et testTags Kotlin"
S="$TMP_ROOT/speclint"; mkdir -p "$S/feat/src/main/java/x/domain" "$S/ui/src/main/java/x/ui"
printf 'package x.domain\n\ninterface OpenSettingsUseCase {\n    operator fun invoke(): Result<Unit>\n}\n' > "$S/feat/src/main/java/x/domain/OpenSettingsUseCase.kt"
printf 'package x.domain\n\nobject FeatTestTags {\n    const val OPEN = "feat_open"\n}\n' > "$S/feat/src/main/java/x/domain/FeatTestTags.kt"
printf 'package x.ui\n\nclass LocationText\n' > "$S/ui/src/main/java/x/ui/LocationText.kt"
printf '# Spec\n## 4. Scénarios\n  Scenario: opens\n    When I tap "feat_open" then "feat_close"\n## 5. Contrats\n| `OpenSettingsUseCase`, `LocationText`, `Result` | C1 |\n## 6. Données\n`OpenSettingsUseCase.kt`, `Result.success`, `OpenSettingsUseCase.invoke`, `FeatTestTags.OPEN`\n' > "$S/spec.md"
OUT="$(SPEC_LINT_EXT=".kt,.kts,.java" python3 "$TESTS_DIR/../spec_lint.py" "$S/spec.md" "$S/feat" "$S" - 40960 2>&1)"
expect_out "1 fichier(s) de clés" "spec_lint lit le *TestTags.kt du package"
expect_out "clé 'feat_close'" "une clé absente du TestTags est signalée"
expect_no_out "clé 'feat_open'" "une clé du TestTags n'est pas signalée"
expect_no_out '`OpenSettingsUseCase`, introuvable' "un symbole Kotlin du package est indexé"
expect_no_out '`LocationText`, introuvable' "un symbole Kotlin d'un autre module est indexé"
expect_no_out "Result" "Result (Kotlin) et Result.success ne sont pas des contrats du workspace"
expect_no_out "membre kt" "Fichier.kt n'est pas un Classe.membre"
G="$TMP_ROOT/globs"; mkdir -p "$G/src/main/java/x/domain/sub"; touch "$G/src/main/java/x/domain/AUseCase.kt" "$G/src/main/java/x/domain/sub/BUseCase.kt"
OUT="$(bash -c 'source "$1" >/dev/null 2>&1; expand_globs "$2" "src/main/**/domain/**/*UseCase.kt"' _ "$TESTS_DIR/../lib.sh" "$G")"
expect_out "src/main/java/x/domain/AUseCase.kt" "expand_globs : domain/**/ vaut aussi zéro dossier (use case posé dans domain/)"
expect_out "src/main/java/x/domain/sub/BUseCase.kt" "expand_globs : domain/**/ traverse les sous-dossiers"

echo "error_handling, deps — couches"
printf '\nfun f() { try { g() } catch (e: Exception) { } }\n' >> "$P/$K/ui/LoginScreen.kt"
run_c error_handling login; expect_rc 1 "try/catch dans ui bloque"; expect_out "$K/ui/LoginScreen.kt" "le fichier est nommé"
reset; printf '\nfun f() = runCatching { 1 }\n' >> "$P/$K/data/LoginRepositoryImpl.kt"
run_c error_handling login; expect_rc 0 "runCatching dans data est permis"
reset
printf 'package com.x.login.domain\n\nimport android.content.Context\nimport com.x.login.data.LoginRepositoryImpl\n\nclass Login\n' > "$P/$K/domain/Login.kt"
printf 'package com.x.login.ui\n\nimport com.x.login.domain.LoginUseCase\n\nclass LoginViewModel(private val login: LoginUseCase)\n' > "$P/$K/ui/LoginViewModel.kt"
printf 'package com.x.login.ui\n\nimport com.x.design.AppTheme\nimport com.x.login.domain.LoginRepository\n\nfun Header(repo: LoginRepository, u: LoginUseCase) = Unit\n' > "$P/$K/ui/Header.kt"
run_c deps login; expect_rc 1 "deps : violations bloquent"
expect_out "domain → data interdit" "domain n'importe pas data"; expect_out "domaine impur : pas d'Android" "domain sans android.*"
expect_out "presentation → repository (LoginRepository)" "la présentation ne voit aucun repository"
expect_no_out "LoginViewModel.kt" "le ViewModel peut appeler un use case"
reset

echo "design system, chaînes, strings.xml"
printf '\nfun Box() { val c = Color(0xFF00FF00); val p = 16.dp }\n' >> "$P/$K/ui/LoginScreen.kt"
run_c design_system login; expect_rc 1 "valeurs visuelles en dur"; expect_out "Color(0xFF00FF00)" "la ligne est nommée"
reset; printf 'package com.x.login.ui\n\nfun ProfileScreen() = Unit\n' > "$P/$K/ui/ProfileScreen.kt"
run_c design_system login; expect_rc 1 "un écran sans import du design system"; expect_out "ProfileScreen.kt n'importe pas le design system" "l'écran est nommé"
# Un module téléphone et son propre design system : ds.imports.<module> remplace ds.imports pour lui.
printf 'package com.x.login.ui\n\nimport com.x.phone.theme.AppTheme\n\nfun ProfileScreen() = Unit\n' > "$P/$K/ui/ProfileScreen.kt"
run_c design_system login; expect_rc 1 "le design system d'un autre module ne vaut pas sans ds.imports.<module>"
cp "$R/.claude/pipeline/feature_pipeline.md" "$TMP_ROOT/cfg.bak"
awk '{print} /^ds.imports = /{print "ds.imports.feature/login = com.x.phone.theme."}' "$TMP_ROOT/cfg.bak" > "$R/.claude/pipeline/feature_pipeline.md"
sed -i.bak 's#^import com.x.design.AppTheme#import com.x.phone.theme.AppTheme#' "$P/$K/ui/LoginScreen.kt"; rm -f "$P/$K/ui/LoginScreen.kt.bak"
run_c design_system login; expect_rc 0 "ds.imports.feature/login : le design system du module"
printf 'package com.x.login.ui\n\nimport com.x.design.AppTheme\n\nfun ProfileScreen() = Unit\n' > "$P/$K/ui/ProfileScreen.kt"
run_c design_system login; expect_rc 1 "ds.imports.<module> remplace ds.imports : l'autre design system ne vaut plus"; expect_out "ProfileScreen.kt n'importe pas" "l'écran est nommé"
cp "$TMP_ROOT/cfg.bak" "$R/.claude/pipeline/feature_pipeline.md"; reset
reset; printf '\nfun T() { Text("Bonjour tout le monde"); Text(stringResource(R.string.login_title)) }\n' >> "$P/$K/ui/LoginScreen.kt"
run_c l10n_strings login; expect_rc 1 "chaîne en dur dans Text()"; expect_out "Bonjour" "la chaîne est nommée"
reset; sed -i.bak 's#</resources>#    <string name="login_error">Erreur</string>\n</resources>#' "$P/src/main/res/values/strings.xml"; rm -f "$P/src/main/res/values/strings.xml.bak"
run_x l10n_arb login; expect_rc 1 "clé ajoutée absente de values-en"; expect_out "values-en/strings.xml : clés manquantes : login_error" "la locale et la clé sont nommées"
printf '<resources>\n    <string name="login_title">Sign in</string>\n    <string name="login_error">Error</string>\n</resources>\n' > "$P/src/main/res/values-en/strings.xml"
run_x l10n_arb login; expect_rc 0 "toutes les locales ont la clé"
reset

echo "hygiène des tests, README"
printf '\nfun slow() { Thread.sleep(100) }\n' >> "$P/$T/ui/LoginScreenTest.kt"
run_c test_hygiene login; expect_rc 1 "Thread.sleep dans un test"; expect_out "Thread.sleep" "la ligne est nommée"
reset; rm "$P/README.md"
run_c package_readme login; expect_rc 1 "README absent d'un module bibliothèque"
reset

echo "dedup_candidates — déclarations Kotlin du repo qui ressemblent aux ajouts du module (kotlin_dedup.py)"
C="feature/core/src/main/kotlin/com/x/core"
mkdir -p "$R/feature/core/build" "$R/$C/domain" "$R/$C/data" "$R/feature/design/src/main/kotlin/com/x/design" "$R/feature/core/src/test/kotlin"
printf 'plugins { kotlin("jvm") }\n' > "$R/feature/core/build.gradle.kts"
printf 'plugins { kotlin("jvm") }\n' > "$R/feature/design/build.gradle.kts"
cat > "$R/$C/domain/GetAllUsersUseCase.kt" <<'EOK'
package com.x.core.domain

import javax.inject.Inject

/** Observes every user, "{ not a brace }" in a string. */
class GetAllUsersUseCase @Inject constructor(
    private val userRepository: UserRepository,
) {
    operator fun invoke(): Flow<List<User>> = userRepository.observeAll()
}
EOK
printf 'package com.x.core.data\n\nfun User.toUserDao(): UserDao = TODO()\n\nfun User.toUserSummary(): UserSummary = TODO()\n' > "$R/$C/data/UserMapper.kt"
printf 'package com.x.core.domain\n\nclass GetAllUsersUseCaseCopy\n' > "$R/$C/domain/GetAllUsersUseCase_Factory.kt"
printf 'package com.x.core\n\nclass ListUsersUseCaseTest\n' > "$R/feature/core/src/test/kotlin/ListUsersUseCaseTest.kt"
printf 'package com.x.design\n\n@Composable\nfun AppEmptyState(text: String) {}\n' > "$R/feature/design/src/main/kotlin/com/x/design/AppEmptyState.kt"
commit "$R" core >/dev/null
cat > "$P/$K/domain/ListUsersUseCase.kt" <<'EOK'
package com.x.login.domain

import javax.inject.Inject

/** Reads the users once. */
class ListUsersUseCase @Inject constructor(
    private val userRepository: UserRepository,
) {
    suspend operator fun invoke(): List<User> = TODO()
}
EOK
printf 'package com.x.login.ui\n\n@Composable\nfun LoginEmptyState(text: String) {}\n\n@Preview\n@Composable\nprivate fun LoginEmptyStatePreview() {}\n\nprivate fun hidden() = 1\n' > "$P/$K/ui/LoginEmptyState.kt"
run_x dedup_candidates login; expect_rc 0 "producteur : toujours vert"; expect_no_out "[N/A]" "dedup_candidates a une version Android"
DC="$R/.claude/features/login/dedup_candidates.json"
OUT="$(jq -c '[.entries[] | {t: .target.name, c: [.candidates[].name]}]' "$DC")"
expect_out '{"t":"ListUsersUseCase","c":["GetAllUsersUseCase"' "use case ajouté rapproché du use case existant d'un autre module"
expect_no_out 'GetAllUsersUseCaseCopy' "fichier généré (generated.exclude) exclu"
expect_no_out 'ListUsersUseCaseTest' "tests exclus"
expect_no_out '"t":"LoginRepository"' "extend : une déclaration hors du diff n'est pas cible"
OUT="$(jq -c '{w: [.widgets[].name], d: [.design_catalog[].name], doc: .entries[0].target.doc, p: .package, k: .entries[0].candidates[0].package}' "$DC")"
expect_out '"w":["LoginEmptyState"]' "composable public de l'ui listé, preview et privé exclus"
expect_out '"d":["AppEmptyState"]' "catalogue du design system (ds.imports)"
expect_out '"doc":"Reads the users once."' "KDoc reprise"
expect_out '"p":"feature/login","k":"feature/core"' "module Gradle de la cible et de la candidate"
reset

echo "test_plan, test_plan_match — tests Kotlin (src/test, src/androidTest, .feature Cucumber ou généré par Gradle)"
mkdir -p "$P/$T/domain"
printf 'package com.x.login.domain\n\nimport org.junit.Test\n\nclass OldTest {\n    @Test\n    fun `an old behaviour`() = Unit\n}\n' > "$P/$T/domain/OldTest.kt"
git -C "$R" stash -q -u; git -C "$R" checkout -q develop; git -C "$R" stash pop -q
commit "$R" "old test" >/dev/null; git -C "$R" checkout -q feature/login; git -C "$R" merge -q --no-edit develop >/dev/null 2>&1
FD="$R/.claude/features/login"; mkdir -p "$FD"
cat > "$FD/spec.md" <<'MD'
# Spec — login
## 4. Scénarios d'acceptation (Gherkin)
```gherkin
Feature: login
  Scenario: signs the user in
```
## 5. Contrats
| Contrat | Fichier |
|---|---|
| `LoginUseCase.invoke` | domain/LoginUseCase.kt |
## 7. Erreurs
| Erreur | Origine | Comportement UI | Retry | Scénario |
|---|---|---|---|---|
| Réseau | repository | message | oui | S1 |
MD
KT="$M/$T/domain/LoginUseCaseTest.kt"; FE="$M/src/test/resources/login.feature"
printf '{"tests":[
 {"file":"%s","name":"signs the user in","layer":"acceptance","proves":["S1"]},
 {"file":"%s","name":"returns the user on success","layer":"use_case","proves":["K1"]},
 {"file":"%s","name":"failsOnNetworkError","layer":"use_case","proves":["E1"]},
 {"file":"%s","name":"Shows the network message","layer":"use_case","proves":["E1"]}],"not_tested":[]}\n' "$FE" "$KT" "$KT" "$KT" > "$FD/tests_plan.json"
run_x test_plan login; expect_rc 0 "liste Kotlin acceptée"; expect_no_out "[N/A]" "test_plan a une version Android"
sed 's#src/test/kotlin#src/main/kotlin#' "$FD/tests_plan.json" > "$FD/bad.json"; cp "$FD/bad.json" "$FD/tests_plan.json"
run_x test_plan login; expect_rc 1 "un fichier hors des dossiers de test est refusé"; expect_out "n'est pas un fichier de test du package" "le chemin est nommé"
sed 's#src/main/kotlin#src/test/kotlin#' "$FD/bad.json" > "$FD/tests_plan.json"; rm "$FD/bad.json"
cat > "$P/$T/domain/LoginUseCaseTest.kt" <<'EOK'
package com.x.login.domain

import org.junit.jupiter.api.DisplayName
import org.junit.jupiter.api.Test

class LoginUseCaseTest {
    @Test
    fun `returns the user on success`() = Unit

    @Test fun failsOnNetworkError() = Unit

    @Test
    @DisplayName("Shows the network message")
    fun networkMessage() = Unit

    fun `not a test`() = Unit
}
EOK
mkdir -p "$P/src/test/resources"; printf 'Feature: login\n  Scenario: signs the user in\n' > "$P/src/test/resources/login.feature"
run_x test_plan_match login; expect_rc 1 "scénario sans méthode JUnit du même nom : pas écrit"
expect_out "prévu, pas écrit : $FE — signs the user in" "le scénario est nommé"
printf 'package com.x.login\n\nimport org.junit.Test\n\nclass LoginAcceptanceTest {\n    @Test\n    fun `Signs the user in`() = Unit\n}\n' > "$P/$T/LoginAcceptanceTest.kt"
run_x test_plan_match login; expect_rc 0 "tests écrits = liste (backticks, identifiant, @DisplayName, scénario exécuté par sa méthode)"
expect_out "4 test(s) écrits, 4 prévus" "la méthode du scénario ne compte pas en plus, le test d'avant la branche non plus"
rm "$P/$T/LoginAcceptanceTest.kt"
printf '// gherkin { features.from("src/test/resources/login.feature") }\n' >> "$P/build.gradle.kts"
run_x test_plan_match login; expect_rc 1 "un générateur commenté ne branche rien : le scénario reste sans méthode"
printf 'gherkin {\n    features.from("src/test/resources/login.feature")\n}\n' >> "$P/build.gradle.kts"
run_x test_plan_match login; expect_rc 0 "générateur Gherkin du module (.feature nommé dans build.gradle.kts) : scénario écrit sans méthode"
expect_out "4 test(s) écrits, 4 prévus" "le scénario généré compte une fois"
git -C "$R" checkout -q -- "$M/build.gradle.kts"
printf 'package com.x.login\n\nimport org.junit.Test\n\nclass LoginAcceptanceTest {\n    @Test\n    fun `Signs the user in`() = Unit\n}\n' > "$P/$T/LoginAcceptanceTest.kt"
printf '    @Test\n    fun `an extra one`() = Unit\n}\n' > "$TMP_ROOT/extra.kt"; sed -i.bak '$d' "$P/$T/domain/LoginUseCaseTest.kt"; rm -f "$P/$T/domain/LoginUseCaseTest.kt.bak"
cat "$TMP_ROOT/extra.kt" >> "$P/$T/domain/LoginUseCaseTest.kt"
run_x test_plan_match login; expect_rc 1 "un test hors liste rougit"; expect_out "écrit, pas prévu : $KT — an extra one" "le test est nommé"
reset; rm -rf "$FD/spec.md" "$FD/tests_plan.json"

echo "qa — feature sans écran : verdicts de qa.md au lieu des flows Maestro"
CFG="$R/.claude/pipeline/feature_pipeline.md"; sed -i.bak 's/^qa.platforms =$/qa.platforms = android/' "$CFG"
FD="$R/.claude/features/login"; mkdir -p "$FD/qa/android"
printf '# Spec\n## 4. Scénarios\n```gherkin\n  Scenario: Lists the workouts\n  Scenario: Reports not found\n```\n## 5. Contrats\n' > "$FD/spec.md"
printf 'liste\n' > "$FD/qa/android/01_list.txt"; printf 'introuvable\n' > "$FD/qa/android/02_not_found.txt"
printf 'package com.x.login.domain\n\nfun listWorkouts() = Unit\n' > "$P/$K/domain/ListWorkouts.kt"
qa_md() { printf '# QA\n\n| # | Scénario | Android | Observation |\n|---|---|---|---|\n| 01 | lists the workouts | %s | `01_list.txt` : 3 séances |\n| 02 | reports not found | %s | %s |\n' "$1" "$2" "$3" > "$FD/qa.md"; }
qa_md "✓" "✓ avec réserve" '`02_not_found.txt` : code 1500'
run_x qa login; expect_rc 0 "sans écran ni flow : chaque scénario ✓ avec sa sortie brute"
expect_out "2/2 scénario(s) ✓ avec sortie brute (android)" "les verdicts sont comptés"; expect_no_out "aucun flow" "Maestro n'est pas exigé"
qa_md "✓" "✗" '`02_not_found.txt`'; run_x qa login; expect_rc 1 "un ✗ rougit"; expect_out "« Reports not found » : ✗" "le scénario est nommé"
qa_md "✓" "non vérifié" '—'; run_x qa login; expect_rc 1 "un « non vérifié » rougit"
qa_md "✓" "✓" '`absent.txt` : rien'; run_x qa login; expect_rc 1 "un ✓ sans sortie brute existante rougit"; expect_out "✓ sans sortie brute citée" "dit ce qui manque"
printf '# QA\n\n| # | Scénario | Android | Observation |\n|---|---|---|---|\n| 01 | lists the workouts | ✓ | `01_list.txt` |\n' > "$FD/qa.md"
run_x qa login; expect_rc 1 "un scénario sans verdict rougit"; expect_out "« Reports not found » : pas de verdict android" "le scénario manquant est nommé"
printf 'package com.x.login.ui\n\nimport androidx.compose.runtime.Composable\n\n@Composable\nfun WorkoutsScreen() = Unit\n' > "$P/$K/ui/WorkoutsScreen.kt"
qa_md "✓" "✓" '`02_not_found.txt`'; run_x qa login; expect_rc 1 "un écran dans le périmètre : Maestro reste exigé"; expect_out "aucun flow dans feature/login/maestro/" "le flow manquant est dit"
mv "$CFG.bak" "$CFG"; reset; rm -rf "$FD/spec.md" "$FD/qa.md" "$FD/qa"

echo "qa — autre app (qa_app), reuse par nom d'AVD, seed avant chaque flow, includeTags"
# Projet à deux apps : la config vise la montre, la feature est dans l'app téléphone (phone/). adb, emulator et
# maestro sont simulés ; l'émulateur du téléphone (Phone_AVD) tourne déjà sur emulator-5560.
CFG="$R/.claude/pipeline/feature_pipeline.md"; cp "$CFG" "$CFG.bak"
sed -i '' 's/^qa.platforms =$/qa.platforms = android\
android.app_id = com.x.watch\
android.build = false\
android.apk = watch.apk\
android.avd = Watch_AVD\
android.serial = emulator-5554/' "$CFG"
FD="$R/.claude/features/login"; [ -f "$FD/pipeline.json" ] && cp "$FD/pipeline.json" "$TMP_ROOT/pj.bak"; QB="$TMP_ROOT/qa_bin"; mkdir -p "$QB" "$R/phone/build" "$R/phone/maestro"
export QA_LOG="$TMP_ROOT/qa.log"
cat > "$QB/adb" <<'EOS'
#!/usr/bin/env bash
echo "adb $*" >> "$QA_LOG"
online=" emulator-5554 emulator-5560 ${FAKE_BOOTED:-} "
[ "$1" = devices ] && { echo "List of devices attached"; for s in $online; do printf '%s\tdevice\n' "$s"; done; exit 0; }
s="$2"; shift 2
case "$*" in
  get-state) [[ "$online" == *" $s "* ]] && echo device && exit 0; exit 1 ;;
  "emu avd name") case "$s" in emulator-5554) printf 'Watch_AVD\r\nOK\r\n' ;; emulator-5560) printf 'Phone_AVD\r\nOK\r\n' ;; esac ;;
  "shell getprop sys.boot_completed") echo 1 ;;
esac
exit 0
EOS
cat > "$QB/emulator" <<'EOS'
#!/usr/bin/env bash
[ "$1" = -list-avds ] && { printf 'Watch_AVD\nPhone_AVD\nSpare_AVD\n'; exit 0; }
echo "emulator $*" >> "$QA_LOG"
EOS
cat > "$QB/maestro" <<'EOS'
#!/usr/bin/env bash
echo "maestro $*" >> "$QA_LOG"
while [ $# -gt 1 ]; do case "$1" in --output) rep="$2"; shift ;; --test-output-dir) dir="$2"; shift ;; esac; shift; done
mkdir -p "$dir/run"
if [ -d "$1" ]; then for f in "$1"/*.yaml; do grep -q 'tags: \[login\]' "$f" && touch "$dir/run/$(basename "${f%.yaml}").png"; done
else touch "$dir/run/$(basename "${1%.yaml}").png"; fi
echo '<testsuites><testsuite failures="0" errors="0"/></testsuites>' > "$rep"
EOS
chmod +x "$QB"/*
flow() { printf 'appId: ${APP_ID}\ntags: [%s]\n---\n- launchApp\n- takeScreenshot: ${SCREENSHOT_DIR}/%s\n' "$2" "$1" > "$R/phone/maestro/$1.yaml"; }
flow 01_a login; flow 02_b login; flow 03_other other
printf 'includeTags:\n  - login\nexecutionOrder:\n  continueOnFailure: false\n  flowsOrder:\n    - 02_b\n' > "$R/phone/maestro/config.yaml"
printf 'package com.x.login.ui\n\nimport androidx.compose.runtime.Composable\n\n@Composable\nfun PhoneScreen() = Unit\n' > "$P/$K/ui/PhoneScreen.kt"
pipeline "$R" login '{"mode":"create","package":"feature/login","qa_devices":{"android":{"mode":"reuse","device":"Phone_AVD"}}}'
PIPE="$TESTS_DIR/../../pipeline.sh"
pl() { OUT="$(cd "$R" && bash "$PIPE" "$@" 2>&1)"; RC=$?; }
qa_run() { : > "$QA_LOG"; OUT="$(cd "$R" && PATH="$QB:$PATH" GAUNTLET_EMULATOR="$QB/emulator" GAUNTLET_MODE=create GAUNTLET_PACKAGE="$M" bash "$GAUNTLET" "$@" 2>&1)"; RC=$?; }

pl qa-app login android --build "touch build/app.apk"
expect_rc 2 "qa-app : --build sans --apk refusé"; expect_out "--build et --apk se surchargent ensemble" "dit pourquoi"
pl qa-app login android --build "touch build/app.apk" --apk ../phone.apk
expect_rc 2 "qa-app : chemin qui sort du repo refusé"
pl qa-app login android --app-id "pas un id" --build x --apk a.apk
expect_rc 2 "qa-app : applicationId invalide refusé"
pl set login qa_app '{}'
expect_rc 2 "set qa_app refusé"; expect_out "pipeline.sh qa-app" "set renvoie à sa commande"
pl qa-app login android --build "touch build/app.apk" --apk phone/build/app.apk --app-id com.x.phone --app-dir phone --avd Phone_AVD --flows phone/maestro
expect_rc 0 "qa-app : surcharge posée"; expect_out "Quentin ne peut y écrire ses flows qu'avec" "flows hors package : extra rappelé"
OUT="$(jq -c .qa_app "$FD/pipeline.json")"
expect_out '"flows":"phone/maestro"' "pipeline.json → qa_app.flows"; expect_out '"app_id":"com.x.phone"' "pipeline.json → qa_app.android.app_id"
pl qa-app login; expect_out "android.build = touch build/app.apk  (feature)" "qa-app affiche la surcharge"

# Sans seed.sh : un seul maestro test sur le dossier de la feature, build et APK du téléphone.
qa_run qa login
expect_rc 0 "qa sur l'app de qa_app"
OUT="$(cat "$QA_LOG")"
expect_out "adb -s emulator-5560 install -r -d $(cd "$R" && pwd -P)/phone/build/app.apk" "APK de qa_app installé sur l'émulateur de Phone_AVD"
expect_no_out "emulator -avd" "reuse d'un AVD déjà démarré : pas de deuxième instance"
expect_no_out "watch.apk" "l'APK de la montre n'est pas installé"
expect_out "-e APP_ID=com.x.phone" "appId de qa_app passé aux flows"
expect_out "/repo/phone/maestro/config.yaml" "config.yaml du dossier de qa_app"
expect_out "/repo/phone/maestro" "dossier de flows de qa_app"
[ -f "$R/phone/build/app.apk" ] && _pass "build lancé dans qa_app.android.app_dir" || _fail "build lancé dans qa_app.android.app_dir"

# includeTags : 03_other n'est pas de la feature, il ne doit pas exiger de capture.
qa_run qa login; expect_out "2 flow(s), échecs : 0, captures : 2" "includeTags : seuls les 2 flows retenus sont comptés"

# seed.sh : un maestro par flow, seed avant chacun, ordre de flowsOrder, 03_other écarté.
export SEED_LOG="$TMP_ROOT/seed.log"; : > "$SEED_LOG"
printf '#!/usr/bin/env bash\necho "seed $1 $2 $3 $4 $QA_FLOW" >> "$SEED_LOG"\n[ "$1" = 02_b ] && [ -n "${SEED_FAIL:-}" ] && exit 1\nexit 0\n' > "$R/phone/maestro/seed.sh"
qa_run qa login
expect_rc 0 "seed : qa vert"; expect_out "seed : phone/maestro/seed.sh, avant chaque flow" "le seed est annoncé"
OUT="$(cat "$SEED_LOG")"
expect_out "seed 02_b android emulator-5560 com.x.phone 02_b" "seed reçoit flow, plateforme, appareil, appId"
[ "$(cut -d' ' -f2 "$SEED_LOG" | paste -sd, -)" = "02_b,01_a" ] && _pass "seed avant chaque flow, ordre de flowsOrder" || _fail "seed avant chaque flow, ordre de flowsOrder"
OUT="$(grep '^maestro' "$QA_LOG")"
[ "$(grep -c . <<<"$OUT")" = 2 ] && _pass "un maestro test par flow retenu" || _fail "un maestro test par flow retenu"
expect_no_out "03_other" "le flow d'une autre feature (tag other) n'est pas joué"
expect_out "report_02_b.xml" "un rapport par flow"
: > "$SEED_LOG"; SEED_FAIL=1 qa_run qa login
expect_rc 1 "seed rouge : qa rouge"; expect_out "seed rouge avant 02_b" "le flow est nommé"
OUT="$(grep '^maestro' "$QA_LOG")"; expect_no_out "02_b.yaml" "le flow au seed rouge n'est pas joué"; expect_out "01_a.yaml" "les autres le sont"
rm "$R/phone/maestro/seed.sh"

# reuse : un serial, un AVD arrêté (démarré une fois), un nom inconnu.
pipeline_dev() { jq --arg d "$1" '.qa_devices.android.device = $d' "$FD/pipeline.json" > "$FD/p.json" && mv "$FD/p.json" "$FD/pipeline.json"; }
pipeline_dev emulator-5560; qa_run qa_device login
expect_rc 0 "reuse par serial"; expect_out "android : emulator-5560" "le serial est gardé"
pipeline_dev Spare_AVD; qa_run qa_device login
expect_rc 0 "reuse d'un AVD arrêté : démarré"; OUT="$(cat "$QA_LOG")"; expect_out "emulator -avd Spare_AVD -port 5562" "une instance, sur un port libre"
pipeline_dev Inconnu; qa_run qa_device login
expect_rc 1 "reuse d'un appareil inconnu : rouge"; expect_out "ni serial en ligne, ni AVD connu" "dit pourquoi"
pipeline_dev emulator-5570; qa_run qa_device login
expect_rc 1 "reuse d'un serial hors ligne : rouge, pas de démarrage"; OUT="$(cat "$QA_LOG")"; expect_no_out "emulator -avd" "aucun AVD démarré"

# Sans preflight, avec qa_app.android.avd : l'émulateur du téléphone, pas android.serial (la montre).
jq 'del(.qa_devices)' "$FD/pipeline.json" > "$FD/p.json" && mv "$FD/p.json" "$FD/pipeline.json"
qa_run qa_device login; expect_rc 0 "sans preflight : AVD de qa_app"; expect_out "android : emulator-5560" "pas l'émulateur de la montre"
pl qa-app login clear; expect_rc 0 "qa-app clear"; OUT="$(jq -c '.qa_app' "$FD/pipeline.json")"; expect_out "null" "qa_app retirée"

mv "$CFG.bak" "$CFG"; rm -rf "$R/phone" "$FD/qa" "$FD/.gauntlet/android_serial" "$FD/.gauntlet/qa_last_run.json" "$P/$K/ui/PhoneScreen.kt"; rm -f "$FD/pipeline.json"; [ -f "$TMP_ROOT/pj.bak" ] && mv "$TMP_ROOT/pj.bak" "$FD/pipeline.json"; reset

echo "qa_flows.py — sélection et ordre de config.yaml"
QF="$TESTS_DIR/../qa_flows.py"; D="$TMP_ROOT/flows"; mkdir -p "$D"
printf 'name: Ouverture\ntags:\n  - a\n---\n- launchApp\n' > "$D/z_open.yaml"; printf -- '- launchApp\n' > "$D/b_plain.yaml"
printf 'tags: [a, slow]\n---\n- launchApp\n' > "$D/c_slow.yaml"
printf '# sélection\nflows:\n  - "*.yaml"\nincludeTags: [a]\nexcludeTags:\n  - slow\nexecutionOrder:\n  flowsOrder: [Ouverture]\n' > "$D/config.yaml"
OUT="$(python3 "$QF" "$D" | xargs -n1 basename | paste -sd, -)"
[ "$OUT" = z_open.yaml ] && _pass "includeTags, excludeTags, flows : $OUT" || _fail "includeTags, excludeTags, flows"
printf 'executionOrder:\n  flowsOrder:\n    - c_slow\n' > "$D/config.yaml"
OUT="$(python3 "$QF" "$D" | xargs -n1 basename | paste -sd, -)"
[ "$OUT" = c_slow.yaml,b_plain.yaml,z_open.yaml ] && _pass "flowsOrder d'abord, puis par nom de fichier" || _fail "flowsOrder d'abord ($OUT)"
printf 'includeTags: [a\n' > "$D/config.yaml"; OUT="$(python3 "$QF" "$D" 2>&1)"; RC=$?
expect_rc 2 "config.yaml illisible : exit 2, le gate ne joue pas autre chose"

echo "checks que seul Flutter a, profil complet"
run_c build_runner login; expect_rc 0 "build_runner ne bloque pas"; expect_out "[N/A]  build_runner : non applicable à android" "build_runner non applicable à android"
sed -i.bak '/ktlint/d; /kover/d' "$P/build.gradle.kts"; rm -f "$P/build.gradle.kts.bak"
printf 'package com.x.login.data\n\nimport com.x.login.domain.LoginRepository\n\nclass LoginRepositoryImpl : LoginRepository {\n    override suspend fun login(user: String): Result<Unit> = Result.success(Unit)\n}\n' > "$P/$K/data/LoginRepositoryImpl.kt"
run_x clean login   # rouge hors pipeline (pas de gel) : on lit ce que le JSON dit de chaque check
json '.not_applicable' clean
expect_out '"format"' "profil clean : format non applicable (pas de formateur)"
expect_out '"metrics"' "profil clean : metrics non applicable à android"
json '.passed' clean; expect_out '"analyze"' "profil clean : analyze passé"
reset

echo "Android CLI (android_cli.sh) — commandes passées, CLI simulé"
mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/android" <<'EOS'
#!/usr/bin/env bash
echo "android $*" >> "$ANDROID_LOG"
[ "$1" = --no-metrics ] && shift
[ "$1 $2" = "preview list" ] && { echo com.x.login.ui.LoginScreenKt.LoginPreview; echo com.x.login.ui.LoginScreenKt.DarkPreview; }
exit 0
EOS
chmod +x "$TMP_ROOT/bin/android"; export ANDROID_LOG="$TMP_ROOT/android.log"
OUT="$(cd "$P" && PATH="$TMP_ROOT/bin:$PATH" ANDROID_CLI="android --no-metrics" bash "$TESTS_DIR/../../../stacks/android/android_cli.sh" preview . "$TMP_ROOT/previews" 2>&1)"; RC=$?
expect_rc 0 "preview : rend la main"
OUT="$(cat "$ANDROID_LOG")"
expect_out "android --no-metrics preview list :feature:login --format=text" "preview list sur le module, --no-metrics"
expect_out "preview render :feature:login --component-tree --format=json --output=" "preview render : module, arbre de composants JSON"
expect_out "/previews --fqn=com.x.login.ui.LoginScreenKt.LoginPreview --fqn=com.x.login.ui.LoginScreenKt.DarkPreview" "preview render : le dossier, chaque preview listée"
OUT="$(cd "$P" && ANDROID_CLI=android-absent bash "$TESTS_DIR/../../../stacks/android/android_cli.sh" layout x.json 2>&1)"; RC=$?
expect_rc 3 "Android CLI absent : exit 3"; expect_out "non applicable" "dit non applicable"

echo "doctor — outils Android"
OUT="$(cd "$R" && PATH="$TMP_ROOT/bin:$PATH" bash "$GAUNTLET" doctor 2>&1)"
expect_out "== langage : android ==" "le doctor reconnaît le projet Android"
expect_out "racine Gradle (settings.gradle.kts)" "racine Gradle trouvée"
expect_out "Android CLI (android)" "Android CLI vérifié (ici le faux)"
expect_no_out "dart_code_linter" "aucun outil Flutter demandé"
expect_out "pas de mise.toml à la racine Gradle" "sans mise.toml : avertissement, l'init le propose"
printf '[tools]\njava = "temurin-21"\n' > "$R/mise.toml"
OUT="$(cd "$R" && PATH="$TMP_ROOT/bin:$PATH" bash "$GAUNTLET" doctor 2>&1)"
expect_out "[OK]   mise (mise)" "mise.toml : mise vérifié"; expect_out "[OK]   JDK du mise.toml" "le JDK vient de mise x"
expect_no_out "java (JDK pour Gradle)" "pas de java du shell demandé"
rm -f "$R/mise.toml"

echo "rapport HTML — les checks non applicables d'un gate"
OUT="$(python3 -c "import sys; sys.path.insert(0, '$TESTS_DIR/../../report'); sys.path.insert(0, '$TESTS_DIR/../..'); import report; print(report.gauntlet_results('$R/.claude/features/login/.gauntlet'))" 2>&1)"
expect_out "<th>non applicables</th>" "colonne non applicables"
expect_out "Non vérifiés</b> : " "liste des non vérifiés sous le tableau"
expect_out "<code>metrics</code>" "metrics y est nommé"

finish
