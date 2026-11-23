#!/usr/bin/env bash
# Repro — stub_check ne voyait que le package de la feature (learn : gate_scope_misses_extra_packages).
# Cas réels : une feature extend dont le seul contrat est posé dans un package ouvert par writes.extra (un
# assembleur d'objets ; un gestionnaire de consentement dans un autre package que celui de la feature).
# Avant le correctif : périmètre vide, « aucun fichier d'implémentation dans le périmètre », gate contracts rouge,
# accepté à la main par Thibault ; et une méthode implémentée avant les tests dans ce package passait inaperçue.
# Attendu : les packages de writes.extra dont le code a changé sont jugés comme le package de la feature ; une zone
# permanente non touchée ne l'est pas ; sans contrat nulle part, le gate reste rouge. Côté hook, un package hors
# writes.extra est refusé à l'architect avec la marche à suivre (pipeline.sh extra), pas en boucle.
source "$(dirname "$0")/fixture.sh"
need_fvm

HOOK="$TESTS_DIR/../../../hooks/pipeline-restrict-writes.sh"
R="$TMP_ROOT/repo"; mk_repo "$R"; write_cfg "$R" "writes.extra = app/features/router/**"
F=app/features
P=$F/feat
mk_pkg "$R/$P" feat
mk_pkg "$R/$F/asm" asm
mk_pkg "$R/$F/router" router
mk_pkg "$R/$F/closed" closed
echo "int p() => 1;" > "$R/$P/lib/src/data/p.dart"
cat > "$R/$F/asm/lib/src/data/asm_impl.dart" <<'EOF'
class Asm {
  int old() => 1;
}
EOF
# router : zone permanente que la feature ne touche pas ; son impl n'est pas un stub et ne doit pas être jugée.
echo "class R { int r() => 1; }" > "$R/$F/router/lib/src/data/r_impl.dart"
commit "$R" "develop" >/dev/null
git -C "$R" checkout -q -b feature/x
PJ='{"mode":"extend","package":"app/features/feat","writes_extra":["app/features/asm/lib/**"]}'
pipeline "$R" x "$PJ"

echo "stub_check — le seul contrat est dans asm (writes.extra)"
cat > "$R/$F/asm/lib/src/data/asm_impl.dart" <<'EOF'
class Asm {
  int old() => 1;
  int assemble() => throw UnimplementedError();
}
EOF
run_g "$R" stub_check x
expect_rc 0 "stub_check vert : le stub de asm est jugé"
expect_out "package app/features/asm (writes.extra" "asm est nommé"
expect_out "1 fichier(s) inspecté(s)" "asm_impl.dart inspecté"
expect_no_out "app/features/router (writes.extra" "router (zone projet non modifiée) n'est pas jugé"

echo "stub_check — une méthode implémentée avant les tests dans asm bloque"
sed -i '' 's/int assemble() => throw UnimplementedError();/int assemble() => 2;/' "$R/$F/asm/lib/src/data/asm_impl.dart"
run_g "$R" stub_check x
expect_rc 1 "stub_check rouge"
expect_out "asm_impl.dart" "le fichier de asm est nommé"
expect_out "assemble" "la méthode est nommée"
expect_no_out "old" "la méthode de la base n'est pas un contrat neuf"
sed -i '' 's/int assemble() => 2;/int assemble() => throw UnimplementedError();/' "$R/$F/asm/lib/src/data/asm_impl.dart"

echo "stub_check — stubs dans feat et dans asm, l'un implémenté : rouge"
echo "class Feat { int f() => 3; }" > "$R/$P/lib/src/data/feat_impl.dart"
run_g "$R" stub_check x
expect_rc 1 "stub_check rouge : feat_impl.dart n'est pas un stub"
expect_out "feat_impl.dart" "le fichier de feat est nommé"
echo "class Feat { int f() => throw UnimplementedError(); }" > "$R/$P/lib/src/data/feat_impl.dart"
run_g "$R" stub_check x
expect_rc 0 "stub_check vert : feat et asm sont des stubs"
rm "$R/$P/lib/src/data/feat_impl.dart"

echo "contrôle — sans asm dans writes_extra, aucun contrat dans le périmètre"
pipeline "$R" x '{"mode":"extend","package":"app/features/feat"}'
run_g "$R" stub_check x
expect_rc 1 "stub_check rouge, un seul package (comportement inchangé)"
expect_out "aucun fichier d'implémentation dans le périmètre" "message d'origine"
pipeline "$R" x "$PJ"

echo "contrôle — asm ouvert mais non modifié : rien à juger, rouge"
git -C "$R" checkout -q -- "$F/asm"
run_g "$R" stub_check x
expect_rc 1 "stub_check rouge : aucun contrat nulle part"
expect_out "aucun fichier d'implémentation dans le périmètre" "message d'origine"

# hook_write <agent> <fichier> — décision du hook dans $OUT ("deny…" ou vide)
hook_write() {
  OUT="$(jq -n --arg a "$1" --arg c "$R" --arg f "$R/$2" \
    '{agent_type:$a, cwd:$c, tool_name:"Edit", tool_input:{file_path:$f}}' | bash "$HOOK" 2>&1)"
}
echo "hook — architect : package ouvert par writes_extra, package fermé"
hook_write feature-architect "$F/asm/lib/src/data/asm_impl.dart";    expect_no_out deny "architect : asm (writes_extra) ouvert"
hook_write feature-architect "$F/closed/lib/src/data/c_impl.dart";   expect_out deny "architect : closed refusé"
expect_out "pipeline.sh extra x" "le refus dit comment le package s'ouvre"
expect_out "ne réessaie pas" "le refus dit de ne pas réessayer"

finish
