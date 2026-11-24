#!/usr/bin/env python3
"""review.py — état et mécanique de /reviewPR. Usage : voir ../review.sh.

La cible, le worktree, l'état des trois agents, la fusion des remarques, le tri fait dans le cockpit et
la publication sur la MR vivent ici, pas dans le prompt de l'orchestrateur.
"""
import difflib
import fnmatch
import json
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import stacklib  # noqa: E402  (scripts/stacklib.py : le langage d'un package et ses valeurs, ADR 0011)
import statefile  # noqa: E402  (scripts/statefile.py : lecture, écriture sous verrou)
from statefile import die, now, read_text  # noqa: E402

HOME = os.path.expanduser("~")
STATE_ROOT = os.path.join(HOME, ".cache", "gauntlet", "review")
GAUNTLET_OUT_ROOT = os.path.join(HOME, ".cache", "gauntlet", "pr")
STEPS_DIR = os.path.join(HOME, ".claude", "pipeline", "review", "steps")
PR_GAUNTLET = os.path.join(HOME, ".claude", "scripts", "pr_gauntlet.sh")
GAUNTLET = os.path.join(HOME, ".claude", "scripts", "gauntlet.sh")
SIM_SH = os.path.join(HOME, ".claude", "scripts", "sim.sh")
WORKTREE_UNTRACKED = os.path.join(HOME, ".claude", "scripts", "worktree_untracked.sh")
ROLES = ("archi", "code", "qa")
AGENT_DONE = {"done", "skipped", "failed"}
# to_verify (ADR 0002) : une critique qu'Alice ou Corentin n'ont pas prouvée en lisant le code ou en rejouant un
# test existant. Elle porte `how` (ce qu'il faudrait lancer), part à Maëlle pour preuve, et n'est jamais postée.
SEVERITY_ORDER = {"critical": 0, "suggestion": 1, "question": 2, "to_verify": 3}

ORDER = [
    ("preflight", "1", "Préflight : ce qui manque, demandé avant de lancer quoi que ce soit", "1_preflight.md"),
    ("gauntlet", "2", "Gauntlet sur la branche, worktree conservé", "2_gauntlet.md"),
    ("context", "3", "Le pourquoi avant le comment", "3_contexte.md"),
    ("agents", "4", "Trois relectures en parallèle (archi, code, QA)", "4_agents.md"),
    ("briefing", "5", "Fusion des remarques, briefing, cockpit", "5_briefing.md"),
    ("triage", "6", "Tri des remarques par Thibault", "6_triage.md"),
    ("posted", "7", "Publication validée sur la MR", "7_publication.md"),
    ("synthesis", "8", "Synthèse finale et suppression du worktree", "8_synthese.md"),
]


def run(cmd, cwd=None, check=True, **kw):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, **kw)
    if check and r.returncode != 0:
        die(f"{' '.join(cmd[:3])}… : {(r.stderr or r.stdout).strip()[:400]}")
    return r


def git(*args, cwd=None, check=True):
    return run(["git", *args], cwd=cwd, check=check).stdout.strip()


def doc_id(s):
    return re.sub(r"[^A-Za-z0-9_\-.~:@+]", "-", s.replace("/", "~"))[:200]


CFG_REL = os.path.join(".claude", "pipeline", "feature_pipeline.md")
CFG_REL_OLD = os.path.join(".claude", "rules", "feature_pipeline.md")  # ancien emplacement (ADR 0008)


def cfg_path(root):
    """La config du projet sous <root> : le nouvel emplacement, à défaut l'ancien (projet pas encore migré)."""
    new, old = os.path.join(root, CFG_REL), os.path.join(root, CFG_REL_OLD)
    return new if os.path.isfile(new) or not os.path.isfile(old) else old


def main_checkout(cwd=None):
    """Le checkout principal du repo : le premier de `git worktree list`."""
    out = git("worktree", "list", "--porcelain", cwd=cwd, check=False)
    return next((l[9:] for l in out.splitlines() if l.startswith("worktree ")), None)


def project_root():
    """La racine du repo, jamais le dossier courant : review.sh se lance aussi depuis l'app, dans un
    sous-dossier. Depuis un worktree sans la config (souvent non suivie), le checkout principal, qui l'a."""
    top = git("rev-parse", "--show-toplevel")
    if not os.path.isfile(cfg_path(top)):
        main = main_checkout(top)
        if main and os.path.isfile(cfg_path(main)):
            return main
    return top


def project_name(root):
    common = git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=root)
    return re.sub(r"[^A-Za-z0-9_.-]", "-", os.path.basename(os.path.dirname(common.rstrip("/")))) or "projet"


# ---------------------------------------------------------------------------
# État
# ---------------------------------------------------------------------------
class Review:
    def __init__(self, slug):
        if not re.fullmatch(r"[A-Za-z0-9_.-]+", slug or ""):
            die(f"slug invalide : {slug!r}")
        self.slug = slug
        self.dir = os.path.join(STATE_ROOT, slug)
        self.path = os.path.join(self.dir, "review.json")
        if not os.path.isfile(self.path):
            die(f"revue inconnue : {slug} (review.sh init d'abord)")
        self.s = statefile.load(self.path)
        self._base = json.loads(json.dumps(self.s))

    def save(self):
        """Sous verrou (statefile) : seul ce que cette commande a changé est réécrit sur l'état relu.
        self.s est mis à jour sur place : une commande qui a pris `s = r.s` avant un save() intermédiaire
        (refresh_refs) continue d'écrire dans l'état qui sera sauvegardé, pas dans une copie orpheline."""
        written = statefile.save_changes(self.path, self._base, self.s)
        self.s.clear()
        self.s.update(written)
        self._base = json.loads(json.dumps(self.s))

    def file(self, name):
        return os.path.join(self.dir, name)


def stage_done(s, key):
    if key == "agents":
        agents = s.get("agents") or {}
        return all((agents.get(r) or {}).get("status") in AGENT_DONE for r in ROLES)
    return (s.get("stages") or {}).get(key, {}).get("status") == "PASSED"


def next_step(s):
    for key, step, title, fname in ORDER:
        if not stage_done(s, key):
            return {"key": key, "step": step, "title": title, "file": fname}
    return {"key": "done", "step": "—", "title": "Revue terminée", "file": None}


# ---------------------------------------------------------------------------
# init : résolution de la cible
# ---------------------------------------------------------------------------
def resolve(root, target):
    num = None
    m = re.fullmatch(r"[!#]?(\d+)", target) or re.search(r"(?:merge_requests|pull)/(\d+)", target)
    if m:
        num = m.group(1)
    remote = "origin" if "origin" in git("remote", cwd=root).split() else (git("remote", cwd=root).split() or ["origin"])[0]
    info = {"target": target, "remote": remote, "number": num, "kind": "branch"}
    if num and shutil.which("glab"):
        r = run(["glab", "mr", "view", num, "--output", "json"], cwd=root, check=False)
        if r.returncode == 0 and r.stdout.strip():
            j = json.loads(r.stdout)
            info.update(kind="gitlab", source=j.get("source_branch"), base=j.get("target_branch"),
                        title=j.get("title"), description=j.get("description") or "",
                        author=(j.get("author") or {}).get("username"), url=j.get("web_url"),
                        labels=j.get("labels") or [], diff_refs=j.get("diff_refs") or {},
                        head_sha=(j.get("diff_refs") or {}).get("head_sha") or j.get("sha"))
            return info
    if num and shutil.which("gh"):
        r = run(["gh", "pr", "view", num, "--json", "headRefName,baseRefName,title,body,author,url,labels,headRefOid"],
                cwd=root, check=False)
        if r.returncode == 0 and r.stdout.strip():
            j = json.loads(r.stdout)
            info.update(kind="github", source=j.get("headRefName"), base=j.get("baseRefName"),
                        title=j.get("title"), description=j.get("body") or "",
                        author=(j.get("author") or {}).get("login"), url=j.get("url"),
                        labels=[l.get("name") for l in j.get("labels") or []], head_sha=j.get("headRefOid"))
            return info
    if num:
        die(f"impossible de résoudre {target} : glab/gh absent ou MR introuvable")
    info.update(source=target.replace(f"{remote}/", "", 1), base=None, title=None, description="", author=None, url=None)
    return info


def cmd_init(args):
    if not args:
        die("usage : init <branche | !N | #N | URL>")
    root = project_root()
    info = resolve(root, args[0])
    slug = f"mr-{info['number']}" if info["number"] else re.sub(r"[^A-Za-z0-9_.-]", "_", info["source"])
    d = os.path.join(STATE_ROOT, slug)
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "review.json")
    if os.path.isfile(path):
        old = statefile.load(path)
        if old.get("project_root") == root and not stage_done(old, "synthesis"):
            print(f"reprise : revue {slug} déjà en cours (étape suivante : review.sh next {slug})")
            rv = Review(slug)
            refresh_refs(rv)
            warn_moved(rv.s)
            print(json.dumps({"slug": slug, "dir": d, "key": old.get("key")}, ensure_ascii=False))
            return
    project = project_name(root)
    s = {
        "slug": slug, "key": doc_id(f"{project}--{slug}"), "project": project, "project_root": root,
        "launched_from": os.getcwd(), **info, "created": now(), "dir": d,
        "gauntlet_out": os.path.join(GAUNTLET_OUT_ROOT, re.sub(r"[^A-Za-z0-9_]", "_", (info["source"] or slug).replace("origin/", "", 1))),
        "worktree": None, "stages": {}, "agents": {r: {"status": "pending"} for r in ROLES},
        "triage": {}, "posted": [], "cockpit": {},
    }
    statefile.update(path, lambda _old: s)
    print(f"revue {slug} : {info.get('source')} → {info.get('base') or '(base de la config)'}"
          + (f" · « {info['title']} » par {info['author']}" if info.get("title") else ""))
    print(f"racine du repo : {root}")
    print(json.dumps({"slug": slug, "dir": d, "key": s["key"]}, ensure_ascii=False))


