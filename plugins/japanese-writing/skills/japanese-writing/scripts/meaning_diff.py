#!/usr/bin/env python3
"""Compare a Japanese text before and after a rewrite for changes that alter meaning.

Standard library only. It counts, over the whole document, the things a rewrite
must keep: numbers (Arabic or kanji, with their unit), negations, words that
set certainty, obligation, frequency or scope, and identifiers (inline code,
paths, ASCII words, URLs). A change in any count is a candidate to check
against both versions. No change does not prove the meaning was kept: it
misses a changed subject, a moved condition, and one word swapped for another
of the same kind.

Usage:
  meaning_diff.py BEFORE AFTER [--json] [--fail]
  meaning_diff.py --selftest
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata
from collections import Counter
from pathlib import Path

KANJI = "一-鿿々"
UNIT = (r"(?:%|ms|MB|GB|KB|TB|秒|分|時間|時|日|週間|週|か月|ヶ月|カ月|年|件|個|回|人|名|倍|割|度|円|ドル"
        r"|行|字|点|台|つ|種類|段階|歳|位|桁)")
NUMBER = re.compile(
    rf"[-−]?\d+(?:[.,]\d+)*[万億兆]?\s*{UNIT}?"
    rf"|[〇一二三四五六七八九十百千万億兆]+(?={UNIT})\s*{UNIT}"
)
NEGATION = re.compile(
    rf"な(?:い|く|かっ|けれ)|ません|ず(?=[、。にとも])"
    rf"|(?:不|未|無)(?=[{KANJI}])|非(?!常)(?=[{KANJI}])"
)
# Words that set how sure, how binding, how often, or how wide a statement is.
# Each is matched so that it does not fire inside an unrelated word
# (常に in 非常に, 約 in 契約).
STRENGTH = {
    "かもしれない": r"かもしれ",
    "でしょう": r"でしょう",
    "だろう": r"だろう",
    "はず": r"はず",
    "おそらく": r"おそらく",
    "たぶん": r"たぶん",
    "思う": r"思(?:う|い|わ)",
    "考えられる": r"考えられ",
    "と考える": r"と考え(?!られ)",
    "ようだ": r"よう(?:だ|です)",
    "らしい": r"らしい",
    "可能性": r"可能性",
    "とみられる": r"とみられ",
    "必ず": r"必ず",
    "絶対": r"絶対",
    "常に": r"(?<!非)常に",
    "いつも": r"いつも",
    "べき": r"べき",
    "なければならない": r"なければ(?:ならな|なりませ|いけな)",
    "てはいけない": r"ては(?:いけな|ならな)",
    "てよい": r"て(?:も)?(?:よい|いい|かまわな)",
    "できる": r"でき(?:る|ます)|可能(?:だ|です|である|とな|にな)",
    "推奨": r"推奨",
    "ことがある": r"(?:ことが|場合が)あ(?:る|り)",
    "まれに": r"まれに",
    "すべて": r"すべて|全て|全部",
    "だけ": r"だけ",
    "のみ": r"のみ",
    "しか": r"しか(?=[^し])",
    "一部": r"一部",
    "ほとんど": r"ほとんど|大半",
    "多くの": r"多くの",
    "少なくとも": r"少なくとも",
    "最大": r"最大",
    "最小": r"最小",
    "以上": r"以上",
    "以下": r"以下",
    "未満": r"未満",
    "以内": r"以内",
    "以降": r"以降",
    "以前": r"以前",
    "まで": r"まで",
    "約": rf"(?<![{KANJI}])約(?=\s*[\d〇一二三四五六七八九十])",
    "超": r"(?<=\d)超|超(?=\s*\d)",
    "およそ": r"およそ",
    "程度": r"程度",
    "予定": r"予定",
}
STRENGTH_RE = {label: re.compile(rx) for label, rx in STRENGTH.items()}
IDENT = re.compile(r"`[^`]+`|https?://\S+|[./~]?[A-Za-z_][A-Za-z0-9_./:~-]*")


def norm(text: str) -> str:
    return unicodedata.normalize("NFKC", text)


def profile(text: str) -> dict[str, Counter]:
    text = norm(text)
    return {
        "numbers": Counter(re.sub(r"\s", "", m.group()) for m in NUMBER.finditer(text)),
        "negations": Counter(m.group() for m in NEGATION.finditer(text)),
        "strength": Counter({label: n for label, rx in STRENGTH_RE.items() if (n := len(rx.findall(text)))}),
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


def selftest(cases: Path) -> int:
    """Each case is `<kind>\\t<before>\\t<after>`: that kind must change, or `-` for no change at all."""
    failures = total = 0
    for n, raw in enumerate(cases.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.startswith("#"):
            continue
        kind, before, after = raw.split("\t")
        changed = set(diff(before, after))
        total += 1
        ok = not changed if kind == "-" else kind in changed
        if not ok:
            failures += 1
            print(f"FAIL {cases.name}:{n} expect={kind} changed={sorted(changed)} {before!r} -> {after!r}")
    print(f"{total} cases, {failures} failures")
    return 1 if failures else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("before", nargs="?")
    ap.add_argument("after", nargs="?")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--fail", action="store_true", help="exit 1 when any count changed")
    ap.add_argument("--selftest", action="store_true", help="run assets/meaning-cases.tsv")
    args = ap.parse_args()

    if args.selftest:
        return selftest(Path(__file__).resolve().parent.parent / "assets" / "meaning-cases.tsv")
    if not (args.before and args.after):
        ap.error("BEFORE and AFTER are required")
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
