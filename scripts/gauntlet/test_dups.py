#!/usr/bin/env python3
"""Les noms de test qui reviennent dans plusieurs fichiers d'un package.

    test_dups.py <racine du projet> <package> [<package>…]

Lit `<package>/test/**/*_test.dart` de chaque package (celui de la feature et ceux où elle a écrit des
tests), relève le nom de chaque `test(`, `testWidgets(`, `blocTest<…>(` (le nom peut
être sur la ligne suivante, et coupé en littéraux adjacents `'a ' 'b'` sur plusieurs lignes : il est recollé), et écrit, pour chaque nom présent dans au moins deux fichiers, une ligne par
occurrence : `<package>/test/<fichier>:<ligne>: <nom>`. Le même nom dans deux fichiers, c'est en général le même
comportement prouvé à deux étages (principe 18 de create_test.md). Une ligne qui porte
`// doublon voulu : <raison>` est ignorée.
"""

import re
import sys
from collections import defaultdict
from pathlib import Path

CALL = re.compile(r"\b(?:testWidgets|blocTest(?:<[^>(]*>)?|test)\(")
# Un littéral Dart d'une ligne ('…' ou "…", préfixe r permis), ou triple. Le nom se lit comme Dart le lit : les
# littéraux adjacents, séparés par des blancs ou des retours à la ligne, ne font qu'une chaîne.
LIT = re.compile(r"""\s*r?(?:'{3}(.*?)'{3}|"{3}(.*?)"{3}|'((?:\\.|[^'\\\n])*)'|"((?:\\.|[^"\\\n])*)")""", re.S)
LOOKAHEAD = 6  # lignes lues après l'appel pour recoller le nom


def name_at(lines: list[str], i: int, col: int):
    """(index de la ligne où le nom commence, nom) du nom écrit à partir de lines[i][col:], ou None."""
    text = '\n'.join([lines[i][col:]] + lines[i + 1:i + 1 + LOOKAHEAD])
    pos, parts, first = 0, [], None
    while (m := LIT.match(text, pos)):
        g = next(k for k in range(1, 5) if m.group(k) is not None)
        if first is None:
            first = i + text.count('\n', 0, m.start(g))
        parts.append(m.group(g))
        pos = m.end()
    return (first, ''.join(parts)) if parts else None


def names(path: Path):
    lines = path.read_text(errors='replace').splitlines()
    for i, line in enumerate(lines):
        m = CALL.search(line)
        if not m:
            continue
        found = name_at(lines, i, m.end())
        if not found:
            continue
        at, name = found
        if name.strip() and 'doublon voulu' not in line and 'doublon voulu' not in lines[at]:
            yield at + 1, re.sub(r'\s+', ' ', name.strip().lower())


def main() -> int:
    root = Path(sys.argv[1])
    seen = defaultdict(list)
    for pkg in sys.argv[2:]:
        for path in sorted((root / pkg / 'test').rglob('*_test.dart')):
            for line, name in names(path):
                seen[name].append((str(path.relative_to(root)), line))
    for name, where in sorted(seen.items()):
        if len({f for f, _ in where}) > 1:
            for f, line in where:
                print(f'{f}:{line}: {name}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
