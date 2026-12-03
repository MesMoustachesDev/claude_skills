#!/usr/bin/env bash
# Repro — un test Swift d'un projet KMP (cible de test Xcode `<App>Tests/`, fichiers `*Tests.swift`) n'était
# un test pour /fix qu'une fois déclaré dans repro.json → test_paths : la pile du package (android, Gradle) ne
# connaît que les globs Kotlin. Le reproducer qui écrit son test avant repro.json voyait son Write refusé, puis
# le même fichier passer par Edit après avoir écrit repro.json (learn : write_refused_then_other_tool, 2 runs).
#   reproducer : Write et Edit d'un test Swift permis, avec ou sans repro.json ; Write et Edit du code Swift
#     refusés tous deux, le refus dit où déclarer un motif de test inconnu (test_paths) ;
#   implementer : le test Swift est gelé, par Write comme par Edit.
source "$(dirname "$0")/fixture.sh"

HOOK="$TESTS_DIR/../../../hooks/fix-restrict-writes.sh"
export PIPELINE_GAUNTLET_ROOT="$TESTS_DIR/.."
export FIX_LIB="$TESTS_DIR/../../fix/lib.sh"
R="$TMP_ROOT/repo"; mk_repo "$R"
K=kmp; T="$K/iosApp/AppTests"; U="$K/iosApp/AppUITests"; S="$K/iosApp/App"
mkdir -p "$R/$T" "$R/$U" "$R/$S" "$R/.claude/fixes/crash"
echo 'rootProject.name = "app"' > "$R/$K/settings.gradle.kts"
echo 'import XCTest' > "$R/$T/ExistingTests.swift"
echo 'struct ContentView {}' > "$R/$S/ContentView.swift"
base="$(commit "$R" init)"
git -C "$R" checkout -q -b fix/crash
R="$(cd "$R" && pwd -P)"
printf '{"base_sha":"%s"}\n' "$base" > "$R/.claude/fixes/crash/fix.json"

# hook <agent> <Write|Edit> <fichier relatif> — sortie dans $OUT ; Edit change du code, pas un log [DEBUG_ISSUE]
hook() {
  OUT="$(jq -n --arg a "$1" --arg c "$R" --arg t "$2" --arg f "$R/$3" \
    '{agent_type:$a, cwd:$c, tool_name:$t,
      tool_input:({file_path:$f} + (if $t == "Edit" then {old_string:"a", new_string:"b"} else {content:"x"} end))}' \
    | bash "$HOOK" 2>&1)"
}
# both <agent> <fichier> <permis|refusé> <libellé> [texte attendu dans le refus]
both() {
  local t
  for t in Write Edit; do
    hook "$1" "$t" "$2"
    if [ "$3" = permis ]; then expect_no_out deny "$4 ($t)"
    else expect_out deny "$4 ($t)"; [ -n "${5:-}" ] && expect_out "$5" "$4 ($t) : le refus dit « $5 »"; fi
  done
}

for state in "sans repro.json" "repro.json sans test_paths"; do
  echo "Bastien (fix-reproducer), $state"
  [ "$state" = "sans repro.json" ] && rm -f "$R/.claude/fixes/crash/repro.json" \
    || printf '{"package":"%s"}\n' "$K" > "$R/.claude/fixes/crash/repro.json"
  both fix-reproducer "$T/NewFeatureTests.swift" permis  "test Swift neuf"
  both fix-reproducer "$T/ExistingTests.swift"   permis  "test Swift existant"
  both fix-reproducer "$T/Fakes.swift"           permis  "fichier d'aide de la cible de test"
  both fix-reproducer "$U/LaunchUITests.swift"   permis  "test d'interface Swift"
  both fix-reproducer "$S/ContentView.swift"     refusé  "code Swift de l'app" "test_paths"
done

echo "Fanny (fix-implementer)"
both fix-implementer "$T/ExistingTests.swift" refusé "test Swift gelé" "GELÉS"
both fix-implementer "$S/ContentView.swift"   permis "code Swift de l'app"

finish
