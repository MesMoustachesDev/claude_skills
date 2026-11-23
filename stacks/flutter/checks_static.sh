#!/usr/bin/env bash
# checks_static.sh — analyse, format, génération, dépendances, stubs, métriques d'un package Flutter.
# Chaque check : fonction check_<nom> [mode], exit 0 = vert. Sourcé par stacks/flutter/checks.sh.

# capture <cmd...> — exécute dans PKG_DIR, affiche les 40 dernières lignes, retourne le code.
capture() {
  local out rc
  out="$(cd "$PKG_DIR" && "$@" 2>&1)"; rc=$?
  printf '%s\n' "$out" | tail -40
  return $rc
}

# analyze — le package compile ; les issues (warnings, infos) ne bloquent que dans les fichiers du périmètre.
# Packages de writes.extra modifiés par la feature (extra_test_packages) : analysés de même, à la suite.
check_analyze() {
  local rc=0
  analyze_pkg || rc=1
  each_extra_package extra_changed_packages analyze_pkg || rc=1
  return $rc
}
analyze_pkg() {
  local out rc issues targets=""
  # Couche : les fichiers de la moitié seulement ; une erreur de compilation dans un fichier que l'autre
  # moitié écrit en même temps n'est pas la sienne (le gate complet, après les deux, analyse tout).
  [ -n "${LAYER:-}" ] && targets="$(layer_files lib test | tr '\n' ' ')"
  if [ -n "${LAYER:-}" ] && [ -z "$targets" ] && [ "${EXTRA_PKG:-0}" = 1 ]; then
    info "aucun fichier de la couche $LAYER dans $PKG_REL"; return 0
  fi
  # shellcheck disable=SC2086
  out="$(cd "$PKG_DIR" && $FLUTTER analyze --fatal-warnings --fatal-infos --no-pub $targets 2>&1)"; rc=$?
  [ "$rc" = 0 ] && { info "aucune issue"; return 0; }
  # une erreur de compilation bloque toujours ; le reste est filtré au périmètre
  # (1c/1e : des erreurs dans les tests seulement sont à Théo, tests_to_realign)
  local errors
  errors="$(printf '%s\n' "$out" | grep -E '^\s*error •' | sed -E 's/^.* • (.*) • ([^ ]+\.dart):([0-9]+):[0-9]+ • .*$/\2:\3: \1/')"
  if [ -n "$errors" ] && tests_to_realign "$errors"; then
    out="$(printf '%s\n' "$out" | grep -vE '^\s*error •')"
  elif [ -n "$errors" ]; then printf '%s\n' "$out" | grep -E '^\s*error •' | head -30; ko "erreurs de compilation"; return 1; fi
  issues="$(printf '%s\n' "$out" | grep -E '^\s*(warning|info) •' | sed -E 's/^.* • ([^ ]+\.dart):([0-9]+):[0-9]+ • (.*)$/\1:\2: \3 — &/' | filter_scope_lines "$PKG_REL/" | sed -E 's/^([^:]+:[0-9]+): [^—]*— //')"
  [ -z "$issues" ] && { info "issues hors périmètre uniquement ($(printf '%s\n' "$out" | grep -cE '^\s*(warning|info) •'), préexistantes)"; return 0; }
  printf '%s\n' "$issues" | head -30
  ko "issues d'analyse dans le périmètre"
  return 1
}

# format [test] — seuls les fichiers du périmètre doivent être formatés.
#   test : test/ seulement (profil red : le test-writer ne peut pas corriger lib/).
# Packages de writes.extra modifiés par la feature : leurs fichiers du périmètre aussi.
check_format() {
  local rc=0
  format_pkg "${1:-}" || rc=1
  each_extra_package extra_changed_packages format_pkg "${1:-}" || rc=1
  return $rc
}
format_pkg() {
  local files dirs='lib|test'
  [ "${1:-}" = test ] && dirs='test'
  files="$(scope_files "$PKG_REL/" | grep -E "^($dirs)/" | while IFS= read -r f; do [ -f "$PKG_DIR/$f" ] && printf '%s\n' "$f"; done)"
  [ -n "$files" ] || { info "aucun fichier dart dans le périmètre"; return 0; }
  # shellcheck disable=SC2086
  capture $DART format --set-exit-if-changed --output=none $files
}

