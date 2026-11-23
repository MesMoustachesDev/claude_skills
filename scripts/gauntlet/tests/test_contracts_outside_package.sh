#!/usr/bin/env bash
# Repro — contracts.files ne voyait que le package de la feature. En mode create, des contrats posés dans un autre
# package ouvert par writes_extra (cas réel : une interface de repository, une entité et un use case dans
# core/lib/error/domain/) n'y étaient pas : le panneau ne les montrait pas en 1e et ils n'étaient pas protégés.
#   create et extend : les fichiers modifiés depuis la base, dans une zone de writes_extra (pipeline.json ou
#                      writes.extra du projet), qui suivent contract_globs, sont des contrats ;
#   contrôles : hors contract_globs, hors zone ouverte (même package), ou déjà sur la base → pas un contrat.
source "$(dirname "$0")/fixture.sh"
need_fvm

PIPELINE_SH="$TESTS_DIR/../../pipeline.sh"
F=app/features/feat; C=app/features/core; H=app/features/hades

setup() { # setup <mode>
  R="$TMP_ROOT/repo-$1"; mk_repo "$R"; write_cfg "$R" "writes.extra = $H/lib/**, $C/lib/flutter_riverpod.dart"
  mk_pkg "$R/$F" feat; mk_pkg "$R/$C" core; mk_pkg "$R/$H" hades
  mkdir -p "$R/$F/lib/src/domain" "$R/$C/lib/error/domain" "$R/$H/lib/src/domain"
  echo "abstract class Old {}" > "$R/$C/lib/error/domain/old.dart"
  commit "$R" "develop" >/dev/null
  git -C "$R" checkout -q -b feature/x
  pipeline "$R" x "{\"mode\":\"$1\",\"package\":\"$F\",\"writes_extra\":[\"$C/lib/**\"]}"
  echo "abstract class Repo {}" > "$R/$F/lib/src/domain/repo.dart"
  echo "abstract class ErrorRepository {}" > "$R/$C/lib/error/domain/error_repository.dart"
  echo "class ErrorEntity {}" > "$R/$C/lib/error/domain/error_entity.dart"
  echo "class ErrorBus {}" > "$R/$C/lib/error/error_bus.dart"
  echo "abstract class Theme {}" > "$R/$H/lib/src/domain/theme.dart"
  OUT="$(cd "$R" && bash "$PIPELINE_SH" commit-contracts x draft 2>&1)"; RC=$?
  expect_rc 0 "commit-contracts draft ($1)"
  OUT="$(jq -r '.contracts.files | join(",")' "$R/.claude/features/x/pipeline.json")"
}

for mode in create extend; do
  echo "$mode : contrats hors du package, dans la zone ouverte"
  setup "$mode"
  expect_out "$F/lib/src/domain/repo.dart" "le contrat du package reste"
  expect_out "$C/lib/error/domain/error_repository.dart" "l'interface de core (writes_extra de la feature)"
  expect_out "$C/lib/error/domain/error_entity.dart" "l'entité de core"
  expect_out "$H/lib/src/domain/theme.dart" "le contrat d'un package de writes.extra du projet"
  expect_no_out "error_bus.dart" "hors contract_globs : pas un contrat"
  expect_no_out "old.dart" "un fichier de la base n'est pas un contrat neuf"
done

echo "zone ouverte réduite à un fichier : le reste du package n'est pas à la feature"
R="$TMP_ROOT/repo-narrow"; mk_repo "$R"; write_cfg "$R" "writes.extra = $C/lib/flutter_riverpod.dart"
mk_pkg "$R/$F" feat; mk_pkg "$R/$C" core; mkdir -p "$R/$F/lib/src/domain" "$R/$C/lib/error/domain"
commit "$R" "develop" >/dev/null; git -C "$R" checkout -q -b feature/x
pipeline "$R" x "{\"mode\":\"create\",\"package\":\"$F\"}"
echo "abstract class Repo {}" > "$R/$F/lib/src/domain/repo.dart"
echo "abstract class Stray {}" > "$R/$C/lib/error/domain/stray.dart"
OUT="$(cd "$R" && bash "$PIPELINE_SH" contracts-files x 2>&1)"; RC=$?
expect_rc 0 "contracts-files"
expect_out "$F/lib/src/domain/repo.dart" "le contrat du package"
expect_no_out "stray.dart" "hors de la zone ouverte : pas un contrat"
finish
