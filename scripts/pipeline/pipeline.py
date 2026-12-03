#!/usr/bin/env python3
"""pipeline.py — état et comptabilité du feature pipeline. Usage : voir ../pipeline.sh.

Tout ce qui est déterministe dans /feature (ordre de reprise, étapes sautées, compteurs de boucles,
commits de contrats et de gel, ce qui attend Thibault) vit ici, pas dans le prompt de l'orchestrateur.
"""
import datetime
import fnmatch
import glob
import json
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import stacklib  # noqa: E402  (scripts/stacklib.py : le langage d'un package et ses valeurs, ADR 0011)
import statefile  # noqa: E402  (scripts/statefile.py : lecture, écriture sous verrou)
from statefile import die, now  # noqa: E402,F401

SCRIPTS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Les steps de ce checkout (~/.claude en usage, le worktree en test).
STEPS_DIR = os.path.normpath(os.path.join(SCRIPTS_DIR, "..", "pipeline", "feature", "steps"))

# Ordre de reprise : (clé d'état, étape, titre, fichier d'étape, agent).
# Une clé « hg.x » est un point d'étape (human_gates.x), les autres sont des stages.
ORDER = [
    ("cadrage", "0b", "Cadrage fonctionnel", "0b_cadrage.md", "Sophie (feature-specifier, mode cadrage), puis toi avec Thibault"),
    # Les scénarios avant les contrats, et les contrats tirés des scénarios (ADR 0015).
    ("spec", "1", "Scénarios, critique, point d'étape « scénarios »", "1_spec.md", "Sophie (feature-specifier) puis Camille (feature-spec-critic)"),
    ("contracts_draft", "1c", "Brouillon de contrats tiré des scénarios", "1c_contracts_draft.md", "Arthur (feature-architect, mode brouillon)"),
    ("dedup", "1d", "Roue réinventée sur le brouillon", "1d_dedup.md", "Denis (feature-dedup)"),
    ("hg.contracts", "1e", "Point d'étape « contrats » : Thibault les écrit", "1e_contracts.md", "Thibault (+ Arthur en mode application)"),
    ("spec_contracts", "1f", "§5 de la spec : les contrats de Thibault", "1f_spec_contracts.md", "Sophie (feature-specifier, mode contrats)"),
    ("contracts", "2", "Complétion du scaffold", "2_scaffold.md", "Arthur (feature-architect, mode complétion)"),
    ("test_plan", "3a", "Liste des tests", "3_tests.md", "Théo-liste (feature-test-planner)"),
    ("test_plan_review", "3a", "Relecture de la liste", "3_tests.md", "Gaëlle (feature-test-reviewer, mode liste)"),
    ("red", "3", "Tests", "3_tests.md", "Théo en deux moitiés parallèles (feature-test-writer-data + feature-test-writer-presentation), puis join"),
    ("hg.tests", "3b", "Revue des tests, point d'étape « tests », gel", "3_tests.md", "Gaëlle (feature-test-reviewer)"),
    ("green", "4", "Implémentation", "4_impl.md", "Ivan en deux moitiés parallèles (feature-implementer-data + feature-implementer-presentation), puis join"),
    ("clean", "5", "Nettoyage", "5_clean.md", "Nina (feature-cleaner)"),
    ("dedup_clean", "5b", "Roue réinventée, second passage", "5_clean.md", "Denis (feature-dedup)"),
    ("review", "6", "Revue", "6_review.md", "Romain (feature-reviewer)"),
    ("hg.suggestions", "6", "Suggestions de revue à trancher", "6_review.md", "toi avec Thibault"),
    ("harden", "7", "Durcissement", "7_harden.md", "Hugo (feature-hardener)"),
    ("qa", "8", "QA", "8_qa.md", "Quentin (feature-qa)"),
    ("hg.tour", "8b", "Point d'étape « visite guidée »", "8b_tour.md", "toi avec Thibault"),
    ("hg.polish", "8c", "Polish visuel (sur demande de Thibault)", "8c_polish.md", "toi avec Thibault, puis Pauline (feature-polisher) s'il dit oui"),
    ("evidence", "9", "Evidence, commits, MR", "9_evidence.md", "toi"),
]
DONE = {"PASSED", "SKIPPED"}
PLAN_KEYS = ("test_plan", "test_plan_review")
LOOP_MAX = {"spec": {"S": 0, "M": 2, "L": 0}, "test_plan": 2, "tests": 2, "review": 2, "dedup_clean": 2, "tour": 2, "polish": 2}
# Verdict archivé dans history/ à chaque boucle (lu par learn.py).
LOOP_VERDICT = {"spec": "spec_review.json", "test_plan": "tests_review.json", "tests": "tests_review.json", "review": "review.json", "dedup_clean": "dedup.json"}
REFREEZE_CAUSES = {"hygiene", "technique", "contrat", "spec", "interne"}


def git(*args, cwd=None, check=True):
    r = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if check and r.returncode != 0:
        die(f"git {' '.join(args)} : {r.stderr.strip()}")
    return r.stdout.strip()


def project_cfg_file(root):
    """La config du projet : .claude/pipeline/feature_pipeline.md, à défaut l'ancien emplacement
    .claude/rules/feature_pipeline.md (projet pas encore migré, ADR 0008)."""
    new = os.path.join(root, ".claude", "pipeline", "feature_pipeline.md")
    old = os.path.join(root, ".claude", "rules", "feature_pipeline.md")
    return new if os.path.isfile(new) or not os.path.isfile(old) else old


# ---------------------------------------------------------------------------
# Contexte
# ---------------------------------------------------------------------------
class Ctx:
    def __init__(self, name, must_exist=True):
        if not re.fullmatch(r"[a-z][a-z0-9_]*", name or ""):
            die(f"nom de feature invalide : {name!r}")
        self.name = name
        self.root = git("rev-parse", "--show-toplevel")
        self.dir = os.path.join(self.root, ".claude", "features", name)
        self.path = os.path.join(self.dir, "pipeline.json")
        self.cfg_file = project_cfg_file(self.root)
        if must_exist and not os.path.isfile(self.path):
            die(f"pipeline.json absent : {self.path} (nouvelle feature : étape 0, puis pipeline.sh init)")
        self.reload()

    def _load(self):
        return statefile.load(self.path)

    def reload(self):
        """Relit pipeline.json : c.p, et la base à laquelle save() compare ce que la commande a changé."""
        self.p = self._load()
        self._base = json.loads(json.dumps(self.p))

    def save(self):
        """Sous verrou (statefile) : seul ce que cette commande a changé est réécrit sur l'état relu ; une clé
        écrite entre-temps par un hook (stages.red_data) ou une autre commande est gardée."""
        self.p = statefile.save_changes(self.path, self._base, self.p)
        self._base = json.loads(json.dumps(self.p))

    def cfg(self, key, default=""):
        try:
            text = open(self.cfg_file, encoding="utf-8").read()
        except OSError:
            return default
        for block in re.findall(r"```ini\n(.*?)```", text, re.S):
            for line in block.splitlines():
                m = re.match(rf"\s*{re.escape(key)}\s*=\s*(.*?)\s*$", line)
                if m and m.group(1):
                    return m.group(1)
        return default

    def cfg_list(self, key):
        return [v.strip() for v in self.cfg(key).split(",") if v.strip()]

    @property
    def writes_extra(self):
        """Zones hors package : config du projet (permanentes) puis pipeline.json → writes_extra (cette feature)."""
        out = []
        for g in self.cfg_list("writes.extra") + list(self.p.get("writes_extra") or []):
            if g not in out:
                out.append(g)
        return out

    @property
    def size(self):
        return self.p.get("size") or "M"

    @property
    def package(self):
        pkg = self.p.get("package") or self.cfg("package_path", "features/{name}").replace("{name}", self.name)
        return pkg.rstrip("/")

    def base(self):
        return self.p.get("base") or self.cfg("base_branch", "develop")

    # Points d'extension : scripts/fix/steps.py → Fix les redéfinit, et fix/fix.py réutilise les commandes d'ici
    # sur fix.json (point 6 du plan de refacto).
    def step_key(self):
        """Clé de l'étape courante (lue par recap)."""
        return next_step(self.p)["key"]

    def gate_cmd(self, profile):
        """La commande qui rejoue un gate, pour les messages."""
        return f"gauntlet.sh {profile} {self.name}"

    def loop_max(self, name):
        mx = LOOP_MAX.get(name, 2)
        return mx.get(self.size, 2) if isinstance(mx, dict) else mx

    def loop_verdict(self, name):
        """Le verdict archivé dans history/ à chaque boucle (lu par learn.py), ou None."""
        return LOOP_VERDICT.get(name)

    def project(self):
        common = git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=self.root)
        name = os.path.basename(os.path.dirname(common.rstrip("/")))
        return re.sub(r"[^A-Za-z0-9_.-]", "-", name) or "projet"


# ---------------------------------------------------------------------------
# État
# ---------------------------------------------------------------------------
def state_of(p, key):
    """Statut d'une clé d'ORDER : PASSED, SKIPPED, RED, FAILED, ou None (pas encore jouée)."""
    if key.startswith("hg."):
        if (p.get("human_gates") or {}).get(key[3:]):
            return "PASSED"
        if key == "hg.polish" and state_of(p, "evidence") == "PASSED":
            return "SKIPPED"   # feature livrée avant l'étape 8c
        return None
    if key == "spec_contracts" and spec_after_contracts(p):
        return "SKIPPED"   # spec validée après les contrats (ordre d'avant l'ADR 0015) : sa §5 est déjà écrite
    st = (p.get("stages") or {}).get(key)
    if not st:
        return None
    status = st.get("status") if isinstance(st, dict) else st
    if key == "contracts":
        # stages.contracts antérieur aux deux points d'étape (scénarios, contrats) = reste du hook d'Arthur en
        # 1c/1e, ou 0c/0e de l'ancien ordre (voir 0. Préconditions).
        gates = p.get("human_gates") or {}
        spec_at = (gates.get("spec") or {}).get("at")
        con_at = (gates.get("contracts") or {}).get("at") or ""
        if not spec_at or (isinstance(st, dict) and (st.get("at") or "") < max(spec_at, con_at)):
            return None
    return status


def spec_after_contracts(p):
    """La spec a été validée après les contrats de Thibault : ordre d'avant l'ADR 0015, §5 écrite avec elle."""
    gates = p.get("human_gates") or {}
    spec_at = (gates.get("spec") or {}).get("at")
    con_at = (gates.get("contracts") or {}).get("at")
    return bool(spec_at and con_at and spec_at > con_at)


def find_pipeline(c, name):
    """(pipeline.json, dossier de la feature) d'une autre feature de ce repo : ici, ou dans un des worktrees."""
    roots = [c.root]
    porcelain = git("worktree", "list", "--porcelain", cwd=c.root, check=False)
    roots += [l[len("worktree "):] for l in porcelain.splitlines() if l.startswith("worktree ")]
    for r in dict.fromkeys(roots):
        d = os.path.join(r, ".claude", "features", name)
        f = os.path.join(d, "pipeline.json")
        if os.path.isfile(f):
            try:
                with open(f, encoding="utf-8") as fh:
                    return json.load(fh), d
            except (OSError, json.JSONDecodeError):
                continue
    return None, None


def split_status(c):
    """État de chaque sous-feature d'une feature découpée (L), lu dans son propre pipeline.json."""
    out = []
    for i, sub in enumerate(c.p.get("split") or []):
        name = sub.get("name", "")
        sp, _ = find_pipeline(c, name)
        if sp is None:
            state = {"started": False, "done": False, "step": None, "title": "pas démarrée", "status": None}
        else:
            n = next_step(sp)
            state = {"started": True, "done": n["key"] == "done", "step": n["step"], "title": n["title"], "status": n["status"]}
        out.append({"index": i + 1, "name": name, "package": sub.get("package"), "size": sub.get("size"),
                    "depends_on": sub.get("depends_on") or [], "key": None,
                    "tracked": sub.get("status"), "ticket": (sub.get("ticket") or {}).get("ref"),
                    "mr": (sub.get("mr") or {}).get("url"), **state})
    return out


def next_step(p):
    if not p:
        return {"key": None, "step": "0", "title": "Préconditions puis cadrage (nouvelle feature)",
                "file": "00_preconditions.md", "agent": "toi", "status": None, "extra_files": ["0b_cadrage.md"]}
    if p.get("size") == "L" and p.get("split"):
        return {"key": "split", "step": "L", "title": "Feature découpée : ne rien lancer", "file": "0b_cadrage.md",
                "agent": "—", "status": "SPLIT"}
    for key, step, title, fname, agent in ORDER:
        status = state_of(p, key)
        if status in DONE:
            continue
        # Une feature dont les tests étaient déjà écrits avant l'étape 3a (2026-11-05) n'a pas de liste :
        # on ne la renvoie pas en arrière.
        if key in PLAN_KEYS and state_of(p, "red") in DONE:
            continue
        return {"key": key, "step": step, "title": title, "file": fname, "agent": agent, "status": status}
    return {"key": "done", "step": "—", "title": "Pipeline terminé", "file": None, "agent": "—", "status": "DONE"}


def inputs(c):
    """Faits à passer aux agents : chemins existants et valeurs de pipeline.json."""
    rel = lambda f: os.path.relpath(os.path.join(c.dir, f), c.root)
    out = {}
    for f in ("cadrage.md", "spec.md", "archi.json", "tests.md", "dedup.md", "review.json", "mutants.md", "qa.md"):
        if os.path.isfile(os.path.join(c.dir, f)):
            out[f] = rel(f)
    con = c.p.get("contracts") or {}
    if con.get("sha"):
        out["contracts.sha"] = con["sha"]
    elif con.get("draft_sha"):
        out["contracts.draft_sha"] = con["draft_sha"]
    if con.get("files"):
        out["contracts.files"] = con["files"]
    screen_rules = os.path.join(c.root, ".claude", "rules", "create_screen_rules.md")
    if os.path.isfile(screen_rules):
        out["create_screen_rules.md"] = os.path.relpath(screen_rules, c.root)
    for k in ("tests_freeze_sha", "graphify_graph", "pass_base"):
        if c.p.get(k):
            out[k] = c.p[k]
    return out


