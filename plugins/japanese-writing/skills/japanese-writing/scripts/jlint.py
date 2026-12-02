#!/usr/bin/env python3
"""Flag literal-translation (直訳調) and AI-smell candidates in Japanese prose.

Standard library only. A hit is a candidate for a reader to judge, not an
order to rewrite. Exit status is 0 whether or not anything is found, unless
--fail-on asks otherwise.

Usage:
  jlint.py [--json] [--fail-on warn|info] FILE|-
  jlint.py --selftest
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

KANJI = "一-鿿々〆ヶ"


@dataclass(frozen=True)
class Rule:
    id: str
    layer: str  # calque | slop | load
    severity: str  # warn: usually worth fixing; info: look, then decide
    pattern: re.Pattern[str]
    message: str


def rule(id: str, layer: str, severity: str, pattern: str, message: str) -> Rule:
    return Rule(id, layer, severity, re.compile(pattern), message)


RULES: tuple[Rule, ...] = (
    # 直訳調: English constructions carried over word by word.
    rule("ten-de", "calque", "info",
         r"という(?:点|観点)(?:で|から|において|では)",
         "「〜では」「〜で見ると」で足りないか"),
    rule("niyotte", "calque", "warn",
         r"(?:する|した)ことに(?:よって|より)",
         "by doing の直訳。「〜して」「〜すると」にする"),
    rule("hoka-naranai", "calque", "warn",
         r"に(?:他|ほか)ならない|であることは間違いない|であることに変わりはない",
         "回りくどい断定。「〜だ」と言い切る"),
    rule("motsu", "calque", "info",
         r"(?:重要性|意味|役割|影響力?|価値|特徴|利点|欠点|課題|可能性)を持(?:つ|ち|って)",
         "have の直訳。「〜がある」にする"),
    rule("inanimate-subject", "calque", "info",
         r"(?:これ|それ|この(?:結果|変更|事実|データ|数字|仕組み))(?:は|が)[^。\n]{0,30}?"
         r"(?:もたら|示唆し|示唆す|意味する|意味して|浮き彫りに|物語っ|証明し)",
         "無生物主語。人を主語にするか「〜から分かる」にする"),
    rule("kanou", "calque", "info",
         r"を可能に(?:する|します|した|して)|が可能(?:です|だ|である|となる|になる|となります|になります)",
         "「〜できる」で言えないか"),
    rule("jitsugen", "calque", "warn",
         r"(?:向上|改善|効率化|高速化|最適化|削減|短縮|自動化|安定化|両立)(?:を|の)実現",
         "名詞化して「実現」で受けている。動詞で書く(速くする、減らす)"),
    rule("ni-totte", "calque", "info",
         r"にとって(?:重要|不可欠|必要不可欠|欠かせない|大切)",
         "「〜には〜が要る」で言えないか"),
    rule("anata", "calque", "info",
         r"あなた(?:は|が|の|に|を|も)",
         "you の直訳。主語を省くか、利用者・管理者など役割で呼ぶ"),
    rule("pronoun", "calque", "info",
         r"彼(?:女|ら|等)(?:は|が|の|に|を|も)",
         "翻訳に偏って多い代名詞。名前か役割で呼ぶか、主語を省く"),
    rule("semicolon", "calque", "warn",
         r"[；;](?=\s*[\u3040-\u30ff\u4e00-\u9fff])",
         "日本語の文にセミコロンは使わない。文を分ける"),
    rule("bungo", "load", "info",
         r"のごとく|[かさたなまらがばわ]んとする|大いなる|べからざる|べく[、。努]|べし[。、]|するべき|べき。|しつつ|とみなし",
         "文語の名残。「のように」「しながら」「すべきである」などにする"),
    rule("jyuugen", "load", "info",
         r"各[^、。\n]{1,8}ごと|約[^、。\n]{1,6}(?:くらい|ほど|程度)|第[0-9０-９一二三四五六七八九十]+[日回]目|諸[^、。\n]{1,4}方",
         "重言。どちらか一方を削る(各〜ごと、約〜くらい)"),
    rule("yori-start", "load", "info",
         r"より(?:始|開始|開催|実施|受付|施行)",
         "起点は「から」。「より」は比較にだけ使う"),
    rule("dash", "calque", "warn",
         r"——|──|―|—",
         "ダッシュの挿入句は英語の書き方。読点か助詞でつなぐか、文を分ける"),
    rule("colon-predicate", "calque", "warn",
         r"(?:ます|です|する|した|ません|ください)[:：]\s*$",
         "述語のあとのコロンは英語の構文。「次のとおりです。」などで文を閉じる"),
    rule("by-passive", "calque", "info",
         r"(?:により|によって)、?[^。、]{0,25}?(?:され|られ)(?:ます|る|た|て)",
         "by の受け身。動作主を主語にして能動で書く(「Lambda が管理する」)"),
    rule("koto-ga-adj", "calque", "info",
         r"ことが(?:重要|不可欠|大切|肝要|必要|推奨され|ベストプラクティス)(?:です|だ|である|となる|になる|とされ)",
         "it is ~ to の直訳。「〜する」と指示するか、理由を書く"),
    rule("recommend", "calque", "info",
         r"ことを(?:お勧め|おすすめ|推奨)(?:します|する|いたします)",
         "we recommend の直訳。「〜してください」「〜するとよい」にする"),
    rule("hitsuyou", "calque", "info",
         r"(?:する|である|となる|にする|しておく)必要があります",
         "should / need to の直訳。手順なら「〜します」「〜してください」と書く"),
    rule("matawa-start", "calque", "info",
         r"(?:^|。)\s*または、",
         "Alternatively の直訳。「〜こともできる」で前の文に続ける"),
    rule("on-behalf", "calque", "info",
         r"(?:ユーザー|お客様|あなた|利用者)に代わって",
         "on your behalf の直訳。誰が何をするかだけ書く"),
    rule("is-called", "calque", "info",
         r"(?:これ|それ)は[^。]{1,25}と呼ばれ(?:ます|る|ています)",
         "this is called の直訳。「〜を…という」と前から名付ける"),
    rule("superlative", "calque", "info",
         r"最も(?:人気のある|簡単な|一般的な|効果的な|重要な|簡単に|迅速)",
         "the most の直訳。比べる相手がないなら「よく使われる」「手早い」などにする"),
    rule("there-are", "calque", "info",
         r"いくつかの[^。、]{1,15}が(?:あります|ある|存在します)",
         "there are several の直訳。中身を挙げるか「〜には次のものがある」にする"),
    rule("digit-space", "calque", "warn",
         rf"(?<=[0-9０-９])[ \t]+(?=[぀-ヿ{KANJI}〜～])|(?<=[぀-ヿ{KANJI}、。〜～])[ \t]+(?=[0-9０-９])",
         "数字と日本語の間に空白を入れない。英語の書き方の持ち込み"),
    # AI臭: stock phrases, inflation, and decoration.
    rule("preamble", "slop", "info",
         r"(?:本|この|次の)(?:記事|稿|ドキュメント|資料|章|節|セクション|ページ|ガイド|トピック)では[^。\n]*?(?:紹介|解説|説明)(?:します|していきます|する)"
         r"|見ていきましょう|解説していきます|深掘り(?:して|します|していきます)",
         "前置き。章の冒頭で一度なら人も書くが、続くなら本題から書く"),
    rule("closer", "slop", "warn",
         r"いかがでしたで?しょうか|いかがでしたか|参考になれば幸いです|お役に立てれば幸いです"
         r"|まとめると、|総じて、",
         "定型の締め。次の行動か具体的な結論で終える。なければ削る"),
    rule("push", "slop", "info",
         r"と言えるでしょう|と言っても過言では(?:ない|ありません)|結論から(?:言うと|申し上げると)",
         "押しつけの決まり文句。確度を変えずに言い切るか削る"),
    rule("emphasis", "slop", "info",
         r"(?:非常に|極めて|きわめて)(?:重要|大切)|言うまでもなく|重要なのは|大切なのは|(?:鍵|カギ)(?:と|に)なる",
         "強調の決まり文句。人も使うので、1文書に何度も出るときだけ直す"),
    rule("hype", "slop", "info",
         rf"(?<![{KANJI}])(?:革新的|画期的|飛躍的|劇的|圧倒的|包括的|多角的|本質的|不可欠)|シームレス|ゲームチェンジ",
         "中身のない評価語。数字や事実に置き換えるか削る"),
    rule("vague-word", "slop", "info",
         r"解像度を(?:上げ|高め)|腹落ち|言語化(?:する|して|した|でき)|落とし込(?:む|み|ん)|紐解(?:く|い)|肌感|温度感",
         "具体に見えて中身がない語。何をどうするかを書く"),
    rule("personify", "slop", "warn",
         r"(?:静かに|黙って|ひっそりと|そっと)(?:壊れ|消え|失敗|捨て|落ち|止ま)",
         "擬人化。何が起き、誰が気づかないのかを書く"),
    rule("slang", "slop", "info",
         r"ログを吐|(?:サーバー?|プロセス|ジョブ|ワーカー)が死(?:ぬ|ん)",
         "仲間内の言い方。「出力する」「止まる」にする"),
    rule("count-frame", "slop", "info",
         r"(?:ポイント|理由|メリット|ステップ|要素|観点)は(?:[2-9２-９]|[二三四五六七])つ(?:あります|です|ある|だ)",
         "個数の予告。続く項目と数が合うときだけ残す"),
    rule("wago-noun", "slop", "info",
         r"確かめ(?:を|が|は|の)",
         "和語の名詞化。名詞なら「確認」、動詞なら「確かめる」"),
    rule("bold-label", "slop", "info",
         r"^\s*(?:[-*+]|\d+\.)\s+\*\*[^*]+\*\*\s*[:：]",
         "太字ラベルとコロンの箇条書き。ラベルを外して文で書く"),
    rule("emoji-bullet", "slop", "info",
         r"^\s*(?:[-*+]|\d+\.)\s+[\U0001F300-\U0001FAFF☀-➿]",
         "絵文字の行頭記号。外す"),
    # 読む負担: sentence-level load, independent of who wrote it.
    rule("kanji-run", "load", "info",
         rf"[{KANJI}]{{7,}}",
         "漢字が7字以上続く。助詞を入れてほどく"),
    rule("double-negative", "load", "info",
         r"な(?:い(?:わけ|こと)(?:では|は|も)な|くはな|くもな)",
         "二重否定。肯定で言い直す"),
)

LONG_SENTENCE = 100
CHAIN = re.compile(r"(?<=[たるいだすな])が、|(?:であり|ており|でおり|せず)、")
CONTRAST = re.compile(r"ではなく|じゃなく|だけでなく|のみならず")
NEG_ENDING = re.compile(r"(?:ではない|ではありません|わけではない|わけではありません|じゃない)$")
BOLD = re.compile(r"\*\*[^*\n]+\*\*")
JAPANESE = re.compile(r"[぀-ヿ" + KANJI + r"]")


def mask(text: str) -> list[str]:
    """Blank what is not prose, keeping line numbers and columns."""
    lines = text.split("\n")
    out: list[str] = []
    fence: str | None = None
    in_front = bool(lines) and lines[0].strip() == "---"
    in_comment = False
    off = False  # inside <!-- textlint-disable --> ... <!-- textlint-enable -->, as textlint's comment filter
    for i, line in enumerate(lines):
        blank = " " * len(line)
        if in_front:
            out.append(blank)
            if i > 0 and line.strip() == "---":
                in_front = False
            continue
        stripped = line.lstrip()
        if fence:
            out.append(blank)
            if stripped.startswith(fence):
                fence = None
            continue
        if stripped.startswith(("```", "~~~")):
            fence = stripped[:3]
            out.append(blank)
            continue
        if "<!-- textlint-disable -->" in line:
            off = True
        if "<!-- textlint-enable -->" in line:
            off = False
            out.append(blank)
            continue
        if off:
            out.append(blank)
            continue
        if in_comment or "<!--" in line:
            in_comment = "-->" not in line
            out.append(blank)
            continue
        if stripped.startswith(">"):
            out.append(blank)
            continue
        line = re.sub(r"`[^`]*`", lambda m: " " * len(m.group()), line)
        line = re.sub(r"\]\([^)]*\)", lambda m: "]" + " " * (len(m.group()) - 1), line)
        line = re.sub(r"https?://\S+", lambda m: " " * len(m.group()), line)
        out.append(line)
    return out


def sentences(lines: list[str]) -> list[tuple[int, str]]:
    """(line number, sentence) for every prose sentence; headings excluded."""
    found: list[tuple[int, str]] = []
    for n, line in enumerate(lines, 1):
        if not JAPANESE.search(line) or line.lstrip().startswith("#"):
            continue
        body = re.sub(r"^\s*(?:[-*+]|\d+\.)\s+", "", line)
        for part in re.split(r"(?<=[。！？!?])", body):
            part = part.strip()
            if JAPANESE.search(part):
                found.append((n, part))
    return found


def finding(n: int, col: int, rule_id: str, layer: str, severity: str, excerpt: str, message: str) -> dict:
    return {"line": n, "col": col, "rule": rule_id, "layer": layer,
            "severity": severity, "excerpt": excerpt, "message": message}


def lint(text: str) -> list[dict]:
    lines = mask(text)
    found: list[dict] = []
    for n, line in enumerate(lines, 1):
        if not JAPANESE.search(line):
            continue
        for r in RULES:
            for m in r.pattern.finditer(line):
                excerpt = m.group() if m.group().strip() else line[max(0, m.start() - 4):m.end() + 4].strip()
                found.append(finding(n, m.start() + 1, r.id, r.layer, r.severity, excerpt, r.message))

    sents = sentences(lines)
    for n, s in sents:
        if len(s) > LONG_SENTENCE:
            found.append(finding(n, 1, "long-sentence", "load", "info", s[:30] + "…",
                                 f"{len(s)}字。一文に二つ以上の主張があれば分ける"))

    for n, s in sents:
        links = len(CHAIN.findall(s))
        if links >= 2:
            found.append(finding(n, 1, "clause-chain", "load", "info", s[:30] + "…",
                                 f"「が、」や「であり、」で{links}回つないでいる。そこで文を分ける"))

    contrast = [(n, s) for n, s in sents if CONTRAST.search(s)]
    if len(contrast) >= 3 and len(contrast) / max(len(sents), 1) >= 0.03:
        found.append(finding(contrast[0][0], 1, "contrast-density", "slop", "warn",
                             f"{len(contrast)}/{len(sents)}文 (行 {', '.join(str(n) for n, _ in contrast)})",
                             "「AではなくB」が多い。誰も言っていないAを打ち消していないか。Bだけ書けば足りる箇所は削る"))

    negs = [(n, s) for n, s in sents if NEG_ENDING.search(s.rstrip("。"))]
    if len(negs) >= 4:
        found.append(finding(negs[0][0], 1, "negation-ending", "slop", "warn",
                             f"{len(negs)}文 (行 {', '.join(str(n) for n, _ in negs)})",
                             "否定で終わる文が多い。言いたいことを肯定で書く"))

    prose = sum(len(JAPANESE.findall(line)) for line in lines)
    bold = sum(len(BOLD.findall(line)) for line in lines)
    if bold >= 3 and bold * 1000 / prose > 3:
        found.append(finding(1, 1, "bold-density", "slop", "info", f"太字 {bold} 箇所 / {prose} 字",
                             "太字が多い。本当に見落とされると困る1〜2箇所に絞る"))

    found.sort(key=lambda f: (f["line"], f["col"]))
    return found


SEVERITY_RANK = {"info": 0, "warn": 1}


def selftest(cases: Path) -> int:
    """Each case is `<expect>\\t<text>`: a rule id must fire, `!id` must not fire, `!` nothing may fire."""
    failures = 0
    total = 0
    for n, raw in enumerate(cases.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.startswith("#"):
            continue
        expect, text = raw.split("\t", 1)
        text = text.replace("\\n", "\n")
        fired = {f["rule"] for f in lint(text)}
        total += 1
        if expect == "!":
            ok = not fired
        elif expect.startswith("!"):
            ok = expect[1:] not in fired
        else:
            ok = expect in fired
        if not ok:
            failures += 1
            print(f"FAIL {cases.name}:{n} expect={expect} fired={sorted(fired)} text={text!r}")
    known = {r.id for r in RULES} | {"long-sentence", "clause-chain", "contrast-density", "negation-ending", "bold-density"}
    covered = {line.split("\t", 1)[0] for line in cases.read_text(encoding="utf-8").splitlines() if "\t" in line}
    for rid in sorted(known):
        if rid not in covered:
            failures += 1
            print(f"FAIL no must-hit case for {rid}")
        if f"!{rid}" not in covered:
            failures += 1
            print(f"FAIL no must-not-hit case for {rid}")
    print(f"{total} cases, {len(known)} rules, {failures} failures")
    return 1 if failures else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", nargs="?", help="Markdown or text file, or - for stdin")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--fail-on", choices=["warn", "info"], help="exit 1 when a hit at or above this severity exists")
    ap.add_argument("--selftest", action="store_true", help="run assets/cases.tsv")
    args = ap.parse_args()

    if args.selftest:
        return selftest(Path(__file__).resolve().parent.parent / "assets" / "cases.tsv")
    if not args.file:
        ap.error("FILE is required")
    text = sys.stdin.read() if args.file == "-" else Path(args.file).read_text(encoding="utf-8")
    found = lint(text)

    if args.json:
        print(json.dumps({"file": args.file, "findings": found}, ensure_ascii=False, indent=1))
    else:
        for f in found:
            print(f"{args.file}:{f['line']}:{f['col']} {f['severity']} {f['rule']} 「{f['excerpt']}」 {f['message']}")
        counts = {s: sum(f["severity"] == s for f in found) for s in ("warn", "info")}
        print(f"{len(found)} candidates (warn {counts['warn']}, info {counts['info']})")

    if args.fail_on and any(SEVERITY_RANK[f["severity"]] >= SEVERITY_RANK[args.fail_on] for f in found):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
