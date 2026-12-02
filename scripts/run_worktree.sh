#!/usr/bin/env bash
# run_worktree.sh — le worktree d'un /feature ou d'un /fix (ADR 0023 : un seul worktree par session).
#
#   run_worktree.sh feature|fix <nom> <base> [<cwd>]
#
# Décide, sans question, où tourne le run, dans cet ordre :
#   resume   la branche <kind>/<nom> a déjà un worktree : c'est lui (reprise).
#   adopted  la session est déjà dans un worktree de session (branche claude/*, créée par l'app) : on le
#            garde, sa branche est renommée <kind>/<nom>. Rien de commité ni de modifié → elle repart de
#            <base>. Sinon le travail suit tel quel, et le script le dit.
#   created  sinon (checkout principal, ou worktree d'un autre run / d'une autre branche) :
#            `git worktree add .claude/worktrees/<kind>-<nom> -b <kind>/<nom> <base>` depuis le checkout
#            principal (branche déjà là sans worktree : elle est prise telle quelle).
# Dernière ligne de stdout : `worktree: <resume|adopted|created> <chemin> <enter|here>`.
#   here  la session y est déjà : pas d'EnterWorktree (ni d'ExitWorktree en fin de run).
#   enter EnterWorktree avec ce chemin.
set -euo pipefail
kind="${1:-}"; name="${2:-}"; base="${3:-}"; cwd="${4:-$PWD}"
case "$kind" in feature|fix) ;; *) echo "usage : run_worktree.sh feature|fix <nom> <base> [cwd]" >&2; exit 2 ;; esac
[[ "$name" =~ ^[a-z][a-z0-9_]*$ ]] || { echo "nom invalide : $name" >&2; exit 2; }
[ -n "$base" ] || { echo "base manquante" >&2; exit 2; }

real() { (cd "$1" && pwd -P); }
root="$(git -C "$cwd" rev-parse --show-toplevel)"; root="$(real "$root")"
main="$(git -C "$root" worktree list --porcelain | sed -n '1s/^worktree //p')"; main="$(real "$main")"
branch="$kind/$name"
git -C "$main" rev-parse -q --verify "$base^{commit}" >/dev/null || { echo "base introuvable : $base" >&2; exit 2; }

# Worktree qui porte déjà la branche du run
existing="$(git -C "$main" worktree list --porcelain | awk -v b="branch refs/heads/$branch" '
  /^worktree /{p=substr($0,10)} $0==b{print p; exit}')"
if [ -n "$existing" ]; then
  existing="$(real "$existing")"
  [ "$existing" = "$root" ] && where=here || where=enter
  echo "worktree: resume $existing $where"; exit 0
fi

current="$(git -C "$root" branch --show-current)"
if [ "$root" != "$main" ] && [[ "$current" == claude/* ]]; then
  ahead="$(git -C "$root" rev-list --count "$base..HEAD")"
  dirty="$(git -C "$root" status --porcelain | wc -l | tr -d ' ')"
  if git -C "$root" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
    # La branche existe sans worktree : on la prend ici, si le worktree de session n'a rien à perdre.
    if [ "$ahead" != 0 ] || [ "$dirty" != 0 ]; then
      echo "refusé : $branch existe déjà, et ce worktree ($current) a $ahead commit(s) et $dirty fichier(s) modifié(s)." >&2
      echo "Commite ou abandonne ce travail, ou lance le run depuis le checkout principal." >&2; exit 1
    fi
    git -C "$root" checkout -q "$branch"
    git -C "$root" branch -q -D "$current"
    echo "branche $branch reprise dans ce worktree (l'ancienne $current, vide, est supprimée)"
  else
    git -C "$root" branch -m "$current" "$branch"
    if [ "$ahead" = 0 ] && [ "$dirty" = 0 ]; then
      git -C "$root" reset -q --hard "$base"
      echo "branche $current renommée $branch, repartie de $base"
    else
      echo "branche $current renommée $branch ; elle garde son travail : $ahead commit(s) au-dessus de $base, $dirty fichier(s) non commité(s)"
    fi
  fi
  echo "worktree: adopted $root here"; exit 0
fi

path="$main/.claude/worktrees/$kind-$name"
[ -e "$path" ] && { echo "refusé : $path existe sans porter $branch (git worktree list)" >&2; exit 1; }
if git -C "$main" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
  git -C "$main" worktree add -q "$path" "$branch"
else
  git -C "$main" worktree add -q "$path" -b "$branch" "$base"
fi
[ "$root" != "$main" ] && echo "la session est dans $root (branche $current, pas un worktree de session) : le run part dans son propre worktree"
echo "worktree: created $(real "$path") enter"