# ---------------------------------------------------------------------------
# Tout ce qu'il faut pour l'étape, en un appel (point 17) : le texte utile du step, le prompt de lancement
# rempli, la commande qui clôt l'étape. Le step reste la référence : le prompt en est la base, que l'étape
# complète dans ses cas particuliers (relance, mode correction, mode ciblé).
# ---------------------------------------------------------------------------
# Sections d'un fichier d'étape (en-têtes « ### <id>. ») à montrer pour une clé ; par défaut, celle de son
# numéro d'étape ; aucune trouvée : le fichier entier.
SECTIONS = {"spec": ["1", "1b"], "spec_contracts": ["1f", "1g"]}
# Étapes dont relève le hook d'un profil, quand son nom ne le dit pas (red_data → red).
PROFILE_KEYS = {"spec_lint": ["spec", "spec_contracts"], "spec_review": ["spec"],
                "tests_review": ["test_plan_review", "hg.tests"], "dedup": ["dedup", "dedup_clean"]}


def section_of(key):
    """(fichier d'étape, sections) d'une clé d'ORDER, ou None."""
    for k, step, _, fname, _ in ORDER:
        if k == key:
            return (fname, tuple(SECTIONS.get(k, [step])))
    return None


def step_shown(keys, n):
    """Au rapport d'un agent, l'étape n a le même texte de step qu'une des étapes keys, celle où il a été lancé :
    ce texte est déjà dans la conversation."""
    cur = section_of(n["key"])
    return cur is not None and cur in {section_of(k) for k in keys}


def profile_keys(profile):
    return PROFILE_KEYS.get(profile) or [k for k, *_ in ORDER if profile == k or profile.startswith(k + "_")]


def step_text(n):
    """Le texte utile de l'étape n (next_step) : ses sections du fichier d'étape, avec ce qui précède le premier
    en-tête ; [(fichier, ids, texte)]."""
    out = []
    for fname in ([n["file"]] if n.get("file") else []) + list(n.get("extra_files") or []):
        path = os.path.join(STEPS_DIR, fname)
        try:
            text = open(path, encoding="utf-8").read()
        except OSError:
            continue
        parts = re.split(r"(?m)^(?=### )", text)
        want = SECTIONS.get(n["key"], [n["step"]]) if not n.get("extra_files") and n["key"] != "split" else []
        ids = lambda s: re.match(r"### ([0-9]+[a-z]?)\.", s)
        kept = [s for s in parts if ids(s) and ids(s).group(1) in want]
        if kept:
            pre = "".join(s for s in parts[:1] if not ids(s))
            out.append((path, [ids(s).group(1) for s in kept], (pre + "".join(kept)).strip()))
        else:
            out.append((path, [], text.strip()))
    return out


def _rel(c, path):
    return os.path.relpath(path, c.root)


def prompt_items(c, names):
    """Lignes « clé : valeur » du prompt de lancement, dans l'ordre demandé ; un fichier absent est omis, sauf
    ceux que l'agent écrit (marqués « à écrire »)."""
    feat = lambda f: os.path.join(c.dir, f)
    con = c.p.get("contracts") or {}
    lines = []
    for name in names:
        if name in ("cadrage.md", "spec.md", "archi.json", "tests.md", "dedup.md", "review.json", "tests_plan.json",
                    "dedup_candidates.json", "tests_review.md", "qa.md"):
            if os.path.isfile(feat(name)):
                lines.append(f"{name} : {_rel(c, feat(name))}")
            elif name == "spec.md":
                lines.append(f"spec.md (à écrire) : {_rel(c, feat(name))}")
        elif name in ("last_red.log", "last_clean.log", "last_maintain.log"):
            f = os.path.join(c.dir, ".gauntlet", name)
            if os.path.isfile(f):
                lines.append(f"{name} : {_rel(c, f)}")
        elif name in ("create_feature_rules.md", "create_screen_rules.md", "pipeline_answers.md", "pr_rules.md"):
            f = os.path.join(c.root, ".claude", "rules", name)
            if os.path.isfile(f):
                lines.append(f"{name} : {_rel(c, f)}")
        elif name == "create_feature_templates.md":   # hors de rules/ (ADR 0008, 2026-12-03)
            f = os.path.join(c.root, ".claude", "pipeline", name)
            if os.path.isfile(f):
                lines.append(f"{name} : {_rel(c, f)}")
        elif name == "feature_pipeline.md":
            lines.append(f"feature_pipeline.md : {_rel(c, c.cfg_file)}")
        elif name == "reviewPR.md":
            lines.append(f"reviewPR.md : {os.path.normpath(os.path.join(SCRIPTS_DIR, '..', 'commands', 'reviewPR.md'))}")
        elif name == "contracts":
            if con.get("sha"):
                lines.append(f"contracts.sha : {con['sha']}")
            if con.get("files"):
                lines.append(f"contracts.files : {', '.join(con['files'])}")
        elif name == "merge_base":
            mb = ""
            for ref in (f"origin/{c.base()}", c.base()):
                mb = git("merge-base", "HEAD", ref, cwd=c.root, check=False)
                if mb:
                    break
            if mb:
                lines.append(f"merge-base avec {c.base()} (le périmètre) : {mb}")
        elif name in ("tests_freeze_sha", "graphify_graph"):
            if c.p.get(name):
                lines.append(f"{name} : {c.p[name]}")
        elif name == "brick":
            if c.cfg("brick"):
                lines.append(f"brick : {c.cfg('brick')}")
        elif name == "cap":
            lines.append("plafond : spec ≤ 15 Ko (gabarit S)" if c.size == "S" else "plafond : spec ≤ 40 Ko")
        else:   # consigne fixe, recopiée telle quelle
            lines.append(name)
    return lines


# Agents lancés à chaque étape : (prénom, subagent_type, entrées et consignes du step, dans son ordre).
ANSWERS = "pipeline_answers.md"
LAUNCH = {
    "spec": [
        ("Sophie", "feature-specifier", ["mode scénarios", "cadrage.md",
         "cadrage validé : périmètre, comportements et séquences figés, ne les rediscute pas", "spec.md", "cap", ANSWERS]),
        ("Camille", "feature-spec-critic", ["mode scénarios", "spec.md", "archi.json", "cadrage.md",
         "create_feature_rules.md", "cap", ANSWERS]),
    ],
    "contracts_draft": [("Arthur", "feature-architect", ["mode brouillon", "cadrage.md", "spec.md", "archi.json",
                         "create_feature_rules.md", "create_feature_templates.md", "brick", "graphify_graph", ANSWERS])],
    "dedup": [("Denis", "feature-dedup", ["dedup_candidates.json", "cadrage.md"])],
    "spec_contracts": [("Sophie", "feature-specifier", ["mode contrats", "spec.md", "cadrage.md", "contracts",
                        "contrats écrits par Thibault : la spec les décrit, elle ne les change pas", "cap", ANSWERS])],
    "contracts": [("Arthur", "feature-architect", ["mode complétion", "spec.md", "contracts",
                   "fichiers de Thibault : n'y ajoute que des imports ou des part", "create_feature_rules.md",
                   "create_feature_templates.md", "create_screen_rules.md", "brick", ANSWERS])],
    "test_plan": [("Théo-liste", "feature-test-planner", ["spec.md", "cadrage.md", "archi.json"])],
    "test_plan_review": [("Gaëlle", "feature-test-reviewer", ["mode liste", "spec.md", "cadrage.md", "archi.json",
                          "tests_plan.json"])],
    "red": [
        ("Théo (data/domain)", "feature-test-writer-data", ["spec.md", "tests_plan.json",
         "tu écris les tests de la liste dont le fichier est dans ta zone, ni plus ni moins",
         "tu écris en parallèle de l'autre moitié ; ton fichier d'agent dit ce que tu lis et où tu écris"]),
        ("Théo (présentation)", "feature-test-writer-presentation", ["spec.md", "tests_plan.json", "cadrage.md", "archi.json",
         "tu écris les tests de la liste dont le fichier est dans ta zone, ni plus ni moins",
         "tu écris en parallèle de l'autre moitié ; ton fichier d'agent dit ce que tu lis et où tu écris"]),
    ],
    "hg.tests": [("Gaëlle", "feature-test-reviewer", ["spec.md", "cadrage.md", "archi.json", "tests.md"])],
    "green": [
        ("Ivan (data/domain)", "feature-implementer-data", ["spec.md", "tests.md", "last_red.log",
         "tu implémentes en parallèle de l'autre moitié ; ton fichier d'agent dit ta zone"]),
        ("Ivan (présentation)", "feature-implementer-presentation", ["spec.md", "tests.md", "last_red.log",
         "create_screen_rules.md", "tu implémentes en parallèle de l'autre moitié ; ton fichier d'agent dit ta zone"]),
    ],
    "clean": [("Nina", "feature-cleaner", ["last_clean.log", "dedup.md"])],
    "dedup_clean": [("Denis", "feature-dedup", ["dedup_candidates.json", "cadrage.md"])],
    "review": [("Romain", "feature-reviewer", ["spec.md", "merge_base", "tests_freeze_sha", "tests.md",
                "last_maintain.log", "dedup.md", "pr_rules.md", "create_feature_rules.md", "create_screen_rules.md",
                "reviewPR.md", "contracts", "archi.json", ANSWERS])],
    "harden": [("Hugo", "feature-hardener", ["review.json"])],
    "qa": [("Quentin", "feature-qa", ["spec.md", "feature_pipeline.md", "create_screen_rules.md"])],
}


# Relecteurs relancés neufs à chaque passe, jamais repris (ADR 0022) : (étape, subagent_type) → la boucle qui
# compte leurs passes après la première. Son verdict (LOOP_VERDICT) est la revue d'avant de la passe suivante.
FRESH_REVIEWERS = {("spec", "feature-spec-critic"): "spec", ("test_plan_review", "feature-test-reviewer"): "test_plan",
                   ("hg.tests", "feature-test-reviewer"): "tests", ("review", "feature-reviewer"): "review"}


def previous_review(c, key, slug):
    """Lignes du prompt d'un relecteur neuf après sa première passe : sa revue d'avant (le verdict tel qu'il est,
    avec les outcome et acceptations notés depuis), et pour Camille le mode ciblé et spec.diff. [] à la première."""
    loop = FRESH_REVIEWERS.get((key, slug))
    if not loop or not (c.p.get("loops") or {}).get(loop):
        return []
    f = os.path.join(c.dir, c.loop_verdict(loop))
    if not os.path.isfile(f):
        return []
    lines = []
    if slug == "feature-spec-critic":
        lines.append("mode ciblé")
        diff = os.path.join(c.dir, "spec.diff")
        if os.path.isfile(diff):
            lines.append(f"spec.diff : {_rel(c, diff)}")
    rest = "relis ce que spec.diff touche" if slug == "feature-spec-critic" else "relis le reste"
    lines.append(f"revue d'avant : {_rel(c, f)} — tu es un agent neuf : vérifie toi-même chaque critique sur "
                 f"l'état d'aujourd'hui, puis {rest} ; lis-la avant d'écrire la tienne, qui la remplace")
    return lines


def launches(c, key):
    """Prompts de lancement remplis de l'étape : [{agent, subagent_type, prompt}]. Chacun commence par la racine
    du worktree (les hooks la lisent)."""
    out = []
    for who, slug, names in LAUNCH.get(key, []):
        head = [f"Racine : {c.root}", f"Tu es {who.split(' (')[0]}. Feature : {c.name} · package : {c.package} · "
                f"mode : {c.p.get('mode') or 'create'} · gabarit : {c.size}"]
        if slug == "feature-architect" and key == "contracts_draft" and c.p.get("mode") == "extend":
            names = names + ["extend : pas de scaffold ; ajoute dans l'existant ; ne renomme rien"]
        lines = head + prompt_items(c, names) + previous_review(c, key, slug)
        out.append({"agent": who, "subagent_type": slug, "prompt": "\n".join(lines)})
    return out


# Étapes que `advance` clôt. Gate « hook:<profil> » : le hook de fin de l'agent écrit stages.<clé> lui-même,
# advance attend son verdict (comme next --after). Sinon : (point d'étape requis, hook de l'agent à attendre,
# profils du gauntlet à jouer), puis pass si tout est vert.
ADVANCE = {
    "cadrage": ("cadrage", None, []),
    "spec": ("spec", None, []),
    "contracts_draft": "hook:contracts",   # puis after-architect
    "dedup": "hook:dedup",
    "spec_contracts": (None, "spec_lint", ["spec_lint"]),
    "contracts": "hook:contracts",
    "test_plan": "hook:test_plan",
    "test_plan_review": (None, "tests_review", ["tests_review_verdict"]),
    "dedup_clean": (None, "dedup", ["dedup_verdict"]),
    "review": (None, "review_report", ["review_verdict"]),
    "clean": "hook:clean",
    "harden": "hook:harden",
    "qa": "hook:qa",
}


def gate_line(c, n):
    """La commande qui clôt l'étape n."""
    key, nm = n["key"], c.name
    if key in (None, "done", "split"):
        return None
    if key in ("red", "green"):
        return (f"au rapport de chaque moitié : pipeline.sh join {nm} {key} --after data|presentation "
                "(attend aussi l'autre moitié, puis joue le gate complet)")
    if key == "spec":
        return (f"au rapport de Sophie : pipeline.sh next {nm} --after spec_lint ; de Camille : pipeline.sh next {nm} "
                f"--after spec_review, puis gauntlet.sh spec_review_verdict {nm} ; scénarios validés : "
                f"pipeline.sh gate {nm} spec, puis pipeline.sh advance {nm} spec")
    if key == "cadrage":
        return f"cadrage validé : pipeline.sh gate {nm} cadrage size=<S|M|L> package=<chemin>, puis pipeline.sh advance {nm} cadrage"
    if key == "dedup":
        return (f"gauntlet.sh dedup_candidates {nm} ; aucun candidat : pipeline.sh pass {nm} dedup ; sinon, au rapport "
                f"de Denis : pipeline.sh advance {nm} dedup")
    if key == "evidence":
        return f"pipeline.sh pass {nm} evidence (fin du pipeline, voir l'étape)"
    if key.startswith("hg."):
        return f"point d'étape : pipeline.sh gate {nm} {key[3:]} à la réponse de Thibault (voir l'étape)"
    gate = ADVANCE.get(key)
    if gate is None:
        return None
    who = LAUNCH.get(key, [("l'agent",)])[0][0]
    if isinstance(gate, str):
        return f"au rapport de {who} : pipeline.sh advance {nm} {key} (attend le verdict de son hook, puis la suite)"
    return f"au rapport de {who} : pipeline.sh advance {nm} {key} (joue {', '.join(gate[2])}, pass si vert, puis la suite)"


AFTER_WAIT = int(os.environ.get("PIPELINE_AFTER_WAIT", "30"))   # secondes laissées au hook de fin d'un agent pour démarrer après son rapport
# Budget d'un appel `--after` : il tient dans un appel Bash (timeout 600 s). Au-delà, exit 4 et l'orchestrateur
# relance la même commande, dans le même tour.
WAIT_MAX = int(os.environ.get("PIPELINE_WAIT_MAX", "540"))
_T0 = None