# ---------------------------------------------------------------------------
# Tête de la MR : relue sur la forge, jamais supposée stable (une MR se rebase pendant la revue)
# ---------------------------------------------------------------------------
def forge_refs(s):
    """{head_sha, diff_refs} de la MR/PR, relus sur la forge ; None si elle ne répond pas."""
    cmd = None
    if s.get("kind") == "gitlab" and shutil.which("glab"):
        cmd = ["glab", "mr", "view", str(s["number"]), "--output", "json"]
    elif s.get("kind") == "github" and shutil.which("gh"):
        cmd = ["gh", "pr", "view", str(s["number"]), "--json", "headRefOid,baseRefOid"]
    if not cmd:
        return None
    try:
        p = subprocess.run(cmd, cwd=s["project_root"], capture_output=True, text=True, timeout=30)
        j = json.loads(p.stdout) if p.returncode == 0 and p.stdout.strip() else None
    except (subprocess.TimeoutExpired, json.JSONDecodeError):
        j = None
    if not isinstance(j, dict):
        return None
    if s["kind"] == "gitlab":
        refs = {k: v for k, v in (j.get("diff_refs") or {}).items() if k in ("base_sha", "start_sha", "head_sha")}
        head = refs.get("head_sha") or j.get("sha")
    else:
        head = j.get("headRefOid")
        refs = {"head_sha": head, "base_sha": j.get("baseRefOid")}
    if not (isinstance(head, str) and re.fullmatch(r"[0-9a-f]{40}", head)):
        return None
    return {"head_sha": head, "diff_refs": refs}


def refresh_refs(r):
    """Relit la tête et les diff_refs de la MR et les écrit dans l'état. Renvoie la tête, ou None (forge muette :
    l'état garde les anciens, et le dit)."""
    s = r.s
    if s.get("kind") not in ("gitlab", "github"):
        return None
    got = forge_refs(s)
    if not got:
        print(f"[WARN] {s['kind']} ne répond pas : tête de la MR non relue, l'état garde {short(s.get('head_sha'))}")
        return None
    old = s.get("head_sha") or (s.get("diff_refs") or {}).get("head_sha")
    if old and got["head_sha"] != old:
        s.setdefault("heads_seen", []).append({"head_sha": old, "replaced_at": now()})
        print(f"la MR a bougé : {short(old)} → {short(got['head_sha'])} (rebase ou nouveaux commits)")
    s["head_sha"], s["diff_refs"], s["refs_at"] = got["head_sha"], got["diff_refs"], now()
    r.save()
    return got["head_sha"]


def short(sha):
    return (sha or "?")[:8]


def moved_heads(s):
    """[(qui, tête relue)] pour le gauntlet et chaque agent qui ont relu une autre tête que celle de la MR."""
    cur = s.get("head_sha")
    if not cur:
        return []
    out = [("gauntlet", s["gauntlet_head"])] if s.get("gauntlet_head") and s["gauntlet_head"] != cur else []
    for role in ROLES:
        h = ((s.get("agents") or {}).get(role) or {}).get("head")
        if h and h != cur:
            out.append((role, h))
    return out


def warn_moved(s):
    moved = moved_heads(s)
    if moved:
        print(f"[WARN] la MR est à {short(s['head_sha'])}, mais "
              + ", ".join(f"{who} a relu {short(h)}" for who, h in moved)
              + " : relance le gauntlet (et les agents si le code relu a changé) ; post recale les lignes sur la tête de la MR")
    return moved


def reviewed_head(s, role=None):
    """La tête que l'auteur d'une remarque a relue : celle de son agent, sinon celle du gauntlet, sinon (état d'avant
    ce suivi) la première tête vue à l'init."""
    return (((s.get("agents") or {}).get(role) or {}).get("head") or s.get("gauntlet_head")
            or ((s.get("heads_seen") or [{}])[0]).get("head_sha"))


def has_commit(cwd, sha):
    return bool(sha) and run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], cwd=cwd, check=False).returncode == 0


def ensure_commit(s, sha):
    """Le commit `sha` présent localement (fetch de la branche, puis du SHA lui-même) ; False s'il reste introuvable."""
    root = s["project_root"]
    if has_commit(root, sha):
        return True
    fetches = [[s["remote"], f"+refs/heads/{s['source']}:refs/remotes/{s['remote']}/{s['source']}"]]
    if s.get("base"):
        fetches.append([s["remote"], f"+refs/heads/{s['base']}:refs/remotes/{s['remote']}/{s['base']}"])
    fetches.append([s["remote"], sha])
    for f in fetches:
        try:
            run(["git", "fetch", "-q", *f], cwd=root, check=False, timeout=120)
        except subprocess.TimeoutExpired:
            continue
        if has_commit(root, sha):
            return True
    return False


HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def map_line(cwd, old, new, path, line):
    """Le numéro qu'a, dans `new`, la ligne `line` de `path` dans `old` ; None si elle a été modifiée ou supprimée
    entre les deux (ou si le diff est impossible)."""
    p = run(["git", "diff", "-U0", "--no-color", old, new, "--", path], cwd=cwd, check=False)
    if p.returncode != 0:
        return None
    off = 0
    for l in p.stdout.splitlines():
        m = HUNK.match(l)
        if not m:
            continue
        a, b = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
        d = int(m.group(4) if m.group(4) is not None else 1)
        if b == 0:          # insertion après la ligne a
            if a >= line:
                break
            off += d
        else:
            if line < a:
                break
            if line < a + b:
                return None
            off += d - b
    return line + off


# ---------------------------------------------------------------------------
# next / status / bookkeeping
# ---------------------------------------------------------------------------
def cmd_next(r, args):
    n = next_step(r.s)
    s = r.s
    if n["key"] != "done" and s.get("kind") in ("gitlab", "github"):
        if "--json" in args:
            with open(os.devnull, "w") as null:   # le JSON reste seul sur stdout
                old, sys.stdout = sys.stdout, null
                try:
                    refresh_refs(r)
                finally:
                    sys.stdout = old
        else:
            refresh_refs(r)
    info = {"slug": r.slug, "key": s["key"], **n, "step_file": os.path.join(STEPS_DIR, n["file"]) if n["file"] else None,
            "dir": r.dir, "gauntlet_report": os.path.join(s["gauntlet_out"], "report.md"), "worktree": s.get("worktree"),
            "agents": {k: v.get("status") for k, v in (s.get("agents") or {}).items()},
            "head_sha": s.get("head_sha"), "head_moved": {who: h for who, h in moved_heads(s)}}
    if "--json" in args:
        print(json.dumps(info, ensure_ascii=False, indent=2))
        return
    warn_moved(s)
    print(f"étape     : {n['step']} — {n['title']}")
    if info["step_file"]:
        print(f"lis       : {info['step_file']}")
    print(f"revue     : {s.get('source')} → {s.get('base')} · {s.get('title') or 'sans titre'} · clé cockpit {s['key']}")
    print(f"dossier   : {r.dir}")
    if s.get("worktree"):
        print(f"worktree  : {s['worktree']}")
    if os.path.isfile(info["gauntlet_report"]):
        print(f"gauntlet  : {info['gauntlet_report']}")
    print("agents    : " + ", ".join(f"{k} {v}" for k, v in info["agents"].items()))
    for area, d in ((s.get("preflight") or {}).get("decisions") or {}).items():
        print(f"décidé    : {area} — {d['decision']}")
    if n["key"] == "preflight" and s.get("preflight") and preflight_open(s):
        print(f"à trancher: {', '.join(preflight_open(s))}")
    if (s.get("cockpit") or {}).get("waiting"):
        print(f"cockpit   : en attente — {s['cockpit']['waiting']}")


def cmd_status(r, args):
    s = r.s
    print(f"Revue {r.slug} · {s.get('source')} → {s.get('base')} · {s.get('url') or ''}")
    for key, step, title, _ in ORDER:
        print(f"- {step} {title} : {'fait' if stage_done(s, key) else '—'}")
    for role in ROLES:
        a = s["agents"].get(role) or {}
        print(f"  · {role} : {a.get('status')} {('— ' + a['summary']) if a.get('summary') else ''}")
    print(f"worktree : {s.get('worktree') or 'aucun'}")


def cmd_pass(r, args):
    if args[0] == "preflight" and preflight_open(r.s):
        die(f"préflight non tranché : {', '.join(preflight_open(r.s))} — review.sh decide d'abord")
    r.s.setdefault("stages", {})[args[0]] = {"status": "PASSED", "at": now()}
    r.save()
    print(f"{args[0]} : fait")


def cmd_page_deleted(r, args):
    """Thibault a fait supprimer la page de cette revue : l'accueil garde la carte, sans lien."""
    r.s.setdefault("cockpit", {})["deleted"] = True
    r.s["cockpit"]["deleted_at"] = now()
    r.save()
    print("page marquée supprimée : rafraîchis seulement l'accueil (hub_writes)")


def parse_ask(args):
    """`--ask <id> --options "A|B|C"` : la question du point d'étape, avec ses réponses, pour la page."""
    if "--ask" not in args:
        return args, None
    i = args.index("--ask")
    ask_id = args[i + 1]
    rest = args[:i] + args[i + 2:]
    opts = []
    if "--options" in rest:
        j = rest.index("--options")
        opts = [o.strip() for o in rest[j + 1].split("|") if o.strip()]
        rest = rest[:j] + rest[j + 2:]
    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,60}", ask_id) or not opts:
        die("--ask <id> (lettres, chiffres, _ . -) --options \"Réponse 1|Réponse 2\"")
    return rest, {"id": ask_id, "options": opts, "at": now()}


