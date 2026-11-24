#!/usr/bin/env bash
# checks_qa.sh — QA Maestro : build, install, flows par plateforme, captures. Sourcé par gauntlet.sh.
#
# Flows : <package>/maestro/*.yaml, un par scénario Gherkin. Plateformes : qa.platforms ; en gabarit S
# (pipeline.json → size), une seule (qa.platform_s, sinon la première). Variables injectées :
#   APP_ID          appId de la plateforme (android.app_id / ios.app_id)
#   SCREENSHOT_DIR  « . » : le dossier du run de Maestro ; les captures sont recopiées dans .claude/features/<f>/qa/<platform>/
# Un flow écrit ses captures avec : - takeScreenshot: ${SCREENSHOT_DIR}/<scenario>
# Le run précédent (captures, report.xml, maestro.log) est déplacé dans qa/<platform>/_runs/<date>/, jamais
# effacé. Un config.yaml dans <package>/maestro/ est passé à Maestro (--config : executionOrder…).
# iOS : avec ios.simulator_base, chaque run a son simulateur, « <modèle> · feature-<feature> » (sim.sh ensure,
# nom surchargé par GAUNTLET_SIM_NAME), à supprimer avec le worktree. Sans, ios.simulator, partagé.
# GAUNTLET_SIM_UDID impose le simulateur (/reviewPR : celui de la revue, review.sh qa) et passe avant tout.
#
# Projet à plusieurs apps (montre et téléphone…) : pipeline.json → qa_app (posé par `pipeline.sh qa-app`) choisit,
# pour cette feature, build, APK, applicationId, app_dir, AVD (qa_app.android.*) et dossier de flows
# (qa_app.flows, relatif à la racine). Lu avant la config du projet ; GAUNTLET_QA_FLOWS passe encore avant.
#
# Seed : un seed.sh dans le dossier de flows → les flows sont joués un par un (ordre et sélection de config.yaml :
# flows, includeTags, excludeTags, executionOrder.flowsOrder, lus par qa_flows.py), et seed.sh tourne avant
# chacun : `bash seed.sh <flow> <plateforme> <appareil> <appId>` (aussi en variables QA_FLOW, QA_PLATFORM,
# QA_DEVICE, APP_ID, QA_FLOWS_DIR), depuis la racine du repo. Il remet les données de l'app (adb push, run-as,
# sqlite3…) ; un exit ≠ 0 rougit ce flow, qui n'est pas joué. Sortie dans qa/<plateforme>/seed.log.

# qa_cfg <plateforme> <champ> [défaut] — qa_app.<plateforme>.<champ> de la feature, sinon <plateforme>.<champ>
# du projet (app_dir : la clé du projet est app_dir, sans plateforme).
qa_cfg() {
  local v; v="$(pipeline_get ".qa_app.$1.$2")"
  if [ -n "$v" ]; then printf '%s' "$v"; return; fi
  if [ "$2" = app_dir ]; then cfg app_dir "${3:-}"; else cfg "$1.$2" "${3:-}"; fi
}

