#!/usr/bin/env python3
"""Vérifie mécaniquement un texte LinkedIn contre les règles du skill ecrire-linkedin.

Usage : verifier.py post|commentaire|message <fichier>   (ou - pour stdin)
Sortie : ERREUR (à corriger, code 1) et ATTENTION (à juger). Ne remplace pas la relecture.
"""
import re
import sys
import unicodedata
from pathlib import Path

if len(sys.argv) != 3 or sys.argv[1] not in ("post", "commentaire", "message"):
    sys.exit(__doc__)
mode, path = sys.argv[1], sys.argv[2]
texte = sys.stdin.read() if path == "-" else open(path, encoding="utf-8").read()
texte = texte.strip()
bas = texte.lower()

erreurs, attentions = [], []


def cherche(motifs, liste, quoi):
    for motif in motifs:
        m = re.search(motif, bas)
        if m:
            liste.append(f"{quoi} : « {texte[m.start():m.end()]} »")


# Caractères qu'on ne tape pas au clavier
for car, nom in [("—", "tiret cadratin"), ("–", "tiret demi-cadratin"), ("’", "apostrophe typographique"),
                 ("…", "points de suspension en un caractère (taper ...)")]:
    if car in texte:
        erreurs.append(f"{nom} ({texte.count(car)}x)")
for car, nom in [("«", "guillemet « (Option+7, taper des guillemets droits)"), ("»", "guillemet »")]:
    if car in texte:
        erreurs.append(f"{nom} ({texte.count(car)}x)")
for car in "→←⇒⇨➜➡•▸►▪◦✓✔":
    if car in texte:
        erreurs.append(f"symbole non tapable « {car} »")

# Emojis
INTERDITS = "🚀💡🎯🔥✅👉💪🙌📈✨⚡️🧠📌"
for e in INTERDITS:
    if e in texte:
        erreurs.append(f"emoji d'influenceur {e}")
emojis = [c for c in texte if unicodedata.category(c) == "So"]
if len(emojis) > 1:
    attentions.append(f"{len(emojis)} emojis (un seul au maximum)")

if re.search(r"(^|\s)#\w", texte):
    erreurs.append("hashtag")

# Faits interdits
cherche([r"runrox[^.\n]{0,40}flutter", r"flutter[^.\n]{0,40}runrox"], erreurs, "RunRox n'est pas en Flutter")
# Les noms des clients ne sont pas dans ce repo (public) : une ligne par nom, dans ~/.claude-local/clients.txt.
_clients = Path.home() / ".claude-local" / "clients.txt"
if _clients.is_file():
    noms = [l.strip() for l in _clients.read_text().splitlines() if l.strip() and not l.startswith("#")]
    cherche([rf"\b{re.escape(n)}\b" for n in noms], erreurs, "client cité par son nom")
else:
    attentions.append("~/.claude-local/clients.txt absent : les noms des clients ne sont pas vérifiés")
cherche([r"\[à compléter", r"\[x\]", r"\btodo\b", r"\[\.\.\.\]"], erreurs, "trou laissé dans le texte")
cherche([r"\d[\d  .]*\s?k?\s(vues|votes|upvotes|likes|réactions|points|impressions|abonnés)\b",
         r"\d[\d  .]*\s?k?\s(commentaires|reposts|partages)\b"],
        erreurs, "chiffre d'audience d'une source (on s'en fout)")

# Tournures IA, communes à tout
TOURNURES = [
    r"c'est un peu (le|la|les|comme)\b", r"c'est comme\b", r"c'est l'équivalent", r"version 2\.0",
    r"\ble vrai (sujet|problème|boulot|enjeu)", r"\bla vraie (question|liberté|valeur)",
    r"le plus (dur|flippant|important),? c'est", r"le problème n'est pas", r"ce qui fait la différence",
    r"\bgame changer", r"changer la donne", r"faire la différence", r"créer de la valeur",
    r"dans un monde où", r"\blevier\b", r"\bc'est (la )?clé\b", r"\bpassionnant", r"\binspirant",
    r"\bpépite", r"\bincontournable", r"\bcrucial", r"merci pour (ce|le) partage", r"\bsuper post\b",
    r"réalité check", r"plot twist", r"le saviez-vous", r"\bmindset\b", r"\binsight",
]
cherche(TOURNURES, erreurs, "tournure IA")

# Structures grillées (posts.md, « Les structures grillées »)
cherche([r"\bce n'est pas (un|une|le|la|les|du|de la|qu)[^.!?\n]{1,60}, (c'est|mais)\b",
         r"\bc'est pas (un|une|le|la|les|du|qu)[^.!?\n]{1,60}, (c'est|mais)\b",
         r"\bil ne s'agit pas (de|d')[^.!?\n]{1,60}, mais\b",
         r"(^|[.!?]\s+)pas (un|une|de|d')[^.!?\n]{1,40}\.\s+(un|une|juste|mais)\b"],
        erreurs, "« pas X, mais Y »")