def cmd_set_cockpit(r, args):
    """L'URL de la page de cette revue (publiée par la session au démarrage)."""
    if not args or not args[0].startswith("https://"):
        die("usage : set-cockpit <slug> <url de l'artifact>")
    r.s.setdefault("cockpit", {})["url"] = args[0]
    r.save()
    print(f"page de la revue : {args[0]}")


def cmd_say(r, args):
    args, ask = parse_ask(args)
    r.s.setdefault("cockpit", {})["ask"] = ask
    r.s.setdefault("cockpit", {})["waiting"] = args[0] if args and args[0] else None
    r.save()
    print("message du cockpit écrit")


def cmd_agent(r, args):
    if len(args) < 2 or args[0] not in ROLES or args[1] not in ("running", "done", "skipped", "failed"):
        die("usage : agent <slug> <archi|code|qa> <running|done|skipped|failed> [\"<résumé>\"]")
    a = r.s.setdefault("agents", {}).setdefault(args[0], {})
    a.update({"status": args[1], "at": now()})
    # La tête que l'agent relit : celle du worktree du gauntlet, notée à son départ (post recale ses lignes dessus).
    if r.s.get("gauntlet_head") and (args[1] == "running" or not a.get("head")):
        a["head"] = r.s["gauntlet_head"]
    if len(args) > 2:
        a["summary"] = args[2]
    if args[1] == "done" and not os.path.isfile(r.file(f"findings_{args[0]}.json")):
        a["status"] = "failed"
        a["summary"] = (a.get("summary") or "") + " (findings_" + args[0] + ".json absent)"
    r.save()
    print(f"agent {args[0]} : {a['status']}")


# ---------------------------------------------------------------------------
# gauntlet / worktree / QA
# ---------------------------------------------------------------------------
def cmd_gauntlet(r, args):
    s = r.s
    old = remove_worktree(s)  # un nouveau run sort un nouveau worktree : l'ancien ne doit pas traîner
    if old:
        print(f"ancien worktree supprimé : {old}")
    refresh_refs(r)  # la MR a pu être rebasée depuis l'init : diff_refs relus avant de sortir la branche
    cmd = [PR_GAUNTLET, s["target"], "--keep", "--out", s["gauntlet_out"]]
    if s.get("base"):
        cmd += ["--base", s["base"]]
    if "--mutation" in args:
        cmd.append("--mutation")
    p = subprocess.run(cmd, cwd=s["project_root"], capture_output=True, text=True)
    out = p.stdout + p.stderr
    with open(r.file("gauntlet.log"), "w", encoding="utf-8") as f:
        f.write(out)
    m = re.search(r"worktree conservé : (\S.*)$", out, re.M)
    if m:
        s["worktree"] = m.group(1).strip()
    if s.get("worktree") and os.path.isdir(s["worktree"]):
        s["gauntlet_head"] = git("rev-parse", "HEAD", cwd=s["worktree"], check=False) or None
        if s.get("head_sha") and s["gauntlet_head"] and s["gauntlet_head"] != s["head_sha"]:
            print(f"[WARN] le gauntlet a sorti {short(s['gauntlet_head'])}, la forge annonce {short(s['head_sha'])} : "
                  "la branche a bougé pendant le run, relance-le")
    report = read_text(os.path.join(s["gauntlet_out"], "report.md")) or ""
    m = re.search(r"^# Gauntlet PR — `[^`]+` → `([^`]+)`", report, re.M)
    if m and not s.get("base"):
        s["base"] = m.group(1)  # branche sans MR : la base vient de la config, résolue par pr_gauntlet
    s.setdefault("stages", {})["gauntlet"] = {"status": "PASSED", "at": now(), "exit": p.returncode}
    r.save()
    report = os.path.join(s["gauntlet_out"], "report.md")
    print(f"gauntlet : {'vert' if p.returncode == 0 else 'rouge (exit ' + str(p.returncode) + ')'} · rapport {report}")
    print(f"worktree : {s.get('worktree') or 'non conservé (échec avant sa création ?) — voir ' + r.file('gauntlet.log')}")
    cfg = read_text(cfg_path(s["project_root"]))
    if s.get("worktree") and cfg is not None:
        missing = [f for f in untracked_needed(s["project_root"], cfg, copy_patterns(s["project_root"], cfg))
                   if not os.path.exists(os.path.join(s["worktree"], f))]
        s["untracked_missing"] = missing
        r.save()
        for f in missing:
            print(f"[WARN] {f} manque dans le worktree : l'app de QA tournera sans (review.sh preflight l'avait-il signalé ?)")


def cmd_qa(r, args):
    s = r.s
    wt = s.get("worktree")
    if not wt or not os.path.isdir(wt):
        die("pas de worktree : review.sh gauntlet d'abord")
    flows = r.file("maestro")
    if not os.path.isdir(flows) or not any(f.endswith(".yaml") for f in os.listdir(flows)):
        die(f"aucun flow dans {flows}")
    cfg = cfg_path(wt)
    cfg_text = read_text(cfg)
    if cfg_text is None:
        die("config du projet absente dans le worktree : QA impossible")
    app_dir = cfg_value(cfg_text, "app_dir") or "."
    env = dict(os.environ, GAUNTLET_MODE="extend", GAUNTLET_PACKAGE=app_dir.rstrip("/") or ".",
               GAUNTLET_FEATURES_ROOT=os.path.join(s["gauntlet_out"], "features"), GAUNTLET_CFG=cfg,
               GAUNTLET_QA_FLOWS=flows)
    platforms = [x.strip() for x in cfg_value(cfg_text, "qa.platforms").split(",") if x.strip()]
    if "--all-platforms" not in args:
        env["GAUNTLET_SIZE"] = "S"  # une plateforme : qa.platform_s, sinon la première de qa.platforms
        platforms = [cfg_value(cfg_text, "qa.platform_s") or (platforms or [""])[0]]
    if "ios" in platforms:
        env["GAUNTLET_SIM_UDID"] = review_sim(r)
    p = subprocess.run([GAUNTLET, "qa", "review"], cwd=wt, env=env, capture_output=True, text=True)
    shots = os.path.join(s["gauntlet_out"], "features", "review", "qa")
    print((p.stdout + p.stderr)[-3000:])
    print(f"captures : {shots}")
    sys.exit(p.returncode)


def sim_udid(name):
    out = run(["xcrun", "simctl", "list", "devices", "available", "-j"], check=False).stdout or "{}"
    return next((d["udid"] for ds in json.loads(out).get("devices", {}).values() for d in ds
                 if name and name in (d.get("name"), d.get("udid"))), None)


def sim_config(s):
    """ios.simulator_base et ios.simulator, lus d'abord dans le checkout principal : la branche de la MR
    peut être partie avant l'ajout d'une clé, et sa config (celle du worktree) ne l'a pas. Le worktree ne
    sert qu'en dernier recours."""
    roots = [main_checkout(s["project_root"]), s["project_root"], s.get("worktree")]
    texts = [t for t in (read_text(cfg_path(p)) for p in roots if p) if t]
    pick = lambda key: next((v for v in (cfg_value(t, key) for t in texts) if v), "")
    return pick("ios.simulator_base"), pick("ios.simulator")


def review_sims(slug):
    """Les simulateurs de cette revue, quel que soit leur préfixe (modèle cloné ou --like) : {nom: préfixe}."""
    suffix = f" · review-{slug}"
    out = run(["xcrun", "simctl", "list", "devices", "available", "-j"], check=False).stdout or "{}"
    return {d["name"]: d["name"][:-len(suffix)] for ds in json.loads(out).get("devices", {}).values() for d in ds
            if d.get("name", "").endswith(suffix)}


def review_sim(r):
    """Le simulateur iOS de cette revue, « <modèle> · review-<slug> » : jamais ios.simulator, le simulateur
    partagé où vivent l'app staging et ses données (une install de la MR les écrase). Clone de
    ios.simulator_base s'il est configuré, sinon un simulateur neuf du même modèle et du même runtime que
    ios.simulator (sim.sh --like). Supprimé par cleanup."""
    base, shared = sim_config(r.s)
    if not base and not shared:
        die("ni ios.simulator_base ni ios.simulator dans la config : pas de simulateur pour la revue")
    sim_args = ["--base", base] if base else ["--like", shared]
    name = f"review-{r.slug}"
    p = subprocess.run([SIM_SH, *sim_args, "ensure", name], cwd=r.s["project_root"], capture_output=True, text=True)
    udid = (p.stdout.strip().splitlines() or [""])[-1]
    if p.returncode != 0 or not udid:
        die(f"pas de simulateur pour cette revue (sim.sh {' '.join(sim_args)} ensure {name}) :\n{p.stderr.strip()}")
    if udid == sim_udid(shared):
        die(f"sim.sh a rendu le simulateur partagé « {shared} » : QA arrêtée, rien n'est installé")
    r.s["qa_sim"] = {"name": name, "sim_args": sim_args, "udid": udid, "at": now()}
    r.save()
    return udid


def cmd_sim(r, args):
    """L'UDID du simulateur de la revue (créé s'il le faut) : le seul où Maëlle installe ou lance l'app."""
    udid = review_sim(r)
    print(udid)
    print(f"simulateur de la revue : {r.s['qa_sim']['sim_args'][1]} · {r.s['qa_sim']['name']} — "
          "n'installe et ne lance l'app que là ; supprimé par review.sh cleanup", file=sys.stderr)