def remaining():
    return max(5, int(WAIT_MAX - (time_now() - _T0))) if _T0 else WAIT_MAX


def pop_after(args):
    """`--after <profil>` : appel fait au rapport (hand-back) de l'agent de ce gate."""
    global _T0
    if "--after" not in args:
        return args, None
    _T0 = time_now()
    i = args.index("--after")
    return args[:i] + args[i + 2:], args[i + 1]


def wait_hooks(c, after=None):
    """Le rapport d'un agent en arrière-plan arrive avant que son hook de fin ait écrit le gate :
    attend que le hook ait fini (hook_wait.sh), puis relit pipeline.json. Avec `after` (le profil du
    gate de l'agent qui vient de rendre son rapport), attend d'abord que ce hook ait démarré — son
    marqueur hook_<profil>.running — ou qu'il ait déjà écrit stages.<profil> : le rapport peut
    précéder le démarrage du hook de quelques secondes."""
    if not c.p:
        return False
    gdir = os.path.join(c.dir, ".gauntlet")
    seen = False
    if after:
        t0 = time_now()
        marker = os.path.join(gdir, f"hook_{after}.running")
        while True:
            st = (c._load().get("stages") or {}).get(after) or {}
            if os.path.exists(marker) or _parse_at(st.get("at") if isinstance(st, dict) else None) >= t0 - 120:
                seen = True
                break
            if time_now() - t0 > AFTER_WAIT:
                print(f"attention : aucun hook de fin vu pour {after} en {AFTER_WAIT} s — rejoue le gate "
                      f"({c.gate_cmd(after)}) et dis-le", file=sys.stderr)
                break
            subprocess.run(["sleep", "1"])
    w = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hook_wait.sh")
    if subprocess.run(["bash", w, gdir, str(remaining())]).returncode != 0:
        die("un hook de fin d'agent joue encore son gate : relance la même commande, dans ce tour ; "
            "ne relance pas l'agent", code=3 if not after else 4)
    c.reload()
    return seen


def _status(v):
    return v.get("status") if isinstance(v, dict) else v


def wait_agents(c, profiles, missing_too=False):
    """Gate rouge : le hook a renvoyé l'agent au travail, et son prochain arrêt rejouera le gate. On attend ce
    verdict dans le même tour : ni le rapport suivant ni la notification de fin ne relancent un tour à coup
    sûr (cas réel : /fix, gate green de Fanny passé, Victor jamais lancé). `missing_too` : une moitié sans
    verdict est un agent encore à sa première tentative (étapes 3 et 4, moitiés lancées ensemble).
    Exit 4 au bout du budget : l'orchestrateur relance la même commande."""
    gdir = os.path.join(c.dir, ".gauntlet")
    w = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hook_wait.sh")
    said = False
    while True:
        stages = c._load().get("stages") or {}
        busy = [p for p in profiles if _status(stages.get(p)) == "RED" or (missing_too and not stages.get(p))]
        if not busy:
            break
        if not said:
            print(f"agent au travail : {', '.join(busy)} — j'attends son prochain verdict", file=sys.stderr)
            said = True
        if remaining() <= 5:
            att = c._load().get("attempts") or {}
            die("toujours au travail après %d s : %s — relance la même commande, dans ce tour ; ne relance pas "
                "l'agent (sans verdict ni hook : vérifie qu'il a bien été lancé)"
                % (WAIT_MAX, ", ".join(f"{p} ({_status(stages.get(p)) or 'pas de verdict'}, tentative {att.get(p, 0)})" for p in busy)),
                code=4)
        subprocess.run(["sleep", "2"])
    subprocess.run(["bash", w, gdir, str(remaining())])
    c.reload()


def cmd_next(c, args):
    """next <nom> [--json] [--after <profil>] [--full] : l'étape à jouer, le texte utile de son step, les prompts de
    lancement remplis et la commande qui la clôt. Au rapport d'un agent (--after), le texte du step n'est réimprimé
    que si l'étape a changé : il est déjà dans la conversation (--full le force)."""
    args, after = pop_after(args)
    if wait_hooks(c, after):
        wait_agents(c, [after])
    show_next(c, args, after, shown=bool(after and c.p) and step_shown(profile_keys(after), next_step(c.p)))


def show_next(c, args, after=None, shown=False):
    """Imprime l'étape suivante (texte, ou --json). shown : son texte de step est déjà dans la conversation."""
    n = next_step(c.p)
    attempts = (c.p.get("attempts") or {})
    profile = n["key"] if n["key"] and not n["key"].startswith("hg.") else None
    info = {
        "feature": c.name, **n,
        "step_file": os.path.join(STEPS_DIR, n["file"]) if n["file"] else None,
        "size": c.size, "mode": c.p.get("mode"), "package": c.p.get("package"),
        "attempts": attempts.get(profile) if profile else None,
        "loops": c.p.get("loops") or {},
        "inputs": inputs(c) if c.p else {},
        "gate": gate_line(c, n),
        "launch": launches(c, n["key"]) if c.p else [],
    }
    if "--json" in args:
        print(json.dumps(info, ensure_ascii=False, indent=2))
        return
    print(f"étape     : {n['step']} — {n['title']}")
    texts = step_text(n)
    for path, ids, _ in texts:
        where = f"§{', §'.join(ids)}" if ids else "en entier"
        print(f"step      : {path} ({where}, " + ("déjà affiché plus haut ; --full pour le réafficher)" if shown else "ci-dessous)"))
    print(f"agent     : {n['agent']}")
    if c.p:
        print(f"gabarit   : {c.size} · mode : {c.p.get('mode')} · package : {c.p.get('package')}")
    if after:
        st = (c.p.get("stages") or {}).get(after) or {}
        st = st.get("status") if isinstance(st, dict) else st
        if st == "RED":
            print(f"hook      : {after} rouge et aucun hook de fin vu — rejoue le gate (gauntlet.sh {after} {c.name}) "
                  "et dis-le ; ne relance pas l'agent")
        elif st == "FAILED":
            print(f"hook      : {after} FAILED après {attempts.get(after)} tentatives — point imprévu, Thibault décide")
        elif st:
            print(f"hook      : {after} = {st}")
    if n["status"] in ("RED", "FAILED"):
        print(f"état      : {n['status']} ({info['attempts'] or 0} tentatives) — FAILED : point imprévu, Thibault décide ; ne rejoue pas en silence")
    if n["key"] in ("red", "green"):
        for half in ("data", "presentation"):
            st = (c.p.get("stages") or {}).get(f"{n['key']}_{half}")
            st = st.get("status") if isinstance(st, dict) else st
            tries = attempts.get(f"{n['key']}_{half}")
            print(f"moitié    : {n['key']}_{half} = {st or 'pas lancée'}" + (f" ({tries} tentatives)" if tries else "")
                  + (" — ne la relance pas" if st == "PASSED" else ""))
    if n["key"] == "split":
        for s_ in split_status(c):
            state = "terminée" if s_["done"] else (f"étape {s_['step']} — {s_['title']}" if s_["started"] else "pas démarrée")
            deps = f" (après {', '.join(s_['depends_on'])})" if s_["depends_on"] else ""
            epic = " · ".join(x for x in (s_["tracked"], s_["ticket"], s_["mr"]) if x)
            print(f"sous-feature {s_['index']}/{len(c.p['split'])} : {s_['name']}{deps} — {state}" + (f" [{epic}]" if epic else ""))
    if c.p.get("parent"):
        pp, _ = find_pipeline(c, c.p["parent"])
        names = [x.get("name") for x in (pp or {}).get("split") or []]
        pos = f"{names.index(c.name) + 1}/{len(names)}" if c.name in names else "?"
        print(f"parent    : sous-feature {pos} de {c.p['parent']}")
    if n["key"] == "hg.suggestions":
        print("note      : revue verte, il reste à montrer les suggestions et à poser human_gates.suggestions")
    for k, v in info["inputs"].items():
        v = ", ".join(v) if isinstance(v, list) else v
        print(f"entrée    : {k} = {v}")
    if c.p.get("waiting"):
        print(f"attente   : {c.p['waiting']} (depuis {c.p.get('waiting_at')})")
    if info["gate"]:
        print(f"clôture   : {info['gate']}")
    for l_ in info["launch"]:
        print(f"\n--- prompt de {l_['agent']} (subagent_type {l_['subagent_type']}) : la base, que l'étape complète "
              "dans ses cas (relance, mode correction) ---")
        print(l_["prompt"])
    if not shown or "--full" in args:
        for path, ids, text in texts:
            print(f"\n--- {os.path.basename(path)}" + (f" (§{', §'.join(ids)})" if ids else "") + " ---")
            print(text)


def cmd_advance(c, args):
    """advance <nom> <étape> : clôt l'étape au rapport de son agent, puis imprime la suivante comme next.
    Étape jugée par le hook de son agent : attend son verdict (next --after). Étape jugée par un gauntlet ou un point
    d'étape : vérifie le point d'étape, attend le hook de l'agent, joue les profils, et pass si tout est vert. Rouge :
    sortie 1, rien n'est écrit, l'étape dit la boucle."""
    if not args or args[0] not in ADVANCE:
        die(f"usage : advance <nom> <étape> ({', '.join(ADVANCE)}) ; red|green : join ; point d'étape : gate")
    key = args[0]
    keys = [k for k, *_ in ORDER]
    cur = next_step(c.p)["key"]
    if cur in keys and keys.index(key) > keys.index(cur):
        die(f"advance {key} : la feature est à l'étape {cur}, pas encore à {key} — pipeline.sh next {c.name}")
    gate = ADVANCE[key]
    global _T0
    _T0 = time_now()
    if isinstance(gate, str):
        profile = gate.split(":", 1)[1]
        if wait_hooks(c, profile):
            wait_agents(c, [profile])
        if key == "contracts_draft":
            cmd_after_architect(c, [])
            c.reload()
        return show_next(c, [], after=profile, shown=step_shown([key], next_step(c.p)))
    point, hook, profiles = gate
    if point and not (c.p.get("human_gates") or {}).get(point):
        die(f"advance {key} : point d'étape « {point} » pas posé — pipeline.sh gate {c.name} {point} à la réponse de "
            "Thibault, avant advance", code=1)
    if hook:
        if wait_hooks(c, hook):
            wait_agents(c, [hook])
        st = _status((c.p.get("stages") or {}).get(hook))
        if st != "PASSED":
            die(f"advance {key} : le hook de l'agent a laissé {hook} = {st or 'aucun verdict'} — "
                f"{'point imprévu, Thibault décide' if st == 'FAILED' else 'voir l’étape'} ; rien n'est écrit", code=1)
    gauntlet = os.path.join(SCRIPTS_DIR, "gauntlet.sh")
    for profile in profiles:
        r = subprocess.run(["bash", gauntlet, profile, c.name], cwd=c.root, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True)
        if r.returncode != 0:
            print("\n".join(r.stdout.strip().splitlines()[-12:]))
            log = _rel(c, os.path.join(c.dir, ".gauntlet", f"last_{profile}.log"))
            print(f"{profile} rouge — stages.{key} inchangé ; la boucle est dans l'étape (log : {log})")
            sys.exit(1)
        print(f"{profile} vert")
    c.reload()
    c.p.setdefault("stages", {})[key] = {"status": "PASSED", "at": now()}
    c.save()
    print(f"stages.{key} = PASSED\n")
    show_next(c, [], shown=step_shown([key], next_step(c.p)))


def cmd_status(c, args):
    p = c.p
    print(f"Feature {c.name} · gabarit {c.size} ({p.get('size_reason') or '—'}) · mode {p.get('mode')} · package {p.get('package')}")
    issue = p.get("issue")
    if issue:
        print(f"Issue : #{issue.get('iid')} {issue.get('url', '')}")
    print()
    print("| Étape | Clé | Statut | Tentatives | Date |")
    print("|---|---|---|---|---|")
    attempts = p.get("attempts") or {}
    for key, step, title, _, _ in ORDER:
        status = state_of(p, key) or "—"
        if key.startswith("hg."):
            at = ((p.get("human_gates") or {}).get(key[3:]) or {}).get("at", "")
            tries = ""
        else:
            st = (p.get("stages") or {}).get(key) or {}
            at = st.get("at", "") if isinstance(st, dict) else ""
            if isinstance(st, dict) and st.get("status") == "SKIPPED":
                status = f"SKIPPED ({st.get('reason', '')})"
            tries = attempts.get(key, "")
        print(f"| {step} {title} | {key} | {status} | {tries} | {at} |")
    if p.get("split"):
        print("\nDécoupage :")
        for s in p["split"]:
            print(f"- {s.get('name')} ({s.get('package')}, {s.get('size')}) dépend de {s.get('depends_on') or '—'}")
    n = next_step(p)
    print(f"\nProchaine étape : {n['step']} — {n['title']}")


# ---------------------------------------------------------------------------
# Écritures simples
# ---------------------------------------------------------------------------
def cmd_init(c, args):
    if c.p:
        die(f"{c.path} existe déjà : reprise, pas init")
    opts = dict(zip(args[::2], args[1::2]))
    mode = opts.get("--mode", "create")
    if mode not in ("create", "extend"):
        die("--mode create|extend")
    c.p = {
        "feature": c.name, "mode": mode, "package": opts.get("--package") or c.package,
        "branch": f"feature/{c.name}", "base": opts.get("--base") or c.base(),
        "size": None, "size_reason": None, "size_changes": [], "split": [],
        "created": now(), "stages": {}, "human_gates": {}, "attempts": {}, "contracts": {},
        "tests_freeze_sha": None, "refreezes": [], "suggestions": {}, "debt": [], "loops": {}, "accepted": [],
        "issue": None, "graphify_graph": None, "qa_devices": {},
    }
    parent = opts.get("--parent")
    if parent:
        pp, _ = find_pipeline(c, parent)
        names = [x.get("name") for x in (pp or {}).get("split") or []]
        if pp is None:
            die(f"feature parente introuvable : {parent} (aucun pipeline.json dans ce repo ni ses worktrees)")
        if c.name not in names:
            die(f"{c.name} n'est pas dans le découpage de {parent} : {', '.join(names) or 'aucune sous-feature'}")
        c.p["parent"] = parent
        # Une sous-feature part de la branche de l'epic et y revient (MR) quand elle existe : la base du
        # diff est cette branche, pas base_branch (cas réel : refactor_feature partie de develop,
        # MR sur develop, 5 conflits au reciblage). --base explicite vers une autre branche (une
        # dépendance encore en MR, feature/<dep>) reste permis.
        epic = f"feature/{parent}"
        has_epic = any(git("rev-parse", "--verify", "--quiet", ref, cwd=c.root, check=False)
                       for ref in (f"refs/heads/{epic}", f"refs/remotes/origin/{epic}"))
        if has_epic:
            if "--base" not in opts:
                c.p["base"] = epic
            elif opts["--base"] == c.cfg("base_branch", "develop"):
                die(f"sous-feature de {parent} : la branche {epic} existe, la base est {epic}, pas "
                    f"{opts['--base']} (worktree à créer depuis {epic}, MR vers {epic})")
    c.save()
    print(f"pipeline.json créé : {os.path.relpath(c.path, c.root)}")
    print(f"base : {c.p['base']}")
    if parent:
        _, pdir = find_pipeline(c, parent)
        extract = os.path.join(pdir, "split", f"{c.name}.md")
        print(f"sous-feature {names.index(c.name) + 1}/{len(names)} de {parent} · extrait du cadrage : {extract}")


