#!/usr/bin/env bash
# profiles.sh — un profil par étape du pipeline. Un check peut prendre un mode après ":".
#
# L'ordre compte : les checks rapides d'abord, les coûteux (coverage, mutation, qa) sont sautés
# si un rapide a échoué.
#
# Les profils ne dépendent pas du gabarit (pipeline.json → size) : un gate d'intégrité (compilation,
# suite verte, gel, deps, error_handling) est le même en S, M et L. Le gabarit ne décide que des
# étapes que l'orchestrateur lance, et du nombre de plateformes QA (checks_qa.sh).

# Maintenabilité que le cleaner peut corriger lui-même (voir checks_maintain.sh).
MAINTAIN_FIXABLE="deps_unused reinvented roles package_readme design_system widget_functions l10n_strings l10n_arb barrel_api unused_code unused_files test_hygiene todo_tickets deprecated_api generated_fresh footprint no_secrets"

profile_checks() {
  case "$1" in
    spec_lint)    echo "spec_lint" ;;
    spec_review)  echo "spec_review_report" ;;
    contracts) echo "build_runner analyze deps error_handling stub_check reinvented package_readme" ;;
    dedup)     echo "dedup_report" ;;
    tests_review) echo "tests_review_report" ;;
    test_plan)    echo "test_plan" ;;
    # format/no_secrets/test_hygiene sur test/ AVANT le gel : après, chaque correction coûte un re-gel.
    red)       echo "build_runner analyze format:test no_secrets:test test_hygiene red_check test_plan_match test_names test_dups" ;;
    green)     echo "test analyze format no_stubs no_temp_markers deps error_handling test_freeze_check:strict server_fetch_redirect" ;;
    # Moitiés parallèles des étapes 3 et 4 (gauntlet.sh pose GAUNTLET_LAYER d'après le suffixe) : chaque
    # check ne juge que la couche. build_runner seulement côté présentation (bdd_widget_test) : deux
    # build_runner en même temps sur le même package se marchent dessus. tests.md s'écrit au gate complet.
    red_data)          echo "analyze format:test no_secrets:test test_hygiene red_check" ;;
    red_presentation)  echo "build_runner analyze format:test no_secrets:test test_hygiene red_check" ;;
    green_data|green_presentation) profile_checks green ;;
    clean)     echo "test analyze format no_stubs no_temp_markers deps error_handling test_freeze_check:strict metrics $MAINTAIN_FIXABLE coverage" ;;
    maintain)  echo "$MAINTAIN_FIXABLE deps_features pub_health" ;;
    # Revue de PR (pr_gauntlet.sh, mode extend sur chaque package touché) : pas de gel, pas de stubs,
    # pas de footprint (une PR peut toucher plusieurs packages). Mutation en option.
    pr)          echo "analyze format test deps error_handling metrics deps_unused reinvented package_readme design_system widget_functions l10n_strings l10n_arb barrel_api unused_code unused_files test_hygiene todo_tickets deprecated_api generated_fresh no_secrets deps_features pub_health coverage" ;;
    pr_mutation) echo "$(profile_checks pr) mutation" ;;
    review)    echo "review_report" ;;
    harden)    echo "test analyze tests_added test_freeze_check:additive mutation" ;;
    qa)        echo "qa" ;;
    # Polish visuel (8c, sur demande) : la présentation a bougé, mêmes garanties que le clean.
    polish)    profile_checks clean ;;
    *)         echo "" ;;
  esac
}

