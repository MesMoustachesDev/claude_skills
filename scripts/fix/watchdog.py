#!/usr/bin/env python3
"""fix/watchdog.py — le /fix est-il bloqué ? Le verdict de `pipeline.sh watchdog` (ADR 0005), sur fix.json.

  fix_gauntlet.sh watchdog <nom> [--json] [--notify|--session]     (depuis le worktree du fix)

done | working | waiting_thibault | stalled | idle. Règle et notification : pipeline.py → watchdog_verdict,
watchdog_report. Ici seulement ce qui est propre au fix : l'étape vient de fix/steps.py → steps(), et les
libellés. Cas réel : gate green de Fanny passé, Victor jamais lancé, personne ne l'a vu jusqu'au retour du dev.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "pipeline")]
import steps as fix_steps  # noqa: E402
import pipeline as pl  # noqa: E402

FIX_WATCH = {"kind": "fix", "cmd": "/fix", "state": "fix.json", "failed": "le dev décide", "blocked": "bloqué",
             "action": "reprendre /fix {name} à l'étape {step} ({title})"}


def main(args):
    if not args or args[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0 if args else 2)
    fx = fix_steps.Fix(args[0])
    fx.cfg_file = pl.project_cfg_file(fx.root)   # watchdog.minutes : config du projet, ancien ou nouvel emplacement
    v = pl.watchdog_verdict(fx, lambda: fix_steps.steps(fx)[1], FIX_WATCH)
    pl.watchdog_report(fx, v, FIX_WATCH, args)


if __name__ == "__main__":
    main(sys.argv[1:])
