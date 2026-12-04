#!/usr/bin/env bash
# Repro — un module Kotlin Multiplatform dans un repo Flutter (ADR 0024). Gradle est simulé (fake_gradle.sh).
#   - stack.sh : la variante kmp (src/commonMain), ses dossiers et ses globs ; les clés de chemin sans suffixe de la
#     config (globs Flutter) ne valent pas pour le module KMP, `<clé>@kmp` oui ; le package Flutter garde les siennes ;
#   - gradle_run.sh : type kmp, compilation hôte Android + simulateur iOS, tests de l'hôte ;
#   - analyze compile les deux (--continue), sans lint ; stub_check juge les use cases de commonMain ;
#   - test lit commonTest ; mutation non applicable avec sa raison ; package_readme dû, `readme.sections@kmp = none`
#     le rend non applicable ;
#   - test_plan.py reconnaît les tests de commonTest.
source "$(dirname "$0")/fixture.sh"
FAKE_GRADLE="$TESTS_DIR/fake_gradle.sh"
RUNNER="$TESTS_DIR/../../../stacks/android/gradle_run.sh"
STACK="$TESTS_DIR/../../stack.sh"

R="$TMP_ROOT/repo"; mk_repo "$R"
M=kmp/shared; P="$R/$M"; K="src/commonMain/kotlin/com/x/shared"; T="src/commonTest/kotlin/com/x/shared"
mkdir -p "$R/.claude/pipeline" "$R/features/core/lib/src/data" "$P/$K/intents" "$P/src/iosMain/kotlin/com/x/shared" "$P/$T"
printf 'name: app\n' > "$R/pubspec.yaml"
printf 'name: core\n' > "$R/features/core/pubspec.yaml"
write_kmp_cfg() {
  cat > "$R/.claude/pipeline/feature_pipeline.md" <<EOF
# test
\`\`\`ini
gradle = $FAKE_GRADLE
package_path = features/{name}
base_branch = develop
qa.platforms =
stub.include = lib/src/data/*_impl.dart
mutation.include = lib/src/domain/**.dart
readme.sections = ^## But
$*
\`\`\`
EOF
}
write_kmp_cfg
echo 'include(":shared")' > "$R/kmp/settings.gradle.kts"
printf 'plugins {\n  alias(libs.plugins.x.kmp.library)\n}\n' > "$P/build.gradle.kts"
printf 'package com.x.shared.intents\n\nclass ExistingUseCase {\n    fun run(): Int = 1\n}\n' > "$P/$K/intents/ExistingUseCase.kt"
printf 'package com.x.shared\n\nfun platformName(): String = "ios"\n' > "$P/src/iosMain/kotlin/com/x/shared/Platform.kt"
printf 'package com.x.shared\n\nclass ExistingTest {\n    fun works() = Unit\n}\n' > "$P/$T/ExistingTest.kt"
commit "$R" base >/dev/null
git -C "$R" checkout -q -b feature/save

run_x() { OUT="$(cd "$R" && GAUNTLET_MODE=extend GAUNTLET_PACKAGE="$M" bash "$GAUNTLET" "$@" 2>&1)"; RC=$?; }
json() { OUT="$(jq -c "$1" "$R/.claude/features/save/.gauntlet/last_$2.json")"; }

echo "stack.sh — variante kmp et clés de chemin d'un repo mixte"
OUT="$(bash "$STACK" variant "$P")"; expect_out "kmp" "src/commonMain : variante kmp"
OUT="$(bash "$STACK" variant "$R/features/core")"; [ -z "$OUT" ] && _pass "package Flutter : pas de variante" || _fail "package Flutter : variante « $OUT »"
OUT="$(bash "$STACK" cfg-lang "$R")"; expect_out "flutter" "la config vise le langage de la racine (pubspec.yaml)"
OUT="$(bash "$STACK" get src_dirs "$P")"; expect_out "src/commonMain, src/androidMain, src/iosMain" "src_dirs du module KMP"
OUT="$(bash "$STACK" get test_dirs "$P")"; expect_out "src/commonTest, src/androidHostTest" "test_dirs du module KMP"
OUT="$(bash "$STACK" get stub.include "$P")"
expect_out "src/commonMain/**/*UseCase.kt" "stub.include : le défaut kmp, pas les globs Flutter de la config"
expect_no_out "lib/src" "aucun glob Flutter pour le module KMP"
OUT="$(bash "$STACK" get stub.include "$R/features/core")"; expect_out "lib/src/data/*_impl.dart" "le package Flutter garde stub.include de la config"
OUT="$(bash "$STACK" get mutation.include "$R/features/core")"; expect_out "lib/src/domain/**.dart" "et mutation.include"
OUT="$(bash "$STACK" get gradle "$P")"; expect_out "$FAKE_GRADLE" "une clé de commande de la config vaut pour tous les langages"
write_kmp_cfg 'stub.include@kmp = src/commonMain/**/*Saver.kt'
OUT="$(bash "$STACK" get stub.include "$P")"; expect_out "src/commonMain/**/*Saver.kt" "stub.include@kmp de la config passe avant le défaut"
OUT="$(bash "$STACK" get stub.include "$R/features/core")"; expect_out "lib/src/data/*_impl.dart" "sans toucher le package Flutter"
write_kmp_cfg

echo "gradle_run.sh — type kmp, ses tâches"
OUT="$(cd "$P" && bash "$RUNNER" --where)"; expect_out "$(printf ':shared\tkmp')" "--where : module KMP"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 bash "$RUNNER" :@compile :@unitTest)"
expect_out ":shared:compileAndroidHostTest :shared:compileTestKotlinIosSimulatorArm64 :shared:testAndroidHostTest" "compilation hôte + iOS, tests de l'hôte"
OUT="$(cd "$P" && GRADLE_RUN_DRY=1 bash "$RUNNER" :@lint 2>&1)"; RC=$?
expect_rc 2 ":@lint sans tâche lint KMP : refusé, l'appelant le saute"

echo "contrats d'une feature extend : un use case stub dans commonMain, code iOS"
printf 'package com.x.shared.intents\n\nclass SaveUseCase {\n    suspend operator fun invoke(url: String): Int = TODO()\n}\n' > "$P/$K/intents/SaveUseCase.kt"
printf 'package com.x.shared\n\nfun platformName(): String = "ios"\n\nfun shortcutTitle(): String = "save"\n' > "$P/src/iosMain/kotlin/com/x/shared/Platform.kt"
export FAKE_GRADLE_LOG="$TMP_ROOT/gradle.log"; : > "$FAKE_GRADLE_LOG"
run_x analyze save
expect_rc 0 "analyze vert"
expect_out "module Kotlin Multiplatform sans tâche lint" "pas d'Android lint, dit"
OUT="$(cat "$FAKE_GRADLE_LOG")"
expect_out ":shared:compileAndroidHostTest :shared:compileTestKotlinIosSimulatorArm64 --continue" "les deux compilations, --continue"
printf 'package com.x.shared\n\nfun platformName(): String = FAKE_COMPILE_ERROR\n' > "$P/src/iosMain/kotlin/com/x/shared/Platform.kt"
run_x analyze save
expect_rc 1 "une erreur dans iosMain rougit analyze"
expect_out "src/iosMain/kotlin/com/x/shared/Platform.kt:3" "l'erreur iOS, chemin relatif au module"
git -C "$R" checkout -q -- "$M/src/iosMain"
run_x stub_check save
expect_rc 0 "stub_check : le use case de commonMain est un stub TODO()"
expect_out "1 fichier(s) inspecté(s)" "il est jugé (défaut kmp de stub.include)"
printf 'package com.x.shared.intents\n\nclass SaveUseCase {\n    suspend operator fun invoke(url: String): Int = url.length\n}\n' > "$P/$K/intents/SaveUseCase.kt"
run_x stub_check save
expect_rc 1 "stub_check : un use case implémenté avant les tests est rouge"

echo "tests, mutation, README"
printf 'package com.x.shared.intents\n\nclass SaveUseCaseTest {\n    fun saves() = Unit // FAKE_FAIL\n}\n' > "$P/$T/SaveUseCaseTest.kt"
run_x test save
expect_rc 1 "test : le test rouge de commonTest est joué (testAndroidHostTest)"
OUT="$(cat "$FAKE_GRADLE_LOG")"; expect_out ":shared:testAndroidHostTest" "par la tâche de l'hôte"
json '.failed' test; expect_out '"test"' "test en échec dans le JSON"
run_x mutation save
expect_out "pitest ne mute pas un module KMP" "mutation : non applicable, avec sa raison"
json '.not_applicable' mutation; expect_out "mutation" "mutation dans not_applicable"
run_x package_readme save
expect_rc 1 "package_readme : README dû en extend (consigne de l'architect)"
write_kmp_cfg 'readme.sections@kmp = none'
run_x package_readme save
expect_out "le projet ne tient pas de README par module" "readme.sections@kmp = none : non applicable, avec sa raison"
json '.not_applicable' package_readme; expect_out "package_readme" "package_readme dans not_applicable"
write_kmp_cfg

echo "hook d'écriture — la zone d'un module KMP"
HOOK="$TESTS_DIR/../../../hooks/pipeline-restrict-writes.sh"
pipeline "$R" save '{"mode":"extend","package":"kmp/shared"}'
hook_write() {
  OUT="$(jq -n --arg a "$1" --arg c "$R" --arg f "$R/$2" \
    '{agent_type:$a, cwd:$c, tool_name:"Edit", tool_input:{file_path:$f}}' | bash "$HOOK" 2>&1)"
}
hook_write feature-architect "$M/src/iosMain/kotlin/com/x/shared/Intents.kt"; expect_no_out "deny" "architect : src/iosMain est dans la zone"
hook_write feature-architect "$M/$K/intents/SaveUseCase.kt"; expect_no_out "deny" "architect : src/commonMain aussi"
hook_write feature-architect "$M/$T/SaveUseCaseTest.kt"; expect_out "deny" "architect : src/commonTest est un test, refusé"
hook_write feature-test-writer "$M/src/androidHostTest/kotlin/x/AndroidTest.kt"; expect_no_out "deny" "test-writer : src/androidHostTest"
hook_write feature-implementer "$M/$T/SaveUseCaseTest.kt"; expect_out "GELÉS" "implementer : commonTest gelé"
hook_write feature-implementer "$M/src/androidMain/kotlin/x/A.kt"; expect_no_out "deny" "implementer : src/androidMain"

echo "test_plan.py — tests de commonTest"
OUT="$(python3 - "$TESTS_DIR/../test_plan.py" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("tp", sys.argv[1]); tp = importlib.util.module_from_spec(spec); spec.loader.exec_module(tp)
print(tp.is_test_file("kmp/shared/src/commonTest/kotlin/x/SaveUseCaseTest.kt", "kmp/shared"),
      tp.is_test_file("kmp/shared/src/androidHostTest/kotlin/x/AndroidTest.kt", "kmp/shared"),
      tp.is_test_file("kmp/shared/src/commonMain/kotlin/x/SaveUseCase.kt", "kmp/shared"),
      tp.is_test_file("feature/login/src/test/kotlin/x/LoginTest.kt", "feature/login"))
EOF
)"
expect_out "True True False True" "commonTest et androidHostTest sont des tests, commonMain non, src/test toujours"

finish