check_build_runner() {
  if ! has_dev_dep build_runner; then info "pas de build_runner dans le package, sauté"; return 0; fi
  # shellcheck disable=SC2086
  capture $DART run build_runner build --delete-conflicting-outputs || return 1
  # Couche, mode create : les tests générés (bdd_widget_test) n'existaient pas au calcul du périmètre.
  [ -n "${LAYER:-}" ] && scope_init
  return 0
}

check_no_stubs() {
  local hits
  # Not a stub: a port provider that must be overridden at the app root throws by design with a
  # "... must be overridden" message (same line or the next one once formatted). A line marked
  # `// gauntlet-ignore` (same line or the next one) is exempted too.
  local mark="${IGNORE_MARK:-gauntlet-ignore}" f
  # Couche : les stubs de l'autre moitié sont encore là, ils ne sont pas à elle.
  hits="$(grep -rl --include='*.dart' 'UnimplementedError' "$PKG_DIR/lib" 2>/dev/null | while IFS= read -r f; do
      [ -n "${LAYER:-}" ] && ! in_layer "$LAYER" "${f#$PKG_DIR/}" && continue
      awk -v mark="$mark" -v file="${f#$PKG_DIR/}" '
        { line[NR]=$0 }
        END {
          for (i=1;i<=NR;i++) {
            if (line[i] !~ /UnimplementedError/) continue
            near = line[i] "\n" line[i+1]
            if (index(near, mark) || near ~ /must be overridden/) continue
            print file":"i":"line[i]
          }
        }
      ' "$f"
    done)"
  [ -z "$hits" ] && return 0
  printf '%s\n' "$hits"; printf '\n%d stub(s) restant(s) dans lib/\n' "$(printf '%s\n' "$hits" | wc -l | tr -d ' ')"
  return 1
}

check_no_temp_markers() {
  local dirs="$PKG_DIR/lib"; [ -d "$PKG_DIR/test" ] && dirs="$dirs $PKG_DIR/test"
  local hits
  # shellcheck disable=SC2086
  # [DEBUG_ISSUE] : log de debug (règle debug_issue, /fix → no_debug_markers), à retirer avant de livrer.
  hits="$(grep -rnE --include='*.dart' 'TEMP VISUAL TEST|TEMP PIPELINE|\[DEBUG_ISSUE\]|(^|[^a-zA-Z_])print\(' $dirs 2>/dev/null | sed "s#^$PKG_DIR/##" | filter_scope_lines "$PKG_REL/")"
  [ -z "$hits" ] && return 0
  printf '%s\n' "$hits"; printf '\nmarqueurs temporaires, logs [DEBUG_ISSUE] ou print() à retirer\n'
  return 1
}

# error_handling — règle de base : un try/catch n'existe que dans lib/src/data/ (I/O). Partout ailleurs
# (domain, presentation, injection), l'échec circule en Either<ErrorEntity, T> rendu par la couche data.
# Périmètre : lignes ajoutées en mode extend, plus les lignes ajoutées depuis la base dans les packages
# feature de writes.extra (`<chemin>/lib/**`, appelants adaptés par la feature).
# `// gauntlet-ignore: <raison>` exempte une ligne.
ERROR_HANDLING_RE='(^|[^a-zA-Z_])try[[:space:]]*\{|(^|[^a-zA-Z_])catch[[:space:]]*\('
check_error_handling() {
  local hits="" extra g dir base
  if [ -d "$PKG_DIR/lib/src" ]; then
    hits="$(grep -rnE --include='*.dart' \
              "$ERROR_HANDLING_RE" "$PKG_DIR/lib/src" 2>/dev/null \
            | grep -v "^$PKG_DIR/lib/src/data/" | grep -v 'gauntlet-ignore' \
            | sed "s#^$PKG_DIR/##" | filter_scope_lines "$PKG_REL/")"
  fi
  # writes.extra : seules les zones `<pkg>/lib/**` d'un package à couches (lib/src/) sont scannées.
  base="$(merge_base)"
  extra="$(writes_extra | while IFS= read -r g; do
      case "$g" in (*/lib/\*\*) dir="${g%/\*\*}/src" ;; (*) continue ;; esac
      [ -d "$PROJECT_ROOT/$dir" ] || continue
      { diff_u0 "$base" "$dir" \
          | awk '/^\+\+\+ b\//{f=substr($0,7)} /^@@/{split($3,a,","); n=substr(a[1],2)} /^\+[^+]/{print f":"n": "substr($0,2); n++}'
        untracked "$dir" | grep '\.dart$' \
          | while IFS= read -r f; do grep -nE "" "$PROJECT_ROOT/$f" | sed "s#^#$f:#"; done
      } | grep '\.dart:' | grep -v '/lib/src/data/' | drop_generated \
        | grep -E "$ERROR_HANDLING_RE" | grep -v 'gauntlet-ignore'
    done)"
  hits="$(printf '%s\n%s\n' "$hits" "$extra" | grep -v '^$')"
  [ -z "$hits" ] && return 0
  printf '%s\n' "$hits"
  printf '\ntry/catch hors de lib/src/data/ : l'"'"'I/O et son try/catch vivent en data, qui rend Either<ErrorEntity, T> ;\n'
  printf 'domain et presentation composent ou déplient des Either, sans try/catch.\n'
  return 1
}