def remove_review_sims(s):
    """Supprime tous les « <préfixe> · review-<slug> », pas seulement celui de qa_sim : un clone recréé
    sous un autre préfixe (modèle puis --like, ou l'inverse) ne doit pas survivre à la revue."""
    removed, name = [], f"review-{s['slug']}"
    for full, prefix in review_sims(s["slug"]).items():
        p = subprocess.run([SIM_SH, "--base", prefix, "remove", name], cwd=s["project_root"], capture_output=True, text=True)
        if p.returncode != 0:
            print(f"simulateur « {full} » non supprimé : {p.stderr.strip()}")
            continue
        s.setdefault("sims_removed", []).append({"name": name, "prefix": prefix, "removed": now()})
        removed.append(full)
    if removed or not review_sims(s["slug"]):
        s["qa_sim"] = None
    return removed


def package_dir(r, package):
    wt = r.s.get("worktree")
    if not wt or not os.path.isdir(wt):
        die("pas de worktree : review.sh gauntlet d'abord")
    d = os.path.normpath(os.path.join(wt, package))
    if not d.startswith(os.path.normpath(wt)) or not stacklib.is_package(d):
        die(f"{package} n'est pas un package du worktree (aucun marqueur : {', '.join(stacklib.markers())})")
    return wt, d


def run_test_files(r, wt, pkg_dir, targets, log_name):
    """Joue des fichiers de test donnés avec la commande du langage (stack.ini → test_files_cmd, la config du
    projet primant : « fvm flutter test --reporter expanded »)."""
    lang = stacklib.detect(pkg_dir) or "inconnu"
    cmd = stacklib.get("test_files_cmd", pkg_dir).split()
    if not cmd:
        print(f"non applicable à {lang} : pas de test_files_cmd pour ce langage — tests non joués")
        return 127
    # Même PATH que le gauntlet : les exécutables pub (fvm…) d'abord.
    env = dict(os.environ, PATH=os.pathsep.join([os.path.join(HOME, ".pub-cache", "bin"), os.environ.get("PATH", "")]))
    cmd = [*cmd, *targets]
    try:
        p = subprocess.run(cmd, cwd=pkg_dir, capture_output=True, text=True, stdin=subprocess.DEVNULL, env=env)
    except FileNotFoundError:
        print(f"« {cmd[0]} » introuvable : clé test_files_cmd (ou ce qu'elle cite) de feature_pipeline.md, ou SDK absent de ce PATH — tests non joués")
        return 127
    log = r.file(log_name)
    with open(log, "w", encoding="utf-8") as f:
        f.write(p.stdout + p.stderr)
    tail = [l for l in (p.stdout + p.stderr).splitlines() if re.search(r"\+\d+|All tests passed|Some tests failed|\[E\]|FAILED|Error", l)]
    print("\n".join(tail[-25:]))
    print(f"{'vert' if p.returncode == 0 else 'rouge (exit ' + str(p.returncode) + ')'} · log complet : {log}")
    return p.returncode


def cmd_run_tests(r, args):
    """Rejoue des tests EXISTANTS du worktree (ceux qui prouvent un scénario promis par la MR)."""
    if len(args) < 2:
        die("usage : run-tests <slug> <package> <fichier de test>…")
    wt, d = package_dir(r, args[0])
    for t in args[1:]:
        if not os.path.isfile(os.path.join(d, t)):
            die(f"test introuvable dans {args[0]} : {t}")
    sys.exit(run_test_files(r, wt, d, args[1:], f"run_tests_{doc_id(args[0])}.log"))


def cmd_probe(r, args):
    """Joue des tests JETABLES écrits par Maëlle dans <revue>/probes/ : copiés le temps du run dans
    <package>/<probe_dir> du worktree (stack.ini ; test/_review_probe pour Flutter), puis retirés. Le repo n'est jamais modifié."""
    if not args:
        die("usage : probe <slug> <package> [fichiers de probes/…]")
    wt, d = package_dir(r, args[0])
    src = r.file("probes")
    # Un test jetable est un fichier que les globs de test du langage reconnaissent (Flutter : *_test.dart).
    globs = stacklib.get_list("test_globs", d)
    is_test = lambda f: any(fnmatch.fnmatch(f, g) for g in globs if "/" not in g)  # noqa: E731
    files = args[1:] or (sorted(f for f in os.listdir(src) if is_test(f)) if os.path.isdir(src) else [])
    if not files:
        die(f"aucun test jetable dans {src} (fichiers {', '.join(g for g in globs if '/' not in g) or '?'})")
    probe = stacklib.get("probe_dir", d)
    if not probe:
        die(f"non applicable à {stacklib.detect(d) or 'ce langage'} : pas de probe_dir dans stack.ini")
    dest = os.path.join(d, probe)
    shutil.rmtree(dest, ignore_errors=True)
    os.makedirs(dest)
    try:
        for f in files:
            shutil.copy(os.path.join(src, os.path.basename(f)), dest)
        rc = run_test_files(r, wt, d, [probe], f"probe_{doc_id(args[0])}.log")
    finally:
        shutil.rmtree(dest, ignore_errors=True)
    sys.exit(rc)


def safe_tmp(path):
    tmp = os.environ.get("TMPDIR", "/tmp")
    return any(path.startswith(p) for p in (tmp, "/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"))


def remove_worktree(s):
    """Supprime le worktree de la revue ; rm -rf seulement dans le dossier temporaire créé par pr_gauntlet."""
    wt = s.get("worktree")
    if not wt:
        return None
    run(["git", "worktree", "remove", "--force", wt], cwd=s["project_root"], check=False)
    parent = os.path.dirname(wt)
    if os.path.isdir(parent) and safe_tmp(parent):
        shutil.rmtree(parent, ignore_errors=True)
    elif os.path.isdir(parent):
        print(f"{parent} hors du dossier temporaire : non supprimé")
    run(["git", "worktree", "prune"], cwd=s["project_root"], check=False)
    s.setdefault("worktrees_removed", []).append({"path": wt, "at": now()})
    s["worktree"] = None
    return wt


def cmd_cleanup(r, args):
    s = r.s
    wt = remove_worktree(s)
    print(f"worktree supprimé : {wt}" if wt else "aucun worktree à supprimer")
    for sim in remove_review_sims(s):
        print(f"simulateur de la revue supprimé : {sim}")
    s.setdefault("stages", {})["synthesis"] = {"status": "PASSED", "at": now()}
    r.save()
    print(f"conservés : {r.dir} (état, remarques, flows) et {s['gauntlet_out']} (rapport, captures)")


# ---------------------------------------------------------------------------
# Remarques
# ---------------------------------------------------------------------------
REQUIRED = ("severity", "title", "problem")


def cmd_findings(r, args):
    merged, problems, grids, qa = [], [], {}, None
    for role in ROLES:
        f = r.file(f"findings_{role}.json")
        if not os.path.isfile(f):
            continue
        try:
            with open(f, encoding="utf-8") as fh:
                data = json.load(fh)
        except json.JSONDecodeError as e:
            problems.append(f"{role} : JSON invalide ({e})")
            continue
        if data.get("grid"):
            grids[role] = data["grid"]
        if role == "qa":
            qa = {"scenarios": data.get("scenarios") or [], "summary": data.get("summary"), "device": data.get("device")}
        for x in data.get("findings") or []:
            missing = [k for k in REQUIRED if not x.get(k)]
            if x.get("severity") == "to_verify" and not x.get("how"):
                missing.append("how")
            if missing or x.get("severity") not in SEVERITY_ORDER:
                problems.append(f"{role} : remarque « {x.get('title', '?')} » incomplète ({', '.join(missing) or 'severity'})")
                continue
            merged.append({**x, "role": role})
    # Doublons : même fichier, lignes proches, et titre ou problème qui se ressemblent → une seule remarque
    # (la plus grave garde son texte, les autres vont dans `also`). Puis les fusions décidées à la main
    # (review.sh merge), mémorisées par clé et réappliquées à chaque fusion.
    merged.sort(key=lambda x: SEVERITY_ORDER[x["severity"]])
    out = []
    for x in merged:
        twin = next((y for y in out if same_issue(x, y)), None)
        if twin:
            absorb(twin, x)
        else:
            out.append(x)
    for group in r.s.get("merges") or []:
        keys = [list(k) for k in group]
        items = [y for y in out if finding_key(y) in keys or any(finding_key(a) in keys for a in y.get("also") or [])]
        if len(items) > 1:
            items.sort(key=lambda y: SEVERITY_ORDER[y["severity"]])
            for y in items[1:]:
                absorb(items[0], y)
                out.remove(y)
    out.sort(key=lambda x: (SEVERITY_ORDER[x["severity"]], x.get("file") or "~", x.get("line") or 0))
    changed = diff_lines(r)
    # Numéros stables : une remarque garde son F<n> d'une fusion à l'autre (le tri y est accroché) ;
    # une remarque fusionnée laisse un trou, elle ne décale pas les autres.
    ids = r.s.setdefault("finding_ids", {})
    nxt = max([int(v[1:]) for v in ids.values()] + [0]) + 1
    for x in out:
        k = json.dumps(finding_key(x), ensure_ascii=False)
        if k not in ids:
            ids[k] = f"F{nxt}"
            nxt += 1
        x["id"] = ids[k]
    r.save()
    for x in out:
        if x.get("file") and x.get("line"):
            x["snippet"] = (diff_snippet(r, x["file"], int(x["line"]))
                            or snippet(r, x["file"], int(x["line"]), changed.get(x["file"], set())))
        x.setdefault("comment", f"{x['problem']}" + (f"\n\nSuggestion : {x['suggestion']}" if x.get("suggestion") else ""))
    result = {"findings": out, "grids": grids, "qa": qa, "problems": problems, "at": now()}
    with open(r.file("findings.json"), "w", encoding="utf-8") as fh:
        json.dump(result, fh, ensure_ascii=False, indent=2)
    counts = {k: sum(1 for x in out if x["severity"] == k) for k in SEVERITY_ORDER}
    print(f"{len(out)} remarques : {counts['critical']} critiques, {counts['suggestion']} suggestions, {counts['question']} questions"
          + (f", {counts['to_verify']} à vérifier (à prouver avant le tri, jamais postées telles quelles)" if counts["to_verify"] else ""))
    for p in problems:
        print(f"[WARN] {p}")