wait_until() { # wait_until <secondes> <cmd...>
  local t="$1"; shift
  while [ "$t" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; sleep 2; t=$((t-2)); done
  return 1
}

EMULATOR="${GAUNTLET_EMULATOR:-$HOME/Library/Android/sdk/emulator/emulator}"   # GAUNTLET_EMULATOR : tests
android_online() { adb -s "$1" get-state 2>/dev/null | grep -q device; }
# android_boot <avd> <serial> [options emulator…] — démarre l'AVD sur le port du serial, attend la fin du boot
android_boot() {
  local avd="$1" serial="$2"; shift 2
  info "démarrage de l'AVD $avd ($serial${*:+, $*})"
  nohup "$EMULATOR" -avd "$avd" -port "${serial#emulator-}" -no-snapshot-load "$@" >"$GAUNTLET_OUT/emulator.log" 2>&1 &
  wait_until 180 sh -c "adb -s $serial shell getprop sys.boot_completed 2>/dev/null | grep -q 1" || { ko "l'émulateur n'a pas booté (voir .gauntlet/emulator.log)"; return 1; }
}
# qa_android_serial — l'émulateur de la feature, selon pipeline.json → qa_devices.android (preflight) :
#   fresh | prepared  instance jetable de android.avd (-read-only : l'AVD n'est pas modifié, plusieurs
#                     instances possibles), sur un port libre, gardée pour la feature (.gauntlet/android_serial)
#   reuse             l'appareil nommé : un serial en ligne ; sinon un nom d'AVD, dont l'instance qui tourne déjà
#                     est reprise (adb emu avd name), et démarrée seulement s'il n'y en a aucune
#   sans choix        android.serial, partagé (comportement d'avant le preflight)
qa_android_serial() { # → serial
  local avd mode dev port
  avd="$(qa_cfg android avd)"; mode="$(pipeline_get .qa_devices.android.mode)"; dev="$(pipeline_get .qa_devices.android.device)"
  case "$mode" in
    reuse)
      if android_online "$dev"; then serial="$dev"; info "émulateur réutilisé : $dev"; return 0; fi
      # Un nom d'AVD : son instance déjà démarrée (par Thibault, ou par un run d'avant), jamais une deuxième.
      serial="$(android_serial_of_avd "$dev")"
      [ -n "$serial" ] && { info "émulateur réutilisé : $dev ($serial)"; echo "$serial" > "$GAUNTLET_OUT/android_serial"; return 0; }
      if [[ "$dev" =~ ^emulator-[0-9]+$ ]] || ! android_avd_exists "$dev"; then
        ko "appareil « $dev » (qa_devices.android.device) : ni serial en ligne, ni AVD connu (adb devices, emulator -list-avds)"; return 1
      fi
      serial="$(android_free_serial)" || return 1
      android_boot "$dev" "$serial" || return 1
      echo "$serial" > "$GAUNTLET_OUT/android_serial" ;;
    fresh|prepared)
      [ -n "$avd" ] || { ko "android.avd non configuré : pas d'AVD à cloner"; return 1; }
      serial="$(cat "$GAUNTLET_OUT/android_serial" 2>/dev/null)"
      if android_online "${serial:-none}"; then info "émulateur de la feature : $avd ($serial)"; return 0; fi
      serial="$(android_free_serial)" || return 1
      android_boot "$avd" "$serial" -read-only || return 1
      echo "$serial" > "$GAUNTLET_OUT/android_serial" ;;
    *)
      # qa_app.android.avd (autre app, autre appareil) : android.serial est celui de l'app du projet, pas le sien.
      if [ -n "$(pipeline_get .qa_app.android.avd)" ]; then
        serial="$(android_serial_of_avd "$avd")"
        [ -n "$serial" ] && { info "émulateur de qa_app.android.avd : $avd ($serial)"; return 0; }
        serial="$(android_free_serial)" || return 1
        android_boot "$avd" "$serial" || return 1
        return 0
      fi
      serial="$(cfg android.serial emulator-5554)"
      if ! android_online "$serial"; then
        [ -n "$avd" ] || { ko "android.avd non configuré et $serial hors ligne"; return 1; }
        # android.emulator = cli : Android CLI démarre l'AVD (sans fenêtre) et choisit le port ; son serial remplace
        # android.serial pour ce run. Non essayé (Android CLI absent de la machine où c'est écrit).
        if [ "$(cfg android.emulator)" = cli ] && [ -x "$CLAUDE_STACKS_DIR/android/android_cli.sh" ]; then
          info "démarrage de l'AVD $avd par Android CLI"
          serial="$(cd "$PROJECT_ROOT" && bash "$CLAUDE_STACKS_DIR/android/android_cli.sh" emulator "$avd" 2>"$GAUNTLET_OUT/emulator.log")"
          android_online "${serial:-none}" || { ko "Android CLI n'a pas démarré $avd (voir .gauntlet/emulator.log)"; return 1; }
        else
          android_boot "$avd" "$serial" || return 1
        fi
      fi ;;
  esac
}
# android_serial_of_avd <avd> — serial de l'émulateur en ligne qui fait tourner cet AVD, vide s'il n'y en a pas
android_serial_of_avd() {
  local s
  for s in $(adb devices 2>/dev/null | awk '$1 ~ /^emulator-[0-9]+$/ && $2 == "device" {print $1}'); do
    [ "$(adb -s "$s" emu avd name 2>/dev/null | head -1 | tr -d '\r')" = "$1" ] && { printf '%s\n' "$s"; return 0; }
  done
  return 0
}
android_avd_exists() { "$EMULATOR" -list-avds 2>/dev/null | tr -d '\r' | grep -qxF -- "$1"; }
android_free_serial() {
  local p
  for p in 5560 5562 5564 5566 5568 5570 5572 5574 5576 5578; do
    android_online "emulator-$p" || adb devices 2>/dev/null | grep -q "emulator-$p" || { printf 'emulator-%s\n' "$p"; return 0; }
  done
  ko "aucun port d'émulateur libre (5560-5578)"; return 1
}