# deps — direction des couches : lib/src/<couche>/ n'importe que les couches listées dans deps.<couche>.
# Règles supplémentaires : imports package:/dart: uniquement (pas de relatif) ; domain sans packages interdits ;
# presentation ne référence aucun type *Repository (le BLoC passe par un use case).
PRESENTATION_REPOSITORY_RE='(^|[^A-Za-z0-9_])[A-Z][A-Za-z0-9_]*Repository([^A-Za-z0-9_]|$)'
# Type *Usecase / *UseCase, ou import d'un fichier domain/usecase/.
VIEW_USECASE_RE='(^|[^A-Za-z0-9_])[A-Z][A-Za-z0-9_]*(Usecase|UseCase)([^A-Za-z0-9_]|$)|domain/usecase/'
check_deps() {
  local layer allowed forbidden f ln line imp target g exempt rc=0 self="$PKG_NAME" viol="" mine debt
  # Mode extend : une violation sur une ligne que la feature n'a pas touchée est de la dette existante —
  # listée dans .gauntlet/debt_deps.txt (reprise dans l'evidence), pas bloquante.
  forbidden="$(cfg_list deps.domain_forbidden_packages)"
  # deps.exempt : globs relatifs au package, exemptés (dette existante assumée, tracée dans la config).
  exempt="$(cfg_list deps.exempt)"
  for layer in domain data presentation injection; do
    [ -d "$PKG_DIR/lib/src/$layer" ] || continue
    allowed="$(cfg_list "deps.$layer" | tr '\n' ' ')"
    while IFS= read -r line; do
      f="${line%%:*}"; ln="${line#*:}"; ln="${ln%%:*}"
      imp="$(printf '%s' "$line" | sed -E "s/^[^:]*:[0-9]+:[[:space:]]*import[[:space:]]+['\"]([^'\"]+)['\"].*/\1/")"
      for g in $exempt; do
        # shellcheck disable=SC2053
        [[ "$f" == $g ]] && continue 2
      done
      case "$imp" in
        package:*|dart:*) ;;
        *) viol+="$f:$ln: import relatif '$imp' (imports package: uniquement)"$'\n'; continue ;;
      esac
      if [[ "$imp" == package:$self/src/* ]]; then
        target="${imp#package:$self/src/}"; target="${target%%/*}"
        if [ "$target" != "$layer" ] && ! grep -qw "$target" <<<"$allowed"; then
          viol+="$f:$ln: $layer → $target interdit (autorisé : ${allowed:-rien})"$'\n'
        fi
      fi
      if [ "$layer" = domain ] && [ -n "$forbidden" ]; then
        for p in $forbidden; do
          if [[ "$imp" == "package:$p/"* ]]; then viol+="$f:$ln: domain importe $p (domaine impur)"$'\n'; fi
        done
      fi
    done < <(grep -rnE --include='*.dart' "^[[:space:]]*import[[:space:]]" "$PKG_DIR/lib/src/$layer" | sed "s#^$PKG_DIR/##" | drop_generated)
  done
  # presentation ne voit aucun repository, ni du package ni d'un autre (ErrorRepository de core compris) :
  # le BLoC appelle des use cases, et c'est le use case qui parle au repository (report d'erreur compris).
  if [ -d "$PKG_DIR/lib/src/presentation" ]; then
    while IFS= read -r line; do
      f="${line%%:*}"; ln="${line#*:}"; ln="${ln%%:*}"
      for g in $exempt; do
        # shellcheck disable=SC2053
        [[ "$f" == $g ]] && continue 2
      done
      target="$(printf '%s' "${line#*:*:}" | grep -oE "$PRESENTATION_REPOSITORY_RE" | head -1 | tr -cd 'A-Za-z0-9_')"
      viol+="$f:$ln: presentation → repository ($target) interdit : passer par un use case"$'\n'
    done < <(grep -rnE --include='*.dart' \
               "$PRESENTATION_REPOSITORY_RE" "$PKG_DIR/lib/src/presentation" \
             | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(//|\*|/\*)' | grep -v 'gauntlet-ignore' | sed "s#^$PKG_DIR/##" | drop_generated)
    # Une vue (tout presentation hors bloc/) ne voit aucun use case : elle lit son BLoC (provider de la DI)
    # et lui envoie des événements ; seul le BLoC appelle les use cases.
    while IFS= read -r line; do
      f="${line%%:*}"; ln="${line#*:}"; ln="${ln%%:*}"
      # Un BLoC hors d'un dossier bloc/ (assembler_view/assembler_bloc.dart) reste un BLoC.
      [[ "$f" == */bloc/* || "$f" == *_bloc.dart ]] && continue
      for g in $exempt; do
        # shellcheck disable=SC2053
        [[ "$f" == $g ]] && continue 2
      done
      target="$(printf '%s' "${line#*:*:}" | grep -oE "$VIEW_USECASE_RE" | head -1 | tr -cd 'A-Za-z0-9_/')"
      viol+="$f:$ln: vue → use case ($target) interdit : la vue passe par son BLoC"$'\n'
    done < <(grep -rnE --include='*.dart' \
               "$VIEW_USECASE_RE" "$PKG_DIR/lib/src/presentation" \
             | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(//|\*|/\*)' | grep -v 'gauntlet-ignore' | sed "s#^$PKG_DIR/##" | drop_generated)
  fi
  mine="$(printf '%s\n' "$viol" | grep -v '^$' | filter_scope_lines "$PKG_REL/")"
  printf '%s\n' "$viol" | grep -v '^$' \
    | M="$mine" awk 'BEGIN { n=split(ENVIRON["M"], a, "\n"); for (i=1; i<=n; i++) own[a[i]]=1 } !($0 in own)' > "$GAUNTLET_OUT/debt_deps.txt"
  if [ -s "$GAUNTLET_OUT/debt_deps.txt" ]; then
    info "dette existante (lignes que la feature n'a pas touchées, non bloquant, voir debt_deps.txt) :"
    sed 's/^/   · /' "$GAUNTLET_OUT/debt_deps.txt" | head -15
  fi
  if [ -n "$mine" ]; then printf '%s\n' "$mine" | sed 's/^/   ✗ /'; ko "dépendances entre couches violées par la feature"; rc=1; fi
  [ "$rc" = 0 ] && info "couches : $(for l in domain data presentation injection; do [ -d "$PKG_DIR/lib/src/$l" ] && printf '%s ' "$l"; done)"
  return $rc
}

DART_TOOLS="$GAUNTLET_ROOT/dart_tools"
# Les commandes dart tournent depuis APP_ROOT (app_dir, là où vit .fvmrc) pour que `fvm dart` résolve le
# SDK du projet : depuis la racine du repo, fvm retombe sur son SDK global. Le package d'outils est ciblé
# explicitement (-C / --packages).
ensure_dart_tools() {
  [ -f "$DART_TOOLS/.dart_tool/package_config.json" ] && return 0
  # shellcheck disable=SC2086
  (cd "$APP_ROOT" && $DART pub get -C "$DART_TOOLS" >/dev/null 2>&1) || { ko "dart pub get a échoué dans $DART_TOOLS (lancé depuis $APP_ROOT)"; return 1; }
}
run_dart_tool() { # run_dart_tool <script.dart> <args...>
  local script="$1"; shift
  # shellcheck disable=SC2086
  (cd "$APP_ROOT" && $DART --packages="$DART_TOOLS/.dart_tool/package_config.json" "$DART_TOOLS/bin/$script" "$@")
}

# stub_check — après ARCHITECT : chaque méthode des fichiers stub.include est `throw UnimplementedError()`, dans
# le package de la feature et dans chaque package de writes.extra dont le code a changé (each_src_package).
check_stub_check() {
  ensure_dart_tools || return 1
  each_src_package stub_check_pkg
}
# stub_check_pkg — le package courant : 0 ok, 1 méthode implémentée, 3 aucun fichier de stub.include dans le périmètre.
stub_check_pkg() {
  # Périmètre de la passe : lors d'un rejeu (pass_base), le code implémenté par une passe validée n'est
  # plus un stub et n'a pas à l'être.
  local files SCOPE_FILE SCOPE_ALL; use_pass_scope
  files="$(expand_globs "$PKG_DIR" $(cfg_list stub.include | tr '\n' ' ') | drop_generated)"
  # mode extend : seules les méthodes ajoutées doivent être des stubs
  [ -n "$files" ] && files="$(printf '%s\n' "$files" | filter_scope_files "$PKG_REL/")"
  if [ -z "$files" ]; then info "$PKG_REL : aucun fichier de stub.include dans le périmètre"; return 3; fi
  info "$(printf '%s\n' "$files" | wc -l | tr -d ' ') fichier(s) inspecté(s)"
  scope_for_tool "$PKG_REL/" "$GAUNTLET_OUT/scope_pkg.txt"
  # Version de base des fichiers modifiés : une méthode existante dont la signature change n'est pas un
  # contrat neuf et n'a pas à redevenir un stub.
  local base_dir="$GAUNTLET_OUT/stub_base" f
  rm -rf "$base_dir"; mkdir -p "$base_dir"
  if [ "$SCOPE_ALL" != 1 ]; then
    for f in $files; do
      mkdir -p "$base_dir/$(dirname "$f")"
      show_at "${PASS_BASE:-$(merge_base)}" "$PKG_REL/$f" > "$base_dir/$f" || rm -f "$base_dir/$f"
    done
  fi
  # shellcheck disable=SC2086
  run_dart_tool stub_check.dart --root "$PKG_DIR" --scope "$GAUNTLET_OUT/scope_pkg.txt" --base-dir "$base_dir" $(printf '%s ' $files)
}

# metrics_ratchet <violations> <fichier de dette> — mesure, à la merge-base, les fichiers des fonctions hors
# seuil. Une fonction qui l'était déjà, sur la même métrique, sans que la valeur augmente, part dans le fichier
# de dette (signalée, non bloquante). Une qui a grossi reste bloquante, avec sa valeur de base. Une fonction
# absente de la base (nouvelle, renommée) reste bloquante. Les violations qui restent sortent sur stdout.
metrics_ratchet() {
  local viol="$1" debt="$2" root=".dart_tool/gauntlet_metrics_base" json="$GAUNTLET_OUT/metrics_base.json" base f values
  base="$(merge_base)"; rm -rf "${PKG_DIR:?}/$root" "$json"
  for f in $(printf '%s\n' "$viol" | awk '{ split($2, p, ":"); print p[1] }' | sort -u); do
    mkdir -p "$PKG_DIR/$root/$(dirname "$f")"
    show_at "$base" "$PKG_REL/$f" > "$PKG_DIR/$root/$f" || rm -f "$PKG_DIR/$root/$f"
  done
  if [ -n "$(find "$PKG_DIR/$root" -name '*.dart' 2>/dev/null)" ]; then
    (cd "$PKG_DIR" && $DART pub global run dart_code_linter:metrics analyze "$root" \
        --no-congratulate --reporter=json --json-path="$json" >/dev/null 2>&1)
  fi
  rm -rf "${PKG_DIR:?}/$root"
  [ -s "$json" ] || { printf '%s\n' "$viol"; return; }
  values="$(jq -r --arg r "$root/" '.records[] | (.path | ltrimstr($r)) as $p | (.functions // {}) | to_entries[]
              | .key as $f | .value.metrics[] | "\($p) \($f) \(.metricsId)=\(.value)"' "$json")"
  printf '%s\n' "$viol" | BASE="$values" DEBT="$debt" awk '
    BEGIN { n=split(ENVIRON["BASE"], a, "\n")
            for (i=1;i<=n;i++) { split(a[i], w, " "); split(w[3], m, "="); b[w[1] " " w[2] " " m[1]]=m[2] } }
    { split($2, p, ":"); split($4, m, "="); k=p[1] " " $3 " " m[1]
      if ((k in b) && m[2]+0 <= b[k]+0) { line=$0; sub(/✗/, "(dette existante, n'"'"'a pas empiré)", line); print line > ENVIRON["DEBT"]; next }
      if (k in b) { print $0 " — a empiré, base " b[k]; next }
      print }'
}

# metrics — dart_code_linter, seuils depuis la config, rapport JSON filtré au périmètre : une fonction
# compte si l'une de ses lignes est nouvelle (extend) ou toujours (create). En extend, une fonction déjà hors
# seuil sur la base dont la mesure n'a pas augmenté est de la dette signalée (metrics_ratchet).
check_metrics() {
  local json="$GAUNTLET_OUT/metrics.json" viol
  (cd "$PKG_DIR" && $DART pub global run dart_code_linter:metrics analyze lib \
      --cyclomatic-complexity="$(cfg threshold.cyclomatic 10)" \
      --source-lines-of-code="$(cfg threshold.function_lines 30)" \
      --maximum-nesting-level="$(cfg threshold.nesting 3)" \
      --number-of-parameters="$(cfg threshold.parameters 4)" \
      --exclude="$(generated_dcl_exclude)" \
      --no-congratulate --reporter=json --json-path="$json" >/dev/null 2>&1)
  [ -s "$json" ] || { ko "dart_code_linter n'a produit aucun rapport"; return 1; }
  viol="$(jq -r '.records[] | .path as $p | (.functions // {}) | to_entries[] | .key as $f
            | .value.codeSpan.start.line as $s | .value.codeSpan.end.line as $e
            | .value.metrics[] | select(.level=="warning" or .level=="alarm")
            | "\($p):\($s):\($e) \($f) \(.metricsId)=\(.value)"' "$json" \
        | drop_generated | awk -v all="$SCOPE_ALL" -v prefix="$PKG_REL/" -v scope="$SCOPE_FILE" '
            BEGIN { while ((getline l < scope) > 0) { if (index(l, ":")) lines[l]=1; else files[l]=1 } }
            { split($1, a, ":"); f=prefix a[1]; s=a[2]+0; e=a[3]+0; keep=(all==1)||(f in files)
              if (!keep) for (i=s;i<=e;i++) if ((f":"i) in lines) { keep=1; break }
              if (keep) { sub(/:[0-9]+$/, "", $1); print "   ✗ " $0 } }')"
  # Dette existante qui n'a pas empiré : le script compare à la base, personne ne tranche à sa place.
  local debt="$GAUNTLET_OUT/metrics_debt.txt"; : > "$debt"
  if [ -n "$viol" ] && [ "$SCOPE_ALL" != 1 ]; then
    viol="$(metrics_ratchet "$viol" "$debt")"
    [ -s "$debt" ] && cat "$debt"
  fi
  # Dette acceptée par Thibault (`accept`) : pipeline.json → metrics_accepted, liste de
  # "<chemin dans le package> <Fonction>" ; affichée, non bloquante.
  local accepted
  accepted="$(pipeline_get '.metrics_accepted[]?')"
  if [ -n "$accepted" ] && [ -n "$viol" ]; then
    # Liste passée par l'environnement : l'awk de macOS refuse un retour à la ligne dans -v.
    local acc_awk='BEGIN { n=split(ENVIRON["ACC"], a, "\n"); for (i=1;i<=n;i++) ok[a[i]]=1 }
                   { split($2, p, ":"); hit=((p[1] " " $3) in ok) }'
    printf '%s\n' "$viol" | ACC="$accepted" awk "$acc_awk"' hit { sub(/✗/, "(dette acceptée)"); print }'
    viol="$(printf '%s\n' "$viol" | ACC="$accepted" awk "$acc_awk"' !hit')"
  fi
  [ -z "$viol" ] && { info "seuils : cyclo ≤ $(cfg threshold.cyclomatic 10), lignes ≤ $(cfg threshold.function_lines 30), imbrication ≤ $(cfg threshold.nesting 3), params ≤ $(cfg threshold.parameters 4) — rien à signaler dans le périmètre"; return 0; }
  printf '%s\n' "$viol" | head -40
  ko "métriques hors seuil dans le périmètre"
  return 1
}