def cmd_size(c, args):
    if len(args) < 2 or args[0] not in ("S", "M", "L"):
        die("usage : size <nom> S|M|L \"<raison>\"")
    new, reason = args[0], args[1]
    old = c.p.get("size")
    if old and old != new:
        c.p.setdefault("size_changes", []).append({"at": now(), "from": old, "to": new, "reason": reason})
    c.p["size"], c.p["size_reason"] = new, reason
    c.save()
    rerun = []
    if old == "S" and new == "M":
        rerun = [k for k, st in (c.p.get("stages") or {}).items() if isinstance(st, dict) and st.get("status") == "SKIPPED"]
    print(f"gabarit : {old or '—'} → {new}" + (f" ; étapes SKIPPED à rejouer avant d'aller plus loin : {', '.join(rerun)}" if rerun else ""))


def cmd_pass(c, args):
    c.p.setdefault("stages", {})[args[0]] = {"status": "PASSED", "at": now()}
    c.save()
    print(f"stages.{args[0]} = PASSED")


def cmd_join(c, args):
    """Étapes 3 et 4 en deux moitiés : une fois les deux gates de couche verts (posés par le hook de chaque
    moitié), le gate complet tranche l'étape — la suite entière, l'analyse de tout le package, tests.md."""
    args, after = pop_after(args)
    if not args or args[0] not in ("red", "green"):
        die("usage : join <nom> red|green [--after <moitié>]")
    profile = args[0]
    halves = [f"{profile}_data", f"{profile}_presentation"]
    wait_hooks(c, after)
    if after:
        wait_agents(c, halves, missing_too=True)
    stages = c.p.get("stages") or {}
    status = lambda v: v.get("status") if isinstance(v, dict) else v
    # SKIPPED : moitié sans rien à faire (extend qui ne touche qu'une couche), posée par `skip` avec sa raison.
    pending = [f"{h} ({status(stages.get(h)) or 'pas lancée'})" for h in halves if status(stages.get(h)) not in DONE]
    if pending:
        die(f"moitié(s) pas encore verte(s) : {', '.join(pending)} — relance-la ; rien n'est joint", code=1)
    gauntlet = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "gauntlet.sh")
    r = subprocess.run(["bash", gauntlet, profile, c.name], cwd=c.root, capture_output=True, text=True)
    c.reload()
    ok = r.returncode == 0
    c.p.setdefault("stages", {})[profile] = {"status": "PASSED" if ok else "RED", "at": now(), "joined": halves}
    c.save()
    print("\n".join(r.stdout.strip().splitlines()[-12:]))
    log = os.path.relpath(os.path.join(c.dir, ".gauntlet", f"last_{profile}.log"), c.root)
    print(f"stages.{profile} = {'PASSED' if ok else 'RED'} (gate complet après {' + '.join(halves)}) — log : {log}")
    sys.exit(0 if ok else 1)


def cmd_skip(c, args):
    if len(args) < 2:
        die("usage : skip <nom> <étape> \"<raison>\"")
    c.p.setdefault("stages", {})[args[0]] = {"status": "SKIPPED", "at": now(), "reason": args[1]}
    c.save()
    print(f"stages.{args[0]} = SKIPPED ({args[1]})")


def parse_kv(items):
    out = {}
    for it in items:
        k, _, v = it.partition("=")
        try:
            out[k] = json.loads(v)
        except json.JSONDecodeError:
            out[k] = v
    return out


def cmd_gate(c, args):
    gate = args[0]
    was_waiting = bool(c.p.get("waiting"))
    c.p.setdefault("human_gates", {})[gate] = {"at": now(), "by": "user", **parse_kv(args[1:])}
    clear_waiting(c.p)   # le point d'étape est tranché : la question n'attend plus
    c.save()
    print(f"human_gates.{gate} posé")
    watchdog_cron_hint(c, was_waiting, False)


def cmd_loop(c, args):
    name = args[0]
    mx = c.loop_max(name)
    loops = c.p.setdefault("loops", {})
    loops[name] = loops.get(name, 0) + 1
    c.save()
    # Le verdict qui déclenche la boucle sera écrasé par la passe suivante : on le garde pour learn.py.
    verdict = c.loop_verdict(name)
    if verdict and os.path.isfile(os.path.join(c.dir, verdict)):
        hist = os.path.join(c.dir, "history")
        os.makedirs(hist, exist_ok=True)
        stem = verdict.rsplit(".", 1)[0]
        shutil.copyfile(os.path.join(c.dir, verdict), os.path.join(hist, f"{stem}_{loops[name]}.json"))
    if loops[name] > mx:
        print(f"loops.{name} = {loops[name]} > {mx} : plafond dépassé, plus de relance — montre les bloquants à Thibault, il tranche")
        sys.exit(3)
    print(f"loops.{name} = {loops[name]}/{mx}")


def cmd_debt(c, args):
    if len(args) < 3:
        die("usage : debt <nom> <source> <fichier> \"<problème>\" [--line N]")
    entry = {"source": args[0], "file": args[1], "issue": args[2]}
    if "--line" in args:
        entry["line"] = int(args[args.index("--line") + 1])
    debt = c.p.setdefault("debt", [])
    if entry not in debt:
        debt.append(entry)
    c.save()
    print(f"dette ajoutée ({len(debt)} au total)")


def cmd_accept(c, args):
    if len(args) < 2:
        die("usage : accept <nom> <étape> \"<raison>\"")
    c.p.setdefault("accepted", []).append({"stage": args[0], "at": now(), "reason": args[1]})
    c.save()
    print(f"acceptation tracée ({args[0]})")


def tests_added_paths(c, paths):
    """hardening.tests_added : chemins relatifs au package (`test/…`) pour le package de la feature, depuis la
    racine (`<pkg>/test/…`) pour un package de writes_extra — format que lit test_freeze_check. Un chemin depuis la
    racine dans le package est ramené au package ; tout autre chemin est refusé (die), rien n'est écrit."""
    if not isinstance(paths, list) or not all(isinstance(p, str) for p in paths):
        die(f"hardening.tests_added : liste de chemins attendue, reçu {json.dumps(paths, ensure_ascii=False)}")
    extras = extra_packages(c)
    out = []
    for raw in paths:
        p = raw.strip()
        if os.path.isabs(p):
            p = os.path.relpath(os.path.realpath(p), os.path.realpath(c.root))
        p = os.path.normpath(p) if p else p
        tds = test_dirs(c, c.package)
        if any(p.startswith(f"{c.package}/{td}/") for td in tds):
            p = p[len(c.package) + 1:]
        if not (any(p.startswith(td + "/") for td in tds)
                or any(p.startswith(f"{x}/{td}/") for x in extras for td in test_dirs(c, x))):
            td = tds[0] if tds else "test"
            die(f"hardening.tests_added : {raw!r} n'est pas un test du package. Attendu : {td}/… (relatif à "
                f"{c.package}), {c.package}/{td}/… (ramené au package)"
                + (f", ou <package de writes_extra>/{td}/… ({', '.join(extras)})" if extras else ""))
        if p not in out:
            out.append(p)
    return out


def cmd_set(c, args):
    key, raw = args[0], args[1]
    if key == "recap" or key.startswith("recap."):
        die("recap s'écrit par pipeline.sh recap <nom> <fichier.json> (validé), jamais par set")
    try:
        val = json.loads(raw)
    except json.JSONDecodeError:
        val = raw
    if key == "hardening.tests_added":
        val = tests_added_paths(c, val)
    elif key == "hardening" and isinstance(val, dict) and "tests_added" in val:
        val["tests_added"] = tests_added_paths(c, val["tests_added"])
    node = c.p
    parts = key.split(".")
    for part in parts[:-1]:
        node = node.setdefault(part, {})
    node[parts[-1]] = val
    c.save()
    print(f"{key} écrit")


# ---------------------------------------------------------------------------
# Écritures typées (ADR 0003 : le modèle traduit, le script décide). Chaque valeur est décodée strictement et
# refusée hors schéma, état intact. `set` (en ligne de commande) ne garde qu'une liste fermée de clés rares.
# ---------------------------------------------------------------------------
def _need(args, n, usage):
    if len(args) < n:
        die(f"usage : {usage}")


def _json_arg(raw, what):
    try:
        return json.loads(raw)
    except json.JSONDecodeError as e:
        die(f"{what} : JSON illisible ({e.msg})")


def _one_line(v, what, most=300):
    if not isinstance(v, str) or not v.strip():
        die(f"{what} : vide")
    v = v.strip()
    if "\n" in v or "\r" in v or len(v) > most:
        die(f"{what} : une ligne, {most} caractères au plus")
    return v


def _options(args, allowed):
    """(positionnels, {option: valeur}) ; une option `--x` hors `allowed` est refusée."""
    pos, opts, i = [], {}, 0
    while i < len(args):
        a = args[i]
        if a.startswith("--"):
            if a[2:] not in allowed:
                die(f"option inconnue : {a} (permises : {', '.join('--' + x for x in allowed)})")
            if i + 1 >= len(args):
                die(f"{a} : valeur manquante")
            opts[a[2:]] = args[i + 1]
            i += 2
        else:
            pos.append(a)
            i += 1
    return pos, opts


ISSUE_STATUSES = ("none", "to_create", "existing", "created")
ISSUE_FIELDS = ("status", "backend", "id", "ref", "url", "title")


def issue_ref(v, what):
    """La référence stockée de pipeline/tracker.md, validée ; `v` est déjà décodé."""
    if not isinstance(v, dict):
        die(f"{what} : un objet est attendu ({{{', '.join(ISSUE_FIELDS)}}}, pipeline/tracker.md)")
    extra = [k for k in v if k not in ISSUE_FIELDS]
    if extra:
        die(f"{what} : champ inconnu : {', '.join(extra)} (permis : {', '.join(ISSUE_FIELDS)})")
    if v.get("status") not in ISSUE_STATUSES:
        die(f"{what} : status ∈ {' | '.join(ISSUE_STATUSES)}")
    if v.get("backend") not in (None, "gitlab", "notion"):
        die(f"{what} : backend ∈ gitlab | notion")
    for k in ("ref", "url", "title"):
        if v.get(k) is not None and not isinstance(v[k], str):
            die(f"{what} : {k} est une chaîne")
    if v.get("id") is not None and (isinstance(v["id"], bool) or not isinstance(v["id"], (str, int))):
        die(f"{what} : id est une chaîne ou un nombre")
    if v["status"] in ("existing", "created") and not (v.get("ref") or "").strip():
        die(f"{what} : un ticket {v['status']} a sa ref (celle qu'on écrit dans une MR)")
    return v


def cmd_issue(c, args):
    _need(args, 1, "issue <nom> '<référence stockée JSON>'")
    c.p["issue"] = issue_ref(_json_arg(args[0], "issue"), "issue")
    c.save()
    print(f"issue écrit ({c.p['issue']['status']})")


SPLIT_STATUSES = ("prévu", "en cours", "MR ouverte", "mergé", "abandonné")
SPLIT_FIELDS = {"name": None, "package": None, "mode": ("create", "extend"), "size": ("S", "M", "L"),
                "depends_on": None, "deliverable": None, "tool": ("feature", "fix")}
SPLIT_USAGE = ("split <nom> add '<json>' | status <n|sous> <statut> [--session <id>] [--branch <b>] [--mr <url>] "
               "[--reason \"…\"] | ticket <n|sous> '<json>' | depends <n|sous> '<json>'")


def _split_index(split, ref):
    names = [s.get("name") for s in split]
    if ref.isdigit():
        if 1 <= int(ref) <= len(split):
            return int(ref) - 1
        die(f"split : pas d'entrée n°{ref} ({len(split)} au découpage : {', '.join(names)})")
    if ref in names:
        return names.index(ref)
    die(f"split : pas de sous-feature {ref!r} (découpage : {', '.join(names) or 'vide'})")


def _split_cycle(deps):
    """Un cycle de `deps` ({nom: [dépendances]}) sous forme « a → b → a », ou None."""
    state = {}

    def visit(n, path):
        if state.get(n) == 1:
            return " → ".join(path[path.index(n):] + [n])
        if state.get(n) == 2:
            return None
        state[n] = 1
        for d in deps.get(n, []):
            found = visit(d, path + [n])
            if found:
                return found
        state[n] = 2
        return None

    for n in deps:
        found = visit(n, [])
        if found:
            return found
    return None


def _split_deps(v, split, me, what):
    names = [s.get("name") for s in split]
    if not isinstance(v, list) or not all(isinstance(d, str) for d in v):
        die(f"{what} : depends_on est une liste de noms")
    if me in v:
        die(f"{what} : {me} ne peut pas dépendre d'elle-même")
    unknown = [d for d in v if d not in names]
    if unknown:
        die(f"{what} : dépendance inconnue : {', '.join(unknown)} (découpage : {', '.join(names) or 'vide'} ; "
            "ajoute d'abord celles dont elle dépend)")
    return list(dict.fromkeys(v))


