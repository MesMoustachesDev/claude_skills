#!/usr/bin/env bash
# Repro — changed_since (fix/lib.sh) : les fichiers changés depuis un SHA, tels que /fix les classe (gel des
# tests par fix.py, source_changed, conventions, no_debug_markers). Appelé comme fix.py l'appelle : fix/lib.sh
# seul sourcé. Couvre le repo parent (modifié, supprimé, commité depuis, non suivi, ignoré) et un sous-module
# (ses fichiers, préfixés de son chemin, jamais le chemin opaque du gitlink).
source "$(dirname "$0")/fixture.sh"

FIX_LIB="$TESTS_DIR/../../fix/lib.sh"

S="$TMP_ROOT/sub-src"; mk_repo "$S"
mkdir -p "$S/lib" "$S/test"
echo "a" > "$S/lib/kit.dart"; echo "t" > "$S/test/kit_test.dart"
commit "$S" "sub init" >/dev/null

R="$TMP_ROOT/repo"; mk_repo "$R"
mkdir -p "$R/app/lib" "$R/app/test" "$R/.claude/fixes/crash"
echo "1" > "$R/app/lib/a.dart"; echo "1" > "$R/app/lib/gone.dart"; echo "1" > "$R/app/test/a_test.dart"
echo "1" > "$R/app/lib/later.dart"
echo "build/" > "$R/.gitignore"
git -C "$R" -c protocol.file.allow=always submodule add -q "$S" app/kit
git -C "$R" -c protocol.file.allow=always submodule add -q "$S" app/quiet
BASE="$(commit "$R" "develop")"
git -C "$R" checkout -q -b fix/crash
R="$(cd "$R" && pwd -P)"

# changed <sha> — sortie de changed_since dans $OUT
changed() { OUT="$(cd "$R" && bash -c 'source "$1"; fix_context crash || exit 1; changed_since "$2"' _ "$FIX_LIB" "$1" 2>&1)"; RC=$?; }

echo "repo parent"
echo "2" > "$R/app/lib/later.dart"; LATER="$(commit "$R" "commit après la base")"
echo "2" > "$R/app/lib/a.dart"                       # modifié, non commité
rm "$R/app/lib/gone.dart"                            # supprimé
echo "new" > "$R/app/test/new_test.dart"             # non suivi
mkdir -p "$R/build"; echo "x" > "$R/build/out.txt"   # ignoré
changed "$BASE"
expect_rc 0 "changed_since tourne avec fix/lib.sh seul sourcé"
expect_out "app/lib/a.dart" "fichier modifié non commité"
expect_out "app/lib/gone.dart" "fichier supprimé"
expect_out "app/lib/later.dart" "fichier commité depuis le SHA"
expect_out "app/test/new_test.dart" "fichier non suivi"
expect_no_out "build/out.txt" "fichier ignoré (.gitignore) absent"
expect_no_out "app/test/a_test.dart" "fichier inchangé absent"
changed "$LATER"
expect_no_out "app/lib/later.dart" "depuis un SHA plus récent : le commit d'avant n'y est plus"

echo "sous-modules"
echo "b" >> "$R/app/kit/lib/kit.dart"; git -C "$R/app/kit" commit -qam "kit: change"   # commit dans le sous-module
echo "n" > "$R/app/kit/test/added_test.dart"                                             # non suivi du sous-module
changed "$BASE"
expect_out "app/kit/lib/kit.dart" "fichier commité dans le sous-module, préfixé de son chemin"
expect_out "app/kit/test/added_test.dart" "fichier non suivi du sous-module"
grep -qx "app/kit" <<<"$OUT" && _fail "le gitlink app/kit sort seul, chemin opaque" || _pass "pas de chemin opaque app/kit"
expect_no_out "app/quiet" "sous-module inchangé : rien"
expect_no_out "app/kit/test/kit_test.dart" "fichier inchangé du sous-module absent"
n="$(grep -c . <<<"$OUT")"; d="$(sort -u <<<"$OUT" | grep -c .)"
[ "$n" = "$d" ] && _pass "chaque chemin une seule fois" || _fail "doublons dans la sortie ($n lignes, $d distinctes)"

finish
