#!/usr/bin/env bash
# run_worktree.sh (ADR 0023) — un /feature ou un /fix lancé dans un worktree de session le garde.
# Et worktree-name.py : la branche claude/* prend le sujet du premier message.
source "$(dirname "$0")/fixture.sh"
RW="$TESTS_DIR/../../run_worktree.sh"
HOOK="$TESTS_DIR/../../../hooks/worktree-name.py"

M="$TMP_ROOT/main"; mk_repo "$M"; echo a > "$M/a"; printf '.claude/worktrees/\n' > "$M/.gitignore"; commit "$M" init >/dev/null
M="$(cd "$M" && pwd -P)"
last() { tail -1 <<<"$OUT"; }
run() { OUT="$(bash "$RW" "$@" 2>&1)"; RC=$?; }

echo "checkout principal → created"
run fix crash develop "$M"
expect_rc 0 "créé"
expect_out "worktree: created $M/.claude/worktrees/fix-crash enter" "chemin fix-<nom>, EnterWorktree"
OUT="$(git -C "$M" branch --show-current)"; expect_out "develop" "le checkout principal ne change pas de branche"

echo "reprise"
run fix crash develop "$M"
expect_out "worktree: resume $M/.claude/worktrees/fix-crash enter" "depuis le checkout principal : enter"
run fix crash develop "$M/.claude/worktrees/fix-crash"
expect_out "worktree: resume $M/.claude/worktrees/fix-crash here" "depuis le worktree lui-même : here"

echo "worktree de session vide → adopté, reparti de la base"
S="$M/.claude/worktrees/eloquent-x-2e9526"; git -C "$M" worktree add -q "$S" -b claude/eloquent-x-2e9526
echo b > "$M/b"; commit "$M" "base avance" >/dev/null
run feature promo develop "$S"
expect_out "worktree: adopted $S here" "adopté, pas de second worktree"
OUT="$(git -C "$S" branch --show-current)"; expect_out "feature/promo" "branche renommée"
OUT="$(git -C "$S" rev-parse HEAD) $(git -C "$M" rev-parse develop)"
[ "${OUT% *}" = "${OUT#* }" ] && _pass "repartie de la base" || _fail "pas repartie de la base"
OUT="$(git -C "$M" branch --list 'claude/*')"; expect_no_out "eloquent" "l'ancienne branche n'existe plus"

echo "worktree de session avec du travail → adopté, travail gardé"
S2="$M/.claude/worktrees/zen-y-a82b56"; git -C "$M" worktree add -q "$S2" -b claude/zen-y-a82b56
echo c > "$S2/c"
run fix ipad develop "$S2"
expect_out "worktree: adopted $S2 here" "adopté"
expect_out "1 fichier(s) non commité(s)" "le script dit ce qui suit"
[ -f "$S2/c" ] && _pass "le fichier modifié est toujours là" || _fail "travail perdu"

echo "worktree d'un autre run → created"
run fix other develop "$M/.claude/worktrees/fix-crash"
expect_out "worktree: created $M/.claude/worktrees/fix-other enter" "un fix lancé depuis un autre fix a son propre worktree"

echo "hook de nommage"
S3="$M/.claude/worktrees/pensive-z-1b47e0"; git -C "$M" worktree add -q "$S3" -b claude/pensive-z-1b47e0
hook() { OUT="$(jq -n --arg c "$1" --arg p "$2" --arg s "$3" --arg t "${4:-}" '{session_id:$s, cwd:$c, prompt:$p, transcript_path:$t}' \
  | HOME="$TMP_ROOT/home" python3 "$HOOK" 2>&1)"; }
hook "$S3" "Corrige le crash du paywall sur l'iPad, stp" s1
expect_out "claude/corrige-crash-paywall-ipad-1b47e0" "renommée d'après le message, suffixe gardé"
OUT="$(git -C "$S3" branch --show-current)"; expect_out "claude/corrige-crash-paywall-ipad-1b47e0" "branche renommée"
hook "$S3" "autre chose ensuite" s1
expect_no_out "renommée" "second message de la session : rien"
S4="$M/.claude/worktrees/q-c0ffee"; git -C "$M" worktree add -q "$S4" -b claude/q-c0ffee
hook "$S4" "/fix crash_ipad" s2
expect_no_out "renommée" "/fix : laissé à run_worktree.sh"
printf '{"type":"assistant"}\n' > "$TMP_ROOT/t.jsonl"
hook "$S4" "un sujet" s3 "$TMP_ROOT/t.jsonl"
expect_no_out "renommée" "session déjà commencée (avant le hook) : rien"
hook "$M" "un sujet" s4
expect_no_out "renommée" "checkout principal : rien"

finish
