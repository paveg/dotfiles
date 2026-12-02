#!/usr/bin/env python3
"""Hits per 1,000 sentences for each jlint rule, per corpus, to calibrate rules.

Give one directory of Markdown or text files per corpus, for example text
written by people before generative AI, and machine-translated text. A rule
that fires about as often on the first as on the second only adds edits.

Usage:
  rule_rates.py LABEL=DIR [LABEL=DIR ...]
"""

from __future__ import annotations

import sys
from collections import Counter
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from jlint import RULES, lint, mask, sentences  # noqa: E402

DOC_RULES = ("long-sentence", "clause-chain", "contrast-density", "negation-ending", "bold-density")


def rates(directory: Path) -> tuple[int, Counter]:
    total = 0
    hits: Counter = Counter()
    for path in sorted(directory.rglob("*.md")) + sorted(directory.rglob("*.txt")):
        text = path.read_text(encoding="utf-8")
        total += len(sentences(mask(text)))
        hits.update(f["rule"] for f in lint(text))
    return total, hits


def main() -> int:
    if len(sys.argv) < 2 or any("=" not in a for a in sys.argv[1:]):
        print(__doc__, file=sys.stderr)
        return 2
    pairs = [a.split("=", 1) for a in sys.argv[1:]]
    missing = [d for _, d in pairs if not Path(d).is_dir()]
    if missing:
        print(f"rule_rates.py: not a directory: {', '.join(missing)}", file=sys.stderr)
        return 2
    corpora = [(label, *rates(Path(d))) for label, d in pairs]
    print("rule".ljust(20) + "".join(f"{label} ({n}文)".rjust(18) for label, n, _ in corpora))
    for rid in [r.id for r in RULES] + list(DOC_RULES):
        cells = "".join(f"{hits[rid] * 1000 / max(n, 1):8.1f} ({hits[rid]:3d})".rjust(18) for _, n, hits in corpora)
        print(rid.ljust(20) + cells)
    return 0


if __name__ == "__main__":
    sys.exit(main())