profiles_list() {
  cat <<'EOF'
Profils (étape → checks) :
  spec_lint     spec_lint           (hook du specifier : clés, scénario de chaque erreur §7, symboles, archi.json, plafond)
  spec_review   spec_review_report  (hook du spec-critic ; verdict : spec_review_verdict)
  contracts  build_runner analyze deps error_handling stub_check reinvented package_readme
  dedup      dedup_report           (hook de l'agent feature-dedup ; le verdict est lu par l'orchestrateur : dedup_verdict)
  red        build_runner analyze format:test no_secrets:test test_hygiene red_check test_plan_match test_names test_dups
  tests_review  tests_review_report (hook du test-reviewer ; verdict : tests_review_verdict)
  green      test analyze format no_stubs no_temp_markers deps error_handling test_freeze_check:strict server_fetch_redirect
             (server_fetch_redirect : [WARN] seulement, jamais bloquant)
  red_data, red_presentation, green_data, green_presentation
             moitiés parallèles des étapes 3 et 4 : mêmes checks que red / green (sans test_names ; build_runner
             côté présentation seulement), jugés sur la couche (data = lib|test/src/{data,domain,injection},
             presentation = le reste) ; sorties dans .gauntlet/<couche>/
  packages de writes.extra modifiés par la feature (depuis la base ; pipeline seulement, pas sous GAUNTLET_PACKAGE) :
             lib/ ou test/ modifié → analyze, format ; lib/ modifié → stub_check ; test/ modifié (tests de la feature) → aussi test, red_check,
             test_freeze_check, test_names, coverage ; couche comprise ; sorties dans .gauntlet[/<couche>]/packages/<pkg>/
  clean      green + metrics + maintenabilité fixable + coverage
  maintain   maintenabilité complète (fixable + deps_features pub_health) — lu par le reviewer, utilisable en audit
  pr         revue de branche (pr_gauntlet.sh) : intégrité + qualité + maintenabilité + coverage, périmètre = diff ; pr_mutation = + mutation
  review     review_report          (le hook du reviewer joue review_report ; verdict : review_verdict, par advance)
  harden     test analyze tests_added test_freeze_check:additive mutation
  qa         qa
  polish     = clean                (hook de feature-polisher, étape 8c sur demande)

Checks individuels :
  analyze            flutter analyze --fatal-warnings sur le package
  format             dart format --set-exit-if-changed lib test
  build_runner       build_runner build si le package le déclare (json_serializable, bdd_widget_test)
  deps               direction des dépendances entre couches + pureté du domain + presentation sans *Repository (extend : dette existante signalée, pas bloquante)
  error_handling     try/catch uniquement dans lib/src/data/ (I/O) ; ailleurs, Either<ErrorEntity, T>
  stub_check         après ARCHITECT : chaque méthode d'impl est un throw UnimplementedError
  no_stubs           après IMPLEMENTER : plus aucun UnimplementedError dans lib/
  no_temp_markers    aucun marqueur TEMP / print( dans lib/ et test/
  test               flutter test (rapport JSON conservé)
  red_check          après TEST-WRITER : chaque fichier de test a ≥ 1 échec
  test_names         écrit .claude/features/<f>/tests.md (liste lisible pour le skim du dev)
  test_plan          tests_plan.json (étape 3a) : chaque item de la spec prouvé ou écarté, chaque test prouve un item
  test_plan_match    les tests écrits sont ceux de tests_plan.json, ni plus ni moins (gate red)
  test_dups          candidats doublons (même nom de test dans deux fichiers) → .gauntlet/test_dups.txt, tranchés par Gaëlle ; ne bloque pas
  test_freeze_check  :strict = aucun changement dans test/ depuis le gel ; :additive = fichiers ajoutés seulement ; un probe zz_probe_* oublié est rouge dans les deux
  tests_added        enregistre les tests ajoutés depuis le gel (pipeline.json → hardening.tests_added, relatifs au package)
  metrics            dart_code_linter : complexité, lignes, imbrication, paramètres
  coverage           couverture des lignes ajoutées depuis base_branch, hors lignes seulement déplacées (git --color-moved)
  mutation           mutation_test sur les globs configurés, score ≥ seuil
  mutation_scope     informatif : fichiers de logique que la mutation toucherait (.gauntlet/mutation_scope.txt) ; en gabarit S, vide = Hugo sauté
                     + fichiers de logique modifiés dans les packages de writes.extra, jamais mutés (.gauntlet/mutation_scope_extra.txt)
  review_report      review.json présent et valide        review_verdict   aucun critique non accepté, aucun to_verify d'Ivan sans outcome
  dedup_report       dedup.json présent et valide         dedup_verdict    aucun duplicate/extend non accepté
  spec_lint          spec.md : clés citées dans keys.dart, chaque erreur §7 cite son C<n>, symboles §5 et `Classe.membre`
                     du workspace existants, scénarios d'archi.json dans §4, plafond du gabarit (S 15 Kio, M 40 Kio)
  spec_review_report  spec_review.json valide             spec_review_verdict   aucun bloquant non accepté
  tests_review_report tests_review.json valide            tests_review_verdict  aucun bloquant non accepté, aucun to_verify sans outcome
  qa                 flows Maestro sur chaque plateforme (gabarit S : une seule, qa.platform_s ou la première), captures
  qa_device          démarre ou clone l'appareil QA de la feature (pipeline.json → qa_devices, preflight), sans build ni flow

Maintenabilité (checks_maintain.sh) :
  deps_unused        chaque dépendance déclarée est importée
  reinvented         roue réinventée : nom public déjà pris ailleurs, ou corps identique à renommage près (AST)
  dedup_candidates   produit dedup_candidates.json (déclarations ressemblantes du workspace) pour l'agent feature-dedup
  roles_index        produit roles_index.md (déclarations du workspace par rôle, ADR 0016) pour Sophie et Arthur
  roles_todo         produit roles_todo.json (déclarations sans rôle des packages partagés) pour /feature init roles
  roles              chaque déclaration réutilisable ajoutée porte un rôle de .claude/rules/roles.md (N/A sans vocabulaire)
  package_readme     README.md du package : sections (readme.sections) et chaque export du barrel nommé
  deps_features      dépendances inter-features justifiées dans la spec §8, aucun cycle dans le workspace
  pub_health         packages abandonnés / sans release depuis pub.max_age_months / majeure en retard
  design_system      pas de valeur visuelle brute (ds.forbidden), chaque vue importe le DS (ds.imports)
  widget_functions   aucune fonction ni méthode (hors build) qui renvoie un widget dans le périmètre : une classe widget
  l10n_strings       pas de chaîne utilisateur en dur dans la présentation
  l10n_arb           les clés ARB ajoutées, et les clés existantes lues par le code modifié (l10n.<clé>), existent dans toutes les locales (l10n.arb_glob)
  barrel_api         le barrel n'exporte ni src/data/ ni *_impl.dart
  unused_code        dart_code_linter check-unused-code
  unused_files       dart_code_linter check-unused-files
  test_hygiene       pas de skip:, Future.delayed, sleep(, print( dans test/
  todo_tickets       TODO/FIXME avec ticket (todo.pattern)
  deprecated_api     aucun deprecated_member_use
  generated_fresh    fichiers générés à jour et commités
  footprint          la feature ne touche que son package + writes.extra
  no_secrets         pas de secret ni d'email de test en clair (lib, test, maestro)
EOF
}