def cmd_split(c, args):
    """Le découpage d'une feature en L (epic), entrée par entrée : jamais réécrit en entier."""
    _need(args, 2, SPLIT_USAGE)
    op, rest = args[0], args[1:]
    split = list(c.p.get("split") or [])
    if op == "add":
        e = _json_arg(rest[0], "split add")
        if not isinstance(e, dict):
            die("split add : un objet est attendu")
        missing = [k for k in SPLIT_FIELDS if k not in e]
        extra = [k for k in e if k not in SPLIT_FIELDS]
        if missing or extra:
            die(f"split add : champ manquant : {', '.join(missing) or '-'} ; champ inconnu : {', '.join(extra) or '-'} "
                f"(attendus : {', '.join(SPLIT_FIELDS)})")
        for k, allowed in SPLIT_FIELDS.items():
            if allowed and e[k] not in allowed:
                die(f"split add : {k} ∈ {' | '.join(allowed)}")
            if not allowed and k != "depends_on":
                e[k] = _one_line(e[k], f"split add : {k}")
        if not re.fullmatch(r"[a-z][a-z0-9_]*", e["name"]):
            die(f"split add : nom invalide {e['name']!r} (minuscules, chiffres, _)")
        if any(s.get("name") == e["name"] for s in split):
            die(f"split add : {e['name']} est déjà au découpage")
        e["depends_on"] = _split_deps(e["depends_on"], split, e["name"], "split add")
        split.append({**{k: e[k] for k in SPLIT_FIELDS}, "status": "prévu", "session": None, "ticket": None,
                      "branch": None, "mr": None})
        msg = f"split : {e['name']} ajoutée (n°{len(split)}, prévu)"
    elif op == "status":
        pos, o = _options(rest, ("session", "branch", "mr", "reason"))
        _need(pos, 2, SPLIT_USAGE)
        i, st = _split_index(split, pos[0]), pos[1]
        if st not in SPLIT_STATUSES:
            die(f"split status : statut ∈ {' | '.join(SPLIT_STATUSES)}")
        if st == "abandonné" and not o.get("reason", "").strip():
            die("split status abandonné : --reason \"<raison>\" obligatoire")
        if "session" in o and not re.fullmatch(r"local_[A-Za-z0-9_-]+", o["session"]):
            die(f"split status : --session = l'id local_… de la session lancée, reçu {o['session']!r}")
        if "branch" in o and not re.fullmatch(r"[^\s~^:?*\[\\]+", o["branch"]):
            die(f"split status : --branch = un nom de branche git, reçu {o['branch']!r}")
        if "mr" in o and not re.fullmatch(r"https?://\S+", o["mr"]):
            die(f"split status : --mr = l'URL de la MR (http…), reçu {o['mr']!r}")
        sub = dict(split[i], status=st)
        if "session" in o:
            sub["session"] = o["session"]
        if "branch" in o:
            sub["branch"] = o["branch"]
        if "mr" in o:
            sub["mr"] = {"url": o["mr"]}
        if "reason" in o:
            sub["reason"] = _one_line(o["reason"], "split status : --reason")
        split[i] = sub
        msg = f"split : {sub.get('name')} → {st}"
    elif op == "ticket":
        _need(rest, 2, SPLIT_USAGE)
        i = _split_index(split, rest[0])
        name = split[i].get("name")
        split[i] = dict(split[i], ticket=issue_ref(_json_arg(rest[1], f"split ticket {name}"), f"split ticket {name}"))
        msg = f"split : ticket de {name} écrit"
    elif op == "depends":
        _need(rest, 2, SPLIT_USAGE)
        i = _split_index(split, rest[0])
        name = split[i].get("name")
        deps = _split_deps(_json_arg(rest[1], f"split depends {name}"), split, name, f"split depends {name}")
        graph = {s.get("name"): list(s.get("depends_on") or []) for s in split}
        graph[name] = deps
        cycle = _split_cycle(graph)
        if cycle:
            die(f"split depends {name} : cycle {cycle}")
        split[i] = dict(split[i], depends_on=deps)
        msg = f"split : {name} dépend de {', '.join(deps) or 'rien'}"
    else:
        die(f"usage : {SPLIT_USAGE}")
    c.p["split"] = split
    c.save()
    print(msg)


SUGGESTION_DECISIONS = ("applied", "skipped", "debt")


def cmd_suggestion(c, args):
    _need(args, 2, "suggestion <nom> <id> applied|skipped|debt [\"<nuance du dev>\"]")
    sid, dec = args[0], args[1]
    if not re.fullmatch(r"[A-Za-z0-9_-]+", sid):
        die(f"suggestion : identifiant invalide {sid!r} (celui de review.json → suggestions, ex. S1)")
    if dec not in SUGGESTION_DECISIONS:
        die(f"suggestion {sid} : décision ∈ {' | '.join(SUGGESTION_DECISIONS)}")
    v = {"decision": dec}
    if len(args) > 2 and args[2].strip():
        v["note"] = _one_line(args[2], f"suggestion {sid} : note")
    c.p.setdefault("suggestions", {})[sid] = v
    c.save()
    print(f"suggestions.{sid} = {dec}")


SUSPECT_BY = {"data": "Ivan (data)", "presentation": "Ivan (présentation)", "ivan": "Ivan", "hugo": "Hugo"}


def cmd_suspect(c, args):
    usage = "suspect <nom> <fichier> <ligne> \"<pourquoi>\" --by data|presentation|ivan|hugo"
    pos, o = _options(args, ("by",))
    _need(pos, 3, usage)
    if o.get("by") not in SUSPECT_BY:
        die(f"suspect : --by ∈ {' | '.join(SUSPECT_BY)} (qui l'a signalé)")
    if not pos[1].isdigit():
        die(f"suspect : la ligne est un nombre, reçu {pos[1]!r}")
    entry = {"file": _one_line(pos[0], "suspect : fichier"), "line": int(pos[1]),
             "why": _one_line(pos[2], "suspect : pourquoi"), "by": SUSPECT_BY[o["by"]]}
    tests = c.p.setdefault("suspect_tests", [])
    if entry not in tests:
        tests.append(entry)
    c.save()
    print(f"test suspect noté ({len(tests)} au total)")


OUTCOME_REPORTS = ("review", "tests_review")
OUTCOME_VERDICTS = ("proved", "dismissed")


def cmd_outcome(c, args):
    """Ce qu'un « à vérifier » (to_verify, ADR 0002) est devenu, noté sur son entrée du rapport."""
    _need(args, 4, "outcome <nom> review|tests_review <id> proved|dismissed \"<note>\"")
    rep, vid, verdict = args[0], args[1], args[2]
    if rep not in OUTCOME_REPORTS:
        die(f"outcome : {rep} n'a pas de to_verify ; rapport ∈ {' | '.join(OUTCOME_REPORTS)}")
    if verdict not in OUTCOME_VERDICTS:
        die(f"outcome : verdict ∈ {' | '.join(OUTCOME_VERDICTS)}")
    note = _one_line(args[3], "outcome : note (la preuve en une ligne)")
    path = os.path.join(c.dir, f"{rep}.json")
    if not os.path.isfile(path):
        die(f"outcome : {rep}.json absent")

    def mark(state):
        entries = [e for e in (state.get("to_verify") or []) if isinstance(e, dict)]
        hit = [e for e in entries if e.get("id") == vid]
        if not hit:
            die(f"outcome : pas d'entrée {vid} dans {rep}.json → to_verify "
                f"(ids : {', '.join(str(e.get('id')) for e in entries) or 'aucun'})")
        hit[0]["outcome"], hit[0]["note"] = verdict, note
    statefile.update(path, mark)
    print(f"{rep}.json → to_verify {vid} : {verdict}")


# Rapport → liste de ses entrées bloquantes (dedup : seuls duplicate et extend bloquent).
ACCEPT_REPORTS = {"review": "critical", "dedup": "verdicts", "spec_review": "blocking", "tests_review": "blocking"}


def _blocking(rep, e):
    return rep != "dedup" or e.get("verdict") in ("duplicate", "extend")


def cmd_accept_entry(c, args):
    """Thibault accepte une entrée bloquante d'un rapport d'agent : `accepted` et `accepted_reason` sur l'entrée
    (les champs de l'agent, dont `reason` de Denis, restent), tracé dans pipeline.json → accepted pour l'evidence."""
    usage = "accept-entry <nom> review|dedup|spec_review|tests_review <n>|all \"<raison>\""
    _need(args, 3, usage)
    rep, which = args[0], args[1]
    if rep not in ACCEPT_REPORTS:
        die(f"accept-entry : rapport ∈ {' | '.join(ACCEPT_REPORTS)}")
    if which != "all" and not which.isdigit():
        die(f"accept-entry : <n> (numéro de l'entrée dans {ACCEPT_REPORTS[rep]}, à partir de 1) ou all")
    reason = _one_line(args[2], "accept-entry : raison")
    path = os.path.join(c.dir, f"{rep}.json")
    if not os.path.isfile(path):
        die(f"accept-entry : {rep}.json absent")
    key, done = ACCEPT_REPORTS[rep], []

    def mark(state):
        items = state.get(key) or []
        if which == "all":
            idx = [i for i, e in enumerate(items)
                   if isinstance(e, dict) and _blocking(rep, e) and e.get("accepted") is not True]
            if not idx:
                die(f"accept-entry : rien d'ouvert dans {rep}.json → {key}")
        else:
            i = int(which) - 1
            if not 0 <= i < len(items) or not isinstance(items[i], dict):
                die(f"accept-entry : pas d'entrée n°{which} dans {rep}.json → {key} ({len(items)} entrées)")
            if not _blocking(rep, items[i]):
                die(f"accept-entry : l'entrée n°{which} de {rep}.json ne bloque pas ({items[i].get('verdict')})")
            idx = [i]
        for i in idx:
            items[i]["accepted"], items[i]["accepted_reason"] = True, reason
            done.append(i + 1)
    statefile.update(path, mark)
    c.p.setdefault("accepted", []).append({"stage": rep, "entry": which, "at": now(), "reason": reason})
    c.save()
    print(f"{rep}.json → {key} : entrée(s) {', '.join(map(str, done))} acceptée(s) — rejoue le verdict")


def cmd_watchdog_cron(c, args):
    """watchdog-cron <nom> <id> : l'id du CronCreate de session ; `none` : supprimé (CronDelete à une question)."""
    _need(args, 1, "watchdog-cron <nom> <id rendu par CronCreate>|none")
    if not args[0].strip() or re.search(r"\s", args[0]):
        die("watchdog-cron : l'id rendu par CronCreate, sans espace (none : supprimé)")
    c.p["watchdog_cron"] = None if args[0] == "none" else args[0]
    c.save()
    print(f"watchdog_cron = {c.p['watchdog_cron'] or '— (supprimé)'}")


def cmd_pass_base(c, args):
    """Rejeu après amendement : la base de la passe (stub_check et red_check ne jugent que ce qui a changé depuis)."""
    _need(args, 1, "pass-base <nom> <SHA de HEAD>|clear")
    if args[0] == "clear":
        c.p["pass_base"] = None
    else:
        sha = args[0].strip()
        full = git("rev-parse", "--verify", "--quiet", f"{sha}^{{commit}}", cwd=c.root, check=False) \
            if re.fullmatch(r"[0-9a-f]{7,40}", sha) else ""
        if not full:
            die(f"pass-base : {sha!r} n'est pas un commit de ce repo (le SHA de HEAD, ou clear)")
        c.p["pass_base"] = full
    c.save()
    print(f"pass_base = {c.p['pass_base']}")


def _set_package(c, v):
    if not isinstance(v, str) or not v.strip() or re.search(r"\s", v):
        die("set package : un chemin relatif à la racine, sans espace")
    return v.strip().rstrip("/")


def _set_mode(c, v):
    if v not in ("create", "extend"):
        die("set mode : mode ∈ create | extend")
    return v


def _set_graph(c, v):
    if v is not None and (not isinstance(v, str) or not v.strip()):
        die("set graphify_graph : le chemin du graphe (graph= de graphify.sh prepare), ou null")
    return v


def _set_polish(c, v):
    if (not isinstance(v, dict) or set(v) - {"retained", "notes"} or not isinstance(v.get("retained"), list)
            or not all(isinstance(x, str) and re.fullmatch(r"P\d+", x) for x in v["retained"])
            or not isinstance(v.get("notes", ""), str)):
        die("set polish : {\"retained\": [\"P1\", …], \"notes\": \"…\"} et rien d'autre")
    return v


def _set_pending(c, v):
    if not isinstance(v, list) or not all(
            isinstance(w, dict) and not set(w) - {"op", "args", "since", "reason"}
            and isinstance(w.get("op"), str) and w["op"].strip() for w in v):
        die("set pending_writes : [{op, args, since, reason}] (pipeline/tracker.md), op obligatoire")
    return v


def _set_file_reasons(key):
    def check(c, v):
        if not isinstance(v, list) or not all(
                isinstance(e, dict) and set(e) == {"file", "reason"}
                and all(isinstance(e[k], str) and e[k].strip() for k in e) for e in v):
            die(f"set {key} : [{{file, reason}}], les deux non vides")
        return v
    return check


def _set_hardening(c, v):
    if not isinstance(v, dict) or set(v) != {"tests_added"}:
        die("set hardening : {\"tests_added\": [...]} et rien d'autre")
    return v


# Les seules clés que `pipeline.sh set` écrit encore. hardening.tests_added : écrit par le check tests_added du
# gauntlet ; cmd_set le ramène au package.
SET_KEYS = {
    "package": _set_package, "mode": _set_mode, "graphify_graph": _set_graph, "polish": _set_polish,
    "pending_writes": _set_pending, "red_accept_error": _set_file_reasons("red_accept_error"),
    "red_accept_green": _set_file_reasons("red_accept_green"), "hardening.tests_added": lambda c, v: v,
    "hardening": _set_hardening,
}
# Les clés qui ont leur commande : `set` les refuse en la nommant.
SET_REPLACED = {
    "split": "pipeline.sh split <nom> add|status|ticket|depends", "suggestions": "pipeline.sh suggestion",
    "suspect_tests": "pipeline.sh suspect", "issue": "pipeline.sh issue", "watchdog_cron": "pipeline.sh watchdog-cron",
    "pass_base": "pipeline.sh pass-base", "recap": "pipeline.sh recap", "accepted": "pipeline.sh accept-entry",
    "waiting": "pipeline.sh ask", "human_gates": "pipeline.sh gate", "loops": "pipeline.sh loop",
    "debt": "pipeline.sh debt", "size": "pipeline.sh size", "writes_extra": "pipeline.sh extra",
    "qa_devices": "pipeline.sh devices", "qa_app": "pipeline.sh qa-app",
}


def cmd_set_closed(c, args):
    """`pipeline.sh set` : la liste fermée SET_KEYS, valeur en JSON validée. Le reste a sa commande."""
    _need(args, 2, f"set <nom> <clé> <json>  (clés : {', '.join(SET_KEYS)})")
    key = args[0]
    if key not in SET_KEYS:
        root = key.split(".")[0]
        if root in SET_REPLACED:
            die(f"set {key} : refusé, {root} s'écrit par {SET_REPLACED[root]}")
        die(f"set : clé hors liste : {key} (permises : {', '.join(SET_KEYS)} ; le reste a sa commande, "
            "pipeline.sh --help)")
    val = SET_KEYS[key](c, _json_arg(args[1], f"set {key}"))
    cmd_set(c, [key, json.dumps(val, ensure_ascii=False)])