qa_prepare_android() { # → QA_DEVICE
  local serial apk
  qa_android_serial || return 1
  adb -s "$serial" shell settings put global window_animation_scale 0 >/dev/null 2>&1
  adb -s "$serial" shell settings put global transition_animation_scale 0 >/dev/null 2>&1
  adb -s "$serial" shell settings put global animator_duration_scale 0 >/dev/null 2>&1
  local build; build="$(qa_cfg android build)"
  info "build android : $build${QA_APP_NOTE:+ ($QA_APP_NOTE)}"
  # shellcheck disable=SC2086
  (cd "$PROJECT_ROOT/$(qa_cfg android app_dir .)" && $build >"$GAUNTLET_OUT/build_android.log" 2>&1) || { ko "build android échoué (voir .gauntlet/build_android.log)"; tail -20 "$GAUNTLET_OUT/build_android.log"; return 1; }
  apk="$PROJECT_ROOT/$(qa_cfg android apk)"
  [ -f "$apk" ] || { ko "APK introuvable : $apk"; return 1; }
  adb -s "$serial" install -r -d "$apk" >/dev/null 2>&1 || { ko "adb install échoué"; return 1; }
  QA_DEVICE="$serial"
}

# qa_ios_udid — the run's own clone of ios.simulator_base (booted by sim.sh), else the shared ios.simulator.
# Preflight (pipeline.json → qa_devices.ios) : reuse → le simulateur nommé ; fresh | prepared → le clone.
qa_ios_udid() {
  local sim name mode dev
  if [ -n "${GAUNTLET_SIM_UDID:-}" ]; then
    udid="$GAUNTLET_SIM_UDID"
    xcrun simctl list devices available -j | jq -e --arg u "$udid" '[.devices[][] | select(.udid==$u)] | length > 0' >/dev/null \
      || { ko "simulateur imposé $udid introuvable (GAUNTLET_SIM_UDID)"; return 1; }
    info "simulateur imposé : $udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
    return 0
  fi
  mode="$(pipeline_get .qa_devices.ios.mode)"; dev="$(pipeline_get .qa_devices.ios.device)"
  if [ "$mode" = reuse ]; then
    udid="$(xcrun simctl list devices available -j | jq -r --arg k "$dev" '[.devices[][] | select(.name==$k or .udid==$k)][0].udid // empty')"
    [ -n "$udid" ] || { ko "simulateur « $dev » (qa_devices.ios.device) introuvable"; return 1; }
    info "simulateur réutilisé : $dev ($udid)"
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
    return 0
  fi
  if [ -n "$mode" ] && [ -z "$(cfg ios.simulator_base)" ]; then
    ko "qa_devices.ios = $mode mais pas de ios.simulator_base à cloner : configure le modèle, ou choisis reuse"; return 1
  fi
  if [ -n "$(cfg ios.simulator_base)" ]; then
    name="${GAUNTLET_SIM_NAME:-feature-$FEATURE}"
    udid="$(cd "$PROJECT_ROOT" && SIM_BASE="$(cfg ios.simulator_base)" "$HOME/.claude/scripts/sim.sh" ensure "$name" 2>"$GAUNTLET_OUT/sim.log")" \
      || { sed 's/^/   /' "$GAUNTLET_OUT/sim.log"; ko "pas de simulateur pour ce run (sim.sh ensure $name)"; return 1; }
    info "simulateur du run : $(cfg ios.simulator_base) · $name ($udid)"
    return 0
  fi
  sim="$(cfg ios.simulator 'iPhone 16 Pro')"
  udid="$(xcrun simctl list devices available -j | jq -r --arg n "$sim" '.devices[][] | select(.name==$n) | .udid' | head -1)"
  [ -n "$udid" ] || { ko "simulateur '$sim' introuvable"; return 1; }
  info "simulateur partagé : $sim ($udid) — pas de ios.simulator_base"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
}

