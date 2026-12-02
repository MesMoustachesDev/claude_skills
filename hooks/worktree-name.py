#!/usr/bin/env python3
"""UserPromptSubmit — au premier message d'une session, nomme la branche de son worktree d'après ce message.

L'app crée chaque session dans un worktree `.claude/worktrees/<nom>` sur une branche `claude/<nom>`, souvent un
nom au hasard (`claude/eloquent-dubinsky-2e9526`). Au premier message, la branche prend le sujet :
    « corrige le crash du paywall sur iPad » → claude/corrige-crash-paywall-ipad-2e9526
Seule la branche change (`git branch -m`) : le dossier est le cwd de la session et l'app garde son chemin.

Ne touche à rien si : ce n'est pas le premier message (le transcript a déjà une réponse), la session n'est pas
dans un worktree de session (branche claude/*), la branche a déjà des commits à elle ou un upstream, ou le
message lance /feature, /fix ou /epic (run_worktree.sh renommera la branche feature/<nom> ou fix/<nom>).
Sortie : rien, ou un additionalContext qui donne le nouveau nom à la session.
"""

import json
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

STATE = Path.home() / '.claude' / 'state' / 'worktree-names'
STOP = set('''
le la les l un une des de du d au aux a à et ou en dans sur pour par avec sans ce cet cette ces se sa son ses
mon ma mes ton ta tes notre nos votre vos leur leurs je tu il elle on nous vous ils elles me te lui y qui que
qu quoi est sont fait faire peux peut veux veut faut stp svp merci bonjour salut hello hey ok alors donc mais
pas ne plus tout tous toute toutes trop tres très comme quand ça ca cela ceci the a an of to in on for and or
is are be with this that it can you please i we my our need want let
'''.split())
RUN_COMMANDS = re.compile(r'^\s*/(feature|fix|epic)\b')


def git(cwd: str, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(['git', '-C', cwd, *args], capture_output=True, text=True)


def slug(prompt: str, words: int = 5, limit: int = 40) -> str:
    text = unicodedata.normalize('NFKD', prompt).encode('ascii', 'ignore').decode().lower()
    text = re.sub(r'https?://\S+|`[^`]*`|<[^>]*>', ' ', text)
    kept = [w for w in re.findall(r'[a-z0-9]+', text) if w not in STOP and len(w) > 1][:words]
    out = '-'.join(kept)
    return out[:limit].rstrip('-') if len(out) > limit else out


def answered(transcript: str) -> bool:
    try:
        with open(transcript, encoding='utf-8', errors='ignore') as f:
            return any('"type":"assistant"' in line or '"type": "assistant"' in line for line in f)
    except OSError:
        return False


def main() -> int:
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return 0
    session = re.sub(r'[^A-Za-z0-9_-]', '', str(event.get('session_id') or ''))
    prompt, cwd = str(event.get('prompt') or ''), str(event.get('cwd') or '')
    if not session or not cwd:
        return 0
    marker = STATE / session
    if marker.exists():
        return 0
    STATE.mkdir(parents=True, exist_ok=True)
    marker.write_text('vu\n')  # un seul essai par session, renommée ou non
    if answered(str(event.get('transcript_path') or '')) or RUN_COMMANDS.match(prompt):
        return 0

    top = git(cwd, 'rev-parse', '--show-toplevel').stdout.strip()
    if '/.claude/worktrees/' not in top:
        return 0
    current = git(top, 'branch', '--show-current').stdout.strip()
    if not current.startswith('claude/'):
        return 0
    if git(top, 'rev-parse', '--abbrev-ref', '@{upstream}').returncode == 0:
        return 0
    # Commits à elle : au-dessus de la branche du checkout principal.
    main = git(top, 'worktree', 'list', '--porcelain').stdout.splitlines()
    main_branch = next((l.split('refs/heads/', 1)[1] for l in main if l.startswith('branch refs/heads/')), '')
    if main_branch:
        ahead = git(top, 'rev-list', '--count', f'{main_branch}..HEAD').stdout.strip()
        if ahead not in ('', '0'):
            return 0

    s = slug(prompt)
    if not s:
        return 0
    suffix = re.search(r'-([0-9a-f]{6})$', current)
    new = f"claude/{s}{'-' + suffix.group(1) if suffix else ''}"
    if new == current or git(top, 'rev-parse', '-q', '--verify', f'refs/heads/{new}').returncode == 0:
        return 0
    if git(top, 'branch', '-m', current, new).returncode != 0:
        return 0
    print(json.dumps({'hookSpecificOutput': {
        'hookEventName': 'UserPromptSubmit',
        'additionalContext': f'La branche du worktree de cette session a été renommée : {current} → {new}.'}},
        ensure_ascii=False))
    return 0


if __name__ == '__main__':
    sys.exit(main())