def cmd_extra(c, args):
    """Ouvre des zones d'écriture pour cette feature seulement ; sans argument, liste les zones en vigueur."""
    feat = c.p.setdefault("writes_extra", [])
    for g in args:
        if g not in c.cfg_list("writes.extra") and g not in feat:
            feat.append(g)
    if args:
        c.save()
    for g in c.cfg_list("writes.extra"):
        print(f"{g}  (projet)")
    for g in feat:
        print(f"{g}  (feature)")


def clear_waiting(p):
    p.pop("cockpit", None)   # ancienne clé, avant le retrait du cockpit (2026-11-19)
    p["waiting"] = None
    p["waiting_at"] = None


def cmd_ask(c, args):
    """`ask <nom> "<question>"` : ce qu'on attend de Thibault, posé juste avant la question ("" l'efface ; `gate`
    l'efface aussi). Lu par le watchdog (waiting_thibault) et par les mods pipeline-view et pipeline-band."""
    text = (args[0] if args else "").strip()
    if "\n" in text or len(text) > 200:
        die("ask : une ligne, 200 caractères au plus")
    was_waiting = bool(c.p.get("waiting"))
    clear_waiting(c.p)
    if text:
        c.p["waiting"], c.p["waiting_at"] = text, now()
    c.save()
    print(f"attente : {text}" if text else "attente effacée")
    watchdog_cron_hint(c, was_waiting, bool(text))


WATCHDOG_AGENT = "~/Library/LaunchAgents/com.claude.feature-watchdog.plist"   # watchdog.sh install


def watchdog_cron_hint(c, was_waiting, asked):
    """Pendant une question, le cron de session ne réveille plus la session (ADR 0005, amendement 10) : chaque
    réveil faisait un tour, donc une notification de l'app. `ask` dit de le supprimer, la réponse de le recréer.
    Le rappel pendant l'attente est celui de watchdog.sh (LaunchAgent), un par watchdog.renotify_minutes."""
    is_fix = os.path.basename(c.path) == "fix.json"
    rec = (f"python3 ~/.claude/scripts/fix/fix.py set {c.name} watchdog_cron" if is_fix
           else f"bash ~/.claude/scripts/pipeline.sh watchdog-cron {c.name}")
    cron = c.p.get("watchdog_cron")
    if asked and cron:
        if not os.path.isfile(os.path.expanduser(WATCHDOG_AGENT)):
            print("watchdog  : LaunchAgent absent (watchdog.sh install) : garde le cron, il est le seul rappel ; "
                  "à son réveil, rien d'autre que la commande qu'il donne")
            return
        print(f"watchdog  : CronDelete {cron} avant la fin du tour, puis {rec} none. Pendant l'attente, seul "
              "watchdog.sh (LaunchAgent) rappelle Thibault, au plus une fois par watchdog.renotify_minutes")
    elif was_waiting and not asked and not cron:
        print(f"watchdog  : il a répondu, recrée le cron de session (étape 0, « Watchdog » : CronList d'abord), "
              f"puis {rec} <id>")


# Le résumé « Reprendre le fil » du panneau pipeline-view : une ligne par chaîne, de quoi le lire d'un coup d'œil.
RECAP_LINE = 80
RECAP_LISTS = {"decided": 5, "open": 3, "aside": 3}


def recap_errors(raw):
    """Les écarts du JSON au schéma du résumé, un message par écart, nommant le champ. Vide : il passe."""
    if not isinstance(raw, dict):
        return ["un objet JSON est attendu"]
    errs = [f"champ inconnu : {k}" for k in raw if k != "goal" and k not in RECAP_LISTS]

    def line(field, v):
        if not isinstance(v, str):
            return f"{field} : une chaîne est attendue, reçu {json.dumps(v, ensure_ascii=False)}"
        if not v.strip():
            return f"{field} : chaîne vide"
        if "\n" in v or "\r" in v:
            return f"{field} : une seule ligne"
        if len(v) > RECAP_LINE:
            return f"{field} : {len(v)} caractères, {RECAP_LINE} au plus"
        return None

    if "goal" not in raw:
        errs.append("goal : absent")
    else:
        errs.append(line("goal", raw["goal"]))
    for field, most in RECAP_LISTS.items():
        items = raw.get(field, [])
        if not isinstance(items, list):
            errs.append(f"{field} : une liste est attendue")
            continue
        if len(items) > most:
            errs.append(f"{field} : {len(items)} éléments, {most} au plus")
        errs += [line(f"{field}[{i}]", v) for i, v in enumerate(items)]
    return [e for e in errs if e]


def cmd_recap(c, args):
    """Le résumé « Reprendre le fil », écrit par l'orchestrateur à chaque point d'étape. Texte de modèle : refusé
    hors schéma, pipeline.json intact."""
    if not args:
        die("usage : recap <nom> <fichier.json>  ({goal, decided ≤5, open ≤3, aside ≤3}, 80 caractères par ligne)")
    try:
        with open(args[0], encoding="utf-8") as f:
            raw = json.load(f)
    except OSError as e:
        die(f"recap refusé : {args[0]} illisible ({e.strerror})")
    except json.JSONDecodeError as e:
        die(f"recap refusé : JSON illisible ({e.msg}, ligne {e.lineno})")
    errs = recap_errors(raw)
    if errs:
        die("recap refusé : " + " ; ".join(errs))
    c.p["recap"] = {"goal": raw["goal"], **{k: raw.get(k, []) for k in RECAP_LISTS},
                    "at": now(), "stage": c.step_key()}
    c.save()
    print("recap écrit")


# Surcharge par feature de l'app que joue le gate qa (projet à plusieurs apps : montre et téléphone, app et
# module démo). Champs par plateforme, puis le dossier de flows, commun : le gate lit d'abord ici, sinon la
# config du projet (android.build, android.apk, android.app_id, android.avd, app_dir ; <package>/maestro).
QA_APP_FIELDS = {"android": ("build", "apk", "app_id", "app_dir", "avd")}
QA_APP_PATHS = ("apk", "app_dir", "flows")   # chemins relatifs à la racine du repo


def _qa_app_path(v, what):
    v = v.strip().rstrip("/")
    if not v or v.startswith("/") or ".." in v.split("/") or re.search(r"\s", v):
        die(f"qa-app {what} : un chemin relatif à la racine du repo, sans espace ni « .. » ({v!r})")
    return v


def cmd_qa_app(c, args):
    """Surcharge de l'app jouée par le gate qa, pour cette feature seulement (pipeline.json → qa_app).
    qa-app <nom>                                           affiche la surcharge (et ce que le gate prendra)
    qa-app <nom> android [--build "…"] [--apk …] [--app-id …] [--app-dir …] [--avd …] [--flows …]
    qa-app <nom> clear                                     retire la surcharge"""
    qa = c.p.get("qa_app") or {}
    if not args:
        for pf, fields in QA_APP_FIELDS.items():
            for f in fields:
                key = f"{pf}.{f}" if f != "app_dir" else "app_dir"
                own = (qa.get(pf) or {}).get(f)
                print(f"{pf}.{f} = {own}  (feature)" if own else f"{pf}.{f} = {c.cfg(key) or '—'}  (projet)")
        print(f"flows = {qa['flows']}  (feature)" if qa.get("flows") else
              f"flows = {c.p.get('package') or '<package>'}/maestro  (projet)")
        return
    if args[0] == "clear":
        c.p.pop("qa_app", None)
        c.save()
        print("qa_app retirée : le gate qa reprend la config du projet")
        return
    pf = args[0]
    if pf not in QA_APP_FIELDS:
        die(f"qa-app : plateforme ∈ {' | '.join(QA_APP_FIELDS)}")
    rest = args[1:]
    if not rest or len(rest) % 2:
        die("usage : qa-app <nom> android --build \"<commande>\" --apk <chemin> [--app-id …] [--app-dir …] "
            "[--avd …] [--flows <dossier>]")
    opts = {}
    for k, v in zip(rest[::2], rest[1::2]):
        f = k[2:].replace("-", "_") if k.startswith("--") else ""
        if f not in QA_APP_FIELDS[pf] + ("flows",):
            die(f"qa-app : option inconnue {k} (permises : "
                f"{', '.join('--' + x.replace('_', '-') for x in QA_APP_FIELDS[pf] + ('flows',))})")
        v = _one_line(v, f"qa-app {k}")
        opts[f] = _qa_app_path(v, k) if f in QA_APP_PATHS else v
    if "app_id" in opts and not re.fullmatch(r"[A-Za-z][\w]*(\.[A-Za-z][\w]*)+", opts["app_id"]):
        die(f"qa-app --app-id : un applicationId (com.exemple.app), pas {opts['app_id']!r}")
    new = json.loads(json.dumps(qa))
    flows = opts.pop("flows", None)
    if flows:
        new["flows"] = flows
    new.setdefault(pf, {}).update(opts)
    # Build et APK vont ensemble : construire une app et en installer une autre ne prouve rien.
    own = new.get(pf) or {}
    if bool(own.get("build")) != bool(own.get("apk")):
        die(f"qa-app {pf} : --build et --apk se surchargent ensemble (le build de l'une, l'APK de l'autre : "
            "le gate installerait la mauvaise app)")
    if not own:
        new.pop(pf, None)
    c.p["qa_app"] = new
    c.save()
    print(f"qa_app = {json.dumps(new, ensure_ascii=False)}")
    pkg = c.p.get("package") or ""
    if flows and pkg and not (flows == pkg or flows.startswith(pkg + "/")) \
            and not any(fnmatch.fnmatch(flows + "/x.yaml", g) for g in c.writes_extra):
        print(f"note : {flows}/ est hors du package ({pkg}) : Quentin ne peut y écrire ses flows qu'avec "
              f"pipeline.sh extra {c.name} \"{flows}/**\"")


QA_DEVICE_MODES = ("fresh", "prepared", "reuse")


def cmd_devices(c, args):
    """Preflight QA : comment Quentin obtient son simulateur iOS / émulateur Android pour cette feature.
    devices <nom> <ios|android> fresh|prepared|reuse [--state "<état à préparer>"] [--device <nom|udid|serial>]
    devices <nom> <ios|android> prepared-done        Quentin a mis l'appareil dans l'état demandé
    devices <nom>                                    affiche les choix (et les plateformes sans choix)"""
    platforms = c.cfg_list("qa.platforms")
    devs = c.p.setdefault("qa_devices", {})
    if not args:
        for pf in platforms or ["(qa.platforms vide : pas de QA)"]:
            d = devs.get(pf)
            print(f"{pf} : " + (json.dumps(d, ensure_ascii=False) if d else "pas encore choisi"))
        return
    pf = args[0]
    if pf not in ("ios", "android"):
        die("plateforme : ios | android")
    if len(args) < 2:
        die("usage : devices <nom> <ios|android> fresh|prepared|reuse|prepared-done [--state …] [--device …]")
    mode, opts = args[1], dict(zip(args[2::2], args[3::2]))
    if mode == "prepared-done":
        d = devs.get(pf) or {}
        if d.get("mode") != "prepared":
            die(f"qa_devices.{pf} n'est pas en mode prepared")
        d["prepared_at"] = now()
        c.save()
        print(f"qa_devices.{pf} : état préparé ({d.get('state')})")
        return
    if mode not in QA_DEVICE_MODES:
        die(f"mode : {' | '.join(QA_DEVICE_MODES)}")
    entry = {"mode": mode, "at": now()}
    if mode == "prepared":
        if not opts.get("--state"):
            die("prepared : --state \"<compte, rapport téléchargé, écran de départ…>\" est obligatoire")
        entry["state"] = opts["--state"]
    if mode == "reuse":
        dev = opts.get("--device")
        if not dev:
            die("reuse : --device <nom ou UDID du simulateur | serial ou nom d'AVD Android> est obligatoire")
        # Un simulateur par worktree, jamais celui que tout le monde partage, ni le modèle qu'on clone.
        shared = {"ios": [c.cfg("ios.simulator"), c.cfg("ios.simulator_base")],
                  "android": []}[pf]
        if dev in [x for x in shared if x]:
            die(f"{dev} est le simulateur partagé ou le modèle (ios.simulator / ios.simulator_base) : "
                "un simulateur par worktree — clone-le (fresh) ou nomme un autre appareil")
        entry["device"] = dev
    devs[pf] = entry
    c.save()
    print(f"qa_devices.{pf} = {json.dumps(entry, ensure_ascii=False)}")
    missing = [x for x in platforms if x not in devs]
    if missing:
        print(f"reste à choisir : {', '.join(missing)}")


# ---------------------------------------------------------------------------
# Watchdog
# ---------------------------------------------------------------------------
def _mtime(path):
    try:
        return os.path.getmtime(path)
    except OSError:
        return 0


def _iso(ts):
    return datetime.datetime.fromtimestamp(ts).strftime("%H:%M") if ts else "—"


def _parse_at(s):
    try:
        return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return 0


def _worktree_sessions(root):
    """Sessions Claude dont le cwd est ce worktree (fichiers d'activité publiés par le mod pipeline-view)."""
    out = []
    act = os.path.expanduser("~/.claude/activity")
    for f in (os.listdir(act) if os.path.isdir(act) else []):
        if not f.endswith(".json"):
            continue
        try:
            with open(os.path.join(act, f), encoding="utf-8") as fh:
                a = json.load(fh)
        except (OSError, json.JSONDecodeError):
            continue
        cwd = os.path.realpath(a.get("cwd") or "/nonexistent")
        root = os.path.realpath(root)
        if cwd == root or cwd.startswith(root + "/"):
            out.append(a)
    return out


def _alive_hooks(gdir):
    alive = []
    for d, _, files in os.walk(gdir):
        for f in files:
            if f.startswith("hook_") and f.endswith(".running"):
                try:
                    pid, since, *agent = open(os.path.join(d, f)).read().split()
                    os.kill(int(pid), 0)
                    if time_now() - int(since) < 960:
                        alive.append(f"{f[5:-8]} ({agent[0] if agent else '?'})")
                except (OSError, ValueError):
                    continue
    return alive


def time_now():
    return datetime.datetime.now().timestamp()


# Ce qui diffère entre le watchdog de /feature et celui de /fix : des libellés, rien de la règle d'arrêt.
# action : formatée avec name, step, title.
FEATURE_WATCH = {"kind": "feature", "cmd": "/feature", "state": "pipeline.json", "failed": "Thibault décide",
                 "blocked": "bloquée", "action": "relancer la boucle : pipeline.sh next {name}"}


