#!/usr/bin/env bash
# serena.sh — Serena (serveur MCP adossé aux LSP Dart et Kotlin) pour le pipeline (ADR 0018).
#
# Langages servis : ceux que prepare trouve prêts dans le worktree, l'un, l'autre ou les deux.
#   - Dart : .fvmrc, pubspec.yaml et package_config.json (`flutter pub get` fait).
#   - Kotlin : un settings.gradle(.kts) à la racine ou un niveau sous elle (projet KMP dans `kmp/`), et
#     **aucun build Gradle à la racine du worktree**. Le LSP Kotlin essaie ses importeurs dans l'ordre JSON
#     (workspace.json), Gradle, JPS, puis « léger » (l'arbre des sources) ; seul le léger rend des
#     références justes sur un projet KMP : l'import Gradle, quand il réussit, rend 0 référence (essai du
#     2026-12-03). Servir la racine du worktree, sans build Gradle, garantit l'import léger. Sans
#     bibliothèques résolues, get_diagnostics_for_file est faux pour Kotlin et find_implementations n'y
#     existe pas : la consigne (pipeline/serena.md) le dit, les hooks ne changent pas.
#
# Deux modes. Lecture (défaut) : six outils, read_only, pour les agents qui explorent et relisent.
# Écriture (`--ecriture`) : les mêmes plus replace_symbol_body, insert_after_symbol, insert_before_symbol,
# read_only: false, pour l'implementer, ses deux moitiés et le cleaner. Jamais safe_delete_symbol ni
# rename_symbol. Serena lit sa config au démarrage : un serveur lancé dans un mode ne change pas de mode
# quand un autre réécrit project.yml ensuite. Les hooks restent la barrière (zone de Edit).
#
#   serena.sh prepare [--ecriture] <worktree>   prépare le worktree et retient que c'est lui que Serena doit servir.
#                                  Sort toujours en 0 ; la dernière ligne de stdout donne l'état :
#                                  `serena: ok <worktree> [dart=<version>] [kotlin] mode=<mode>`, `serena: absent <raison>`,
#                                  `serena: échec <raison>`. Lancé par /feature, /fix et /reviewPR.
#   serena.sh serve [--ecriture] [<worktree>]   le serveur MCP des sous-agents (mcpServers de leur frontmatter) : retrouve
#                                  le worktree (`which`), le prépare, puis lance Serena. Sans worktree ou
#                                  sans Serena : message sur stderr et sortie 0, l'agent travaille sans.
#   serena.sh which <dossier>      le worktree que `serve` servirait depuis ce dossier (le cwd du serveur) :
#                                  $SERENA_PROJECT, sinon la racine git du dossier si elle est sur une branche
#                                  feature/* ou fix/*, sinon le dernier `prepare` du même repo. Lu aussi par
#                                  les hooks *-restrict-writes.sh, qui refusent Serena quand ce n'est pas le
#                                  worktree de l'agent.
#
# Ce que prepare tient, à chaque appel (Serena lit sa config au démarrage, un agent ne doit pas la changer) :
#   - une home Serena à part par mode ($SERENA_PIPELINE_HOME, défaut ~/.claude-local/serena, et
#     <home>-ecriture), jamais ~/.serena :
#     serena_config.yml réécrit (interface `tools`, pas de tableau de bord, outils en liste fermée,
#     projets « trusted » : le project.yml ci-dessous n'est appliqué qu'à un projet trusted) ;
#   - le SDK Dart de fvm (.fvmrc) servi à Serena par un lien sous
#     <home>/language_servers/static/DartLanguageServer/dart-sdk-<version>/dart-sdk : Serena n'a pas
#     d'option de chemin, et sans ce lien il télécharge un autre SDK, sans vérification ;
#   - <worktree>/.serena/project.yml réécrit (langages, version du SDK Dart, interface `tools`, read_only,
#     liste fermée, pas d'activation_command) et project.local.yml vidé : ils l'emportent sur la ligne de
#     commande (piège 2 de la note d'essai) ;
#   - `.serena/` dans .git/info/exclude.
# Absent (pipeline sans Serena, comme graphify) : SERENA_PIPELINE_OFF=1 (banc de rejeu, mesure sans Serena),
# Serena non installé, ni Dart ni Kotlin prêts (la ligne donne la raison de chacun).
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHOME="${SERENA_PIPELINE_HOME:-$HOME/.claude-local/serena}"   # home du mode lecture, et les pointeurs
READ_TOOLS="find_symbol, get_symbols_overview, find_referencing_symbols, find_implementations, find_declaration, get_diagnostics_for_file"
WRITE_TOOLS="replace_symbol_body, insert_after_symbol, insert_before_symbol"
# set_mode lecture|ecriture — contexte, home Serena, liste fermée et read_only du mode
set_mode() {
  MODE="$1"
  case "$MODE" in
    lecture)  CONTEXT="$here/../serena/contexts/pipeline-lecture.yml"; MHOME="$SHOME"
              FIXED_TOOLS="[$READ_TOOLS]"; READ_ONLY=true ;;
    ecriture) CONTEXT="$here/../serena/contexts/pipeline-ecriture.yml"; MHOME="$SHOME-ecriture"
              FIXED_TOOLS="[$READ_TOOLS, $WRITE_TOOLS]"; READ_ONLY=false ;;
  esac
}
set_mode lecture

