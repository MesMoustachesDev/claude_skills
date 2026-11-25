#!/usr/bin/env bash
# Repro — MR empilée : pr_gauntlet.sh mesurait les checks par package contre base_branch de la config, pas contre la
# cible de la MR. Cas réel : une MR d'une série de migration ciblant la branche de la MR précédente ; les checks PR
# voyaient ses 6 fichiers, le gauntlet par package les 87 du diff contre develop (métriques, format, analyze
# pollués par les MR parentes).
#   GAUNTLET_BASE (posé par pr_gauntlet.sh) prime sur pipeline.json → base et base_branch ; sans lui, inchangé.
# Repo + remote bare local ; flutter factice ; `dart` = celui du PATH (pas de fvm).
source "$(dirname "$0")/fixture.sh"
PR_GAUNTLET="${PR_GAUNTLET:-$TESTS_DIR/../../pr_gauntlet.sh}"
export FLUTTER="$FAKE_FLUTTER"

D="$TMP_ROOT/stacked"; R="$D/work"; mk_repo "$R"; write_cfg "$R"
sed -i.bak 's/^dart = .*/dart = dart/' "$R/.claude/pipeline/feature_pipeline.md"; rm -f "$R/.claude/pipeline/feature_pipeline.md.bak"
F=app/features
mk_pkg "$R/$F/feat" feat
printf 'class Base {}\n' > "$R/$F/feat/lib/src/data/base_impl.dart"
commit "$R" "chore: develop" >/dev/null
# MR parente : develop ← feature/parent, deux fichiers
git -C "$R" checkout -q -b feature/parent
printf 'class P1 {}\n' > "$R/$F/feat/lib/src/data/p1_impl.dart"
printf 'class P2 {}\n' > "$R/$F/feat/lib/src/data/p2_impl.dart"
commit "$R" "feat(feat): parente" >/dev/null
# MR empilée : feature/parent ← feature/child, un fichier
git -C "$R" checkout -q -b feature/child
printf 'class C {}\n' > "$R/$F/feat/lib/src/data/c_impl.dart"
printf '// test\n' > "$R/$F/feat/test/c_test.dart"
commit "$R" "feat(feat): enfant" >/dev/null
git clone -q --bare "$R" "$D/remote.git"
git -C "$R" remote add origin "$D/remote.git"
git -C "$R" push -q origin develop feature/parent feature/child 2>/dev/null
git -C "$R" fetch -q origin

echo "gauntlet.sh — GAUNTLET_BASE prime sur base_branch"
export GAUNTLET_MODE=extend GAUNTLET_PACKAGE="$F/feat" GAUNTLET_FEATURES_ROOT="$D/features"
run_g "$R" no_temp_markers feat
expect_out "périmètre : 4 fichier(s) nouveau(x)" "contrôle : sans GAUNTLET_BASE, périmètre contre develop (inchangé)"
GAUNTLET_BASE=origin/feature/parent run_g "$R" no_temp_markers feat
expect_out "périmètre : 2 fichier(s) nouveau(x)" "GAUNTLET_BASE=origin/feature/parent : seuls les fichiers de la MR"
GAUNTLET_BASE=feature/parent run_g "$R" no_temp_markers feat
expect_out "périmètre : 2 fichier(s) nouveau(x)" "GAUNTLET_BASE en nom de branche locale"
printf '{"mode":"extend","package":"%s","base":"develop"}\n' "$F/feat" > "$D/features/feat/pipeline.json"
GAUNTLET_BASE=origin/feature/parent run_g "$R" no_temp_markers feat
expect_out "périmètre : 2 fichier(s) nouveau(x)" "GAUNTLET_BASE prime sur pipeline.json → base"
rm -f "$D/features/feat/pipeline.json"
unset GAUNTLET_MODE GAUNTLET_PACKAGE GAUNTLET_FEATURES_ROOT

echo "pr_gauntlet.sh — MR empilée mesurée contre sa cible"
PROUT="$D/out"
OUT="$(cd "$R" && bash "$PR_GAUNTLET" feature/child --base feature/parent --out "$PROUT" 2>&1)"; RC=$?
expect_file_has "$PROUT/report.md" "fichier(s)" "checks PR écrits"
want="$(git -C "$R" diff --name-only origin/feature/parent...origin/feature/child -- "$F/feat/lib" "$F/feat/test" | grep -c .)"
expect_file_has "$PROUT/feat.log" "périmètre : $want fichier(s) nouveau(x)" "gauntlet du package : même périmètre que git diff cible...HEAD ($want)"
OUT="$(cat "$PROUT/feat.log" 2>/dev/null)"
expect_no_out "p1_impl.dart" "le fichier de la MR parente n'est pas jugé"

finish