qa_prepare_ios() { # → QA_DEVICE
  local udid app
  qa_ios_udid || return 1
  open -a Simulator >/dev/null 2>&1 || true
  wait_until 120 sh -c "xcrun simctl list devices -j | jq -e '.devices[][] | select(.udid==\"$udid\" and .state==\"Booted\")'" || { ko "le simulateur n'a pas booté"; return 1; }
  local build; build="$(cfg ios.build)"
  # Without an explicit device, flutter build ios can fail silently (watch companion) and leave a stale .app.
  case " $build " in *" -d "*) ;; *) build="$build -d $udid" ;; esac
  info "build ios : $build"
  # shellcheck disable=SC2086
  (cd "$PROJECT_ROOT/$(cfg app_dir .)" && $build >"$GAUNTLET_OUT/build_ios.log" 2>&1) || { ko "build ios échoué (voir .gauntlet/build_ios.log)"; tail -20 "$GAUNTLET_OUT/build_ios.log"; return 1; }
  app="$PROJECT_ROOT/$(cfg ios.app)"
  [ -d "$app" ] || { ko ".app introuvable : $app"; return 1; }
  xcrun simctl install "$udid" "$app" || { ko "simctl install échoué"; return 1; }
  QA_DEVICE="$udid"
}

# qa_platforms — qa.platforms ; en gabarit S, une seule : qa.platform_s, sinon la première de la liste.
qa_platforms() {
  if [ "$SIZE" = S ]; then
    local p; p="$(cfg qa.platform_s)"; [ -n "$p" ] || p="$(cfg_list qa.platforms | head -1)"
    printf '%s\n' "$p"
  else
    cfg_list qa.platforms
  fi
}