SNIPPET_RADIUS = 7


def file_at_head(r, path):
    """Le fichier tel que la MR le laisse : dans le worktree s'il existe encore, sinon via git show."""
    s = r.s
    wt = s.get("worktree")
    if wt and os.path.isfile(os.path.join(wt, path)):
        return read_text(os.path.join(wt, path))
    for ref in (f"{s['remote']}/{s['source']}", s["source"]):
        p = subprocess.run(["git", "show", f"{ref}:{path}"], cwd=s["project_root"], capture_output=True, text=True)
        if p.returncode == 0:
            return p.stdout
    return None


def snippet(r, path, line, changed):
    """Les lignes autour de la remarque, avec celles que la MR a ajoutées ou modifiées."""
    text = file_at_head(r, path)
    if text is None:
        return None
    lines = text.splitlines()
    start = max(1, line - SNIPPET_RADIUS)
    end = min(len(lines), line + SNIPPET_RADIUS)
    return {"start": start, "lines": [l[:240] for l in lines[start - 1:end]],
            "changed": sorted(n for n in changed if start <= n <= end), "target": line}


def parse_context(text):
    """context.md en sections « ## Titre » : objectif, résumé, ce qui existait, ce qui est promis."""
    out, cur = {}, None
    for line in (text or "").splitlines():
        m = re.match(r"^##\s+(.*)$", line)
        if m:
            cur = m.group(1).strip().lower()
            out[cur] = []
        elif cur:
            out[cur].append(line)
    pick = lambda *names: next(("\n".join(v).strip() for k, v in out.items() if any(n in k for n in names)), None)
    return {"why": pick("pourquoi", "objectif"), "what": pick("ce que fait", "résumé", "resume"),
            "delta": pick("existait"), "visible": pick("visible", "promet"), "neighbor": pick("voisin")}


def finding_key(x):
    return [x.get("file"), x.get("line"), (x.get("title") or "").strip().lower()]


def similar(a, b, threshold=0.55):
    a, b = (a or "").lower(), (b or "").lower()
    return bool(a and b) and difflib.SequenceMatcher(None, a, b).ratio() >= threshold


def same_issue(x, y):
    if x.get("file") != y.get("file"):
        return False
    lx, ly = x.get("line"), y.get("line")
    near = (lx is None and ly is None) or (lx is not None and ly is not None and abs(int(lx) - int(ly)) <= 3)
    if not near:
        return False
    return (x["title"].strip().lower() == y["title"].strip().lower() or similar(x["title"], y["title"])
            or similar(x.get("problem"), y.get("problem"), 0.6))


def absorb(primary, other):
    """`other` est le même problème que `primary` : il disparaît de la liste, son point de vue reste lisible."""
    roles = set(primary["role"].split("+")) | set(other["role"].split("+"))
    primary["role"] = "+".join(r for r in ("archi", "code", "qa") if r in roles)
    also = primary.setdefault("also", [])
    also.append({k: other.get(k) for k in ("role", "severity", "title", "file", "line", "problem", "evidence", "suggestion")})
    also.extend(other.get("also") or [])
    if other.get("evidence") and other["evidence"] not in (primary.get("evidence") or ""):
        primary["evidence"] = (primary.get("evidence") or "") + ("\n" if primary.get("evidence") else "") + other["evidence"]


def cmd_merge(r, args):
    """Fusionne des remarques que seul le sens rapproche : review.sh merge <slug> F2 F3 [F4…]. La première
    (la plus grave) reste ; le tri déjà fait sur les autres est retiré."""
    if len(args) < 2:
        die("usage : merge <slug> F<n> F<m> [F<k>…]")
    f = load_findings(r)
    by_id = {x["id"]: x for x in f["findings"]}
    missing = [i for i in args if i not in by_id]
    if missing:
        die(f"remarques inconnues : {', '.join(missing)}")
    group = [finding_key(by_id[i]) for i in args]
    r.s.setdefault("merges", []).append(group)
    triage = r.s.get("triage") or {}
    dropped = [i for i in args[1:] if triage.pop(i, None)]
    r.save()
    cmd_findings(r, [])
    if dropped:
        print(f"tri retiré sur {', '.join(dropped)} (fusionnées) : seul le tri de la remarque restante compte")


def load_findings(r):
    try:
        with open(r.file("findings.json"), encoding="utf-8") as fh:
            return json.load(fh)
    except OSError:
        return {"findings": [], "grids": {}, "qa": None, "problems": []}


# ---------------------------------------------------------------------------
# Cockpit
# ---------------------------------------------------------------------------
VOICE_FILE = os.path.join(HOME, ".claude", "skills", "ecrire-linkedin", "voix.md")
VOICE_REVIEW = os.path.join(HOME, ".claude", "pipeline", "review", "voix_revue.md")


def voice_text():
    """Ma voix pour un commentaire de MR : voix_revue.md, plus les « Règles de style » de voix.md (source unique)."""
    review = read_text(VOICE_REVIEW) or ""
    voix = read_text(VOICE_FILE) or ""
    m = re.search(r"^## Règles de style\n(.*?)(?=^## |\Z)", voix, re.M | re.S)
    rules = m.group(1).strip() if m else ""
    return (review + ("\n\n## Règles de style (voix.md)\n" + rules if rules else "")).strip() or None


# Vérification mécanique d'un commentaire (même esprit que skills/ecrire-linkedin/verifier.py, adapté à la revue)
CHECK_ERRORS = [
    (r"—|–", "tiret cadratin ou demi-cadratin"), (r"’", "apostrophe typographique"), (r"…", "points de suspension en un caractère"),
    (r"[→←⇒➜➡•▸►▪◦✓✔]", "symbole non tapé au clavier"),
    (r"c'est un peu (le|la|les|comme)\b|c'est comme\b|le problème n'est pas|ce qui fait la différence|\blevier\b|\bcrucial|"
     r"game changer|changer la donne|\bau final\b|\bfinalement\b|\ben réalité\b|\bessentiel|\bfondamental", "tournure IA"),
    (r"\bnous\b|\bnotre\b", "« nous » (écris en ton nom)"),
    (r"super travail|petite remarque|n'hésite pas|beau travail|bravo", "formule creuse"),
    (r"coder avec ses pieds|branquignol|\brelou\b|c'est quoi ce délire|t'as cru|on se calme|faire joujou|pignouf|mdr", "pique hors revue (voix_revue.md)"),
]


def comment_issues(text):
    low = (text or "").lower()
    return [label for rx, label in CHECK_ERRORS if re.search(rx, low)]


def cmd_check_comments(r, args):
    f = load_findings(r)
    triage = r.s.get("triage") or {}
    bad = 0
    for x in f["findings"]:
        t = triage.get(x["id"])
        if not t or t["decision"] != "comment":
            continue
        issues = comment_issues(t.get("text"))
        if issues:
            bad += 1
            print(f"{x['id']} : {', '.join(issues)}")
    print("commentaires conformes à ta voix" if not bad else f"{bad} commentaire(s) à corriger avant de les montrer")
    sys.exit(1 if bad else 0)


def cmd_cockpit_push(r, args):
    if not args:
        die("usage : cockpit-push <slug> <dossier> [--versions id=v,…]")
    out_dir = os.path.abspath(args[0])
    os.makedirs(out_dir, exist_ok=True)
    versions = {}
    if "--versions" in args:
        for pair in filter(None, (x.strip() for x in args[args.index("--versions") + 1].split(","))):
            k, _, v = pair.partition("=")
            versions[k.strip().replace("@", "~")] = int(v)
    s, f = r.s, load_findings(r)
    n = next_step(s)
    doc = {
        "kind": "review", "project": s["project"], "slug": r.slug, "key": s["key"], "number": s.get("number"),
        "title": s.get("title") or s.get("source"), "author": s.get("author"), "url": s.get("url"),
        "source": s.get("source"), "base": s.get("base"), "labels": s.get("labels") or [],
        "step": {"step": n["step"], "title": n["title"], "key": n["key"]},
        "waiting": (s.get("cockpit") or {}).get("waiting"),
        "ask": (s.get("cockpit") or {}).get("ask") if (s.get("cockpit") or {}).get("waiting") else None,
        "agents": {k: {"status": v.get("status"), "summary": v.get("summary")} for k, v in (s.get("agents") or {}).items()},
        "briefing_md": read_text(r.file("briefing.md"), 60_000),
        "context": parse_context(read_text(r.file("context.md"))),
        "description_md": (s.get("description") or "")[:20_000],
        "gauntlet_md": read_text(os.path.join(s["gauntlet_out"], "report.md"), 60_000),
        "findings": f.get("findings") or [], "grids": f.get("grids") or {}, "qa": f.get("qa"),
        "triage": s.get("triage") or {}, "posted": s.get("posted") or [],
        "preflight": s.get("preflight"),
        "voice": voice_text(),
        "updated_at": now(),
    }
    fp = os.path.join(out_dir, "review.json")
    with open(fp, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, ensure_ascii=False)
    w = {"op": "set", "collection": "reviews", "doc_id": s["key"], "file_path": fp}
    if s["key"] in versions:
        w["if_version"] = versions[s["key"]]
    cockpit = s.get("cockpit") or {}
    done = stage_done(s, "synthesis")
    verdict = None
    m = re.search(r"### Verdict\s*\n+(.+)", read_text(r.file("synthesis.md")) or "")
    if m:
        verdict = m.group(1).strip().strip("_")[:160]
    posted = len(s.get("posted") or [])
    index = {"kind": "review", "key": s["key"], "project": s["project"], "title": doc["title"],
             "number": s.get("number"), "url": None if cockpit.get("deleted") else cockpit.get("url"),
             "page_deleted": bool(cockpit.get("deleted")), "mr_url": s.get("url"),
             "step": doc["step"], "waiting": None if done else doc["waiting"], "done": done,
             "done_at": (s.get("stages") or {}).get("synthesis", {}).get("at") if done else None,
             "outcome": " · ".join(x for x in (verdict, f"{posted} commentaire{'s' if posted > 1 else ''} publié{'s' if posted > 1 else ''}") if x) if done else None,
             "updated_at": now()}
    ip = os.path.join(out_dir, "index.json")
    with open(ip, "w", encoding="utf-8") as fh:
        json.dump(index, fh, ensure_ascii=False)
    hub = {"op": "set", "collection": "index", "doc_id": s["key"], "file_path": ip}
    if "--hub-version" in args:
        hub["if_version"] = int(args[args.index("--hub-version") + 1])
    manifest = {"key": s["key"], "page": cockpit.get("url"), "writes": [w], "hub_writes": [hub]}
    print(json.dumps(manifest, ensure_ascii=False, indent=2))


