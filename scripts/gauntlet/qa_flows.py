#!/usr/bin/env python3
"""qa_flows.py <dossier de flows> — les flows que Maestro jouerait pour ce dossier, dans son ordre, un chemin
par ligne. Sert au gate qa quand le dossier a un seed.sh : les flows y sont joués un par un (seed avant
chacun), et la sélection de config.yaml doit rester celle d'un `maestro test <dossier>`.

Lu dans config.yaml (le sous-ensemble que le pipeline utilise, sans PyYAML) :
  flows:          globs relatifs au dossier (défaut : *), seuls les .yaml/.yml de premier niveau
  includeTags:    un flow est gardé s'il porte au moins un de ces tags (vide : tous)
  excludeTags:    un flow est écarté s'il en porte un
  executionOrder: flowsOrder: [noms] — ces flows d'abord, dans cet ordre (nom = `name:` de l'en-tête du flow,
                  sinon le nom du fichier sans extension) ; les autres ensuite, par nom de fichier
Tags d'un flow : `tags:` de son en-tête (avant `---`), en liste `- a` ou en ligne `[a, b]`.
Sortie 2 : config.yaml illisible pour ce sous-ensemble (le gate s'arrête plutôt que de jouer autre chose)."""
import fnmatch
import os
import re
import sys


def _scalar(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        return v[1:-1]
    return v


def _inline_list(v):
    v = v.strip()
    if v.startswith("[") != v.endswith("]"):
        raise ValueError(f"liste en ligne mal fermée : {v}")
    if not v.startswith("["):
        return None
    return [_scalar(x) for x in v[1:-1].split(",") if x.strip()]


def parse(lines):
    """Clés de premier et deuxième niveau → valeur (str) ou liste. Commentaires et lignes vides ignorés."""
    out, stack_key, sub = {}, None, None
    for raw in lines:
        line = re.sub(r"(^|\s)#.*$", "", raw.rstrip("\n")).rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        body = line.strip()
        if body.startswith("- "):
            target = sub if sub is not None and indent > 0 and isinstance(out.get(stack_key), dict) else None
            item = _scalar(body[2:])
            if target is not None:
                if out[stack_key].get(target) is None:
                    out[stack_key][target] = []
                if not isinstance(out[stack_key][target], list):
                    raise ValueError(f"liste inattendue sous {stack_key}.{target}")
                out[stack_key][target].append(item)
            elif stack_key is not None:
                if not isinstance(out.get(stack_key), list):
                    out[stack_key] = []
                out[stack_key].append(item)
            else:
                raise ValueError(f"élément de liste sans clé : {body}")
            continue
        m = re.match(r"([A-Za-z_][\w-]*)\s*:\s*(.*)$", body)
        if not m:
            raise ValueError(f"ligne illisible : {body}")
        key, val = m.group(1), m.group(2)
        if indent == 0:
            stack_key, sub = key, None
            lst = _inline_list(val)
            out[key] = lst if lst is not None else (_scalar(val) if val else None)
        else:
            if stack_key is None:
                raise ValueError(f"clé indentée sans parent : {body}")
            if not isinstance(out.get(stack_key), dict):
                out[stack_key] = {}
            sub = key
            lst = _inline_list(val)
            out[stack_key][key] = lst if lst is not None else (_scalar(val) if val else None)
    return out


def header(path):
    """En-tête d'un flow (avant le premier `---`) ; un fichier sans `---` n'a pas d'en-tête."""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    parts = re.split(r"^---\s*$", text, maxsplit=1, flags=re.M)
    return parse(parts[0].splitlines()) if len(parts) == 2 else {}


def as_list(v):
    if v is None:
        return []
    return v if isinstance(v, list) else [v]


def flows(folder):
    cfg_path = os.path.join(folder, "config.yaml")
    cfg = {}
    if os.path.isfile(cfg_path):
        with open(cfg_path, encoding="utf-8") as f:
            cfg = parse(f.readlines())
    globs = as_list(cfg.get("flows")) or ["*"]
    include, exclude = set(as_list(cfg.get("includeTags"))), set(as_list(cfg.get("excludeTags")))
    order = as_list((cfg.get("executionOrder") or {}).get("flowsOrder")) \
        if isinstance(cfg.get("executionOrder"), dict) else []
    picked = []
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if name == "config.yaml" or not name.endswith((".yaml", ".yml")) or not os.path.isfile(path):
            continue
        if not any(fnmatch.fnmatch(name, g) for g in globs):
            continue
        h = header(path)
        tags = set(as_list(h.get("tags")))
        if include and not tags & include:
            continue
        if tags & exclude:
            continue
        picked.append((h.get("name") or os.path.splitext(name)[0], path))
    first = [p for o in order for (n, p) in picked if n == o or os.path.splitext(os.path.basename(p))[0] == o]
    return first + [p for (_, p) in picked if p not in first]


def main(argv):
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        print("usage : qa_flows.py <dossier de flows>", file=sys.stderr)
        return 2
    try:
        for p in flows(argv[0]):
            print(p)
    except (ValueError, OSError) as e:
        print(f"qa_flows : {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
