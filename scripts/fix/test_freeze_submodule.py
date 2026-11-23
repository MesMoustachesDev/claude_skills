#!/usr/bin/env python3
"""/fix de bout en bout, test gelé dans un submodule : `fix.py freeze` puis le check freeze_check du gauntlet
passent sans re-gel « hygiene », et `refreeze` garde le gel cohérent.

    python3 scripts/fix/test_freeze_submodule.py

Pattern learn `submodule_pointer_missed_at_freeze` (2 runs) : le gel commitait le test dans le submodule mais pas
le pointeur dans le parent ; freeze_check, qui lit le submodule au gitlink de freeze_sha (sub_rev), voyait le test
comme ajouté depuis le gel. scripts/pipeline/test_commit_submodule.py couvre commit() seul ; ici, la chaîne
complète que joue l'orchestrateur. FIX_SCRIPTS_DIR : jouer le scénario contre une autre copie de scripts/.
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.environ.get("FIX_SCRIPTS_DIR") or os.path.dirname(HERE)
FIX_PY = os.path.join(SCRIPTS, "fix", "fix.py")
GAUNTLET = os.path.join(SCRIPTS, "fix_gauntlet.sh")
NAME = "demo"
TEST = "features/design/test/scaffold_test.dart"


def sh(*args, cwd, env=None, check=True):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True, env=env)
    if check and r.returncode != 0:
        raise AssertionError(f"{' '.join(args)} → {r.returncode}\n{r.stdout}\n{r.stderr}")
    return r


def init_repo(path):
    os.makedirs(path, exist_ok=True)
    for cmd in (("init", "-q", "-b", "main"), ("config", "user.email", "t@example.invalid"),
                ("config", "user.name", "test"), ("config", "protocol.file.allow", "always")):
        sh("git", *cmd, cwd=path)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


class FreezeInSubmodule(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp())  # /var → /private/var sur macOS, comme rev-parse
        self.addCleanup(shutil.rmtree, self.tmp, True)
        src = os.path.join(self.tmp, "design_src")
        init_repo(src)
        write(os.path.join(src, "lib", "scaffold.dart"), "class Scaffold {}\n")
        sh("git", "add", ".", cwd=src)
        sh("git", "commit", "-q", "-m", "init", cwd=src)

        self.root = os.path.join(self.tmp, "app")
        init_repo(self.root)
        write(os.path.join(self.root, "README"), "app\n")
        write(os.path.join(self.root, ".gitignore"), ".claude/fixes/\n")
        sh("git", "add", ".", cwd=self.root)
        sh("git", "commit", "-q", "-m", "init", cwd=self.root)
        sh("git", "-c", "protocol.file.allow=always", "submodule", "add", "-q", src, "features/design", cwd=self.root)
        sh("git", "commit", "-q", "-m", "add submodule", cwd=self.root)
        self.sub = os.path.join(self.root, "features", "design")
        sh("git", "config", "user.email", "t@example.invalid", cwd=self.sub)
        sh("git", "config", "user.name", "test", cwd=self.sub)

        self.env = {**os.environ, "CLAUDE_STACKS_DIR": os.path.join(os.path.dirname(SCRIPTS), "stacks")}
        self.env.pop("FIX_ROOT", None)
        self.fix("init", "single-colour scaffold", "--base-branch", "main")
        # Étape 1 du /fix : Bastien écrit le test rouge dans le submodule, le gate red passe, Thibault valide le plan.
        write(os.path.join(self.root, TEST), "void main() { /* red */ }\n")
        self.fix("hook-verdict", "red", "PASSED", "1", env={**self.env, "PIPELINE_GATE_HOOK": "1"})
        self.fix("gate", "plan", "proposed")

    def fix(self, cmd, *args, env=None, check=True):
        return sh("python3", FIX_PY, cmd, NAME, *args, cwd=self.root, env=env or self.env, check=check)

    def freeze_check(self):
        return sh("bash", GAUNTLET, "freeze_check", NAME, cwd=self.root, env=self.env, check=False)

    def parent_dirty(self):
        out = sh("git", "status", "--porcelain", cwd=self.root).stdout
        return [l for l in out.splitlines() if l.strip()]

    def pinned(self, sha):
        return sh("git", "ls-tree", sha, "features/design", cwd=self.root).stdout.split()[2]

    def freeze_sha(self):
        with open(os.path.join(self.root, ".claude", "fixes", NAME, "fix.json"), encoding="utf-8") as f:
            return json.load(f)["freeze_sha"]

    def test_freeze_then_fix_needs_no_refreeze(self):
        self.fix("freeze", "single-colour scaffold")

        sha = self.freeze_sha()
        self.assertEqual(sha, sh("git", "rev-parse", "HEAD", cwd=self.root).stdout.strip(),
                         "freeze_sha est le commit du parent")
        self.assertEqual(self.pinned(sha), sh("git", "rev-parse", "HEAD", cwd=self.sub).stdout.strip(),
                         "le gel du parent pointe sur le commit du submodule qui porte le test")
        self.assertEqual(self.parent_dirty(), [], "pointeur du submodule laissé non commité dans le parent")

        # Étape 2 : Fanny corrige la source du submodule, sans toucher au test.
        write(os.path.join(self.sub, "lib", "scaffold.dart"), "class Scaffold { final bool safe = true; }\n")
        r = self.freeze_check()
        self.assertEqual(r.returncode, 0, f"freeze_check rouge sans que le test ait bougé :\n{r.stdout}{r.stderr}")

    def test_test_edited_after_freeze_is_caught_then_refrozen(self):
        self.fix("freeze", "single-colour scaffold")
        # Témoin : le check n'est pas aveugle au submodule.
        write(os.path.join(self.root, TEST), "void main() { /* edited */ }\n")
        self.assertNotEqual(self.freeze_check().returncode, 0, "test modifié après le gel non vu par freeze_check")

        self.fix("refreeze", "technique", "test corrigé")
        sha = self.freeze_sha()
        self.assertEqual(self.pinned(sha), sh("git", "rev-parse", "HEAD", cwd=self.sub).stdout.strip())
        self.assertEqual(self.parent_dirty(), [])
        r = self.freeze_check()
        self.assertEqual(r.returncode, 0, f"freeze_check rouge juste après le re-gel :\n{r.stdout}{r.stderr}")


if __name__ == "__main__":
    unittest.main()