def cmd_triage_pull(r, args):
    """Le tri fait dans le cockpit (reviews/<clé>/triage/<id>) → review.json et comments.md."""
    if not args:
        die("usage : triage-pull <slug> <dossier lu par ArtifactData out_dir>")
    base = os.path.abspath(args[0])
    # ArtifactData out_dir range les documents sous <dossier>/reviews/<clé>/triage/ ; on accepte aussi ce
    # dossier lui-même. Rien de trouvé n'est JAMAIS « rien n'a été trié » : c'est une lecture ratée.
    candidates = [os.path.join(base, "reviews", r.s["key"], "triage"), base]
    candidates += [d for d, _, fs in os.walk(base) if d.endswith(os.path.join(r.s["key"], "triage"))]
    tdir = next((d for d in candidates if os.path.isdir(d) and any(x.endswith(".json") for x in os.listdir(d))), None)
    if not tdir:
        die(f"aucun document de tri lu dans {base}. Relis-le : ArtifactData list, collection "
            f"reviews/{r.s['key']}/triage, out_dir = {base} ; puis relance. Ne repose PAS le tri à Thibault.")
    f = load_findings(r)
    by_id = {x["id"]: x for x in f["findings"]}
    triage = r.s.setdefault("triage", {})
    for fn in sorted(os.listdir(tdir)) if os.path.isdir(tdir) else []:
        if not fn.endswith(".json"):
            continue
        with open(os.path.join(tdir, fn), encoding="utf-8") as fh:
            t = json.load(fh)
        fid = t.get("id") or fn[:-5]
        if fid not in by_id or t.get("decision") not in ("comment", "skip"):
            continue
        triage[fid] = {"decision": t["decision"], "text": (t.get("text") or "").strip() or by_id[fid].get("comment"),
                       "reason": t.get("reason"), "at": t.get("saved_at") or now()}
    if all(x["id"] in triage for x in f["findings"]):
        r.s.setdefault("stages", {})["triage"] = {"status": "PASSED", "at": now()}
    r.save()
    write_comments(r, f, triage)