serena_bin() { command -v serena 2>/dev/null || { [ -x "$HOME/.local/bin/serena" ] && echo "$HOME/.local/bin/serena"; }; }

# repo_key <dossier> — identifiant du repo (dossier .git commun, partagé par ses worktrees)
repo_key() {
  local c; c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  printf '%s' "$(cd "$c" && pwd -P)" | shasum | cut -c1-16
}

which_wt() {
  local d="${1:-$PWD}" top br k p
  if [ -n "${SERENA_PROJECT:-}" ] && [ -d "$SERENA_PROJECT" ]; then (cd "$SERENA_PROJECT" && pwd -P); return 0; fi
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || return 1
  top="$(cd "$top" && pwd -P)"
  br="$(git -C "$top" branch --show-current 2>/dev/null)"
  case "$br" in feature/*|fix/*) printf '%s\n' "$top"; return 0 ;; esac
  k="$(repo_key "$top")" || return 1
  p="$(cat "$SHOME/pointers/$k" 2>/dev/null)"
  [ -n "$p" ] && [ -d "$p" ] && { printf '%s\n' "$p"; return 0; }
  return 1
}

# app_root <worktree> — le dossier de l'app (où vit .fvmrc) : la racine, app_dir de la config, sinon le
# premier .fvmrc à deux niveaux
app_root() {
  local w="$1" d cfgf
  [ -f "$w/.fvmrc" ] && { printf '%s' "$w"; return 0; }
  for cfgf in "$w/.claude/pipeline/feature_pipeline.md" "$w/.claude/rules/feature_pipeline.md"; do   # nouvel emplacement, puis l'ancien
    d="$(awk '/^```ini/{f=1;next} /^```/{f=0} f' "$cfgf" 2>/dev/null | grep -E '^[[:space:]]*app_dir[[:space:]]*=' \
      | head -1 | sed 's/^[^=]*=[[:space:]]*//; s/[[:space:]]*$//')"
    [ -n "$d" ] && [ -f "$w/$d/.fvmrc" ] && { printf '%s' "$w/${d%/}"; return 0; }
  done
  d="$(find "$w" -maxdepth 3 -name .fvmrc -not -path '*/.dart_tool/*' -not -path '*/build/*' 2>/dev/null | head -1)"
  [ -n "$d" ] && { printf '%s' "$(dirname "$d")"; return 0; }
  return 1
}