def watchdog_verdict(c, step_fn, label):
    """Verdict déterministe : done | working | waiting_thibault | stalled | idle, pour /feature comme pour /fix
    (ADR 0005). c : un Ctx (name, dir, path, root, p, cfg) ; step_fn() : l'étape suivante ({key, step, title,
    status}) ; label : FEATURE_WATCH, ou celui de fix/watchdog.py.
    Rien ne tourne (ni hook de gate, ni gauntlet, ni sous-agent) et aucune question n'attend Thibault depuis
    plus de watchdog.minutes → stalled : la suite ne dépend pas de lui, l'orchestrateur la relance."""
    minutes = int(c.cfg("watchdog.minutes", "20") or 20)
    t = time_now()
    n = step_fn()
    v = {label["kind"]: c.name, "minutes": minutes, "step": n["step"], "title": n["title"], "now": _iso(t)}
    if n["key"] in ("done", "split"):
        return {**v, "verdict": "done", "detail": n["title"]}
    gdir = os.path.join(c.dir, ".gauntlet")
    # Dernière activité : écritures du pipeline, du gauntlet, des sous-agents des sessions de ce worktree.
    events = [(_mtime(c.path), f"{label['state']} écrit")]
    for d, _, files in os.walk(c.dir):
        if "/history" in d:
            continue
        for f in files:
            if f.startswith(".watchdog") or f.endswith(".lock"):   # verrou de statefile : pas une activité
                continue
            events.append((_mtime(os.path.join(d, f)), os.path.relpath(os.path.join(d, f), c.dir)))
    sessions = _worktree_sessions(c.root)
    agents = []
    for s in sessions:
        sid = s.get("session") or ""
        for sub in glob.glob(os.path.expanduser(f"~/.claude/projects/*/{sid}/subagents/*.jsonl")):
            m = _mtime(sub)
            events.append((m, "transcript d'un sous-agent"))
            if t - m < minutes * 60:
                agents.append(os.path.basename(sub)[:-6])
    last_ts, last_what = max(events)
    idle_min = int((t - last_ts) / 60)
    v.update({"last_activity": _iso(last_ts), "last_what": last_what, "idle_minutes": idle_min})
    hooks = _alive_hooks(gdir)
    if hooks or agents:
        what = (["gate en cours : " + ", ".join(hooks)] if hooks else []) + ([f"{len(agents)} sous-agent(s) actif(s)"] if agents else [])
        return {**v, "verdict": "working", "detail": " · ".join(what)}
    # Question posée à Thibault : depuis waiting_at ; permission ou question en attente dans la session.
    waiting = c.p.get("waiting")
    perm = [s for s in sessions if s.get("state") == "waiting"]
    if waiting or perm or n["status"] == "FAILED":
        since = _parse_at(c.p.get("waiting_at")) if waiting else (min(x.get("at", 0) for x in perm) / 1000 if perm else last_ts)
        detail = waiting or (f"la session attend : {perm[0].get('waitingOn') or 'une réponse'}" if perm
                             else f"étape {n['step']} FAILED : {label['failed']}")
        # waiting_at illisible ou absent (0) : on compte depuis la dernière activité, pas depuis 1970.
        wm = int((t - (since or last_ts)) / 60)
        return {**v, "verdict": "waiting_thibault", "waiting_minutes": wm, "alert": wm >= minutes, "detail": detail}
    if idle_min >= minutes:
        gate = ""
        lasts = sorted(((_mtime(os.path.join(gdir, f)), f) for f in (os.listdir(gdir) if os.path.isdir(gdir) else [])
                        if f.startswith("last_") and f.endswith(".json")), reverse=True)
        if lasts and lasts[0][0] >= last_ts - 1:
            try:
                ok = json.load(open(os.path.join(gdir, lasts[0][1]))).get("ok")
            except (OSError, json.JSONDecodeError):
                ok = None
            gate = f" ; dernier gate joué : {lasts[0][1][5:-5]} ({'vert' if ok else 'rouge'}) à {_iso(lasts[0][0])}, personne ne l'a lu"
        detail = (f"rien ne tourne depuis {_iso(last_ts)} ({last_what}) et aucune question n'attend Thibault ; "
                  f"étape suivante {n['step']} — {n['title']} non lancée" + gate)
        return {**v, "verdict": "stalled", "alert": True, "detail": detail,
                "action": label["action"].format(name=c.name, step=n["step"], title=n["title"])}
    return {**v, "verdict": "idle", "detail": f"calme depuis {idle_min} min (seuil {minutes})"}


def watchdog_report(c, v, label, args):
    """[--json] [--notify|--session] sur un verdict de watchdog_verdict.
    --notify (watchdog.sh scan, hors session) : notification macOS (notify.sh) si alerte, au plus une fois par
    verdict et par watchdog.renotify_minutes.
    --session (le cron de la session) : la même notification, pour waiting_thibault seulement (un stalled, la
    session le reprend), et `à faire` dit à l'orchestrateur quoi faire — le plus souvent rien, sans un mot :
    c'est le script qui décide s'il faut rappeler Thibault, pas l'orchestrateur (ADR 0005, amendement 10).
    L'état de l'envoi vit dans .watchdog.json, partagé par les deux veilleurs : un rappel en tout, pas un chacun."""
    session = "--session" in args
    if ("--notify" in args or session) and v.get("alert"):
        state_f = os.path.join(c.dir, ".watchdog.json")
        try:
            last = json.load(open(state_f))
        except (OSError, json.JSONDecodeError):
            last = {}
        renotify = int(c.cfg("watchdog.renotify_minutes", "120") or 120) * 60
        # Hors session, un blocage n'est signalé qu'après deux délais : la session vivante a eu le temps de se relancer.
        late_enough = v["verdict"] != "stalled" or (not session and v["idle_minutes"] >= 2 * v["minutes"])
        if late_enough and (last.get("verdict") != v["verdict"] or time_now() - last.get("ts", 0) >= renotify):
            title = f"{label['cmd']} {c.name} — " + ("attend ta réponse" if v["verdict"] == "waiting_thibault" else label["blocked"])
            subprocess.run(["bash", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "notify.sh"),
                            "--needs-you", title, v["detail"]], check=False)
            with open(state_f, "w") as fh:
                json.dump({"verdict": v["verdict"], "ts": time_now()}, fh)
            v["notified"] = True
        elif late_enough and last.get("ts"):
            v["notified_at"] = _iso(last["ts"])
            v["renotify_at"] = _iso(last["ts"] + renotify)
    if session:
        v["action"] = session_action(c, v)
    if "--json" in args:
        print(json.dumps(v, ensure_ascii=False, indent=2))
        return
    print(f"verdict   : {v['verdict']} — {v['detail']}")
    print(f"étape     : {v['step']} — {v['title']}")
    if "last_activity" in v:
        print(f"activité  : dernière à {v['last_activity']} ({v['last_what']}), il y a {v['idle_minutes']} min · seuil {v['minutes']} min")
    if v.get("action"):
        print(f"à faire   : {v['action']}")
    if v.get("notified"):
        print("notifié   : oui (notify.sh)")
    elif v.get("notified_at"):
        print(f"notifié   : déjà à {v['notified_at']}, prochain rappel pas avant {v['renotify_at']}")


SILENT = "rien — fin du tour sans aucun texte ni PushNotification"


def session_action(c, v):
    """Ce que fait l'orchestrateur à un réveil du cron de session. Tout sauf stalled et done : rien, pas un mot
    (un message fait une notification de l'app ; Thibault en a reçu une toutes les 30 min pendant un repas)."""
    if v["verdict"] == "stalled":
        return v["action"]
    if v["verdict"] == "done":
        return f"CronDelete {c.p.get('watchdog_cron') or 'du cron watchdog'}, puis fin du tour sans texte"
    if v["verdict"] == "waiting_thibault":
        if v.get("notified"):
            why = "Thibault vient d'être notifié par le script"
        elif v.get("notified_at"):
            why = f"déjà notifié à {v['notified_at']}, rien à faire"
        else:
            why = "pas encore l'heure de le rappeler"
        hint = ""
        if c.p.get("waiting") and c.p.get("watchdog_cron") and os.path.isfile(os.path.expanduser(WATCHDOG_AGENT)):
            hint = f" ; ce cron aurait dû être supprimé à la question : CronDelete {c.p['watchdog_cron']} dans ce tour"
        return f"{SILENT} ({why}{hint})"
    return SILENT


def cmd_watchdog(c, args):
    """watchdog <nom> [--json] [--notify|--session] : verdict de la feature (voir watchdog_verdict, watchdog_report)."""
    watchdog_report(c, watchdog_verdict(c, lambda: next_step(c.p), FEATURE_WATCH), FEATURE_WATCH, args)


def cmd_after_architect(c, args):
    """1c/1e : le hook d'Arthur écrit stages.contracts, qui appartient à l'étape 2.

    L'étape 2 commence après le point d'étape « contrats » ; avant lui (1c, 1e), stages.contracts est le
    brouillon. Depuis l'ADR 0015 la spec est validée avant le brouillon : hg.spec ne dit rien de l'étape.
    """
    if state_of(c.p, "hg.contracts") == "PASSED":
        print("contrats validés : stages.contracts appartient bien à l'étape 2, rien à déplacer")
        return
    stages = c.p.setdefault("stages", {})
    if "contracts" in stages:
        stages["contracts_draft"] = stages.pop("contracts")
    c.p.setdefault("attempts", {})["contracts"] = 0
    c.save()
    st = stages.get("contracts_draft") or {}
    print(f"stages.contracts_draft = {st.get('status', '—')} ; attempts.contracts = 0")
    if st.get("status") == "FAILED":
        print("brouillon FAILED : point imprévu (rapport d'Arthur + 40 dernières lignes de last_contracts.log)")
    realign = os.path.join(c.dir, ".gauntlet", "tests_to_realign.txt")
    if os.path.isfile(realign) and open(realign).read().strip():
        files = open(realign).read().split()
        print(f"tests à réaligner (ils ne compilent plus contre le contrat) : {', '.join(files)} — lance Théo "
              "(feature-test-writer) en background : « adapte ces fakes et appels au contrat, ne change aucune assertion »")


def cmd_reached(c, args):
    """`reached <nom> <clé>` : exit 0 si la feature est arrivée à l'étape <clé> d'ORDER (ou au-delà), 1 sinon.
    Le hook de fin d'agent s'en sert : Théo lancé avant l'étape 3 (réaligner un fake en 1e) ne joue pas `red`.
    Sans pipeline.json (hors pipeline), arrivée : rien ne change."""
    keys = [k for k, *_ in ORDER]
    if not args or args[0] not in keys:
        die(f"usage : reached <nom> <clé> ({', '.join(keys)})")
    cur = next_step(c.p).get("key")
    if not c.p or cur in (None, "done", "split"):
        sys.exit(0)
    sys.exit(0 if keys.index(cur) >= keys.index(args[0]) else 1)


# Gates que le hook de fin d'un agent écrit dans stages (hooks/pipeline-gate.sh) ; `replay` les rejoue.
REPLAY_PROFILES = {"contracts", "test_plan", "red", "green", "red_data", "red_presentation", "green_data",
                   "green_presentation", "clean", "harden", "qa", "polish"}


def cmd_replay(c, args):
    """`replay <nom> <profil>` : rejoue le gate d'un agent et réécrit stages.<profil> d'après le gauntlet (PASSED,
    attempts remis à 0 ; ou RED). Pour un gate rejoué à la main après le dernier arrêt de l'agent : sans lui,
    stages.<profil> gardait le RED du hook, et seul un nouveau tour de l'agent le réécrivait."""
    if not args or args[0] not in REPLAY_PROFILES:
        die(f"usage : replay <nom> <profil> ({', '.join(sorted(REPLAY_PROFILES))})")
    profile = args[0]
    wait_hooks(c)
    gauntlet = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "gauntlet.sh")
    r = subprocess.run(["bash", gauntlet, profile, c.name], cwd=c.root, capture_output=True, text=True)
    c.reload()
    ok = r.returncode == 0
    prev = _status((c.p.get("stages") or {}).get(profile)) or "—"
    c.p.setdefault("stages", {})[profile] = {"status": "PASSED" if ok else "RED", "at": now(), "replayed": True}
    if ok:
        c.p.setdefault("attempts", {})[profile] = 0
    c.save()
    print("\n".join(r.stdout.strip().splitlines()[-12:]))
    log = os.path.relpath(os.path.join(c.dir, ".gauntlet", f"last_{profile}.log"), c.root)
    print(f"stages.{profile} = {'PASSED' if ok else 'RED'} (était {prev}, gate rejoué) — log : {log}")
    sys.exit(0 if ok else 1)


# Verdicts que hooks/pipeline-gate.sh écrit au nom du gauntlet (hook-verdict), un par agent qui s'arrête.
# Romain écrit review_report (le format), jamais stages.review : la revue ne passe que par advance, verdict vert.
HOOK_PROFILES = REPLAY_PROFILES | {"spec_lint", "review_report", "dedup", "spec_review", "tests_review"}
HOOK_STATUSES = {"PASSED", "RED", "FAILED"}


def hook_verdict(c, profiles, args):
    """`hook-verdict <nom> <profil> PASSED|RED|FAILED <tentatives>` : le verdict d'un gate de fin d'agent, écrit
    par le hook (PIPELINE_GATE_HOOK=1) et jamais par l'orchestrateur, qui rejoue un gate avec `replay`. Sous le
    verrou de statefile : stages.<profil> = {status, at}, attempts.<profil> = <tentatives>. Valeurs bornées."""
    if os.environ.get("PIPELINE_GATE_HOOK") != "1":
        die("hook-verdict : réservé au hook de fin d'agent. Un gate rejoué à la main : replay (fix : le gauntlet, "
            "puis after)")
    if len(args) != 3 or args[0] not in profiles or args[1] not in HOOK_STATUSES \
            or not re.fullmatch(r"\d{1,3}", args[2]):
        die(f"usage : hook-verdict <nom> <profil> {'|'.join(sorted(HOOK_STATUSES))} <tentatives> "
            f"(profils : {', '.join(sorted(profiles))})")
    profile, status, attempts = args[0], args[1], int(args[2])

    def write(state):
        state.setdefault("stages", {})[profile] = {"status": status, "at": now()}
        state.setdefault("attempts", {})[profile] = attempts
    statefile.update(c.path, write)


def cmd_hook_verdict(c, args):
    hook_verdict(c, HOOK_PROFILES, args)


# ---------------------------------------------------------------------------
# Git : contrats, gel
# ---------------------------------------------------------------------------
def stack_list(c, key, rel="."):
    """Valeur à virgules du langage du package rel (config du projet, sinon stacks/<langage>/stack.ini)."""
    return stacklib.get_list(key, os.path.join(c.root, rel))