def write_comments(r, f, triage):
    lines, todo = ["# Commentaires à publier — validation de Thibault requise avant tout envoi", ""], []
    for x in f["findings"]:
        t = triage.get(x["id"])
        if not t or t["decision"] != "comment" or x["severity"] == "to_verify":
            continue
        where = f"{x['file']}:{x['line']}" if x.get("file") and x.get("line") else (x.get("file") or "commentaire général")
        lines += [f"## {x['id']} · {where}", "", t["text"], ""]
        todo.append(x["id"])
    skipped = [x["id"] for x in f["findings"] if (triage.get(x["id"]) or {}).get("decision") == "skip"]
    pending = [x["id"] for x in f["findings"] if x["id"] not in triage]
    with open(r.file("comments.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))
    unproven = [x["id"] for x in f["findings"] if x["severity"] == "to_verify"
                and (triage.get(x["id"]) or {}).get("decision") == "comment"]
    print(f"à commenter : {', '.join(todo) or 'aucun'} · écartées : {', '.join(skipped) or 'aucune'}"
          + (f" · NON TRIÉES : {', '.join(pending)}" if pending else "")
          + (f" · À VÉRIFIER, non postées : {', '.join(unproven)} (prouve-les d'abord : Maëlle ou une commande)" if unproven else ""))
    print(f"texte exact : {r.file('comments.md')}")


# ---------------------------------------------------------------------------
# Publication
# ---------------------------------------------------------------------------
def diff_range(r, head_sha=None):
    """(dossier où lancer git, merge-base, tête de la MR) : le worktree s'il existe, sinon le repo du projet.
    Avec `head_sha` (la tête relue sur la forge, présente localement) : ce commit, dans le repo du projet, et la
    base des diff_refs de la forge quand elle est là (c'est contre elle que la forge place un commentaire)."""
    s = r.s
    if head_sha:
        cwd = s["project_root"]
        base_sha = (s.get("diff_refs") or {}).get("base_sha")
        if (s.get("diff_refs") or {}).get("head_sha") == head_sha and has_commit(cwd, base_sha):
            return cwd, base_sha, head_sha
        for ref in ((f"{s['remote']}/{s['base']}", s["base"]) if s.get("base") else ()):
            mb = git("merge-base", head_sha, ref, cwd=cwd, check=False)
            if mb:
                return cwd, mb, head_sha
        return cwd, "", head_sha
    wt = s.get("worktree")
    base = s.get("base")
    cwd = wt if wt and os.path.isdir(wt) else s["project_root"]
    head = "HEAD" if cwd == wt else f"{s['remote']}/{s['source']}"
    if cwd != wt and not git("rev-parse", "-q", "--verify", head, cwd=cwd, check=False):
        head = s["source"]  # branche locale seulement
    mb = ""
    for ref in ((f"{s['remote']}/{base}", base) if base else ()):
        mb = git("merge-base", head, ref, cwd=cwd, check=False)
        if mb:
            break
    return cwd, mb, head


def diff_snippet(r, path, line, radius=None):
    """L'extrait du diff autour de la remarque : contexte, lignes SUPPRIMÉES et ajoutées par la MR, avec leurs
    numéros (ancien / nouveau). None si la ligne visée n'est pas dans un hunk (le code autour n'a pas bougé)."""
    radius = radius or SNIPPET_RADIUS
    cwd, mb, head = diff_range(r)
    if not mb:
        return None
    out = git("diff", f"-U{radius}", mb, head, "--", path, cwd=cwd, check=False)
    hunks, cur, o, n = [], None, 0, 0
    for l in out.splitlines():
        m = re.match(r"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@", l)
        if m:
            o, n = int(m.group(1)), int(m.group(2))
            cur = []
            hunks.append(cur)
            continue
        if cur is None or l.startswith("\\"):
            continue
        if l.startswith("+"):
            cur.append({"o": None, "n": n, "k": "+", "t": l[1:][:240]}); n += 1
        elif l.startswith("-"):
            cur.append({"o": o, "n": None, "k": "-", "t": l[1:][:240]}); o += 1
        else:
            cur.append({"o": o, "n": n, "k": " ", "t": l[1:][:240]}); o += 1; n += 1
    for h in hunks:
        news = [x["n"] for x in h if x["n"] is not None]
        if news and min(news) <= line <= max(news):
            # fenêtre de `radius` lignes de la nouvelle version autour de la cible, suppressions comprises
            keep = [x for x in h if x["n"] is None or abs(x["n"] - line) <= radius]
            # une suppression n'est gardée que si elle tombe entre deux lignes gardées
            idx = [i for i, x in enumerate(h) if x in keep and x["n"] is not None]
            lo, hi = (min(idx), max(idx)) if idx else (0, len(h) - 1)
            rows = [x for i, x in enumerate(h) if lo <= i <= hi]
            return {"rows": rows, "target": line}
    return None


def diff_lines(r, head_sha=None):
    """Lignes ajoutées ou modifiées par la MR, par fichier (côté nouvelle version) : où un commentaire en ligne est accepté."""
    cwd, mb, head = diff_range(r, head_sha)
    if not mb:
        return {}
    out, cur, ln = {}, None, 0
    for line in git("diff", "-U0", mb, head, cwd=cwd, check=False).splitlines():
        if line.startswith("+++ "):
            cur = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@"):
            m = re.search(r"\+(\d+)(?:,(\d+))?", line)
            ln = int(m.group(1))
            count = int(m.group(2) or 1)
            if cur:
                out.setdefault(cur, set()).update(range(ln, ln + count))
    return out


def relocate(r, x, head):
    """(ligne dans `head`, tête relue, motif) pour la remarque `x`, écrite sur la tête qu'a relue son agent.
    Ligne None : elle a changé (ou disparu) entre la tête relue et `head`, ou la tête relue est introuvable."""
    s, line = r.s, int(x["line"])
    seen = reviewed_head(s, x.get("role"))
    if not head or not seen or seen == head:
        return line, seen, None
    if not ensure_commit(s, seen):
        return None, seen, f"tête relue {short(seen)} introuvable localement"
    new = map_line(s["project_root"], seen, head, x["file"], line)
    return new, seen, (None if new is not None else f"ligne {line} modifiée entre {short(seen)} et {short(head)}")


def post_calls(r):
    """Les appels de publication, calculés sur la tête de la MR telle que la forge l'annonce MAINTENANT : diff_refs
    relus, lignes des remarques recalées de la tête relue par l'agent vers cette tête, en ligne seulement si la ligne
    recalée est dans le diff de cette tête."""
    s, f = r.s, load_findings(r)
    triage = s.get("triage") or {}
    head = refresh_refs(r) or s.get("head_sha")
    if head and not ensure_commit(s, head):
        die(f"tête de la MR {short(head)} introuvable localement, même après fetch : rien ne peut être placé en ligne")
    in_diff = diff_lines(r, head)
    done = {p["id"] for p in s.get("posted") or []}
    calls = []
    for x in f["findings"]:
        t = triage.get(x["id"])
        if not t or t["decision"] != "comment" or x["id"] in done:
            continue
        if x["severity"] == "to_verify":   # non prouvée : jamais postée, même cochée « commenter »
            continue
        body = t["text"]
        line, seen, why = (relocate(r, x, head) if x.get("file") and x.get("line") else (None, None, None))
        inline = bool(line) and line in in_diff.get(x["file"], set())
        if line:
            where = f"`{x['file']}:{line}` — "
        elif x.get("file") and x.get("line"):
            where = f"`{x['file']}:{x['line']}` (au commit {short(seen)}) — "
        else:
            where = f"`{x['file']}` — " if x.get("file") else ""
        moved = {"from": int(x["line"]), "to": line, "seen": seen, "why": why} \
            if x.get("line") and (why or (line and line != int(x["line"]))) else None
        if s["kind"] == "gitlab":
            if inline:
                refs = s.get("diff_refs") or {}
                # Corps JSON sur stdin : glab >= 1.126 refuse les champs position[...] en -f.
                payload = {"body": body, "position": {
                    "position_type": "text", "base_sha": refs.get("base_sha"), "start_sha": refs.get("start_sha"),
                    "head_sha": refs.get("head_sha"), "new_path": x["file"], "old_path": x["file"],
                    "new_line": line}}
                cmd = ["glab", "api", "--method", "POST", f"projects/:id/merge_requests/{s['number']}/discussions",
                       "-H", "Content-Type: application/json", "--input", "-"]
                calls.append({"id": x["id"], "inline": True, "cmd": cmd, "line": line, "head": head, "moved": moved,
                              "stdin": json.dumps(payload, ensure_ascii=False)})
                continue
            cmd = ["glab", "mr", "note", str(s["number"]), "-m", where + body]
        elif s["kind"] == "github":
            if inline:
                cmd = ["gh", "api", "--method", "POST", f"repos/{{owner}}/{{repo}}/pulls/{s['number']}/comments",
                       "-f", f"body={body}", "-f", f"commit_id={head}", "-f", f"path={x['file']}",
                       "-F", f"line={line}", "-f", "side=RIGHT"]
            else:
                cmd = ["gh", "pr", "comment", str(s["number"]), "--body", where + body]
        else:
            continue
        calls.append({"id": x["id"], "inline": inline, "cmd": cmd, "line": line, "head": head, "moved": moved})
    return calls


def cmd_post(r, args):
    s = r.s
    if s["kind"] not in ("gitlab", "github"):
        die("revue d'une branche sans MR/PR : rien à publier (les remarques sont dans la synthèse)")
    calls = post_calls(r)
    if not calls:
        print("rien à publier (aucune remarque retenue, ou déjà publiées)")
        return
    if "--go" not in args:
        print("APERÇU — rien n'est envoyé. Montre ce texte à Thibault ; --go seulement après son « go » explicite.")
        head = next((c["head"] for c in calls if c.get("head")), None)
        if head:
            print(f"tête de la MR (relue sur la forge) : {head}")
        warn_moved(s)
        for c in calls:
            print(f"\n{c['id']} ({'en ligne' if c['inline'] else 'commentaire général'}"
                  + (f", ligne {c['line']}" if c.get("line") else "") + ") :")
            mv = c.get("moved")
            if mv and mv.get("to"):
                print(f"  recalée : ligne {mv['from']} relue sur {short(mv['seen'])} → ligne {mv['to']} sur {short(c['head'])}"
                      " (les numéros cités dans le texte ne sont pas recalés : relis-le)")
            elif mv:
                print(f"  non recalable ({mv['why']}) : part en commentaire général, citée au commit relu")
            print("  " + " ".join(json.dumps(a, ensure_ascii=False) if " " in a or "\n" in a else a for a in c["cmd"]))
            if c.get("stdin"):
                print("  stdin : " + c["stdin"])
        return
    failed = []
    for c in calls:
        p = subprocess.run(c["cmd"], cwd=s["project_root"], capture_output=True, text=True, input=c.get("stdin"))
        if p.returncode == 0:
            s.setdefault("posted", []).append({"id": c["id"], "inline": c["inline"], "at": now(),
                                               "line": c.get("line"), "head_sha": c.get("head")})
            r.save()
            print(f"{c['id']} : publié")
        else:
            failed.append(c["id"])
            print(f"{c['id']} : ÉCHEC — {(p.stderr or p.stdout).strip()[:300]}")
    if not failed:
        s.setdefault("stages", {})["posted"] = {"status": "PASSED", "at": now()}
        r.save()
    sys.exit(1 if failed else 0)


# ---------------------------------------------------------------------------
# Préflight : tout ce qui empêcherait une partie de la revue, vérifié et tranché AVANT le gauntlet
# ---------------------------------------------------------------------------
PLACEHOLDER = re.compile(r"com\.example|\{[^}]*\}|<[^>]+>|TODO|à renseigner", re.I)


def cfg_value(text, key):
    for block in re.findall(r"```ini\n(.*?)```", text or "", re.S):
        for line in block.splitlines():
            m = re.match(rf"\s*{re.escape(key)}\s*=\s*(.*?)\s*$", line)
            if m:
                return m.group(1)
    return ""


def find_graph(root):
    if os.path.isfile(os.path.join(root, "graphify-out", "graph.json")):
        return os.path.join(root, "graphify-out", "graph.json")
    for d in sorted(os.listdir(root)):
        g = os.path.join(root, d, "graphify-out", "graph.json")
        if os.path.isfile(g):
            return g
    return None


def glob_match(path, pat):
    """Un glob de worktree.copy_untracked (syntaxe git, « **/ » = n'importe quel dossier) contre un chemin."""
    if pat.startswith("**/"):
        return fnmatch.fnmatch(path, pat[3:]) or fnmatch.fnmatch(path, "*/" + pat[3:])
    return fnmatch.fnmatch(path, pat)


def copy_patterns(root, cfg_text):
    """Ce que le worktree de revue reçoit du checkout principal : worktree.copy_untracked, puis pr.copy_untracked."""
    pats = run(["bash", WORKTREE_UNTRACKED, "--patterns", root], check=False).stdout.split()
    return pats + [p.strip() for p in cfg_value(cfg_text, "pr.copy_untracked").split(",") if p.strip()]


def untracked_needed(root, cfg_text, pats):
    """Fichiers ignorés par git dont l'app de QA a besoin, en chemins relatifs à la racine (jamais leur contenu) :
    untracked.required de la config, plus chaque fichier qu'un .gitignore du repo nomme exactement (chemin
    ancré, sans joker), qui correspond à la liste copiée et porte le nom d'un flavor des commandes de build
    QA (`<app>/assets/.env.staging` pour --flavor staging). Un tel fichier est souvent chargé en optionnel :
    s'il manque, rien ne casse au build, l'app tourne sans config."""
    need = {p.strip().lstrip("/") for p in cfg_value(cfg_text, "untracked.required").split(",") if p.strip()}
    builds = " ".join(cfg_value(cfg_text, f"{pf}.build") for pf in ("ios", "android"))
    flavors = set(re.findall(r"--flavor[= ]([A-Za-z0-9_-]+)", builds))
    for gi in git("ls-files", "--", ":(glob)**/.gitignore", cwd=root, check=False).splitlines() if flavors else []:
        for line in (read_text(os.path.join(root, gi)) or "").splitlines():
            e = line.strip()
            if not e or e[0] in "#!" or e.endswith("/") or "/" not in e or re.search(r"[*?\[\\]", e):
                continue
            rel = os.path.normpath(os.path.join(os.path.dirname(gi), e.lstrip("/")))
            if any(f in os.path.basename(rel) for f in flavors) and any(glob_match(rel, p) for p in pats):
                need.add(rel)
    tracked = set(git("ls-files", "--", *need, cwd=root, check=False).splitlines()) if need else set()
    return sorted(need - tracked)


def stray_rules(root):
    """Règles projet posées sous un sous-dossier (.claude/rules/ de l'app) au lieu de la racine du repo :
    le pipeline ne les y lit pas."""
    found = []
    for dirpath, dirs, files in os.walk(root):
        depth = os.path.relpath(dirpath, root).count(os.sep)
        dirs[:] = [] if depth >= 3 else [d for d in dirs if d not in (".git", "build", "node_modules", "Pods", ".dart_tool", "worktrees")]
        if dirpath.endswith(os.path.join(".claude", "rules")) and dirpath != os.path.join(root, ".claude", "rules"):
            found += [os.path.relpath(os.path.join(dirpath, f), root) for f in files if f in ("feature_pipeline.md", "pr_rules.md")]
    return sorted(found)


def cmd_preflight(r, args):
    s, root = r.s, r.s["project_root"]
    items = []
    add = lambda id_, area, status, detail, fix=None: items.append(
        {"id": id_, "area": area, "status": status, "detail": detail, "fix": fix})
    print(f"racine du repo : {root}" + (f" (lancé depuis {s['launched_from']})" if s.get("launched_from") not in (None, root) else ""))
    cfg_file = cfg_path(root)
    cfg = read_text(cfg_file)
    stray = stray_rules(root)
    for f in stray:
        if not os.path.isfile(os.path.join(root, ".claude", "rules", os.path.basename(f))):
            add(f"rules:{f}", "projet", "block", f"{f} est sous un sous-dossier : le pipeline ne lit que "
                f"{os.path.join(root, '.claude', 'rules')}/, cette règle serait ignorée",
                f"mv {os.path.join(root, f)} {os.path.join(root, '.claude', 'rules')}/ puis review.sh preflight")
    if cfg is None and not stray:
        add("config", "projet", "warn", "pas de .claude/pipeline/feature_pipeline.md : le gauntlet prend le template générique "
            "(pas de QA device, seuils par défaut)", "/feature init dans le projet")
    if cfg is not None and not os.path.isfile(os.path.join(root, ".claude", "rules", "pr_rules.md")) and not stray:
        add("rules:pr_rules", "projet", "warn", "pas de .claude/rules/pr_rules.md : les relecteurs n'appliquent que la grille partagée")
    # Fichiers ignorés par git dont le build a besoin : le worktree ne les a que si le checkout principal les a
    # et que la liste copiée les couvre (pr_gauntlet.sh → worktree_untracked.sh). Noms seulement, jamais de valeur.
    if cfg is not None:
        pats = copy_patterns(root, cfg)
        for rel in untracked_needed(root, cfg, pats):
            if not os.path.exists(os.path.join(root, rel)):
                add(f"untracked:{rel}", "worktree", "block", f"{rel} manque au checkout principal : ignoré par git, l'app de "
                    "QA en a besoin et ne le signale pas (chargé en optionnel, elle tournerait sans config)",
                    "le récupérer depuis le coffre de secrets de l'équipe dans le checkout principal, puis review.sh preflight")
            elif not any(glob_match(rel, p) for p in pats):
                add(f"untracked:{rel}", "worktree", "block", f"{rel} ne sera pas copié dans le worktree de revue "
                    "(hors de worktree.copy_untracked et de pr.copy_untracked)", "ajouter son chemin à pr.copy_untracked")
    # Outillage : le doctor du gauntlet (SDK épinglé, outils Dart du gauntlet, linter, maestro, plateformes QA)
    if cfg is not None:
        p = subprocess.run([GAUNTLET, "doctor"], cwd=root, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=600)
        section = "outils"
        for line in re.sub(r"\x1b\[[0-9;]*m", "", p.stdout + p.stderr).splitlines():
            m = re.match(r"\s*== (.+?) ==", line)
            if m:
                section = m.group(1)
                continue
            m = re.match(r"\[(FAIL|WARN)\]\s+(.*)", line)
            if not m or section == "résumé":
                continue
            area = "qa" if section.startswith("plateformes") else "outillage"
            label = m.group(2)
            if re.search(r"create_feature_rules|brick|mason|package_path", label) or ("mutation_test" in label and "--mutation" not in args):
                continue  # utiles à /feature, pas à une revue
            fix = label.split(" — ", 1)[1] if " — " in label else None
            add(f"doctor:{len(items)}", area, "block" if m.group(1) == "FAIL" else "warn", label, fix)
    # QA : appIds réels, compte de test référencé (le doctor ne voit pas le compte)
    if cfg is not None:
        platforms = [x.strip() for x in cfg_value(cfg, "qa.platforms").split(",") if x.strip()]
        if not platforms:
            add("qa:platforms", "qa", "block", "qa.platforms vide : pas de QA sur device")
        for pf in platforms:
            v = cfg_value(cfg, f"{pf}.app_id")
            if (not v or PLACEHOLDER.search(v)) and not any(f"{pf}.app_id" in i["detail"] for i in items):
                add(f"qa:{pf}.app_id", "qa", "block", f"{pf}.app_id = « {v or 'vide'} » : valeur de template")
        notes = cfg.split("## Notes pour les agents", 1)[-1] if "## Notes pour les agents" in cfg else ""
        acct = next((l for l in notes.splitlines() if re.search(r"compte de test", l, re.I)), "")
        if not acct or PLACEHOLDER.search(acct):
            add("qa:account", "qa", "warn", "compte de test QA non référencé dans « Notes pour les agents » : "
                "scénarios connectés impossibles sur device")
    # Graphe graphify : sans lui, pas d'impact calculé ni d'ordre de lecture
    if not find_graph(root):
        add("graphify", "graphe", "warn", "pas de graphe graphify dans le projet : pas d'impact hors package calculé "
            "ni d'ordre de lecture (Alice lira les consommateurs à la main)", "/graphify sur le projet")
    # Publication : l'outil de la forge doit être authentifié, sinon on le découvre à l'étape 7
    tool = {"gitlab": ["glab", "auth", "status"], "github": ["gh", "auth", "status"]}.get(s["kind"])
    if tool:
        ok = shutil.which(tool[0]) and subprocess.run(tool, cwd=root, capture_output=True).returncode == 0
        if not ok:
            add("forge:auth", "publication", "block", f"{tool[0]} non authentifié : les commentaires ne pourront pas être publiés",
                f"{tool[0]} auth login")
    s["preflight"] = {"at": now(), "items": items, "decisions": (s.get("preflight") or {}).get("decisions", {})}
    r.save()
    with open(r.file("preflight.json"), "w", encoding="utf-8") as f:
        json.dump(s["preflight"], f, ensure_ascii=False, indent=2)
    if not items:
        print("préflight : tout est prêt (outillage, QA, graphe, publication)")
        return
    by = {}
    for it in items:
        by.setdefault(it["area"], []).append(it)
    for area, its in by.items():
        print(f"\n{area} :")
        for it in its:
            print(f"  [{it['status'].upper()}] {it['id']} — {it['detail']}" + (f"  → {it['fix']}" if it.get("fix") else ""))
    print(f"\n{sum(1 for i in items if i['status'] == 'block')} bloquants, {sum(1 for i in items if i['status'] == 'warn')} avertissements"
          " — à trancher avec Thibault avant le gauntlet (étape 1)")


def cmd_decide(r, args):
    """Trace la décision de Thibault sur un domaine du préflight (qa, graphe, outillage, publication, projet)."""
    if len(args) < 2:
        die("usage : decide <slug> <domaine> \"<décision>\"")
    pf = r.s.setdefault("preflight", {"items": []})
    pf.setdefault("decisions", {})[args[0]] = {"decision": args[1], "at": now()}
    r.save()
    print(f"décision {args[0]} : {args[1]}")


def preflight_open(s):
    pf = s.get("preflight") or {}
    areas = {i["area"] for i in pf.get("items") or []}
    return sorted(areas - set((pf.get("decisions") or {}).keys()))




COCKPIT_SRC = os.path.join(HOME, ".claude", "scripts", "cockpit", "cockpit.html")


def write_page(dest_dir, title):
    """Copie de la page du cockpit pour UN élément, avec son propre titre (la galerie les distingue)."""
    html = read_text(COCKPIT_SRC)
    if html is None:
        die(f"page source introuvable : {COCKPIT_SRC}")
    os.makedirs(dest_dir, exist_ok=True)
    safe = re.sub(r"[<>&]", "", title)
    html = re.sub(r"<title>.*?</title>", f'<title>{safe}</title>\n<meta name="cockpit-role" content="item">', html, count=1)
    path = os.path.join(os.path.abspath(dest_dir), "cockpit-" + re.sub(r"[^A-Za-z0-9_.-]", "-", title) + ".html")
    with open(path, "w", encoding="utf-8") as f:
        f.write(html)
    print(path)


def cmd_cockpit_page(r, args):
    if not args:
        die("usage : cockpit-page <slug> <dossier>  (puis Artifact publish de ce fichier, capabilities db + comments + sample)")
    num = r.s.get("number")
    write_page(args[0], f"Revue {'!' + num if num else r.slug} {r.s['project']}")


COMMANDS = {
    "next": cmd_next, "status": cmd_status, "pass": cmd_pass, "say": cmd_say, "agent": cmd_agent,
    "gauntlet": cmd_gauntlet, "qa": cmd_qa, "sim": cmd_sim, "run-tests": cmd_run_tests, "probe": cmd_probe, "cleanup": cmd_cleanup, "findings": cmd_findings,
    "cockpit-push": cmd_cockpit_push, "preflight": cmd_preflight, "merge": cmd_merge,
    "check-comments": cmd_check_comments, "set-cockpit": cmd_set_cockpit, "page-deleted": cmd_page_deleted, "cockpit-page": cmd_cockpit_page, "decide": cmd_decide, "triage-pull": cmd_triage_pull, "post": cmd_post,
}


def main(argv):
    if not argv or argv[0] in ("-h", "--help") or (argv[0] not in COMMANDS and argv[0] != "init"):
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "review.sh")
        with open(here, encoding="utf-8") as f:
            print("".join(l[2:] for l in f.readlines()[1:] if l.startswith("#")))
        sys.exit(0 if argv and argv[0] in ("-h", "--help") else 2)
    if argv[0] == "init":
        cmd_init(argv[1:])
        return
    if len(argv) < 2:
        die(f"usage : {argv[0]} <slug> …")
    COMMANDS[argv[0]](Review(argv[1]), argv[2:])


if __name__ == "__main__":
    main(sys.argv[1:])