# qa_archive_previous <out> — moves the previous run's captures, report and log to <out>/_runs/<date of
# that run>/ instead of deleting them: a single-use flow (one that changes server state) cannot be replayed
# to get its captures back. Maestro's own timestamped folders (--test-output-dir) are left in place.
qa_archive_previous() {
  local out="$1" ref dest f
  for ref in "$out"/maestro.log "$out"/report*.xml "$out"/*.png ""; do [ -f "$ref" ] && break; done
  [ -n "$ref" ] || return 0
  dest="$out/_runs/$(date -r "$ref" '+%Y-%m-%d_%H%M%S' 2>/dev/null || date '+%Y-%m-%d_%H%M%S')"
  mkdir -p "$dest"
  for f in "$out"/*.png "$out"/report*.xml "$out"/maestro.log "$out"/seed.log; do [ -f "$f" ] && mv "$f" "$dest/"; done
  info "run précédent conservé : ${dest#$PROJECT_ROOT/}/"
}

# qa_fingerprint — the state a QA run depends on: HEAD plus uncommitted and untracked changes under app_dir
# (flows included). .claude/ is excluded: the run itself writes its captures there.
# The feature's qa_app (other app, other flows folder) is part of that state.
qa_fingerprint() {
  local app f; app="$(cfg app_dir .)"
  {
    git -C "$PROJECT_ROOT" rev-parse HEAD
    pipeline_get '.qa_app'
    for app in $( { cfg app_dir .; echo; pipeline_get '.qa_app.android.app_dir'; echo; pipeline_get '.qa_app.flows'; } | grep -v '^$' | awk '!seen[$0]++'); do
      # --submodule=diff : a submodule (dskit) changes the state through its content, not only its gitlink.
      git -C "$PROJECT_ROOT" diff --submodule=diff HEAD -- "$app" ':(exclude,glob)**/.claude/**'
      untracked "$app" | grep -v '/\.claude/' | grep -v '^\.claude/' \
        | while IFS= read -r f; do shasum "$PROJECT_ROOT/$f"; done
    done
  } 2>/dev/null | shasum | cut -d' ' -f1
}

# qa_device — sans build ni flow : démarre (ou clone) l'appareil de chaque plateforme pour cette feature et
# imprime son identifiant. Quentin s'en sert pour préparer l'état demandé (qa_devices.<pf>.mode = prepared)
# avant de lancer les flows.
check_qa_device() {
  local platform udid serial rc=0
  for platform in $(qa_platforms); do
    case "$platform" in
      ios) qa_ios_udid && info "ios : $udid" || rc=1 ;;
      android) qa_android_serial && info "android : $serial" || rc=1 ;;
    esac
    local st; st="$(pipeline_get ".qa_devices.$platform.state")"
    [ -n "$st" ] && info "état à préparer ($platform) : $st"
  done
  return $rc
}
# qa_device_ready <plateforme> — mode prepared : l'état décrit au preflight doit avoir été préparé.
qa_device_ready() {
  [ "$(pipeline_get ".qa_devices.$1.mode")" = prepared ] || return 0
  [ -n "$(pipeline_get ".qa_devices.$1.prepared_at")" ] && return 0
  ko "qa_devices.$1 = prepared, état pas encore préparé : « $(pipeline_get ".qa_devices.$1.state") » — gauntlet.sh qa_device $FEATURE, préparer l'appareil, puis pipeline.sh devices $FEATURE $1 prepared-done"
  return 1
}

# qa_without_flows — feature sans écran : pas d'appareil ni de build ici, l'agent QA a joué chaque scénario
# lui-même (adb shell cmd app_function…). Par plateforme, qa_verdicts.py exige un verdict par scénario de §4
# dans qa.md, ✓ partout, et pour chaque ✓ un fichier de sortie brute cité, présent dans qa/<plateforme>/.
qa_without_flows() {
  local platform rc=0
  info "feature sans écran : QA sans flow Maestro, verdicts lus dans ${FEATURE_DIR#$PROJECT_ROOT/}/qa.md"
  for platform in $(qa_platforms); do
    if python3 "$GAUNTLET_ROOT/qa_verdicts.py" --spec "$FEATURE_DIR/spec.md" --qa "$FEATURE_DIR/qa.md" \
         --raw "$FEATURE_DIR/qa/$platform" --platform "$platform"; then
      ok "qa $platform (verdicts de qa.md)"
    else
      ko "qa $platform rouge : verdicts de qa.md"; rc=1
    fi
  done
  return $rc
}

# qa_maestro <out> <appId> <report.xml> <flow ou dossier> — un `maestro test` (variables maestro_cfg, QA_DEVICE
# de check_qa)
qa_maestro() {
  MAESTRO_DRIVER_STARTUP_TIMEOUT="${MAESTRO_DRIVER_STARTUP_TIMEOUT:-180000}" maestro test --device "$QA_DEVICE" -e "APP_ID=$2" -e "SCREENSHOT_DIR=." ${maestro_cfg[@]+"${maestro_cfg[@]}"} \
    --format junit --output "$3" --test-output-dir "$1" "$4"
}

# qa_run_seeded <plateforme> <out> <dossier> <seed.sh> <appId> — seed.sh puis un `maestro test` par flow, dans
# l'ordre et la sélection de config.yaml (qa_flows.py). Un rapport par flow : report_<flow>.xml.
qa_run_seeded() {
  local platform="$1" out="$2" dir="$3" seed="$4" app_id="$5" list f name rc=0
  list="$(python3 "$GAUNTLET_ROOT/qa_flows.py" "$dir" 2>&1)" || { ko "config.yaml illisible pour les flows un par un : $list"; return 1; }
  [ -n "$list" ] || { ko "aucun flow retenu par ${dir#$PROJECT_ROOT/}/config.yaml (includeTags, flows)"; return 1; }
  : >"$out/maestro.log"; : >"$out/seed.log"
  while IFS= read -r f; do
    name="$(basename "${f%.*}")"
    echo "== seed $name" >>"$out/seed.log"
    if ! (cd "$PROJECT_ROOT" && QA_FLOW="$name" QA_PLATFORM="$platform" QA_DEVICE="$QA_DEVICE" APP_ID="$app_id" QA_FLOWS_DIR="$dir" \
            bash "$seed" "$name" "$platform" "$QA_DEVICE" "$app_id") >>"$out/seed.log" 2>&1 </dev/null; then
      ko "seed rouge avant $name (voir ${out#$PROJECT_ROOT/}/seed.log) : flow non joué"; rc=1; continue
    fi
    echo "== flow $name" >>"$out/maestro.log"
    qa_maestro "$out" "$app_id" "$out/report_$name.xml" "$f" >>"$out/maestro.log" 2>&1 </dev/null || rc=1
  done <<<"$list"
  info "seed : $(grep -c '^== seed' "$out/seed.log") fois, flows : $(printf '%s\n' "$list" | wc -l | tr -d ' ')"
  return $rc
}

# GAUNTLET_QA_REUSE=1 (set by the feature-qa end hook): if a QA run already finished on the same state
# (qa_fingerprint), its verdict is reused and the flows are not replayed. A manual `gauntlet.sh qa` always runs.
check_qa() {
  # GAUNTLET_QA_FLOWS : autre dossier de flows (les flows de /reviewPR vivent hors du repo) ; puis qa_app.flows de
  # la feature (l'app jouée n'est pas celle du package) ; sinon <package>/maestro.
  local own_flows; own_flows="$(pipeline_get .qa_app.flows)"
  local flows_dir="${GAUNTLET_QA_FLOWS:-${own_flows:+$PROJECT_ROOT/$own_flows}}" nflows platform out app_id rc=0 prc failures shots fp marker
  flows_dir="${flows_dir:-$PKG_DIR/maestro}"
  local last="$GAUNTLET_OUT/qa_last_run.json" failed_platforms="" seed="" QA_APP_NOTE=""
  [ -n "$(pipeline_get '.qa_app // empty | tostring')" ] && QA_APP_NOTE="qa_app de la feature"
  [ -n "$own_flows" ] && [ -z "${GAUNTLET_QA_FLOWS:-}" ] && info "flows de la feature (qa_app.flows) : $own_flows/"
  fp="$(qa_fingerprint)"
  if [ -n "${GAUNTLET_QA_REUSE:-}" ] && [ -f "$last" ] && [ "$(jq -r '.fingerprint // empty' "$last")" = "$fp" ]; then
    info "un run QA a fini sur ce même état ($(jq -r '.date' "$last"), commit $(jq -r '.commit[0:8]' "$last")) : verdict réutilisé, flows non rejoués"
    for platform in $(jq -r '.failed[]?' "$last"); do ko "qa $platform rouge à ce run (voir ${FEATURE_DIR#$PROJECT_ROOT/}/qa/$platform/maestro.log)"; done
    [ "$(jq -r '.ok' "$last")" = true ]; return
  fi
  # config.yaml is Maestro's workspace config (executionOrder, flow globs), not a flow.
  nflows="$(find "$flows_dir" -maxdepth 1 -name '*.yaml' ! -name config.yaml 2>/dev/null | wc -l | tr -d ' ')"
  # A config.yaml that selects (includeTags, flows) in a shared folder: only the flows Maestro will play must bring
  # a capture. Unreadable for qa_flows.py: the plain count above.
  local selected
  if [ -f "$flows_dir/config.yaml" ] && selected="$(python3 "$GAUNTLET_ROOT/qa_flows.py" "$flows_dir" 2>/dev/null)"; then
    nflows="$(printf '%s' "$selected" | grep -c .)"
  fi
  # In extend mode the folder also holds the flows of earlier features (config.yaml includeTags keeps
  # them from running): only the flows the feature added must bring a capture.
  if [ "$MODE" = extend ] && [ -z "${GAUNTLET_QA_FLOWS:-}" ]; then
    local base f rel
    base="$(merge_base)"; nflows=0
    for f in "$flows_dir"/*.yaml; do
      [ -f "$f" ] && [ "$(basename "$f")" != config.yaml ] || continue
      rel="${f#$PROJECT_ROOT/}"
      git -C "$PROJECT_ROOT" cat-file -e "$base:$rel" 2>/dev/null || nflows=$((nflows + 1))
    done
  fi
  # Feature sans écran (la stack le dit : qa_screen_files ne rend aucun fichier) et sans flow : la QA s'est
  # faite hors Maestro (adb, ligne de commande), le gate juge le tableau de verdicts de qa.md.
  if [ "$nflows" = 0 ] && [ -z "${GAUNTLET_QA_FLOWS:-}" ] && declare -F qa_screen_files >/dev/null && [ -z "$(qa_screen_files)" ]; then
    qa_without_flows; return
  fi
  [ "$nflows" -gt 0 ] || { ko "aucun flow dans ${flows_dir#$PROJECT_ROOT/}/"; return 1; }
  # Passed explicitly: without it, `maestro test <dir>` was seen ignoring config.yaml (executionOrder).
  local maestro_cfg=()
  [ -f "$flows_dir/config.yaml" ] && { maestro_cfg=(--config "$flows_dir/config.yaml"); info "config Maestro : ${flows_dir#$PROJECT_ROOT/}/config.yaml"; }
  [ -f "$flows_dir/seed.sh" ] && { seed="$flows_dir/seed.sh"; info "seed : ${seed#$PROJECT_ROOT/}, avant chaque flow (flows joués un par un)"; }
  [ "$SIZE" = S ] && info "gabarit S : QA sur $(qa_platforms) seulement"
  for platform in $(qa_platforms); do
    section "qa $platform"
    out="$FEATURE_DIR/qa/$platform"; mkdir -p "$out"; qa_archive_previous "$out"
    QA_DEVICE=""
    qa_device_ready "$platform" || { rc=1; failed_platforms="$failed_platforms $platform"; continue; }
    "qa_prepare_$platform" || { rc=1; failed_platforms="$failed_platforms $platform"; continue; }
    app_id="$(qa_cfg "$platform" app_id)"
    marker="$GAUNTLET_OUT/qa_${platform}_started"; touch "$marker"
    if [ -n "$seed" ]; then
      qa_run_seeded "$platform" "$out" "$flows_dir" "$seed" "$app_id"; prc=$?
    else
      # SCREENSHOT_DIR relatif : Maestro (2.12+) refuse un takeScreenshot hors du dossier horodaté qu'il crée sous
      # --test-output-dir (« Invalid path ») ; les captures du run sont ensuite recopiées dans $out.
      qa_maestro "$out" "$app_id" "$out/report.xml" "$flows_dir" >"$out/maestro.log" 2>&1; prc=$?
    fi
    failures="$(cat "$out"/report*.xml 2>/dev/null | grep -oE '(failures|errors)="[0-9]+"' | grep -oE '[0-9]+' | paste -sd+ - | bc 2>/dev/null)"
    [ -n "$failures" ] || failures="?"
    find "$out" -mindepth 2 -name '*.png' -newer "$marker" -not -path "$out/_runs/*" -exec cp {} "$out/" \; 2>/dev/null
    # This run's captures only, recopied at the top of $out: archived runs and Maestro's folders stay on disk.
    shots="$(find "$out" -maxdepth 1 -name '*.png' -newer "$marker" | wc -l | tr -d ' ')"
    info "$nflows flow(s), échecs : ${failures:-?}, captures : $shots"
    if [ "$prc" != 0 ] || [ "${failures:-1}" != 0 ]; then
      grep -E 'FAILED|Failed|failed' "$out/maestro.log" | head -20 | sed 's/^/   /'
      # Android CLI présent : la hiérarchie de l'écran où le flow s'est arrêté (testTags, textes, bornes), pour
      # l'agent QA qui cherche pourquoi un élément est introuvable. Absent : rien.
      [ "$platform" = android ] && [ -x "$CLAUDE_STACKS_DIR/android/android_cli.sh" ] \
        && (cd "$PROJECT_ROOT" && bash "$CLAUDE_STACKS_DIR/android/android_cli.sh" layout "$out/layout.json" "$QA_DEVICE" >/dev/null 2>&1) \
        && info "écran à l'arrêt : ${out#$PROJECT_ROOT/}/layout.json (android layout)"
      ko "qa $platform rouge (voir ${out#$PROJECT_ROOT/}/maestro.log)"; rc=1; failed_platforms="$failed_platforms $platform"
    elif [ "$shots" -lt "$nflows" ]; then
      ko "qa $platform : $shots capture(s) pour $nflows flow(s) — chaque flow doit prendre au moins une capture"; rc=1; failed_platforms="$failed_platforms $platform"
    else
      ok "qa $platform"
    fi
  done
  jq -n --arg fp "$fp" --arg commit "$(git -C "$PROJECT_ROOT" rev-parse HEAD)" --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" \
        --arg failed "$failed_platforms" \
        '{fingerprint:$fp, commit:$commit, ok:$ok, date:(now|todate), failed:($failed|split(" ")|map(select(.!="")))}' > "$last"
  return $rc
}