# atomic <fichier> — écrit stdin dans le fichier par renommage (deux serveurs peuvent démarrer ensemble)
atomic() { local t; t="$(mktemp "$1.XXXXXX")" && cat > "$t" && mv -f "$t" "$1"; }

write_home_config() {
  local tpl
  mkdir -p "$SHOME/pointers" "$MHOME" || return 1
  tpl="${SERENA_CONFIG_TEMPLATE:-}"                     # surcharge : tests du lanceur
  if [ -z "$tpl" ]; then
    tpl="$(dirname "$(dirname "$(readlink -f "$(serena_bin)")")")"
    tpl="$(ls "$tpl"/lib/python3*/site-packages/serena/resources/serena_config.template.yml 2>/dev/null | head -1)"
  fi
  [ -f "$tpl" ] || return 1
  sed -E \
    -e 's/^agent_interface:.*/agent_interface: tools/' \
    -e 's/^gui_log_window:.*/gui_log_window: False/' \
    -e 's/^web_dashboard:.*/web_dashboard: False/' \
    -e 's/^web_dashboard_open_on_launch:.*/web_dashboard_open_on_launch: False/' \
    -e "s/^fixed_tools:.*/fixed_tools: $FIXED_TOOLS/" \
    -e 's/^trusted_project_path_patterns:.*/trusted_project_path_patterns: ["**"]/' \
    "$tpl" | atomic "$MHOME/serena_config.yml"
}

# dart_check <worktree> — imprime « ok <app> » ou « absent <raison> » / « échec <raison> » pour Dart
dart_check() {
  local w="$1" app
  app="$(app_root "$w")" || { echo "absent pas de .fvmrc (projet non Dart, ou SDK non épinglé)"; return; }
  [ -f "$app/pubspec.yaml" ] || { echo "absent pas de pubspec.yaml dans ${app#$w/}"; return; }
  [ -f "$app/.dart_tool/package_config.json" ] \
    || { echo "absent package_config.json absent (flutter pub get pas fait dans ${app#$w/})"; return; }
  echo "ok $app"
}

# kotlin_check <worktree> — « ok » ou « absent <raison> » pour Kotlin (voir l'en-tête : import léger seulement)
kotlin_check() {
  local w="$1" f
  f="$(find "$w" -maxdepth 2 \( -name settings.gradle.kts -o -name settings.gradle \) -not -path '*/build/*' 2>/dev/null | head -1)"
  [ -n "$f" ] || { echo "absent pas de settings.gradle(.kts)"; return; }
  for f in build.gradle.kts build.gradle settings.gradle.kts settings.gradle workspace.json; do
    [ -e "$w/$f" ] && { echo "absent $f à la racine du worktree : le LSP Kotlin y ferait un import Gradle ou JSON, 0 référence sur KMP (ADR 0018)"; return; }
  done
  echo ok
}