def src_dirs(c, rel):
    """Dossiers du code d'un package, relatifs à lui (lib pour Flutter)."""
    return stack_list(c, "src_dirs", rel)


def test_dirs(c, rel):
    """Dossiers de test d'un package, relatifs à lui (test pour Flutter)."""
    return stack_list(c, "test_dirs", rel)


def contract_globs(c):
    """Fichiers de contrat du langage du package (stack.ini → contract_globs ; Flutter : domain, keys, events, states)."""
    return stack_list(c, "contract_globs", c.package)


def repo_of(c, rel_path):
    """(racine du repo qui contient rel_path, préfixe relatif à c.root). Gère les submodules."""
    d = os.path.join(c.root, rel_path)
    while not os.path.isdir(d):
        d = os.path.dirname(d)
    top = git("rev-parse", "--show-toplevel", cwd=d)
    prefix = os.path.relpath(top, c.root)
    return top, "" if prefix == "." else prefix + "/"


def merge_base(c, cwd, required=True):
    """Merge-base de HEAD avec la branche de base ; sans required, None quand elle manque (submodule sans develop)."""
    base = c.base()
    for ref in (f"origin/{base}", base):
        mb = git("merge-base", "HEAD", ref, cwd=cwd, check=False)
        if mb:
            return mb
    if required:
        die(f"merge-base introuvable avec {base}")
    return None


def changed_files(c, rel_dir, since):
    """Fichiers modifiés depuis <since> sous rel_dir, arbre de travail et non suivis compris (relatifs à c.root)."""
    top, pre = repo_of(c, rel_dir)
    inner = rel_dir[len(pre):] if pre and rel_dir.startswith(pre) else rel_dir
    names = git("diff", "--name-only", since, "--", inner or ".", cwd=top).splitlines()
    names += git("ls-files", "--others", "--exclude-standard", "--", inner or ".", cwd=top).splitlines()
    return sorted({pre + n for n in names if n})


def compute_contract_files(c):
    """Fichiers modifiés depuis la base qui suivent contract_globs : ceux du package, et ceux des packages de
    writes_extra (la feature et le projet) restés dans la zone ouverte — un contrat posé dans core/lib/…/domain/ en
    est un, en create comme en extend. Plus ceux que Thibault a édités en mode extend (contracts.edited) : une
    interface existante hors domain/, un fichier d'events d'un autre package."""
    files = set()
    for pkg in [c.package] + extra_packages(c):
        globs = stack_list(c, "contract_globs", pkg)
        top, _ = repo_of(c, pkg)
        since = merge_base(c, top, required=pkg == c.package) or "HEAD"
        for d in src_dirs(c, pkg):
            for f in changed_files(c, f"{pkg}/{d}", since):
                if not os.path.isfile(os.path.join(c.root, f)) or not any(fnmatch.fnmatch(f, g) for g in globs):
                    continue
                if pkg == c.package or in_writes_extra(c, f):
                    files.add(f)
    edited = [f for f in (c.p.get("contracts") or {}).get("edited") or [] if os.path.isfile(os.path.join(c.root, f))]
    return sorted(files | set(edited))


def edited_contracts(c, files):
    """Mode extend : les fichiers source que Thibault a édités en 1e sont des contrats, même hors contract_globs.
    Ni manifeste, ni test, ni fichier de la feature (.claude/) ; vide en mode create (tout y suit les globs)."""
    if c.p.get("mode") != "extend":
        return []
    manifests = set(stack_list(c, "manifests", c.package))
    tests = [t.strip("/") for t in test_dirs(c, c.package)]
    def is_test(f):
        return any(f.startswith(t + "/") or f"/{t}/" in f for t in tests)
    return sorted(f for f in files
                  if not f.startswith(".claude/") and os.path.basename(f) not in manifests and not is_test(f)
                  and os.path.isfile(os.path.join(c.root, f)))


def cmd_contracts_files(c, args):
    files = compute_contract_files(c)
    c.p.setdefault("contracts", {})["files"] = files
    c.save()
    print("\n".join(files) or "(aucun fichier de contrat)")


def allowed_for_commit(c, f):
    app = c.cfg("app_dir", ".").strip("/")
    # Manifestes du langage (stack.ini → manifests : pubspec.yaml, pubspec.lock pour Flutter), à la racine et dans l'app.
    roots = set(stack_list(c, "manifests", c.package))
    if app and app != ".":
        roots |= {f"{app}/{m}" for m in roots}
    return f.startswith(c.package + "/") or f in roots or in_writes_extra(c, f)


def in_writes_extra(c, f):
    """f est dans une zone de writes_extra (config du projet ou cette feature)."""
    return any(fnmatch.fnmatch(f, g) or (g.endswith("/**") and f.startswith(g[:-2])) for g in c.writes_extra)


def commit(c, files, message, allow_empty=False):
    """git add des seuls fichiers donnés (jamais -A), groupés par repo (submodules), puis commit."""
    by_repo = {}
    for f in files:
        top, pre = repo_of(c, os.path.dirname(f) or ".")
        by_repo.setdefault((top, pre), []).append(f[len(pre):])
    if not by_repo:
        by_repo[(c.root, "")] = []
    # Un fichier dans un submodule déplace son pointeur : le parent commite ce pointeur, sinon le gel
    # (freeze_sha du parent) ne fige pas le test et le contrôle de gel le voit modifié (learn
    # submodule_pointer_missed_at_freeze, retro 2026-W47). Submodules d'abord, parent en dernier.
    subs = [pre.rstrip("/") for (_, pre) in by_repo if pre]
    if subs:
        by_repo.setdefault(next((k for k in by_repo if not k[1]), (c.root, "")), [])
        by_repo = dict(sorted(by_repo.items(), key=lambda kv: not kv[0][1]))
    shas = []
    for (top, pre), fs in by_repo.items():
        if not pre:
            fs = fs + subs
        # Un fichier absent du disque et de l'index a déjà sa suppression indexée (git rm) : `git add` refuserait
        # le chemin (« pathspec did not match »), et le commit l'emporte sans lui.
        indexed = set(git("ls-files", "--cached", "--", *fs, cwd=top).splitlines()) if fs else set()
        fs = [f for f in fs if f in indexed or os.path.lexists(os.path.join(top, f))]
        if fs:
            git("add", "--", *fs, cwd=top)
        args = ["commit", "-m", message] + (["--allow-empty"] if allow_empty else [])
        r = subprocess.run(["git", *args], cwd=top, capture_output=True, text=True)
        if r.returncode != 0 and "nothing to commit" not in (r.stdout + r.stderr):
            die(f"commit refusé dans {top} : {(r.stderr or r.stdout).strip()}")
        shas.append(git("rev-parse", "HEAD", cwd=top))
    return shas[-1]


def cmd_commit_contracts(c, args):
    if not args or args[0] not in ("draft", "thibault", "reedit"):
        die("usage : commit-contracts <nom> draft|thibault|reedit [\"<quoi>\"] [fichiers…]")
    kind, rest = args[0], args[1:]
    con = c.p.setdefault("contracts", {})
    if kind == "draft":
        top, _ = repo_of(c, c.package)
        since = merge_base(c, top)
        files = [f for f in changed_files(c, c.package, since) + changed_files(c, ".", since)
                 if allowed_for_commit(c, f)]
        sha = commit(c, sorted(set(files)), f"chore({c.name}): contracts draft (Arthur)")
        con["draft_sha"] = sha
        con["files"] = compute_contract_files(c)
        print(f"brouillon commité : {sha[:10]} · {len(con['files'])} fichiers de contrats")
    elif kind == "thibault":
        if not con.get("draft_sha"):
            die("contracts.draft_sha absent : le brouillon n'a pas été commité")
        files = [f for f in changed_files(c, ".", con["draft_sha"]) if allowed_for_commit(c, f)]
        sha = commit(c, files, f"feat({c.name}): contracts (by Thibault)", allow_empty=True)
        con["sha"] = sha
        con["edited"] = sorted(set(con.get("edited") or []) | set(edited_contracts(c, files)))
        con["files"] = compute_contract_files(c)
        c.p.setdefault("human_gates", {})["contracts"] = {"at": now(), "by": "user", "sha": sha}
        print(f"contrats de Thibault commités : {sha[:10]} · {len(files)} fichiers modifiés depuis le brouillon")
    else:
        what, files = (rest[0] if rest else ""), rest[1:]
        if not what or not files:
            die("reedit : donne « <quoi> » et les seuls fichiers que Thibault a édités")
        bad = [f for f in files if not allowed_for_commit(c, f)]
        if bad:
            die(f"hors périmètre de la feature : {', '.join(bad)}")
        sha = commit(c, files, f"feat({c.name}): contracts (by Thibault) — {what}")
        con["sha"] = sha
        con["edited"] = sorted(set(con.get("edited") or []) | set(edited_contracts(c, files)))
        known = set(con.get("files") or [])
        con["files"] = sorted(known | set(compute_contract_files(c)))
        con.setdefault("reedits", []).append({"at": now(), "sha": sha, "what": what, "files": files})
        print(f"réédition commitée : {sha[:10]}")
    c.save()


def extra_packages(c):
    """Packages ouverts par writes_extra, hors package de la feature — miroir de extra_packages (checks_test.sh) :
    le préfixe fixe du glob, remonté jusqu'au dossier qui porte un marqueur de package (pubspec.yaml, build.gradle.kts…)."""
    out = []
    for g in c.writes_extra:
        d = g.split("*", 1)[0].rstrip("/")
        while d and d != "." and not stacklib.is_package(os.path.join(c.root, d)):
            d = os.path.dirname(d)
        if d and d != "." and d != c.package and d not in out:
            out.append(d)
    return sorted(out)


def frozen_test_files(c):
    """Tests à geler : test/ du package et de chaque package de writes_extra (la feature peut y écrire ses tests,
    test_freeze_check les surveille), modifiés depuis HEAD. Un package où la feature n'a rien écrit n'apporte rien.
    Les probes `zz_probe_*` restent hors du gel."""
    files = []
    for pkg in [c.package] + extra_packages(c):
        for td in test_dirs(c, pkg):
            files += changed_files(c, f"{pkg}/{td}", "HEAD")
    # Un probe (zz_probe_*, copie de debug d'un test, ADR 0001) n'est jamais gelé.
    return [f for f in files if not PROBE_RE.search(f)]


# Un probe : copie Python de PROBE_ERE (scripts/gauntlet/lib.sh), la même regex, à garder identique.
PROBE_RE = re.compile(r"(^|/)zz_probe_[^/]*$")


def cmd_freeze(c, args):
    # Manifeste du package (pubspec.yaml) : dev_dependencies de test (bdd_widget_test…), du package comme des
    # packages de writes_extra.
    manifests = set(stack_list(c, "package_manifest", c.package))
    files = frozen_test_files(c) + [f for f in changed_files(c, c.package, "HEAD") if os.path.basename(f) in manifests]
    files += [f for pkg in extra_packages(c) for f in changed_files(c, pkg, "HEAD")
              if f in {f"{pkg}/{m}" for m in stack_list(c, "package_manifest", pkg)}]
    sha = commit(c, sorted(set(files)), f"test({c.name}): acceptance and unit tests (frozen)", allow_empty=True)
    c.p["tests_freeze_sha"] = sha
    c.p.setdefault("human_gates", {})["tests"] = {"at": now(), "by": "user", "sha": sha}
    c.p.setdefault("stages", {})["red"] = {"status": "PASSED", "at": now()}
    c.save()
    print(f"tests gelés : {sha[:10]} ({len(files)} fichiers)")


def cmd_refreeze(c, args):
    if len(args) < 2 or args[0] not in REFREEZE_CAUSES:
        die(f"usage : refreeze <nom> <{'|'.join(sorted(REFREEZE_CAUSES))}> <étape> [\"<quoi>\"]")
    cause, stage = args[0], args[1]
    what = args[2] if len(args) > 2 else cause
    files = frozen_test_files(c)
    if not files:
        die("aucun test modifié : rien à re-geler")
    record_refreeze(c, "tests_freeze_sha", files, cause, stage, what)


def record_refreeze(c, sha_key, files, cause, stage, what):
    """Commit de re-gel des seuls fichiers donnés, nouveau SHA de gel dans <sha_key>, trace dans refreezes (la mesure
    suivie d'un run à l'autre). Partagé par /feature (tests_freeze_sha) et /fix (freeze_sha)."""
    sha = commit(c, files, f"test({c.name}): {what} (refrozen)")
    c.p[sha_key] = sha
    c.p.setdefault("refreezes", []).append({"at": now(), "sha": sha, "cause": cause, "files": files, "stage": stage})
    c.save()
    print(f"re-gel : {sha[:10]} · cause {cause} · {len(files)} fichiers")
    return sha


COMMANDS = {
    "next": cmd_next, "advance": cmd_advance, "status": cmd_status, "init": cmd_init, "size": cmd_size, "pass": cmd_pass, "join": cmd_join,
    "skip": cmd_skip, "gate": cmd_gate, "loop": cmd_loop, "debt": cmd_debt, "accept": cmd_accept, "set": cmd_set_closed, "extra": cmd_extra, "ask": cmd_ask, "recap": cmd_recap,
    "split": cmd_split, "suggestion": cmd_suggestion, "suspect": cmd_suspect, "issue": cmd_issue, "outcome": cmd_outcome,
    "accept-entry": cmd_accept_entry, "watchdog-cron": cmd_watchdog_cron, "pass-base": cmd_pass_base,
    "devices": cmd_devices, "qa-app": cmd_qa_app, "watchdog": cmd_watchdog,
    "after-architect": cmd_after_architect, "reached": cmd_reached, "replay": cmd_replay, "hook-verdict": cmd_hook_verdict, "contracts-files": cmd_contracts_files,
    "commit-contracts": cmd_commit_contracts, "freeze": cmd_freeze, "refreeze": cmd_refreeze,
}


def main(argv):
    if len(argv) < 2 or argv[0] in ("-h", "--help") or argv[0] not in COMMANDS:
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "pipeline.sh")
        with open(here, encoding="utf-8") as f:
            print("".join(l[2:] for l in f.readlines()[1:] if l.startswith("#")))
        sys.exit(0 if len(argv) and argv[0] in ("-h", "--help") else 2)
    cmd, name, rest = argv[0], argv[1], argv[2:]
    c = Ctx(name, must_exist=cmd not in ("init", "next", "status", "hook-verdict"))
    if cmd == "status" and not c.p:
        die("pipeline.json absent : aucune feature de ce nom dans ce worktree")
    COMMANDS[cmd](c, rest)


if __name__ == "__main__":
    main(sys.argv[1:])
