#!/usr/bin/env python3
"""Compare a Japanese text before and after a rewrite for changes that alter meaning.

Standard library only. It counts, over the whole document, the things a rewrite
must keep: numbers, negations, words that set certainty or scope, and
identifiers (inline code, ASCII words, URLs). A change in any count is a
candidate to check against both versions. No change does not prove the meaning
was kept: it misses a changed subject, a moved condition, and swapped words.

Usage:
  meaning_diff.py BEFORE AFTER [--json] [--fail]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata
from collections import Counter
from pathlib import Path

NUMBER = re.compile(r"\d+(?:[.,]\d+)*\s*(?:%|ms|秒|分|時間|日|週|件|個|回|人|倍|円|MB|GB|KB|行|字|年|月|か月|ヶ月)?")
NEGATION = re.compile(r"(?:な(?:い|く|かっ|し)|ません|ず(?=[、。にとも])|不(?=[一-鿿])|非(?=[一-鿿])|未(?=[一-鿿]))")
STRENGTH = (
    "必ず", "常に", "絶対", "すべて", "全て", "全部", "だけ", "のみ", "しか", "いつも",
    "かもしれない", "可能性", "でしょう", "だろう", "はず", "おそらく", "たぶん", "と思われる", "とみられる",
    "べき", "なければならない", "なければなりません", "てはいけない", "てはならない",
    "てもよい", "てよい", "てもかまわない", "できる", "できます", "推奨", "予定",
    "約", "およそ", "程度", "以上", "以下", "未満", "超",
)
IDENT = re.compile(r"`[^`]+`|https?://\S+|[A-Za-z_][A-Za-z0-9_./:-]*")


def norm(text: str) -> str:
    return unicodedata.normalize("NFKC", text)


def profile(text: str) -> dict[str, Counter]:
    text = norm(text)
    return {
        "numbers": Counter(m.group().replace(" ", "") for m in NUMBER.finditer(text)),
        "negations": Counter(m.group() for m in NEGATION.finditer(text)),
        "strength": Counter({w: text.count(w) for w in STRENGTH if w in text}),
        "identifiers": Counter(m.group() for m in IDENT.finditer(text)),
    }


def diff(before: str, after: str) -> dict[str, dict[str, list]]:
    a, b = profile(before), profile(after)
    out: dict[str, dict[str, list]] = {}
    for kind in a:
        lost = sorted((a[kind] - b[kind]).elements())
        added = sorted((b[kind] - a[kind]).elements())
        if lost or added:
            out[kind] = {"lost": lost, "added": added}
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("before")
    ap.add_argument("after")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--fail", action="store_true", help="exit 1 when any count changed")
    args = ap.parse_args()

    result = diff(Path(args.before).read_text(encoding="utf-8"), Path(args.after).read_text(encoding="utf-8"))
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=1))
    else:
        labels = {"numbers": "数値", "negations": "否定", "strength": "確度・範囲の語", "identifiers": "識別子"}
        for kind, change in result.items():
            print(f"{labels[kind]}: 消えた {change['lost'] or '-'} / 増えた {change['added'] or '-'}")
        print("変化なし (意味が保たれた証明ではない)" if not result else f"{len(result)} 種類に変化。両方の版で確かめる")
    return 1 if args.fail and result else 0


if __name__ == "__main__":
    sys.exit(main())
