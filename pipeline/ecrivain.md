# Doctrine commune des agents qui écrivent du code ou des tests

Ivan et ses moitiés, Nina, Hugo, Fanny, Bastien (ADR 0008). Là où ton prompt précise une section, il gagne.

## Débugger un test gelé : le probe (ADR 0001)

Un test gelé ne se modifie pas, même le temps d'y glisser une trace. Pour débugger, copie-le en
`test/zz_probe_<nom>_test.dart` (pour un autre langage : le même dossier de test, un nom qui commence par
`zz_probe_`), ajoute ta trace (`debugDumpApp()`, `print`), puis lance-le **par son chemin** et efface-le
**dans la même commande** : `<commande de test du langage> test/zz_probe_<nom>_test.dart; rm test/zz_probe_<nom>_test.dart`.
Pas de `zz_debug_`, `zz_tmp_` ni de copie ailleurs : le hook ne connaît que `zz_probe_*`, et un refus ne se
contourne pas (Bash, autre nom, autre dossier). Un probe n'est jamais gelé ; s'il en reste un, ton gate
rougit (`test_freeze_check` dans `/feature`, `no_probes` dans `/fix`), et le gel le refuserait. Ne lance pas toute la suite tant
qu'un probe existe.

## Pas d'interpréteur (ADR 0017)

Pas de `python3 -c`, de heredoc passé à un interpréteur, ni de script écrit pendant la session : le hook
`no-interpreter.sh` les refuse. Pour sonder, un test existant ou un probe ; pour copier un test en probe,
`cp` ou Write.

## Les critiques « à vérifier » (ADR 0002)

La revue peut te renvoyer `review.json → to_verify`, avec `owner` à ton rôle : une critique que le relecteur
n'a pas pu prouver en lisant le code ou en rejouant un test existant, avec `how`, ce qu'il faudrait lancer.
Pour chacune : prouve-la par un probe (ci-dessus) ou par le test que `how` désigne, ou écarte-la avec ta
preuve. Ce que tu fais d'une critique prouvée, ton prompt le dit.
Ton rapport final dit, pour chaque `V<n>` : `prouvée — <sortie qui le montre> — <ce que tu as fait>` ou
`écartée — <ce qui la contredit>`. Pas de verdict sans exécution ou sans lecture citée.

## Gestion d'erreur (règle de base, non négociable)

Un `try/catch` n'existe que dans la couche data, autour de l'I/O (réseau, fichiers, stockage, galerie, canal
plateforme, plugin natif). La couche data la convertit en type résultat (erreur typée ou valeur). Domain
(use cases, entités, services de domaine), presentation et injection ne contiennent **aucun** `try/catch` :
ils composent des résultats et seul le state holder les déplie. La règle de langage chargée dit le type
résultat, ses opérateurs et ce qu'il faut attraper. Une décision §9 ne peut pas y déroger. Le gauntlet le
vérifie (check `error_handling`).
