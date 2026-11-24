---
name: video-pub
description: "Fabrique une vidéo pub verticale (TikTok, Reels, 1080×1920) pour l'app d'un projet, à partir d'un parcours que Thibault décrit : filme les vraies séquences dans un simulateur iOS à part, dessine en motion design ce qui ne se filme pas (une autre app, un partage, une accroche), puis monte le tout et rend un MP4. À lancer via /video-pub <parcours>, ou quand il demande une vidéo pub, une vidéo TikTok ou une démo animée de l'app."
---

# Vidéo pub de l'app : dessin + vraies images

Thibault donne un **parcours** (« on partage une vidéo depuis TikTok vers l’app, elle s’ouvre, extrait le contenu, le range »).
Tu en fais une vidéo de 15 à 25 s : accroche dessinée, vraies séquences de l'app filmées dans le
simulateur, passages dessinés pour ce qui ne se filme pas, fin avec logo et appel à l'action.

Dans ce skill (`~/.claude/skills/video-pub/`) :
- `template/` : un projet Remotion complet qui marche (`src/Pub.tsx` la pub, `src/lib.tsx` les briques,
  `src/style.css`), à copier par `new.sh` puis adapter (voir « La composition »).
- `scripts/setup.sh` : installe une fois ffmpeg et Remotion dans `~/.cache/video-pub`. Remotion est gratuit pour
  une personne seule ou une entreprise de 3 salariés au plus : ni compte ni clé.