cherche([r"voici le truc", r"soyons clairs", r"\bhonnêtement\s?\?", r"^spoiler\s?:", r"\nspoiler\s?:",
         r"c'est là que (ça|tout) devient", r"accroche-toi", r"et c'est là que",
         r"et ça change tout", r"relis cette phrase", r"personne n'en parle", r"ce que personne ne (dit|te dit)",
         r"\ben bref\b", r"\ben résumé\b", r"\ben fin de compte\b", r"\bmoralité\s?:", r"la leçon\s?[:?]",
         r"dans ce post", r"voici ce que j'ai appris", r"je ne dis pas que", r"tu vas me dire",
         r"\bmarque un tournant", r"\btémoigne\b", r"\bun véritable\b", r"\bune véritable\b", r"révolutionn",
         r"\bplonger dans\b", r"\bnaviguer\b", r"\bpaysage\b", r"\bécosystème\b", r"\bfavoriser\b",
         r"tirer parti", r"\brobuste\b", r"\bfluide\b", r"\bbooster\b", r"\bdécortiqu"],
        erreurs, "structure grillée")
# Étiquettes « Le contexte : », « Le fix : » en tête de paragraphe : une au maximum
etiquettes = re.findall(r"(?m)^((?:le|la|les|l')\s?[^:\n.!?]{1,28})\s:", texte, flags=re.I)
if len(etiquettes) > 1:
    erreurs.append(f"{len(etiquettes)} étiquettes avec deux-points en tête de paragraphe (une au maximum) : " + ", ".join(f"« {e} : »" for e in etiquettes))
# Rafale de fragments : deux phrases de 1 à 3 mots d'affilée
for m in re.finditer(r"(?:^|(?<=[.!?])\s+)((?:[^\s.!?]+\s?){1,3}[.!])\s+((?:[^\s.!?]+\s?){1,3}[.!])", texte):
    attentions.append(f"deux fragments d'affilée : « {m.group(1)} {m.group(2)} »")
# Toujours trois : « X, Y et Z » en mots seuls
for m in re.finditer(r"\b(\w{3,}), (\w{3,}),? et (\w{3,})\b", texte):
    attentions.append(f"triade : « {m.group(0)} » (le nombre vient-il des faits ?)")
lignes_blocs = [b.strip() for b in re.split(r"\n\s*\n", texte) if b.strip()]
if mode == "post" and lignes_blocs and sum(1 for b in lignes_blocs if "\n" not in b and len(b) < 70) / len(lignes_blocs) > 0.5:
    attentions.append("plus de la moitié des blocs font une ligne courte : alterner avec des blocs de 2 ou 3 phrases")

# Question rhétorique suivie d'une réponse courte (« Et honnêtement ? Je le comprends. »)
for m in re.finditer(r"\?\s+([A-Za-zÀ-ÿ][^?!.\n]*)[.!]", texte):
    if len(m.group(1).split()) <= 4:
        attentions.append(f"question suivie d'une réponse courte : « {texte[max(0, m.start() - 40):m.end()].strip().replace(chr(10), " / ")} »")

if mode in ("commentaire", "message"):
    if ";" in texte:
        erreurs.append("point-virgule")
    cherche([r"^(exactement|tellement vrai|totalement d'accord|bien vu|smart|top ?!|très juste)",
             r"\bje vois que\b", r"\bje retiens\b", r"\bvaut mieux que\b", r"\bpas forcément\b",
             r"\breste toujours\b", r"\bau final\b", r"\bfinalement\b", r"\ben réalité\b",
             r"la question qui me vient", r"\bma question\b", r"\bje me demande\b",
             r"\bje l'ai toujours dit", r"\bessentiel", r"\bfondamental", r"tout change|change tout",
             r"\bau service de\b", r"et toi,? tu en penses quoi", r"curieux de voir", r"hâte de lire"],
            erreurs, "liste noire des commentaires")
    cherche([r"^[^,.!?\n]{3,60} sans [^,.!?\n]{3,40}, c'est"], erreurs, "formule « X sans Y, c'est Z »")
    mots = len(texte.split())
    limite = 60 if mode == "commentaire" else 110
    if mots > limite:
        erreurs.append(f"{mots} mots (max {limite})")
    elif mode == "commentaire" and mots > 20:
        attentions.append(f"{mots} mots : plus de 20, seulement pour une correction, un retour d'expérience ou une vraie réponse")
    if "http" in bas:
        erreurs.append("lien dans un commentaire ou un message")

if mode == "post":
    n = len(texte)
    if n > 3000:
        erreurs.append(f"{n} caractères (max 3000 pour The Engine)")
    elif n > 1800:
        attentions.append(f"{n} caractères : plus de 1 800, à raccourcir (cible 700 à 1 300)")
    elif n < 400:
        attentions.append(f"{n} caractères, court pour un post")
    lignes = [l.strip() for l in texte.splitlines() if l.strip()]
    ps = next((i for i, l in enumerate(lignes) if re.match(r"^p\.?s\b", l.lower())), None)
    # La punchline précède le PS, ou la question de désaccord finale s'il n'y a pas de PS.
    fin = ps if ps is not None else len(lignes) - (1 if lignes and lignes[-1].endswith("?") else 0)
    if fin > 0 and lignes[fin - 1].endswith("?"):
        erreurs.append("la ligne avant la fin (PS ou question finale) est une question, il faut une punchline")
    if "(" not in texte:
        attentions.append("pas de parenthèses")

for e in erreurs:
    print(f"ERREUR     {e}")
for a in attentions:
    print(f"ATTENTION  {a}")
if not erreurs and not attentions:
    print("OK")
sys.exit(1 if erreurs else 0)