# prepare <worktree> — imprime « ok <wt> [dart=<v>] [kotlin] mode=<mode> », « absent <raison> » ou « échec <raison> »
prepare() {
  local w="$1" app flutter sdk dv="" link common k dst kst langs="" lsset="{}" seen=""
  [ -d "$w" ] || { echo "échec worktree introuvable : $w"; return; }
  w="$(cd "$w" && pwd -P)"
  [ -z "${SERENA_PIPELINE_OFF:-}" ] || { echo "absent coupé (SERENA_PIPELINE_OFF)"; return; }   # mesure avant/après
  [ -n "$(serena_bin)" ] || { echo "absent serena non installé"; return; }
  dst="$(dart_check "$w")"; kst="$(kotlin_check "$w")"
  case "$dst" in
    ok*) app="${dst#ok }"
         flutter="$(jq -r '.flutter // .flutterSdkVersion // empty' "$app/.fvmrc" 2>/dev/null)"
         [ -n "$flutter" ] || { echo "échec .fvmrc illisible"; return; }
         sdk="${FVM_CACHE_PATH:-$HOME/fvm}/versions/$flutter/bin/cache/dart-sdk"
         dv="$(cat "$sdk/version" 2>/dev/null)"
         [ -n "$dv" ] || { echo "échec SDK fvm $flutter absent ($sdk ; fvm install $flutter)"; return; }
         langs="dart"; lsset="{dart: {dart_sdk_version: \"$dv\"}}"; seen="dart=$dv" ;;
  esac
  [ "$kst" = ok ] && { langs="${langs:+$langs, }kotlin"; seen="${seen:+$seen }kotlin"; }
  if [ -z "$langs" ]; then
    case "$dst" in échec*) echo "$dst"; return ;; esac
    echo "${dst} ; kotlin : ${kst#absent }"; return
  fi
  write_home_config || { echo "échec config Serena (gabarit introuvable)"; return; }
  if [ -n "$dv" ]; then
    link="$MHOME/language_servers/static/DartLanguageServer/dart-sdk-$dv/dart-sdk"
    if [ ! -e "$link" ] || { [ -L "$link" ] && [ "$(readlink "$link")" != "$sdk" ]; }; then
      mkdir -p "$(dirname "$link")" && ln -sfn "$sdk" "$link" || { echo "échec lien du SDK : $link"; return; }
    fi
  fi
  mkdir -p "$w/.serena" || { echo "échec $w/.serena"; return; }
  atomic "$w/.serena/project.yml" <<EOF || { echo "échec project.yml"; return; }
# Réécrit par ~/.claude/scripts/serena.sh à chaque démarrage (ADR 0018) : ne pas modifier.
project_name: "$(basename "$w")"
language_servers: [$langs]
encoding: "utf-8"
activation_command:
agent_interface: tools
ignore_all_files_in_gitignore: true
ls_specific_settings: $lsset
ls_workspace_folders: ["."]
ls_additional_workspace_folders: []
ignored_paths: []
read_only: $READ_ONLY
excluded_tools: []
included_optional_tools: []
fixed_tools: $FIXED_TOOLS
excluded_apis: []
included_apis: []
default_modes:
added_modes:
initial_prompt: ""
EOF
  printf '# Vidé par ~/.claude/scripts/serena.sh : il l emporterait sur project.yml.\n' | atomic "$w/.serena/project.local.yml"
  common="$(git -C "$w" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  if [ -n "$common" ]; then
    mkdir -p "$common/info"
    grep -qxF '.serena/' "$common/info/exclude" 2>/dev/null || echo '.serena/' >> "$common/info/exclude"
  fi
  k="$(repo_key "$w")" && printf '%s\n' "$w" | atomic "$SHOME/pointers/$k"
  echo "ok $w $seen mode=$MODE"
}

cmd="${1:-}"; shift 2>/dev/null
[ "${1:-}" = --ecriture ] && { set_mode ecriture; shift; }
case "$cmd" in
  prepare)
    [ -n "${1:-}" ] || { echo "usage : serena.sh prepare [--ecriture] <worktree>" >&2; exit 2; }
    echo "serena: $(prepare "$1")"
    exit 0 ;;
  which)
    which_wt "${1:-$PWD}" ;;
  serve)
    w="${1:-}"; [ -n "$w" ] || w="$(which_wt "$PWD")" \
      || { echo "serena: absent pas de worktree feature/fix ni de prepare pour $PWD" >&2; exit 0; }
    st="$(prepare "$w")"
    case "$st" in ok*) ;; *) echo "serena: $st" >&2; exit 0 ;; esac
    w="$(cd "$w" && pwd -P)"
    export SERENA_HOME="$MHOME"
    exec "$(serena_bin)" start-mcp-server --context "$CONTEXT" --agent-interface tools --project "$w" \
      --enable-web-dashboard false --open-web-dashboard false --enable-gui-log-window false ;;
  *) echo "usage : serena.sh prepare [--ecriture] <worktree> | serve [--ecriture] [<worktree>] | which <dossier>" >&2; exit 2 ;;
esac