- `scripts/new.sh` : crée le projet d'une pub dans le dossier de sortie, branché sur les `node_modules` partagés.
- `scripts/sim.sh` : simulateur à soi (clone, langue, barre d'état 9:41), enregistrement d'écran.
- `scripts/clips.sh` : planches horodatées, découpe des plans, images fixes, durée d'un clip.
- `scripts/render.sh` : rendu MP4, quelques captures pour vérifier, ou la timeline (Remotion Studio).
- `scripts/assemble.sh` : colle des morceaux de vidéos rendues, à l'image près.
- `scripts/transit.sh` : registre des vidéos déposées dans le bucket de transit, pour le ménage.

## 0. La config du projet

Lis `.claude/video-pub.md` dans le checkout principal du projet. Elle donne : nom de l'app, couleurs
(marque, accent, texte) avec le fichier du thème d'où elles viennent, police, icône, bundle id, comment
obtenir un build simulateur, ce que l'app sait faire et ne sait pas faire (les promesses interdites),
tutoiement ou vouvoiement, dossier de sortie.

Pas de fichier : cherche les couleurs et l'icône dans le code (thème, design system, `AppIcon`) et
montre-les à Thibault avant de t'en servir. Ne prends jamais une couleur d'une note marketing ou d'une
habitude de plateforme (le jaune TikTok n'est pas une couleur de marque). Propose ensuite d'écrire le fichier.

## 1. Le storyboard, validé avant de filmer

Découpe le parcours en plans de 2 à 4 s, en tableau : temps, ce qu'on voit, **filmé ou dessiné**, titre à l'écran.
- **Filmé** : tout ce qui se passe dans l'app et que le simulateur peut montrer.
- **Dessiné** : ce qui ne se filme pas dans le simulateur (une autre app comme TikTok ou Instagram,
  la feuille de partage d'iOS, un geste sur l'écran d'accueil), l'accroche et la fin. Le dessin
  reprend les couleurs et l'icône de l'app ; il ne copie pas l'interface d'une autre marque au pixel près.
- Le passage de la feuille de partage au tap sur l'icône de l'app, s'il fait partie du parcours, est
  souvent LA fonctionnalité à montrer : ne le coupe pas parce qu'il ne se filme pas, dessine-le.
- Accroche dans les 2 premières secondes, un titre court par plan (2 lignes au plus, un mot clé surligné
  de la couleur d'accent), fin : logo, promesse, « Gratuit … » seulement si c'est vrai, « Lien en bio ».

Montre le storyboard à Thibault et attends son accord avant de filmer.

## 2. Filmer

1. `scripts/setup.sh` (une fois).
2. Un build simulateur de l'app, selon la config du projet. Un `Runner.app` récent d'un worktree qui
   contient la branche de base suffit : copie-le dans ton dossier de travail, ne lance pas de build dans
   le worktree d'une autre session.
3. `scripts/sim.sh new <simulateur éteint> <langue>` → UDID. Jamais un simulateur déjà démarré : il sert à
   une autre session. Ouvre le panneau (`attach`), installe et lance l'app (`launch`).
4. `scripts/sim.sh rec-start <udid> <dossier>/rec.mov`, puis joue le parcours avec l'outil du simulateur
   (tap, swipe, screenshot pour savoir où taper). Gestes lents et nets : ce sont les images de la pub.
   Fais défiler doucement (swipe d'au moins 0,8 s) là où la vidéo doit montrer une liste.
5. Fenêtres de consentement : choisis toujours l'option qui refuse. Notifications, avis, permission :
   « Pas maintenant ». **Aucun de ces encarts n'apparaît dans la vidéo**, même une demi-seconde : ils cassent
   le rythme. Coupe avant qu'il s'ouvre, reprends après sa fermeture, et vérifie la dernière image de chaque plan.
6. Connexion : n'entre jamais un mot de passe ni le compte de Thibault. Passe par le mode invité ou le
   parcours de bienvenue de l'app ; si le parcours exige un compte, arrête-toi et demande-lui comment faire.
7. `scripts/sim.sh rec-stop <dossier>/rec.mov`, puis `scripts/sim.sh off <udid>` à la fin.

L'app installée parle au vrai serveur : un compte invité, une extraction ou une donnée créée pendant le
tournage existe en production. Dis-le à Thibault dans le compte rendu.

### Avec une Apple Watch

Quand le parcours passe par la montre, filme-la aussi au lieu de la dessiner.
1. `scripts/sim.sh watch <udid iPhone> fr` : crée la montre, l'appaire à ton iPhone et attend que la paire
   soit `connected`. Sans le redémarrage dans l'ordre (iPhone puis montre) que fait le script, la paire
   reste `disconnected` et l'app iPhone ne voit pas la montre.
2. Installe l'app montre directement : `xcrun simctl install <udid montre> <Runner.app>/Watch/<app montre>.app`,
   puis lance-la (`xcrun simctl launch <udid montre> <bundle id montre>`) avant d'ouvrir l'écran de l'iPhone
   qui en dépend. Si l'iPhone dit encore « montre non installée », réinstalle l'app iPhone, puis relance les deux.
3. Le panneau du simulateur pilote aussi la montre (`device` = son UDID). Sur une pile de pages verticales,
   seul un balayage rapide change de page (0,15 s, du bas vers le haut de l'écran) ; un balayage lent ne fait rien.
4. Enregistre les deux écrans en même temps (`rec-start` sur chacun) ; leurs durées diffèrent (le
   simulateur n'écrit une image que quand l'écran change) : repère chaque moment sur sa propre planche.
   Pour la même raison, une coupe d'une seconde sur un écran immobile peut sortir vide : coupe au moins 2 s.
5. La barre d'état de la montre ne se règle pas (`status_bar` n'y marche pas) : elle montre l'heure réelle.
   Coupe le haut de l'écran au découpage (`clips.sh cutc … 416:424:0:72` pour une 46 mm) et dessine l'heure
   de l'iPhone (9:41) dans le boîtier.
6. La montre se met dans un boîtier dessiné, posé sur un poignet dessiné : l'écran filmé à l'intérieur, le reste en dessin.

Une fonction réservée aux comptes connectés (souvent le cas de la montre) ne se filme pas en invité : la
config du projet le dit ; sinon, vérifie la condition d'affichage du bouton dans le code avant de tourner.

## 3. Choisir et couper les plans

- `scripts/clips.sh sheet <rec.mov> 0 <durée> 1 planche.jpg` : une image par seconde, horodatée.
  Regarde la planche, puis resserre autour de chaque moment utile (`... <début> 3 5 zoom.jpg`, cinq images
  par seconde) pour trouver l'instant exact d'un tap ou d'un écran qui apparaît.
- `scripts/clips.sh cut <rec.mov> <début> <durée> clips/<nom>.mp4` pour chaque plan ;
  `join` pour coller deux morceaux (un écran, puis plus loin le défilement qui le suit).
- `scripts/clips.sh still` pour une image fixe tirée de l'app (une photo de plat, un écran) qui servira
  dans une partie dessinée : la vidéo dessinée d'une autre app peut montrer le même contenu que l'app filmée.
- Un chargement mis en cache est plus rapide qu'une première fois réelle : si la pub montre une vitesse,
  qu'elle soit celle qu'un nouvel utilisateur verra, sinon garde le chargement court sans rien promettre.

## 4. La composition

`scripts/new.sh <dossier de sortie>` crée le projet. Dans `public/` : l'icône (`icon.png`), l'image fixe
(`contenu.jpg`), `clips/`, et les plans stock. `src/Pub.tsx` contient, dans l'ordre :
- une scène d'accroche (galerie de captures, barre de recherche « Aucun résultat ») ;
- une scène téléphone : un écran **dessiné** (vidéo d'une autre app, bouton Partager, feuille
  « Partager vers… », doigt, tap sur l'icône, écran de lancement), puis les **vraies vidéos** de l'app
  (tableau `SHOTS` : fichier, début, fin, vitesse, durée du clip, titre) ;
- une scène de fin (logo, promesse, gratuit, lien en bio).
Les couleurs (marque, accent, texte) sont dans `:root` de `src/style.css`, le nom de l'app dans `APP`, à remplir
depuis la config projet.

Tout le mouvement dépend de `t` (secondes, `useCurrentFrame() / fps`) : jamais d'animation CSS ni de lecture
vidéo libre. Les briques de `src/lib.tsx` :
- `seg(t, a, b, courbe)`, `lerp`, `outCubic`, `outBack`, `inOut`, `pop`, `slideIn` : les mouvements ;
- `<Caption t a b lines>` : un titre de plan, la dernière ligne surlignée de l'accent ;
- `<Plan src from to startAt rate clipDur style>` : un plan filmé, calé à l'image près, figé sur sa dernière
  image s'il est plus court que son créneau. `clipDur` vient de `scripts/clips.sh dur`. Un plan qui s'arrête sur
  une capture puis reprend (le tap sur un bouton) = deux `<Plan>` et l'image entre les deux ;
- `<Background bg>` : le fond continu (plus bas) ;
- `useCenter(ref, racine)` : le centre d'un élément dessiné, pour y amener le doigt.

Trois pièges de Remotion :
- `<OffthreadVideo>` (dans `<Plan>`) rend une `<img>`, pas une `<video>` : une règle CSS qui vise `video` ne
  s'y applique pas. Place un plan par sa prop `style`.
- Une image ou une vidéo passe par `<Img>` / `<Plan>` avec `staticFile()`, jamais par un `url(...)` en CSS :
  Remotion n'attendrait pas son chargement avant de prendre l'image.
- `<Freeze>` compte ses images depuis le début de sa `<Sequence>` : pour figer la fin d'un plan, une seule
  séquence pour tout le plan (c'est ce que fait `<Plan>`), jamais une séquence à part pour la fin.

Zones sûres TikTok sur 1080×1920 : pas de texte dans les 150 px du haut, les 420 px du bas, ni à
droite au-delà de x = 920 entre y = 900 et y = 1600 (colonne de boutons). Les titres en haut au-dessus du
téléphone, ou au centre avec `left:50px;right:170px`.

**Le fond ne coupe pas.** Quand l'accroche est une vraie vidéo (plan stock, cuisine, mains), elle continue
derrière le téléphone, floutée et assombrie, au lieu d'une coupe vers un fond uni : le spectateur reste dans
la même scène. C'est la prop `bg` de la pub, que `<Background>` place en premier dans la scène téléphone :
`--props '{"bg":{"src":"stock/plan.mp4","from":4.7,"to":17.2,"start":3.5,"rate":0.5,"clipDur":9}}'` (la vidéo
de fond est à `start` s quand la pub est à `from` s, puis avance à `rate` ; une image fixe marche aussi).
Choisis `start` = l'instant où l'accroche s'arrête dans ce plan, et `rate` pour ne pas dépasser la fin du
plan. Une coupe franche reste possible quand elle est voulue (un autre plan stock qui illustre autre chose),
pas par facilité de montage.

**Plusieurs variantes** (une accroche différente, même suite) : ce sont des props. Ajoute ce qui change à
`PubProps` (l'accroche, le fond, un bandeau), puis rends chaque variante avec son `--props`, ou déclare une
`<Composition>` par variante dans `src/Root.tsx` et rends-la avec `COMP=<id>`. Chaque variante se rend
entière (une vingtaine de secondes) : plus besoin de rendre des morceaux et de les coller.
`scripts/assemble.sh` reste là pour coller des vidéos déjà rendues.

Surlignage d'un mot (`.hl::before` en `z-index:-1`) : mets `isolation:isolate` sur `.hl`, sinon la couleur
passe derrière le fond de la scène et le mot devient illisible.

**Un seul plat du début à la fin.** Le plat de l'accroche (plan stock), celui de l'écran dessiné (la vidéo
TikTok, la photo) et celui des vraies images de l'app sont le même. Lardons dans l'accroche puis une crêpe
extraite, c'est incohérent et ça se voit. Pars des vraies images de l'app (le plat filmé), puis choisis les
plans stock qui montrent ce plat ou sa préparation (ses ingrédients, son geste) ; sinon filme une autre
recette dans l'app. Même règle pour la liste dessinée : ce sont les ingrédients de ce plat. Un plan repris
d'une autre vidéo (la montre qui affiche une autre recette) n'entre que s'il montre le même plat.

Contenu inventé (créateur, légende, recette dessinée) : jamais un pseudo qui pourrait être un vrai compte
(`@ta.recette.preferee`, pas `@chez.margaux`), jamais une statistique inventée présentée comme vraie.
Chaque promesse à l'écran doit exister dans l'app (la config liste les interdites) ; ce que tu as vu
pendant le tournage fait foi (un quota, une option payante).

## 5. Vérifier, puis rendre

1. `scripts/render.sh <projet> captures/c --frames <un temps par plan>` puis regarde les captures
   ensemble (planche `hstack`) : titres coupés ou qui débordent, texte hors zone sûre, vidéo pas calée,
   emoji illisible sur la couleur d'accent, doigt qui ne tombe pas sur l'icône. Corrige et recommence tant que
   ça ne va pas. `scripts/render.sh <projet> studio` ouvre la timeline dans le navigateur, pour relire le
   montage en le faisant défiler ou le montrer à Thibault.
2. `scripts/render.sh <projet> <sortie>.mp4 [--props …]` (environ 20 s pour 20 s de vidéo).
3. Tire 6 à 8 images du MP4 final (`ffmpeg -vf select=...,tile=8x1`) et regarde-les avant de livrer.

## 6. Livrer

Envoie le MP4 (SendUserFile, `render`) et dis en peu de lignes : le déroulé (tableau), ce qui est filmé et
ce qui est dessiné, ce qui a touché la production, ce que la vidéo ne montre pas encore. Elle est
**muette** : la musique s'ajoute dans l'outil de publication (bibliothèque de la plateforme, ou bibliothèque
commerciale de TikTok Ads Manager pour une pub). Ne publie rien toi-même, ne lance aucune campagne.

## 7. Transmettre à l'agent marketing (seulement si Thibault le demande)

L'agent marketing ne reçoit que du texte : il lui faut une URL publique directe pour chaque MP4. La config
projet donne le bucket de transit (connecteur Appwrite, projet, bucket, forme de l'URL) et l'agent.
1. Ménage d'abord : `scripts/transit.sh due` liste les dépôts à supprimer (téléchargement confirmé, ou plus
   de 7 jours). Supprime chacun avec `storage_delete_file` du connecteur, puis `scripts/transit.sh gone <file_id>`.
2. Dépose la vidéo avec `storage_create_file` (`file` = `{path, filename, mime_type: video/mp4}`, id
   `pub-<date>-<nom>`), puis vérifie l'URL sans connexion : `curl -s -o /tmp/x.mp4 -w '%{http_code} %{content_type}'`
   doit donner `200 video/mp4`, et le md5 du fichier téléchargé doit être celui de l'original.
3. `scripts/transit.sh add <projet> <bucket> <file_id> <url> <fichier local>`.
4. Envoie à l'agent : les liens, le déroulé de chaque vidéo, ce qu'elle promet et ne promet pas, la consigne
   de Thibault telle qu'il l'a dite (plateformes, organique ou pub, créneaux), la demande de confirmer le
   téléchargement, et celle de suivre vues et abonnés gagnés.
5. Quand l'agent confirme le téléchargement : `scripts/transit.sh ok <file_id>` ; le fichier part au prochain ménage.

Un bucket de transit est public en lecture : n'y dépose que des vidéos destinées à être publiées.
