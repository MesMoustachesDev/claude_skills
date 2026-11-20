#!/usr/bin/env python3
"""Gel d'un test qui vit dans un submodule : le commit du repo parent doit porter le nouveau pointeur.

    python3 scripts/pipeline/test_commit_submodule.py

Pattern learn `submodule_pointer_missed_at_freeze` (retro 2026-W47) : `commit()` commitait le test dans
le submodule mais laissait le pointeur non commité dans le parent ; le contrôle de gel, qui compare au
`freeze_sha` du parent, voyait ensuite ce test comme modifié et imposait un re-gel « hygiene ».
"""
import os
import subprocess
import sys
import tempfile
import types
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pipeline  # noqa: E402


def sh(*args, cwd):
    return subprocess.run(args, cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def init_repo(path):
    os.makedirs(path, exist_ok=True)
    sh("git", "init", "-q", "-b", "main", cwd=path)
    sh("git", "config", "user.email", "t@example.invalid", cwd=path)
    sh("git", "config", "user.name", "test", cwd=path)
    sh("git", "config", "protocol.file.allow", "always", cwd=path)


class CommitSubmodule(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp())  # /var → /private/var sur macOS, comme rev-parse
        sub_src = os.path.join(self.tmp, "design_src")
        init_repo(sub_src)
        with open(os.path.join(sub_src, "a.txt"), "w") as f:
            f.write("a\n")
        sh("git", "add", "a.txt", cwd=sub_src)
        sh("git", "commit", "-q", "-m", "init", cwd=sub_src)

        self.root = os.path.join(self.tmp, "app")
        init_repo(self.root)
        with open(os.path.join(self.root, "README"), "w") as f:
            f.write("app\n")
        sh("git", "add", "README", cwd=self.root)
        sh("git", "commit", "-q", "-m", "init", cwd=self.root)
        sh("git", "-c", "protocol.file.allow=always", "submodule", "add", "-q", sub_src, "features/design", cwd=self.root)
        sh("git", "commit", "-q", "-m", "add submodule", cwd=self.root)
        sub = os.path.join(self.root, "features", "design")
        sh("git", "config", "user.email", "t@example.invalid", cwd=sub)
        sh("git", "config", "user.name", "test", cwd=sub)
        self.c = types.SimpleNamespace(root=self.root)

    def test_freeze_commits_submodule_pointer_in_parent(self):
        os.makedirs(os.path.join(self.root, "features", "design", "test"))
        with open(os.path.join(self.root, "features", "design", "test", "x_test.dart"), "w") as f:
            f.write("void main() {}\n")
        with open(os.path.join(self.root, "repro.json"), "w") as f:
            f.write("{}\n")

        sha = pipeline.commit(self.c, ["features/design/test/x_test.dart", "repro.json"], "test: frozen")

        # Le sha rendu est celui du parent, et le parent n'a plus rien de modifié : pointeur compris.
        self.assertEqual(sha, sh("git", "rev-parse", "HEAD", cwd=self.root))
        self.assertEqual(sh("git", "status", "--porcelain", cwd=self.root), "")
        sub_head = sh("git", "rev-parse", "HEAD", cwd=os.path.join(self.root, "features", "design"))
        pinned = sh("git", "ls-tree", sha, "features/design", cwd=self.root).split()[2]
        self.assertEqual(pinned, sub_head)

    def test_submodule_only_still_moves_pointer(self):
        with open(os.path.join(self.root, "features", "design", "a.txt"), "w") as f:
            f.write("b\n")
        before = sh("git", "rev-parse", "HEAD", cwd=self.root)

        sha = pipeline.commit(self.c, ["features/design/a.txt"], "test: refrozen")

        self.assertNotEqual(sha, before)
        self.assertEqual(sh("git", "status", "--porcelain", cwd=self.root), "")


if __name__ == "__main__":
    unittest.main()
